--!strict
-- Serializes a VNode tree into Tern view nodes. Declarations go into the per-block sheet:
-- `el` boxes get a deduplicated class, images (which have no class prop) a data-role rule.

local css = require("./css")
local render = require("./render")
local uit = require("./uit")

type VNode = render.VNode

export type BlobFn = (bytes: string, mime: string) -> string
export type AssetFn = (path: string) -> AssetResult?
export type AssetResult = {
	bytes: string?,
	mime: string?,
	blob: string?,
	w: number?,
	h: number?,
}

local M = {}

-- Joins an .ax-relative asset path onto the document's directory.
function M.joinPath(base: string, rel: string): string
	if string.sub(rel, 1, 1) == "/" then
		return rel
	end
	return base .. "/" .. rel
end

local function pngSize(bytes: string): (number?, number?)
	local w, h = string.unpack(">I4", bytes, 17)
	return tonumber(w), tonumber(h)
end

local function gifSize(bytes: string): (number?, number?)
	local w, h = string.unpack("<I2", bytes, 7)
	return tonumber(w), tonumber(h)
end

-- Width and height from a PNG or GIF header; nil for anything else (SVG has none).
function M.imageSize(bytes: string): (number?, number?)
	local n = #bytes
	if n >= 24 and string.sub(bytes, 1, 8) == "\137PNG\r\n\032\n" then
		return pngSize(bytes)
	elseif n >= 10 and (string.sub(bytes, 1, 6) == "GIF87a" or string.sub(bytes, 1, 6) == "GIF89a") then
		return gifSize(bytes)
	end
	return nil, nil
end

local function conv(v: VNode, sheet: css.Sheet, ui: uit.UI, blob: BlobFn, asset: AssetFn?, base: string): any
	if v.kind == "image" then
		-- A click action of our own keeps Tern's image viewer from opening on every icon.
		local props: { [string]: any } = { key = v.id, alt = v.title or "image", actions = { click = "ax-image" } }
		local img = v.image
		if img then
			if img.svg then
				props.blob = blob(img.svg, "image/svg+xml")
			elseif img.asset and asset then
				local abs = M.joinPath(base, img.asset)
				local got = asset(abs)
				if got then
					local blobId = got.blob
					if not blobId and got.bytes then
						blobId = blob(got.bytes, got.mime or "application/octet-stream")
					end
					if blobId then
						props.blob = blobId
					end
					if not img.w or not img.h then
						local w, h = got.w, got.h
						if w == nil or h == nil then
							if got.bytes then
								w, h = M.imageSize(got.bytes)
							end
						end
						img.w = img.w or w
						img.h = img.h or h
					end
				end
			end
			if img.w and img.w > 0 then
				props.w = img.w
			end
			if img.h and img.h > 0 then
				props.h = img.h
			end
		end
		local declarations = v.css
		if img and img.fit then
			declarations = declarations .. ";object-fit:" .. img.fit
		end
		if declarations ~= "" then
			props.role = css.sheetRole(sheet, declarations)
			if img and img.svg then
				css.sheetSvgFill(sheet, props.role)
			end
		end
		if v.title then
			props.title = v.title
		end
		return ui.node("image", props)
	end
	local classes: { string } = {}
	if v.theme == "dark" then
		table.insert(classes, "ax-force-dark")
	elseif v.theme == "light" then
		table.insert(classes, "ax-force-light")
	end
	if v.css ~= "" then
		table.insert(classes, css.sheetClass(sheet, v.css))
	end
	local props: { [string]: any } = { key = v.id }
	if #classes > 0 then
		props.class = table.concat(classes, " ")
	end
	if v.text then
		props.text = v.text
	end
	if v.title then
		props.title = v.title
	end
	local kids: { any } = {}
	for i, child in v.children do
		kids[i] = conv(child, sheet, ui, blob, asset, base)
	end
	return ui.el("div", props, kids)
end

-- Converts the whole tree with `sheet`; the caller puts the scope class on the result.
function M.tree(root: VNode, sheet: css.Sheet, ui: uit.UI, blob: BlobFn, asset: AssetFn?, base: string): any
	return conv(root, sheet, ui, blob, asset, base)
end

return M

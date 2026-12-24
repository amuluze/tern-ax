--!strict
-- Serializes a VNode tree into a standalone HTML document: one page at its design size,
-- the same class names and token rules as the block, so both look identical.

local css = require("./css")
local render = require("./render")

type VNode = render.VNode

export type Opts = {
	scope: string, -- the page's class scope ("ax-<hash>-p<page>")
	pageW: number,
	tokens: { [string]: any }?,
	dark: boolean,
	zoom: number, -- 1 exports at design size (one design px per CSS px)
	assetUrl: ((path: string) -> string?)?,
	background: string?,
}

local M = {}

local function esc(s: string): string
	return (string.gsub(s, "&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function escAttr(s: string): string
	return (string.gsub(s, '"', "&quot;"))
end

function M.page(root: VNode, opts: Opts): string
	local sheet = css.newSheet(opts.scope)
	local out: { string } = {}
	local function put(s: string)
		out[#out + 1] = s
	end
	local function conv(v: VNode)
		if v.kind == "image" then
			local style = escAttr(v.css)
			local img = v.image
			if img and img.svg then
				local w = img.w or 16
				local h = img.h or w
				local svg = (string.gsub(img.svg, "^<svg ", '<svg width="' .. w .. '" height="' .. h .. '" ', 1))
				put('<span style="display:inline-flex;' .. style .. '">' .. svg .. "</span>")
			elseif img and img.asset and opts.assetUrl then
				local url = opts.assetUrl(img.asset)
				if url then
					local wh = ""
					if img.w then
						wh = "width:" .. img.w .. "px;"
					end
					if img.h then
						wh = wh .. "height:" .. img.h .. "px;"
					end
					local fit = escAttr(img.fit or "fill")
					put('<img src="' .. escAttr(url) .. '" style="' .. style .. ";" .. wh .. "object-fit:" .. fit .. '">')
				end
			end
			return
		end
		local classes: { string } = {}
		if v ~= root then
			if v.theme == "dark" then
				table.insert(classes, "ax-force-dark")
			elseif v.theme == "light" then
				table.insert(classes, "ax-force-light")
			end
		end
		if v.css ~= "" then
			table.insert(classes, css.sheetClass(sheet, v.css))
		end
		local classAttr = if #classes > 0 then ' class="' .. table.concat(classes, " ") .. '"' else ""
		put("<div" .. classAttr .. ">")
		if v.text then
			put(esc(v.text))
		end
		for _, child in v.children do
			conv(child)
		end
		put("</div>")
	end

	local classes: { string } = { "ax-page", sheet.scope }
	if opts.dark then
		table.insert(classes, "ax-dark")
	end
	-- The exported page has no pane: its unit is one design px, scaled by `zoom` through
	-- the page width (so `zoom` is a plain size choice, not a fit).
	for _, child in root.children do
		conv(child)
	end
	local bg = opts.background or "transparent"
	return "<!doctype html><html><head><meta charset=\"utf-8\"><style>"
		.. css.sheetText(sheet, opts.tokens, { pageW = opts.pageW, bare = true })
		.. "*,*::before,*::after{box-sizing:border-box}html,body{margin:0;padding:0;background:" .. bg .. "}</style></head><body><div class=\""
		.. table.concat(classes, " ")
		.. "\" style=\"--ax-s:"
		.. css.nfmt(opts.pageW * opts.zoom)
		.. "px;"
		.. escAttr(root.css)
		.. "\">"
		.. table.concat(out)
		.. "</div></body></html>"
end

return M

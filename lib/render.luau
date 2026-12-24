--!strict
-- Builds a render-independent tree (VNode) for one page: every .ax node becomes an `el`
-- box with CSS declarations, or an `image` (inline SVG / asset). The two serializers
-- (Tern nodes and HTML) only decide how those declarations reach an engine.

local css = require("./css")
local json = require("./json")
local validate = require("./validate")

type Diag = validate.Diag

export type VImage = { svg: string?, asset: string?, w: number?, h: number?, fit: string? }

export type VNode = {
	kind: string, -- "el" | "image"
	id: string,
	css: string,
	text: string?,
	title: string?,
	theme: string?,
	children: { VNode },
	image: VImage?,
}

export type Ctx = {
	tokens: { [string]: any }?,
	icons: { [string]: any }?,
	icon: ((name: string?) -> string?)?,
	theme: string, -- "dark" | "light": the page's mode, for paints that cannot re-theme
	diag: { Diag },
	path: string, -- diagnostic path of the page
	sheetOnly: boolean?, -- only declare CSS classes; skip icon geometry and bodies
	svg: ((string?) -> string?)?, -- cached full SVG markup for an icon name
}

local M = {}

local UNKNOWN_ICON = '<rect x="3" y="3" width="18" height="18" rx="3" stroke-dasharray="3 3"/>'

local function warn(ctx: Ctx, path: string, message: string)
	table.insert(ctx.diag, { level = "warning", path = ctx.path .. path, message = message })
end

local function el(id: string, declarations: { string }, text: string?, children: { VNode }?): VNode
	return { kind = "el", id = id, css = table.concat(declarations, ";"), text = text, title = nil, theme = nil, children = children or {}, image = nil }
end

local function image(id: string, img: VImage, declarations: { string }, title: string?): VNode
	return { kind = "image", id = id, css = table.concat(declarations, ";"), text = nil, title = title, theme = nil, children = {}, image = img }
end

-- The text a binding shows: $mock verbatim, $bind as {source}, $param already resolved.
local function textOf(v: any): string
	if type(v) == "string" then
		return v
	elseif type(v) == "table" then
		if v["$mock"] ~= nil then
			local m = v["$mock"]
			return if type(m) == "string" then m else json.encode(m)
		elseif v["$bind"] ~= nil then
			return "{" .. tostring(v["$bind"]) .. "}"
		elseif v["$param"] ~= nil then
			return "{$param:" .. tostring(v["$param"]) .. "}"
		end
	end
	return ""
end

-- Fills a size on the correct axis: fill_container grows on the parent's main axis and
-- stretches across it; explicit sizes never shrink (the design states the box it wants).
local function size(parts: { string }, prop: string, v: any, isMain: boolean)
	if v == nil or v == "fit_content" then
		return
	end
	if v == "fill_container" then
		table.insert(parts, if isMain then ("flex:1 1 0%;min-" .. prop .. ":0") else "align-self:stretch")
	else
		local l = css.length(v)
		if l then
			table.insert(parts, prop .. ":" .. l .. ";flex-shrink:0")
		end
	end
end

local function paint(parts: { string }, v: any): VImage?
	if css.isImageFill(v) then
		local w = tonumber(v.width) or nil
		return { asset = tostring(v.asset), fit = v.mode or "fill", w = w, h = tonumber(v.height) or w }
	end
	local bg = css.color(v)
	if bg then
		table.insert(parts, "background:" .. bg)
	end
	return nil
end

-- A frame's box: flex layout, gap, padding, sizes, paint, border, radius and shadow.
local function frameBox(parts: { string }, node: any, parentDir: string): (string, VImage?)
	local dir = if node.layout == "vertical" then "column" else "row"
	table.insert(parts, "display:flex;flex-direction:" .. dir)
	if node.gap ~= nil then
		table.insert(parts, "gap:" .. (css.length(node.gap) or "0px"))
	end
	if node.padding ~= nil then
		table.insert(parts, "padding:" .. (css.padding(node.padding) or "0px"))
	end
	local mainIsWidth = parentDir ~= "column"
	size(parts, "width", node.width, mainIsWidth)
	size(parts, "height", node.height, not mainIsWidth)
	if node.justifyContent ~= nil then
		table.insert(parts, "justify-content:" .. (css.ALIGN[node.justifyContent] or "flex-start"))
	end
	if node.alignItems ~= nil then
		table.insert(parts, "align-items:" .. (css.ALIGN[node.alignItems] or "stretch"))
	end
	if node.clip then
		table.insert(parts, "overflow:hidden")
	end
	local fillImage = paint(parts, node.fill)
	local border = css.border(node.stroke, node.strokeWidth)
	if border then
		table.insert(parts, border)
	end
	if node.cornerRadius ~= nil then
		table.insert(parts, "border-radius:" .. (css.radius(node.cornerRadius) or "0px"))
	end
	local shadow = css.shadow(node.shadow)
	if shadow then
		table.insert(parts, "box-shadow:" .. shadow)
	end
	table.insert(parts, "position:relative")
	return dir, fillImage
end

-- Axiom's image modes: absent/`fill` crops to cover, `fit` contains, `stretch` fills the box,
-- `tile` keeps pixels 1:1 (Tern has no repeat fit, so it crops instead).
local function fitOf(mode: any): string
	return if mode == "fit" then "contain" elseif mode == "stretch" then "fill" elseif mode == "tile" then "none" else "cover"
end

-- Parts carry semantics only; their look here is an approximation in the document's tokens.
local function partBox(node: any, parts: { string }): string
	local part = node.part
	local v = node.variant
	local function px(n: number): string
		return css.scaled(n)
	end
	if part == "statusTag" then
		local tone = if v == "failed" then "var(--t-danger,#dc2626)" elseif v == "completed" then "var(--t-success,#16a34a)" elseif v == "paused" then "var(--t-warning,#d97706)" else "var(--t-accent,#0d9488)"
		table.insert(parts, "display:inline-flex;align-items:center;gap:" .. px(4) .. ";padding:" .. px(1) .. " " .. px(8) .. ";border-radius:" .. px(999) .. ";font-size:" .. px(11) .. ";font-weight:500;white-space:nowrap")
		table.insert(parts, "color:" .. tone .. ";background:color-mix(in srgb," .. tone .. " 14%,transparent)")
	elseif part == "divider" then
		table.insert(parts, "height:" .. px(1) .. ";align-self:stretch;flex-shrink:0;background:var(--t-border-subtle,#d8d5cd)")
	elseif part == "bubble" then
		table.insert(parts, "display:inline-flex;padding:" .. px(8) .. " " .. px(12) .. ";border-radius:" .. px(12) .. ";font-size:" .. px(13) .. ";line-height:1.4;max-width:80%;background:var(--t-bg-card,#fff);color:var(--t-text-primary,#111)")
		if v == "user" then
			table.insert(parts, "align-self:flex-end;background:var(--t-accent,#0d9488);color:var(--t-text-on-accent,#fff)")
		end
	elseif part == "banner" then
		table.insert(parts, "display:flex;align-items:center;gap:" .. px(8) .. ";padding:" .. px(6) .. " " .. px(12) .. ";border-radius:" .. px(8) .. ";font-size:" .. px(12) .. ";background:var(--t-bg-hover,#eee);color:var(--t-text-primary,#111)")
	elseif part == "actionButton" then
		table.insert(parts, "display:inline-flex;align-items:center;gap:" .. px(6) .. ";padding:" .. px(4) .. " " .. px(10) .. ";border-radius:" .. px(6) .. ";font-size:" .. px(12) .. ";border-style:solid;border-width:" .. px(1) .. ";border-color:var(--t-border-subtle,#ddd);color:var(--t-text-primary,#111);white-space:nowrap")
		if v == "primary" then
			table.insert(parts, "background:var(--t-accent,#0d9488);color:var(--t-text-on-accent,#fff);border-color:transparent")
		end
	elseif part == "mentionBadge" then
		table.insert(parts, "display:inline-flex;padding:" .. px(1) .. " " .. px(6) .. ";border-radius:" .. px(6) .. ";font-size:" .. px(11) .. ";background:var(--t-bg-hover,#eee);color:var(--t-accent,#0d9488)")
	else
		table.insert(parts, "display:inline-flex;padding:" .. px(2) .. " " .. px(6) .. ";border-style:dashed;border-width:" .. px(1) .. ";border-color:#f00;font-size:" .. px(10) .. ";color:#f00")
	end
	table.insert(parts, "align-self:flex-start;position:relative")
	return part or ""
end

local PLACEHOLDER = table.concat({
	"display:inline-flex", "align-self:flex-start", "align-items:center", "justify-content:center",
	"min-height:" .. css.scaled(18), "padding:" .. css.scaled(2) .. " " .. css.scaled(8),
	"border-style:dashed", "border-width:" .. css.scaled(1), "border-color:rgba(200,120,255,.75)",
	"border-radius:" .. css.scaled(4), "color:rgba(225,180,255,.95)", "font-size:" .. css.scaled(11),
	"white-space:nowrap", "position:relative",
}, ";")

local function propsSummary(node: any): string?
	local bits: { string } = {}
	if node.variant ~= nil then
		table.insert(bits, "variant=" .. tostring(node.variant))
	end
	if node.fixture ~= nil then
		table.insert(bits, "fixture=" .. tostring(node.fixture))
	end
	if type(node.props) == "table" then
		local keys: { string } = {}
		for k in node.props do
			table.insert(keys, tostring(k))
		end
		table.sort(keys)
		if #keys > 0 then
			table.insert(bits, "props: " .. table.concat(keys, ", "))
		end
	end
	if #bits == 0 then
		return nil
	end
	return table.concat(bits, " · ")
end

local build: (any, string, string, Ctx, string) -> VNode

build = function(node: any, parentDir: string, theme: string, ctx: Ctx, path: string): VNode
	local id = tostring(node.id or "n")
	theme = if node.theme == "dark" or node.theme == "light" then node.theme else theme
	local path2 = path .. "/" .. id
	local parts: { string } = {}
	local kind = node.kind

	if kind == "frame" then
		local dir, fillImage = frameBox(parts, node, parentDir)
		local kids: { VNode } = {}
		if fillImage then
			table.insert(kids, image(id .. "~fill", fillImage, { "position:absolute;left:0;top:0;right:0;bottom:0" }))
		end
		for i, child in (node.children or {}) do
			table.insert(kids, build(child, dir, theme, ctx, path2))
		end
		local v = el(id, parts, nil, kids)
		v.theme = node.theme
		return v
	end

	if kind == "text" then
		local nowrap = node.wrap == "nowrap"
		table.insert(parts, "white-space:" .. (if nowrap then "nowrap" else "pre-wrap") .. ";overflow-wrap:break-word")
		if nowrap then
			table.insert(parts, "flex-shrink:0")
		end
		table.insert(parts, "font-size:" .. (css.length(node.fontSize) or css.scaled(13)))
		if node.fontWeight ~= nil then
			table.insert(parts, "font-weight:" .. (if css.isToken(node.fontWeight) then "var(" .. css.varName(node.fontWeight) .. ")" else tostring(node.fontWeight)))
		end
		if node.fontFamily ~= nil then
			if css.isToken(node.fontFamily) then
				table.insert(parts, "font-family:var(" .. css.varName(node.fontFamily) .. "), system-ui, sans-serif")
			elseif css.fontStack(node.fontFamily) then
				table.insert(parts, "font-family:" .. (css.fontStack(node.fontFamily) :: string))
			end
		end
		local lh = css.lineHeight(node.lineHeight)
		if lh then
			table.insert(parts, "line-height:" .. lh)
		end
		if node.letterSpacing ~= nil then
			table.insert(parts, "letter-spacing:" .. (css.length(node.letterSpacing) or "0px"))
		end
		if node.textAlign ~= nil then
			table.insert(parts, "text-align:" .. tostring(node.textAlign))
		end
		size(parts, "width", node.width, parentDir ~= "column")
		if node.height ~= nil and node.height ~= "fill_container" and node.height ~= "fit_content" then
			table.insert(parts, "height:" .. (css.length(node.height) or "auto") .. ";overflow:hidden")
		end
		if css.isImageFill(node.fill) then
			warn(ctx, path2, "gradient/image text fill drawn in its first color")
		end
		local c = css.firstColor(node.fill)
		if c then
			table.insert(parts, "color:" .. c)
		end
		local shadow = css.shadow(node.shadow)
		if shadow then
			table.insert(parts, "box-shadow:" .. shadow)
		end
		local text = textOf(node.text)
		local v = el(id, parts, (if text == "" then " " else text))
		v.theme = node.theme
		return v
	end

	if kind == "icon" then
		local name = if type(node.name) == "table" then textOf(node.name) else tostring(node.name)
		local svg = ""
		if not ctx.sheetOnly then
			local cached = if ctx.svg then ctx.svg(name) else nil
			if cached then
				svg = cached
			else
				local inner = if ctx.icon then ctx.icon(name) else (ctx.icons and ctx.icons[name])
				if not inner then
					warn(ctx, path2, "unknown icon " .. name)
					inner = UNKNOWN_ICON
				end
				svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' .. tostring(inner) .. "</svg>"
			end
		end
		local sizePx = tonumber(node.size) or 16
		local c = css.firstColor(node.fill) or "currentColor"
		table.insert(parts, "color:" .. c)
		table.insert(parts, "flex-shrink:0")
		table.insert(parts, "width:" .. css.scaled(sizePx) .. ";height:" .. css.scaled(sizePx))
		local v = image(id, { svg = svg, w = sizePx, h = sizePx }, parts, if ctx.sheetOnly then nil else ("icon " .. name))
		v.theme = node.theme
		return v
	end

	if kind == "rect" or kind == "ellipse" then
		size(parts, "width", node.width, parentDir ~= "column")
		size(parts, "height", node.height, parentDir == "column")
		table.insert(parts, "flex-shrink:0")
		paint(parts, node.fill)
		local border = css.border(node.stroke, node.strokeWidth)
		if border then
			table.insert(parts, border)
		end
		if kind == "ellipse" then
			table.insert(parts, "border-radius:50%")
			local inner = tonumber(node.innerRadius)
			if inner and inner > 0 and inner < 1 then
				table.insert(parts, string.format("mask-image:radial-gradient(circle closest-side,transparent %.1f%%,#000 %.1f%%)", inner * 100, inner * 100 + 1))
			end
		elseif node.cornerRadius ~= nil then
			table.insert(parts, "border-radius:" .. (css.radius(node.cornerRadius) or "0px"))
		end
		local shadow = css.shadow(node.shadow)
		if shadow then
			table.insert(parts, "box-shadow:" .. shadow)
		end
		local v = el(id, parts)
		v.theme = node.theme
		return v
	end

	if kind == "path" then
		local vb = if type(node.viewBox) == "table" then node.viewBox else { 0, 0, tonumber(node.width) or 24, tonumber(node.height) or 24 }
		local w = tonumber(node.width) or tonumber(vb[3]) or 24
		local h = tonumber(node.height) or tonumber(vb[4]) or 24
		local svg = string.format('<svg xmlns="http://www.w3.org/2000/svg" viewBox="%s %s %s %s"><path d="%s"/></svg>',
			tostring(vb[1] or 0), tostring(vb[2] or 0), tostring(vb[3] or w), tostring(vb[4] or h),
			tostring(node.geometry or ""))
		table.insert(parts, "flex-shrink:0")
		table.insert(parts, "width:" .. css.scaled(w) .. ";height:" .. css.scaled(h))
		table.insert(parts, "fill:" .. (css.paint(node.fill) or "none"))
		local stroke = css.paint(node.stroke)
		if stroke then
			table.insert(parts, "stroke:" .. stroke .. ";stroke-width:" .. (css.length(node.strokeWidth) or "1"))
		else
			table.insert(parts, "stroke:none")
		end
		local v = image(id, { svg = svg, w = w, h = h }, parts, "path")
		v.theme = node.theme
		return v
	end

	if kind == "image" then
		local w = tonumber(node.width)
		local h = tonumber(node.height)
		table.insert(parts, "flex-shrink:0")
		if node.cornerRadius ~= nil then
			table.insert(parts, "border-radius:" .. (css.radius(node.cornerRadius) or "0px"))
		end
		size(parts, "width", node.width, parentDir ~= "column")
		size(parts, "height", node.height, parentDir == "column")
		local v = image(id, { asset = tostring(node.asset or ""), fit = fitOf(node.mode), w = w, h = h }, parts, tostring(node.asset))
		v.theme = node.theme
		return v
	end

	if kind == "overlay" then
		local kids: { VNode } = {}
		if type(node.scrim) == "table" then
			local scrimParts: { string } = { "position:absolute;left:0;top:0;right:0;bottom:0" }
			paint(scrimParts, node.scrim.fill)
			table.insert(kids, el(id .. "~scrim", scrimParts))
		end
		local anchor = tostring(node.anchor or "top-left")
		local vertical, horizontal = string.match(anchor, "^(%a+)-(%a+)$")
		if not vertical then
			vertical, horizontal = anchor, anchor
		end
		local ox, oy = 0, 0
		if type(node.offset) == "table" then
			ox, oy = tonumber(node.offset[1]) or 0, tonumber(node.offset[2]) or 0
		end
		table.insert(parts, "position:absolute;display:flex;flex-direction:column")
		if horizontal == "left" then
			table.insert(parts, "left:" .. css.scaled(ox))
		elseif horizontal == "right" then
			table.insert(parts, "right:" .. css.scaled(-ox))
		else
			table.insert(parts, "left:calc(50% + " .. css.scaled(ox) .. ")")
		end
		if vertical == "top" then
			table.insert(parts, "top:" .. css.scaled(oy))
		elseif vertical == "bottom" then
			table.insert(parts, "bottom:" .. css.scaled(-oy))
		else
			table.insert(parts, "top:calc(50% + " .. css.scaled(oy) .. ")")
		end
		if horizontal == "center" or vertical == "center" then
			local tx = if horizontal == "center" then "-50%" else "0px"
			local ty = if vertical == "center" then "-50%" else "0px"
			table.insert(parts, "transform:translate(" .. tx .. "," .. ty .. ")")
		end
		local inner: { VNode } = {}
		for _, child in (node.children or {}) do
			table.insert(inner, build(child, "column", theme, ctx, path2))
		end
		table.insert(kids, el(id, parts, nil, inner))
		return el(id .. "~wrap", { "display:contents" }, nil, kids)
	end

	if kind == "part" then
		partBox(node, parts)
		local text = textOf(node.label)
		if node.supporting ~= nil then
			local s = textOf(node.supporting)
			if s ~= "" then
				text = text .. (if text == "" then "" else "\n") .. s
			end
		end
		local kids: { VNode } = {}
		if type(node.icon) == "string" and ctx.icons and ctx.icons[node.icon] then
			local svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' .. tostring(ctx.icons[node.icon]) .. "</svg>"
			table.insert(kids, image(id .. "~icon", { svg = svg, w = 14, h = 14 }, { "flex-shrink:0" }))
		end
		if text ~= "" then
			table.insert(kids, el(id .. "~text", { "white-space:pre-wrap" }, text))
		end
		local v = el(id, parts, nil, kids)
		v.theme = node.theme
		return v
	end

	if kind == "component" then
		local name = tostring(node.name or "?")
		table.insert(parts, PLACEHOLDER)
		local summary = propsSummary(node)
		local v = el(id, parts, "⟦ " .. name .. " ⟧")
		v.title = if summary then name .. " · " .. summary else name
		return v
	end

	table.insert(parts, "display:inline-flex;padding:" .. css.scaled(2) .. " " .. css.scaled(6) .. ";border-style:dashed;border-width:" .. css.scaled(1) .. ";border-color:#f00;font-size:" .. css.scaled(10) .. ";color:#f00;white-space:nowrap")
	warn(ctx, path2, "unknown node kind " .. tostring(kind))
	return el(id, parts, "unknown: " .. tostring(kind))
end

-- Renders a page (PageSpec from expand.luau) into a VNode tree.
function M.page(page: any, ctx: Ctx): VNode
	local parts: { string } = {}
	local node = {
		id = "page",
		kind = "frame",
		layout = page.layout,
		gap = page.gap,
		padding = page.padding,
		width = page.width,
		height = page.height,
		fill = page.background,
		children = page.tree,
	}
	local dir, fillImage = frameBox(parts, node, "row")
	local kids: { VNode } = {}
	if fillImage then
		table.insert(kids, image("page~fill", fillImage, { "position:absolute;left:0;top:0;right:0;bottom:0" }))
	end
	for i, child in (page.tree or {}) do
		table.insert(kids, build(child, dir, ctx.theme, ctx, ""))
	end
	local root = el("page", parts, nil, kids)
	root.css = root.css .. ";font-family:var(--t-font-ui), system-ui, sans-serif;color:var(--t-text-primary,#111);overflow:hidden"
	return root
end

return M

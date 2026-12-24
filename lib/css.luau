--!strict
-- CSS values for .ax paints, lengths and boxes, plus the per-block stylesheet builder.
-- Every helper returns nil for a value it cannot express; callers skip that declaration.

local M = {}

local ALIGN: { [string]: string } = {
	start = "flex-start",
	center = "center",
	["end"] = "flex-end",
	space_between = "space-between",
	space_around = "space-around",
}

M.ALIGN = ALIGN

function M.isToken(v: any): boolean
	return type(v) == "string" and string.sub(v, 1, 1) == "$" and #v > 1
end

-- "$bg-main" -> "--t-bg-main"
function M.varName(v: string): string
	return "--t-" .. string.sub(v, 2)
end

-- Design px scale through `--ax-u` (one design px at the pane's exact width), so every
-- length follows the pane without the block ever knowing its pixel size.
function M.nfmt(n: number): string
	if n == math.floor(n) and math.abs(n) < 1e9 then
		return string.format("%d", n)
	end
	return (string.format("%.4f", n):gsub("0+$", ""):gsub("%.$", ""))
end

function M.scaled(n: number): string
	if n == 0 then
		return "0px"
	end
	return "calc(" .. M.nfmt(n) .. " * var(--ax-u))"
end

-- A number is design px; a token becomes var(); a px literal scales; "%" and other units pass.
function M.length(v: any): string?
	if type(v) == "number" then
		return M.scaled(v)
	elseif M.isToken(v) then
		return "var(" .. M.varName(v) .. ")"
	elseif type(v) == "string" then
		local px = string.match(v, "^(-?%d*%.?%d+)px$")
		if px then
			return M.scaled(tonumber(px) or 0)
		end
		if string.match(v, "^%-?%d*%.?%d+[a-z%%]+$") then
			return v
		end
	end
	return nil
end

-- A token value of type `dimension`, scaled the same way ("16px" -> calc(16 * var(--ax-u))).
function M.scaledValue(v: any): string?
	if type(v) == "number" then
		return M.scaled(v)
	elseif type(v) == "string" then
		local px = string.match(v, "^(-?%d*%.?%d+)px$")
		if px then
			return M.scaled(tonumber(px) or 0)
		end
	end
	return tostring(v)
end

-- Colors, gradients and token references. Image fills return nil (the renderer draws them).
function M.color(v: any): string?
	if type(v) == "string" then
		if M.isToken(v) then
			return "var(" .. M.varName(v) .. ")"
		end
		return v
	elseif type(v) == "table" and type(v.stops) == "table" and #v.stops >= 2 then
		local stops: { string } = {}
		for i, s in v.stops do
			local c = M.color(s.color) or "transparent"
			local pos = tonumber(s.position)
			stops[i] = if pos then string.format("%s %.1f%%", c, pos * 100) else c
		end
		local list = table.concat(stops, ", ")
		local rot = math.floor(tonumber(v.rotation) or 0)
		if v.kind == "radial" then
			return "radial-gradient(circle, " .. list .. ")"
		elseif v.kind == "angular" then
			return "conic-gradient(from " .. tostring(rot) .. "deg, " .. list .. ")"
		end
		return "linear-gradient(" .. tostring(rot) .. "deg, " .. list .. ")"
	end
	return nil
end

function M.isImageFill(v: any): boolean
	return type(v) == "table" and v.asset ~= nil
end

-- The first stop of a gradient, for places only one color fits (icon strokes, text).
function M.firstColor(v: any): string?
	if type(v) == "table" and type(v.stops) == "table" and v.stops[1] ~= nil then
		return M.color(v.stops[1].color)
	end
	return M.color(v)
end

-- padding: a length, or 1/2/4 lengths in CSS order (top, right, bottom, left).
function M.padding(p: any): string?
	if type(p) ~= "table" then
		return M.length(p)
	end
	local t: { string } = {}
	for i, v in p do
		t[i] = M.length(v) or "0px"
	end
	if #t == 1 then
		return t[1]
	elseif #t == 2 then
		return t[1] .. " " .. t[2]
	elseif #t >= 4 then
		return table.concat({ t[1], t[2], t[3], t[4] }, " ")
	end
	return nil
end

function M.radius(r: any): string?
	if type(r) == "table" then
		local t: { string } = {}
		for i, v in r do
			t[i] = M.length(v) or "0px"
		end
		return table.concat(t, " ")
	end
	return M.length(r)
end

-- Border widths in CSS order (top, right, bottom, left); a missing width is 1 design px.
function M.strokeWidths(sw: any): { string }
	if type(sw) == "table" then
		return { M.length(sw.top) or "0px", M.length(sw.right) or "0px", M.length(sw.bottom) or "0px", M.length(sw.left) or "0px" }
	end
	local one = M.length(sw) or M.scaled(1)
	return { one, one, one, one }
end

function M.border(stroke: any, sw: any): string?
	if stroke == nil then
		return nil
	end
	local c = M.color(stroke)
	if not c then
		return nil
	end
	return "border-style:solid;border-color:" .. c .. ";border-width:" .. table.concat(M.strokeWidths(sw), " ")
end

function M.shadow(s: any): string?
	if type(s) ~= "table" then
		return nil
	end
	return M.scaled(tonumber(s.offsetX) or 0) .. " " .. M.scaled(tonumber(s.offsetY) or 0) .. " " .. M.scaled(tonumber(s.blur) or 0) .. " " .. (M.color(s.color) or "rgba(0,0,0,0.2)")
end

function M.lineHeight(lh: any): string?
	if type(lh) ~= "table" then
		return nil
	end
	if lh.unit == "px" then
		return M.scaled(tonumber(lh.value) or 0)
	end
	return tostring(lh.value)
end

local FAMILY_GENERIC: { [string]: boolean } = {
	serif = true, ["sans-serif"] = true, monospace = true, cursive = true, fantasy = true,
	["system-ui"] = true, ["ui-sans-serif"] = true, ["ui-serif"] = true,
	["ui-monospace"] = true, ["ui-rounded"] = true, ["-apple-system"] = true,
}

-- A font-family value from a token or a literal: quoted when it has spaces, with the
-- generic fallbacks Tern resolves when the design's face is not installed.
function M.fontStack(v: any): string?
	if type(v) ~= "string" or v == "" then
		return nil
	end
	if string.find(v, ",", 1, true) then
		return v
	end
	local fam = if string.find(v, " ", 1, true) then '"' .. v .. '"' else v
	if FAMILY_GENERIC[string.lower(v)] then
		return fam
	end
	return fam .. ", system-ui, sans-serif"
end

-- Custom-property names hold only these; token names normally need no escaping.
local function ident(s: string): string
	return (string.gsub(s, "[^%w_%-]", "-"))
end

-- One design's sheet. Class names carry the design's hash, so two open designs never share
-- a rule and no selector needs a descendant prefix (a node's class lands on its element).
export type Sheet = { scope: string, classes: { [string]: string }, rules: { string }, count: number }

-- Zoom steps the page root can take; "fit" snaps to the largest step that still fits, so
-- the sheet is a pure function of the design and every window can install it up front.
M.ZOOMS = {
	0.05, 0.075, 0.1, 0.125, 0.15, 0.175, 0.2, 0.25, 0.3, 0.35, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9,
	1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4,
}

-- {index, label} of the ladder step to use for `z`: the largest step at or below it.
function M.zoomStep(z: number): (number, string)
	local best, bi = M.ZOOMS[1], 1
	for i, v in M.ZOOMS do
		if v <= z + 1e-9 then
			best, bi = v, i
		end
	end
	local pct = best * 100
	local label = if math.abs(pct - math.floor(pct)) < 1e-6 then string.format("%d%%", math.floor(pct + 0.5)) else string.format("%.1f%%", pct)
	return bi, label
end

function M.newSheet(scope: string): Sheet
	return { scope = scope, classes = {}, rules = {}, count = 0 }
end

function M.sheetClass(sheet: Sheet, declarations: string): string
	local c = sheet.classes[declarations]
	if c then
		return c
	end
	sheet.count += 1
	c = sheet.scope .. "-c" .. tostring(sheet.count)
	sheet.classes[declarations] = c
	table.insert(sheet.rules, "." .. c .. "{" .. declarations .. "}")
	return c
end

function M.sheetRole(sheet: Sheet, declarations: string): string
	local key = "role:" .. declarations
	local r = sheet.classes[key]
	if r then
		return r
	end
	sheet.count += 1
	r = sheet.scope .. "-r" .. tostring(sheet.count)
	sheet.classes[key] = r
	table.insert(sheet.rules, "[data-role='" .. r .. "']{" .. declarations .. "}")
	return r
end

-- A paint as CSS: a token becomes var(), a literal passes through.
function M.paint(v: any): string?
	if M.isToken(v) then
		return "var(" .. M.varName(v) .. ")"
	elseif type(v) == "string" and v ~= "" then
		return v
	end
	return nil
end

-- Icons are mounted SVGs: fill the node's scaled box so the drawing follows the pane.
function M.sheetSvgFill(sheet: Sheet, role: string)
	local key = "svg:" .. role
	if sheet.classes[key] then
		return
	end
	sheet.classes[key] = role
	table.insert(sheet.rules, "[data-role='" .. role .. "'] svg{width:100%;height:100%;display:block}")
end

local function cssValue(v: any): string
	return if type(v) == "string" then v else tostring(v)
end

-- A page's sheet. `--ax-u` is one design px at the pane's width: `--ax-s` is the pane's
-- width in design px, taken from a per-column class built out of Tern's own cell width.
export type SheetSpec = {
	pageW: number,
}

M.MAX_COLS = 400

local function tokenValue(val: any, kind: string): string
	-- Lengths scale with the page unit like every other design px. Axiom's tokens type them
	-- as `number` too (weights are unitless numbers, lengths carry a px suffix).
	if kind == "dimension" or (type(val) == "string" and string.match(val, "^%-?%d*%.?%d+px$")) then
		return M.scaledValue(val) or "0"
	end
	return cssValue(val)
end

local function tokenBlock(tokens: { [string]: any }?): (string, string)
	local light: { string } = {}
	local dark: { string } = {}
	local names: { string } = {}
	for name in (tokens or {}) do
		names[#names + 1] = tostring(name)
	end
	table.sort(names)
	for _, sname in names do
		local tok = (tokens or {})[sname]
		local v = if type(tok) == "table" then tok["$value"] else tok
		local kind = if type(tok) == "table" then tostring(tok["$type"] or "") else ""
		local prop = "--t-" .. ident(sname)
		if type(v) == "table" and v.light ~= nil and v.dark ~= nil then
			table.insert(light, prop .. ":" .. tokenValue(v.light, kind))
			table.insert(dark, prop .. ":" .. tokenValue(v.dark, kind))
		elseif v ~= nil then
			table.insert(light, prop .. ":" .. tokenValue(v, kind))
		end
	end
	return table.concat(light, ";"), table.concat(dark, ";")
end

-- The page's sheet text: the unit, the fit and zoom bases, the tokens and every class.
function M.sheetText(sheet: Sheet, tokens: { [string]: any }?, spec: SheetSpec & { bare: boolean? }): string
	local light, dark = tokenBlock(tokens)
	local root = ".ax-page." .. sheet.scope
	local pageW = math.max(1, spec.pageW)
	local unit = "--ax-u:calc(var(--ax-s) / " .. M.nfmt(pageW) .. ")"
	local out = { root .. "{" .. unit .. (if light ~= "" then ";" .. light else "") .. "}" }
	if dark ~= "" then
		table.insert(out, root .. ".ax-dark{" .. dark .. "}")
		table.insert(out, "." .. sheet.scope .. " .ax-force-dark{" .. dark .. "}")
		table.insert(out, "." .. sheet.scope .. " .ax-force-light{" .. light .. "}")
	end
	if not spec.bare then
		-- Fit: the pane's width in design px is its column count times Tern's cell width.
		for c = 1, M.MAX_COLS do
			table.insert(out, root .. ".ax-s" .. tostring(c) .. "{--ax-s:calc(" .. tostring(c) .. " * var(--sf-cw, 8px))}")
		end
		-- Manual zoom: a fixed page width, so 100% is one design px per CSS px.
		for i, z in M.ZOOMS do
			table.insert(out, root .. ".ax-zm" .. tostring(i) .. "{--ax-s:" .. M.nfmt(pageW * z) .. "px}")
		end
	end
	for _, rule in sheet.rules do
		table.insert(out, rule)
	end
	return table.concat(out, "\n")
end

-- The overview's sheet: every page shares one design-wide scope, so a declaration used by
-- several pages is written (and parsed by Tern) once. Pages differ only in their unit rule
-- (page widths differ); the zoom rules are omitted (the overview never zooms). `widths[i]` is
-- page i's design width.
function M.gridSheetText(sheet: Sheet, tokens: { [string]: any }?, widths: { number }): string
	local light, dark = tokenBlock(tokens)
	local scope = sheet.scope
	local root = ".ax-page." .. scope
	local out: { string } = {}
	if light ~= "" then
		table.insert(out, root .. "{" .. light .. "}")
	end
	if dark ~= "" then
		table.insert(out, root .. ".ax-dark{" .. dark .. "}")
		table.insert(out, "." .. scope .. " .ax-force-dark{" .. dark .. "}")
		table.insert(out, "." .. scope .. " .ax-force-light{" .. light .. "}")
	end
	-- Fit: the pane's width in design px is its column count times Tern's cell width.
	for c = 1, M.MAX_COLS do
		table.insert(out, root .. ".ax-s" .. tostring(c) .. "{--ax-s:calc(" .. tostring(c) .. " * var(--sf-cw, 8px))}")
	end
	for i, w in widths do
		table.insert(out, root .. "." .. scope .. "-u" .. tostring(i) .. "{--ax-u:calc(var(--ax-s) / " .. M.nfmt(math.max(1, w)) .. ")}")
	end
	for _, rule in sheet.rules do
		table.insert(out, rule)
	end
	return table.concat(out, "\n")
end

-- The literal value of a paint for one mode, for things CSS cannot re-theme (SVG paths).
function M.tokenLiteral(v: any, tokens: { [string]: any }?, mode: string): string?
	if type(v) ~= "string" then
		return M.firstColor(v)
	end
	if not M.isToken(v) then
		return v
	end
	local tok = tokens and tokens[string.sub(v, 2)]
	local val = if type(tok) == "table" then tok["$value"] else tok
	if type(val) == "table" then
		return cssValue(val[mode] or val.light or val.dark or "#000")
	elseif val ~= nil then
		return cssValue(val)
	end
	return nil
end

return M

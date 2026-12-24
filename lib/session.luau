--!strict
-- Preview state: which design is open, which page, zoom, theme, and the overlays.
-- Pure transitions; the block (host.luau) and the tests drive the same functions.

local css = require("./css")
local load = require("./load")

export type Loaded = load.Loaded

export type View = {
	page: number,
	zoomIx: number, -- the manual zoom ladder step, used while `fit` is false
	fit: boolean,
	dark: boolean,
}

export type Pick = { page: number, id: string, label: string, kind: string }

export type State = {
	path: string,
	base: string, -- directory of the design, for `asset` paths
	loaded: Loaded,
	view: View,
	sel: { page: number, node: string }?,
	overlay: string?, -- "pages", "picker", "help", "diags"
	filter: string,
	cursor: number,
	cols: number, -- the pane's width in cells, for fit
	grid: boolean, -- all pages at once, as a contact sheet
}

export type Saved = {
	path: string?,
	page: number?,
	zoom: number?,
	fit: boolean?,
	dark: boolean?,
	grid: boolean?,
}

local M = {}

M.MIN_ZOOM = 0.05
M.MAX_ZOOM = 4

-- Only seeds the first manual zoom step out of fit; the fit itself is exact (the sheet
-- uses the pane's own cell width). A cell is about 8 design px at the 13px design size.
M.CELL_PX = 8

local function clamp(v: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, v))
end

function M.dirname(path: string): string
	local i = string.find(path, "/[^/]*$")
	if i then
		return string.sub(path, 1, i - 1)
	end
	return "."
end

function M.basename(path: string): string
	return (string.match(path, "([^/]*)$")) or ""
end

-- The fitted scale of `width` design px in a pane `cols` cells wide, as a starting point for
-- manual zooming (the layout itself is scaled by CSS from the real cell width).
function M.fitZoom(pageWidth: number, cols: number): number
	if pageWidth <= 0 then
		return 1
	end
	local px = math.max(0, cols) * M.CELL_PX
	return clamp(px / pageWidth, M.MIN_ZOOM, 1)
end

function M.new(path: string, readFile: load.ReadFile, saved: Saved?, cols: number?): State
	local loaded = load.load(path, readFile)
	local state: State = {
		path = path,
		base = if path ~= "" then M.dirname(path) else "",
		loaded = loaded,
		view = { page = 1, zoomIx = M.indexOf(1), fit = true, dark = false },
		sel = nil,
		overlay = nil,
		filter = "",
		cursor = 1,
		cols = cols or 110,
		grid = saved ~= nil and saved.grid == true,
	}
	if saved then
		state.view.page = math.max(1, math.floor(tonumber(saved.page) or 1))
		state.view.zoomIx = M.indexOf(tonumber(saved.zoom) or 1)
		state.view.fit = saved.fit ~= false
		state.view.dark = saved.dark == true
	end
	state.view.page = math.min(state.view.page, #loaded.pages)
	if state.view.page < 1 then
		state.view.page = 1
	end
	return state
end

-- The ladder step at or below `z`, as a one-based index.
function M.indexOf(z: number): number
	local ix = 1
	for i, v in css.ZOOMS do
		if v <= z + 1e-9 then
			ix = i
		end
	end
	return ix
end

function M.zoomLabel(state: State): string
	if state.view.fit then
		return "fit"
	end
	local _, label = css.zoomStep(css.ZOOMS[state.view.zoomIx])
	return label
end

-- Re-reads the file; true when the document changed (and pages were replaced).
function M.reload(state: State, readFile: load.ReadFile): boolean
	-- Compare the content hash before parsing: a 2 MiB design costs a native hash per poll,
	-- not a decode, and stays inside a timer's budget.
	local ok, text = pcall(readFile, state.path)
	if not ok or type(text) ~= "string" then
		return false
	end
	local hash = load.hash(text)
	if hash == state.loaded.hash then
		return false
	end
	state.loaded = load.text(text, state.path, hash)
	state.view.page = math.min(state.view.page, math.max(1, #state.loaded.pages))
	return true
end

function M.page(state: State): any?
	return state.loaded.pages[state.view.page]
end

function M.zoomOf(state: State): number
	if not state.view.fit then
		return css.ZOOMS[state.view.zoomIx]
	end
	local page = M.page(state)
	return M.fitZoom(if page then page.width else 0, state.cols)
end

-- The ladder step a fit lands on: the page's scaled width at `cols` cells.
function M.fitIndex(state: State): number
	return math.max(1, M.indexOf(M.zoomOf(state)))
end

function M.zoomStep(state: State, dir: string)
	local ix = if state.view.fit then M.fitIndex(state) else state.view.zoomIx
	if state.view.fit then
		-- Leave fit at the neighbouring step: in goes to the first step above the fit.
		local seed = M.zoomOf(state)
		if dir == "in" then
			ix = math.min(#css.ZOOMS, ix + (if css.ZOOMS[ix] <= seed + 1e-9 then 1 else 0))
		else
			ix = math.max(1, ix - (if css.ZOOMS[ix] >= seed - 1e-9 then 1 else 0))
		end
	else
		ix = if dir == "in" then math.min(#css.ZOOMS, ix + 1) else math.max(1, ix - 1)
	end
	state.view.fit = false
	state.view.zoomIx = ix
end

function M.zoomFit(state: State)
	state.view.fit = true
end

function M.zoomReset(state: State)
	state.view.fit = false
	state.view.zoomIx = M.indexOf(1)
end

function M.setPage(state: State, page: number)
	local n = #state.loaded.pages
	if n == 0 then
		return
	end
	state.view.page = clamp(math.floor(page), 1, n)
end

function M.pageStep(state: State, dir: string)
	M.setPage(state, state.view.page + (if dir == "prev" then -1 else 1))
end

function M.toggleDark(state: State)
	state.view.dark = not state.view.dark
end

function M.toggleGrid(state: State)
	state.grid = not state.grid
end

-- Contact-sheet geometry: pages per row and each thumbnail's width in Tern cells.
-- Keeps a thumbnail near 30 cells wide, never more than four across.
function M.gridLayout(cols: number): (number, number)
	local c = math.max(8, math.floor(cols + 0.5))
	local perRow = clamp(math.floor((c - 4) / 30), 1, 4)
	local gap = 2
	local available = c - 4 - (perRow - 1) * gap
	return perRow, math.max(8, math.floor(available / perRow))
end

function M.saved(state: State): Saved
	return {
		path = state.path,
		page = state.view.page,
		zoom = css.ZOOMS[state.view.zoomIx],
		fit = state.view.fit,
		dark = state.view.dark,
		grid = state.grid,
	}
end

-- A node's short description for pickers and labels.
local function labelOf(node: any): string
	if type(node) ~= "table" then
		return "?"
	end
	local kind = tostring(node.kind)
	local function text(v: any): string?
		if type(v) == "string" then
			return v
		elseif type(v) == "table" then
			if type(v["$mock"]) == "string" then
				return v["$mock"]
			elseif v["$param"] ~= nil then
				return "{$param:" .. tostring(v["$param"]) .. "}"
			elseif v["$bind"] ~= nil then
				return "{" .. tostring(v["$bind"]) .. "}"
			end
		end
		return nil
	end
	if kind == "text" then
		local t = text(node.text)
		if t and t ~= "" then
			return "text · " .. t
		end
	elseif kind == "icon" then
		return "icon · " .. (text(node.name) or "?")
	elseif kind == "component" then
		return "component · " .. tostring(node.name) .. (if node.variant then "/" .. tostring(node.variant) else "")
	elseif kind == "part" then
		return "part · " .. tostring(node.part) .. (if node.variant then "/" .. tostring(node.variant) else "")
	elseif kind == "image" then
		return "image · " .. tostring(node.asset)
	end
	return kind
end

local function walk(nodes: { any }, page: number, out: { Pick })
	for _, node in nodes do
		if type(node) == "table" then
			table.insert(out, { page = page, id = tostring(node.id), label = labelOf(node), kind = tostring(node.kind) })
			if type(node.children) == "table" then
				walk(node.children, page, out)
			end
		end
	end
end

-- Every node of every page, in document order.
function M.allNodes(state: State): { Pick }
	local out: { Pick } = {}
	for i = 1, #state.loaded.pages do
		walk(state.loaded.pages[i].tree, i, out)
	end
	return out
end

-- Nodes whose id or label contains `filter`, case-insensitively; at most `limit`.
function M.filtered(state: State, limit: number?): { Pick }
	local q = string.lower(state.filter)
	local out: { Pick } = {}
	for _, pick in M.allNodes(state) do
		if q == "" or string.find(string.lower(pick.id), q, 1, true) or string.find(string.lower(pick.label), q, 1, true) then
			table.insert(out, pick)
			if limit and #out >= limit then
				break
			end
		end
	end
	return out
end

function M.select(state: State, pick: Pick)
	state.sel = { page = pick.page, node = pick.id }
	M.setPage(state, pick.page)
	state.overlay = nil
	state.filter = ""
	state.cursor = 1
end

function M.toggleOverlay(state: State, name: string)
	state.overlay = if state.overlay == name then nil else name
	state.filter = ""
	state.cursor = 1
end

function M.closeOverlay(state: State)
	state.overlay = nil
	state.filter = ""
end

-- Typing in the picker narrows it; the cursor stays inside the filtered list.
function M.typeInPicker(state: State, ch: string)
	state.filter = state.filter .. ch
	state.cursor = 1
end

function M.backspacePicker(state: State)
	state.filter = string.sub(state.filter, 1, -2)
	state.cursor = 1
end

function M.moveCursor(state: State, delta: number)
	local n = #M.filtered(state)
	if n == 0 then
		state.cursor = 1
		return
	end
	state.cursor = clamp(state.cursor + delta, 1, n)
end

return M

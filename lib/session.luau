--!strict
-- Preview state: which design is open, which page, zoom, theme, and the overlays.
-- Pure transitions; the block (host.luau) and the tests drive the same functions.

local load = require("./load")

export type Loaded = load.Loaded

export type View = {
	page: number,
	zoom: number, -- the manual factor, used while `fit` is false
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
}

export type Saved = {
	path: string?,
	page: number?,
	zoom: number?,
	fit: boolean?,
	dark: boolean?,
}

local M = {}

M.MIN_ZOOM = 0.05
M.MAX_ZOOM = 4

-- A cell is about 8 design px wide at the region's 13px design size; the design fits the
-- pane's width in cells. Exactness is not needed: the user can step the zoom.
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

-- Fits `width` design px into `cols` cells of the pane.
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
		view = { page = 1, zoom = 1, fit = true, dark = false },
		sel = nil,
		overlay = nil,
		filter = "",
		cursor = 1,
		cols = cols or 110,
	}
	if saved then
		state.view.page = math.max(1, math.floor(tonumber(saved.page) or 1))
		state.view.zoom = clamp(tonumber(saved.zoom) or 1, M.MIN_ZOOM, M.MAX_ZOOM)
		state.view.fit = saved.fit ~= false
		state.view.dark = saved.dark == true
	end
	state.view.page = math.min(state.view.page, #loaded.pages)
	if state.view.page < 1 then
		state.view.page = 1
	end
	return state
end

-- Re-reads the file; true when the document changed (and pages were replaced).
function M.reload(state: State, readFile: load.ReadFile): boolean
	local loaded = load.load(state.path, readFile)
	if loaded.hash == state.loaded.hash then
		return false
	end
	state.loaded = loaded
	state.view.page = math.min(state.view.page, math.max(1, #loaded.pages))
	return true
end

function M.page(state: State): any?
	return state.loaded.pages[state.view.page]
end

function M.zoomOf(state: State): number
	if not state.view.fit then
		return state.view.zoom
	end
	local page = M.page(state)
	return M.fitZoom(if page then page.width else 0, state.cols)
end

function M.zoomStep(state: State, dir: string)
	local z = M.zoomOf(state) * (if dir == "out" then 1 / 1.25 else 1.25)
	state.view.fit = false
	state.view.zoom = clamp(z, M.MIN_ZOOM, M.MAX_ZOOM)
end

function M.zoomFit(state: State)
	state.view.fit = true
end

function M.zoomReset(state: State)
	state.view.fit = false
	state.view.zoom = 1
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

function M.saved(state: State): Saved
	return {
		path = state.path,
		page = state.view.page,
		zoom = state.view.zoom,
		fit = state.view.fit,
		dark = state.view.dark,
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
	for i, page in state.loaded.pages do
		walk(page.tree, i, out)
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

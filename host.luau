--!strict
-- The preview block: state, view, keys, events, the file watcher and the kv hand-off the
-- window half uses to install the stylesheet.

local appview = require("./lib/appview")
local html_out = require("./lib/html_out")
local icons = require("./lib/icons")
local load = require("./lib/load")
local render = require("./lib/render")
local scan = require("./lib/scan")
local session = require("./lib/session")

load.setHash(tern.sha256)

local MAX_BYTES = 8 * 1024 * 1024
local WATCH_MS = 1000

local function readFile(path: string): string?
	local ok, text = pcall(tern.fs.read, path, MAX_BYTES)
	return if ok and type(text) == "string" then text else nil
end

local MIME: { [string]: string } = {
	png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif",
	webp = "image/webp", svg = "image/svg+xml",
}

local function readAsset(path: string): { string }?
	local ok, bytes = pcall(tern.fs.read, path, 24 * 1024 * 1024)
	if not ok or type(bytes) ~= "string" then
		return nil
	end
	local ext = string.lower(string.match(path, "%.([%w]+)$") or "")
	return { bytes, MIME[ext] or "application/octet-stream" }
end

icons.load(readFile)

type State = session.State & {
	timer: any?,
	pane: number?,
	blobs: { [string]: string }?,
}

local function abs(cx: any, path: string): string
	if string.sub(path, 1, 1) == "/" then
		return path
	end
	local base = cx.cwd or "."
	return base .. "/" .. path
end

local SHEETS = "sheets"

-- The panes this host still runs, by id; nil when the list is unavailable.
local function livePanes(): { [number]: boolean }?
	local ok, panes = pcall(tern.pane.list)
	if not ok or type(panes) ~= "table" then
		return nil
	end
	local live: { [number]: boolean } = {}
	for _, pane in panes do
		if type(pane.pane) == "number" then
			live[pane.pane] = true
		end
	end
	return live
end

-- Builds the page's stylesheet and hands it to the window half through the plugin's data
-- directory: the window only reads a file, so its timer stays far inside its budget.
local function publish(state: State)
	local key = tostring(state.pane or "")
	if key == "" or state.path == "" then
		return
	end
	local open = tern.kv.get("ax.open")
	if type(open) ~= "table" then
		open = {}
	end
	-- Host halves are the only writers of `ax.open`; dropping entries for closed panes keeps
	-- stale pane ids (and a restarted host's ids) from accumulating in the shared store.
	local live = livePanes()
	if live then
		local stale: { string } = {}
		for pane in open do
			local id = tonumber(pane)
			if id == nil or not live[id] then
				stale[#stale + 1] = pane
			end
		end
		for _, pane in stale do
			open[pane] = nil
		end
	end
	local entry: { [string]: any } = { path = state.path, page = state.view.page, dark = state.view.dark }
	local text: string? = nil
	local scope = ""
	if state.grid then
		text = appview.gridSheetText(state.loaded)
		scope = appview.gridScope(state.loaded)
	else
		text = appview.pageSheet(state.loaded, state.view.page)
		scope = appview.scopeOf(state.loaded, state.view.page)
	end
	if text and text ~= "" then
		local file = SHEETS .. "/" .. scope .. ".css"
		pcall(tern.fs.mkdir, tern.plugin.data .. "/" .. SHEETS)
		local wrote, err = pcall(tern.fs.write, tern.plugin.data .. "/" .. file, text)
		if wrote then
			entry.sheet = file
			entry.rev = tern.sha256(text)
		else
			tern.log.warn("axiom: cannot write the stylesheet: " .. tostring(err))
		end
	end
	open[key] = entry
	tern.kv.set("ax.open", open)
end

local function startWatch(state: State, cx: any)
	local function tick()
		if state.timer == nil then
			return
		end
		-- A block has no close event: stop once `state.pane` leaves the host's pane list.
		-- `tern.pane.list` reports panes as `pane.pane` (an unknown list keeps the watch alive).
		local live = livePanes()
		if live and (state.pane == nil or not live[state.pane]) then
			state.timer = nil
			return
		end
		local ok, err = pcall(function()
			if state.path ~= "" and session.reload(state, readFile) then
				publish(state)
				cx:render()
			end
		end)
		if not ok then
			tern.log.warn("axiom: design watch failed: " .. tostring(err))
		end
		state.timer = tern.timer(WATCH_MS, tick)
	end
	state.timer = tern.timer(WATCH_MS, tick)
end

-- Writes the current page as a self-contained HTML file beside the design, assets inlined.
local function exportHtml(state: State): (string?, string?)
	local page = session.page(state)
	if not page then
		return nil, "no page to export"
	end
	local function assetUrl(rel: string): string?
		local path = if string.sub(rel, 1, 1) == "/" then rel else state.base .. "/" .. rel
		local bytes = readFile(path)
		if not bytes then
			return nil
		end
		local ext = string.lower(string.match(path, "%.([%w]+)$") or "")
		local mime = MIME[ext] or "application/octet-stream"
		local ok, b64 = pcall(function(): string
			return tern.base64.encode(bytes)
		end)
		if not ok or type(b64) ~= "string" then
			return nil
		end
		return "data:" .. mime .. ";base64," .. b64
	end
	local root = render.page(page, {
		tokens = state.loaded.doc and state.loaded.doc.tokens,
		icon = function(name: string?): string?
			return icons.inner(name)
		end,
		theme = if state.view.dark then "dark" else "light",
		diag = {},
		path = "/pages/" .. tostring(state.view.page),
	})
	local html = html_out.page(root, {
		scope = appview.scopeOf(state.loaded, state.view.page),
		pageW = page.width,
		tokens = state.loaded.doc and state.loaded.doc.tokens,
		dark = state.view.dark,
		zoom = 1,
		assetUrl = assetUrl,
	})
	local outPath = string.gsub(state.path, "%.ax$", "") .. "." .. tostring(page.id) .. ".html"
	local ok, err = pcall(tern.fs.write, outPath, html)
	if not ok then
		return nil, "cannot write " .. outPath .. ": " .. tostring(err)
	end
	return outPath, nil
end

local function apiFor(state: State, cx: any): appview.Api
	return {
		ui = tern.ui,
		icon = function(name: string?): string?
			return icons.inner(name)
		end,
		blob = function(bytes: string, mime: string): string
			local cache: { [string]: string }
			if state.blobs then
				cache = state.blobs
			else
				cache = {}
				state.blobs = cache
			end
			local hash = tern.sha256(bytes)
			local id = cache[hash]
			if id == nil then
				id = cx:blob(bytes, mime)
				cache[hash] = id
			end
			return id
		end,
		asset = readAsset,
	}
end

tern.block.define("preview", {
	init = function(cx: any, args: { string }, saved: any)
		local path = if type(args) == "table" and #args > 0 then tostring(args[1]) else ""
		if path == "" and type(saved) == "table" and type(saved.path) == "string" then
			path = saved.path
		end
		if path ~= "" then
			path = abs(cx, path)
		end
		local state: State = session.new(path, readFile, if type(saved) == "table" then saved else nil, cx.cols) :: any
		state.pane = cx.pane
		publish(state)
		startWatch(state, cx)
		return state
	end,

	view = function(state: State, cx: any)
		state.cols = cx.cols
		return appview.build(state, apiFor(state, cx))
	end,

	title = function(state: State): string?
		local base = session.basename(state.path)
		if base == "" then
			return "Axiom"
		end
		return "Axiom · " .. base
	end,


	resize = function(state: State, cols: number, _rows: number, _cx: any)
		state.cols = cols
	end,

	save = function(state: State)
		return session.saved(state)
	end,

	event = function(state: State, ev: any, cx: any)
		local act = tostring(ev.act or "")
		local value = tostring(ev.value or "")
		if act == "ax-page" then
			session.pageStep(state, value)
			state.grid = false
			publish(state)
		elseif act == "ax-grid" then
			session.toggleGrid(state)
			publish(state)
		elseif act == "ax-openpage" then
			local page = tonumber(value)
			if page then
				session.setPage(state, page)
				state.grid = false
				publish(state)
			end
		elseif act == "ax-zoom" then
			if value == "in" or value == "out" then
				session.zoomStep(state, value)
			elseif value == "fit" then
				session.zoomFit(state)
			elseif value == "reset" then
				session.zoomReset(state)
			end
		elseif act == "ax-theme" then
			session.toggleDark(state)
		elseif act == "ax-picker" then
			session.toggleOverlay(state, "picker")
		elseif act == "ax-diags" then
			session.toggleOverlay(state, "diags")
		elseif act == "ax-help" then
			session.toggleOverlay(state, "help")
		elseif act == "ax-close" then
			session.closeOverlay(state)
		elseif act == "ax-pick" then
			local index = tonumber(value)
			if index then
				local picks = session.filtered(state, 300)
				local pick = picks[index + 1]
				if pick then
					session.select(state, pick)
					state.grid = false
					publish(state)
				end
			end
		elseif act == "ax-reload" then
			if session.reload(state, readFile) then
				publish(state)
			end
		elseif act == "ax-export" then
			local out, err = exportHtml(state)
			if out then
				cx:toast("success", "Axiom: exported " .. out)
				cx:open("file://" .. out)
			else
				cx:toast("error", "Axiom: " .. tostring(err))
			end
		end
	end,

	key = function(state: State, key: any, _cx: any)
		local name = key.name
		if state.overlay == "picker" then
			if name == "escape" then
				session.closeOverlay(state)
				return true
			elseif name == "up" then
				session.moveCursor(state, -1)
				return true
			elseif name == "down" then
				session.moveCursor(state, 1)
				return true
			elseif name == "enter" then
				local picks = session.filtered(state, 300)
				local pick = picks[state.cursor]
				if pick then
					session.select(state, pick)
					publish(state)
				end
				return true
			elseif name == "backspace" then
				session.backspacePicker(state)
				return true
			elseif not key.ctrl and not key.meta and not key.alt and type(key.text) == "string" and #key.text > 0 then
				session.typeInPicker(state, key.text :: string)
				return true
			end
			return false
		end
		if state.overlay then
			if name == "escape" then
				session.closeOverlay(state)
				return true
			end
			return false
		end
		if name == "+" or name == "=" then
			session.zoomStep(state, "in")
		elseif name == "-" then
			session.zoomStep(state, "out")
		elseif name == "0" then
			session.zoomFit(state)
		elseif name == "1" then
			session.zoomReset(state)
		elseif name == "[" then
			session.pageStep(state, "prev")
			state.grid = false
			publish(state)
		elseif name == "]" then
			session.pageStep(state, "next")
			state.grid = false
			publish(state)
		elseif name == "d" then
			session.toggleDark(state)
		elseif name == "o" then
			session.toggleGrid(state)
			publish(state)
		elseif name == "p" then
			session.toggleOverlay(state, "picker")
		elseif name == "g" then
			session.toggleOverlay(state, "diags")
		elseif name == "?" then
			session.toggleOverlay(state, "help")
		elseif name == "r" then
			if session.reload(state, readFile) then
				publish(state)
			end
		else
			return false
		end
		return true
	end,
})

-- The design panel: every .ax under the folder it was opened for (its `.pen` folder when it has one),
-- chosen with ↑↓ and opened with ↵ or a double-click. Opening goes through the window's `route.open`,
-- so the window half claims it like any other .ax open (and makes it the watched design).
type Panel = {
	root: string, -- the folder the panel was opened for
	dir: string, -- the folder listed: `root/.pen` when it exists, else `root`
	files: { scan.Entry },
	truncated: boolean,
	cursor: number, -- 1-based index into `files`
}

local PANEL_COLS = {
	{ id = "name", head = "Design", grow = 1, truncate = "end" },
	{ id = "rel", head = "Path", grow = 2, truncate = "start", mono = true },
}

local function listDir(path: string): { string }?
	local ok, names = pcall(tern.fs.list, path)
	return if ok and type(names) == "table" then names else nil
end

-- `tern.fs` resolves a relative path against the plugin dir, and `route.open` wants an absolute one:
-- a root that is neither is not scanned.
local function isAbsolute(path: string): boolean
	return string.sub(path, 1, 1) == "/" or string.match(path, "^%a:[/\\]") ~= nil
end

-- `table.insert` is ambiguous for the untyped `tern.ui` nodes under `--!strict`.
local function push(list: { any }, node: any)
	list[#list + 1] = node
end

local function rescan(state: Panel)
	state.dir = state.root
	state.files = {}
	state.truncated = false
	if not isAbsolute(state.root) then
		return
	end
	local res = scan.scan(state.root, listDir)
	state.dir = res.root
	state.files = res.files
	state.truncated = res.truncated
	if state.cursor > #state.files then
		state.cursor = math.max(1, #state.files)
	end
end

tern.block.define("designs", {
	init = function(cx: any, args: { string }, saved: any)
		local root = if type(args) == "table" and #args > 0 then tostring(args[1]) else ""
		if root == "" and type(saved) == "table" and type(saved.root) == "string" then
			root = saved.root
		end
		if root == "" and type(cx.cwd) == "string" then
			root = cx.cwd
		end
		local state: Panel = { root = root, dir = root, files = {}, truncated = false, cursor = 1 }
		if type(saved) == "table" and type(saved.cursor) == "number" then
			state.cursor = math.max(1, math.floor(saved.cursor))
		end
		rescan(state)
		return state
	end,

	view = function(state: Panel, _cx: any)
		local ui = tern.ui
		local head: { any } = { ui.span("AX designs", "strong") }
		if isAbsolute(state.dir) then
			push(head, ui.span(" · " .. state.dir, "muted"))
		end
		local body: { any } = {}
		if not isAbsolute(state.root) then
			push(body, ui.text({ ui.span("No folder to scan: focus a pane in the project and open the panel again.", "muted") }))
		elseif #state.files == 0 then
			push(body, ui.text({ ui.span("No .ax design under this folder.", "muted") }))
		else
			local rows: { any } = {}
			for i, entry in state.files do
				rows[i] = { id = tostring(i), cells = { { ui.span(entry.name, "strong") }, { ui.span(entry.rel, "muted") } } }
			end
			push(body, ui.table(PANEL_COLS, rows, {
				selectable = true,
				selected = tostring(state.cursor),
				empty = { ui.span("No .ax design under this folder.", "muted") },
			}))
			if state.truncated then
				push(body, ui.text({ ui.span("Showing the first " .. tostring(#state.files) .. " designs; the folder has more.", "warning") }))
			end
		end
		return {
			main = ui.col({ ui.card(head, body, { icon = "palette" }) }),
			dock = ui.col({
				ui.text({
					ui.span("↑↓", "key"),
					ui.span(" select  ", "muted"),
					ui.span("↵", "key"),
					ui.span(" open  ", "muted"),
					ui.span("r", "key"),
					ui.span(" rescan", "muted"),
				}),
			}),
		}
	end,

	title = function(state: Panel): string?
		return if #state.files > 0 then "AX Designs · " .. tostring(#state.files) else "AX Designs"
	end,

	event = function(state: Panel, ev: any, cx: any)
		local index = tonumber(ev.item)
		if index == nil or state.files[index] == nil then
			return
		end
		if ev.ev == "select" then
			state.cursor = index
		elseif ev.ev == "activate" then
			state.cursor = index
			cx:open(state.files[index].path)
		end
	end,

	key = function(state: Panel, key: any, cx: any)
		local name = key.name
		if name == "up" then
			if state.cursor <= 1 then
				return false
			end
			state.cursor -= 1
		elseif name == "down" then
			if state.cursor >= #state.files then
				return false
			end
			state.cursor += 1
		elseif name == "enter" then
			local entry = state.files[state.cursor]
			if entry == nil then
				return false
			end
			cx:open(entry.path)
		elseif name == "r" and not key.ctrl and not key.alt and not key.meta then
			rescan(state)
		else
			return false
		end
		return true
	end,

	save = function(state: Panel)
		return { root = state.root, cursor = state.cursor }
	end,
})

--!strict
-- The preview block: state, view, keys, events, the file watcher and the kv hand-off the
-- window half uses to install the stylesheet.

local appview = require("./lib/appview")
local html_out = require("./lib/html_out")
local icons = require("./lib/icons")
local json = require("./lib/json")
local load = require("./lib/load")
local render = require("./lib/render")
local scan = require("./lib/scan")
local session = require("./lib/session")
local tern_out = require("./lib/tern_out")

load.setHash(tern.sha256)
if type(tern.json) == "table" and type(tern.json.decode) == "function" then
	json.setDecode(tern.json.decode)
end

local MAX_BYTES = 8 * 1024 * 1024
local MAX_ASSET = 24 * 1024 * 1024
local WATCH_MS = 1000

local function readFile(path: string): string?
	local ok, text = pcall(tern.fs.read, path, MAX_BYTES)
	return if ok and type(text) == "string" then text else nil
end

local MIME: { [string]: string } = {
	png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif",
	webp = "image/webp", svg = "image/svg+xml",
}

-- Reads an asset with its MIME type; used by image nodes and HTML export.
local function readAsset(path: string): (string?, string?)
	local ok, bytes = pcall(tern.fs.read, path, MAX_ASSET)
	if not ok or type(bytes) ~= "string" then
		return nil, nil
	end
	local ext = string.lower(string.match(path, "%.([%w]+)$") or "")
	return bytes, MIME[ext] or "application/octet-stream"
end

icons.load(readFile)

type RenderCache = {
	key: string,
	sheet: any,
	text: string,
	scope: string,
	rev: string,
	node: any?,
	nodes: { [number]: any }?,
}

type State = session.State & {
	pane: number?,
	cx: any?,
	blobs: { [string]: string }?,
	assets: { [string]: any }?, -- asset path -> false or { blob, w, h }
	renderCache: RenderCache?,
	written: { [string]: string }?, -- sheet file -> revision already on disk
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

-- Loads and caches image assets per design generation; a reload clears the cache so an
-- asset update is picked up while scrolling, zooming and theming stay free of disk reads.
local function apiFor(state: State, cx: any): appview.Api
	local function blob(bytes: string, mime: string): string
		local cache = state.blobs
		if not cache then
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
	end
	local function asset(path: string): any
		local cache = state.assets
		if not cache then
			cache = {}
			state.assets = cache
		end
		local hit = cache[path]
		if hit ~= nil then
			return if hit == false then nil else hit
		end
		local bytes, mime = readAsset(path)
		if not bytes or not mime then
			cache[path] = false
			return nil
		end
		local id = blob(bytes, mime)
		local w, h = tern_out.imageSize(bytes)
		local result: any = { blob = id, w = w, h = h }
		cache[path] = result
		return result
	end
	return {
		ui = tern.ui,
		icon = function(name: string?): string?
			return icons.inner(name)
		end,
		svg = function(name: string?): string?
			return icons.svg(name)
		end,
		blob = blob,
		asset = asset,
	}
end

local function invalidateCaches(state: State)
	state.blobs = nil
	state.assets = nil
	state.renderCache = nil
end

-- Builds the page (or overview) VNode nodes, its sheet and text once; publish and view share
-- the same render so an action does not traverse and class-encode the page twice.
local function ensureRender(state: State, cx: any): RenderCache?
	if state.path == "" or not state.loaded.ok then
		return nil
	end
	local key = state.loaded.hash .. (if state.grid then ":grid" else ":p" .. tostring(state.view.page))
	local cached = state.renderCache
	if cached and cached.key == key then
		return cached
	end
	local api = apiFor(state, cx)
	if state.grid then
		local sheet, nodes = appview.gridPages(state.loaded, api, state.base)
		local text = appview.gridText(state.loaded, sheet)
		if not text or text == "" then
			state.renderCache = nil
			return nil
		end
		cached = {
			key = key, sheet = sheet, nodes = nodes, text = text,
			scope = appview.gridScope(state.loaded), rev = tern.sha256(text),
		}
	else
		local sheet, node = appview.sheetFor(state.loaded, state.view.page, api, state.base)
		local text = if sheet then appview.pageText(state.loaded, state.view.page, sheet) else nil
		if not sheet or not node or not text or text == "" then
			state.renderCache = nil
			return nil
		end
		cached = {
			key = key, sheet = sheet, node = node, text = text,
			scope = appview.scopeOf(state.loaded, state.view.page), rev = tern.sha256(text),
		}
	end
	state.renderCache = cached
	return cached
end

-- Hands the current sheet to the window half through the plugin's data directory and kv;
-- an unchanged sheet file is not written again.
local function publish(state: State, cx: any)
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
	local cached = ensureRender(state, cx)
	if cached then
		local file = SHEETS .. "/" .. cached.scope .. ".css"
		local full = tern.plugin.data .. "/" .. file
		local written = state.written
		if not written then
			written = {}
			state.written = written
		end
		if written[file] ~= cached.rev or not tern.fs.exists(full) then
			pcall(tern.fs.mkdir, tern.plugin.data .. "/" .. SHEETS)
			local wrote, err = pcall(tern.fs.write, full, cached.text)
			if wrote then
				written[file] = cached.rev
			else
				tern.log.warn("axiom: cannot write the stylesheet: " .. tostring(err))
			end
		end
		if written[file] == cached.rev then
			entry.sheet = file
			entry.rev = cached.rev
		end
	end
	open[key] = entry
	tern.kv.set("ax.open", open)
end

-- One poll timer per design path on this host; every open preview of the same file shares
-- the read, hash and parse result instead of polling the same bytes per block.
type WatchEntry = {
	path: string,
	hash: string,
	loaded: load.Loaded,
	states: { [number]: State },
	timer: any?,
}

local watches: { [string]: WatchEntry } = {}

local function stopWatch(entry: WatchEntry)
	if entry.timer then
		pcall(function()
			entry.timer.cancel()
		end)
		entry.timer = nil
	end
	if watches[entry.path] == entry then
		watches[entry.path] = nil
	end
end

local function watchTick(entry: WatchEntry)
	if watches[entry.path] ~= entry then
		return
	end
	local live = livePanes()
	if live then
		for pane in entry.states do
			if not live[pane] then
				entry.states[pane] = nil
			end
		end
	end
	local any = false
	for _ in entry.states do
		any = true
		break
	end
	if not any then
		stopWatch(entry)
		return
	end
	local ok, err = pcall(function()
		local text = readFile(entry.path)
		if text == nil then
			return
		end
		local hash = load.hash(text)
		if hash == entry.hash then
			return
		end
		local loaded = load.text(text, entry.path, hash)
		entry.hash = hash
		entry.loaded = loaded
		for _, state in entry.states do
			state.loaded = loaded
			state.view.page = math.min(state.view.page, math.max(1, #loaded.pages))
			invalidateCaches(state)
			publish(state, state.cx)
			state.cx:render()
		end
	end)
	if not ok then
		tern.log.warn("axiom: design watch failed: " .. tostring(err))
	end
	if watches[entry.path] == entry then
		entry.timer = tern.timer(WATCH_MS, function()
			watchTick(entry)
		end)
	end
end

local function startWatch(state: State, _cx: any)
	if state.path == "" then
		return
	end
	local entry = watches[state.path]
	if not entry then
		entry = { path = state.path, hash = state.loaded.hash, loaded = state.loaded, states = {}, timer = nil }
		watches[state.path] = entry
		entry.timer = tern.timer(WATCH_MS, function()
			watchTick(entry)
		end)
	elseif entry.loaded ~= nil and entry.loaded.hash == state.loaded.hash then
		state.loaded = entry.loaded
	end
	if state.pane then
		entry.states[state.pane] = state
	end
end

-- Writes the current page as a self-contained HTML file beside the design, assets inlined.
local function exportHtml(state: State): (string?, string?)
	local page = session.page(state)
	if not page then
		return nil, "no page to export"
	end
	local function assetUrl(rel: string): string?
		local path = if string.sub(rel, 1, 1) == "/" then rel else state.base .. "/" .. rel
		local bytes, mime = readAsset(path)
		if not bytes or not mime then
			return nil
		end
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
		svg = function(name: string?): string?
			return icons.svg(name)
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
	local outPath = string.gsub(state.path, "%.[aA][xX]$", "") .. "." .. tostring(page.id) .. ".html"
	local ok, err = pcall(tern.fs.write, outPath, html)
	if not ok then
		return nil, "cannot write " .. outPath .. ": " .. tostring(err)
	end
	return outPath, nil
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
		state.cx = cx
		publish(state, cx)
		startWatch(state, cx)
		return state
	end,

	view = function(state: State, cx: any)
		state.cols = cx.cols
		local cached = ensureRender(state, cx)
		return appview.build(state, apiFor(state, cx), cached)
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
			publish(state, cx)
		elseif act == "ax-grid" then
			session.toggleGrid(state)
			publish(state, cx)
		elseif act == "ax-openpage" then
			local page = tonumber(value)
			if page then
				session.setPage(state, page)
				state.grid = false
				publish(state, cx)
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
					publish(state, cx)
				end
			end
		elseif act == "ax-reload" then
			invalidateCaches(state)
			if session.reload(state, readFile) then
				publish(state, cx)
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

	key = function(state: State, key: any, cx: any)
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
					publish(state, cx)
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
			publish(state, cx)
		elseif name == "]" then
			session.pageStep(state, "next")
			state.grid = false
			publish(state, cx)
		elseif name == "d" then
			session.toggleDark(state)
		elseif name == "o" then
			session.toggleGrid(state)
			publish(state, cx)
		elseif name == "p" then
			session.toggleOverlay(state, "picker")
		elseif name == "g" then
			session.toggleOverlay(state, "diags")
		elseif name == "?" then
			session.toggleOverlay(state, "help")
		elseif name == "r" then
			invalidateCaches(state)
			if session.reload(state, readFile) then
				publish(state, cx)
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

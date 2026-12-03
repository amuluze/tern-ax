--!strict
-- The preview block: state, view, keys, events, the file watcher and the kv hand-off the
-- window half uses to install the stylesheet.

local appview = require("./lib/appview")
local html_out = require("./lib/html_out")
local icons = require("./lib/icons")
local load = require("./lib/load")
local render = require("./lib/render")
local session = require("./lib/session")

load.setHash(tern.sha256)

local MAX_BYTES = 8 * 1024 * 1024
local WATCH_MS = 1500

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
	local entry: { [string]: any } = { path = state.path, page = state.view.page, dark = state.view.dark }
	local text: string? = nil
	local scope = ""
	if state.grid then
		text = appview.pagesSheet(state.loaded)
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
		local alive = false
		if state.pane then
			for _, pane in tern.pane.list() do
				if pane.id == state.pane then
					alive = true
					break
				end
			end
		end
		if not alive then
			state.timer = nil
			return
		end
		if state.path ~= "" and session.reload(state, readFile) then
			publish(state)
			cx:render()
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

--!strict
-- The preview block: state, view, keys, events, the file watcher and the kv hand-off the
-- window half uses to install the stylesheet.

local appview = require("./lib/appview")
local icons = require("./lib/icons")
local session = require("./lib/session")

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

-- Tells the window half which design this pane shows, so it can install the CSS.
local function publish(state: State)
	local key = tostring(state.pane or "")
	if key == "" then
		return
	end
	local open = tern.kv.get("ax.open")
	if type(open) ~= "table" then
		open = {}
	end
	open[key] = { path = state.path, page = state.view.page, dark = state.view.dark }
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

	event = function(state: State, ev: any, _cx: any)
		local act = tostring(ev.act or "")
		local value = tostring(ev.value or "")
		if act == "ax-page" then
			session.pageStep(state, value)
			publish(state)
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
					publish(state)
				end
			end
		elseif act == "ax-reload" then
			if session.reload(state, readFile) then
				publish(state)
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
			publish(state)
		elseif name == "]" then
			session.pageStep(state, "next")
			publish(state)
		elseif name == "d" then
			session.toggleDark(state)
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

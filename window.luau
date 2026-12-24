--!strict
-- The window half: installs the previews' stylesheets (plugin sheets are window-global),
-- routes .ax files into the block, and offers the palette commands.

local POLL_MS = 500
local MAX_SHEET = 4 * 1024 * 1024
local WATCH_MS = 1600
local MAX_DESIGN = 8 * 1024 * 1024
local WATCH_FILE = tern.plugin.data .. "/watch"

local PANEL = "ax.designs"
local PANEL_CMD = "plugin.ax.panel"

-- Per pane: the sheet text of the last successful read and its revision. Each live preview
-- gets a reusable named sheet slot, so one pane's update does not re-parse every other
-- preview's CSS, and closed panes free their slot without leaving sheets behind.
local sheetCache: { [string]: { rev: string, file: string, text: string, failed: boolean? } } = {}
local slotOf: { [string]: number } = {}
local slotSig: { [number]: string } = {}
local nextSlot = 1

local function readSheet(rel: string): (string, boolean)
	local ok, text = pcall(tern.fs.read, tern.plugin.data .. "/" .. rel, MAX_SHEET)
	if ok and type(text) == "string" then
		return text, true
	end
	return "", false
end

local function slotName(slot: number): string
	return "pane-" .. tostring(slot)
end

local function freeSlot(key: string)
	local slot = slotOf[key]
	if slot == nil then
		return
	end
	slotOf[key] = nil
	slotSig[slot] = nil
	if slot < nextSlot then
		nextSlot = slot
	end
	tern.css(slotName(slot), "")
end

local function assignSlot(key: string): number
	local slot = slotOf[key]
	if slot ~= nil then
		return slot
	end
	while slotSig[nextSlot] ~= nil do
		nextSlot += 1
	end
	slot = nextSlot
	slotOf[key] = slot
	nextSlot += 1
	return slot
end

local function install(cx: any)
	local open = tern.kv.get("ax.open")
	local want: { [string]: { file: string, rev: string } } = {}
	if type(open) == "table" then
		for pane, info in open do
			local id = tonumber(pane) or pane
			local key = tostring(id)
			if type(info) == "table" and type(info.sheet) == "string" then
				local ok, found = pcall(function()
					return cx.session:pane(id)
				end)
				if ok and type(found) == "table" and found.block == "ax.preview" then
					want[key] = {
						file = info.sheet :: string,
						rev = if type(info.rev) == "string" then info.rev :: string else "",
					}
				end
			end
		end
	end
	for key in sheetCache do
		if want[key] == nil then
			sheetCache[key] = nil
		end
	end
	local stale: { string } = {}
	for key in slotOf do
		if want[key] == nil then
			stale[#stale + 1] = key
		end
	end
	for _, key in stale do
		freeSlot(key)
	end
	local keys: { string } = {}
	for key in want do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	for _, key in keys do
		local w = want[key]
		local cache = sheetCache[key]
		if cache == nil or cache.failed or cache.file ~= w.file or cache.rev ~= w.rev then
			local text, ok = readSheet(w.file)
			cache = { rev = w.rev, file = w.file, text = text, failed = not ok }
			sheetCache[key] = cache
		end
		local slot = assignSlot(key)
		local sig = w.file .. ":" .. w.rev .. (if cache.failed then ":!" else "")
		if slotSig[slot] ~= sig then
			slotSig[slot] = sig
			local text = if cache.failed then "" else cache.text
			tern.css(slotName(slot), text)
			if not cache.failed then
				tern.log.debug("axiom: stylesheet installed:", #text, "bytes")
			end
		end
	end
end

local function currentSheetText(): string
	local keys: { string } = {}
	for key, cache in sheetCache do
		if not cache.failed and cache.text ~= "" then
			keys[#keys + 1] = key
		end
	end
	table.sort(keys)
	local parts: { string } = {}
	for _, key in keys do
		parts[#parts + 1] = sheetCache[key].text
	end
	return table.concat(parts, "\n")
end

local running: any = nil

-- Whether this window still shows any preview pane; an unknown answer keeps polling.
local function hasPreviewPane(cx: any): boolean
	local ok, panes = pcall(function()
		return cx.session:panes()
	end)
	if not ok or type(panes) ~= "table" then
		return true
	end
	for _, pane in panes do
		if pane.block == "ax.preview" then
			return true
		end
	end
	return false
end

local function startPolling(cx: any)
	if running then
		return
	end
	local function tick(fresh: any)
		if not running then
			return
		end
		local alive: any = fresh or cx
		local done, err = pcall(install, alive)
		if not done then
			tern.log.warn("axiom: stylesheet install failed: " .. tostring(err))
		end
		if hasPreviewPane(alive) then
			running = tern.timer(POLL_MS, tick)
		else
			running = nil
		end
	end
	running = tern.timer(POLL_MS, tick)
end

local startWatch: any = nil

tern.on("window_start", function(cx)
	startPolling(cx)
	install(cx)
	if startWatch then
		(startWatch :: any)(cx)
	end
end)

-- A reload builds this half from scratch without a window_start: install right after it
-- and restart the polls (idempotent when window_start already ran).
tern.timer(80, function(fresh: any)
	if not fresh then
		return
	end
	local done, err = pcall(function()
		startPolling(fresh)
		install(fresh)
		if startWatch then
			(startWatch :: any)(fresh)
		end
	end)
	if not done then
		tern.log.warn("axiom: first install failed: " .. tostring(err))
	end
end)

tern.on("pane_created", function(_, cx)
	startPolling(cx)
	install(cx)
end)
tern.on("pane_closed", function(_, cx)
	install(cx)
end)

-- A design is watched by polling its bytes: Tern exposes no arbitrary-file watch API.
-- The path lives in the plugin data directory, not kv: a preview's host half writes
-- `ax.open` and may race a kv cache, while this file is only touched by the window half.
local watchRunning = false
local watchTimer: any = nil
local watchPath: string? = nil
local watchHash: string? = nil
local watchCx: any = nil

local function readWatchPath(): string?
	local ok, text = pcall(tern.fs.read, WATCH_FILE, 4096)
	if ok and type(text) == "string" then
		local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
		if trimmed ~= "" then
			return trimmed
		end
	end
	-- Migrate the 0.2.2 kv key if it is still there.
	local legacy = tern.kv.get("ax.watch")
	if type(legacy) == "string" and legacy ~= "" then
		pcall(tern.fs.write, WATCH_FILE, legacy .. "\n")
		return legacy
	end
	return nil
end

local function writeWatchPath(path: string)
	local ok, err = pcall(tern.fs.write, WATCH_FILE, path .. "\n")
	if not ok then
		tern.log.warn("axiom: cannot write the watch path: " .. tostring(err))
	end
end

local function clearWatchPath()
	pcall(tern.fs.remove, WATCH_FILE)
	pcall(tern.kv.set, "ax.watch", nil)
end

local function designHash(path: string): string?
	local ok, text = pcall(tern.fs.read, path, MAX_DESIGN)
	if not ok or type(text) ~= "string" then
		return nil
	end
	local hashed, hash = pcall(tern.sha256, text)
	if hashed and type(hash) == "string" then
		return hash
	end
	return nil
end

local function isOpen(cx: any, path: string): boolean
	local open = tern.kv.get("ax.open")
	if type(open) ~= "table" then
		return false
	end
	for pane, info in open do
		if type(info) == "table" and info.path == path then
			local id = tonumber(pane) or pane
			local ok, found = pcall(function()
				local p = cx.session:pane(id)
				return p ~= nil and p.block == "ax.preview"
			end)
			if ok and found then
				return true
			end
		end
	end
	return false
end

local function stopWatch()
	watchRunning = false
	if watchTimer then
		pcall(function()
			watchTimer.cancel()
		end)
		watchTimer = nil
	end
end

local function watchTick(fresh: any)
	if not watchRunning then
		return
	end
	local live: any = fresh or watchCx
	local keep = true
	local function step(cx: any)
		local path = readWatchPath()
		if path == nil then
			watchPath, watchHash = nil, nil
			keep = false
			return
		end
		-- An open preview reloads through its host block watcher, so the window half must
		-- not read and hash the whole design on the UI thread every tick.
		if isOpen(cx, path) then
			watchPath, watchHash = path, nil
			return
		end
		if path ~= watchPath then
			watchPath, watchHash = path, designHash(path)
			return
		end
		local hash = designHash(path)
		if hash == nil then
			return
		end
		if watchHash == nil then
			watchHash = hash
			return
		end
		if hash == watchHash then
			return
		end
		watchHash = hash
		local pane = cx:new_block("ax.preview", { path }, "beside", { focus = false })
		if pane then
			startPolling(cx)
			cx:toast("info", "Axiom: opened " .. path)
		else
			cx:toast("error", "Axiom: cannot open " .. path)
		end
	end
	local ok, err = pcall(step, live)
	if not ok then
		tern.log.warn("axiom: design watch failed: " .. tostring(err))
	end
	if watchRunning and keep then
		watchTimer = tern.timer(WATCH_MS, watchTick)
	else
		stopWatch()
	end
end

local function startWatchTimer(cx: any)
	watchCx = cx
	if watchRunning or readWatchPath() == nil then
		return
	end
	watchRunning = true
	watchTimer = tern.timer(WATCH_MS, watchTick)
end

startWatch = function(cx: any)
	startWatchTimer(cx)
end

local function absolute(cx: any, text: string): string
	if string.sub(text, 1, 1) == "/" then
		return text
	end
	local pane: any = cx.session:pane("@focused")
	local cwd: string = if pane and pane.cwd then tostring(pane.cwd) else ""
	return if cwd ~= "" then cwd .. "/" .. text else text
end

-- Case-insensitive `.ax` match; the panel scan already accepts `.AX`.
local function isAx(path: string): boolean
	return string.match(string.lower(path), "%.ax$") ~= nil
end

local function watchDesign(cx: any, path: string)
	writeWatchPath(path)
	watchPath, watchHash = nil, nil
	startWatchTimer(cx)
end

-- Every .ax a file open reaches shows in a preview beside it, and becomes the watched design.
tern.route.open(function(req, cx)
	if isAx(req.path) then
		watchDesign(cx, tostring(req.path))
		startPolling(cx)
		return { block = "ax.preview", args = { tostring(req.path) } } :: any
	end
	return nil
end)

-- A design chosen in a panel (its host half's `cx:open`) takes over the panel's pane for good: the
-- preview opens beside the panel and the panel closes, so the cut collapses onto its slot and no
-- new split remains.
tern.route.link(function(link, cx)
	local path = tostring(link.url)
	if not isAx(path) then
		return nil
	end
	-- A link in a terminal names its pane and is not a panel's open; only an open naming no pane
	-- falls back to the focused block.
	local pane: number? = if link.pane ~= nil then link.pane else cx.session:focused()
	local info = if pane ~= nil then cx.session:pane(pane) else nil
	if info == nil or info.block ~= PANEL then
		return nil
	end
	watchDesign(cx, path)
	local preview = cx:new_block("ax.preview", { path }, "beside", { target = info.pane, dir = "right" })
	if not preview then
		return nil
	end
	startPolling(cx)
	cx.layout:close(info.pane)
	return { handled = true } :: any
end)

-- Opens the design panel, or focuses the one already showing in the focused pane's tab; the panel
-- lists the .ax designs under the focused pane's folder, so another tab gets its own.
local function openPanel(cx: any)
	local focused: any = cx.session:pane("@focused")
	local tab: number? = if focused then focused.tab else nil
	if tab ~= nil then
		for _, pane in cx.session:panes() do
			if pane.block == PANEL and pane.tab == tab and not pane.error then
				cx.layout:focus(pane.pane)
				return
			end
		end
	end
	local cwd: string = if focused and focused.cwd then tostring(focused.cwd) else ""
	local args: { string } = if cwd ~= "" then { cwd } else {}
	if not cx:new_block(PANEL, args, "beside") then
		cx:toast("error", "Axiom: cannot open the design panel", "This Tern host does not have the plugin.")
	end
end

tern.command({
	id = "panel",
	title = "Axiom: Open the design panel",
	group = "Axiom",
	icon = "palette",
	keys = { "ctrl+alt+a" },
	run = openPanel,
})

-- Status-line segment: a click runs the panel command.
tern.chrome.status(function(_pane)
	return { { text = "AX", icon = "palette", tone = "muted", command = PANEL_CMD } }
end)

tern.command({
	id = "open",
	title = "Axiom: Open design…",
	group = "Axiom",
	icon = "palette",
	run = function(cx)
		cx:prompt({ placeholder = "Path to a .ax design", icon = "file" }):next(function(text: string?, _: string?, cx2: any)
			if not text or text == "" then
				return
			end
			local live: any = cx2 or cx
			local target = absolute(live, tostring(text))
			watchDesign(live, target)
			live:new_block("ax.preview", { target }, "beside")
			startPolling(live)
		end)
	end,
})

tern.command({
	id = "watch",
	title = "Axiom: Watch design…",
	group = "Axiom",
	icon = "eye",
	run = function(cx)
		cx:prompt({ placeholder = "Path to a .ax design to watch", icon = "file" }):next(function(text: string?, _: string?, cx2: any)
			if not text or text == "" then
				return
			end
			local live: any = cx2 or cx
			local target = absolute(live, tostring(text))
			watchDesign(live, target)
			live:toast("info", "Axiom: watching " .. target)
		end)
	end,
})

tern.command({
	id = "unwatch",
	title = "Axiom: Stop watching the design",
	group = "Axiom",
	icon = "x",
	run = function(cx)
		clearWatchPath()
		watchPath, watchHash = nil, nil
		stopWatch()
		cx:toast("info", "Axiom: stopped watching")
	end,
})

tern.command({
	id = "tests",
	title = "Axiom: Run module tests",
	group = "Axiom",
	icon = "check",
	run = function(cx)
		local spec = require("./tests/spec")
		local res = spec.run(function(path: string): string?
			local ok, text = pcall(tern.fs.read, path, 8 * 1024 * 1024)
			return if ok and type(text) == "string" then text else nil
		end, function(line: string)
			tern.log.warn(line)
		end)
		cx:toast(if res.failed == 0 then "success" else "error",
			string.format("Axiom tests: %d passed, %d failed", res.passed, res.failed))
	end,
})

tern.command({
	id = "dump-sheet",
	title = "Axiom: Copy the installed stylesheet to tern.kv (debugging)",
	group = "Axiom",
	icon = "code",
	run = function(_cx)
		tern.kv.set("ax.debug.sheet", currentSheetText())
	end,
})

tern.command({
	id = "reload-sheets",
	title = "Axiom: Rebuild preview stylesheets",
	group = "Axiom",
	icon = "revert",
	run = function(cx)
		for _, slot in slotOf do
			tern.css(slotName(slot), "")
		end
		slotOf = {}
		slotSig = {}
		nextSlot = 1
		sheetCache = {}
		install(cx)
	end,
})

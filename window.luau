--!strict
-- The window half: installs the previews' stylesheets (plugin sheets are window-global),
-- routes .ax files into the block, and offers the palette commands.

local POLL_MS = 1200
local MAX_SHEET = 4 * 1024 * 1024

local installed: string? = nil

local function readSheet(rel: string): string
	local ok, text = pcall(tern.fs.read, tern.plugin.data .. "/" .. rel, MAX_SHEET)
	if ok and type(text) == "string" then
		return text
	end
	return ""
end

-- Installs the union of the sheets the open previews wrote; the block owns the CSS, so the
-- window only reads files and stays far inside its timer budget.
local function install(cx: any)
	local open = tern.kv.get("ax.open")
	local parts: { string } = {}
	if type(open) == "table" then
		for pane, info in open do
			local id = tonumber(pane) or pane
			if type(info) == "table" and type(info.sheet) == "string" and cx.session:pane(id) ~= nil then
				local text = readSheet(info.sheet :: string)
				if text ~= "" then
					parts[#parts + 1] = text
				end
			end
		end
	end
	local text = table.concat(parts, "\n")
	if text ~= installed then
		installed = text
		tern.css("view", text)
		tern.log.debug("axiom: stylesheet installed:", #parts, "page(s),", #text, "bytes")
	end
end

local running: any = nil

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
		running = tern.timer(POLL_MS, tick)
	end
	running = tern.timer(POLL_MS, tick)
end

tern.on("window_start", function(cx)
	startPolling(cx)
	install(cx)
end)

-- A reload builds this half from scratch without a window_start: install right after it
-- and restart the poll (idempotent when window_start already ran).
tern.timer(80, function(fresh: any)
	if not fresh then
		return
	end
	local done, err = pcall(function()
		startPolling(fresh)
		install(fresh)
	end)
	if not done then
		tern.log.warn("axiom: first install failed: " .. tostring(err))
	end
end)

tern.on("pane_created", function(_, cx)
	install(cx)
end)
tern.on("pane_closed", function(_, cx)
	install(cx)
end)

-- Every .ax a file open reaches shows in a preview beside it.
tern.route.open(function(req, _)
	if string.match(req.path, "%.ax$") then
		return { block = "ax.preview", args = { tostring(req.path) } } :: any
	end
	return nil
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
			local target: string = tostring(text)
			if string.sub(target, 1, 1) ~= "/" then
				local pane: any = live.session:pane("@focused")
				local cwd: string = if pane and pane.cwd then tostring(pane.cwd) else ""
				if cwd ~= "" then
					target = cwd .. "/" .. target
				end
			end
			live:new_block("ax.preview", { target }, "beside")
		end)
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
		tern.kv.set("ax.debug.sheet", installed or "")
	end,
})

tern.command({
	id = "reload-sheets",
	title = "Axiom: Rebuild preview stylesheets",
	group = "Axiom",
	icon = "revert",
	run = function(cx)
		installed = nil
		install(cx)
	end,
})

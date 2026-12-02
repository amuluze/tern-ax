--!strict
-- The window half: installs the previews' CSS (plugin sheets are window-global), routes
-- .ax files into the block, and offers a palette command that asks for a design path.

local appview = require("./lib/appview")
local css = require("./lib/css")
local html_out = require("./lib/html_out")
local render = require("./lib/render")
local icons = require("./lib/icons")
local json = require("./lib/json")
local load = require("./lib/load")
local session = require("./lib/session")

local MAX_BYTES = 8 * 1024 * 1024
local POLL_MS = 1200

local function readFile(path: string): string?
	local ok, text = pcall(tern.fs.read, path, MAX_BYTES)
	return if ok and type(text) == "string" then text else nil
end

icons.load(readFile)

-- path#page -> { hash, text }: the sheet is a pure function of the file and the page.
local cache: { [string]: { hash: string, text: string } } = {}
local installed: string? = nil

local function sheetFor(path: string, page: number): string
	local key = path .. "#" .. tostring(page)
	local text = readFile(path)
	if not text then
		return ""
	end
	local hash = json.hash(text)
	local hit = cache[key]
	if hit and hit.hash == hash then
		return hit.text
	end
	local loaded = load.load(path, readFile)
	local out = ""
	if loaded.ok then
		local spec = loaded.pages[page]
		local sheet = appview.sheetOnly(loaded, page)
		if sheet and spec then
			out = css.sheetText(sheet, loaded.doc and loaded.doc.tokens, { pageW = spec.width })
		end
	end
	cache[key] = { hash = hash, text = out }
	return out
end

-- Installs the union of every open preview's sheet; cheap when nothing changed.
local function install(cx: any)
	local open = tern.kv.get("ax.open")
	local parts: { string } = {}
	if type(open) == "table" then
		for pane, info in open do
			local id = tonumber(pane) or pane
			if type(info) == "table" and type(info.path) == "string" and info.path ~= "" and cx.session:pane(id) ~= nil then
				local page = math.max(1, tonumber(info.page) or 1)
				local text = sheetFor(info.path, page)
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
		tern.log.debug("axiom: stylesheet installed:", #parts, "design(s),", #text, "bytes")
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

-- Writes the focused preview's page as a self-contained HTML file (assets inlined) and
-- opens it in a browser block. Tern exposes no page rasterizer, so PNG export is out.
tern.command({
	id = "export",
	title = "Axiom: Export the focused preview page as HTML",
	group = "Axiom",
	icon = "download",
	run = function(cx)
		local pane = cx.session:focused()
		local open = tern.kv.get("ax.open")
		local info = type(open) == "table" and open[tostring(pane)] or nil
		if type(info) ~= "table" or type(info.path) ~= "string" or info.path == "" then
			cx:toast("error", "Axiom: focus a preview block first")
			return
		end
		local loaded = load.load(info.path, readFile)
		if not loaded.ok then
			cx:toast("error", "Axiom: " .. tostring(loaded.error))
			return
		end
		local pageIndex = math.max(1, tonumber(info.page) or 1)
		local page = loaded.pages[pageIndex]
		if not page then
			cx:toast("error", "Axiom: the design has no page " .. tostring(pageIndex))
			return
		end
		local base = session.dirname(info.path)
		local function assetUrl(rel: string): string?
			local path = if string.sub(rel, 1, 1) == "/" then rel else base .. "/" .. rel
			local bytes = readFile(path)
			if not bytes then
				return nil
			end
			local ext = string.lower(string.match(path, "%.([%w]+)$") or "")
			local mime = ({ png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif", webp = "image/webp", svg = "image/svg+xml" })[ext] or "application/octet-stream"
			return "data:" .. mime .. ";base64," .. tern.base64.encode(bytes)
		end
		local root = render.page(page, {
			tokens = loaded.doc and loaded.doc.tokens,
			icon = function(name: string?): string?
				return icons.inner(name)
			end,
			theme = if info.dark then "dark" else "light",
			diag = {},
			path = "/pages/" .. tostring(pageIndex),
		})
		local html = html_out.page(root, {
			scope = appview.scopeOf(loaded, pageIndex),
			pageW = page.width,
			tokens = loaded.doc and loaded.doc.tokens,
			dark = info.dark == true,
			zoom = 1,
			assetUrl = assetUrl,
		})
		local outPath = string.gsub(info.path, "%.ax$", "") .. "." .. tostring(page.id) .. ".html"
		local wrote, err = pcall(tern.fs.write, outPath, html)
		if not wrote then
			cx:toast("error", "Axiom: cannot write " .. outPath .. ": " .. tostring(err))
			return
		end
		tern.kv.set("ax.exported", outPath)
		cx:toast("success", "Axiom: exported " .. outPath)
		cx:open("file://" .. outPath)
	end,
})

tern.command({
	id = "tests",
	title = "Axiom: Run module tests",
	group = "Axiom",
	icon = "check",
	run = function(cx)
		local spec = require("./tests/spec")
		local res = spec.run(readFile, function(line: string)
			tern.log.warn(line)
		end)
		cx:toast(if res.failed == 0 then "success" else "error",
			string.format("Axiom tests: %d passed, %d failed", res.passed, res.failed))
	end,
})

tern.command({
	id = "dump-sheet",
	title = "Axiom: Copy the preview stylesheet to tern.kv (debugging)",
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
		cache = {}
		installed = nil
		install(cx)
	end,
})

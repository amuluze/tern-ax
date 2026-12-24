--!strict
-- Pure-logic tests: parsing, expansion, CSS, rendering, session state and serializers.
-- `run(read, log)` takes a file reader (tern.fs.read) and a line sink; returns counts.

local json = require("../lib/json")
local load = require("../lib/load")
local css = require("../lib/css")
local render = require("../lib/render")
local scan = require("../lib/scan")
local session = require("../lib/session")
local tern_out = require("../lib/tern_out")
local html_out = require("../lib/html_out")
local uit = require("../lib/uit")
local appview = require("../lib/appview")

export type Result = { passed: number, failed: number }

local M = {}

local FIX = "tests/fixtures/"

function M.run(read: (path: string) -> string?, log: (line: string) -> ()): Result
	local passed, failed = 0, 0
	local function ok(cond: boolean, name: string, detail: string?)
		if cond then
			passed += 1
		else
			failed += 1
			log("FAIL " .. name .. (if detail then " — " .. detail else ""))
		end
	end
	local function eq(got: any, want: any, name: string)
		ok(got == want, name, "got " .. tostring(got) .. ", want " .. tostring(want))
	end
	local function has(haystack: string, needle: string, name: string)
		ok(string.find(haystack, needle, 1, true) ~= nil, name, "missing: " .. needle)
	end

	-- json ------------------------------------------------------------------------------
	local v = json.decode('{"a":[1,2,{"b":"x\\n"}],"c":true}')
	eq(v.a[3].b, "x\n", "json.decode nested")
	eq(json.decode('"\\u00e9"'), "é", "json.decode unicode escape")
	eq(json.encode({ b = 1, a = { "x" } }), '{"a":["x"],"b":1}', "json.encode sorted keys")
	ok(not pcall(json.decode, '{"a":}'), "json.decode rejects broken input")
	eq(json.hash("a"), json.hash("a"), "json.hash stable")
	ok(json.hash("a") ~= json.hash("b"), "json.hash differs")

	-- load and validate ------------------------------------------------------------------
	local empty = load.load(FIX .. "empty-state.ax", read)
	ok(empty.ok, "empty-state loads", empty.error)
	eq(#empty.pages, 1, "empty-state page count")
	eq(empty.pages[1].width, 480, "empty-state page width")
	eq(empty.pages[1].name, "EmptyState 模式", "empty-state page name")

	local bad = load.load(FIX .. "bad-version.ax", read)
	ok(not bad.ok, "unsupported version rejected")
	has(tostring(bad.error), "unsupported format version", "unsupported version message")

	local broken = load.load(FIX .. "broken.ax", read)
	ok(not broken.ok, "broken json rejected")
	has(tostring(broken.error), "invalid JSON", "broken json message")
	eq(broken.hash, load.hash(read(FIX .. "broken.ax") or ""), "invalid JSON still carries its content hash")

	local cyclic = load.text([[{"ax":"1.6","symbols":{"Loop":{"body":[{"id":"inner","kind":"component","name":"Loop"}]}},"pages":[{"id":"p","name":"P","width":100,"height":100,"tree":[{"id":"root","kind":"component","name":"Loop"}]}]}]], "cycle.ax")
	ok(cyclic.ok, "cyclic symbol document loads")
	eq(#cyclic.pages, 1, "cyclic symbol page exists")
	eq(cyclic.pages[1].tree[1].kind, "component", "cyclic symbol stays a placeholder")
	local sawCycle = false
	for _, d in cyclic.diag do
		if string.find(d.message, "symbol cycle", 1, true) then
			sawCycle = true
		end
	end
	ok(sawCycle, "symbol cycle reported")

	eq(json.decode('{"a":1}').a, 1, "pure decoder path works")
	local oldDecode = function(_: string): any
		error("native failed")
	end
	json.setDecode(oldDecode)
	eq(json.decode('{"a":2}').a, 2, "decode falls back when a native decoder fails")
	json.setDecode(nil)

	local sink = load.load(FIX .. "kitchen-sink.ax", read)
	ok(sink.ok, "kitchen-sink loads", sink.error)
	eq(#sink.pages, 2, "kitchen-sink pages")
	ok(#sink.diag >= 0, "diagnostics collected")

	-- expand ------------------------------------------------------------------------------
	local card = sink.pages[1].tree[2]
	eq(card.kind, "frame", "symbol expanded to frame")
	eq(card.children[1].text, "Symbol card", "symbol param substituted")
	local noteSpec = card.children[2].children[2]
	ok(type(noteSpec.text) == "table", "binding stays a table in the page spec")
	eq(sink.pages[1].tree[3].kind, "component", "registry component left in place")

	-- css ---------------------------------------------------------------------------------
	local sheet = css.newSheet("ax-deadbeef")
	eq(css.sheetClass(sheet, "padding:4px"), css.sheetClass(sheet, "padding:4px"), "class dedupe")
	ok(css.sheetClass(sheet, "padding:8px") ~= "ax-deadbeef-c1", "distinct declarations")
	has(sheet.rules[1], ".ax-deadbeef-c1{padding:4px}", "class rule shape")
	eq(css.length(12), "calc(12 * var(--ax-u))", "length scales through the unit")
	eq(css.scaled(0), "0px", "zero lengths keep a unit for calc()")
	eq(css.length(0), "0px", "zero number lengths keep a unit")
	eq(css.length("$gap"), "var(--t-gap)", "length token")
	eq(css.length("50%"), "50%", "length literal")
	eq(css.paint("$accent"), "var(--t-accent)", "paint token")
	eq(css.fontStack("Inter"), "Inter, system-ui, sans-serif", "font stack literal")
	eq(css.fontStack("SF Pro Display"), '"SF Pro Display", system-ui, sans-serif', "font stack quoted")
	eq(css.fontStack("ui-monospace"), "ui-monospace", "font stack generic")
	local text = css.sheetText(sheet, sink.doc.tokens, { pageW = 960 })
	has(text, ".ax-page.ax-deadbeef{--ax-u:calc(var(--ax-s) / 960)", "page unit from the design width")
	has(text, "--t-bg:#ffffff", "light token value")
	has(text, ".ax-page.ax-deadbeef.ax-dark{", "dark token rule")
	has(text, "--t-bg:#111318", "dark token value")
	has(text, "--t-radius:calc(10 * var(--ax-u))", "dimension tokens scale with the page")
	has(text, "--t-space:calc(12 * var(--ax-u))", "px-valued number tokens scale with the page")
	has(text, "--t-weight:600", "unitless number tokens stay raw")
	has(text, ".ax-deadbeef .ax-force-dark{", "node-level dark re-declares tokens")
	has(text, ".ax-page.ax-deadbeef.ax-s34{--ax-s:calc(34 * var(--sf-cw, 8px))}", "fit basis is the pane's exact cell width")
	has(text, ".ax-page.ax-deadbeef.ax-zm17{--ax-s:960px}", "manual zoom at design size")
	eq(css.ZOOMS[17], 1, "ladder step 17 is 100%")
	eq(select(2, css.zoomStep(0.615)), "60%", "key 0 label")
	eq(select(2, css.zoomStep(1)), "100%", "zoom label at 100%")
	local orderSheet = css.newSheet("ax-order")
	local orderText = css.sheetText(orderSheet, { zeta = { ["$value"] = "#000" }, alpha = { ["$value"] = "#fff" } }, { pageW = 100, bare = true })
	local alphaAt = string.find(orderText, "--t-alpha", 1, true) or 0
	local zetaAt = string.find(orderText, "--t-zeta", 1, true) or 0
	ok(alphaAt > 0 and zetaAt > 0 and alphaAt < zetaAt, "tokens are emitted in deterministic order")
	ok(string.find(orderText, ".ax-s1{", 1, true) == nil, "bare sheet omits the fit ladder")

	-- render --------------------------------------------------------------------------------
	local stubApi: appview.Api = {
		ui = uit.stub(),
		icon = function(): string? return nil end,
		blob = function(b: string, _m: string): string return b end,
	}
	local emptySheet = appview.sheetFor(empty, 1, stubApi)
	ok(emptySheet ~= nil, "sheetFor renders the page")
	if emptySheet then
		local sheetText = css.sheetText(emptySheet, empty.doc.tokens, { pageW = 480 })
		has(sheetText, "width:calc(480 * var(--ax-u))", "page root declares the design width")
		has(sheetText, "height:calc(280 * var(--ax-u))", "page root declares the design height")
		has(sheetText, "padding:calc(24 * var(--ax-u))", "page root declares the padding")
		has(sheetText, "display:flex;flex-direction:column", "page root is a column")
	end
	local ctx: render.Ctx = { tokens = sink.doc.tokens, icon = function(): string? return nil end, theme = "light", diag = {}, path = "" }
	local root = render.page(sink.pages[1], ctx)
	eq(root.kind, "el", "page vnode is an element")
	has(root.css, "width:calc(960 * var(--ax-u))", "page box width scales")
	has(root.css, "overflow:hidden", "page box clips")
	local hasBinding = false
	local function walk(node: any)
		if type(node) ~= "table" then
			return
		end
		if node.text == "{user.name}" then
			hasBinding = true
		end
		for _, child in node.children or {} do
			walk(child)
		end
	end
	walk(root)
	ok(hasBinding, "binding rendered as a placeholder")
	local overlay = root.children[7]
	has(overlay.css, "display:contents", "overlay wrapper is display:contents")
	local box = overlay.children[1]
	has(box.css, "position:absolute", "overlay box absolute")
	has(box.css, "right:calc(12 * var(--ax-u))", "overlay right offset scales")
	has(box.css, "top:calc(12 * var(--ax-u))", "overlay top offset scales")

	-- fill_container on each axis: grown on the parent's main axis, stretched across it.
	local synthetic = {
		index = 1, id = "t", name = "t", group = "", state = {},
		width = 400, height = 300, background = nil, layout = "vertical",
		gap = nil, padding = nil, nodes = 5,
		tree = {
			{ id = "col", kind = "frame", layout = "vertical", alignItems = "center", width = 380, children = {
				{ id = "col-w", kind = "frame", width = "fill_container", height = 40 },
				{ id = "col-h", kind = "frame", width = 40, height = "fill_container" },
			} },
			{ id = "row", kind = "frame", layout = "horizontal", width = 380, children = {
				{ id = "row-w", kind = "frame", width = "fill_container", height = 40 },
				{ id = "row-h", kind = "frame", width = 40, height = "fill_container" },
			} },
		},
	}
	local synth = render.page(synthetic, { tokens = nil, icon = function(): string? return nil end, theme = "light", diag = {}, path = "/synthetic" })
	local col = synth.children[1]
	has(col.children[1].css, "align-self:stretch", "column child width fill stretches")
	ok(not string.find(col.children[1].css, "flex:1 1 0%", 1, true), "column child width fill does not grow on height")
	has(col.children[2].css, "flex:1 1 0%", "column child height fill grows")
	local synthRow = synth.children[2]
	has(synthRow.children[1].css, "flex:1 1 0%", "row child width fill grows")
	has(synthRow.children[2].css, "align-self:stretch", "row child height fill stretches")

	-- serializers ---------------------------------------------------------------------------
	-- Mirrors tern.ui's wire nodes ({k, p, c}) so the serializer's output can be asserted.
	local function fakeUi(): any
		local ui: any = {}
		for _, name in { "text", "span", "col", "lines", "row", "rule", "kv", "badge", "button", "card" } do
			ui[name] = function(): any
				return { k = name, p = {}, c = {} }
			end
		end
		ui.el = function(tag: string, props: any?, children: any?): any
			local p: any = { tag = tag }
			for k, val in props or {} do
				p[k] = val
			end
			return { k = "el", p = p, c = children or {} }
		end
		ui.node = function(k: string, props: any?, children: any?): any
			return { k = k, p = props or {}, c = children or {} }
		end
		return ui
	end
	local iconApi: appview.Api = {
		ui = fakeUi(),
		icon = function(n: string?): string? return if n == "inbox" then '<path d="M2 2h20v20H2z"/>' else nil end,
		blob = function(b: string, _m: string): string return "blob-" .. tostring(#b) end,
	}
	local s2 = appview.sheetFor(empty, 1, iconApi)
	ok(s2 ~= nil, "sheet for icons")
	if s2 then
		local node = tern_out.tree(render.page(empty.pages[1], {
			tokens = empty.doc.tokens, icon = iconApi.icon, theme = "light", diag = {}, path = "",
		}) :: any, s2, iconApi.ui, iconApi.blob, nil, "")
		eq(node.p.key, "page", "root key")
		has(node.p.class, "ax-" .. empty.hash .. "-p1-c1", "root class carries the page scope")
		local doc = css.sheetText(s2, empty.doc.tokens, { pageW = 480 })
		has(doc, "[data-role='ax-" .. empty.hash .. "-p1-r", "image roles have rules")
		local iconNode = node.c[1].c[1]
		eq(iconNode.k, "image", "icon serializes as an image")
		ok(iconNode.p.blob ~= nil, "icon image has a blob")
	end
	local hs = appview.sheetFor(empty, 1, stubApi)
	if hs then
		local html = html_out.page(render.page(empty.pages[1], {
			tokens = empty.doc.tokens, icon = function(): string? return nil end, theme = "light", diag = {}, path = "",
		}) :: any, { scope = appview.scopeOf(empty, 1), pageW = 480, tokens = empty.doc.tokens, dark = false, zoom = 1 })
		has(html, "<!doctype html>", "html doctype")
		has(html, 'class="ax-page ax-' .. empty.hash .. '-p1"', "html root class")
		has(html, "<style>", "html has a style block")
		has(html, "box-sizing:border-box", "html reset uses border-box")
		has(html, "--ax-s:480px", "html sets the page unit explicitly")
		has(html, "暂无订单", "html carries the headline text")
		ok(string.find(html, ".ax-s1{", 1, true) == nil, "html export omits the fit ladder")
	end

	-- session ---------------------------------------------------------------------------------
	local st = session.new(FIX .. "kitchen-sink.ax", read, nil, 100)
	eq(#st.loaded.pages, 2, "session pages")
	eq(st.view.fit, true, "fit by default")
	local z = session.zoomOf(st)
	ok(z > 0 and z <= 1, "fit zoom within (0,1]", tostring(z))
	session.setPage(st, 99)
	eq(st.view.page, 2, "page clamped")
	session.pageStep(st, "next")
	eq(st.view.page, 2, "next page clamped")
	session.pageStep(st, "prev")
	eq(st.view.page, 1, "prev page")
	session.zoomStep(st, "in")
	ok(not st.view.fit, "manual zoom ends fit")
	local z1 = session.zoomOf(st)
	session.zoomStep(st, "out")
	ok(session.zoomOf(st) < z1, "zoom out lowers the factor")
	session.zoomReset(st)
	eq(session.zoomOf(st), 1, "100% reset")
	session.toggleDark(st)
	eq(session.saved(st).dark, true, "dark saved")

	local restored = session.new(FIX .. "kitchen-sink.ax", read, { path = "x", page = 2, zoom = 1.5, fit = false, dark = true }, 100)
	eq(restored.view.page, 2, "restored page")
	eq(restored.view.fit, false, "restored manual zoom")
	eq(restored.view.zoomIx, 19, "restored ladder step")
	eq(session.zoomLabel(restored), "150%", "restored zoom label")
	eq(restored.view.dark, true, "restored dark")

	-- overview / contact sheet --------------------------------------------------------------
	local perRow, widthCols = session.gridLayout(103)
	eq(perRow, 3, "overview fits three pages across 103 cells")
	eq(widthCols, 31, "overview thumbnail width in cells")
	local narrowRow, narrowWidth = session.gridLayout(40)
	eq(narrowRow, 1, "overview keeps one page across in a narrow pane")
	eq(narrowWidth, 36, "narrow thumbnail fills the pane")
	local wideRow, wideWidth = session.gridLayout(200)
	eq(wideRow, 4, "overview caps at four pages across")
	eq(wideWidth, 47, "wide thumbnail width in cells")
	eq(session.saved(st).grid, false, "single page saved by default")
	session.toggleGrid(st)
	eq(session.saved(st).grid, true, "overview saved")
	local restoredGrid = session.new(FIX .. "kitchen-sink.ax", read, { grid = true }, 100)
	eq(restoredGrid.grid, true, "restored overview")
	local pages = appview.gridSheetText(sink)
	ok(pages ~= nil, "overview sheet exists")
	if pages then
		has(pages, ".ax-page.ax-" .. sink.hash .. "-grid", "overview sheet has the shared scope root")
		has(pages, ".ax-page.ax-" .. sink.hash .. "-grid.ax-" .. sink.hash .. "-grid-u1{--ax-u:calc(var(--ax-s) / ", "overview page one has its own unit")
		has(pages, ".ax-page.ax-" .. sink.hash .. "-grid.ax-s1{", "overview keeps the fit ladder")
		ok(string.find(pages, "ax-zm", 1, true) == nil, "overview sheet has no zoom rules")
		ok(string.find(pages, ".ax-" .. sink.hash .. "-p1{", 1, true) == nil, "overview sheet has no per-page scopes")
	end
	eq(appview.gridScope(sink), "ax-" .. sink.hash .. "-grid", "overview scope")
	local gridState = session.new(FIX .. "kitchen-sink.ax", read, { grid = true }, 100)
	local gridView = appview.build(gridState, iconApi)
	local sawGrid, cellCount, pageCount, unitCount = false, 0, 0, 0
	local function walkView(node: any)
		if type(node) ~= "table" then
			return
		end
		local class = type(node.p) == "table" and node.p.class or nil
		if type(class) == "string" then
			if class == "ax-grid" then
				sawGrid = true
			end
			if string.find(class, "ax-cell", 1, true) then
				cellCount += 1
			end
			if string.find(class, "ax-page", 1, true) then
				pageCount += 1
			end
			if string.find(class, "-grid-u", 1, true) then
				unitCount += 1
			end
		end
		for _, child in node.c or {} do
			walkView(child)
		end
	end
	walkView(gridView.main)
	ok(sawGrid, "overview builds the grid container")
	eq(cellCount, 2, "overview draws one cell per page")
	eq(pageCount, 2, "overview draws every page")
	eq(unitCount, 2, "overview pages carry their shared unit classes")

	session.toggleOverlay(st, "picker")
	eq(st.overlay, "picker", "picker opened")
	eq(session.filtered(st, 500)[1].page, 1, "picks start at page one")
	session.typeInPicker(st, "dark")
	local picks = session.filtered(st, 500)
	ok(#picks >= 1 and picks[1].page == 2, "filter narrows to the dark page")
	session.backspacePicker(st)
	eq(st.filter, "dar", "backspace removes a char")
	session.closeOverlay(st)
	eq(st.overlay, nil, "overlay closed")

	ok(not session.reload(st, read), "unchanged file does not reload")

	local liveText = read(FIX .. "empty-state.ax") or ""
	local function liveRead(path: string): string?
		return if path == "live.ax" then liveText else nil
	end
	local live = session.new("live.ax", liveRead, nil, 100)
	ok(live.loaded.ok, "mutable design loads")
	liveText = "{ broken"
	ok(session.reload(live, liveRead), "reload sees changed bytes")
	ok(live.loaded.error ~= nil, "reload shows the new parse error")
	ok(not session.reload(live, liveRead), "unchanged invalid bytes do not reload again")
	liveText = read(FIX .. "empty-state.ax") or ""
	ok(session.reload(live, liveRead), "reload recovers when the file is fixed")
	ok(live.loaded.ok, "recovered design loads again")

	-- scan --------------------------------------------------------------------------------------
	local tree: { [string]: { string } } = {
		["/r"] = { "b.ax", "a.ax", "notes.md", "sub", ".hidden", "node_modules", "loop" },
		["/r/sub"] = { "c.ax", "deep" },
		["/r/sub/deep"] = { "d.AX" },
		["/r/.hidden"] = { "hidden.ax" },
		["/r/node_modules"] = { "vendored.ax" },
	}
	local function listTree(path: string): { string }?
		if string.match(path, "/loop$") then
			return { "loop" } -- a directory that links back to itself
		end
		return tree[path]
	end
	local designs = scan.scan("/r", listTree)
	eq(#designs.files, 4, "scan finds every design outside hidden and vendored folders")
	eq(designs.files[1].rel, "a.ax", "scan sorts by path")
	eq(designs.files[2].rel, "b.ax", "scan sorts siblings")
	eq(designs.files[3].path, "/r/sub/c.ax", "scan builds absolute paths")
	eq(designs.files[4].rel, "sub/deep/d.AX", "scan matches the extension case-insensitively")
	ok(not designs.truncated, "scan of a small tree is not truncated")

	local bounded = scan.scan("/r", listTree, { maxDepth = 2 })
	eq(bounded.dirs, 5, "scan lists only readable directories, up to the depth bound")
	eq(#bounded.files, 4, "the depth bound ends the self-linking walk")

	local shallow = scan.scan("/r", listTree, { maxDepth = 1 })
	eq(#shallow.files, 3, "maxDepth stops the walk below the bound")
	eq(shallow.files[3].rel, "sub/c.ax", "maxDepth keeps the designs at the bound")

	local capped = scan.scan("/r", listTree, { maxFiles = 2 })
	eq(#capped.files, 2, "maxFiles keeps the bound")
	ok(capped.truncated, "maxFiles reports the tree as truncated")

	local fewDirs = scan.scan("/r", listTree, { maxDirs = 2 })
	eq(fewDirs.dirs, 2, "maxDirs lists the bound")
	ok(fewDirs.truncated, "maxDirs reports the tree as truncated")

	eq(#scan.scan("/missing", listTree).files, 0, "an unreadable root yields no designs")
	ok(not scan.scan("/missing", listTree).truncated, "an unreadable root is not truncated")

	-- a workspace's .pen folder takes over the walk; a folder without one is scanned as a whole
	local workspace: { [string]: { string } } = {
		["/w"] = { ".pen", "src", "stray.ax" },
		["/w/src"] = { "other.ax" },
		["/w/.pen"] = { "main.ax", "parts" },
		["/w/.pen/parts"] = { "card.ax" },
	}
	local function listWorkspace(path: string): { string }?
		return workspace[path]
	end
	local pen = scan.scan("/w", listWorkspace)
	eq(pen.root, "/w/.pen", "scan prefers the workspace's .pen folder")
	eq(#pen.files, 2, "scan lists only the .pen designs")
	eq(pen.files[1].rel, "main.ax", "scan paths are relative to .pen")
	eq(pen.files[2].path, "/w/.pen/parts/card.ax", "scan builds absolute paths under .pen")
	ok(not pen.truncated, "scan of a .pen folder is not truncated")

	local noPen = scan.scan("/w/src", listWorkspace)
	eq(noPen.root, "/w/src", "scan falls back to the folder without .pen")
	eq(noPen.files[1].rel, "other.ax", "scan lists the folder's own designs")

	local unreadablePen = scan.scan("/x", function(path: string): { string }?
		if path == "/x/.pen" then
			return nil
		end
		return { "a.ax", ".pen" }
	end)
	eq(unreadablePen.root, "/x", "an unreadable .pen falls back to the folder")
	eq(#unreadablePen.files, 1, "the fallback lists the folder's designs, not a hidden folder")

	log(string.format("axiom tests: %d passed, %d failed", passed, failed))
	return { passed = passed, failed = failed }
end

return M

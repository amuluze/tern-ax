--!strict
-- The preview's view: one design page as a Tern node tree, a bar under it, and the
-- picker/help/diagnostics overlays. The same build registers the CSS classes the window
-- half installs, so both halves enumerate the sheet identically.

local css = require("./css")
local render = require("./render")
local session = require("./session")
local tern_out = require("./tern_out")
local uit = require("./uit")

export type AssetFn = tern_out.AssetFn

export type Api = {
	ui: uit.UI,
	icon: (name: string?) -> string?,
	svg: ((string?) -> string?)?,
	blob: (bytes: string, mime: string) -> string,
	asset: AssetFn?,
}

export type View = { main: any, dock: any, layer: any? }

local M = {}

local function textNode(ui: uit.UI, t: string, style: string?)
	return ui.text({ if style then ui.span(t, style) else t })
end

local function button(ui: uit.UI, icon: string, action: string, title: string, on: boolean?)
	return ui.button(nil, { icon = icon, title = title, size = "sm", on = on, actions = { click = action } })
end

-- A page's class scope: two pages of one design differ only in their unit and classes.
function M.scopeOf(loaded: session.Loaded, pageIndex: number): string
	return "ax-" .. loaded.hash .. "-p" .. tostring(pageIndex)
end

local function renderPage(loaded: session.Loaded, pageIndex: number, icon: (string?) -> string?, svg: ((string?) -> string?)?, sheetOnly: boolean?): any?
	local page = loaded.pages[pageIndex]
	if not page then
		return nil
	end
	local ctx: render.Ctx = {
		tokens = loaded.doc and loaded.doc.tokens,
		icon = icon,
		svg = svg,
		theme = "light",
		diag = {},
		path = "/pages/" .. tostring(pageIndex),
		sheetOnly = sheetOnly,
	}
	return render.page(page, ctx)
end

local function noIcon(_: string?): string?
	return nil
end

local function rawBlob(bytes: string, _: string): string
	return bytes
end

local function buildPage(loaded: session.Loaded, pageIndex: number, api: Api, base: string?, sheet: css.Sheet): any?
	local root = renderPage(loaded, pageIndex, api.icon, api.svg)
	if not root then
		return nil
	end
	return tern_out.tree(root, sheet, api.ui, api.blob, api.asset, base or "")
end

-- Renders `page` with a fresh sheet: the class ids and rules for that page, and its Tern node.
function M.sheetFor(loaded: session.Loaded, pageIndex: number, api: Api, base: string?): (css.Sheet?, any?)
	if not loaded.pages[pageIndex] then
		return nil
	end
	local sheet = css.newSheet(M.scopeOf(loaded, pageIndex))
	return sheet, buildPage(loaded, pageIndex, api, base, sheet)
end

-- The design's sheet alone: same class ids, no nodes and no blobs (the window half calls it).
function M.sheetOnly(loaded: session.Loaded, pageIndex: number): css.Sheet?
	local root = renderPage(loaded, pageIndex, noIcon, nil, true)
	if not root then
		return nil
	end
	local sheet = css.newSheet(M.scopeOf(loaded, pageIndex))
	tern_out.tree(root, sheet, uit.stub(), rawBlob, nil, "")
	return sheet
end

-- The stylesheet text for an already-built page sheet.
function M.pageText(loaded: session.Loaded, pageIndex: number, sheet: css.Sheet): string?
	local page = loaded.pages[pageIndex]
	if not page then
		return nil
	end
	return css.sheetText(sheet, loaded.doc and loaded.doc.tokens, { pageW = page.width })
end

-- The page's whole stylesheet text, as the host writes it for the window half to install.
function M.pageSheet(loaded: session.Loaded, pageIndex: number): string?
	local sheet = M.sheetOnly(loaded, pageIndex)
	if not sheet then
		return nil
	end
	return M.pageText(loaded, pageIndex, sheet)
end

-- Renders every page into one design-wide sheet (`gridScope`), so pages share class ids and
-- each distinct declaration is written once. Nodes come back by page index.
function M.gridPages(loaded: session.Loaded, api: Api, base: string?): (css.Sheet, { [number]: any })
	local sheet = css.newSheet(M.gridScope(loaded))
	local nodes: { [number]: any } = {}
	for i = 1, #loaded.pages do
		local node = buildPage(loaded, i, api, base, sheet)
		if node then
			nodes[i] = node
		end
	end
	return sheet, nodes
end

-- The overview's stylesheet text for an already-built design-wide sheet.
function M.gridText(loaded: session.Loaded, sheet: css.Sheet): string?
	if #loaded.pages == 0 then
		return nil
	end
	local widths: { number } = {}
	for i = 1, #loaded.pages do
		widths[i] = math.max(1, tonumber(loaded.pages[i].width) or 1)
	end
	return css.gridSheetText(sheet, loaded.doc and loaded.doc.tokens, widths)
end

-- The overview's whole stylesheet text, built in page order like the view so class ids match.
function M.gridSheetText(loaded: session.Loaded): string?
	if #loaded.pages == 0 then
		return nil
	end
	local sheet = css.newSheet(M.gridScope(loaded))
	for i = 1, #loaded.pages do
		local root = renderPage(loaded, i, noIcon, nil, true)
		if root then
			tern_out.tree(root, sheet, uit.stub(), rawBlob, nil, "")
		end
	end
	return M.gridText(loaded, sheet)
end

function M.gridScope(loaded: session.Loaded): string
	return "ax-" .. loaded.hash .. "-grid"
end

local function pageView(state: session.State, api: Api, cached: any?): any
	local page = session.page(state)
	local sheet, node
	if cached and cached.sheet and cached.node then
		sheet, node = cached.sheet, cached.node
	else
		sheet, node = M.sheetFor(state.loaded, state.view.page, api, state.base)
	end
	if not page or not sheet or not node then
		return nil
	end
	-- The pane's width in design px, from its exact column count and Tern's cell width.
	local cols = math.max(1, math.min(css.MAX_COLS, math.floor(state.cols + 0.5)))
	local classes: { string } = { "ax-page", sheet.scope, "ax-s" .. tostring(cols) }
	if not state.view.fit then
		table.insert(classes, "ax-zm" .. tostring(state.view.zoomIx))
	end
	if state.view.dark then
		table.insert(classes, "ax-dark")
	end
	local own = node.p.class
	node.p.class = table.concat(classes, " ") .. (if own then " " .. own else "")
	node.p.key = "page"
	return node
end

-- Every page in one scrollable contact sheet. All pages draw from one shared sheet scope,
-- so class ids and declaration rules are deduplicated across pages; each page's root
-- carries the scope, its own unit class and the fit width in Tern cells.
local function gridView(state: session.State, api: Api, cached: any?): any
	local ui = api.ui
	local loaded = state.loaded
	local _, widthCols = session.gridLayout(state.cols)
	local scope = M.gridScope(loaded)
	local roots: { [number]: any }
	if cached and cached.nodes then
		roots = cached.nodes
	else
		local _, built = M.gridPages(loaded, api, state.base)
		roots = built
	end
	local cells: { any } = {}
	for i = 1, #loaded.pages do
		local page = loaded.pages[i]
		local root = roots[i]
		if root then
			local classes: { string } = { "ax-page", scope, scope .. "-u" .. tostring(i), "ax-s" .. tostring(widthCols) }
			if state.view.dark then
				table.insert(classes, "ax-dark")
			end
			local own = root.p.class
			root.p.class = table.concat(classes, " ") .. (if own then " " .. own else "")
			root.p.key = "page" .. tostring(i)
			local name = tostring(page.name or ("Page " .. tostring(i)))
			local caption = ui.el("div", { key = "cap" .. tostring(i), class = "ax-cap" }, {
				ui.button(name, {
					key = "open" .. tostring(i),
					size = "sm",
					variant = "quiet",
					title = "Open " .. name .. " at full size",
					actions = { click = "ax-openpage=" .. tostring(i) },
				}),
				textNode(ui, string.format("%d×%d", page.width, page.height), "dim"),
			})
			table.insert(cells, ui.el("div", {
				key = "cell" .. tostring(i),
				class = "ax-cell",
				title = "Open " .. name,
				actions = { click = "ax-openpage=" .. tostring(i) },
			}, {
				root,
				caption,
				ui.el("div", {
					key = "hit" .. tostring(i),
					class = "ax-hit",
					title = "Open " .. name,
					actions = { click = "ax-openpage=" .. tostring(i) },
				}),
			}))
		end
	end
	local head = ui.el("div", { key = "head", class = "ax-grid-head" }, {
		textNode(ui, string.format("%d pages", #loaded.pages), "strong"),
		textNode(ui, "Click a page to open it; o returns to the single page.", "dim"),
	})
	return ui.node("col", { key = "overview", gap = "sm" }, {
		head,
		ui.el("div", { key = "grid", class = "ax-grid" }, cells),
	})
end

local function emptyMain(ui: uit.UI, state: session.State): any
	local used = state.loaded.doc and state.loaded.doc.name
	local lines: { any } = {
		textNode(ui, if used then tostring(used) else "No design loaded", "strong"),
		textNode(ui, "Open a .ax file with “Open with › Ax Preview”, or run the palette command “Axiom: Open design…”.", "muted"),
		ui.rule("keys"),
		ui.kv({
			{ { ui.span("d", "key") }, { "light / dark" } },
			{ { ui.span("[ ]", "key") }, { "previous / next page" } },
			{ { ui.span("+ − 0 1", "key") }, { "zoom in, out, fit, 100%" } },
			{ { ui.span("p", "key") }, { "pick a node" } },
			{ { ui.span("o", "key") }, { "all pages at once" } },
			{ { ui.span("g", "key") }, { "diagnostics" } },
			{ { ui.span("?", "key") }, { "help" } },
		}),
	}
	if state.path ~= "" and state.loaded.error then
		table.insert(lines, 1, textNode(ui, "Cannot show " .. session.basename(state.path) .. ": " .. tostring(state.loaded.error), "error"))
	end
	return ui.node("col", { key = "main", gap = "md" }, lines)
end

local function pickerLayer(state: session.State, api: Api): any
	local ui = api.ui
	local picks = session.filtered(state, 300)
	local rows: { any } = {}
	for i, pick in picks do
		table.insert(rows, ui.el("div", {
			key = "r" .. tostring(i),
			class = "ax-row" .. (if i == state.cursor then " on" else ""),
			text = string.format("%s · p%d · %s", pick.id, pick.page, pick.label),
			title = pick.kind,
			actions = { click = "ax-pick=" .. tostring(i - 1) },
		}))
	end
	if #rows == 0 then
		table.insert(rows, ui.el("div", { key = "none", class = "ax-row", text = "No node matches." }))
	end
	local title = if state.filter == "" then "Select a node — type to filter" else "Filter: " .. state.filter
	return ui.node("overlay", {
		key = "picker",
		head = "Select a node",
		icon = "selection",
		size = "lg",
		modal = true,
		["end"] = "layer.picker.close",
		foot = "layer.picker.foot",
	}, {
		ui.el("div", { key = "close", class = "ax-x", text = "✕", title = "Close", actions = { click = "ax-close" } }),
		textNode(ui, title, "muted"),
		ui.node("col", { key = "list", gap = "none" }, rows),
		ui.node("row", { key = "foot", gap = "sm" }, {
			textNode(ui, string.format("%d nodes", #picks), "dim"),
			button(ui, "check", "ax-pick=" .. tostring(state.cursor - 1), "Select"),
		}),
	})
end

local function diagsLayer(state: session.State, api: Api): any
	local ui = api.ui
	local rows: { any } = {}
	local shown = 0
	for _, d in state.loaded.diag do
		if shown < 200 then
			shown += 1
			table.insert(rows, ui.el("div", {
				key = "d" .. tostring(shown),
				class = "ax-diag " .. d.level,
				text = (if d.level == "error" then "✕ " elseif d.level == "warning" then "! " else "· ") .. d.path .. "  " .. d.message,
			}))
		end
	end
	if #rows == 0 then
		table.insert(rows, ui.el("div", { key = "none", class = "ax-row", text = "No issues." }))
	end
	return ui.node("overlay", {
		key = "diags",
		head = "Diagnostics",
		icon = "warn",
		size = "lg",
		modal = true,
		["end"] = "layer.diags.close",
	}, {
		ui.el("div", { key = "close", class = "ax-x", text = "✕", title = "Close", actions = { click = "ax-close" } }),
		ui.node("col", { key = "list", gap = "none" }, rows),
	})
end

local function helpLayer(api: Api): any
	local ui = api.ui
	return ui.node("overlay", {
		key = "help",
		head = "Axiom preview keys",
		icon = "help",
		size = "md",
		modal = true,
		["end"] = "layer.help.close",
	}, {
		ui.el("div", { key = "close", class = "ax-x", text = "✕", title = "Close", actions = { click = "ax-close" } }),
		ui.kv({
			{ { ui.span("d", "key") }, { "light / dark" } },
			{ { ui.span("[ ]", "key") }, { "previous / next page" } },
			{ { ui.span("+ −", "key") }, { "zoom in / out" } },
			{ { ui.span("0", "key") }, { "fit to width" } },
			{ { ui.span("1", "key") }, { "100%" } },
			{ { ui.span("p", "key") }, { "pick a node" } },
			{ { ui.span("o", "key") }, { "all pages at once" } },
			{ { ui.span("g", "key") }, { "diagnostics" } },
			{ { ui.span("r", "key") }, { "reload the file" } },
			{ { ui.span("esc", "key") }, { "close a dialog" } },
		}),
	})
end

local function dockBar(state: session.State, api: Api): any
	local ui = api.ui
	local page = session.page(state)
	local total = #state.loaded.pages
	local zoomLabel = session.zoomLabel(state)
	local items: { any } = {
		button(ui, "chev", "ax-page=prev", "Previous page"),
		textNode(ui, string.format("%d/%d", state.view.page, math.max(1, total)), "muted"),
		textNode(ui, if page then page.name else "—"),
		button(ui, "chev-r", "ax-page=next", "Next page"),
		button(ui, "list", "ax-grid", if state.grid then "Show one page" else "Show all pages", state.grid),
		button(ui, "zoom-out", "ax-zoom=out", "Zoom out"),
		button(ui, "fit", "ax-zoom=fit", "Fit to width", state.view.fit),
		button(ui, "zoom-in", "ax-zoom=in", "Zoom in"),
		textNode(ui, zoomLabel, "muted"),
		button(ui, "sun", "ax-theme", if state.view.dark then "Switch to the light theme" else "Switch to the dark theme", state.view.dark),
		button(ui, "selection", "ax-picker", "Pick a node"),
		button(ui, "download", "ax-export", "Export this page as HTML"),
	}
	local issues = #state.loaded.diag
	if issues > 0 then
		table.insert(items, button(ui, "warn", "ax-diags", string.format("%d issue%s", issues, if issues == 1 then "" else "s")))
	end
	table.insert(items, button(ui, "help", "ax-help", "Keys"))
	table.insert(items, textNode(ui, "  " .. session.basename(state.path), "dim"))
	return ui.el("div", { key = "bar", class = "ax-bar" }, items)
end

-- The whole block view for `state`; the dock bottom line names the design and its state.
function M.build(state: session.State, api: Api, cached: any?): View
	local ui = api.ui
	local ok = state.loaded.ok
	local main = if ok and state.grid then gridView(state, api, cached) elseif ok then pageView(state, api, cached) else nil
	if not main then
		main = emptyMain(ui, state)
	else
		main = ui.node("col", { key = "main", gap = "none" }, { main })
	end
	local dock = ui.node("col", { key = "bar", gap = "none" }, {
		dockBar(state, api),
		textNode(ui, string.format("%s · %s", session.basename(state.path), if ok then "live file watch on" else "no document"), "dim"),
	})
	local view: View = { main = main, dock = dock }
	if state.overlay == "picker" then
		view.layer = ui.node("col", { key = "layer", gap = "none" }, { pickerLayer(state, api) })
	elseif state.overlay == "diags" then
		view.layer = ui.node("col", { key = "layer", gap = "none" }, { diagsLayer(state, api) })
	elseif state.overlay == "help" then
		view.layer = ui.node("col", { key = "layer", gap = "none" }, { helpLayer(api) })
	end
	return view
end

return M

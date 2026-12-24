--!strict
-- Symbol expansion: turns a page tree whose `component` nodes name document-local symbols
-- into a tree of primitives, substituting {$param} references. Registry components (those
-- named only in `components`) are left in place for the renderer to draw as placeholders.

local validate = require("./validate")

export type PageSpec = {
	index: number,
	id: string,
	name: string,
	group: string,
	state: { [string]: string },
	width: number,
	height: number,
	background: any,
	layout: any,
	gap: any,
	padding: any,
	tree: { any },
	nodes: number,
}

local M = {}

-- A page's expanded node budget; symbol fan-out cannot grow without bound.
M.MAX_NODES = 200000

-- Text positions of a node that take strings or bindings.
local TEXT_KEYS: { string } = { "text", "label", "supporting" }

local function childId(node: any, i: number): string
	return if type(node) == "table" then tostring(node.id) else ("#" .. tostring(i))
end

local function isParam(v: any): boolean
	return type(v) == "table" and v["$param"] ~= nil
end

-- Resolves a value against the instance props: a {$param} becomes the prop's text.
local function resolve(v: any, props: { [string]: any } | nil, path: string, diag: { validate.Diag }): any
	if not isParam(v) then
		return v
	end
	local name = tostring(v["$param"])
	local given = props and props[name]
	if given == nil then
		table.insert(diag, { level = "warning", path = path, message = "unresolved {$param:" .. name .. "}" })
		return "{$param:" .. name .. "}"
	end
	if type(given) == "table" then
		if given["$mock"] ~= nil then
			return given["$mock"]
		elseif given["$bind"] ~= nil then
			return "{" .. tostring(given["$bind"]) .. "}"
		end
	end
	return given
end

local function expandNode(node: any, doc: any, props: { [string]: any } | nil, idPrefix: string, path: string, diag: { validate.Diag }, counter: { n: number, warned: boolean? }, stack: { [string]: boolean }): any
	counter.n += 1
	if counter.n > M.MAX_NODES then
		if not counter.warned then
			counter.warned = true
			table.insert(diag, { level = "warning", path = path, message = "expansion stopped after " .. tostring(M.MAX_NODES) .. " nodes" })
		end
		return node
	end
	if type(node) ~= "table" then
		return node
	end
	if node.kind ~= "component" then
		local out: { [string]: any } = {}
		for k, v in node do
			out[k] = v
		end
		if idPrefix ~= "" then
			out.id = idPrefix .. tostring(node.id)
		end
		for _, key in TEXT_KEYS do
			if out[key] ~= nil then
				out[key] = resolve(out[key], props, path .. "/" .. key, diag)
			end
		end
		if out.kind == "icon" and isParam(out.name) then
			local r = resolve(out.name, props, path .. "/name", diag)
			out.name = if type(r) == "string" then r else tostring(r)
		end
		if type(out.children) == "table" then
			local kids: { any } = {}
			for i, child in out.children do
				kids[i] = expandNode(child, doc, props, idPrefix, path .. "/" .. childId(child, i), diag, counter, stack)
			end
			out.children = kids
		end
		return out
	end

	-- component: symbol instance or registry placeholder
	local name = node.name
	local sym = type(doc.symbols) == "table" and doc.symbols[name] or nil
	if not (type(sym) == "table" and type(sym.body) == "table") then
		return node
	end
	local symKey = tostring(name)
	if stack[symKey] then
		table.insert(diag, { level = "warning", path = path, message = "symbol cycle at " .. symKey })
		return node
	end
	local p: { [string]: any } = {}
	if type(sym.props) == "table" then
		for k in sym.props do
			p[k] = if type(node.props) == "table" then node.props[k] else nil
		end
	end
	local prefix = tostring(node.id) .. "~s:"
	stack[symKey] = true
	local expanded: { any } = {}
	for i, child in sym.body do
		expanded[i] = expandNode(child, doc, p, prefix, path .. "/" .. childId(child, i), diag, counter, stack)
	end
	stack[symKey] = nil
	if #expanded == 1 then
		return expanded[1]
	end
	-- Several roots: keep them as a synthetic frame that must not lay them out itself.
	local synthetic: { [string]: any } = { id = node.id, kind = "frame", layout = "horizontal", children = expanded, ["$synthetic"] = true }
	return synthetic
end

-- Builds the renderable spec of `doc.pages[index]`, expanding symbols on the way.
function M.page(doc: any, index: number, diag: { validate.Diag }): PageSpec
	local page = doc.pages[index]
	local counter: { n: number, warned: boolean? } = { n = 0 }
	local stack: { [string]: boolean } = {}
	local tree: { any } = {}
	for i, node in page.tree do
		tree[i] = expandNode(node, doc, nil, "", "/pages/" .. tostring(index) .. "/tree/" .. childId(node, i), diag, counter, stack)
	end
	local state: { [string]: string } = {}
	if type(page.state) == "table" then
		for k, v in page.state do
			state[tostring(k)] = tostring(v)
		end
	end
	return {
		index = index,
		id = tostring(page.id or ("page" .. tostring(index))),
		name = tostring(page.name or ("page " .. tostring(index))),
		group = tostring(page.group or ""),
		state = state,
		width = if type(page.width) == "number" then page.width else 0,
		height = if type(page.height) == "number" then page.height else 0,
		background = page.background,
		layout = page.layout,
		gap = page.gap,
		padding = page.padding,
		tree = tree,
		nodes = counter.n,
	}
end

-- Page index list with group order of first appearance, for pickers and canvas layout.
function M.pageIndex(doc: any): { { index: number, id: string, name: string, group: string } }
	local out: { any } = {}
	if type(doc.pages) ~= "table" then
		return out
	end
	for i, page in doc.pages do
		table.insert(out, {
			index = i,
			id = tostring(type(page) == "table" and page.id or ("page" .. tostring(i))),
			name = tostring(type(page) == "table" and page.name or ("page " .. tostring(i))),
			group = tostring(type(page) == "table" and page.group or ""),
		})
	end
	return out
end

return M

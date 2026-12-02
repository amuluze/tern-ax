--!strict
-- The subset of `tern.ui` the preview calls, typed so the analyzer sees single values
-- (Tern's own `any` receivers expand into unknown multiple returns at call sites).

local M = {}

export type Spans = any

export type UI = {
	text: (spans: Spans) -> any,
	span: (t: string, s: string?) -> any,
	col: (children: { any }) -> any,
	lines: (children: { any }) -> any,
	row: (children: { any }) -> any,
	rule: (label: Spans) -> any,
	kv: (items: { { Spans } }) -> any,
	badge: (t: string, tone: string) -> any,
	button: (t: string?, props: { [string]: any }?) -> any,
	card: (head: Spans, children: { any }, props: { [string]: any }?) -> any,
	el: (tag: string, props: { [string]: any }?, children: { any }?) -> any,
	node: (kind: string, props: { [string]: any }?, children: { any }?) -> any,
}

local none = function(): any
	return {}
end

-- A UI whose calls only register sheet classes: no live nodes are built.
function M.stub(): UI
	return {
		text = none, span = none, col = none, lines = none, row = none, rule = none,
		kv = none, badge = none, button = none, card = none, el = none, node = none,
	} :: any
end

return M


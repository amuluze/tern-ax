--!strict
-- Structural checks of a decoded .ax document. The viewer is lenient: only an unsupported
-- format version stops rendering; everything else becomes a diagnostic.

local schema = require("./schema")

export type Diag = { level: string, path: string, message: string }

export type Report = {
	version: string?,
	errors: { Diag },
	warnings: { Diag },
	infos: { Diag },
}

local M = {}

-- Fields a part node may carry besides its variant.
local PART_FIELDS: { [string]: boolean } = { label = true, supporting = true, icon = true, count = true, selected = true, state = true }

-- "1.6" -> 1, 6; nil when the string is not a dotted version.
local function parseVersion(s: string): (number?, number?)
	local major, minor = string.match(s, "^(%d+)%.(%d+)$")
	if not major or not minor then
		return nil, nil
	end
	return tonumber(major), tonumber(minor)
end

local function isTokenRef(v: any): boolean
	return type(v) == "string" and string.sub(v, 1, 1) == "$" and #v > 1
end

local function report(tokens: { [string]: any }?, v: any, path: string, out: { Diag }, root: boolean?)
	if type(v) == "table" then
		if isTokenRef(v.asset) then
			return
		end
		for k, child in v do
			if not (root and k == "children") then
				report(tokens, child, path, out, false)
			end
		end
		return
	end
	if isTokenRef(v) then
		local name = string.sub(v, 2)
		if not (tokens and tokens[name] ~= nil) then
			table.insert(out, { level = "warning", path = path, message = "undeclared token " .. v })
		end
	end
end

local function validateNode(node: any, path: string, doc: any, rep: Report)
	if type(node) ~= "table" then
		table.insert(rep.warnings, { level = "warning", path = path, message = "node is not an object" })
		return
	end
	local kind = node.kind
	if type(kind) ~= "string" or not schema.NODE_KINDS[kind] then
		table.insert(rep.warnings, { level = "warning", path = path, message = "unknown node kind " .. tostring(kind) })
		return
	end
	if type(node.id) ~= "string" then
		table.insert(rep.warnings, { level = "warning", path = path, message = kind .. " node has no id" })
	end
	local allowed = schema.NODE_KEYS[kind]
	if allowed then
		local names: { string } = {}
		for k in node do
			if not allowed[k] then
				table.insert(names, k)
			end
		end
		table.sort(names)
		if #names > 0 then
			table.insert(rep.warnings, { level = "warning", path = path, message = kind .. " has unknown keys: " .. table.concat(names, ", ") })
		end
	end
	report(doc.tokens, node, path, rep.warnings, true)
	if kind == "component" then
		local name = node.name
		local known = (type(doc.symbols) == "table" and doc.symbols[name] ~= nil)
			or (type(doc.components) == "table" and doc.components[name] ~= nil)
		if not known then
			table.insert(rep.infos, { level = "info", path = path, message = "component " .. tostring(name) .. " is not in this file (drawn as a placeholder)" })
		end
	elseif kind == "part" then
		local spec = schema.PARTS[node.part]
		if not spec then
			table.insert(rep.warnings, { level = "warning", path = path, message = "unknown part " .. tostring(node.part) })
		else
			if node.variant ~= nil and not spec.variants[node.variant] then
				table.insert(rep.warnings, { level = "warning", path = path, message = "part " .. node.part .. " has no variant " .. tostring(node.variant) })
			end
			local bad: { string } = {}
			for field in PART_FIELDS do
				if node[field] ~= nil and not spec.fields[field] then
					table.insert(bad, field)
				end
			end
			if #bad > 0 then
				table.insert(rep.warnings, { level = "warning", path = path, message = "part " .. node.part .. " does not take: " .. table.concat(bad, ", ") })
			end
		end
	elseif kind == "overlay" then
		if node.anchor ~= nil and not schema.ANCHORS[node.anchor] then
			table.insert(rep.warnings, { level = "warning", path = path, message = "unknown overlay anchor " .. tostring(node.anchor) })
		end
	end
	local kids = node.children
	if type(kids) == "table" then
		for i, child in kids do
			validateNode(child, path .. "/" .. tostring(child and child.id or ("#" .. tostring(i))), doc, rep)
		end
	end
end

-- Validates `doc`; `version` is nil only when the document has no usable version header.
function M.validate(doc: any): Report
	local rep: Report = { version = nil, errors = {}, warnings = {}, infos = {} }
	if type(doc) ~= "table" then
		table.insert(rep.errors, { level = "error", path = "/", message = "document is not a JSON object" })
		return rep
	end
	local raw = doc.ax
	if type(raw) ~= "string" then
		table.insert(rep.errors, { level = "error", path = "/ax", message = "missing format version (\"ax\")" })
		return rep
	end
	local major, minor = parseVersion(raw)
	if not major or not minor then
		table.insert(rep.errors, { level = "error", path = "/ax", message = "malformed format version " .. raw })
		return rep
	end
	if major ~= schema.SUPPORTED_MAJOR or minor > schema.MAX_MINOR then
		table.insert(rep.errors, {
			level = "error",
			path = "/ax",
			message = "unsupported format version " .. tostring(raw) .. " (this viewer reads " .. schema.SUPPORTED_MAJOR .. ".0-" .. schema.SUPPORTED_MAJOR .. "." .. schema.MAX_MINOR .. ")",
		})
		return rep
	end
	rep.version = raw

	for k in doc do
		if not schema.TOP_LEVEL_KEYS[k] then
			table.insert(rep.warnings, { level = "warning", path = "/", message = "unknown top-level key " .. tostring(k) })
		end
	end

	if type(doc.tokens) == "table" then
		for name, tok in doc.tokens do
			local path = "/tokens/" .. tostring(name)
			if type(tok) ~= "table" then
				table.insert(rep.warnings, { level = "warning", path = path, message = "token is not an object" })
			else
				if tok["$type"] ~= nil and not schema.TOKEN_TYPES[tok["$type"]] then
					table.insert(rep.warnings, { level = "warning", path = path, message = "unknown token type " .. tostring(tok["$type"]) })
				end
				local v = tok["$value"]
				if type(v) == "table" then
					if v.light == nil or v.dark == nil then
						table.insert(rep.warnings, { level = "warning", path = path, message = "light/dark token needs both values" })
					end
				elseif v == nil then
					table.insert(rep.warnings, { level = "warning", path = path, message = "token has no $value" })
				end
			end
		end
	end

	local pages = doc.pages
	if type(pages) ~= "table" or #pages == 0 then
		table.insert(rep.errors, { level = "error", path = "/pages", message = "document has no pages" })
		return rep
	end
	for i, page in pages do
		local path = "/pages/" .. tostring(i)
		if type(page) ~= "table" then
			table.insert(rep.errors, { level = "error", path = path, message = "page is not an object" })
		else
			for k in page do
				if not schema.PAGE_KEYS[k] then
					table.insert(rep.warnings, { level = "warning", path = path, message = "unknown page key " .. tostring(k) })
				end
			end
			if type(page.id) ~= "string" then
				table.insert(rep.warnings, { level = "warning", path = path, message = "page has no id" })
			end
			if type(page.width) ~= "number" or type(page.height) ~= "number" then
				table.insert(rep.warnings, { level = "warning", path = path, message = "page has no fixed width/height" })
			end
			if type(page.tree) ~= "table" then
				table.insert(rep.errors, { level = "error", path = path .. "/tree", message = "page has no tree" })
			else
				for j, node in page.tree do
					validateNode(node, path .. "/tree/" .. tostring(type(node) == "table" and node.id or ("#" .. tostring(j))), doc, rep)
				end
			end
		end
	end
	return rep
end

return M

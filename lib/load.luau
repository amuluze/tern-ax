--!strict
-- Loads an .ax document from bytes or a file and prepares every page for rendering.

local json = require("./json")
local validate = require("./validate")
local expand = require("./expand")

export type Diag = validate.Diag

export type Loaded = {
	path: string,
	ok: boolean,
	error: string?,
	doc: any?,
	pages: { expand.PageSpec },
	diag: { Diag },
	version: string?,
	hash: string,
}

export type ReadFile = (path: string) -> string?

local MAX_BYTES = 8 * 1024 * 1024

local M = {}

local crypto: ((string) -> string)? = nil

-- The host installs Tern's native SHA-256 (a 2 MiB design hashes in microseconds); the
-- pure FNV mix is the fallback for tests, where no VM is present.
function M.setHash(fn: (string) -> string)
	crypto = fn
end

function M.hash(text: string): string
	if crypto then
		local ok, h = pcall(crypto, text)
		if ok and type(h) == "string" and h ~= "" then
			return h
		end
	end
	return json.hash(text)
end

-- Pages expand on first access: only the page a preview shows (or every page for the
-- overview) pays for symbol expansion, instead of re-expanding the whole document on reload.
local function pageTable(doc: any, diag: { Diag }): { expand.PageSpec }
	local count = if type(doc.pages) == "table" then #doc.pages else 0
	local cache: { [number]: expand.PageSpec } = {}
	local pages = setmetatable({}, {
		__len = function(): number
			return count
		end,
		__index = function(_: any, i: any): any
			if type(i) ~= "number" or i < 1 or i > count then
				return nil
			end
			local p = cache[i]
			if p == nil then
				p = expand.page(doc, i, diag)
				cache[i] = p
			end
			return p
		end,
	}) :: any
	return pages
end

function M.fromDoc(doc: any, path: string, hash: string): Loaded
	local out: Loaded = { path = path, ok = false, doc = nil, pages = {}, diag = {}, version = nil, hash = hash }
	local rep = validate.validate(doc)
	for _, d in rep.errors do
		table.insert(out.diag, d)
	end
	for _, d in rep.warnings do
		table.insert(out.diag, d)
	end
	out.version = rep.version
	if #rep.errors > 0 then
		out.error = rep.errors[1].message
		return out
	end
	if type(doc.pages) ~= "table" or #doc.pages == 0 then
		out.error = "no pages in the document"
		return out
	end
	out.pages = pageTable(doc, out.diag) :: any
	out.ok = true
	out.doc = doc
	return out
end

function M.text(text: string, path: string, knownHash: string?): Loaded
	local hash = knownHash or M.hash(text)
	local ok, doc = pcall(json.decode, text)
	if not ok then
		return {
			path = path, ok = false, doc = nil, pages = {}, diag = {},
			version = nil, error = "invalid JSON: " .. tostring(doc), hash = hash,
		}
	end
	return M.fromDoc(doc, path, hash)
end

function M.load(path: string, readFile: ReadFile): Loaded
	if path == "" then
		return { path = "", ok = false, doc = nil, pages = {}, diag = {}, version = nil, error = "no file given", hash = "" }
	end
	local ok, text = pcall(readFile, path)
	if not ok or type(text) ~= "string" then
		return {
			path = path, ok = false, doc = nil, pages = {}, diag = {}, version = nil,
			error = "cannot read " .. path, hash = "",
		}
	end
	if #text > MAX_BYTES then
		return {
			path = path, ok = false, doc = nil, pages = {}, diag = {}, version = nil,
			error = "file is larger than 8 MiB", hash = "",
		}
	end
	return M.text(text, path)
end

return M

--!strict
-- Lucide icon geometry for `icon` nodes: kebab-case names plus Lucide's aliases, loaded
-- from the plugin's icons.json (tools/gen-icons.mjs regenerates it).

local json = require("./json")

local M = {}

type Table = { icons: { [string]: string }, aliases: { [string]: string } }

local data: Table? = nil
local lookup: { [string]: string | boolean } = {}
local svgCache: { [string]: string | boolean } = {}
local SVG_OPEN = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'

local function kebab(name: string): string
	local out = string.gsub(name, "(%u)", "-%1")
	out = string.lower(out)
	out = string.gsub(out, "^%-+", "")
	out = string.gsub(out, "[_%s]+", "-")
	return out
end

-- Reads "icons.json" (resolved against the plugin directory by tern.fs).
function M.load(read: (path: string) -> string?): boolean
	local text = read("icons.json")
	if type(text) ~= "string" then
		return false
	end
	local ok, parsed = pcall(json.decode, text)
	if not ok or type(parsed) ~= "table" or type(parsed.icons) ~= "table" then
		return false
	end
	data = parsed
	lookup = {}
	svgCache = {}
	return true
end

-- Tests and callers that already hold the table.
function M.set(t: any)
	if type(t) == "table" and type(t.icons) == "table" then
		data = t
		lookup = {}
		svgCache = {}
	end
end

-- The inner SVG markup of `name` (kebab-case or PascalCase), or nil when unknown.
function M.inner(name: string?): string?
	local d = data
	if type(name) ~= "string" or name == "" or not d then
		return nil
	end
	local cached = lookup[name]
	if cached ~= nil then
		return if type(cached) == "string" then cached else nil
	end
	local n = kebab(name)
	local inner = d.icons[n]
	if not inner then
		local alias = d.aliases[n]
		inner = if alias then d.icons[alias] else nil
	end
	lookup[name] = inner or false
	return inner
end

-- The full `<svg>` wrapper for `name`, cached by name (known icons repeat across pages).
function M.svg(name: string?): string?
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local cached = svgCache[name]
	if cached ~= nil then
		return if type(cached) == "string" then cached else nil
	end
	local inner = M.inner(name)
	local svg = if inner then SVG_OPEN .. inner .. "</svg>" else false
	svgCache[name] = svg
	return if svg == false then nil else svg
end

function M.count(): number
	local d = data
	if not d then
		return 0
	end
	local n = 0
	for _ in d.icons do
		n += 1
	end
	return n
end

return M

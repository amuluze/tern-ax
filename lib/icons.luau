--!strict
-- Lucide icon geometry for `icon` nodes: kebab-case names plus Lucide's aliases, loaded
-- from the plugin's icons.json (tools/gen-icons.mjs regenerates it).

local json = require("./json")

local M = {}

type Table = { icons: { [string]: string }, aliases: { [string]: string } }

local data: Table? = nil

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
	return true
end

-- Tests and callers that already hold the table.
function M.set(t: any)
	if type(t) == "table" and type(t.icons) == "table" then
		data = t
	end
end

-- The inner SVG markup of `name` (kebab-case or PascalCase), or nil when unknown.
function M.inner(name: string?): string?
	local d = data
	if type(name) ~= "string" or name == "" or not d then
		return nil
	end
	local n = kebab(name)
	local inner = d.icons[n]
	if inner then
		return inner
	end
	local alias = d.aliases[n]
	return if alias then d.icons[alias] else nil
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

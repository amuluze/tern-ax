--!strict
-- A minimal deterministic JSON encoder for plain Lua values (sorted keys), used where
-- Tern's tern.json is not available (tests) and for hashing.

local M = {}

local nativeDecode: ((string) -> any)? = nil

-- Hosts with Tern's native decoder install it here; tests keep the pure Lua parser.
function M.setDecode(fn: ((string) -> any)?)
	nativeDecode = fn
end

local function escape(s: string): string
	return (string.gsub(s, '[%c"\\]', function(c: string): string
		if c == '"' then
			return '\\"'
		elseif c == "\\" then
			return "\\\\"
		elseif c == "\n" then
			return "\\n"
		elseif c == "\r" then
			return "\\r"
		elseif c == "\t" then
			return "\\t"
		end
		return string.format("\\u%04x", string.byte(c))
	end))
end

local function isArray(t: { any }): boolean
	local n = 0
	for k in t do
		if type(k) ~= "number" then
			return false
		end
		n += 1
	end
	return n == 0 or n == #t
end

function M.encode(v: any): string
	local kind = type(v)
	if kind == "nil" then
		return "null"
	elseif kind == "boolean" then
		return (if v then "true" else "false")
	elseif kind == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return "null"
		elseif v == math.floor(v) and math.abs(v) < 2 ^ 53 then
			return string.format("%d", v)
		end
		return tostring(v)
	elseif kind == "string" then
		return '"' .. escape(v) .. '"'
	elseif kind == "table" then
		if isArray(v) then
			local parts: { string } = {}
			for i = 1, #v do
				table.insert(parts, M.encode(v[i]))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys: { string } = {}
		for k in v do
			table.insert(keys, tostring(k))
		end
		table.sort(keys)
		local parts: { string } = {}
		for _, k in keys do
			table.insert(parts, '"' .. escape(k) .. '":' .. M.encode(v[k]))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("cannot encode " .. kind .. " as JSON")
end

-- Two 32-bit mixing lanes over the bytes: a cheap, stable 16-hex content signature.
function M.hash(s: string): string
	local h1, h2 = 0x811c9dc5, 0x9e3779b9
	local mask = 0xffffffff
	for i = 1, #s do
		local b = string.byte(s, i)
		h1 = (bit32.lrotate(bit32.bxor(h1, b), 1) * 31) % 0x100000000
		h2 = (bit32.lrotate(bit32.bxor(h2, b + i % 256), 3) * 131) % 0x100000000
	end
	return string.format("%08x%08x", bit32.band(h1, mask), bit32.band(h2, mask))
end

-- A small JSON reader: throws with a byte offset on the first syntax error.
local function decodeAt(s: string, i: number): (any, number)
	local n = #s
	local function skip()
		while i <= n do
			local c = string.byte(s, i)
			if c == 32 or c == 9 or c == 10 or c == 13 then
				i += 1
			else
				break
			end
		end
	end
	skip()
	local c = string.sub(s, i, i)
	if c == "{" then
		i += 1
		local obj: { [string]: any } = {}
		skip()
		if string.sub(s, i, i) == "}" then
			return obj, i + 1
		end
		while true do
			skip()
			if string.sub(s, i, i) ~= '"' then
				error("expected object key at byte " .. tostring(i))
			end
			local k
			k, i = decodeAt(s, i)
			skip()
			if string.sub(s, i, i) ~= ":" then
				error("expected ':' at byte " .. tostring(i))
			end
			local v
			v, i = decodeAt(s, i + 1)
			obj[k] = v
			skip()
			local d = string.sub(s, i, i)
			if d == "," then
				i += 1
			elseif d == "}" then
				return obj, i + 1
			else
				error("expected ',' or '}' at byte " .. tostring(i))
			end
		end
	elseif c == "[" then
		i += 1
		local arr: { any } = {}
		skip()
		if string.sub(s, i, i) == "]" then
			return arr, i + 1
		end
		while true do
			local v
			v, i = decodeAt(s, i)
			table.insert(arr, v)
			skip()
			local d = string.sub(s, i, i)
			if d == "," then
				i += 1
			elseif d == "]" then
				return arr, i + 1
			else
				error("expected ',' or ']' at byte " .. tostring(i))
			end
		end
	elseif c == '"' then
		local out: { string } = {}
		i += 1
		while i <= n do
			local ch = string.sub(s, i, i)
			if ch == '"' then
				return table.concat(out), i + 1
			elseif ch == "\\" then
				local e = string.sub(s, i + 1, i + 1)
				if e == "u" then
					local hex = string.sub(s, i + 2, i + 5)
					local code = tonumber(hex, 16)
					if not code then
						error("bad unicode escape at byte " .. tostring(i))
					end
					if code >= 0xd800 and code <= 0xdbff and string.sub(s, i + 6, i + 7) == "\\u" then
						local low = tonumber(string.sub(s, i + 8, i + 11), 16)
						if low and low >= 0xdc00 and low <= 0xdfff then
							code = 0x10000 + (code - 0xd800) * 0x400 + (low - 0xdc00)
							i += 6
						end
					end
					table.insert(out, utf8.char(code))
					i += 6
				else
					local map: { [string]: string } = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
					local rep = map[e]
					if not rep then
						error("bad escape at byte " .. tostring(i))
					end
					table.insert(out, rep)
					i += 2
				end
			else
				table.insert(out, ch)
				i += 1
			end
		end
		error("unterminated string")
	elseif string.sub(s, i, i + 3) == "true" then
		return true, i + 4
	elseif string.sub(s, i, i + 4) == "false" then
		return false, i + 5
	elseif string.sub(s, i, i + 3) == "null" then
		return nil, i + 4
	else
		local start = i
		while i <= n and string.find(string.sub(s, i, i), "[%d%+%-%.eE]") do
			i += 1
		end
		if i == start then
			error("unexpected character at byte " .. tostring(i))
		end
		local num = tonumber(string.sub(s, start, i - 1))
		if not num then
			error("bad number at byte " .. tostring(start))
		end
		return num, i
	end
end

function M.decode(s: string): any
	if nativeDecode then
		local ok, v = pcall(nativeDecode, s)
		if ok then
			return v
		end
		-- Fall back to the pure decoder for a stable error message.
	end
	local v, i = decodeAt(s, 1)
	local rest = string.sub(s, i)
	if string.find(rest, "[^%s]") then
		error("trailing content at byte " .. tostring(i))
	end
	return v
end

return M

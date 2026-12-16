--!strict
-- Finds the .ax designs under a folder. The directory reader is injected, so the panel block
-- (host.luau) and the tests drive the same walk.

export type Entry = {
	path: string, -- the design's path, as the walk built it
	rel: string, -- its path below `root`, what the panel lists
	name: string, -- its file name
}

export type Result = {
	root: string, -- the folder listed: `<root>/.pen` when the workspace has one, else `<root>`
	files: { Entry }, -- sorted by `rel`
	truncated: boolean, -- a bound stopped the walk before the tree ended
	dirs: number, -- directories listed
}

export type Options = {
	maxDepth: number?, -- deepest directory below the root that is listed (default MAX_DEPTH)
	maxDirs: number?, -- directories listed at most (default MAX_DIRS)
	maxFiles: number?, -- designs kept at most (default MAX_FILES)
}

local M = {}

-- Bounds keep a block's init inside the host's 2s budget on a large tree.
M.MAX_DEPTH = 8
M.MAX_DIRS = 400
M.MAX_FILES = 500

-- Axiom workspaces keep their designs here; a `.ax` elsewhere in the tree is usually a test fixture.
M.PEN_DIR = ".pen"

-- Generated or vendored folders never hold a design worth listing.
local SKIP: { [string]: boolean } = {
	build = true,
	dist = true,
	node_modules = true,
	target = true,
	vendor = true,
}

local function isDesign(name: string): boolean
	return string.match(string.lower(name), "%.ax$") ~= nil
end

local function skipDir(name: string): boolean
	return string.sub(name, 1, 1) == "." or SKIP[name] == true
end

-- `list` returns a directory's entry names, or nil when the path is not a readable directory.
function M.scan(root: string, list: (path: string) -> { string }?, opts: Options?): Result
	local maxDepth = if opts and opts.maxDepth then opts.maxDepth else M.MAX_DEPTH
	local maxDirs = if opts and opts.maxDirs then opts.maxDirs else M.MAX_DIRS
	local maxFiles = if opts and opts.maxFiles then opts.maxFiles else M.MAX_FILES
	local pen = root .. "/" .. M.PEN_DIR
	local listed = if root ~= "" and list(pen) ~= nil then pen else root
	local files: { Entry } = {}
	local dirs = 0
	local truncated = false
	local queue: { { path: string, depth: number, rel: string } } = { { path = listed, depth = 0, rel = "" } }
	local head = 1
	while head <= #queue do
		local dir = queue[head]
		head += 1
		if dirs >= maxDirs then
			-- The queue still holds a directory, so the tree is larger than the bound.
			truncated = true
			break
		end
		local names = list(dir.path)
		if names ~= nil then
			dirs += 1
			for _, name in names do
				local rel = if dir.rel == "" then name else dir.rel .. "/" .. name
				if isDesign(name) then
					if #files >= maxFiles then
						truncated = true
						break
					end
					table.insert(files, { path = dir.path .. "/" .. name, rel = rel, name = name })
				elseif dir.depth < maxDepth and not skipDir(name) then
					table.insert(queue, { path = dir.path .. "/" .. name, depth = dir.depth + 1, rel = rel })
				end
			end
		end
		if truncated then
			break
		end
	end
	table.sort(files, function(a: Entry, b: Entry): boolean
		local la, lb = string.lower(a.rel), string.lower(b.rel)
		return if la ~= lb then la < lb else a.rel < b.rel
	end)
	return { root = listed, files = files, truncated = truncated, dirs = dirs }
end

return M

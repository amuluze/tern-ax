--!strict
-- Closed sets of the .ax format, mirroring Axiom's axSchema.ts (AX_FORMAT_VERSION 1.6).
-- Rendering never needs these to be exhaustive, validation reports what falls outside.

local M = {}

M.SUPPORTED_MAJOR = 1
M.MAX_MINOR = 6

M.TOP_LEVEL_KEYS = ({
	ax = true,
	name = true,
	tokens = true,
	components = true,
	symbols = true,
	pages = true,
}) :: { [string]: boolean }

M.PAGE_KEYS = ({
	id = true,
	name = true,
	layout = true,
	gap = true,
	padding = true,
	group = true,
	state = true,
	width = true,
	height = true,
	background = true,
	tree = true,
}) :: { [string]: boolean }

M.NODE_KINDS = ({
	component = true,
	part = true,
	frame = true,
	text = true,
	icon = true,
	rect = true,
	ellipse = true,
	path = true,
	image = true,
	overlay = true,
}) :: { [string]: boolean }

local BOX_KEYS: { [string]: boolean } = {
	id = true,
	kind = true,
	width = true,
	height = true,
	fill = true,
	stroke = true,
	strokeWidth = true,
	cornerRadius = true,
	shadow = true,
	theme = true,
}

M.NODE_KEYS = ({
	component = { id = true, kind = true, name = true, variant = true, props = true, fixture = true, slot = true },
	part = { id = true, kind = true, part = true, variant = true, label = true, supporting = true, icon = true, count = true, selected = true, state = true },
	frame = {
		id = true, kind = true, layout = true, gap = true, padding = true, width = true, height = true,
		justifyContent = true, alignItems = true, clip = true, theme = true, children = true,
		fill = true, stroke = true, strokeWidth = true, cornerRadius = true, shadow = true,
	},
	text = {
		id = true, kind = true, text = true, fontSize = true, fontWeight = true, fontFamily = true,
		lineHeight = true, letterSpacing = true, textAlign = true, wrap = true, fill = true,
		width = true, height = true, theme = true, shadow = true,
	},
	icon = { id = true, kind = true, name = true, size = true, fill = true, shadow = true, theme = true },
	rect = BOX_KEYS,
	ellipse = (function()
		local keys: { [string]: boolean } = {}
			for k, v in BOX_KEYS do
				keys[k] = v
			end
		keys.innerRadius = true
		keys.kind = true
		return keys
	end)(),
	path = { id = true, kind = true, geometry = true, viewBox = true, fill = true, stroke = true, shadow = true, width = true, height = true, theme = true },
	image = { id = true, kind = true, asset = true, mode = true, width = true, height = true, cornerRadius = true, theme = true },
	overlay = { id = true, kind = true, anchor = true, offset = true, scrim = true, children = true },
}) :: { [string]: { [string]: boolean } }

M.TOKEN_TYPES = ({
	color = true,
	dimension = true,
	fontFamily = true,
	fontWeight = true,
	number = true,
}) :: { [string]: boolean }

-- Part vocabulary: variants a part may take, and which fields besides `variant` it accepts.
M.PARTS = ({
	statusTag = { variants = { running = true, completed = true, paused = true, failed = true }, fields = { label = true } },
	divider = { variants = {}, fields = {} },
	bubble = { variants = { assistant = true, user = true }, fields = { label = true } },
	banner = { variants = {}, fields = { label = true, icon = true } },
	actionButton = { variants = { secondary = true, primary = true }, fields = { label = true, icon = true } },
	mentionBadge = { variants = {}, fields = { label = true } },
}) :: { [string]: { variants: { [string]: boolean }, fields: { [string]: boolean } } }

-- Nine-grid overlay anchors; `center` alone is the exact middle.
M.ANCHORS = ({
	["top-left"] = true,
	["top-center"] = true,
	["top-right"] = true,
	["center-left"] = true,
	["center"] = true,
	["center-right"] = true,
	["bottom-left"] = true,
	["bottom-center"] = true,
	["bottom-right"] = true,
}) :: { [string]: boolean }

return M

-- State of one world-space RMB gesture, owned from MousePress to MouseRelease.
local click = {}

local function commandOptions()
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	if Spring.GetInvertQueueKey() then
		shift = not shift
	end
	local coded = CMD.OPT_RIGHT
		+ (alt and CMD.OPT_ALT or 0)
		+ (ctrl and CMD.OPT_CTRL or 0)
		+ (meta and CMD.OPT_META or 0)
		+ (shift and CMD.OPT_SHIFT or 0)
	return { right = true, alt = alt, ctrl = ctrl, meta = meta, shift = shift, coded = coded }
end

---@param desc CommandDescription
function click.cursorName(desc)
	return (desc.cursor and desc.cursor ~= "" and desc.cursor) or desc.name
end

function click.begin(x, y, threshold, desc)
	local cursor, cursorScale = Spring.GetMouseCursor()
	if desc then
		cursor = click.cursorName(desc) or cursor
	end
	return {
		x = x,
		y = y,
		distance = 0,
		threshold = threshold,
		cursor = cursor,
		cursorScale = cursorScale,
	}
end

-- Count the path, including the last segment if no MouseMove preceded release.
function click.isDrag(press, x, y)
	local dx, dy = x - press.x, y - press.y
	press.distance = press.distance + math.floor(math.sqrt(dx * dx + dy * dy))
	press.x, press.y = x, y
	return press.distance > press.threshold
end

function click.issue(press, handler)
	if press.unit and Spring.GetUnitIsDead(press.unit) ~= false then
		return
	end
	if press.feature and not Spring.ValidFeatureID(press.feature) then
		return
	end
	if not press.params then
		return
	end
	local options = commandOptions()
	if not handler:CommandNotify(press.id, press.params, options) then
		Spring.GiveOrder(press.id, press.params, options.coded)
	end
end

return click

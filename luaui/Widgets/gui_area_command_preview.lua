local widget = widget ---@type Widget

if not Script.GetCallInList().DrawAreaCommandDrag then
	return false
end

function widget:GetInfo()
	return {
		name = "Area Command Preview",
		desc = "Draws previews for circular area commands.",
		author = "eun-ice",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local preview = require("modules/graphics/area_command_preview").New()

-- Command queue alpha can be zero when lines are hidden. Keep the preview's own opacity.
function widget:DrawAreaCommandDrag(cmdID, x, y, z, radius, onMiniMap, r, g, b, _a)
	if onMiniMap then
		return preview:DrawInMiniMap(cmdID, x, z, radius, r, g, b)
	end

	preview:DrawWorld(cmdID, x, y, z, radius, r, g, b)
	return true
end

function widget:Shutdown()
	preview:Delete()
end

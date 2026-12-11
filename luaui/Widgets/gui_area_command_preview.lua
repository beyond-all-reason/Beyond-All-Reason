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

function widget:DrawAreaCommandDrag(cmdID, x, y, z, radius, onMiniMap)
	if onMiniMap then
		return preview:DrawInMiniMap(cmdID, x, z, radius)
	end

	preview:DrawWorld(cmdID, x, y, z, radius)
	return true
end

function widget:Shutdown()
	preview:Delete()
end

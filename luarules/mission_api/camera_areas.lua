---
--- How the areas that CameraShowsArea waits for reach the players' cameras and back:
--- api_missions_triggers.lua publishes their shapes, api_mission_camera_areas.lua sends
--- when one comes into or goes out of a player's view.
---

local PREFIX = "MissionCameraArea:"
local PATTERN = "^" .. PREFIX .. "(%d+):([01])$"

local RIM_POINTS = 8
-- Pushed out so the polygon through them holds the whole circle.
local RIM_SCALE = 1 / math.cos(math.pi / RIM_POINTS)

return {
	-- Game rules param: the shapes as a JSON list, `false` for an area name that has no area.
	AreasParam = "missionCameraAreas",

	CheckIntervalFrames = math.floor(0.5 * Game.gameSpeed),

	---@param areaIndex integer the area's place in the list
	---@param shown boolean
	---@return string message the Lua rules message that carries the change
	Message = function(areaIndex, shown)
		return PREFIX .. areaIndex .. ":" .. (shown and "1" or "0")
	end,

	---@param message string
	---@return integer? areaIndex nil for a message that carries no camera area
	---@return boolean? shown
	Read = function(message)
		local areaIndex, shown = message:match(PATTERN)
		if areaIndex then
			return tonumber(areaIndex), shown == "1"
		end
	end,

	---The ground points that are all on screen when the whole area is.
	---@param area table a rectangle { x1, z1, x2, z2 } or circle { x, z, radius }
	---@return number[] points x1, z1, x2, z2, ...
	GetAreaPoints = function(area)
		if area.x1 then
			return { area.x1, area.z1, area.x2, area.z1, area.x2, area.z2, area.x1, area.z2 }
		end
		local points = { area.x, area.z }
		local radius = area.radius * RIM_SCALE
		for i = 1, RIM_POINTS do
			local angle = 2 * math.pi * i / RIM_POINTS
			points[#points + 1] = area.x + radius * math.cos(angle)
			points[#points + 1] = area.z + radius * math.sin(angle)
		end
		return points
	end,
}

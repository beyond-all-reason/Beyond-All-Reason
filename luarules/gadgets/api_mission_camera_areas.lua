local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission camera areas",
		desc = "Tells synced code when an area the Mission API waits for comes into or goes out of the player's view",
		date = "2026-12-02",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	return false
end

local CameraAreas = VFS.Include("luarules/mission_api/camera_areas.lua")

local spGetGroundHeight = Spring.GetGroundHeight
local spIsSphereInView = Spring.IsSphereInView

local publishedAreas
local areaPoints = {}
local isShown = {}

-- Over water the player sees the surface, not the sea floor.
local function arePointsInView(points)
	for i = 1, #points, 2 do
		local x, z = points[i], points[i + 1]
		if not spIsSphereInView(x, math.max(spGetGroundHeight(x, z), 0), z) then
			return false
		end
	end
	return true
end

-- Sent as a Lua rules message, the change reaches RecvLuaMsg on every client on the same frame.
function gadget:GameFrame(frameNumber)
	if frameNumber % CameraAreas.CheckIntervalFrames ~= 0 or Spring.GetSpectatingState() then
		return
	end

	local published = Spring.GetGameRulesParam(CameraAreas.AreasParam)
	if published ~= publishedAreas then
		publishedAreas = published
		for areaIndex, area in ipairs(Json.decode(published)) do
			areaPoints[areaIndex] = area and CameraAreas.GetAreaPoints(area)
		end
	end

	for areaIndex, points in ipairs(areaPoints) do
		local shown = points and arePointsInView(points) or false
		if shown ~= (isShown[areaIndex] or false) then
			isShown[areaIndex] = shown
			Spring.SendLuaRulesMsg(CameraAreas.Message(areaIndex, shown))
		end
	end
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam(CameraAreas.AreasParam) then
		gadgetHandler:RemoveGadget()
	end
end

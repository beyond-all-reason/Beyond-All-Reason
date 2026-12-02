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
local areas = {}
local isShown = {}

-- The camera's frustum, near and far planes included, so a point behind the camera is never in view.
local function isAreaInView(area)
	local points = CameraAreas.GetAreaPoints(area)
	for i = 1, #points, 2 do
		local x, z = points[i], points[i + 1]
		if not spIsSphereInView(x, spGetGroundHeight(x, z), z) then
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
		areas = Json.decode(published)
	end

	for areaIndex, area in ipairs(areas) do
		local shown = area and isAreaInView(area) or false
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

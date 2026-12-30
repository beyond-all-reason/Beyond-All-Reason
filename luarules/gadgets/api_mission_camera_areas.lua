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

-- Real time: the camera moves at the same speed at every game speed.
local CHECK_SECONDS = 0.25
-- A longer gap between two checks, such as a stall, counts as this long.
local MAX_CHECK_SECONDS = 2 * CHECK_SECONDS
-- Settled: still this long, where still is moving less than this share of its height above the
-- ground per second, and turning less.
local SETTLE_SECONDS = 1
local STILL_MOVE = 0.05
local STILL_TURN = math.rad(3)

local spGetGroundHeight = Spring.GetGroundHeight
local spIsSphereInView = Spring.IsSphereInView
local spGetCameraPosition = Spring.GetCameraPosition
local spGetCameraDirection = Spring.GetCameraDirection
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

local publishedAreas
local areaPoints = {}
local isInView = {}
local lastCheck ---@type integer?
local lastCamera ---@type [number, number, number, number, number, number]?
local stillFor = 0

-- Over water the player sees the surface, not the sea floor.
local function surfaceHeight(x, z)
	return math.max(spGetGroundHeight(x, z), 0)
end

local function arePointsInView(points)
	for i = 1, #points, 2 do
		local x, z = points[i], points[i + 1]
		if not spIsSphereInView(x, surfaceHeight(x, z), z) then
			return false
		end
	end
	return true
end

local function isCameraStill(seconds)
	local x, y, z = spGetCameraPosition()
	local dx, dy, dz = spGetCameraDirection()
	local last = lastCamera
	lastCamera = { x, y, z, dx, dy, dz }
	if not last then
		return false
	end
	local moved = math.sqrt((x - last[1]) ^ 2 + (y - last[2]) ^ 2 + (z - last[3]) ^ 2)
	local height = math.max(y - surfaceHeight(x, z), 1)
	local turned = math.acos(math.max(-1, math.min(1, dx * last[4] + dy * last[5] + dz * last[6])))
	return moved <= STILL_MOVE * height * seconds and turned <= STILL_TURN * seconds
end

local function hasCameraSettled(seconds)
	stillFor = isCameraStill(seconds) and stillFor + seconds or 0
	return stillFor >= SETTLE_SECONDS
end

local function readAreas()
	local published = Spring.GetGameRulesParam(CameraAreas.AreasParam)
	if published ~= publishedAreas then
		publishedAreas = published
		for areaIndex, area in ipairs(Json.decode(published)) do
			areaPoints[areaIndex] = area and CameraAreas.GetAreaPoints(area)
		end
	end
end

-- An area comes into view once the camera has settled on it, and stays until it leaves the screen.
-- Sent as a Lua rules message, the change reaches synced code on every client on the same frame.
function gadget:Update()
	local now = spGetTimer()
	local seconds = lastCheck and spDiffTimers(now, lastCheck)
	if seconds and seconds < CHECK_SECONDS then
		return
	end
	lastCheck = now
	-- Before the game starts the camera rests on the start view, which the mission has not set yet.
	if Spring.GetSpectatingState() or Spring.GetGameFrame() < 1 then
		return
	end

	readAreas()
	local settled = hasCameraSettled(math.min(seconds or CHECK_SECONDS, MAX_CHECK_SECONDS))
	for areaIndex, points in ipairs(areaPoints) do
		local wasInView = isInView[areaIndex] or false
		local inView = points and (wasInView or settled) and arePointsInView(points) or false
		if inView ~= wasInView then
			isInView[areaIndex] = inView
			Spring.SendLuaRulesMsg(CameraAreas.Message(areaIndex, inView))
		end
	end
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam(CameraAreas.AreasParam) then
		gadgetHandler:RemoveGadget()
	end
end

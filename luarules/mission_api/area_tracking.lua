---
--- Tracks units entering and leaving locations, defined by area parameters.
--- Adds support for callbacks to act on units as they enter and leave areas.
---
--- An area can be references by a name. Each update then reads its current shape.
--- A name with no area cannot hold any units so effects and actions will ignore it.
---
--- Provides: onUnitsEntered, onUnitsLeft, onUnitsUpdated.
--- When a tracker is started, it calls onUnitsEntered on all units within the area, before it returns.
--- When a tracker is stopped, it calls onUnitsLeft on all units it had been tracking.
--- Destroyed units also deliver their death events to onUnitsLeft.
--- After any units update through Entered/Left, the tracker calls onUnitsUpdated, if it has one.
---
--- A callback may start or stop trackers, including its own.
--- When a tracker is stopped mid-callback, it stops hearing enter and leave events.
---

local table_keys = table.keys
local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitDefID = Spring.GetUnitDefID

local removeSightUnits = GG.MissionAPI.Modules.UnitQuery.RemoveSightUnits
local sightUnitDefID = GG.Sight and GG.Sight.UnitDefID or false

local areaNames = GG.MissionAPI.areaNames

local EMPTY = {}

---@class AreaTracker
---@field trackedArea TrackedArea
---@field unitIDs table<integer, true> the snapshot this tracker was last delivered
---@field onUnitsEntered fun(unitIDs: integer[], owner: any)
---@field onUnitsLeft fun(unitIDs: integer[], owner: any)
---@field onUnitsUpdated fun(unitIDs: table<integer, true>, owner: any)?
---@field owner any

---@class TrackedArea
---@field key string
---@field area table? a rectangle { x1, z1, x2, z2 } or circle { x, z, radius }
---@field areaName string?
---@field teamID integer?
---@field unitIDs table<integer, true> the units inside at the last update
---@field trackers table<integer, AreaTracker?>
---@field updatedList table<integer, AreaTracker?>

local trackers = {} ---@type table<integer, AreaTracker?>
local trackedAreas = {} ---@type table<string, TrackedArea?>
local trackerCount = 0

local function getAreaKey(area, teamID)
	local teamKey = teamID or "all"
	if type(area) == "string" then
		return "name:" .. area .. ":" .. teamKey
	elseif area.x1 then
		return "rectangle:" .. area.x1 .. ":" .. area.z1 .. ":" .. area.x2 .. ":" .. area.z2 .. ":" .. teamKey
	end
	return "circle:" .. area.x .. ":" .. area.z .. ":" .. area.radius .. ":" .. teamKey
end

---Returns the same key for an area's name as for its current shape.
---@param area table|string a rectangle { x1, z1, x2, z2 }, circle { x, z, radius }, or an area name
local function getCurrentAreaKey(area)
	return getAreaKey(areaNames[area] or area)
end

---@param area table a rectangle { x1, z1, x2, z2 } or circle { x, z, radius }
---@param teamID integer? to track only one team's units
---@return integer[] unitIDs with sight units
local function getAllUnitsInArea(area, teamID)
	if area.x1 then
		return spGetUnitsInRectangle(area.x1, area.z1, area.x2, area.z2, teamID)
	end
	return spGetUnitsInCylinder(area.x, area.z, area.radius, teamID)
end

---@param area table a rectangle { x1, z1, x2, z2 } or circle { x, z, radius }
---@param teamID integer? to track only one team's units
---@return integer[] unitIDs without sight units
local function getUnitsInArea(area, teamID)
	return removeSightUnits(getAllUnitsInArea(area, teamID))
end

-- A callback may add or remove trackers, and always skips any trackers that have been stopped.
-- The snapshot this builds is replaced before invocations, so any added callbacks also get it.
local function updateTrackedArea(trackedArea)
	local area = trackedArea.area or areaNames[trackedArea.areaName]
	local insideBefore = trackedArea.unitIDs
	local unitIDs = area and getAllUnitsInArea(area, trackedArea.teamID) or EMPTY
	local insideNow = {}
	for i = 1, #unitIDs do
		local unitID = unitIDs[i]
		if insideBefore[unitID] or spGetUnitDefID(unitID) ~= sightUnitDefID then
			insideNow[unitID] = true
		end
	end

	local left, entered = {}, {}
	for unitID in pairs(insideBefore) do
		if not insideNow[unitID] then
			left[#left + 1] = unitID
		end
	end
	for unitID in pairs(insideNow) do
		if not insideBefore[unitID] then
			entered[#entered + 1] = unitID
		end
	end
	trackedArea.unitIDs = insideNow
	if #left > 0 or #entered > 0 then
		local areaTrackers = trackedArea.trackers
		local trackingIDs = table_keys(areaTrackers)

		for _, trackingID in ipairs(trackingIDs) do
			local tracker = areaTrackers[trackingID]
			if tracker then
				if #left > 0 then
					tracker.onUnitsLeft(left, tracker.owner)
				end
				if #entered > 0 and areaTrackers[trackingID] then
					tracker.onUnitsEntered(entered, tracker.owner)
				end
				tracker.unitIDs = insideNow
			end
		end
	end

	local updatedList = trackedArea.updatedList
	for _, trackingID in ipairs(table_keys(updatedList)) do
		local tracker = updatedList[trackingID]
		if tracker then
			tracker.onUnitsUpdated(insideNow, tracker.owner)
		end
	end
end

---@param area table|string a rectangle { x1, z1, x2, z2 }, circle { x, z, radius }, or an area name
---@param teamID integer? only this team's units
---@param owner any? defaults to the trackingID
---@param onUnitsEntered fun(unitIDs: integer[], owner: any)
---@param onUnitsLeft fun(unitIDs: integer[], owner: any)
---@param onUnitsUpdated fun(unitIDs: table<integer, true>, owner: any)?
---@return integer trackingID
local function trackUnitsInArea(area, teamID, owner, onUnitsEntered, onUnitsLeft, onUnitsUpdated)
	trackerCount = trackerCount + 1
	local trackingID = trackerCount
	owner = owner or trackingID
	local key = getAreaKey(area, teamID)
	local trackedArea = trackedAreas[key]
	local isNewArea = trackedArea == nil
	if isNewArea then
		local isAreaName = type(area) == "string"
		trackedArea = {
			key = key,
			area = not isAreaName and area or nil,
			areaName = isAreaName and area or nil,
			teamID = teamID,
			unitIDs = {},
			trackers = {},
			updatedList = {},
		}
		trackedAreas[key] = trackedArea
	end
	---@cast trackedArea -nil

	local tracker = {
		trackedArea = trackedArea,
		unitIDs = trackedArea.unitIDs,
		owner = owner,
		onUnitsEntered = onUnitsEntered,
		onUnitsLeft = onUnitsLeft,
		onUnitsUpdated = onUnitsUpdated,
	}
	trackers[trackingID] = tracker
	trackedArea.trackers[trackingID] = tracker
	if onUnitsUpdated then
		trackedArea.updatedList[trackingID] = tracker
	end

	-- Trackers call their onEnter when they start or resume tracking.
	if isNewArea then
		updateTrackedArea(trackedArea)
	elseif next(trackedArea.unitIDs) ~= nil then
		onUnitsEntered(table_keys(trackedArea.unitIDs), owner)
	end
	return trackingID
end

local function stopTrackingUnits(trackingID)
	local tracker = trackers[trackingID]
	if tracker == nil then
		return
	end
	trackers[trackingID] = nil

	local trackedArea = tracker.trackedArea
	trackedArea.trackers[trackingID] = nil
	trackedArea.updatedList[trackingID] = nil
	if next(trackedArea.trackers) == nil then
		trackedAreas[trackedArea.key] = nil
	end

	if next(tracker.unitIDs) ~= nil then
		tracker.onUnitsLeft(table_keys(tracker.unitIDs), tracker.owner)
	end
end

local function updateTrackedAreas()
	local keys = table_keys(trackedAreas)

	for _, key in ipairs(keys) do
		local trackedArea = trackedAreas[key]
		if trackedArea then
			updateTrackedArea(trackedArea)
		end
	end
end

return {
	GetCurrentAreaKey = getCurrentAreaKey,
	GetUnitsInArea = getUnitsInArea,
	TrackUnitsInArea = trackUnitsInArea,
	StopTrackingUnits = stopTrackingUnits,
	UpdateTrackedAreas = updateTrackedAreas,
}

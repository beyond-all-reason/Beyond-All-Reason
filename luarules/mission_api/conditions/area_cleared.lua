local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

-- How long to wait before trying again when the trigger is refused (inactive, prerequisites, stage).
local RETRY_FRAMES = 0.5 * Game.gameSpeed

---@class AreaOccupancy
---@field unitIDs table<integer, true> units inside the area
---@field dirty boolean a unit came, went or changed sides
---@field occupied boolean a matching unit was inside at the last check
---@field cleared boolean the area just emptied and the trigger has not fired for it yet
---@field retryFrame integer? when to try again after the trigger was refused

-- Drops units that died since the last check.
local function isOccupied(context, parameters, unitIDs)
	local occupied = false
	for unitID in pairs(unitIDs) do
		if Spring.GetUnitIsDead(unitID) ~= false then
			unitIDs[unitID] = nil
		elseif not occupied and context.IsUnitIncluded(unitID, parameters) then
			occupied = true
		end
	end
	return occupied
end

local function onTryActivate(trigger, triggerID, context, frameNumber, activated)
	local occupancy = context.OccupiedAreas[triggerID]
	if not activated and occupancy and not occupancy.dirty then
		occupancy.cleared = true
		occupancy.retryFrame = frameNumber + RETRY_FRAMES
	end
end

local function markDirty(trigger, triggerID, context, unitID)
	local occupancy = context.OccupiedAreas[triggerID]
	if occupancy and occupancy.unitIDs[unitID] then
		occupancy.dirty = true
	end
end

-- Fires when the last matching unit in the area dies, leaves or changes team.
-- Never fires for an area no matching unit was in. If they come back, it can fire again when it repeats.
return {
	type = "AreaCleared",
	kind = ConditionKinds.Event,
	parameters = {
		{ name = "area", required = true, type = ParameterTypes.Area },
		{ name = "includeUnit", required = true, type = ParameterTypes.UnitFilter },
		{ name = "excludeUnit", required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		GameFrame = function(trigger, triggerID, context, frameNumber)
			local occupancy = context.OccupiedAreas[triggerID]
			if not occupancy then
				return
			end
			if occupancy.dirty then
				local occupied = isOccupied(context, trigger.parameters, occupancy.unitIDs)
				occupancy.cleared = occupancy.occupied and not occupied
				occupancy.occupied = occupied
				occupancy.dirty = false
				occupancy.retryFrame = nil
			end
			if not occupancy.cleared or (occupancy.retryFrame and frameNumber < occupancy.retryFrame) then
				return
			end
			occupancy.cleared = false
			context.ActivateTrigger(trigger, onTryActivate, triggerID, frameNumber)
		end,
		UnitsEnteredArea = function(trigger, triggerID, context, unitIDs)
			local occupancy = context.OccupiedAreas[triggerID]
			if not occupancy then
				occupancy = { unitIDs = {}, dirty = false, occupied = false, cleared = false } ---@type AreaOccupancy
				context.OccupiedAreas[triggerID] = occupancy
			end
			for _, unitID in ipairs(unitIDs) do
				occupancy.unitIDs[unitID] = true
			end
			occupancy.dirty = true
		end,
		UnitsLeftArea = function(trigger, triggerID, context, unitIDs)
			local occupancy = context.OccupiedAreas[triggerID]
			if not occupancy then
				return
			end
			for _, unitID in ipairs(unitIDs) do
				occupancy.unitIDs[unitID] = nil
			end
			occupancy.dirty = true
		end,
		-- A unit inside that dies or changes team neither enters nor leaves.
		MetaUnitAdded = markDirty,
		MetaUnitRemoved = markDirty,
	},
}

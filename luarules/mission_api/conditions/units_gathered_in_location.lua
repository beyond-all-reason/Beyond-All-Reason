local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds
local getIncludedUnits = GG['MissionAPI'].Modules.UnitQuery.GetIncludedUnits

-- A trigger refused while they are all inside (inactive, prerequisites, stage) asks again half a second later.
local RETRY_FRAMES = 15

---@class Gathering
---@field unitIDs table<integer, true> the units inside the area
---@field changed boolean something happened that can complete the group
---@field activated boolean activated for this gathering, until one of them walks out
---@field retryFrame integer? after a refused activation, the frame to ask again

---@return Gathering
local function getGathering(context, condition)
	local gathering = context.GatheredUnitsInAreas[condition]
	if not gathering then
		gathering = { unitIDs = {}, changed = false, activated = false } ---@type Gathering
		context.GatheredUnitsInAreas[condition] = gathering
	end
	return gathering
end

-- A dead, captured or given away unit has left the group, and one still being built cannot walk in.
---@return boolean
local function isGathered(parameters, unitIDsInside)
	local anyWaitedFor = false
	for _, unitID in ipairs(getIncludedUnits(parameters)) do
		if not Spring.GetUnitIsBeingBuilt(unitID) then
			if not unitIDsInside[unitID] then
				return false
			end
			anyWaitedFor = true
		end
	end
	return anyWaitedFor
end

local function markChanged(context, condition)
	local gathering = context.GatheredUnitsInAreas[condition]
	if gathering then
		gathering.changed = true
	end
end

local function onTryActivate(condition, context, frameNumber, activated)
	local gathering = context.GatheredUnitsInAreas[condition]
	if not gathering then
		return
	end
	if activated then
		gathering.activated = true
		gathering.changed = false
		gathering.retryFrame = nil
	else
		gathering.retryFrame = frameNumber + RETRY_FRAMES
	end
end

-- Fires once when every unit includeUnit matches is inside the area, and again only after
-- one has walked out and they are all back, if it repeats.
return {
	type = 'UnitsGatheredInLocation',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'area',        required = true, type = ParameterTypes.Area },
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		-- Looking at the group costs engine calls per unit, so it is done last: only after something
		-- changed, before this gathering has fired, and not before a refused trigger's retry frame.
		GameFrame = function(condition, context, frameNumber)
			local trigger = condition.trigger
			if trigger.triggered and not trigger.settings.repeating then
				return
			end
			local gathering = context.GatheredUnitsInAreas[condition]
			if not gathering or not gathering.changed or gathering.activated then
				return
			end
			if gathering.retryFrame and frameNumber < gathering.retryFrame then
				return
			end

			if not isGathered(condition.parameters, gathering.unitIDs) then
				gathering.changed = false
				gathering.retryFrame = nil
			else
				context.ActivateTrigger(condition, onTryActivate, frameNumber)
			end
		end,
		UnitsEnteredArea = function(condition, context, unitIDs)
			local gathering = getGathering(context, condition)
			for i = 1, #unitIDs do
				gathering.unitIDs[unitIDs[i]] = true
			end
			gathering.changed = true
		end,
		-- One of them walking out parts the group. One that died or changed team only leaves it.
		UnitsLeftArea = function(condition, context, unitIDs)
			local parameters = condition.parameters
			local gathering = getGathering(context, condition)
			for i = 1, #unitIDs do
				local unitID = unitIDs[i]
				gathering.unitIDs[unitID] = nil
				if gathering.activated and context.IsUnitIncluded(unitID, parameters) then
					gathering.activated = false
				end
			end
			gathering.changed = true
		end,
		-- One built inside the area was in it all along, and counts once it is finished.
		UnitFinished = function(condition, context, unitID)
			local gathering = context.GatheredUnitsInAreas[condition]
			if gathering and gathering.unitIDs[unitID] then
				gathering.changed = true
			end
		end,
		-- One of them lost outside the area can complete the group.
		UnitDestroyed = function(condition, context, unitID, unitDefID, unitTeam)
			if context.IsUnitIncluded(unitID, condition.parameters, unitDefID, unitTeam) then
				markChanged(context, condition)
			end
		end,
		UnitGiven = function(condition, context, unitID, unitDefID, newTeam, oldTeam)
			local parameters = condition.parameters
			if context.IsUnitIncluded(unitID, parameters, unitDefID, newTeam)
				or context.IsUnitIncluded(unitID, parameters, unitDefID, oldTeam) then
				markChanged(context, condition)
			end
		end,
	},
}

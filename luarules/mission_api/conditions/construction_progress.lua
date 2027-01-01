local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

local function getUnitStates(context, condition)
	local constructionState = context.ConstructionState
	local unitStates = constructionState[condition]
	if not unitStates then
		unitStates = {}
		constructionState[condition] = unitStates
	end
	return unitStates
end

return {
	type = 'ConstructionProgress',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'progress',    required = true,  type = ParameterTypes.Fraction },
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		-- Unit build steps include build, repair, and reclaim, so this sees finished units.
		UnitBuildStepPost = function(condition, context, unitID)
			local beingBuilt, buildProgress = Spring.GetUnitIsBeingBuilt(unitID)
			if not buildProgress then
				return
			end

			local parameters = condition.parameters
			local includeUnit = parameters.includeUnit
			if includeUnit.teamName and includeUnit.teamName ~= Spring.GetUnitTeam(unitID) then
				return
			end
			if includeUnit.unitDefName and not includeUnit.unitDefName[Spring.GetUnitDefID(unitID)] then
				return
			end

			-- To handle naming/renaming/unnaming, a unit can cross the threshold only once per condition.
			local unitStates = getUnitStates(context, condition)
			local state = unitStates[unitID]
			if state == 'done' then
				return
			end
			if not beingBuilt and not state then
				return
			end
			if buildProgress < parameters.progress then
				unitStates[unitID] = 'building'
				return
			end
			unitStates[unitID] = 'done'

			if not context.IsUnitIncluded(unitID, parameters) then
				return
			end

			context.ActivateTrigger(condition)
		end,

		MetaUnitRemoved = function(condition, context, unitID)
			local unitStates = context.ConstructionState[condition]
			if unitStates then
				unitStates[unitID] = nil
			end
		end,
	},
}

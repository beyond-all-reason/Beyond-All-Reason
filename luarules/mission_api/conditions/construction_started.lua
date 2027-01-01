local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

local function matchesBuild(condition, context, unitID, unitDefID, unitTeam, builderID)
	local parameters = condition.parameters
	if not context.IsUnitIncluded(unitID, parameters, unitDefID, unitTeam) then
		return false
	end
	if parameters.builderName and not context.DoesUnitHaveName(builderID, parameters.builderName) then
		return false
	end
	if parameters.builderDefName and parameters.builderDefName ~= UnitDefs[Spring.GetUnitDefID(builderID)].name then
		return false
	end
	return true
end

local function claimBuildee(condition, context, buildeeID, activated)
	if activated then
		context.ClaimConstructionStart(buildeeID, condition)
	end
end

-- Activates at most once for each buildee, no matter how many builders work on it.
local function startConstruction(condition, context, buildeeID)
	if not context.HasConstructionStarted(buildeeID, condition) then
		context.ActivateTrigger(condition, claimBuildee, buildeeID)
	end
end

return {
	type = 'ConstructionStarted',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'includeUnit',    required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit',    required = false, type = ParameterTypes.UnitFilters },
		{ name = 'builderName',    required = false, type = ParameterTypes.UnitName },
		{ name = 'builderDefName', required = false, type = ParameterTypes.UnitDefName },
	},
	callins = {
		UnitCreated = function(condition, context, unitID, unitDefID, unitTeam, builderID)
			-- Catch for spawned units and resurrected units. Unit loadouts can include in-progress constructions.
			if not (builderID or GG['MissionAPI'].spawnedUnitIsBeingBuilt) or not Spring.GetUnitIsBeingBuilt(unitID) then
				return
			end
			if not matchesBuild(condition, context, unitID, unitDefID, unitTeam, builderID) then
				return
			end
			startConstruction(condition, context, unitID)
		end,
		-- The triggers gadget resolves matching build placements into potential trigger subjects.
		BuildAssisted = function(condition, context, unitID, unitDefID, unitTeam, builderID)
			if not matchesBuild(condition, context, unitID, unitDefID, unitTeam, builderID) then
				return
			end
			startConstruction(condition, context, unitID)
		end,
	},
}

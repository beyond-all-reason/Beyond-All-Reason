local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'UnitNotExists',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		MetaUnitRemoved = function(condition, context, unitID, unitDefID, unitTeam)
			if not context.IsUnitIncluded(unitID, condition.parameters, unitDefID, unitTeam) then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

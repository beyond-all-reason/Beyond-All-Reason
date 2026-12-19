local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'TeamDestroyed',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'teamName', required = true, type = ParameterTypes.TeamName },
	},
	callins = {
		TeamDied = function(condition, context, teamID)
			if teamID == condition.parameters.teamName then
				context.ActivateTrigger(condition)
			end
		end,
	},
}

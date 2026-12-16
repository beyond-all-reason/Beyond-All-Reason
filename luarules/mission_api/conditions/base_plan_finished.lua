local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'BasePlanFinished',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'basePlanName', required = false, type = ParameterTypes.BasePlanName },
		{ name = 'teamName', required = false, type = ParameterTypes.AiTeamName },
		requiresOneOf = { 'basePlanName', 'teamName' },
	},
	callins = {
		BasePlanFinished = function(trigger, triggerID, context, basePlanName, teamID)
			local parameters = trigger.parameters
			if parameters.basePlanName and parameters.basePlanName ~= basePlanName then
				return
			end
			if parameters.teamName and parameters.teamName ~= teamID then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

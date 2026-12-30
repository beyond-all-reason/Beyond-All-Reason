local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- Return value index as on https://recoilengine.org/docs/lua-api/#Spring.GetTeamResources
local RESOURCE_PULL_INDEX = 3

return {
	type = 'ResourcePull',
	kind = ConditionKinds.Metric,
	parameters = {
		{ name = 'teamName', required = true, type = ParameterTypes.TeamName },
		{ name = 'resource', required = true, type = ParameterTypes.Resource },
	},
	callins = {
		GameFramePost = function(condition, context, frameNumber)
			-- Pull is evaluated once per second (matches income accounting).
			if frameNumber % Game.gameSpeed ~= 0 then
				return
			end
			local pull = select(RESOURCE_PULL_INDEX,
				Spring.GetTeamResources(condition.parameters.teamName, condition.parameters.resource))
			context.EvaluateMetric(condition, pull or 0)
		end,
	},
}

local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

local function evaluate(condition, context)
	context.EvaluateMetric(condition, GG['MissionAPI'].Variables[condition.parameters.key])
end

return {
	type = 'VariableValue',
	kind = ConditionKinds.Metric,
	parameters = {
		{ name = 'key', required = true, type = ParameterTypes.VariableKey },
	},
	callins = {
		VariablesInitialized = function(condition, context)
			evaluate(condition, context)
		end,
		VariableWritten = function(condition, context, key)
			if condition.parameters.key == key then
				evaluate(condition, context)
			end
		end,
	},
}

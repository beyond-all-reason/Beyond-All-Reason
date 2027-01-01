local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'ElementClicked',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'elementID', required = true, type = ParameterTypes.String },
	},
	callins = {
		ElementClicked = function(condition, context, elementID)
			if condition.parameters.elementID ~= elementID then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

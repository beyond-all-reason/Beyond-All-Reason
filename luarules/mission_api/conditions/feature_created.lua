local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'FeatureCreated',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'featureDefName', required = false, type = ParameterTypes.FeatureDefName },
		{ name = 'area',           required = false, type = ParameterTypes.Area },
		requiresOneOf = { 'featureDefName', 'area' },
	},
	callins = {
		FeatureCreated = function(condition, context, featureID, featureDefID)
			if condition.parameters.featureDefName and condition.parameters.featureDefName ~= FeatureDefs[featureDefID].name then
				return
			end
			if condition.parameters.area and not context.IsFeatureInArea(featureID, condition.parameters.area) then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

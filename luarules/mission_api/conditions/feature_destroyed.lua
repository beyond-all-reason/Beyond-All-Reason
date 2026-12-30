local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'FeatureDestroyed',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'featureName',    required = false, type = ParameterTypes.FeatureName },
		{ name = 'featureDefName', required = false, type = ParameterTypes.FeatureDefName },
		{ name = 'allianceName',   required = false, type = ParameterTypes.AllianceName },
		{ name = 'area',           required = false, type = ParameterTypes.Area },
		requiresOneOf = { 'featureName', 'featureDefName', 'allianceName', 'area' },
	},
	callins = {
		FeatureDestroyed = function(condition, context, featureID, featureDefID, attackerAllyTeamID, reclaimerTeamID, reclaimLeft)
			-- Skip when the feature was fully reclaimed (handled by FeatureReclaimed):
			if reclaimerTeamID and reclaimLeft <= 0 then
				return
			end

			if condition.parameters.featureName and not context.DoesFeatureHaveName(featureID, condition.parameters.featureName) then
				return
			end
			if condition.parameters.featureDefName and condition.parameters.featureDefName ~= FeatureDefs[featureDefID].name then
				return
			end
			if condition.parameters.allianceName and attackerAllyTeamID ~= condition.parameters.allianceName then
				return
			end
			if condition.parameters.area and not context.IsFeatureInArea(featureID, condition.parameters.area) then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

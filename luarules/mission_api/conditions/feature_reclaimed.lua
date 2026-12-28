local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'FeatureReclaimed',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'featureName',    required = false, type = ParameterTypes.FeatureName },
		{ name = 'featureDefName', required = false, type = ParameterTypes.FeatureDefName },
		{ name = 'teamName',       required = false, type = ParameterTypes.TeamName },
		{ name = 'area',           required = false, type = ParameterTypes.Area },
		requiresOneOf = { 'featureName', 'featureDefName', 'teamName', 'area' },
	},
	callins = {
		FeatureDestroyed = function(condition, context, featureID, featureDefID, attackerAllyTeamID, reclaimerTeamID, reclaimLeft)
			-- Feature was fully reclaimed:
			if not (reclaimerTeamID and reclaimLeft <= 0) then
				return
			end

			if condition.parameters.featureName and not context.DoesFeatureHaveName(featureID, condition.parameters.featureName) then
				return
			end
			if condition.parameters.featureDefName and condition.parameters.featureDefName ~= FeatureDefs[featureDefID].name then
				return
			end
			if condition.parameters.teamName and reclaimerTeamID ~= condition.parameters.teamName then
				return
			end
			if condition.parameters.area and not context.IsFeatureInArea(featureID, condition.parameters.area) then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

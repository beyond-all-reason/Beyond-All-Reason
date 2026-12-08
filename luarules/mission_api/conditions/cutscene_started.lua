local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CutsceneStarted",
	kind = ConditionKinds.Event,
	parameters = {
		{ name = "cutsceneID", required = false, type = ParameterTypes.CutsceneID },
	},
	callins = {
		CutsceneChanged = function(condition, context, cutsceneID, started)
			if started ~= true then
				return
			end
			local parameters = condition.parameters
			if parameters.cutsceneID and parameters.cutsceneID ~= cutsceneID then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

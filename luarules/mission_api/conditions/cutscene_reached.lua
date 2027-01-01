local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types
local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CutsceneReached",
	kind = ConditionKinds.Event,
	parameters = {
		{ name = "cutsceneID", required = true, type = ParameterTypes.CutsceneID },
		{ name = "timeElapsed", required = true, type = ParameterTypes.Quantity },
	},
	callins = {
		CutsceneTick = function(condition, context, cutsceneID, framesElapsed)
			local parameters = condition.parameters
			if parameters.cutsceneID ~= cutsceneID then
				return
			end
			if math.ceil(parameters.timeElapsed * Game.gameSpeed) ~= framesElapsed then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraControlStarted",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraControlChanged = function(condition, context, started)
			if started ~= true then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraControlEnded",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraControlChanged = function(condition, context, started)
			if started ~= false then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

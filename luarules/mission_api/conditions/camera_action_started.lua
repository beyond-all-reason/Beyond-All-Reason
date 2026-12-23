local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraActionStarted",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraActionChanged = function(condition, context, started)
			if started ~= true then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraControlStarted",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraControlChanged = function(trigger, triggerID, context, started)
			if started ~= true then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

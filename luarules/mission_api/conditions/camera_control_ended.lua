local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraControlEnded",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraControlChanged = function(trigger, triggerID, context, started)
			if started ~= false then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

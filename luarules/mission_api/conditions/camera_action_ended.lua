local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraActionEnded",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraActionChanged = function(trigger, triggerID, context, started)
			if started ~= false then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

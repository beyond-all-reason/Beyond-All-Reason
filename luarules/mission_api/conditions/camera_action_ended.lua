local ConditionKinds = GG["MissionAPI"].Modules.ConditionKinds

return {
	type = "CameraActionEnded",
	kind = ConditionKinds.Event,
	parameters = {},
	callins = {
		CameraActionChanged = function(condition, context, started)
			if started ~= false then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}

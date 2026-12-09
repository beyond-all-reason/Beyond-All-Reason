local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'HotkeyUsed',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'action', required = true, type = ParameterTypes.String },
	},
	callins = {
		HotkeyUsed = function(trigger, triggerID, context, action)
			if trigger.parameters.action ~= action then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

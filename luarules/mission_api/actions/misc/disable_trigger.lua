local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types

local function disableTrigger(triggerID)
	local trigger = GG['MissionAPI'].Triggers[triggerID] -- nil when limited by difficulty
	if trigger then
		trigger.settings.active = false
	end
end

return {
	{
		type = 'DisableTrigger',
		parameters = {
			{ name = 'triggerID', required = true, type = ParameterTypes.TriggerID },
		},
		actionFunction = disableTrigger,
	}
}

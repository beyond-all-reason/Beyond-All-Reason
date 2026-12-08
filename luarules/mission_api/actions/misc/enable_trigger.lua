local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types

local function enableTrigger(triggerID)
	local trigger = GG['MissionAPI'].Triggers[triggerID] -- nil when limited by difficulty
	if trigger then
		trigger.settings.active = true
	end
end

return {
	{
		type = 'EnableTrigger',
		parameters = {
			{
				name = 'triggerID',
				required = true,
				type = ParameterTypes.TriggerID
			}
		},
		actionFunction = enableTrigger
	}
}

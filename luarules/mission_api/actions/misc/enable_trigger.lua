local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types

local function enableTrigger(triggerID)
	local trigger = GG['MissionAPI'].Triggers[triggerID] -- nil when limited by difficulty
	if not trigger then
		return
	end

	trigger.settings.active = true

	local lastValue = trigger.condition.lastValue
	if lastValue ~= nil then
		GG['MissionAPI'].EvaluateMetric(triggerID, lastValue)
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

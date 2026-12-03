local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- Any playing player's camera shows the whole area and has stopped moving. A camera action that holds
-- on the area counts too, so gate the trigger while one plays. A repeating trigger fires again once
-- the area leaves every view and comes back.
return {
	type = 'CameraShowsArea',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'area', required = true, type = ParameterTypes.Area },
	},
	callins = {
		GameFrame = function(trigger, triggerID, context)
			local shownSince = context.CameraAreaViews[triggerID].since
			-- Once per time in view, also when the trigger opens while the area is in view.
			if shownSince and context.CameraAreaFiredFor[triggerID] ~= shownSince and context.IsTriggerValid(trigger) then
				context.CameraAreaFiredFor[triggerID] = shownSince
				context.ActivateTrigger(trigger)
			end
		end,
	},
}

local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds
local CameraAreas = GG['MissionAPI'].Modules.CameraAreas

-- Any playing player's camera has the whole area in view and has stopped moving. A camera action
-- that holds on the area counts too, so gate the trigger while one plays. A repeating trigger fires
-- again once the area leaves every view and comes back.
return {
	type = 'CameraShowsArea',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'area', required = true, type = ParameterTypes.Area },
	},
	callins = {
		GameFramePost = function(condition, context)
			-- Once per time in view, also when the trigger becomes valid while the area is in view.
			if CameraAreas.IsViewPending(condition) and context.IsTriggerValid(condition) then
				CameraAreas.SetViewFired(condition)
				context.ActivateTrigger(condition)
			end
		end,
	},
}

local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- A player's camera shows the whole area: its corners, or points around a circle's rim, are on screen.
-- Any playing player's camera counts, checked every half second. A camera action that shows the area
-- counts too, so gate the trigger with a stage or prerequisite while one plays.

-- With `seconds`, the area stays in view that long, counted from when it came into view or the trigger
-- opened, whichever is later. A repeating trigger fires again once the area leaves every view and comes back.
return {
	type = 'CameraShowsArea',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'area',    required = true,  type = ParameterTypes.Area },
		{ name = 'seconds', required = false, type = ParameterTypes.Quantity },
	},
	callins = {
		GameFrame = function(trigger, triggerID, context, frameNumber)
			local wait = table.ensureTable(context.CameraAreaWaits, triggerID)
			local shownSince = context.CameraAreaViews[triggerID].since
			if shownSince == nil then
				wait.activeSince = nil
				return
			end
			if not context.IsTriggerValid(trigger) then
				wait.activeSince = false
				return
			end
			-- Not looked at while out of view: a trigger found open was open before the area came into view.
			if wait.activeSince == nil then
				wait.activeSince = shownSince
			elseif wait.activeSince == false then
				wait.activeSince = frameNumber
			end
			if shownSince == wait.firedFor then
				return
			end
			local waitFrom = math.max(shownSince, wait.activeSince)
			if frameNumber - waitFrom >= (trigger.parameters.seconds or 0) * Game.gameSpeed then
				-- Marked even when `count` holds the firing back: this time in view is one occurrence.
				wait.firedFor = shownSince
				context.ActivateTrigger(trigger)
			end
		end,
	},
}

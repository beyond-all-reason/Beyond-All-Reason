local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- A player's camera shows the whole area: a circle's centre and 8 points on its rim, or a
-- rectangle's corners, are on screen at ground height. Any playing player's camera counts.

-- With `seconds`, the area stays in view that long, counted from when it came into view or the
-- trigger became active, whichever is later. An area already in view when the trigger becomes active counts.

-- Cameras are checked every half second. A repeating trigger fires again once the area leaves every
-- player's view and comes back.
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
			if not context.IsTriggerValid(trigger) then
				wait.activeSince = nil
				return
			end
			wait.activeSince = wait.activeSince or frameNumber

			local shownSince = context.CameraAreaViews[triggerID].since
			if shownSince == nil or shownSince == wait.firedFor then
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

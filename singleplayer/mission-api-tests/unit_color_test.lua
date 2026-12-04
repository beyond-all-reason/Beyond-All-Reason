---
--- Unit color test mission, for team 'player' of the mission API test start script.
---
--- Two Pawns stand at the start: 'hero' in orange from the loadout, 'grunt' in the team's color.
--- At 5 s the grunt turns green and the hero goes back to the team's color.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'swapColorsCountdown' },
	},

	swapColors = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'swapColors',
		},
		actions = { 'paintGrunt', 'clearHero', 'messageSwapped' },
	},
}

local actions = {

	swapColorsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'swapColors', seconds = 5, displayed = false },
	},

	paintGrunt = {
		type = actionTypes.SetUnitColor,
		parameters = {
			unitName = 'grunt',
			color = { r = 0, g = 1, b = 0.5 },
		},
	},

	clearHero = {
		type = actionTypes.ClearUnitColor,
		parameters = {
			unitName = 'hero',
		},
	},

	messageSwapped = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Unit color test: the grunt is green now, the hero has the team's color back.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', unitName = 'hero', color = { r = 1, g = 0.5, b = 0 } },
	{ unitDefName = 'armpw', position = { x = 1900, z = 1600 }, teamName = 'player', unitName = 'grunt' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

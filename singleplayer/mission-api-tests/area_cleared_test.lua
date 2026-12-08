---
--- Test mission demonstrating AreaCleared: three guards and a tower die in turn, and each
--- trigger fires only when the last unit it counts is gone.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes  = GG['MissionAPI'].ActionDefinitions.Types

local outpost = { x = 1000, z = 1000, radius = 300 }

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'killGuardsCountdown', 'killTowerCountdown' },
	},

	killGuards = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'killGuards' },
		actions = { 'killGuards' },
	},

	killTower = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'killTower' },
		actions = { 'killTower' },
	},

	outpostClearedOfTeam = {
		type = conditionTypes.AreaCleared,
		parameters = { area = outpost, includeUnit = { teamName = 'enemy' } },
		actions = { 'messageTeam' },
	},

	outpostClearedOfAlliance = {
		type = conditionTypes.AreaCleared,
		parameters = { area = outpost, includeUnit = { allianceName = 'enemies' } },
		actions = { 'messageAlliance' },
	},

	outpostClearedOfGuards = {
		type = conditionTypes.AreaCleared,
		parameters = {
			area = outpost,
			includeUnit = { teamName = 'enemy' },
			excludeUnit = { { unitName = 'tower' } },
		},
		actions = { 'messageGuards' },
	},

	-- Nobody of theirs was ever here, so this never fires.
	emptyAreaCleared = {
		type = conditionTypes.AreaCleared,
		parameters = { area = { x = 3000, z = 3000, radius = 100 }, includeUnit = { teamName = 'enemy' } },
		actions = { 'messageEmpty' },
	},
}

local actions = {
	killGuardsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'killGuards', seconds = 5, displayed = false },
	},

	killTowerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'killTower', seconds = 10, displayed = false },
	},

	killGuards = {
		type = actionTypes.DestroyUnits,
		parameters = { unitName = 'guards' },
	},
	killTower = {
		type = actionTypes.DestroyUnits,
		parameters = { unitName = 'tower' },
	},
	messageTeam = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'AreaCleared test: the outpost is cleared of the enemy team (expected at 10 seconds).' },
	},
	messageAlliance = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'AreaCleared test: the outpost is cleared of the enemy alliance (expected at 10 seconds).' },
	},
	messageGuards = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'AreaCleared test: the outpost is cleared of guards, the tower not counted (expected at 5 seconds).' },
	},
	messageEmpty = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'AreaCleared test: the empty area fired, which is wrong.' },
	},
}

local unitLoadout = {
	{ unitDefName = 'armcom', position = { x = 2000, z = 2000 }, teamName = 'player' },
	-- The player's own unit inside the outpost does not hold the triggers back.
	{ unitDefName = 'armpw', position = { x = 1100, z = 1000 }, teamName = 'player' },
	{ unitDefName = 'corak', position = { x = 950, z = 1000 }, teamName = 'enemy', unitName = 'guards', quantity = 3 },
	{ unitDefName = 'armllt', position = { x = 1000, z = 900 }, teamName = 'enemy', unitName = 'tower' },
}

return {
	Triggers    = triggers,
	Actions     = actions,
	UnitLoadout = unitLoadout,
}

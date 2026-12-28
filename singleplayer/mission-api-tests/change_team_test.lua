---
--- ChangeTeam action test mission, for teams 'player' and 'enemy' of the mission API test start script.
---
--- The mission moves the player to team 'enemy' at 5 s. Ordering the enemy constructor proves the
--- player controls that team, and moves the player back to team 'player'.
--- Giving team 'enemy' an AI in the start script must log a validation warning for 'changeToPlayer'.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnConstructorsCountdown', 'switchToEnemyCountdown' },
	},

	spawnConstructors = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnConstructors',
		},
		actions = { 'spawnConstructors', 'messageIntro' },
	},

	switchToEnemy = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'switchToEnemy',
		},
		actions = { 'changeToEnemy', 'messageOnEnemy' },
	},

	enemyConstructorOrdered = {
		type = conditionTypes.UnitOrdered,
		parameters = {
			command = CMD.ANY,
			includeUnit = { unitName = 'enemyConstructor' },
		},
		actions = { 'changeToPlayer', 'messageOnPlayer' },
	},
}

local actions = {

	spawnConstructorsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnConstructors', seconds = 1, displayed = false },
	},

	switchToEnemyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'switchToEnemy', seconds = 5, displayed = false },
	},

	spawnConstructors = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 1800, z = 1600 }, teamName = 'player' },
				{ unitDefName = 'corck', position = { x = 2000, z = 1600 }, teamName = 'enemy', unitName = 'enemyConstructor' },
			},
		},
	},

	changeToEnemy = {
		type = actionTypes.ChangeTeam,
		parameters = {
			oldTeamName = 'player',
			newTeamName = 'enemy',
		},
	},

	changeToPlayer = {
		type = actionTypes.ChangeTeam,
		parameters = {
			oldTeamName = 'enemy',
			newTeamName = 'player',
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "ChangeTeam test: at 5 s the mission moves you to the enemy team.",
		},
	},

	messageOnEnemy = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "You are on the enemy team now. Order the enemy constructor to move back.",
		},
	},

	messageOnPlayer = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "You are back on the player team, and control the Armada constructor again.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

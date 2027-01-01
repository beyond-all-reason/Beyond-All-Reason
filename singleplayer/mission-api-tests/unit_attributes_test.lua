local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnUnitsCountdown', 'setSpeedCountdown', 'setStealthCountdown', 'clearStealthCountdown' },
	},

	spawnUnits = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnUnits',
		},
		actions = { 'spawnTank', 'spawnBots', 'messageSpawnUnits' },
	},

	setSpeed = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setSpeed',
		},
		actions = { 'setTankSpeed', 'moveTank', 'messageSetSpeed' },
	},

	setStealth = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setStealth',
		},
		actions = { 'setTankStealth', 'messageSetStealth' },
	},

	clearStealth = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'clearStealth',
		},
		actions = { 'clearTankStealth', 'messageClearStealth' },
	},
}

local actions = {
	spawnUnitsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnUnits', seconds = 2, displayed = false },
	},

	setSpeedCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setSpeed', seconds = 6, displayed = false },
	},

	setStealthCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setStealth', seconds = 12, displayed = false },
	},

	clearStealthCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'clearStealth', seconds = 16, displayed = false },
	},

	spawnTank = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armstump', position = { x = 2300, z = 1900 }, teamName = 'player', unitName = 'tank' },
			},
		},
	},

	spawnBots = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', quantity = 3 },
			},
		},
	},

	messageSpawnUnits = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'A tank and three pawns. Select the tank to note its speed.',
		},
	},

	setTankSpeed = {
		type = actionTypes.SetUnitAttribute,
		parameters = {
			unitName = 'tank',
			attribute = 'speed',
			value = 240,
		},
	},

	moveTank = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'tank',
			orders = {
				{ CMD.MOVE, { 3000, 0, 2600 } },
			},
		},
	},

	messageSetSpeed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The tank, by name, now has a speed of 240. The move order just given makes it take effect.',
		},
	},

	setTankStealth = {
		type = actionTypes.SetUnitAttribute,
		parameters = {
			unitName = 'tank',
			attribute = 'stealth',
			value = true,
		},
	},

	messageSetStealth = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The tank, by name, is now stealthy: enemy radar no longer shows it.',
		},
	},

	clearTankStealth = {
		type = actionTypes.ClearUnitAttribute,
		parameters = {
			unitName = 'tank',
			attribute = 'stealth',
		},
	},

	messageClearStealth = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The stealth set was cleared. Enemy radar shows the tank again.',
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

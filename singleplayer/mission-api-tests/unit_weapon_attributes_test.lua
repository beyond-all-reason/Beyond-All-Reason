local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnUnitsCountdown',
			'setRangeCountdown',
			'doubleDamageCountdown',
			'boostDeathExplosionCountdown',
			'clearDamageCountdown',
		},
	},

	spawnUnits = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnUnits',
		},
		actions = { 'spawnTank', 'spawnBots', 'messageSpawnUnits' },
	},

	setRange = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setRange',
		},
		actions = { 'setBotRange', 'messageSetRange' },
	},

	doubleDamage = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'doubleDamage',
		},
		actions = { 'doubleTankDamage', 'messageDoubleDamage' },
	},

	boostDeathExplosion = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'boostDeathExplosion',
		},
		actions = { 'boostBotDeathExplosion', 'destroyBots', 'messageBoostDeathExplosion' },
	},

	clearDamage = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'clearDamage',
		},
		actions = { 'clearTankDamage', 'messageClearDamage' },
	},
}

local actions = {
	spawnUnitsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnUnits', seconds = 2, displayed = false },
	},

	setRangeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setRange', seconds = 6, displayed = false },
	},

	doubleDamageCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'doubleDamage', seconds = 12, displayed = false },
	},

	boostDeathExplosionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'boostDeathExplosion', seconds = 18, displayed = false },
	},

	clearDamageCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'clearDamage', seconds = 24, displayed = false },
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
				{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', quantity = 3, unitName = 'bots' },
			},
		},
	},

	messageSpawnUnits = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'A tank and three pawns. Select a pawn to see its weapon range, and the tank to see its damage.',
		},
	},

	setBotRange = {
		type = actionTypes.SetUnitWeaponAttribute,
		parameters = {
			unitDefName = 'armpw',
			teamName = 'player',
			attribute = 'maxWeaponRange',
			value = 600,
		},
	},

	messageSetRange = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'Every pawn on team 0, by def and team, now has a weapon range of 600. The tank keeps its own.',
		},
	},

	doubleTankDamage = {
		type = actionTypes.SetUnitWeaponModifier,
		parameters = {
			unitName = 'tank',
			weapon = 1,
			attribute = 'damage',
			multiplier = 2,
			source = 'overcharge',
		},
	},

	messageDoubleDamage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The tank, by name, now deals double damage with its first weapon, under the source overcharge.',
		},
	},

	boostBotDeathExplosion = {
		type = actionTypes.SetUnitDefWeaponModifier,
		parameters = {
			unitDefName = 'armpw',
			weapon = 'explode',
			attribute = 'damage',
			multiplier = 5,
		},
	},

	destroyBots = {
		type = actionTypes.DestroyUnits,
		parameters = {
			unitName = 'bots',
		},
	},

	messageBoostDeathExplosion = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The pawn death explosion now deals five times its damage, and the pawns were just destroyed. Watch the tank take it.',
		},
	},

	clearTankDamage = {
		type = actionTypes.ClearUnitWeaponModifier,
		parameters = {
			unitName = 'tank',
			weapon = 1,
			attribute = 'damage',
			source = 'overcharge',
		},
	},

	messageClearDamage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The overcharge source was cleared. The tank deals its default damage again.',
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnFirstPairCountdown',
			'setLosRadiusCountdown',
			'spawnThirdCountdown',
			'clearLosRadiusCountdown',
			'halveLosRadiusCountdown',
			'clearHalvingCountdown',
		},
	},

	spawnFirstPair = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnFirstPair',
		},
		actions = { 'spawnFirstPair', 'messageSpawnFirstPair' },
	},

	setLosRadius = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setLosRadius',
		},
		actions = { 'setLosRadius', 'messageSetLosRadius' },
	},

	spawnThird = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnThird',
		},
		actions = { 'spawnThird', 'messageSpawnThird' },
	},

	clearLosRadius = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'clearLosRadius',
		},
		actions = { 'clearLosRadius', 'messageClearLosRadius' },
	},

	halveLosRadius = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'halveLosRadius',
		},
		actions = { 'halveLosRadius', 'messageHalveLosRadius' },
	},

	clearHalving = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'clearHalving',
		},
		actions = { 'clearHalving', 'messageClearHalving' },
	},
}

local actions = {
	spawnFirstPairCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnFirstPair', seconds = 2, displayed = false },
	},

	setLosRadiusCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setLosRadius', seconds = 8, displayed = false },
	},

	spawnThirdCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnThird', seconds = 14, displayed = false },
	},

	clearLosRadiusCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'clearLosRadius', seconds = 20, displayed = false },
	},

	halveLosRadiusCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'halveLosRadius', seconds = 26, displayed = false },
	},

	clearHalvingCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'clearHalving', seconds = 32, displayed = false },
	},

	spawnFirstPair = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1600, z = 2200 }, teamName = 'player' },
				{ unitDefName = 'armpw', position = { x = 1800, z = 2200 }, teamName = 'player' },
			},
		},
	},

	messageSpawnFirstPair = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'Two Pawns spawned with their default sight range. Select one and note the size of its sight circle.',
		},
	},

	setLosRadius = {
		type = actionTypes.SetUnitDefAttribute,
		parameters = {
			unitDefName = 'armpw',
			attribute = 'losRadius',
			value = 1200,
		},
	},

	messageSetLosRadius = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'losRadius of the Pawn def set to 1200. Both existing Pawns should now show a much larger sight circle.',
		},
	},

	spawnThird = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 2000, z = 2200 }, teamName = 'player' },
			},
		},
	},

	messageSpawnThird = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'A third Pawn spawned after the change. Its sight circle should match the other two.',
		},
	},

	clearLosRadius = {
		type = actionTypes.ClearUnitDefAttribute,
		parameters = {
			unitDefName = 'armpw',
			attribute = 'losRadius',
		},
	},

	messageClearLosRadius = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The losRadius set was cleared. All three Pawns should be back to their default sight circle.',
		},
	},

	halveLosRadius = {
		type = actionTypes.SetUnitDefModifier,
		parameters = {
			unitDefName = 'armpw',
			attribute = 'losRadius',
			multiplier = 0.5,
			source = 'fog',
		},
	},

	messageHalveLosRadius = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'A modifier named fog halved the Pawn def losRadius. All three sight circles should shrink to half.',
		},
	},

	clearHalving = {
		type = actionTypes.ClearUnitDefModifier,
		parameters = {
			unitDefName = 'armpw',
			attribute = 'losRadius',
			source = 'fog',
		},
	},

	messageClearHalving = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The fog modifier was cleared. The sight circles should be back to their default size.',
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

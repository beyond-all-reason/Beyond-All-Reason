local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnEnergyGrid1Countdown',
			'killConsCountdown',
			'selfDestructConsCountdown',
			'reclaimConsCountdown',
			'transferCons1Countdown',
			'transferCons2Countdown',
			'despawnEnergyGrid1Countdown',
			'doNotKillConsCountdown',
			'explosionOnFusionsCountdown',
			'gameEndCountdown',
		},
	},

	spawnCons1 = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnCons1' },
	},

	spawnEnergyGrid1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnEnergyGrid1',
		},
		actions = { 'spawnEnergyGrid1', 'nameEnergyGrid1' },
	},

	killCons = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'killCons',
		},
		actions = { 'killCons1', 'messageConsKilled' },
	},

	selfDestructCons = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'selfDestructCons',
		},
		actions = { 'selfDestructCons1', 'messageSelfDestructCons1' },
	},

	reclaimCons = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'reclaimCons',
		},
		actions = { 'despawnCons1', 'messageConsReclaimed' },
	},

	transferCons1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'transferCons1',
		},
		actions = { 'transferCons1', 'messageTransferCons1' },
	},

	transferCons2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'transferCons2',
		},
		actions = { 'transferCons2', 'messageTransferCons2' },
	},

	despawnEnergyGrid1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'despawnEnergyGrid1',
		},
		actions = { 'despawnEnergyGrid1', 'messageEnergyGrid1Reclaimed' },
	},

	doNotKillCons = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'doNotKillCons',
		},
		actions = { 'unnameCons', 'killCons1', 'messageConsNotKilled' },
	},

	explosionOnFusions = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'explosionOnFusions',
		},
		actions = { 'spawnExplosion' },
	},

	gameEnd = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'gameEnd',
		},
		actions = { 'gameEnd' },
	},
}

local actions = {
	spawnEnergyGrid1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnEnergyGrid1', seconds = 40, displayed = false },
	},

	killConsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'killCons', seconds = 7, displayed = false },
	},

	selfDestructConsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'selfDestructCons', seconds = 16, displayed = false },
	},

	reclaimConsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'reclaimCons', seconds = 25, displayed = false },
	},

	transferCons1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'transferCons1', seconds = 30, displayed = false },
	},

	transferCons2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'transferCons2', seconds = 37, displayed = false },
	},

	despawnEnergyGrid1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'despawnEnergyGrid1', seconds = 43, displayed = false },
	},

	doNotKillConsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'doNotKillCons', seconds = 47, displayed = false },
	},

	explosionOnFusionsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'explosionOnFusions', seconds = 50, displayed = false },
	},

	gameEndCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'gameEnd', seconds = 57, displayed = false },
	},

	spawnCons1 = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corck', position = { x = 1800, z = 1600 }, orientation = 'n', teamName = 'player', unitName = 'con-bots', quantity = 9, spacing = 32 },
			},
		},
	},

	spawnEnergyGrid1 = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armfus', position = { x = 1900, z = 2200 }, orientation = 'e', teamName = 'player', quantity = 18 },
			},
		},
	},

	nameEnergyGrid1 = {
		type = actionTypes.NameUnits,
		parameters = {
			unitName = 'fusions',
			teamName = 'player',
			unitDefName = 'armfus',
			area = { x1 = 0, z1 = 0, x2 = 999999, z2 = 2200 },
		},
	},

	killCons1 = {
		type = actionTypes.DestroyUnits,
		parameters = {
			unitName = 'con-bots',
		},
	},

	messageConsKilled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's kill those bots.",
		},
	},

	selfDestructCons1 = {
		type = actionTypes.SelfDestructUnits,
		parameters = {
			unitName = 'con-bots',
		},
	},

	messageSelfDestructCons1 = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "They blow themselves up!",
		},
	},

	despawnCons1 = {
		type = actionTypes.ReclaimUnits,
		parameters = {
			unitName = 'con-bots',
		},
	},

	messageConsReclaimed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "These just vanish...",
		},
	},

	despawnEnergyGrid1 = {
		type = actionTypes.ReclaimUnits,
		parameters = {
			unitName = 'fusions',
		},
	},

	messageEnergyGrid1Reclaimed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Did we pick the right fusions to remove?",
		},
	},

	transferCons1 = {
		type = actionTypes.TransferUnits,
		parameters = {
			unitName = 'con-bots',
			newTeamName = 'enemy',
		},
	},

	messageTransferCons1 = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "We give these away.",
		},
	},

	transferCons2 = {
		type = actionTypes.TransferUnits,
		parameters = {
			unitName = 'con-bots',
			newTeamName = 'player',
		},
	},

	messageTransferCons2 = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "And we take them back.",
		},
	},

	unnameCons = {
		type = actionTypes.UnnameUnits,
		parameters = {
			unitName = 'con-bots',
		},
	},

	messageConsNotKilled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's unname the bots so we don't kill them.",
		},
	},

	spawnExplosion = {
		type = actionTypes.SpawnExplosion,
		parameters = {
			weaponDefName = 'armsilo_nuclear_missile',
			position = { x = 1500, z = 2200 },
		},
	},

	gameEnd = {
		type = actionTypes.Defeat,
		parameters = {
			allianceNames = { 'players' },
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

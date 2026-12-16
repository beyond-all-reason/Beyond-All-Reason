local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnAttackersCountdown', 'targets1Countdown', 'targets2Countdown', 'spawnEnergyGrid1Countdown',
			'reclaimEnergyGridCountdown', 'stopCountdown', 'reclaimWrecksCountdown', 'artilleryAreaAttackCountdown',
			'gatherThenMoveOnCountdown',
		},
	},

	spawnAttackers = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnAttackers',
		},
		actions = { 'spawnAttackers', 'attackGround', 'messageAttackGround', 'spawnEyesA', 'spawnEyesB' },
	},

	targets1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'targets1',
		},
		actions = { 'spawnTargets1a', 'spawnTargets1b', 'spawnTargets1c', 'attackNamedUnits', 'messageAttackNamedUnits' },
	},

	targets2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'targets2',
		},
		actions = { 'spawnTargets2', 'fight', 'messageFight' },
	},

	spawnEnergyGrid1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnEnergyGrid1',
		},
		actions = { 'spawnEnergyGrid1', 'guardEnergyGrid', 'messageGuardEnergyGrid' },
	},

	reclaimEnergyGrid = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'reclaimEnergyGrid',
		},
		actions = { 'reclaimEnergyGrid', 'messageReclaimEnergyGrid' },
	},

	stop = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'stop',
		},
		actions = { 'stop', 'messageStop', 'spawnWreck1', 'spawnWreck2', 'spawnWreck3' },
	},

	reclaimWrecks = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'reclaimWrecks',
		},
		actions = { 'reclaimWrecks', 'messageReclaimWrecks' },
	},

	artilleryAreaAttack = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'artilleryAreaAttack',
		},
		actions = { 'spawnArtilleryTargets', 'spawnArtillery', 'artilleryAreaAttack', 'messageArtilleryAreaAttack' },
	},

	gatherThenMoveOn = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'gatherThenMoveOn',
		},
		actions = { 'spawnGatherers', 'gatherThenMoveOn', 'messageGatherThenMoveOn' },
	},
}

local actions = {
	spawnAttackersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnAttackers', seconds = 2, displayed = false },
	},

	targets1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'targets1', seconds = 7, displayed = false },
	},

	targets2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'targets2', seconds = 13, displayed = false },
	},

	spawnEnergyGrid1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnEnergyGrid1', seconds = 20, displayed = false },
	},

	reclaimEnergyGridCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'reclaimEnergyGrid', seconds = 27, displayed = false },
	},

	stopCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'stop', seconds = 37, displayed = false },
	},

	reclaimWrecksCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'reclaimWrecks', seconds = 40, displayed = false },
	},

	artilleryAreaAttackCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'artilleryAreaAttack', seconds = 47, displayed = false },
	},

	gatherThenMoveOnCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'gatherThenMoveOn', seconds = 60, displayed = false },
	},

	spawnAttackers = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'cormando', position = { x = 1800, z = 1900 }, teamName = 'player', unitName = 'attackers', quantity = 2 },
			},
		},
	},

	attackGround = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.ATTACK, { 1880, 0, 1900 } },
			},
		},
	},

	messageAttackGround  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Some bots attacking ground.",
		},
	},

	spawnEyesA = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armeyes', position = { x = 1800, z = 2400 }, teamName = 'player' },
			},
		},
	},

	spawnEyesB = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armeyes', position = { x = 1700, z = 2900 }, teamName = 'player' },
			},
		},
	},

	spawnTargets1a = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armsolar', position = { x = 1700, z = 2300 }, teamName = 'enemy', unitName = 'targets' },
			},
		},
	},

	spawnTargets1b = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armsolar', position = { x = 1900, z = 2350 }, teamName = 'enemy', unitName = 'targets' },
			},
		},
	},

	spawnTargets1c = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armsolar', position = { x = 2100, z = 2300 }, teamName = 'enemy', unitName = 'targets' },
			},
		},
	},

	attackNamedUnits = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.MOVE_STATE, CMD.MOVESTATE_HOLDPOS },
				{ CMD.ATTACK, { unitName = 'targets' } },
			},
		},
	},

	messageAttackNamedUnits  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Attacking targets by name, one by one.",
		},
	},

	spawnWreck1 = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armadvsol_dead', position = { x = 2200, z = 2300 }, featureName = 'wrecks' },
			},
		},
	},

	spawnWreck2 = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armadvsol_dead', position = { x = 2300, z = 2300 }, featureName = 'wrecks' },
			},
		},
	},

	spawnWreck3 = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armadvsol_dead', position = { x = 2400, z = 2300 }, featureName = 'wrecks' },
			},
		},
	},

	reclaimWrecks = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.RECLAIM, { featureName = 'wrecks' } },
			},
		},
	},

	messageReclaimWrecks  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Reclaiming the wrecks by name, one by one.",
		},
	},

	spawnArtilleryTargets = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 1500, z = 2900 }, teamName = 'enemy', quantity = 9, spacing = 16 },
			},
		},
	},

	spawnTargets2 = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 2000, z = 2500 }, teamName = 'enemy', quantity = 2 },
			},
		},
	},

	fight = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.FIGHT, { 2000, 0, 2900 } },
			},
		},
	},

	messageFight = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Attacking using fight command.",
		},
	},

	spawnArtillery = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armart', position = { x = 1700, z = 2500 }, teamName = 'player', unitName = 'artillery', quantity = 2 },
			},
		},
	},

	artilleryAreaAttack = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'artillery',
			orders = {
				{ GameCMD.AREA_ATTACK_GROUND, { 1500, 0, 2900, 200 } },
			},
		},
	},

	messageArtilleryAreaAttack  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Attacking area.",
		},
	},

	spawnEnergyGrid1 = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armfus', position = { x = 2300, z = 2500 }, teamName = 'player', unitName = 'fusions', quantity = 3 },
			},
		},
	},

	guardEnergyGrid = {
		-- This skips one fusion due to this bug: https://discord.com/channels/549281623154229250/1047080297042280518/threads/1371922420717588491
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.GUARD, { unitName = 'fusions' } },
			},
		},
	},

	messageGuardEnergyGrid  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "They'll guard the fusions, one by one.",
		},
	},

	reclaimEnergyGrid = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.MOVE, { 2100, 0, 2100 }},
				{ CMD.RECLAIM, { unitName = 'fusions' }, { 'shift' }  },
				{ CMD.MOVE, { 2300, 0, 2900 }, { 'shift' } },
			},
		},
	},

	messageReclaimEnergyGrid  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Move, then reclaim the fusions, one by one, and then move again.",
		},
	},

	stop = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attackers',
			orders = {
				{ CMD.STOP },
			},
		},
	},

	messageStop  = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Stop all that.",
		},
	},

	spawnGatherers = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 2000, z = 1100 }, teamName = 'player', unitName = 'gatherers' },
				{ unitDefName = 'armpw', position = { x = 1700, z = 1100 }, teamName = 'player', unitName = 'gatherers' },
			},
		},
	},

	gatherThenMoveOn = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'gatherers',
			orders = {
				{ CMD.MOVE, { 2050, 0, 1100 } },
				{ CMD.GATHERWAIT, {}, { 'shift' } },
				{ CMD.MOVE, { 2050, 0, 900 }, { 'shift' } },
			},
		},
	},

	messageGatherThenMoveOn = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Two Pawns meet at one spot, and the nearer waits for the other before they both head north.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnActorsCountdown',
			'missionMovesBotsCountdown',
			'missionOrdersSolarCountdown',
			'missionRalliesLabCountdown',
			'missionTogglesLabCountdown',
			'missionQueuesPawnCountdown',
		},
	},

	spawnActors = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnActors',
		},
		actions = { 'spawnActors', 'messageIntro' },
	},

	-- Orders issued by the mission itself are not visible, by default.
	botsOrdered = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = CMD.ANY,
			includeUnit = { unitName = 'bots' },
		},
		actions = { 'messageBotsOrdered' },
	},

	-- Sometimes, though, we don't care who gave the order. See ignoreMissionActions below.
	botsMoved = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = CMD.MOVE,
			includeUnit = { unitName = 'bots' },
			ignoreMissionActions = false,
		},
		actions = { 'messageBotsMoved' },
	},

	missionMovesBots = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'missionMovesBots',
		},
		actions = { 'moveBots', 'messageMissionMovesBots' },
	},

	conBuildOrdered = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = CMD.BUILD,
			includeUnit = { unitName = 'cons' },
			ignoreMissionActions = false,
		},
		actions = { 'messageConBuildOrdered' },
	},

	conSolarOrdered = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = 'armsolar',
			includeUnit = { unitName = 'cons' },
			ignoreMissionActions = false,
		},
		actions = { 'messageConSolarOrdered' },
	},

	missionOrdersSolar = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'missionOrdersSolar',
		},
		actions = { 'orderSolar', 'messageMissionOrdersSolar' },
	},

	labRallied = {
		type = conditionTypes.RallyOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = CMD.MOVE,
			includeUnit = { unitName = 'lab' },
			ignoreMissionActions = false,
		},
		actions = { 'messageLabRallied' },
	},

	labExecuted = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			command = CMD.ANY,
			includeUnit = { unitName = 'lab' },
			ignoreMissionActions = false,
		},
		actions = { 'messageLabExecuted' },
	},

	missionRalliesLab = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'missionRalliesLab',
		},
		actions = { 'rallyLab', 'messageMissionRalliesLab' },
	},

	missionTogglesLab = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'missionTogglesLab',
		},
		actions = { 'toggleLab', 'messageMissionTogglesLab' },
	},

	missionQueuesPawn = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'missionQueuesPawn',
		},
		actions = { 'queuePawn', 'messageMissionQueuesPawn' },
	},
}

local actions = {

	spawnActorsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnActors', seconds = 1, displayed = false },
	},

	missionMovesBotsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'missionMovesBots', seconds = 8, displayed = false },
	},

	missionOrdersSolarCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'missionOrdersSolar', seconds = 15, displayed = false },
	},

	missionRalliesLabCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'missionRalliesLab', seconds = 22, displayed = false },
	},

	missionTogglesLabCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'missionTogglesLab', seconds = 29, displayed = false },
	},

	missionQueuesPawnCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'missionQueuesPawn', seconds = 36, displayed = false },
	},

	spawnActors = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', unitName = 'bots', quantity = 2 },
				{ unitDefName = 'armck', position = { x = 1700, z = 2000 }, teamName = 'player', unitName = 'cons' },
				{ unitDefName = 'armlab', position = { x = 2100, z = 2000 }, orientation = 's', teamName = 'player', unitName = 'lab' },
			},
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Order the bots yourself: each order you give shows a message.",
		},
	},

	messageBotsOrdered = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bots received your order!",
		},
	},

	messageBotsMoved = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bots received a move order!",
		},
	},

	moveBots = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'bots',
			orders = {
				{ CMD.MOVE, { 1800, 0, 2400 } },
			},
		},
	},

	messageMissionMovesBots = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Mission moves the bots. The move message shows; the your-order message stays quiet.",
		},
	},

	messageConBuildOrdered = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Constructor received a build order!",
		},
	},

	messageConSolarOrdered = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A solar, specifically!",
		},
	},

	orderSolar = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'cons',
			orders = {
				{ 'armsolar', { 1600, 0, 2100, 1 } },
			},
		},
	},

	messageMissionOrdersSolar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Mission orders a solar built. Both build messages show.",
		},
	},

	messageLabRallied = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Factory received a rally order!",
		},
	},

	messageLabExecuted = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Factory executed a direct command!",
		},
	},

	rallyLab = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'lab',
			orders = {
				{ CMD.MOVE, { 2200, 0, 2400 } },
			},
		},
	},

	messageMissionRalliesLab = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Mission rallies the lab. Rally message only; try setting a rally yourself, too.",
		},
	},

	toggleLab = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'lab',
			orders = {
				{ CMD.MOVE_STATE, 1 },
			},
		},
	},

	messageMissionTogglesLab = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Mission sets the lab's move state. Direct-command message only; no rally message.",
		},
	},

	queuePawn = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'lab',
			orders = {
				{ 'armpw', {} },
			},
		},
	},

	messageMissionQueuesPawn = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Mission queues a Pawn at the lab. Nothing fires: factory production needs ProductionOrdered.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

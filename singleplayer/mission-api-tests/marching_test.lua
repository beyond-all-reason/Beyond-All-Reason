local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

-- One squad of fast and slow bots marching on a timer. Each march shows one parameter.
local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'startCountdown', 'keepShapeCountdown', 'turnShapeCountdown', 'queueTwoMovesCountdown', 'holdPaceCountdown',
		},
	},

	start = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'start',
		},
		actions = { 'spawnSquad' },
	},

	keepShape = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'keepShape',
		},
		actions = { 'moveEastKeepingShape', 'messageKeepShape' },
	},

	turnShape = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'turnShape',
		},
		actions = { 'moveSouthFacingSouth', 'messageTurnShape' },
	},

	queueTwoMoves = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'queueTwoMoves',
		},
		actions = { 'moveNorth', 'queueMoveEastFacingNorth', 'messageQueue' },
	},

	holdPace = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'holdPace',
		},
		actions = { 'moveWestHoldingPace', 'messageHoldPace' },
	},
}

local actions = {

	startCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'start', seconds = 1, displayed = false },
	},

	keepShapeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'keepShape', seconds = 3, displayed = false },
	},

	turnShapeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'turnShape', seconds = 43, displayed = false },
	},

	queueTwoMovesCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'queueTwoMoves', seconds = 83, displayed = false },
	},

	holdPaceCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'holdPace', seconds = 150, displayed = false },
	},

	spawnSquad = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1750, z = 2600 }, teamName = 'player', unitName = 'squad', quantity = 4 },
				{ unitDefName = 'armham', position = { x = 1750, z = 2750 }, teamName = 'player', unitName = 'squad', quantity = 2 },
				{ unitDefName = 'armwar', position = { x = 1750, z = 2900 }, teamName = 'player', unitName = 'squad' },
			},
		},
	},

	moveEastKeepingShape = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = { { CMD.MOVE, { 3250, 0, 2750 } } },
			marching = true,
		},
	},

	messageKeepShape = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Marching east: the squad keeps its shape.",
		},
	},

	moveSouthFacingSouth = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = { { CMD.MOVE, { 3250, 0, 4250 } } },
			marching = true,
			direction = { angle = 180 },
		},
	},

	messageTurnShape = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Marching south with direction 180: the squad turns to face south.",
		},
	},

	moveNorth = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = { { CMD.MOVE, { 2000, 0, 3000 } } },
			marching = true,
		},
	},

	queueMoveEastFacingNorth = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = { { CMD.MOVE, { 3250, 0, 3000 }, { 'shift' } } },
			marching = true,
			direction = { x = 3250, z = 0 },
		},
	},

	messageQueue = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Two moves, the second queued and facing a point to the north.",
		},
	},

	moveWestHoldingPace = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = { { CMD.MOVE, { 2000, 0, 3000 } } },
			marching = true,
		},
	},

	messageHoldPace = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Marching west: the fast bots hold the slow one's pace.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

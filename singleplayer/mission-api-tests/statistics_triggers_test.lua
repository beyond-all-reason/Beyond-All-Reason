---
--- Statistics triggers test mission.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	-- ── Spawns ────────────────────────────────────────────────────────────────

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnBotsCountdown',
			'killFriendlyBotCountdown',
			'spawnCaptureCountdown',
			'orderCaptureCountdown',
			'spawnBuildersCountdown',
		},
	},

	spawnBots = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnBots',
		},
		actions = { 'spawnFriendlyBot', 'spawnEnemyBot', 'nameFriendlyBotAlias', 'nameEnemyBotAlias' },
	},

	killFriendlyBot = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'killFriendlyBot',
		},
		actions = { 'killFriendlyBot' },
	},

	spawnCapture = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnCapture',
		},
		actions = { 'spawnCapturable', 'spawnCapturer', 'nameCaptureTargetAlias' },
	},

	orderCapture = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderCapture',
		},
		actions = { 'orderCapture' },
	},

	spawnBuilders = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnBuilders',
		},
		actions = { 'spawnConstructor', 'orderBuild' },
	},

	-- ── Statistics triggers ───────────────────────────────────────────────────

	totalUnitsKilledReached = {
		type = conditionTypes.TotalUnitsKilled,
		parameters = {
			teamName = 'player',
		},
		actions = { 'messageTotalUnitsKilled' },
	},

	totalUnitsKilledNamedReached = {
		type = conditionTypes.TotalUnitsKilled,
		parameters = {
			teamName = 'player',
			unitName = 'enemyBot',
		},
		actions = { 'messageTotalUnitsKilledNamed' },
	},

	totalUnitsKilledAliasReached = {
		type = conditionTypes.TotalUnitsKilled,
		parameters = {
			teamName = 'player',
			unitName = 'enemyScout',
		},
		actions = { 'messageTotalUnitsKilledAlias' },
	},

	totalUnitsLostReached = {
		type = conditionTypes.TotalUnitsLost,
		parameters = {
			teamName = 'player',
		},
		actions = { 'messageTotalUnitsLost' },
	},

	totalUnitsLostNamedReached = {
		type = conditionTypes.TotalUnitsLost,
		parameters = {
			teamName = 'player',
			unitName = 'friendlyBot',
		},
		actions = { 'messageTotalUnitsLostNamed' },
	},

	totalUnitsLostAliasReached = {
		type = conditionTypes.TotalUnitsLost,
		parameters = {
			teamName = 'player',
			unitName = 'friendlyAce',
		},
		actions = { 'messageTotalUnitsLostAlias' },
	},

	totalUnitsCapturedReached = {
		type = conditionTypes.TotalUnitsCaptured,
		parameters = {
			teamName = 'player',
		},
		actions = { 'messageTotalUnitsCaptured' },
	},

	totalUnitsCapturedNamedReached = {
		type = conditionTypes.TotalUnitsCaptured,
		parameters = {
			teamName = 'player',
			unitName = 'capturableSolar',
		},
		actions = { 'messageTotalUnitsCapturedNamed' },
	},

	totalUnitsCapturedNamedByDefReached = {
		type = conditionTypes.TotalUnitsCaptured,
		parameters = {
			teamName = 'player',
			unitDefName = 'armsolar',
			unitName = 'capturePrize',
		},
		actions = { 'messageTotalUnitsCapturedNamedByDef' },
	},

	totalUnitsBuiltReached = {
		type = conditionTypes.TotalUnitsBuilt,
		parameters = {
			teamName = 'player',
		},
		actions = { 'messageTotalUnitsBuilt' },
	},

	-- ── UnitsOwned triggers ───────────────────────────────────────────────────

	unitsOwnedReached = {
		type = conditionTypes.UnitsOwned,
		parameters = {
			teamName = 'player',
		},
		atLeast = 1,
		actions = { 'messageUnitsOwned' },
	},

	unitsOwnedByNameReached = {
		type = conditionTypes.UnitsOwned,
		parameters = {
			teamName = 'player',
			unitName = 'friendlyBot',
		},
		atLeast = 1,
		actions = { 'messageUnitsOwnedByName' },
	},

	unitsOwnedByDefReached = {
		type = conditionTypes.UnitsOwned,
		parameters = {
			teamName = 'player',
			unitDefName = 'armck',
		},
		atLeast = 4,
		actions = { 'messageUnitsOwnedByDef' },
	},

	-- Repeating: fires at 2 armck owned, then again at 4 armck owned.
	-- The same message appearing twice in the log confirms milestone advancement
	-- without re-firing at an already-passed milestone.
	unitsOwnedByDefRepeating = {
		type = conditionTypes.UnitsOwned,
		settings = {
			repeating = true,
		},
		parameters = {
			teamName = 'player',
			unitDefName = 'armck',
		},
		atLeast = 2,
		actions = { 'messageUnitsOwnedByDefRepeating' },
	},

	unitsOwnedByNameAndDefReached = {
		type = conditionTypes.UnitsOwned,
		parameters = {
			teamName = 'player',
			unitName = 'friendlyBot',
			unitDefName = 'armwar',
		},
		atLeast = 1,
		actions = { 'messageUnitsOwnedByNameAndDef' },
	},
}

local actions = {

	-- ── Countdowns ────────────────────────────────────────────────────────────

	spawnBotsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnBots', seconds = 1, displayed = false },
	},

	killFriendlyBotCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'killFriendlyBot', seconds = 6, displayed = false },
	},

	spawnCaptureCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnCapture', seconds = 8, displayed = false },
	},

	orderCaptureCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderCapture', seconds = 9, displayed = false },
	},

	spawnBuildersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnBuilders', seconds = 17, displayed = false },
	},

	-- ── Spawn ─────────────────────────────────────────────────────────────────

	spawnFriendlyBot = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwar', position = { x = 1800, z = 1800 }, teamName = 'player', unitName = 'friendlyBot' },
			},
		},
	},

	spawnEnemyBot = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1880, z = 1800 }, teamName = 'enemy', unitName = 'enemyBot' },
			},
		},
	},

	nameFriendlyBotAlias = {
		type = actionTypes.NameUnits,
		parameters = {
			unitName = 'friendlyAce',
			teamName = 'player',
			unitDefName = 'armwar',
			area = { x = 1800, z = 1800, radius = 120 },
		},
	},

	nameEnemyBotAlias = {
		type = actionTypes.NameUnits,
		parameters = {
			unitName = 'enemyScout',
			teamName = 'enemy',
			unitDefName = 'armpw',
			area = { x = 1880, z = 1800, radius = 120 },
		},
	},

	spawnCapturable = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armsolar', position = { x = 1800, z = 1950 }, teamName = 'enemy', unitName = 'capturableSolar' },
			},
		},
	},

	nameCaptureTargetAlias = {
		type = actionTypes.NameUnits,
		parameters = {
			unitName = 'capturePrize',
			teamName = 'enemy',
			unitDefName = 'armsolar',
			area = { x = 1800, z = 1950, radius = 120 },
		},
	},

	spawnCapturer = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armdecom', position = { x = 1900, z = 2000 }, teamName = 'player', unitName = 'capturer' },
			},
		},
	},

	spawnConstructor = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 1850, z = 2100 }, teamName = 'player', unitName = 'constructor', quantity = 4 },
			},
		},
	},

	-- ── Orders ────────────────────────────────────────────────────────────────

	orderCapture = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'capturer',
			orders = {
				{ CMD.FIRE_STATE, CMD.FIRESTATE_HOLDFIRE },
				{ CMD.CAPTURE, { 1800, 0, 1900, 200 } },
			},
		},
	},

	orderBuild = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'constructor',
			orders = {
				{ 'armwin', { 1950, 0, 2100 } },
			},
		},
	},

	killFriendlyBot = {
		type = actionTypes.DestroyUnits,
		parameters = {
			unitName = 'friendlyBot',
		},
	},

	-- ── Statistics trigger messages ───────────────────────────────────────────

	messageTotalUnitsKilled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsKilled fired: Team 0 has killed >= 1 unit.",
		},
	},

	messageTotalUnitsKilledNamed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsKilled fired for unitName enemyBot.",
		},
	},

	messageTotalUnitsKilledAlias = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsKilled fired for alias enemyScout.",
		},
	},

	messageTotalUnitsLost = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsLost fired: Team 0 has lost >= 1 unit.",
		},
	},

	messageTotalUnitsLostNamed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsLost fired for unitName friendlyBot.",
		},
	},

	messageTotalUnitsLostAlias = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsLost fired for alias friendlyAce.",
		},
	},

	messageTotalUnitsCaptured = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsCaptured fired: Team 0 has captured >= 1 unit.",
		},
	},

	messageTotalUnitsCapturedNamed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsCaptured fired for unitName capturableSolar.",
		},
	},

	messageTotalUnitsCapturedNamedByDef = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsCaptured fired for unitName capturePrize + unitDefName armsolar.",
		},
	},

	messageTotalUnitsBuilt = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] TotalUnitsBuilt fired: Team 0 has built >= 1 unit.",
		},
	},

	-- ── UnitsOwned trigger messages ───────────────────────────────────────────

	messageUnitsOwned = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] UnitsOwned fired: Team 0 owns >= 1 unit.",
		},
	},

	messageUnitsOwnedByName = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] UnitsOwned fired for unitName friendlyBot.",
		},
	},

	messageUnitsOwnedByDef = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] UnitsOwned fired for unitDefName armck x4.",
		},
	},

	messageUnitsOwnedByDefRepeating = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] UnitsOwned repeating fired for unitDefName armck (milestone x2 each).",
		},
	},

	messageUnitsOwnedByNameAndDef = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Statistics Test] UnitsOwned fired for unitName friendlyBot + unitDefName armwar.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

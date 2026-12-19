local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

-- The mission gives the player a wind generator, which UnitReceived sees only when asked to see
-- mission actions, and has the player capture another, which UnitCaptured sees the same way.
-- A decoy commander captures a third one, which UnitReceived never sees.
-- The start script needs a second team for the units the player receives.

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnSceneCountdown', 'giveAndCaptureCountdown' },
	},

	spawnScene = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnScene',
		},
		actions = { 'spawnGift', 'spawnSpoils', 'spawnPrize', 'spawnDecoy' },
	},

	-- Split off the spawn, since an order does not take on the frame its target unit is spawned.
	giveAndCapture = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'giveAndCapture',
		},
		actions = { 'transferGift', 'transferSpoils', 'orderDecoyCapture' },
	},

	giftReceived = {
		type = conditionTypes.UnitReceived,
		parameters = {
			includeUnit = { unitName = 'gift' },
			oldTeamName = 'enemy',
			newTeamName = 'player',
			ignoreMissionActions = false,
		},
		actions = { 'messageGiftReceived' },
	},

	-- Never fires: mission transfers are ignored unless asked for.
	giftReceivedByDefault = {
		type = conditionTypes.UnitReceived,
		parameters = {
			includeUnit = { unitName = 'gift' },
		},
		actions = { 'messageGiftReceivedByDefault' },
	},

	-- Never fires: a mission gift is not a capture, however it passes the sharing rules.
	giftCaptured = {
		type = conditionTypes.UnitCaptured,
		parameters = {
			includeUnit = { unitName = 'gift' },
			ignoreMissionActions = false,
		},
		actions = { 'messageGiftCaptured' },
	},

	spoilsCaptured = {
		type = conditionTypes.UnitCaptured,
		parameters = {
			includeUnit = { unitName = 'spoils' },
			ignoreMissionActions = false,
		},
		actions = { 'messageSpoilsCaptured' },
	},

	-- Never fires: a mission capture is not a gift.
	spoilsReceived = {
		type = conditionTypes.UnitReceived,
		parameters = {
			includeUnit = { unitName = 'spoils' },
			ignoreMissionActions = false,
		},
		actions = { 'messageSpoilsReceived' },
	},

	prizeCaptured = {
		type = conditionTypes.UnitCaptured,
		parameters = {
			includeUnit = { unitName = 'prize' },
		},
		actions = { 'messagePrizeCaptured' },
	},

	-- Never fires: captures belong to UnitCaptured.
	prizeReceived = {
		type = conditionTypes.UnitReceived,
		parameters = {
			includeUnit = { unitName = 'prize' },
		},
		actions = { 'messagePrizeReceived' },
	},

	-- Fires for a wind generator shared by a player, which nothing in this mission does on its own.
	windShared = {
		type = conditionTypes.UnitReceived,
		parameters = {
			includeUnit = { unitDefName = 'armwin' },
			newTeamName = 'player',
		},
		actions = { 'messageWindShared' },
	},

}

local actions = {

	spawnSceneCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnScene', seconds = 1, displayed = false },
	},

	giveAndCaptureCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'giveAndCapture', seconds = 3, displayed = false },
	},

	spawnGift = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 2400, z = 2400 }, teamName = 'enemy', unitName = 'gift' },
			},
		},
	},

	spawnSpoils = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 2600, z = 2400 }, teamName = 'enemy', unitName = 'spoils' },
			},
		},
	},

	spawnPrize = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 1600, z = 2800 }, teamName = 'enemy', unitName = 'prize' },
			},
		},
	},

	spawnDecoy = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armdecom', position = { x = 1750, z = 2800 }, teamName = 'player', unitName = 'decoy', orders = { { CMD.FIRE_STATE, CMD.FIRESTATE_HOLDFIRE } } },
			},
		},
	},

	transferGift = {
		type = actionTypes.TransferUnits,
		parameters = {
			unitName = 'gift',
			newTeamName = 'player',
		},
	},

	transferSpoils = {
		type = actionTypes.TransferUnits,
		parameters = {
			unitName = 'spoils',
			newTeamName = 'player',
			captured = true,
		},
	},

	orderDecoyCapture = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'decoy',
			orders = {
				{ CMD.CAPTURE, { unitName = 'prize' } },
			},
		},
	},

	messageGiftReceived = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The mission gave the player a wind generator!",
		},
	},

	messageGiftReceivedByDefault = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: a mission transfer fired with ignoreMissionActions unset!",
		},
	},

	messageGiftCaptured = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: a mission gift counted as a capture!",
		},
	},

	messageSpoilsCaptured = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The mission had the player capture a wind generator!",
		},
	},

	messageSpoilsReceived = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: a mission capture counted as a received unit!",
		},
	},

	messagePrizeCaptured = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The decoy captured the prize!",
		},
	},

	messagePrizeReceived = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: a capture counted as a received unit!",
		},
	},

	messageWindShared = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A wind generator was shared to the player!",
		},
	},

}

return {
	Triggers = triggers,
	Actions = actions,
}

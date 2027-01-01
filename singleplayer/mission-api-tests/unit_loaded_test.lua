local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

-- A transport loads and unloads a named pawn. A construction vehicle with an attached turret is
-- spawned alongside: the attachment raises the same engine call-in and must not fire the
-- passenger triggers. Docking drones behave the same way, but no carrier is a base-game land unit.

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnSceneCountdown', 'orderTransportCountdown' },
	},

	spawnScene = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnScene',
		},
		actions = { 'spawnDropship', 'spawnPassenger', 'spawnConstructor' },
	},

	-- Split off the spawn, since an order does not take on the frame its target unit is spawned.
	orderTransport = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderTransport',
		},
		actions = { 'orderDropshipLoadAndUnload' },
	},

	passengerLoaded = {
		type = conditionTypes.UnitLoaded,
		parameters = {
			passengerName = 'passenger',
		},
		actions = { 'messagePassengerLoaded' },
	},

	pawnLoadedByAtlas = {
		type = conditionTypes.UnitLoaded,
		parameters = {
			passengerDefName = 'armpw',
			teamName = 'player',
			transportDefName = 'armatlas',
		},
		actions = { 'messagePawnLoadedByAtlas' },
	},

	passengerUnloaded = {
		type = conditionTypes.UnitUnloaded,
		parameters = {
			includeUnit = { unitName = 'passenger' },
			transportName = 'dropship',
		},
		actions = { 'messagePassengerUnloaded' },
	},

	-- Never fires: the construction vehicle is not a transport.
	turretAttached = {
		type = conditionTypes.UnitLoaded,
		parameters = {
			passengerDefName = 'corvacct',
		},
		actions = { 'messageTurretAttached' },
	},

}

local actions = {

	spawnSceneCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnScene', seconds = 1, displayed = false },
	},

	orderTransportCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderTransport', seconds = 3, displayed = false },
	},

	spawnDropship = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armatlas', position = { x = 2400, z = 2400 }, teamName = 'player', unitName = 'dropship' },
			},
		},
	},

	spawnPassenger = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 2480, z = 2400 }, teamName = 'player', unitName = 'passenger' },
			},
		},
	},

	spawnConstructor = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corvac', position = { x = 2200, z = 2400 }, teamName = 'player' },
			},
		},
	},

	orderDropshipLoadAndUnload = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'dropship',
			orders = {
				{ CMD.LOAD_UNITS, { unitName = 'passenger' } },
				{ CMD.UNLOAD_UNITS, { 2400, 0, 2700, 60 }, { 'shift' } },
			},
		},
	},

	messagePassengerLoaded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The passenger boarded a transport!",
		},
	},

	messagePawnLoadedByAtlas = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A pawn boarded an Atlas!",
		},
	},

	messagePassengerUnloaded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The dropship unloaded the passenger!",
		},
	},

	messageTurretAttached = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: an attached turret counted as loaded into a transport!",
		},
	},

}

return {
	Triggers = triggers,
	Actions = actions,
}

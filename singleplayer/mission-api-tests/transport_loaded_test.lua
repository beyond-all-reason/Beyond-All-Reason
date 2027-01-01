local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

-- A transport loads and unloads a pawn. A construction vehicle with an attached turret is spawned
-- alongside: the attachment raises the same engine call-in, and counts as a transport event only
-- when the mission names the vehicle's definition. Docking drones behave the same way, but no
-- carrier is a base-game land unit.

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

	dropshipLoaded = {
		type = conditionTypes.TransportLoaded,
		parameters = {
			transportName = 'dropship',
		},
		actions = { 'messageDropshipLoaded' },
	},

	atlasLoadedPawn = {
		type = conditionTypes.TransportLoaded,
		parameters = {
			transportDefName = 'armatlas',
			teamName = 'player',
			passengerDefName = 'armpw',
		},
		actions = { 'messageAtlasLoadedPawn' },
	},

	dropshipUnloaded = {
		type = conditionTypes.TransportUnloaded,
		parameters = {
			transportName = 'dropship',
			passengerName = 'passenger',
		},
		actions = { 'messageDropshipUnloaded' },
	},

	-- The construction vehicle is not a transport, so it counts only by its definition name.
	constructorAttachedTurret = {
		type = conditionTypes.TransportLoaded,
		parameters = {
			transportDefName = 'corvac',
			passengerDefName = 'corvacct',
		},
		actions = { 'messageConstructorAttachedTurret' },
	},

	-- Never fires: a unit name alone does not make the construction vehicle a transport.
	constructorByNameOnly = {
		type = conditionTypes.TransportLoaded,
		parameters = {
			transportName = 'constructor',
		},
		actions = { 'messageConstructorByNameOnly' },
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
				{ unitDefName = 'corvac', position = { x = 2200, z = 2400 }, teamName = 'player', unitName = 'constructor' },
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

	messageDropshipLoaded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The dropship loaded a unit!",
		},
	},

	messageAtlasLoadedPawn = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "An Atlas loaded a pawn!",
		},
	},

	messageDropshipUnloaded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The dropship unloaded the passenger!",
		},
	},

	messageConstructorAttachedTurret = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The construction vehicle attached its turret!",
		},
	},

	messageConstructorByNameOnly = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: the construction vehicle counted as a transport by unit name alone!",
		},
	},

}

return {
	Triggers = triggers,
	Actions = actions,
}

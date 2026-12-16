local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnTurretAndBotsCountdown',
			'squadSetOffCountdown',
			'spawnCancelDemoCountdown',
			'reclaimCancelDemoCountdown',
			'spawnAssistDemoCountdown',
			'joinAssistDemoCountdown',
			'spawnReclaimDemoCountdown',
			'orderReclaimDemoCountdown',
			'spawnProductionDemoCountdown',
		},
	},

	spawnTurretAndBots = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnTurretAndBots',
		},
		actions = { 'spawnTurret', 'spawnBots', 'moveBots1' },
	},

	botDwells = {
		type = conditionTypes.UnitDwellLocation,
		settings = {
			repeating = true,
			maxRepeats = 77,
		},
		parameters = {
			includeUnit = { unitName = 'bots', teamName = 'player', unitDefName = 'armpw' },
			duration = 60,
			area = { x1 = 2000, z1 = 2300, x2 = 2200, z2 = 2500 },
		},
		actions = { 'messageBotDwells' },
	},

	botDwellsAfterRes = {
		type = conditionTypes.UnitDwellLocation,
		settings = {
			repeating = true,
			maxRepeats = 77,
			prerequisites = { 'unitRessed' },
		},
		parameters = {
			includeUnit = { unitName = 'bots', teamName = 'player', unitDefName = 'armpw' },
			duration = 60,
			area = { x1 = 2000, z1 = 2300, x2 = 2200, z2 = 2500 },
		},
		actions = { 'messageBotDwellsAfterRes' },
	},

	botExists = {
		type = conditionTypes.UnitExists,
		parameters = {
			includeUnit = { unitDefName = 'armpw' },
		},
		actions = { 'messageBotExists' },
	},

	botNotExists = {
		type = conditionTypes.UnitNotExists,
		parameters = {
			includeUnit = { unitName = 'bots' },
		},
		actions = { 'messageBotNotExists' },
	},

	botDied = {
		type = conditionTypes.UnitKilled,
		parameters = {
			includeUnit = { unitName = 'bots' },
		},
		actions = { 'messageBotDied' },
	},

	botEnteredLocation = {
		type = conditionTypes.UnitEnteredLocation,
		parameters = {
			includeUnit = { unitName = 'bots', teamName = 'player', unitDefName = 'armpw' },
			area = { x1 = 1700, z1 = 2300, x2 = 1900, z2 = 2600 },
		},
		actions = { 'messageBotEnteredLocation', 'spawnCapturable', 'spawnDecoy' },
	},

	squadSetOff = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'squadSetOff',
		},
		actions = { 'spawnSquad', 'moveSquad' },
	},

	-- Fires once, when the straggler gets there, not for each pawn.
	squadGathered = {
		type = conditionTypes.UnitsGatheredInLocation,
		parameters = {
			includeUnit = { unitName = 'squad', teamName = 'player' },
			area = { x = 1200, z = 2000, radius = 200 },
		},
		actions = { 'messageSquadEnteredLocation' },
	},

	botLeftLocation = {
		type = conditionTypes.UnitLeftLocation,
		parameters = {
			includeUnit = { unitName = 'bots', teamName = 'player', unitDefName = 'armpw' },
			area = { x1 = 1700, z1 = 2300, x2 = 1900, z2 = 2600 },
		},
		-- for some reason, CMD.CAPTURE doesn't work in the same frame as either acting unit or its target is spawned
		actions = { 'messageBotLeftLocation', 'orderDecoysCaptureAndBuild' },
	},

	unitCaptured = {
		type = conditionTypes.UnitCaptured,
		parameters = {
			includeUnit = { unitDefName = 'armwin' },
		},
		actions = { 'messageCaptured', 'spawnResBots', 'orderRes' },
	},

	constructionStartedSolar = {
		type = conditionTypes.ConstructionStarted,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
		},
		actions = { 'messageConstructionStartedSolar' },
	},

	constructionHalfwaySolar = {
		type = conditionTypes.ConstructionProgress,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
			progress = 0.5,
		},
		actions = { 'messageConstructionHalfwaySolar' },
	},

	constructionFinishedSolar = {
		type = conditionTypes.ConstructionFinished,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
		},
		actions = { 'messageConstructionFinishedSolar' },
	},

	constructionStartedByDecoy = {
		type = conditionTypes.ConstructionStarted,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
			builderName = 'decoys',
		},
		actions = { 'messageConstructionStartedByDecoy' },
	},

	-- We don't actually get any finishee attribution.
	constructionFinishedByDecoy = {
		type = conditionTypes.ConstructionFinished,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
		},
		actions = { 'messageConstructionFinishedByDecoy' },
	},

	spawnCancelDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnCancelDemo',
		},
		actions = { 'spawnCanceler', 'orderCancelerBuild' },
	},

	reclaimCancelDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'reclaimCancelDemo',
		},
		actions = { 'nameDoomedSolar', 'reclaimDoomedSolar' },
	},

	constructionCanceledSolar = {
		type = conditionTypes.ConstructionCanceled,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
		},
		actions = { 'messageConstructionCanceledSolar' },
	},

	spawnAssistDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnAssistDemo',
		},
		actions = { 'spawnPlacer', 'orderPlacerBuild' },
	},

	joinAssistDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'joinAssistDemo',
		},
		actions = { 'spawnAssister', 'orderAssisterBuild' },
	},

	constructionStartedByAssister = {
		type = conditionTypes.ConstructionStarted,
		parameters = {
			includeUnit = { unitDefName = 'armsolar', teamName = 'player' },
			builderName = 'assister',
		},
		actions = { 'messageConstructionStartedByAssister' },
	},

	spawnReclaimDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnReclaimDemo',
		},
		actions = { 'spawnDoomedRadar', 'spawnReclaimer' },
	},

	-- Split off the spawn, since an order does not take on the frame its target unit is spawned.
	orderReclaimDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderReclaimDemo',
		},
		actions = { 'orderReclaimerReclaim' },
	},

	unitReclaimedRadar = {
		type = conditionTypes.UnitReclaimed,
		parameters = {
			includeUnit = { unitDefName = 'armrad', teamName = 'player' },
		},
		actions = { 'messageUnitReclaimedRadar' },
	},

	unitReclaimedByName = {
		type = conditionTypes.UnitReclaimed,
		parameters = {
			includeUnit = { unitName = 'doomedRadar' },
		},
		actions = { 'messageUnitReclaimedByName' },
	},

	unitReclaimedByMission = {
		type = conditionTypes.UnitReclaimed,
		parameters = {
			includeUnit = { unitName = 'doomedSolar' },
			ignoreMissionActions = false,
		},
		actions = { 'messageUnitReclaimedByMission' },
	},

	spawnProductionDemo = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnProductionDemo',
		},
		actions = { 'spawnFactories', 'orderBotLabBuilds', 'orderVehiclePlantBuilds' },
	},

	-- Fires once per buildee, so twice over the bot lab's two pawns.
	productionStartedPawn = {
		type = conditionTypes.ProductionStarted,
		settings = {
			repeating = true,
		},
		parameters = {
			includeUnit = { unitDefName = 'armpw', teamName = 'player' },
		},
		actions = { 'messageProductionStartedPawn' },
	},

	productionStartedByBotLab = {
		type = conditionTypes.ProductionStarted,
		parameters = {
			includeUnit = { unitDefName = 'armck', teamName = 'player' },
			factoryName = 'botlab',
		},
		actions = { 'messageProductionStartedByBotLab' },
	},

	productionStartedByVehiclePlant = {
		type = conditionTypes.ProductionStarted,
		parameters = {
			includeUnit = { unitDefName = 'armfav', teamName = 'player' },
			factoryDefName = 'armvp',
		},
		actions = { 'messageProductionStartedByVehiclePlant' },
	},

	unitRessed = {
		type = conditionTypes.UnitResurrected,
		parameters = {
			includeUnit = { unitDefName = 'armllt', teamName = 'player' },
		},
		actions = { 'messageRessed' },
	},

}

local actions = {

	spawnTurretAndBotsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnTurretAndBots', seconds = 1, displayed = false },
	},

	squadSetOffCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'squadSetOff', seconds = 3, displayed = false },
	},

	spawnCancelDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'spawnCancelDemo',
			seconds = 10, -- The build is underway before the reclaim.
			displayed = false,
		},
	},

	reclaimCancelDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'reclaimCancelDemo',
			seconds = 21, -- Reclaim mid-build: ~11s into a ~32s solar.
			displayed = false,
		},
	},

	spawnAssistDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnAssistDemo', seconds = 30, displayed = false },
	},

	joinAssistDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'joinAssistDemo',
			seconds = 36, -- The build is in progress, so an identical build-order becomes a build-assist.
			displayed = false,
		},
	},

	spawnReclaimDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnReclaimDemo', seconds = 50, displayed = false },
	},

	orderReclaimDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderReclaimDemo', seconds = 52, displayed = false },
	},

	spawnProductionDemoCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnProductionDemo', seconds = 45, displayed = false },
	},

	spawnTurret = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armllt', position = { x = 1800, z = 2200 }, teamName = 'enemy', unitName = 'bots' },
			},
		},
	},

	spawnBots = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', unitName = 'bots', quantity = 4 },
			},
		},
	},

	moveBots1 = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'bots',
			orders = {
				{ CMD.FIGHT, { 1800, 0, 2400 } },
				{ CMD.FIGHT, { 2100, 0, 2400 }, { 'shift' } },
			},
		},
	},

	messageBotDwells = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot is dwelling!",
		},
	},

	messageBotDwellsAfterRes = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot is dwelling AFTER turret was res'd!",
		},
	},

	messageBotExists = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot now exists!",
		},
	},

	messageBotDied = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot has been destroyed!",
		},
	},

	messageBotNotExists = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot ceased to exist!",
		},
	},

	messageBotEnteredLocation = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot entered location!",
		},
	},

	spawnSquad = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1200, z = 1600 }, teamName = 'player', unitName = 'squad', quantity = 3 },
				{ unitDefName = 'armpw', position = { x = 1200, z = 1000 }, teamName = 'player', unitName = 'squad' },
			},
		},
	},

	moveSquad = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'squad',
			orders = {
				{ CMD.MOVE, { 1200, 0, 2000 } },
			},
		},
	},

	messageSquadEnteredLocation = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The whole squad entered location!",
		},
	},

	messageBotLeftLocation = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Bot left location!",
		},
	},

	spawnDecoy = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armdecom', position = { x = 1900, z = 2600 }, teamName = 'player', unitName = 'decoys' },
			},
		},
	},

	spawnCapturable = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armwin', position = { x = 1600, z = 2800 }, teamName = 'enemy' },
			},
		},
	},

	orderDecoysCaptureAndBuild = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'decoys',
			orders = {
				{ CMD.FIRE_STATE, CMD.FIRESTATE_HOLDFIRE },
				{ CMD.CAPTURE, { 1600, 0, 2800, 200 } },
				{ 'armsolar', { 1700, 0, 2600, 3 }, { 'shift' } },
			},
		},
	},

	messageCaptured = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Unit captured!",
		},
	},

	messageConstructionStartedSolar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Construction of solar started!",
		},
	},

	messageConstructionHalfwaySolar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Construction of solar halfway done!",
		},
	},

	messageConstructionFinishedSolar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Construction of solar finished!",
		},
	},

	messageConstructionStartedByDecoy = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Solar construction started by the decoy commander!",
		},
	},

	messageConstructionFinishedByDecoy = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Some unit, maybe even the decoy commander, finished a solar!",
		},
	},

	messageConstructionCanceledSolar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The canceler's solar was reclaimed mid-build (canceled)!",
		},
	},

	messageConstructionStartedByAssister = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The assister joined the placer's solar as a build-assist!",
		},
	},

	spawnCanceler = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 2400, z = 2400 }, teamName = 'player', unitName = 'canceler' },
			},
		},
	},

	orderCancelerBuild = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'canceler',
			orders = {
				{ 'armsolar', { 2400, 0, 2480 } },
			},
		},
	},

	nameDoomedSolar = {
		type = actionTypes.NameUnits,
		parameters = {
			unitName = 'doomedSolar',
			teamName = 'player',
			unitDefName = 'armsolar',
			area = { x = 2400, z = 2480, radius = 100 },
		},
	},

	reclaimDoomedSolar = {
		type = actionTypes.ReclaimUnits,
		parameters = {
			unitName = 'doomedSolar',
		},
	},

	spawnPlacer = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 2520, z = 2480 }, teamName = 'player', unitName = 'placer' },
			},
		},
	},

	orderPlacerBuild = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'placer',
			orders = {
				{ 'armsolar', { 2600, 0, 2480 } },
			},
		},
	},

	-- The same order at the same place, so the placer's build frame takes it as a build-assist:
	spawnAssister = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 2680, z = 2480 }, teamName = 'player', unitName = 'assister' },
			},
		},
	},

	orderAssisterBuild = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'assister',
			orders = {
				{ 'armsolar', { 2600, 0, 2480 } },
			},
		},
	},

	messageUnitReclaimedRadar = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A radar was reclaimed by a builder!",
		},
	},

	messageUnitReclaimedByName = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The doomed radar, by name, was reclaimed!",
		},
	},

	messageUnitReclaimedByMission = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The doomed solar was reclaimed by the mission itself!",
		},
	},

	spawnDoomedRadar = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armrad', position = { x = 2400, z = 3000 }, teamName = 'player', unitName = 'doomedRadar' },
			},
		},
	},

	spawnReclaimer = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armck', position = { x = 2560, z = 3000 }, teamName = 'player', unitName = 'reclaimer' },
			},
		},
	},

	-- An ordered reclaim, not the ReclaimUnits action: that one destroys by Lua and is not a reclaim.
	orderReclaimerReclaim = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'reclaimer',
			orders = {
				{ CMD.RECLAIM, { unitName = 'doomedRadar' } },
			}
		},
	},

	messageProductionStartedPawn = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A pawn went onto a build pad (production started)!",
		},
	},

	messageProductionStartedByBotLab = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The named bot lab started a construction bot!",
		},
	},

	messageProductionStartedByVehiclePlant = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A vehicle plant, whichever one, started a fast assault vehicle!",
		},
	},

	spawnFactories = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armlab', position = { x = 2400, z = 3000 }, teamName = 'player', unitName = 'botlab' },
				{ unitDefName = 'armvp', position = { x = 2750, z = 3000 }, teamName = 'player', unitName = 'vehicleplant' },
			},
		},
	},

	-- Factory build orders carry no position, so their parameters are empty.
	orderBotLabBuilds = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'botlab',
			orders = {
				{ 'armpw', {} },
				{ 'armck', {}, { 'shift' } },
				{ 'armpw', {}, { 'shift' } },
			},
		},
	},

	orderVehiclePlantBuilds = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'vehicleplant',
			orders = {
				{ 'armfav', {} },
			},
		},
	},

	spawnResBots = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armrectr', position = { x = 1900, z = 2600 }, teamName = 'player', unitName = 'res', quantity = 4 },
			},
		},
	},

	orderRes = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'res',
			orders = {
				{ CMD.RESURRECT, { 1800, 0, 2200, 200 } },
			},
		},
	},

	messageRessed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Turret resurrected!",
		},
	},

}

return {
	Triggers = triggers,
	Actions = actions,
}

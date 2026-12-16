---
--- Feature triggers test mission.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnFeaturesCountdown', 'orderReclaimerReclaimAndResCountdown', 'destroyRocksCountdown' },
	},

	spawnFeatures = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnFeatures',
		},
		actions = { 'createRockToReclaim', 'createRockToDestroy', 'createWreckToResurrect', 'createWreckToAttack', 'spawnReclaimer', 'spawnAttacker', 'orderAttackerDestroyWreck' },
	},

	orderReclaimerReclaimAndRes = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderReclaimerReclaimAndRes',
		},
		-- for some reason, CMD.RESURRECT doesn't work in the same frame as its target is spawned
		actions = { 'orderReclaimerReclaimAndRes' },
	},

	destroyRocks = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'destroyRocks',
		},
		actions = { 'destroyRocks' },
	},

	rockCreated = {
		type = conditionTypes.FeatureCreated,
		parameters = {
			featureDefName = 'rocks30_def_01',
			area = { x1 = 1600, z1 = 1500, x2 = 2200, z2 = 2100 },
		},
		actions = { 'messageRocksCreated' },
	},

	rockReclaimed = {
		type = conditionTypes.FeatureReclaimed,
		parameters = {
			featureName = 'theRocks',
			teamName = 'player',
		},
		actions = { 'messageRockReclaimed' },
	},

	rockDestroyed = {
		type = conditionTypes.FeatureDestroyed,
		parameters = {
			featureName = 'theRocks',
		},
		actions = { 'messageRockDestroyed' },
	},

	unitRessed = {
		type = conditionTypes.UnitResurrected,
		parameters = {
			featureName  = 'wreck-to-resurrect',
			includeUnit = { teamName = 'player' },
		},
		actions = { 'messageWreckResurrected' },
	},

	wreckDestroyed = {
		type = conditionTypes.FeatureDestroyed,
		parameters = {
			featureName = 'wreck-to-destroy',
		},
		actions = { 'messageWreckDestroyed' },
	},

	wreckDestroyedInZone = {
		type = conditionTypes.FeatureDestroyed,
		parameters = {
			featureDefName = 'armllt_dead',
			area = { x = 2000, z = 2100, radius = 200 },
		},
		actions = { 'messageWreckDestroyedInZone' },
	},
}

local actions = {

	spawnFeaturesCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnFeatures', seconds = 1, displayed = false },
	},

	orderReclaimerReclaimAndResCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderReclaimerReclaimAndRes', seconds = 2, displayed = false },
	},

	destroyRocksCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'destroyRocks', seconds = 5, displayed = false },
	},

	createRockToReclaim = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'rocks30_def_01', position = { x = 1800, z = 1800 }, orientation = 's', featureName = 'theRocks' },
			},
		},
	},

	createRockToDestroy = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'rocks30_def_01', position = { x = 1900, z = 1900 }, orientation = 's', featureName = 'theRocks' },
			},
		},
	},

	createWreckToAttack = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armllt_dead', position = { x = 2000, z = 2100 }, orientation = 'w', featureName = 'wreck-to-destroy' },
			},
		},
	},

	createWreckToResurrect = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armpw_dead', position = { x = 1900, z = 2000 }, orientation = 'w', featureName = 'wreck-to-resurrect' },
			},
		},
	},

	spawnReclaimer = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armrectr', position = { x = 1800, z = 1900 }, teamName = 'player', unitName = 'reclaimer' },
			},
		},
	},

	spawnAttacker = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armham', position = { x = 1800, z = 2100 }, teamName = 'player', unitName = 'attacker' },
			},
		},
	},

	orderReclaimerReclaimAndRes = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'reclaimer',
			orders = {
				{ CMD.RECLAIM, { 1800, 0, 1800, 80 } },
				{ CMD.RESURRECT, { 1900, 0, 2000, 80 }, { 'shift' } },
			},
		},
	},

	orderAttackerDestroyWreck = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attacker',
			orders = {
				{ CMD.ATTACK, { 2000, 0, 2100 } },
			},
		},
	},

	destroyRocks = {
		type = actionTypes.DestroyFeatures,
		parameters = {
			featureName = 'theRocks',
		},
	},

	messageRocksCreated = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] Rocks were created in the area.",
		},
	},

	messageRockReclaimed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] Named rock was reclaimed.",
		},
	},

	messageRockDestroyed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] Named rock was destroyed.",
		},
	},

	messageWreckResurrected = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] Named wreck was resurrected.",
		},
	},

	messageWreckDestroyed = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] Named wreck was destroyed.",
		},
	},

	messageWreckDestroyedInZone = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Feature Test] An armllt wreck was destroyed inside the zone.",
		},
	},
}

return {
	Triggers = triggers,
	Actions  = actions,
}

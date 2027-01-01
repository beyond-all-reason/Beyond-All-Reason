---
--- Resource triggers and actions test mission.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	-- ── Bootstrap ─────────────────────────────────────────────────────────────

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'waveMetalAndEnergyCountdown',
			'waveMetalAndEnergyRemoveCountdown',
			'waveMetalOnlyCountdown',
			'waveMetalOnlyRemoveCountdown',
			'waveEnergyOnlyCountdown',
			'waveEnergyOnlyRemoveCountdown',
			'waveMexCountdown',
			'waveFusionCountdown',
			'waveMetalMakerCountdown',
			'waveNukeCountdown',
			'waveReclaimCountdown',
			'orderIncomeReclaimerCountdown',
			'waveUnitReclaimCountdown',
			'orderUnitIncomeReclaimerCountdown',
			'waveMetalAndEnergyPerSecondCountdown',
			'waveMetalAndEnergyPerSecondRemoveCountdown',
			'waveMetalAndEnergyPerSecond2Countdown',
		},
	},

	start = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnMetalStorage', 'spawnEnergyStorage' },
	},

	waveMetalAndEnergy = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalAndEnergy',
		},
		actions = { 'addMetalAndEnergy', 'messageWaveMetalAndEnergy' },
	},

	waveMetalAndEnergyRemove = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalAndEnergyRemove',
		},
		actions = { 'removeMetalAndEnergy', 'messageWaveMetalAndEnergyRemove' },
	},

	waveMetalOnly = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalOnly',
		},
		actions = { 'addMetalOnly', 'messageWaveMetalOnly' },
	},

	waveMetalOnlyRemove = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalOnlyRemove',
		},
		actions = { 'removeMetalOnly', 'messageWaveMetalOnlyRemove' },
	},

	waveEnergyOnly = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveEnergyOnly',
		},
		actions = { 'addEnergyOnly', 'messageWaveEnergyOnly' },
	},

	waveEnergyOnlyRemove = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveEnergyOnlyRemove',
		},
		actions = { 'removeEnergyOnly', 'messageWaveEnergyOnlyRemove' },
	},

	waveMex = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMex',
		},
		actions = { 'spawnMex', 'messageWaveMex' },
	},

	waveFusion = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveFusion',
		},
		actions = { 'spawnFusion', 'messageWaveFusion' },
	},

	waveMetalMaker = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalMaker',
		},
		actions = { 'spawnMetalMaker', 'messageWaveMetalMaker' },
	},

	waveNuke = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveNuke',
		},
		actions = { 'spawnNuke', 'messageWaveNuke' },
	},

	waveReclaim = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveReclaim',
		},
		actions = { 'createWreckToReclaimIncome', 'spawnIncomeReclaimer', 'messageWaveReclaim' },
	},

	orderIncomeReclaimer = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderIncomeReclaimer',
		},
		actions = { 'orderIncomeReclaimerReclaim' },
	},

	waveUnitReclaim = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveUnitReclaim',
		},
		actions = { 'spawnUnitReclaimTarget', 'messageWaveUnitReclaim' },
	},

	orderUnitIncomeReclaimer = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'orderUnitIncomeReclaimer',
		},
		actions = { 'orderUnitIncomeReclaimerReclaim' },
	},

	waveMetalAndEnergyPerSecond = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalAndEnergyPerSecond',
		},
		actions = { 'addMetalAndEnergyPerSecond', 'messageWaveMetalAndEnergyPerSecond'},
	},

	waveMetalAndEnergyPerSecondRemove = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalAndEnergyPerSecondRemove',
		},
		actions = { 'removeMetalAndEnergyPerSecond', 'messageWaveMetalAndEnergyPerSecondRemove'},
	},

	waveMetalAndEnergyPerSecond2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'waveMetalAndEnergyPerSecond2',
		},
		actions = { 'addMetalAndEnergyPerSecond', 'messageWaveMetalAndEnergyPerSecond'},
	},

	-- ── ResourceStored ────────────────────────────────────────────────────────

	enoughMetalStored = {
		type = conditionTypes.ResourceStored,
		parameters = {
			teamName = 'player',
			resource = 'metal',
		},
		atLeast = 1500,
		actions = { 'messageMetalStored' },
	},

	enoughEnergyStored = {
		type = conditionTypes.ResourceStored,
		parameters = {
			teamName = 'player',
			resource = 'energy',
		},
		atLeast = 3000,
		actions = { 'messageEnergyStored' },
	},

	-- A metric measures one value, so "metal AND energy" is two conditions
	-- chained by a prerequisite rather than one condition with two thresholds.
	enoughMetalForBoth = {
		type = conditionTypes.ResourceStored,
		parameters = {
			teamName = 'player',
			resource = 'metal',
		},
		atLeast = 1800,
		actions = { 'messageMetalForBoth' },
	},

	bothResourcesStored = {
		type = conditionTypes.ResourceStored,
		parameters = {
			teamName = 'player',
			resource = 'energy',
		},
		atLeast = 3500,
		settings = {
			prerequisites = { 'enoughMetalForBoth' },
		},
		actions = { 'messageBothStored' },
	},

	-- ── ResourceIncome ────────────────────────────────────────────────────────

	metalIncomeReached = {
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
		},
		atLeast = 5,
		actions = { 'messageMetalIncome' },
	},

	energyIncomeReached = {
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'energy',
		},
		atLeast = 500,
		actions = { 'messageEnergyIncome' },
	},

	-- ── ResourceIncome (sources) ──────────────────────────────────────────────

	extractorMetalIncomeReached = {
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
			sources = { 'extractor' },
		},
		atLeast = 1,
		actions = { 'messageExtractorMetalIncome' },
	},

	productionEnergyIncomeReached = {
		-- Triggered once armfus (second 20) is generating production energy income.
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'energy',
			sources = { 'production' },
		},
		atLeast = 200,
		actions = { 'messageProductionEnergyIncome' },
	},

	productionMetalIncomeReached = {
		-- Triggered once armmmkr (second 24) is producing metal from energy.
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
			sources = { 'production' },
		},
		atLeast = 0.5,
		actions = { 'messageProductionMetalIncome' },
	},

	multipleSourcesMetalIncomeReached = {
		-- Combined extractor + production metal income.
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
			sources = { 'extractor', 'production' },
		},
		atLeast = 2,
		actions = { 'messageMultipleSourcesMetalIncome' },
	},

	reclaimMetalIncomeReached = {
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
			sources = { 'reclaim' },
		},
		atLeast = 0.1,
		actions = { 'messageFeatureReclaimMetalIncome' },
	},

	unitReclaimMetalIncomeReached = {
		type = conditionTypes.ResourceIncome,
		parameters = {
			teamName = 'player',
			resource = 'metal',
			sources = { 'reclaim' },
		},
		atLeast = 70,
		actions = { 'messageUnitReclaimMetalIncome' },
	},

	-- ── ResourcePull ──────────────────────────────────────────────────────────

	metalPullReached = {
		type = conditionTypes.ResourcePull,
		parameters = {
			teamName = 'player',
			resource = 'metal',
		},
		atLeast = 1,
		actions = { 'messageMetalPull' },
	},

	energyPullReached = {
		type = conditionTypes.ResourcePull,
		parameters = {
			teamName = 'player',
			resource = 'energy',
		},
		atLeast = 100,
		actions = { 'messageEnergyPull' },
	},
}

local actions = {

	-- ── Countdowns ────────────────────────────────────────────────────────────

	waveMetalAndEnergyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalAndEnergy', seconds = 4, displayed = false },
	},

	waveMetalAndEnergyRemoveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalAndEnergyRemove', seconds = 6, displayed = false },
	},

	waveMetalOnlyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalOnly', seconds = 8, displayed = false },
	},

	waveMetalOnlyRemoveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalOnlyRemove', seconds = 10, displayed = false },
	},

	waveEnergyOnlyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveEnergyOnly', seconds = 12, displayed = false },
	},

	waveEnergyOnlyRemoveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveEnergyOnlyRemove', seconds = 14, displayed = false },
	},

	waveMexCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMex', seconds = 16, displayed = false },
	},

	waveFusionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveFusion', seconds = 20, displayed = false },
	},

	waveMetalMakerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalMaker', seconds = 24, displayed = false },
	},

	waveNukeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveNuke', seconds = 30, displayed = false },
	},

	waveReclaimCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveReclaim', seconds = 32, displayed = false },
	},

	orderIncomeReclaimerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderIncomeReclaimer', seconds = 33, displayed = false },
	},

	waveUnitReclaimCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveUnitReclaim', seconds = 36, displayed = false },
	},

	orderUnitIncomeReclaimerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'orderUnitIncomeReclaimer', seconds = 37, displayed = false },
	},

	waveMetalAndEnergyPerSecondCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalAndEnergyPerSecond', seconds = 40, displayed = false },
	},

	waveMetalAndEnergyPerSecondRemoveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalAndEnergyPerSecondRemove', seconds = 47, displayed = false },
	},

	waveMetalAndEnergyPerSecond2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'waveMetalAndEnergyPerSecond2', seconds = 53, displayed = false },
	},

	-- ── Setup ─────────────────────────────────────────────────────────────────

	spawnMetalStorage = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armmstor', position = { x = 1900, z = 1800 }, teamName = 'player' },
			},
		},
	},

	spawnEnergyStorage = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armestor', position = { x = 1900, z = 1900 }, teamName = 'player' },
			},
		},
	},

	spawnMex = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armmex', position = { x = 2220, z = 2210 }, teamName = 'player' },
			},
		},
	},

	spawnFusion = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armfus', position = { x = 1800, z = 1900 }, teamName = 'player' },
			},
		},
	},

	spawnMetalMaker = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armmmkr', position = { x = 1800, z = 2000 }, teamName = 'player' },
			},
		},
	},

	spawnNuke = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corsilo', position = { x = 2000, z = 2110 }, teamName = 'player' },
			},
		},
	},

	createWreckToReclaimIncome = {
		type = actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = {
				{ featureDefName = 'armllt_dead', position = { x = 2100, z = 2000 }, orientation = 's' },
			},
		},
	},

	spawnIncomeReclaimer = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armrectr', position = { x = 2100, z = 2100 }, teamName = 'player', unitName = 'incomeReclaimer' },
			},
		},
	},

	spawnUnitReclaimTarget = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armllt', position = { x = 2200, z = 2100 }, teamName = 'player', unitName = 'unitReclaimTarget' },
			},
		},
	},

	orderIncomeReclaimerReclaim = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'incomeReclaimer',
			orders = {
				{ CMD.RECLAIM, { 2100, 0, 2000, 80 } },
			},
		},
	},

	orderUnitIncomeReclaimerReclaim = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'incomeReclaimer',
			orders = {
				{ CMD.RECLAIM, { unitName = 'unitReclaimTarget' } },
			},
		},
	},

	-- ── AddResources (metal + energy together) ────────────────────────────────

	addMetalAndEnergy = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			metal = 500,
			energy = 1000,
		},
	},

	-- ── AddResources (metal only) ─────────────────────────────────────────────

	addMetalOnly = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			metal = 250,
		},
	},

	-- ── AddResources (energy only) ────────────────────────────────────────────

	addEnergyOnly = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			energy = 500,
		},
	},

	-- ── AddResources (Remove) (metal + energy together) ────────────────────────────────

	removeMetalAndEnergy = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			metal = -500,
			energy = -1000,
		},
	},

	-- ── AddResources (Remove) (metal only) ─────────────────────────────────────────────

	removeMetalOnly = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			metal = -250,
		},
	},

	-- ── AddResources (Remove) (energy only) ────────────────────────────────────────────

	removeEnergyOnly = {
		type = actionTypes.AddResources,
		parameters = {
			teamName = 'player',
			energy = -500,
		},
	},

	-- ── AddResources (Per Second) (metal + energy together) ────────────────────────────────

	addMetalAndEnergyPerSecond = {
		type = actionTypes.AddResourcesPerSecond,
		parameters = {
			teamName = 'player',
			metal = 50,
			energy = 2000,
		},
	},

	-- ── AddResources (Remove) (Per Second) (metal + energy together) ────────────────────────────────

	removeMetalAndEnergyPerSecond = {
		type = actionTypes.AddResourcesPerSecond,
		parameters = {
			teamName = 'player',
			metal = -75,
			energy = -2500,
		},
	},

	-- ── Wave messages ─────────────────────────────────────────────────────────

	messageWaveMex = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Arm Metal Extractor (armmex).",
		},
	},

	messageWaveFusion = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Arm Fusion Reactor (armfus).",
		},
	},

	messageWaveMetalMaker = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Arm Advanced Metal Maker (armmmkr).",
		},
	},

	messageWaveNuke = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Core Silo (corsilo).",
		},
	},

	messageWaveReclaim = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Arm LLT wreck and reclaimer.",
		},
	},

	messageWaveUnitReclaim = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Spawning Arm LLT unit and reclaimer.",
		},
	},

	messageWaveMetalAndEnergy = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Adding 500 metal and 1000 energy.",
		},
	},

	messageWaveMetalOnly = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Adding 250 metal.",
		},
	},

	messageWaveEnergyOnly = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Adding 500 energy.",
		},
	},

	messageWaveMetalAndEnergyRemove = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Removing 500 metal and 1000 energy.",
		},
	},

	messageWaveMetalOnlyRemove = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Removing 250 metal.",
		},
	},

	messageWaveEnergyOnlyRemove = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Removing 500 energy.",
		},
	},

	messageWaveMetalAndEnergyPerSecond = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Adding 50 metal and 2000 energy per second.",
		},
	},

	messageWaveMetalAndEnergyPerSecondRemove = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] Removing 75 metal and 2500 energy per second.",
		},
	},

	-- ── ResourceStored messages ───────────────────────────────────────────────

	messageMetalStored = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] has >= 1500 metal stored.",
		},
	},

	messageEnergyStored = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] has >= 3000 energy stored.",
		},
	},

	messageMetalForBoth = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] has >= 1800 metal (half of the combined check).",
		},
	},

	messageBothStored = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] has >= 1800 metal AND >= 3500 energy stored.",
		},
	},

	-- ── ResourceIncome messages ───────────────────────────────────────────────

	messageMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] metal income >= 5 m/s.",
		},
	},

	messageEnergyIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] energy income >= 500 e/s.",
		},
	},

	-- ── ResourceIncome (sources) messages ────────────────────────────────────

	messageExtractorMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] extractor metal income >= 1 m/s.",
		},
	},

	messageProductionEnergyIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] production energy income >= 200 e/s.",
		},
	},

	messageProductionMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] production metal income >= 0.5 m/s.",
		},
	},

	messageMultipleSourcesMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] extractor+production metal income >= 2 m/s.",
		},
	},

	messageFeatureReclaimMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] feature reclaim metal income >= 0.1 m/s.",
		},
	},

	messageUnitReclaimMetalIncome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] unit reclaim metal income >= 70 m/s.",
		},
	},

	-- ── ResourcePull messages ─────────────────────────────────────────────────

	messageMetalPull = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] metal pull >= 1 m/s.",
		},
	},

	messageEnergyPull = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "[Resource Test] energy pull >= 100 e/s.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

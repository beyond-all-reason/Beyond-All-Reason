---
--- Stages and objectives test mission.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local initialStage = 'gate'
local stages = {
	gate       = { objectives = { 'quick', 'slow', 'bonus' } },
	observer   = { objectives = { 'route' } },
	decoy      = { objectives = {} },
	failure    = { objectives = { 'doomed' } },
	cancel     = { objectives = { 'flaky', 'partner' } },
	activation = { objectives = { 'lingering' } },
	final      = { objectives = { 'future' } },
}

local objectives = {

	-- Stage gate: quick and slow share a nextStage
	quick = {
		textKey = 'gate_quick',
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'quick' },
		nextStage = 'observer',
		onActivated = 'quickActivated',
	},
	slow = {
		textKey = 'gate_slow',
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'slow' },
		nextStage = 'observer',
	},
	bonus = {
		textKey = 'gate_bonus',
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'bonus' },
	},

	-- Stage observer: route's nextStage is the decoy, but its onCompleted trigger
	-- changes to failure first, so the gate stands down.
	route = {
		textKey = 'observer_route',
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'route' },
		nextStage = 'decoy',
		onCompleted = 'routeCompleted',
	},

	-- Stage failure: failed by action, and the failure counts for the gate.
	doomed = {
		textKey = 'failure_doomed',
		nextStage = 'cancel',
		onFailed = 'doomedFailed',
	},

	-- Stage cancel: partner completes on its own; flaky is canceled, which holds
	-- the gate, then completed by action, which clears the cancel and advances.
	flaky = {
		textKey = 'cancel_flaky',
		nextStage = 'activation',
		onCanceled = 'flakyCanceled',
	},
	partner = {
		textKey = 'cancel_partner',
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'partner' },
		nextStage = 'activation',
	},

	-- Stage activation: listed here, so entry activates it and exit cancels it.
	lingering = {
		textKey = 'activation_lingering',
		onCanceled = 'lingeringCanceled',
	},

	-- Listed in no stage and hidden: it counts spawned probes while inactive and
	-- evaluates only once activated. Its onCompleted trigger moves on.
	count = {
		textKey = 'activation_count',
		hidden = true,
		type = conditionTypes.UnitsOwned,
		parameters = { unitName = 'probe', teamName = 'player' },
		atLeast = 3,
		onActivated = 'countActivated',
		onProgress = 'countProgressed',
		onCompleted = 'countCompleted',
	},

	-- Listed only in the final stage: activating it from another stage is denied.
	future = {
		textKey = 'final_future',
		onCompleted = 'futureCompleted',
	},
}

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'quickCountdown',
			'slowCountdown',
			'bonusCountdown',
			'routeCountdown',
			'partnerCountdown',
			'failDoomedCountdown',
			'cancelFlakyCountdown',
			'completeFlakyCountdown',
			'probeLingeringCountdown',
			'spawnFirstProbeCountdown',
			'probeBeforeActivationCountdown',
			'activateCountCountdown',
			'spawnSecondProbeCountdown',
			'spawnThirdProbeCountdown',
			'probeAfterEntryCountdown',
			'completeFutureCountdown',
		},
	},

	-- Stage gate.
	quickActivated = {
		type = conditionTypes.Event,
		actions = { 'reportQuickActivated' },
	},

	-- Stage observer: route completes at 7 s.
	routeCompleted = {
		type = conditionTypes.Event,
		actions = { 'changeToFailure' },
	},

	-- Stage failure.
	failDoomed = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'failure' } },
		parameters = { countdownID = 'failDoomed' },
		actions = { 'failDoomed' },
	},
	doomedFailed = {
		type = conditionTypes.Event,
		actions = { 'reportDoomedFailed' },
	},

	-- Stage cancel: partner completes at 12 s.
	cancelFlaky = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'cancel' } },
		parameters = { countdownID = 'cancelFlaky' },
		actions = { 'cancelFlaky' },
	},
	flakyCanceled = {
		type = conditionTypes.Event,
		actions = { 'reportFlakyCanceled' },
	},
	completeFlaky = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'cancel' } },
		parameters = { countdownID = 'completeFlaky' },
		actions = { 'completeFlaky' },
	},

	-- Stage activation.
	probeLingering = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'probeLingering' },
		actions = { 'probeLingering' },
	},
	spawnFirstProbe = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'spawnFirstProbe' },
		actions = { 'spawnOneProbe' },
	},
	probeBeforeActivation = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'probeBeforeActivation' },
		actions = { 'probeCount', 'activateFuture' },
	},
	activateCount = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'activateCount' },
		actions = { 'activateCount', 'showCount' },
	},
	countActivated = {
		type = conditionTypes.Event,
		actions = { 'reportCountActivated' },
	},
	spawnSecondProbe = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'spawnSecondProbe' },
		actions = { 'spawnOneProbe' },
	},
	countProgressed = {
		type = conditionTypes.Event,
		actions = { 'reportCountProgressed' },
	},
	spawnThirdProbe = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'activation' } },
		parameters = { countdownID = 'spawnThirdProbe' },
		actions = { 'spawnOneProbe' },
	},
	countCompleted = {
		type = conditionTypes.Event,
		actions = { 'changeToFinal' },
	},
	lingeringCanceled = {
		type = conditionTypes.Event,
		actions = { 'reportLingeringCanceled' },
	},

	-- Stage final.
	probeAfterEntry = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'final' } },
		parameters = { countdownID = 'probeAfterEntry' },
		actions = { 'probeFuture', 'probeLingering' },
	},
	completeFuture = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'final' } },
		parameters = { countdownID = 'completeFuture' },
		actions = { 'completeFuture' },
	},
	futureCompleted = {
		type = conditionTypes.Event,
		actions = { 'reportComplete', 'victory' },
	},
}

local actions = {

	quickCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'quick', seconds = 2, displayed = false },
	},
	slowCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'slow', seconds = 5, displayed = false },
	},
	bonusCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'bonus', seconds = 3, displayed = false },
	},
	routeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'route', seconds = 7, displayed = false },
	},
	partnerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'partner', seconds = 12, displayed = false },
	},
	failDoomedCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'failDoomed', seconds = 9, displayed = false },
	},
	cancelFlakyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'cancelFlaky', seconds = 11, displayed = false },
	},
	completeFlakyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'completeFlaky', seconds = 14, displayed = false },
	},
	probeLingeringCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'probeLingering', seconds = 15, displayed = false },
	},
	spawnFirstProbeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnFirstProbe', seconds = 16, displayed = false },
	},
	probeBeforeActivationCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'probeBeforeActivation', seconds = 17, displayed = false },
	},
	activateCountCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'activateCount', seconds = 18, displayed = false },
	},
	spawnSecondProbeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnSecondProbe', seconds = 19, displayed = false },
	},
	spawnThirdProbeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnThirdProbe', seconds = 20, displayed = false },
	},
	probeAfterEntryCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'probeAfterEntry', seconds = 21, displayed = false },
	},
	completeFutureCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'completeFuture', seconds = 22, displayed = false },
	},

	changeToFailure = {
		type = actionTypes.ChangeStage,
		parameters = { stageID = 'failure' },
	},
	changeToFinal = {
		type = actionTypes.ChangeStage,
		parameters = { stageID = 'final' },
	},

	failDoomed = {
		type = actionTypes.FailObjective,
		parameters = { objectiveID = 'doomed' },
	},
	cancelFlaky = {
		type = actionTypes.CancelObjective,
		parameters = { objectiveID = 'flaky' },
	},
	completeFlaky = {
		type = actionTypes.CompleteObjective,
		parameters = { objectiveID = 'flaky' },
	},
	completeFuture = {
		type = actionTypes.CompleteObjective,
		parameters = { objectiveID = 'future' },
	},
	activateCount = {
		type = actionTypes.ActivateObjective,
		parameters = { objectiveID = 'count' },
	},
	showCount = {
		type = actionTypes.ShowObjective,
		parameters = { objectiveID = 'count' },
	},
	activateFuture = {
		type = actionTypes.ActivateObjective,
		parameters = { objectiveID = 'future' },
	},

	-- Probes: they print the objective and change nothing it does not already have.
	probeLingering = {
		type = actionTypes.ShowObjective,
		parameters = { objectiveID = 'lingering' },
	},
	probeFuture = {
		type = actionTypes.ShowObjective,
		parameters = { objectiveID = 'future' },
	},
	probeCount = {
		type = actionTypes.HideObjective,
		parameters = { objectiveID = 'count' },
	},

	spawnOneProbe = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corak', position = { x = 1800, z = 1800 }, teamName = 'player', unitName = 'probe', quantity = 1 },
			},
		},
	},

	reportQuickActivated = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: quick activated' },
	},
	reportDoomedFailed = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: doomed failed' },
	},
	reportFlakyCanceled = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: flaky canceled' },
	},
	reportLingeringCanceled = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: lingering canceled on exit' },
	},
	reportCountActivated = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: count activated' },
	},
	reportCountProgressed = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: count progressed' },
	},
	reportComplete = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = 'MissionTest: complete' },
	},
	victory = {
		type = actionTypes.Victory,
		parameters = { allianceNames = { 'players' } },
	},
}

return {
	InitialStage = initialStage,
	Stages = stages,
	Objectives = objectives,
	Triggers = triggers,
	Actions = actions,
}

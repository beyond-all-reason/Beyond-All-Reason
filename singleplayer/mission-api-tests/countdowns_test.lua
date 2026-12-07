---
--- Test mission demonstrating the countdown actions and triggers.
---
--- Countdowns tick down once per second, and a new countdown is held through
--- its first tick, so a countdown added at 1s takes its first tick at 3s.
--- SetTime restarts a countdown, so it is held through its next tick again.
--- A countdown added with displayed = false skips the hold and ticks relative
--- to its creation frame instead, so its duration is exact.
---
--- Expected timeline:
---    1s: 'alpha' (5s), 'doomed' (20s), 'held' (10s), 'adjusted' (30s) and 'hidden' (3s, displayed = false) are added
---    3s: 'held' is paused, at 9 seconds remaining
---    4s: 'doomed' is cancelled; its CountdownFinished message must never appear
---    4s: 'adjusted' is set to 10 seconds (held again through the 5s tick)
---    4s: message: hidden finished (added at 1s without display hold, so exactly 3s later)
---    5s: message: alpha reached 2 seconds remaining
---    6s: 'held' is unpaused; 'adjusted' gets 5 seconds added (14 remaining)
---    7s: objective 'surviveAlpha' completes ('alpha' finished)
---    7s: message: held reached 8 seconds remaining
---    8s: 'adjusted' has 9 seconds removed (3 remaining)
---   10s: message: adjusted reached 1 second remaining
---   11s: message: adjusted finished (its 30s end here only if all three adjustments applied)
---   15s: message: held finished (3 seconds later than it would have without the pause)
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local objectives = {

	surviveAlpha = {
		textKey = 'survive_alpha_countdown',
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'alpha',
		},
	},
}

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'addCountdownsCountdown', 'pauseHeldCountdown', 'cancelDoomedCountdown', 'unpauseHeldCountdown',
			'setAdjustedCountdown', 'addAdjustedTimeCountdown', 'removeAdjustedTimeCountdown',
		},
	},

	addCountdowns = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'addCountdowns',
		},
		actions = { 'addAlpha', 'addDoomed', 'addHeld', 'addAdjusted', 'addHidden' },
	},

	pauseHeld = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'pauseHeld',
		},
		actions = { 'pauseHeld' },
	},

	cancelDoomed = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'cancelDoomed',
		},
		actions = { 'cancelDoomed' },
	},

	unpauseHeld = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'unpauseHeld',
		},
		actions = { 'unpauseHeld' },
	},

	setAdjusted = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setAdjusted',
		},
		actions = { 'setAdjusted' },
	},

	addAdjustedTime = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'addAdjustedTime',
		},
		actions = { 'addAdjustedTime' },
	},

	removeAdjustedTime = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeAdjustedTime',
		},
		actions = { 'removeAdjustedTime' },
	},

	alphaReached = {
		type = conditionTypes.CountdownReached,
		parameters = {
			countdownID = 'alpha',
			timeRemaining = 2,
		},
		actions = { 'messageAlphaReached' },
	},

	heldReached = {
		type = conditionTypes.CountdownReached,
		parameters = {
			countdownID = 'held',
			timeRemaining = 8,
		},
		actions = { 'messageHeldReached' },
	},

	heldFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'held',
		},
		actions = { 'messageHeldFinished' },
	},

	doomedFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'doomed',
		},
		actions = { 'messageDoomedFinished' },
	},

	adjustedReached = {
		type = conditionTypes.CountdownReached,
		parameters = {
			countdownID = 'adjusted',
			timeRemaining = 1,
		},
		actions = { 'messageAdjustedReached' },
	},

	adjustedFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'adjusted',
		},
		actions = { 'messageAdjustedFinished' },
	},

	hiddenFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'hidden',
		},
		actions = { 'messageHiddenFinished' },
	},
}

local actions = {

	addCountdownsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'addCountdowns', seconds = 1, displayed = false },
	},

	pauseHeldCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'pauseHeld', seconds = 3, displayed = false },
	},

	cancelDoomedCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'cancelDoomed', seconds = 4, displayed = false },
	},

	unpauseHeldCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'unpauseHeld', seconds = 6, displayed = false },
	},

	setAdjustedCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setAdjusted', seconds = 4, displayed = false },
	},

	addAdjustedTimeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'addAdjustedTime', seconds = 6, displayed = false },
	},

	removeAdjustedTimeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeAdjustedTime', seconds = 8, displayed = false },
	},

	addAlpha = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'alpha',
			seconds = 5,
		},
	},

	addDoomed = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'doomed',
			seconds = 20,
		},
	},

	addHeld = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'held',
			seconds = 10,
		},
	},

	addAdjusted = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'adjusted',
			seconds = 30,
		},
	},

	addHidden = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'hidden',
			seconds = 3,
			displayed = false,
		},
	},

	pauseHeld = {
		type = actionTypes.PauseCountdown,
		parameters = {
			countdownID = 'held',
		},
	},

	cancelDoomed = {
		type = actionTypes.CancelCountdown,
		parameters = {
			countdownID = 'doomed',
		},
	},

	unpauseHeld = {
		type = actionTypes.UnpauseCountdown,
		parameters = {
			countdownID = 'held',
		},
	},

	setAdjusted = {
		type = actionTypes.SetTime,
		parameters = {
			countdownID = 'adjusted',
			seconds = 10,
		},
	},

	addAdjustedTime = {
		type = actionTypes.AddTime,
		parameters = {
			countdownID = 'adjusted',
			seconds = 5,
		},
	},

	removeAdjustedTime = {
		type = actionTypes.RemoveTime,
		parameters = {
			countdownID = 'adjusted',
			seconds = 9,
		},
	},

	messageAlphaReached = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] alpha reached 2 seconds remaining (expected at 5s)',
		},
	},

	messageHeldReached = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] held reached 8 seconds remaining (expected at 7s)',
		},
	},

	messageHeldFinished = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] held finished (expected at 15s)',
		},
	},

	messageDoomedFinished = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] THIS MUST NEVER APPEAR - doomed was cancelled',
		},
	},

	messageAdjustedReached = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] adjusted reached 1 second remaining (expected at 10s)',
		},
	},

	messageAdjustedFinished = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] adjusted finished (expected at 11s: set to 10 at 4s, +5 at 6s, -9 at 8s)',
		},
	},

	messageHiddenFinished = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = '[Countdowns test] hidden finished (expected at exactly 4s: not displayed, no hold)',
		},
	},
}

return {
	Objectives = objectives,
	Triggers = triggers,
	Actions = actions,
}

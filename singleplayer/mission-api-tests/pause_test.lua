---
--- Pause and Unpause actions test mission.
---
--- The mission pauses the game twice. While paused, the pause screen must stay
--- hidden and pressing the pause key must not unpause for more than a moment.
--- Ordering the scout ends each scripted pause (orders still arrive while paused).
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnScoutCountdown', 'firstPauseCountdown', 'secondPauseCountdown' },
	},

	spawnScout = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnScout',
		},
		actions = { 'spawnScout', 'messageIntro' },
	},

	firstPause = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'firstPause',
		},
		actions = { 'pause', 'messagePaused' },
	},

	-- Fires while paused: commands are relayed and processed between frames.
	scoutOrdered = {
		type = conditionTypes.UnitOrdered,
		settings = {
			repeating = true,
			maxRepeats = 10,
		},
		parameters = {
			command = CMD.ANY,
			includeUnit = { unitName = 'scout' },
		},
		actions = { 'unpause', 'messageUnpaused' },
	},

	secondPause = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'secondPause',
		},
		actions = { 'pause', 'messagePausedAgain' },
	},
}

local actions = {

	spawnScoutCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnScout', seconds = 1, displayed = false },
	},

	firstPauseCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'firstPause', seconds = 5, displayed = false },
	},

	secondPauseCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'secondPause', seconds = 10, displayed = false },
	},

	spawnScout = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armflea', position = { x = 1800, z = 1600 }, teamName = 'player', unitName = 'scout' },
			},
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Pause test: the mission pauses at 5 s and again at 10 s. Order the flea to unpause.",
		},
	},

	pause = {
		type = actionTypes.Pause,
	},

	unpause = {
		type = actionTypes.Unpause,
	},

	messagePaused = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Paused by the mission: no pause screen, and your pause key must not unpause it. Order the flea to continue.",
		},
	},

	messagePausedAgain = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Paused by the mission again. Order the flea to continue.",
		},
	},

	messageUnpaused = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Unpaused by the mission.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

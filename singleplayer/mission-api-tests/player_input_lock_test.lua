---
--- LockPlayerInput and UnlockPlayerInput actions test mission.
---
--- Locks input from 3 s to 20 s. Only Esc and the menu buttons should work in between.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'introCountdown', 'lockCountdown', 'unlockCountdown' },
	},

	intro = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'intro',
		},
		actions = { 'messageIntro' },
	},

	lock = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'lock',
		},
		actions = { 'lock', 'messageLocked' },
	},

	unlock = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'unlock',
		},
		actions = { 'unlock', 'messageUnlocked' },
	},
}

local actions = {

	introCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'intro', seconds = 1, displayed = false },
	},

	lockCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'lock', seconds = 3, displayed = false },
	},

	unlockCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'unlock', seconds = 20, displayed = false },
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Input lock test: at 3 s the mission locks you out until 20 s. Only Esc and the menu buttons should work.",
		},
	},

	lock = {
		type = actionTypes.LockPlayerInput,
		parameters = {},
	},

	messageLocked = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Locked: try keys, the wheel, edge scrolling and clicking units. Esc opens the quit dialog.",
		},
	},

	unlock = {
		type = actionTypes.UnlockPlayerInput,
		parameters = {},
	},

	messageUnlocked = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Unlocked: the interface and the controls are back.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

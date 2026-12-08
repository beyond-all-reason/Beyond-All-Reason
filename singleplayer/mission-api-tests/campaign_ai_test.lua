---
--- Campaign AI actions test mission.
---
--- Needs a start script that puts the campaign AI on the enemy team:
--- tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
---
--- Expected timeline, watching the enemy team:
---   start  the AI is passive: its commander and construction bot stand still
---   20 s   the AI plays normally, but builds no solar collectors or wind turbines
---   50 s   it may build solar collectors and wind turbines again
---   70 s   the three grunts walk east across the base and stay there
---   100 s  the grunts are the AI's again and leave
---   115 s  the AI is inactive: its units finish their orders and get no new ones
---   130 s  the AI is active again
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'introCountdown', 'wakeUpCountdown', 'allowEnergyCountdown', 'takeGuardsCountdown',
			'returnGuardsCountdown', 'deactivateCountdown', 'activateCountdown',
		},
	},

	-- Fires while the loadout spawns, before the engine has created the AI.
	constructorSpawned = {
		type = conditionTypes.UnitExists,
		parameters = {
			includeUnit = { unitDefName = 'corck', teamName = 'enemy' },
		},
		actions = { 'setPassive' },
	},

	intro = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'intro',
		},
		actions = { 'messageIntro' },
	},

	wakeUp = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'wakeUp',
		},
		actions = { 'disableSolar', 'disableWind', 'setNormal', 'messageWakeUp' },
	},

	allowEnergy = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'allowEnergy',
		},
		actions = { 'enableSolar', 'enableWind', 'messageAllowEnergy' },
	},

	takeGuards = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'takeGuards',
		},
		actions = { 'disableGuardsControl', 'moveGuards', 'messageTakeGuards' },
	},

	returnGuards = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'returnGuards',
		},
		actions = { 'enableGuardsControl', 'messageReturnGuards' },
	},

	deactivate = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'deactivate',
		},
		actions = { 'deactivateAI', 'messageDeactivate' },
	},

	activate = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'activate',
		},
		actions = { 'activateAI', 'messageActivate' },
	},
}

local actions = {

	introCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'intro', seconds = 1, displayed = false },
	},

	wakeUpCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'wakeUp', seconds = 20, displayed = false },
	},

	allowEnergyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'allowEnergy', seconds = 50, displayed = false },
	},

	takeGuardsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'takeGuards', seconds = 70, displayed = false },
	},

	returnGuardsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'returnGuards', seconds = 100, displayed = false },
	},

	deactivateCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'deactivate', seconds = 115, displayed = false },
	},

	activateCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'activate', seconds = 130, displayed = false },
	},

	setPassive = {
		type = actionTypes.SetAiState,
		parameters = {
			state = 'PASSIVE',
			teamName = 'enemy',
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Campaign AI test: the enemy AI was set passive before the game started and stands still until 20 s.",
		},
	},

	disableSolar = {
		type = actionTypes.DisableUnitDef,
		parameters = {
			unitDefName = 'corsolar',
			teamName = 'enemy',
		},
	},

	disableWind = {
		type = actionTypes.DisableUnitDef,
		parameters = {
			unitDefName = 'corwin',
			teamName = 'enemy',
		},
	},

	setNormal = {
		type = actionTypes.SetAiState,
		parameters = {
			state = 'NORMAL',
			teamName = 'enemy',
		},
	},

	messageWakeUp = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The AI plays normally now, without solar collectors or wind turbines.",
		},
	},

	enableSolar = {
		type = actionTypes.EnableUnitDef,
		parameters = {
			unitDefName = 'corsolar',
			teamName = 'enemy',
		},
	},

	enableWind = {
		type = actionTypes.EnableUnitDef,
		parameters = {
			unitDefName = 'corwin',
			teamName = 'enemy',
		},
	},

	messageAllowEnergy = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The AI may build solar collectors and wind turbines again.",
		},
	},

	disableGuardsControl = {
		type = actionTypes.DisableUnitsControl,
		parameters = {
			unitName = 'guards',
			teamName = 'enemy',
		},
	},

	moveGuards = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'guards',
			orders = {
				{ CMD.MOVE, { 5000, 0, 1400 } },
			},
		},
	},

	messageTakeGuards = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The mission took the three grunts from the AI and sent them east across the base, where they stay.",
		},
	},

	enableGuardsControl = {
		type = actionTypes.EnableUnitsControl,
		parameters = {
			unitName = 'guards',
			teamName = 'enemy',
		},
	},

	messageReturnGuards = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The grunts are the AI's again.",
		},
	},

	deactivateAI = {
		type = actionTypes.DeactivateAI,
		parameters = {
			teamName = 'enemy',
		},
	},

	messageDeactivate = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The AI is inactive: its units get no new orders.",
		},
	},

	activateAI = {
		type = actionTypes.ActivateAI,
		parameters = {
			teamName = 'enemy',
		},
	},

	messageActivate = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The AI is active again.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corck', position = { x = 4500, z = 1700 }, teamName = 'enemy' },
	{ unitDefName = 'corak', position = { x = 4300, z = 1600 }, teamName = 'enemy', unitName = 'guards' },
	{ unitDefName = 'corak', position = { x = 4300, z = 1650 }, teamName = 'enemy', unitName = 'guards' },
	{ unitDefName = 'corak', position = { x = 4300, z = 1700 }, teamName = 'enemy', unitName = 'guards' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

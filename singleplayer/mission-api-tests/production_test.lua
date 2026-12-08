---
--- Campaign AI production test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/production_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL3Byb2R1Y3Rpb25fdGVzdC5sdWEifQ==
---
--- Expected timeline, watching the enemy bot lab:
---   start  the lab builds the AI's own fighters
---   60 s   production is disabled: the lab builds no more fighters for the AI, only construction
---          and resurrection bots
---   75 s   a squad of two thugs is defined, and the lab builds those two all the same
---   150 s  production is enabled again: the lab builds the AI's own fighters again
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'disableProductionCountdown', 'defineReservesCountdown', 'enableProductionCountdown' },
	},

	disableProduction = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'disableProduction',
		},
		actions = { 'disableProduction', 'messageDisableProduction' },
	},

	defineReserves = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'defineReserves',
		},
		actions = { 'defineReserves' },
	},

	reservesAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'reserves',
		},
		actions = { 'messageReservesAssembled' },
	},

	enableProduction = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'enableProduction',
		},
		actions = { 'enableProduction', 'messageEnableProduction' },
	},
}

local actions = {

	disableProductionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'disableProduction', seconds = 60, displayed = false },
	},

	defineReservesCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'defineReserves', seconds = 75, displayed = false },
	},

	enableProductionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'enableProduction', seconds = 150, displayed = false },
	},

	disableProduction = {
		type = actionTypes.DisableProduction,
		parameters = {
			unitName = 'enemyLab',
			teamName = 'enemy',
		},
	},

	messageDisableProduction = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Production test: the enemy lab stops building fighters for the AI's own army.",
		},
	},

	defineReserves = {
		type = actionTypes.DefineSquad,
		parameters = {
			squadName = 'reserves',
			teamName = 'enemy',
			position = { x = 5000, z = 1500 },
			gatherRange = 700,
			composition = { corthud = 2 },
		},
	},

	messageReservesAssembled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Production test: the lab built the squad's two thugs all the same.",
		},
	},

	enableProduction = {
		type = actionTypes.EnableProduction,
		parameters = {
			unitName = 'enemyLab',
			teamName = 'enemy',
		},
	},

	messageEnableProduction = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Production test: the enemy lab builds fighters for the AI's own army again.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corlab', unitName = 'enemyLab', position = { x = 4800, z = 1650 }, teamName = 'enemy' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

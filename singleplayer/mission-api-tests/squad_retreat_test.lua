---
--- Campaign AI squad retreat test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/squad_retreat_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL3NxdWFkX3JldHJlYXRfdGVzdC5sdWEifQ==
---
--- Expected timeline, watching the enemy team:
---   5 s   the enemy bot lab starts on three grunts for the raiders
---   later the raiders assemble east of the lab, then walk south, off the enemy plateau
---   40 s after they assembled, the raiders are ordered to retreat and walk back to the enemy base together
---   later a message says the raiders have retreated, and they walk south again
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'defineRaidersCountdown' },
	},

	defineRaiders = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'defineRaiders',
		},
		actions = { 'defineRaiders' },
	},

	raidersAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'raiders',
		},
		actions = { 'defendSouth', 'messageDefend', 'startRetreatCountdown' },
	},

	retreatCountdownFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'retreatCountdown',
		},
		actions = { 'retreatRaiders', 'messageRetreat' },
	},

	raidersRetreated = {
		type = conditionTypes.SquadRetreated,
		parameters = {
			squadName = 'raiders',
		},
		actions = { 'messageRetreated', 'defendSouth' },
	},
}

local actions = {

	defineRaidersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'defineRaiders', seconds = 5, displayed = false },
	},

	defineRaiders = {
		type = actionTypes.DefineSquad,
		parameters = {
			squadName = 'raiders',
			teamName = 'enemy',
			position = { x = 5000, z = 1500 },
			gatherRange = 700,
			composition = { corak = 3 },
		},
	},

	defendSouth = {
		type = actionTypes.SetSquadTask,
		parameters = {
			squadName = 'raiders',
			task = 'DEFEND',
			position = { x = 4100, z = 2900 },
		},
	},

	messageDefend = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad retreat test: the raiders go to defend a position south of the plateau.",
		},
	},

	startRetreatCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'retreatCountdown',
			seconds = 40,
		},
	},

	retreatRaiders = {
		type = actionTypes.RetreatSquad,
		parameters = {
			squadName = 'raiders',
		},
	},

	messageRetreat = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad retreat test: the raiders retreat to the enemy base.",
		},
	},

	messageRetreated = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad retreat test: the raiders have retreated, and go south again.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corlab', position = { x = 4800, z = 1650 }, teamName = 'enemy' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

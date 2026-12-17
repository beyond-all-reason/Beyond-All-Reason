---
--- Campaign AI squad finished while it gathers test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of
--- {"entryPoint":"singleplayer/mission-api-tests/squad_finish_gathering_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL3NxdWFkX2ZpbmlzaF9nYXRoZXJpbmdfdGVzdC5sdWEifQ==
---
--- Expected timeline, watching the enemy team:
---   5 s   the enemy bot lab starts on ten grunts for the raiders
---   35 s  the raiders are finished with the grunts they have, and a message says they have assembled
---         the raiders walk west past the lab and stay near the west end of the enemy plateau
---         the grunt in production and those after it are the AI's own: they do not follow the raiders
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'defineRaidersCountdown', 'finishRaidersCountdown' },
	},

	defineRaiders = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'defineRaiders',
		},
		actions = { 'defineRaiders', 'messageDefineRaiders' },
	},

	finishRaiders = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'finishRaiders',
		},
		actions = { 'finishRaiders', 'messageFinishRaiders' },
	},

	raidersAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'raiders',
		},
		actions = { 'defendWest', 'messageRaidersAssembled' },
	},
}

local actions = {

	defineRaidersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'defineRaiders', seconds = 5, displayed = false },
	},

	finishRaidersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'finishRaiders', seconds = 35 },
	},

	defineRaiders = {
		type = actionTypes.DefineSquad,
		parameters = {
			squadName = 'raiders',
			teamName = 'enemy',
			position = { x = 5000, z = 1500 },
			gatherRange = 700,
			composition = { corak = 10 },
		},
	},

	messageDefineRaiders = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad finish test: the enemy bot lab starts on ten grunts.",
		},
	},

	finishRaiders = {
		type = actionTypes.FinishSquadGathering,
		parameters = {
			squadName = 'raiders',
		},
	},

	messageFinishRaiders = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad finish test: the raiders stop gathering, with the grunts they have.",
		},
	},

	defendWest = {
		type = actionTypes.SetSquadTask,
		parameters = {
			squadName = 'raiders',
			task = 'DEFEND',
			position = { x = 4150, z = 1500 },
		},
	},

	messageRaidersAssembled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Squad finish test: the raiders have assembled, and go to defend the west end of the plateau.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corlab', position = { x = 4800, z = 1650 }, teamName = 'enemy' },
	{ unitDefName = 'corfus', position = { x = 4500, z = 1800 }, teamName = 'enemy' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

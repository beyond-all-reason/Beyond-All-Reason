---
--- Campaign AI spawned squad test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/spawn_squad_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL3NwYXduX3NxdWFkX3Rlc3QubHVhIn0=
---
--- Expected timeline, watching the enemy team:
---   0 s   three grunts and two thugs appear in one group at the east end of the enemy plateau, facing west,
---         and start west toward the west end of the plateau
---         shortly after, a message says the wave has assembled
---   later the wave stays near the west end of the plateau
---   40 s  the wave's units are removed, and a message says a squad has disbanded
---
--- Failure: the units stay where they appeared, and the infolog shows "Squad is still gathering: wave".
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	spawnWave = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnWave', 'sendWave', 'despawnWaveCountdown' },
	},

	waveAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'wave',
		},
		actions = { 'messageWaveAssembled' },
	},

	despawnWave = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'despawnWave',
		},
		actions = { 'despawnWave' },
	},

	enemySquadDisbanded = {
		type = conditionTypes.SquadDisbanded,
		parameters = {
			teamName = 'enemy',
		},
		actions = { 'messageSquadDisbanded' },
	},
}

local actions = {

	spawnWave = {
		type = actionTypes.SpawnSquad,
		parameters = {
			squadName = 'wave',
			teamName = 'enemy',
			position = { x = 5000, z = 1500 },
			composition = { corak = 3, corthud = 2 },
			orientation = 'west',
			unitName = 'waveUnits',
		},
	},

	sendWave = {
		type = actionTypes.SetSquadTask,
		parameters = {
			squadName = 'wave',
			task = 'DEFEND',
			position = { x = 4150, z = 1500 },
		},
	},

	despawnWaveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'despawnWave', seconds = 40, displayed = false },
	},

	messageWaveAssembled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Spawn squad test: the wave has assembled, and goes to defend the west end of the plateau.",
		},
	},

	despawnWave = {
		type = actionTypes.DespawnUnits,
		parameters = {
			unitName = 'waveUnits',
		},
	},

	messageSquadDisbanded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Spawn squad test: a squad of the enemy has disbanded.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

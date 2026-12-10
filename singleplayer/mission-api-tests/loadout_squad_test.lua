---
--- Campaign AI squad from loadout units test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/loadout_squad_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL2xvYWRvdXRfc3F1YWRfdGVzdC5sdWEifQ==
---
--- The camera follows the raiders from the start, and the players can see their whole path.
---
--- Expected:
---   0 s   three enemy grunts stand at x 1900, z 2900, and start north toward x 1900, z 1700
---         shortly after the start, a message says the raiders have assembled
---   later the grunts stay near x 1900, z 1700
---
--- Failure: the grunts stay where they were placed, and the infolog shows "Squad is still gathering: raiders".
--- The task given in the trigger that assembled the squad was refused, because the squad was not yet assembled.
---
--- The team filter, and the order of the task and the AI's signal, are covered by
--- spec/mission_api/trigger_gadget_squads_spec.lua, not here.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local SQUAD_START = { x = 1900, z = 2900 }
local SQUAD_DESTINATION = { x = 1900, z = 1700 }

local triggers = {

	assembleRaiders = {
		type = conditionTypes.MissionStarted,
		actions = { 'revealPath', 'followRaiders', 'assembleRaiders', 'runRaiders' },
	},

	raidersAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'raiders',
		},
		actions = { 'messageRaidersAssembled' },
	},
}

local actions = {

	revealPath = {
		type = actionTypes.RevealLocation,
		parameters = {
			revealName = 'raidersPath',
			position = { x = 1900, z = 2300 },
			radius = 900,
			allianceName = 'players',
		},
	},

	followRaiders = {
		type = actionTypes.FollowCamera,
		parameters = {
			unitName = 'raiders',
			distance = 1400,
			pitch = 55,
		},
	},

	assembleRaiders = {
		type = actionTypes.AssembleSquad,
		parameters = {
			squadName = 'raiders',
			teamName = 'enemy',
			unitName = 'raiders',
		},
	},

	runRaiders = {
		type = actionTypes.SetSquadTask,
		parameters = {
			squadName = 'raiders',
			task = 'DEFEND',
			position = SQUAD_DESTINATION,
		},
	},

	messageRaidersAssembled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Loadout squad test: the raiders have assembled.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corak', unitName = 'raiders', position = SQUAD_START, teamName = 'enemy', quantity = 3 },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

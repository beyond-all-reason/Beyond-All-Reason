---
--- Campaign AI squad from loadout units test mission.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/loadout_squad_test.lua"}:
--- eyJlbnRyeVBvaW50Ijoic2luZ2xlcGxheWVyL21pc3Npb24tYXBpLXRlc3RzL2xvYWRvdXRfc3F1YWRfdGVzdC5sdWEifQ==
---
--- Expected timeline, watching the enemy team:
---   0 s   the three enemy grunts placed east of the lab walk west past it, and stay near the west end of the
---         enemy plateau; the player's neutral grunt with the same name stays where it was placed
---         a moment later, a message says the raiders have assembled
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	assembleRaiders = {
		type = conditionTypes.MissionStarted,
		actions = { 'assembleRaiders', 'runRaiders' },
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
			position = { x = 4150, z = 1500 },
		},
	},

	messageRaidersAssembled = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Loadout squad test: the raiders have assembled, and go to defend the west end of the plateau.",
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'corlab', position = { x = 4800, z = 1650 }, teamName = 'enemy' },
	{ unitDefName = 'corak', unitName = 'raiders', position = { x = 5000, z = 1500 }, teamName = 'enemy', quantity = 3 },
	{ unitDefName = 'corak', unitName = 'raiders', position = { x = 5000, z = 1800 }, teamName = 'player', neutral = true },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

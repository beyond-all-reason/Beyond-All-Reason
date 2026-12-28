---
--- Campaign AI squad retaliation test mission, for BAR-production#1938.
---
--- Needs the campaign AI on the enemy team: tools/StartScripts/startscript_mission_api_campaign_ai_quicksilver.txt
--- with missionoptions set to the base64url of {"entryPoint":"singleplayer/mission-api-tests/squad_retaliation_test.lua"}.
---
--- Four enemy Grunts (corak, range 215) defend in a line with an attack range of 300. A player Rocketeer
--- (armrock, range 475) stands west of the line, farther than 300 from every Grunt, so the squad's target
--- search does not find it. The squad stops up to 256 elmos short of its defend position, so the Rocketeer
--- fights toward the line and opens fire from its weapon range, outside the squad's attack range.
---
--- The Grunts spawn after the AI places its base, so the base is on its commander, out of base defense range.
---
--- Expected timeline:
---   1 s    the Grunts spawn, assemble into a squad, and defend their line; the Rocketeer does not fire
---   16 s   the Rocketeer fights toward the line and opens fire on the nearest Grunt
---   later  the squad kills the Rocketeer within 30 s of the first hit: the test passes
---
--- The test fails when the squad attacks the Rocketeer before it is hit, since its target search found it,
--- when 30 s pass after the first hit with the Rocketeer alive, or when 120 s pass without a verdict.
--- The first verdict moves the mission to the verdict stage, so no later one overwrites it.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local TEST_VARIABLE = 'test.squadRetaliates'

local variables = {
	[TEST_VARIABLE] = '',
}

local stages = {
	testing = { objectives = {} },
	verdict = { objectives = {} },
}

local triggers = {

	missionStarted = {
		type = conditionTypes.MissionStarted,
		actions = { 'revealScene', 'setupCountdown', 'timeLimitCountdown' },
	},

	setupEnded = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'setup',
		},
		actions = { 'spawnDefenders', 'assembleDefenders', 'controlCountdown' },
	},

	defendersAssembled = {
		type = conditionTypes.SquadAssembled,
		parameters = {
			squadName = 'defenders',
		},
		actions = { 'defendLine' },
	},

	-- Disabled when the Rocketeer opens fire.
	attackerFoundBeforeHit = {
		type = conditionTypes.UnitAttacked,
		settings = { stages = { 'testing' } },
		parameters = {
			includeUnit = { unitName = 'attacker' },
		},
		actions = { 'failFoundBeforeHit', 'endTest' },
	},

	controlEnded = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'control',
		},
		actions = { 'stopCheckingBeforeHit', 'openFire' },
	},

	defendersHit = {
		type = conditionTypes.UnitAttacked,
		parameters = {
			includeUnit = { unitName = 'defenders' },
		},
		actions = { 'responseCountdown' },
	},

	attackerKilled = {
		type = conditionTypes.UnitKilled,
		settings = { stages = { 'testing' } },
		parameters = {
			includeUnit = { unitName = 'attacker' },
		},
		actions = { 'passRetaliates', 'endTest' },
	},

	responseEnded = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'testing' } },
		parameters = {
			countdownID = 'response',
		},
		actions = { 'failNoResponse', 'endTest' },
	},

	timeLimitEnded = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { 'testing' } },
		parameters = {
			countdownID = 'timeLimit',
		},
		actions = { 'failTimeLimit', 'endTest' },
	},
}

local actions = {

	revealScene = {
		type = actionTypes.RevealLocation,
		parameters = {
			revealName = 'scene',
			position = { x = 2850, z = 2400 },
			radius = 700,
			allianceName = 'players',
		},
	},

	spawnDefenders = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corak', position = { x = 3000, z = 2400 }, teamName = 'enemy', unitName = 'defenders' },
				{ unitDefName = 'corak', position = { x = 3060, z = 2400 }, teamName = 'enemy', unitName = 'defenders' },
				{ unitDefName = 'corak', position = { x = 3120, z = 2400 }, teamName = 'enemy', unitName = 'defenders' },
				{ unitDefName = 'corak', position = { x = 3180, z = 2400 }, teamName = 'enemy', unitName = 'defenders' },
			},
		},
	},

	assembleDefenders = {
		type = actionTypes.AssembleSquad,
		parameters = {
			squadName = 'defenders',
			teamName = 'enemy',
			unitName = 'defenders',
		},
	},

	setupCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'setup', seconds = 1, displayed = false },
	},

	controlCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'control', seconds = 15, displayed = false },
	},

	timeLimitCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'timeLimit', seconds = 120, displayed = false },
	},

	defendLine = {
		type = actionTypes.SetSquadTask,
		parameters = {
			squadName = 'defenders',
			task = 'DEFEND',
			position = { x = 3090, z = 2400 },
			attackRange = 300,
		},
	},

	failFoundBeforeHit = {
		type = actionTypes.WriteVariable,
		parameters = {
			key = TEST_VARIABLE,
			value = "fail: The squad attacked the Rocketeer before it was hit, so its target search found it",
		},
	},

	stopCheckingBeforeHit = {
		type = actionTypes.DisableTrigger,
		parameters = {
			triggerID = 'attackerFoundBeforeHit',
		},
	},

	openFire = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'attacker',
			orders = {
				{ CMD.FIRE_STATE, CMD.FIRESTATE_FIREATWILL },
				{ CMD.FIGHT, { 3090, 0, 2400 } },
			},
		},
	},

	responseCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'response', seconds = 30, displayed = false },
	},

	passRetaliates = {
		type = actionTypes.WriteVariable,
		parameters = {
			key = TEST_VARIABLE,
			value = 'pass',
		},
	},

	failNoResponse = {
		type = actionTypes.WriteVariable,
		parameters = {
			key = TEST_VARIABLE,
			value = "fail: The Rocketeer was alive 30 s after its first hit on the squad",
		},
	},

	failTimeLimit = {
		type = actionTypes.WriteVariable,
		parameters = {
			key = TEST_VARIABLE,
			value = "fail: No verdict within 120 s",
		},
	},

	endTest = {
		type = actionTypes.ChangeStage,
		parameters = {
			stageID = 'verdict',
		},
	},
}

local unitLoadout = {
	{
		unitDefName = 'armrock',
		position = { x = 2550, z = 2400 },
		teamName = 'player',
		unitName = 'attacker',
		orders = {
			{ CMD.FIRE_STATE, CMD.FIRESTATE_HOLDFIRE },
			{ CMD.MOVE_STATE, CMD.MOVESTATE_HOLDPOS },
		},
	},
}

return {
	InitialStage = 'testing',
	Stages = stages,
	Variables = variables,
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

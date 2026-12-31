---
--- Scripted cutscene test mission, for teams 'player' and 'enemy' of the mission API test start script.
---
--- A radar station sees three tanks out of sight. At 4 s a skippable 8 s scene locks input and hides the
--- dots; its steps speak at 0, 3 and 6 s. A 4 s showRadar scene started at 8 s waits and plays from 12 s:
--- input stays locked, the dots come back. Esc before 8 s leaves it nothing to wait for.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local TEST_VARIABLE = 'test.cutsceneSteps'

local variables = {
	[TEST_VARIABLE] = '',
}

local cutscenes = {
	scene = {
		script = {
			duration = 8,
			steps = {
				{ timeElapsed = 0, actions = { 'messageSceneStart' } },
				{ timeElapsed = 3, actions = { 'messageScene3' } },
				{ timeElapsed = 6, actions = { 'messageScene6', 'passSteps' } },
			},
		},
	},
	briefing = {
		script = {
			duration = 4,
			showRadar = true,
			steps = {
				{ timeElapsed = 0, actions = { 'messageBriefing' } },
			},
		},
	},
}

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnCountdown', 'sceneCountdown', 'briefingCountdown' },
	},

	spawn = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawn',
		},
		actions = { 'spawn', 'messageIntro' },
	},

	scene = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'scene',
		},
		actions = { 'playScene' },
	},

	briefing = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'briefing',
		},
		actions = { 'playBriefing' },
	},

	ended = {
		type = conditionTypes.CutsceneEnded,
		parameters = { cutsceneID = 'briefing' },
		settings = {
			repeating = true,
		},
		actions = { 'messageEnded' },
	},
}

local actions = {

	spawnCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawn', seconds = 1, displayed = false },
	},

	sceneCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'scene', seconds = 4, displayed = false },
	},

	briefingCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'briefing', seconds = 8, displayed = false },
	},

	spawn = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armrad', position = { x = 1800, z = 1600 }, teamName = 'player' },
				{ unitDefName = 'corak', position = { x = 3000, z = 1500 }, teamName = 'enemy' },
				{ unitDefName = 'corak', position = { x = 3000, z = 1600 }, teamName = 'enemy' },
				{ unitDefName = 'corak', position = { x = 3000, z = 1700 }, teamName = 'enemy' },
			},
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Scripted cutscene test: three radar dots to the east. At 4 s they vanish and input locks for 8 s; Esc ends it.",
		},
	},

	playScene = {
		type = actionTypes.StartCutscene,
		parameters = { cutsceneID = 'scene', skippable = true },
	},

	playBriefing = {
		type = actionTypes.StartCutscene,
		parameters = { cutsceneID = 'briefing' },
	},

	messageSceneStart = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Scene step at 0 s: input is locked and the radar dots are gone." },
	},

	messageScene3 = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Scene step at 3 s." },
	},

	messageScene6 = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Scene step at 6 s: Esc before now skips this line." },
	},

	passSteps = {
		type = actionTypes.WriteVariable,
		parameters = { key = TEST_VARIABLE, value = 'pass' },
	},

	messageBriefing = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Briefing step at 0 s: it waited for the first scene, input is locked, the radar dots show." },
	},

	messageEnded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Both cutscenes ended: input is back and the radar dots show.",
		},
	},
}

return {
	Variables = variables,
	Cutscenes = cutscenes,
	Triggers = triggers,
	Actions = actions,
}

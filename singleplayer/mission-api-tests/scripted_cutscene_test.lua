---
--- Scripted cutscene test mission, for teams 'player' and 'enemy' of the mission API test start script.
---
--- A radar station sees three enemy tanks out of sight. At 4 s a skippable 8 s scene locks input
--- and hides the dots; its steps speak at 0, 3 and 6 s, and Esc ends it early and drops the lines left.
--- At 8 s a 4 s scene with showRadar starts during the first, so it waits and plays from 12 s: input stays
--- locked, but the dots come back.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local cutscenes = {
	scene = {
		script = {
			duration = 8,
			steps = {
				{ at = 0, actions = { 'messageSceneStart' } },
				{ at = 3, actions = { 'messageScene3' } },
				{ at = 6, actions = { 'messageScene6' } },
			},
		},
	},
	briefing = {
		script = {
			duration = 4,
			showRadar = true,
			steps = {
				{ at = 0, actions = { 'messageBriefing' } },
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
		parameters = {},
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

	messageBriefing = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Briefing step at 0 s: it waited for the first scene, input is locked, the radar dots show." },
	},

	messageEnded = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Cutscene ended: input is back and the radar dots show.",
		},
	},
}

return {
	Cutscenes = cutscenes,
	Triggers = triggers,
	Actions = actions,
}

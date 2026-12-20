---
--- Scripted cutscene test mission, for teams 'player' and 'enemy' of the mission API test start script.
---
--- A radar station sees three enemy tanks out of sight. At 4 s a skippable scripted cutscene runs
--- for 8 s: input is locked and the radar dots vanish; Esc ends it early. At 16 s a second one runs
--- for 4 s with showRadar: input is locked again, but the dots stay.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local cutscenes = {
	scene = { script = { duration = 8 } },
	briefing = { script = { duration = 4, showRadar = true } },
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
		parameters = { countdownID = 'briefing', seconds = 16, displayed = false },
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

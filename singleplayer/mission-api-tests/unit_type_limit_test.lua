--- Unit type limit test: at most 2 Light Laser Towers. The third is refused, a second bot can
--- still assist, destroying one frees a slot, and the cap goes at 60 s.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { "setupCountdown", "liftCountdown" },
	},

	setup = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = "setup",
		},
		actions = { "spawnBuilders", "limitTowers", "messageIntro" },
	},

	lift = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = "lift",
		},
		actions = { "unlimitTowers", "messageLift" },
	},
}

local actions = {

	setupCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "setup", seconds = 1, displayed = false },
	},

	liftCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "lift", seconds = 60, displayed = false },
	},

	spawnBuilders = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = "armck", position = { x = 1800, z = 1600 }, teamName = "player" },
				{ unitDefName = "armck", position = { x = 1850, z = 1600 }, teamName = "player" },
			},
		},
	},

	limitTowers = {
		type = actionTypes.SetUnitTypeLimit,
		parameters = {
			unitDefName = "armllt",
			teamName = "player",
			limit = 2,
		},
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Unit type limit test: at most 2 Light Laser Towers. Queue three; the third is refused once two stand or are being built. The second bot can still help.",
		},
	},

	unlimitTowers = {
		type = actionTypes.RemoveUnitTypeLimit,
		parameters = {
			unitDefName = "armllt",
			teamName = "player",
		},
	},

	messageLift = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The tower limit is gone: build as many as you like.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

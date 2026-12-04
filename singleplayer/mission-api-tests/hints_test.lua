--- Test mission for ShowHint and HideHint.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			"showBuildSolarCountdown",
			"replaceWithTimedMexCountdown",
			"showFromDataCountdown",
			"hideLastHintCountdown",
		},
	},
	showBuildSolar = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showBuildSolar" },
		actions = { "hintSolar" },
	},
	replaceWithTimedMex = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "replaceWithTimedMex" },
		actions = { "hintMex" },
	},
	showFromData = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showFromData" },
		actions = { "hintMetalAmount" },
	},
	hideLastHint = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "hideLastHint" },
		actions = { "hideHint" },
	},
}

local actions = {
	showBuildSolarCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showBuildSolar", seconds = 1, displayed = false },
	},
	replaceWithTimedMexCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "replaceWithTimedMex", seconds = 4, displayed = false },
	},
	showFromDataCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showFromData", seconds = 8, displayed = false },
	},
	hideLastHintCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "hideLastHint", seconds = 11, displayed = false },
	},
	hintSolar = {
		type = actionTypes.ShowHint,
		parameters = { messageKey = "Build a Solar Collector with your commander." },
	},
	hintMex = {
		type = actionTypes.ShowHint,
		parameters = { messageKey = "Now a Metal Extractor. This one goes after 3 seconds.", seconds = 3 },
	},
	hintMetalAmount = {
		type = actionTypes.ShowHint,
		parameters = { messageKey = "ui.playersList.chat.needMetalAmount", messageData = { amount = 300 } },
	},
	hideHint = {
		type = actionTypes.HideHint,
	},
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = {
		{ unitDefName = "armcom", position = { x = 1800, z = 1800 }, orientation = "s", teamName = "player" },
	},
}

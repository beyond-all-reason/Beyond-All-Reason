--- Test mission for RevealLocation and UnrevealLocation. Needs a dummy team in both alliances.
--- The players have no unit near the site, so only a reveal shows the guard there.
--- A message that starts with "BUG:" must never show.
--- test.revealFollowsUnit: the players kept sight of the walker all the way to its goal.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local TEST_VARIABLE = "test.revealFollowsUnit"

local SITE = { x = 4500, z = 4900 }
local GUARD = { unitName = "siteGuard" }
local WALK_END = { x = 4500, z = 2500 }
local WALKER = { unitName = "walker" }

local variables = {
	[TEST_VARIABLE] = "",
}

local stages = {
	testing = { objectives = {} },
	verdict = { objectives = {} },
}

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			"revealToEnemiesCountdown",
			"spawnGuardCountdown",
			"revealToPlayersCountdown",
			"unrevealFromPlayersCountdown",
			"revealForThreeSecondsCountdown",
			"revealWalkerCountdown",
		},
	},
	revealToEnemies = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "revealToEnemies" },
		actions = { "enemiesSeeSite" },
	},
	spawnGuard = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "spawnGuard" },
		actions = { "spawnGuard" },
	},
	revealToPlayers = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "revealToPlayers" },
		actions = { "playersSeeSite" },
	},
	unrevealFromPlayers = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "unrevealFromPlayers" },
		actions = { "playersLoseSite" },
	},
	revealForThreeSeconds = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "revealForThreeSeconds" },
		actions = { "playersGlimpseSite" },
	},
	revealWalker = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "revealWalker" },
		actions = { "spawnWalker", "orderWalker", "playersFollowWalker", "timeLimitCountdown" },
	},
	walkerDetected = {
		type = conditionTypes.UnitDetected,
		parameters = { includeUnit = WALKER, sensorAllianceName = "players" },
		actions = { "messageWalkerDetected" },
	},
	walkerArrived = {
		type = conditionTypes.UnitEnteredLocation,
		settings = { stages = { "testing" }, prerequisites = { "walkerDetected" } },
		parameters = { area = { x = WALK_END.x, z = WALK_END.z, radius = 200 }, includeUnit = WALKER },
		actions = { "passFollows", "endTest", "messageWalkerArrived", "playersLoseWalker" },
	},
	walkerUndetected = {
		type = conditionTypes.UnitUndetected,
		parameters = { includeUnit = WALKER, sensorAllianceName = "players" },
		settings = { stages = { "testing" } },
		actions = { "failWalkerLost", "endTest" },
	},
	timeLimitEnded = {
		type = conditionTypes.CountdownFinished,
		settings = { stages = { "testing" } },
		parameters = { countdownID = "timeLimit" },
		actions = { "failTimeLimit", "endTest" },
	},

	siteRevealed = {
		type = conditionTypes.LocationRevealed,
		parameters = { position = SITE, sensorAllianceName = "players" },
		actions = { "messageSiteRevealed" },
	},
	guardDetected = {
		type = conditionTypes.UnitDetected,
		parameters = { includeUnit = GUARD, sensorAllianceName = "players" },
		settings = { repeating = true },
		actions = { "messageGuardDetected" },
	},
	playersUnitAtSite = {
		type = conditionTypes.UnitEnteredLocation,
		parameters = { area = { x = SITE.x, z = SITE.z, radius = 300 }, includeUnit = { allianceName = "players" } },
		actions = { "messageBugUnitAtSite" },
	},
	guardUndetected = {
		type = conditionTypes.UnitUndetected,
		parameters = { includeUnit = GUARD, sensorAllianceName = "players" },
		settings = { repeating = true },
		actions = { "messageGuardUndetected" },
	},
}

local actions = {
	revealToEnemiesCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "revealToEnemies", seconds = 2, displayed = false },
	},
	spawnGuardCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "spawnGuard", seconds = 6, displayed = false },
	},
	revealToPlayersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "revealToPlayers", seconds = 8, displayed = false },
	},
	unrevealFromPlayersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "unrevealFromPlayers", seconds = 12, displayed = false },
	},
	revealForThreeSecondsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "revealForThreeSeconds", seconds = 16, displayed = false },
	},
	revealWalkerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "revealWalker", seconds = 22, displayed = false },
	},

	enemiesSeeSite = {
		type = actionTypes.RevealLocation,
		parameters = {
			revealName = "enemySight",
			position = SITE,
			radius = 400,
			allianceName = "enemies",
			duration = 2,
		},
	},
	spawnGuard = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = { { unitDefName = "corak", position = SITE, teamName = "enemy", unitName = "siteGuard" } },
		},
	},
	playersSeeSite = {
		type = actionTypes.RevealLocation,
		parameters = { revealName = "site", position = SITE, radius = 400, allianceName = "players" },
	},
	playersLoseSite = {
		type = actionTypes.UnrevealLocation,
		parameters = { revealName = "site" },
	},
	playersGlimpseSite = {
		type = actionTypes.RevealLocation,
		parameters = { revealName = "glimpse", position = SITE, radius = 400, allianceName = "players", duration = 3 },
	},
	spawnWalker = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = { { unitDefName = "corak", position = SITE, teamName = "enemy", unitName = "walker" } },
		},
	},
	orderWalker = {
		type = actionTypes.IssueOrders,
		parameters = { unitName = "walker", orders = { { CMD.MOVE, { WALK_END.x, 0, WALK_END.z } } } },
	},
	timeLimitCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "timeLimit", seconds = 90, displayed = false },
	},
	playersFollowWalker = {
		type = actionTypes.RevealLocation,
		parameters = { revealName = "walker", unitName = "walker", radius = 300, allianceName = "players" },
	},
	playersLoseWalker = {
		type = actionTypes.UnrevealLocation,
		parameters = { revealName = "walker" },
	},

	messageSiteRevealed = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Location revealed: RevealLocation gave the players sight of the site." },
	},
	messageGuardDetected = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Unit detected: the players see the guard at the site." },
	},
	messageBugUnitAtSite = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "BUG: the players' sight of the site counted as a unit entering it." },
	},
	messageGuardUndetected = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Unit undetected: the players' sight of the site ended." },
	},
	passFollows = {
		type = actionTypes.WriteVariable,
		parameters = { key = TEST_VARIABLE, value = "pass" },
	},
	failWalkerLost = {
		type = actionTypes.WriteVariable,
		parameters = { key = TEST_VARIABLE, value = "fail: The players lost sight of the walker before it arrived" },
	},
	failTimeLimit = {
		type = actionTypes.WriteVariable,
		parameters = { key = TEST_VARIABLE, value = "fail: The walker was not seen and at its goal within 90 s" },
	},
	endTest = {
		type = actionTypes.ChangeStage,
		parameters = { stageID = "verdict" },
	},
	messageWalkerDetected = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Walker detected: the players' sight is over it." },
	},
	messageWalkerArrived = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Walker arrived: the players saw it all the way, and lose it now." },
	},
}

return {
	InitialStage = "testing",
	Stages = stages,
	Variables = variables,
	Triggers = triggers,
	Actions = actions,
}

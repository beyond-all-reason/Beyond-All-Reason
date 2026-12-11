--- Test mission for RevealLocation and UnrevealLocation. Needs a dummy team in both alliances.
--- The players have no unit near the site, so only a reveal shows the guard there.
--- A message that starts with "BUG:" must never show.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local SITE = { x = 4500, z = 4900 }
local GUARD = { unitName = "siteGuard" }

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			"revealToEnemiesCountdown",
			"spawnGuardCountdown",
			"revealToPlayersCountdown",
			"unrevealFromPlayersCountdown",
			"revealForThreeSecondsCountdown",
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
}

return {
	Triggers = triggers,
	Actions = actions,
}

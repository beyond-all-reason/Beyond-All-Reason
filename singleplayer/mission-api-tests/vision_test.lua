--- Test mission for GrantVision and RemoveVision. Needs a dummy team in both alliances.
--- The players have no unit near the site, so only a grant shows the guard there.
--- A message that starts with "BUG:" must never show.

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local SITE = { x = 4500, z = 4900 }
local GUARD = { unitName = "siteGuard" }

local triggers = {
	grantToEnemies = {
		type = conditionTypes.TimeElapsed,
		parameters = { seconds = 2 },
		actions = { "enemiesSeeSite" },
	},
	spawnGuard = {
		type = conditionTypes.TimeElapsed,
		parameters = { seconds = 6 },
		actions = { "spawnGuard" },
	},
	grantToPlayers = {
		type = conditionTypes.TimeElapsed,
		parameters = { seconds = 8 },
		actions = { "playersSeeSite" },
	},
	removeFromPlayers = {
		type = conditionTypes.TimeElapsed,
		parameters = { seconds = 12 },
		actions = { "playersLoseSite" },
	},
	grantForThreeSeconds = {
		type = conditionTypes.TimeElapsed,
		parameters = { seconds = 16 },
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
	enemiesSeeSite = {
		type = actionTypes.GrantVision,
		parameters = {
			visionName = "enemySight",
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
		type = actionTypes.GrantVision,
		parameters = { visionName = "site", position = SITE, radius = 400, allianceName = "players" },
	},
	playersLoseSite = {
		type = actionTypes.RemoveVision,
		parameters = { visionName = "site" },
	},
	playersGlimpseSite = {
		type = actionTypes.GrantVision,
		parameters = { visionName = "glimpse", position = SITE, radius = 400, allianceName = "players", duration = 3 },
	},

	messageSiteRevealed = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Location revealed: GrantVision gave the players sight of the site." },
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

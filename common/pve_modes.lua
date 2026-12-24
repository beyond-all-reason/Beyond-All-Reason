-- The PvE horde modes: the names each one uses for the same things. Names only, for LuaUI and LuaRules.
-- Order matters: whoever takes the first mode that is on gets raptors in a game that has both.

---@class PveMode
---@field name string
---@field gametype string function in BAR.Utilities.Gametype
---@field teamID string function in BAR.Utilities
---@field allyTeamID string function in BAR.Utilities
---@field luaAI string
---@field config string settings file, a path for require
---@field modeFile string what only this mode does, a path for require
---@field event string SendToUnsynced message and LuaUI callin
---@field eventToggle string LuaRules chat action that turns the callin on and off
---@field eventTypes table<string, string> neutral name -> `type` of the event
---@field rulesParams table<string, string> neutral name -> game rules param
---@field rulesParamTypes table<string, "boolean"|"string"> neutral name -> type of the param, for those that are no number
---@field modOptions table<string, string> neutral name -> mod option
---@field notifications table<string, string> neutral name -> notification ID
---@field configNames table<string, string> name in the settings file -> neutral name, where they differ

local rulesParamTypes = { bossStaggerActive = "boolean", bossInfo = "string" }

---@type PveMode[]
return {
	{
		name = "raptors",
		gametype = "IsRaptors",
		teamID = "GetRaptorTeamID",
		allyTeamID = "GetRaptorAllyTeamID",
		luaAI = "RaptorsAI",
		config = "luarules/configs/raptor_spawn_defs",
		modeFile = "luarules/pve/modes/raptors",
		event = "RaptorEvent",
		eventToggle = "HasRaptorEvent",
		eventTypes = {
			firstWave = "firstWave",
			wave = "wave",
			burrowSpawn = "burrowSpawn",
			boss = "queen",
			bossResistance = "queenResistance",
		},
		rulesParams = {
			difficulty = "raptorDifficulty",
			gracePeriod = "raptorGracePeriod",
			techAnger = "raptorTechAnger",
			playerAggressionLevel = "raptorPlayerAggressionLevel",
			burrowCount = "raptor_hiveCount",
			burrowKills = "raptor_hiveKills",
			unitKills = "raptorKills",
			bossTime = "raptorQueenTime",
			bossAnger = "raptorQueenAnger",
			bossAngerGainBase = "RaptorQueenAngerGain_Base",
			bossAngerGainAggression = "RaptorQueenAngerGain_Aggression",
			bossAngerGainEco = "RaptorQueenAngerGain_Eco",
			bossFightStarted = "BossFightStarted",
			bossHealth = "raptorQueenHealth",
			bossesKilled = "raptorQueensKilled",
			bossStaggerActive = "raptorQueenStaggerActive",
			bossStaggerPercentage = "raptorQueenStaggerPercentage",
			bossInfo = "pveBossInfo",
		},
		rulesParamTypes = rulesParamTypes,
		modOptions = {
			difficulty = "raptor_difficulty",
			burrowSpawnType = "raptor_raptorstart",
			endless = "raptor_endless",
			bossCount = "raptor_queen_count",
			bossTimeMult = "raptor_queentimemult",
			firstWavesBoost = "raptor_firstwavesboost",
			gracePeriodMult = "raptor_graceperiodmult",
			spawnCountMult = "raptor_spawncountmult",
			spawnTimeMult = "raptor_spawntimemult",
		},
		notifications = {
			antiNukeReminder = "PvE/AntiNukeReminder",
			boss50Ready = "PvE/Raptor_Queen50Ready",
			boss75Ready = "PvE/Raptor_Queen75Ready",
			boss90Ready = "PvE/Raptor_Queen90Ready",
			boss95Ready = "PvE/Raptor_Queen95Ready",
			boss98Ready = "PvE/Raptor_Queen98Ready",
			bossIsReady = "PvE/Raptor_QueenIsReady",
			boss50HealthLeft = "PvE/Raptor_Queen50HealthLeft",
			boss25HealthLeft = "PvE/Raptor_Queen25HealthLeft",
			boss10HealthLeft = "PvE/Raptor_Queen10HealthLeft",
			boss5HealthLeft = "PvE/Raptor_Queen5HealthLeft",
			bossIsDestroyed = "PvE/Raptor_QueenIsDestroyed",
			bossGotStaggered = "PvE/Raptor_QueenGotStaggered",
			bossNoLongerStaggered = "PvE/Raptor_QueenNoLongerStaggered",
		},
		configNames = {
			queenName = "bossName",
			queenTime = "bossTime",
			queenSpawnMult = "bossSpawnMult",
			queenResistanceMult = "bossResistanceMult",
			queenStagger = "bossStagger",
			raptorSpawnRate = "spawnRate",
			raptorSpawnMultiplier = "spawnMultiplier",
			raptorPerPlayerMultiplier = "perPlayerMultiplier",
			minRaptors = "minUnits",
			maxRaptors = "maxUnits",
			raptorMinions = "minions",
			raptorBehaviours = "behaviours",
			defaultRaptorFirestate = "defaultFirestate",
			raptorTurrets = "turrets",
			minQueenAnger = "minAnger", -- these two in a turret row
			maxQueenAnger = "maxAnger",
		},
	},
	{
		name = "scavengers",
		gametype = "IsScavengers",
		teamID = "GetScavTeamID",
		allyTeamID = "GetScavAllyTeamID",
		luaAI = "ScavengersAI",
		config = "luarules/configs/scav_spawn_defs",
		modeFile = "luarules/pve/modes/scavengers",
		event = "ScavEvent",
		eventToggle = "HasScavEvent",
		eventTypes = {
			firstWave = "firstWave",
			wave = "wave",
			burrowSpawn = "burrowSpawn",
			boss = "boss",
			bossResistance = "bossResistance",
		},
		rulesParams = {
			difficulty = "scavDifficulty",
			gracePeriod = "scavGracePeriod",
			techAnger = "scavTechAnger",
			playerAggressionLevel = "scavPlayerAggressionLevel",
			burrowCount = "scav_hiveCount",
			unitKills = "scavKills",
			bossTime = "scavBossTime",
			bossAnger = "scavBossAnger",
			bossAngerGainBase = "ScavBossAngerGain_Base",
			bossAngerGainAggression = "ScavBossAngerGain_Aggression",
			bossAngerGainEco = "ScavBossAngerGain_Eco",
			bossFightStarted = "BossFightStarted",
			bossHealth = "scavBossHealth",
			bossesKilled = "scavBossesKilled",
			bossesTotal = "scavBossesTotal",
			bossStaggerActive = "scavBossStaggerActive",
			bossStaggerPercentage = "scavBossStaggerPercentage",
			bossInfo = "pveBossInfo",
			-- from pve_boss_devour.lua, unset with any other boss
			bossOverheats = "scavBossOverheats",
			bossHunger = "scavBossHunger",
			bossMeal = "scavBossMeal",
			bossHealShield = "scavBossHealShield",
		},
		rulesParamTypes = rulesParamTypes,
		modOptions = {
			difficulty = "scav_difficulty",
			burrowSpawnType = "scav_scavstart",
			endless = "scav_endless",
			bossCount = "scav_boss_count",
			bossTimeMult = "scav_bosstimemult",
			gracePeriodMult = "scav_graceperiodmult",
			spawnCountMult = "scav_spawncountmult",
			spawnTimeMult = "scav_spawntimemult",
		},
		notifications = {
			antiNukeReminder = "PvE/AntiNukeReminder",
			boss50Ready = "PvE/Scav_Boss50Ready",
			boss75Ready = "PvE/Scav_Boss75Ready",
			boss90Ready = "PvE/Scav_Boss90Ready",
			boss95Ready = "PvE/Scav_Boss95Ready",
			boss98Ready = "PvE/Scav_Boss98Ready",
			bossIsReady = "PvE/Scav_BossIsReady",
			boss50HealthLeft = "PvE/Scav_Boss50HealthLeft",
			boss25HealthLeft = "PvE/Scav_Boss25HealthLeft",
			boss10HealthLeft = "PvE/Scav_Boss10HealthLeft",
			boss5HealthLeft = "PvE/Scav_Boss5HealthLeft",
			bossIsDestroyed = "PvE/Scav_BossIsDestroyed",
			bossGotStaggered = "PvE/Scav_BossGotStaggered",
			bossNoLongerStaggered = "PvE/Scav_BossNoLongerStaggered",
		},
		configNames = {
			scavSpawnRate = "spawnRate",
			scavSpawnMultiplier = "spawnMultiplier",
			scavPerPlayerMultiplier = "perPlayerMultiplier",
			minScavs = "minUnits",
			maxScavs = "maxUnits",
			scavMinions = "minions",
			scavBehaviours = "behaviours",
			defaultScavFirestate = "defaultFirestate",
			scavTurrets = "turrets",
			minBossAnger = "minAnger", -- these two in a turret row
			maxBossAnger = "maxAnger",
		},
	},
}

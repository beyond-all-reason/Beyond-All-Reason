local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Scav Defense Spawner",
		desc = "Spawns burrows and scavs",
		author = "TheFatController/quantum, Damgam",
		date = "27 February, 2012",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if BAR.Utilities.Gametype.IsScavengers() and not BAR.Utilities.Gametype.IsRaptors() then
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Scav Defense Spawner Activated!")
else
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Scav Defense Spawner Deactivated!")
	return false
end
Spring.SetLogSectionFilterLevel("Dynamic Difficulty", LOG.INFO)

local EnemyLib = require("luarules/gadgets/include/SpawnerEnemyLib")
local StartboxLib = require("luarules/gadgets/include/startbox_utilities")
local config = require("luarules/configs/scav_spawn_defs")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	-- SYNCED CODE
	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Speed-ups
	--

	local ValidUnitID = Spring.ValidUnitID
	local GetUnitNeutral = Spring.GetUnitNeutral
	local GetTeamList = Spring.GetTeamList
	local GetGaiaTeamID = Spring.GetGaiaTeamID
	local SetGameRulesParam = Spring.SetGameRulesParam
	local GetGameRulesParam = Spring.GetGameRulesParam
	local GetTeamUnitCount = Spring.GetTeamUnitCount
	local GetGameFrame = Spring.GetGameFrame()
	local GetGameSeconds = Spring.GetGameSeconds()
	local DestroyUnit = Spring.DestroyUnit
	local GetTeamUnits = Spring.GetTeamUnits
	local GetUnitPosition = Spring.GetUnitPosition
	local GiveOrderToUnit = Spring.GiveOrderToUnit
	local TestBuildOrder = Spring.TestBuildOrder
	local GetGroundBlocked = Spring.GetGroundBlocked
	local CreateUnit = Spring.CreateUnit
	local SetUnitBlocking = Spring.SetUnitBlocking
	local GetGroundHeight = Spring.GetGroundHeight
	local GetUnitHealth = Spring.GetUnitHealth
	local SetUnitExperience = Spring.SetUnitExperience
	local GetUnitIsDead = Spring.GetUnitIsDead
	local SetUnitPosition = Spring.SetUnitPosition
	local GetUnitSeparation = Spring.GetUnitSeparation
	local GetUnitDefID = Spring.GetUnitDefID
	local GetTeamUnitDefCount = Spring.GetTeamUnitDefCount
	local GetUnitCommandCount = Spring.GetUnitCommandCount
	local SpawnCEG = Spring.SpawnCEG
	local SetUnitHealth = Spring.SetUnitHealth
	local TransferUnit = Spring.TransferUnit
	local GetUnitBuildFacing = Spring.GetUnitBuildFacing
	local GetFootprintSize = BAR.Utilities.GetFootprintSize

	local mRandom = math.random
	local math = math
	local Game = Game
	local table = table
	local ipairs = ipairs
	local pairs = pairs
	local modOptions = Spring.GetModOptions()
	local SetListUtilities = require("common/SetList")
	local WorkQueue = require("luarules/gadgets/include/work_queue")

	local MAPSIZEX = Game.mapSizeX
	local MAPSIZEZ = Game.mapSizeZ

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	Spring.SetGameRulesParam("BossFightStarted", 0)
	local nKilledBosses = 0
	local nSpawnedBosses = 0
	local nTotalBosses = modOptions.scav_boss_count or 1
	local maxTries = 30
	local scavUnitCap = math.floor(Game.maxUnits * 0.80)
	local minBurrows = 1
	local timeOfLastSpawn = -999999
	local timeOfLastWave = 0
	local t = 0 -- game time in secondstarget
	local bossAnger = 0
	local techAnger = 0
	local aliveBossesMaxHealth = 0
	local playerAggression = 0
	local playerAggressionLevel = 0
	local playerAggressionEcoValue = 0
	local bossAngerAggressionLevel = 0
	local difficultyCounter = config.difficulty
	local waveParameters = {
		baseCooldown = 5,
		waveSizeMultiplier = 1,
		waveTimeMultiplier = 1,
		waveAirPercentage = 20,
		waveSpecialPercentage = 33,
		waveTechAnger = 0,
		airWave = {
			cooldown = mRandom(5, 15),
		},
		specialWave = {
			cooldown = mRandom(5, 15),
		},
		basicWave = {
			cooldown = mRandom(5, 15),
		},
		smallWave = {
			cooldown = mRandom(5, 15),
		},
		largerWave = {
			cooldown = mRandom(10, 30),
		},
		hugeWave = {
			cooldown = mRandom(15, 50),
		},
		epicWave = {
			cooldown = mRandom(20, 75),
		},
		--frontbusters = {
		--	cooldown = mRandom(5,10),
		--	units = {},
		--	unitCount = 0,
		--}
		commanders = {
			waveCommanders = {},
			waveCommanderCount = 0,
			waveDecoyCommanders = {},
			waveDecoyCommanderCount = 0,
		},
	}
	local squadSpawnOptions = config.squadSpawnOptionsTable
	local commanderOptionCount = 0
	for _ in pairs(squadSpawnOptions.commanders) do
		commanderOptionCount = commanderOptionCount + 1
	end
	local decoyCommanderOptionCount = 0
	for _ in pairs(squadSpawnOptions.decoyCommanders) do
		decoyCommanderOptionCount = decoyCommanderOptionCount + 1
	end
	--local miniBossCooldown = 0
	local firstSpawn = true
	local fullySpawned = false
	local spawnRetries = 0
	local turretWavesRequested = 0
	local spawnRetryTimeDiv = 20
	local spawnAreaMultiplier = 2
	local gameOver = nil
	local humanTeams = {}
	local maxSpawnDelay = 200 -- frames a unit waits in spawnQueue at most; Wave() shortens it when waves come fast
	local function newSpawnQueue()
		return WorkQueue.newQueue("scavSpawnQueue", 2, maxSpawnDelay)
	end
	local spawnQueue = newSpawnQueue()
	local turretQueue = WorkQueue.newQueue("scavTurretQueue", 1, 60) -- structures of a turret wave that have no place yet
	local deathQueue = WorkQueue.newQueue("scavDeathQueue", 3, 300) -- units of squads whose life is over
	local bossResistance = {}
	local bossStagger = {
		Health = config.bossStagger.health,
		CurrentHealth = config.bossStagger.health - 1,
		Time = config.bossStagger.time,
		CurrentTimer = config.bossStagger.time + 1,
		currentlyStaggered = false,
	}
	local bossOwnsStagger = UnitDefNames[config.bossName].customParams.ownstagger ~= nil
	local bossIDs = {}
	local bosses = { resistances = bossResistance, statuses = {}, playerDamages = {} }
	local scavTeamID = BAR.Utilities.GetScavTeamID()
	local scavAllyTeamID = BAR.Utilities.GetScavAllyTeamID()
	local lsx1, lsz1, lsx2, lsz2
	local burrows = {}
	local squadsTable = {}
	local unitSquadTable = {}
	local squadPotentialTarget = SetListUtilities.NewSetList() -- immobile player units, O(1) random pick
	local squadPotentialHighValueTarget = SetListUtilities.NewSetList()
	local unitTargetPool = {}
	local unitCowardCooldown = {}
	local unitTeleportCooldown = {}
	capturableUnits = { [0] = {}, {}, {}, {} } -- by unitID % 4, one table per capture pass
	local capturableScratch = {} -- reused snapshot buffer for the capture pass
	local swapQueue = WorkQueue.newQueue("scavSwapQueue", 3, 27) -- units to replace with their _scav version
	local squadCreationQueue = {
		units = {},
		role = false,
		life = math.ceil(10 * modOptions.scav_spawntimemult),
		regroupenabled = true,
		regrouping = false,
		needsregroup = false,
		needsrefresh = true,
	}
	squadCreationQueueDefaults = {
		units = {},
		role = false,
		life = math.ceil(10 * modOptions.scav_spawntimemult),
		regroupenabled = true,
		regrouping = false,
		needsregroup = false,
		needsrefresh = true,
	}

	UnitDefStaggerMultiplier = {}
	-- [unitDefID] = name of the unit it is replaced with, or false to only remove it; without an entry it stays
	local swapWhenCreated = {}
	local swapWhenCaptured = {}
	local function getSwap(def, override)
		if def.customParams.isscavenger or override == "null" then
			return nil
		elseif override then
			return UnitDefNames[override] and override or false
		end
		return UnitDefNames[def.name .. "_scav"] and def.name .. "_scav"
	end
	local isStatic = {} -- defs that cannot follow orders to move or fight; a factory passes them on to what it builds
	local captureProgressBase = {} -- per-def part of the capture speed formula (see the capture pass in GameFrame)
	for udefID, def in ipairs(UnitDefs) do
		UnitDefStaggerMultiplier[udefID] = tonumber(def.customParams.bossstaggermultiplier) or 1
		swapWhenCreated[udefID] = getSwap(def, def.customParams.scav_swap_override_created)
		swapWhenCaptured[udefID] = getSwap(def, def.customParams.scav_swap_override_captured)
		isStatic[udefID] = (not def.canMove or def.speed == 0) and not def.isFactory
		captureProgressBase[udefID] = 0.016667 * (3 / math.ceil(math.sqrt(math.sqrt(def.health))))
	end

	CommandersPopulation = 0
	DecoyCommandersPopulation = 0
	--FrontbusterPopulation = 0
	HumanTechLevel = 0

	--dynamic difficulty stuff
	local dynamicDifficulty
	local dynamicDifficultyClamped
	local peakScavPower
	local totalPlayerTeamPower

	--config calculateDifficultyMultiplier
	local lowerScavPowerRatio = 1 / 6
	local upperScavPowerRatio = 1 / 2
	local minDynamicDifficulty = 0.85
	local maxDynamicDifficulty = 1.05

	--------------------------------------------------------------------------------
	-- Teams
	--------------------------------------------------------------------------------

	local gaiaTeamID = GetGaiaTeamID()
	if not scavTeamID then
		scavTeamID = gaiaTeamID
		scavAllyTeamID = select(6, Spring.GetTeamInfo(scavTeamID))
	end

	local startTeamCount, deadTeamCount = 0, 0 -- player teams
	for _, teamID in ipairs(GetTeamList()) do
		if
			teamID ~= gaiaTeamID
			and Spring.GetTeamAllyTeamID(teamID) ~= scavAllyTeamID -- PutScavAlliesInScavTeam removes these teams
			and not BAR.Utilities.IsPvETeam(teamID)
		then
			startTeamCount = startTeamCount + 1
			if select(3, Spring.GetTeamInfo(teamID, false)) then -- died before a reload
				deadTeamCount = deadTeamCount + 1
			else
				humanTeams[teamID] = true
			end
		end
	end

	function PutScavAlliesInScavTeam(n)
		local players = Spring.GetPlayerList()
		for i = 1, #players do
			local player = players[i]
			local name, active, spectator, teamID, allyTeamID = Spring.GetPlayerInfo(player, false)
			if allyTeamID == scavAllyTeamID and not spectator then
				Spring.AssignPlayerToTeam(player, scavTeamID)
				local units = GetTeamUnits(teamID)
				scavteamhasplayers = true
				for u = 1, #units do
					DestroyUnit(units[u], false, true)
				end
				Spring.KillTeam(teamID)
			end
		end

		local scavAllies = Spring.GetTeamList(scavAllyTeamID)
		for i = 1, #scavAllies do
			local _, _, _, AI = Spring.GetTeamInfo(scavAllies[i], false)
			local LuaAI = Spring.GetTeamLuaAI(scavAllies[i])
			if (AI or LuaAI) and scavAllies[i] ~= scavTeamID then
				local units = GetTeamUnits(scavAllies[i])
				for u = 1, #units do
					DestroyUnit(units[u], false, true)
				end
				Spring.KillTeam(scavAllies[i])
			end
		end
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Utility
	--

	function SetToList(set)
		local list = {}
		local count = 0
		for k in pairs(set) do
			count = count + 1
			list[count] = k
		end
		return list
	end

	function SetCount(set)
		local count = 0
		for k in pairs(set) do
			count = count + 1
		end
		return count
	end

	function getRandomMapPos()
		local x = mRandom(16, MAPSIZEX - 16)
		local z = mRandom(16, MAPSIZEZ - 16)
		local y = GetGroundHeight(x, z)
		return { x = x, y = y, z = z }
	end

	function getRandomEnemyPos()
		local highValueTargetCount = squadPotentialHighValueTarget.count
		local highValueTargetPickChance = math.min(0.75, highValueTargetCount * 0.15)
		for _ = 1, 10 do
			local target
			if highValueTargetCount > 0 and mRandom() <= highValueTargetPickChance then
				target = squadPotentialHighValueTarget:GetRandom()
			else
				target = squadPotentialTarget:GetRandom()
			end
			if target and ValidUnitID(target) and not GetUnitIsDead(target) and not GetUnitNeutral(target) then
				local x, y, z = GetUnitPosition(target)
				return { x = x + mRandom(-32, 32), y = y, z = z + mRandom(-32, 32) }, target
			end
		end

		return getRandomMapPos(), nil
	end

	function setScavXP(unitID)
		local maxXP = config.maxXP
		local bossAnger = bossAnger or 0
		local xp = mRandom(0, math.ceil((bossAnger * 0.01) * maxXP * 1000)) * 0.001
		SetUnitExperience(unitID, xp)
		return xp
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Difficulty
	--
	config.gracePeriodInitial = config.gracePeriod + 0
	local waveTeamCount, limitTeamCount -- the player teams, dead ones only as far as config.teamDeathScaling says
	local maxBurrows, maxWaveSize, minWaveSize
	local function updatePlayerScaling()
		waveTeamCount = startTeamCount - config.teamDeathScaling.waves * deadTeamCount
		limitTeamCount = startTeamCount - config.teamDeathScaling.limits * deadTeamCount
		maxBurrows = (
			(config.maxBurrows * (1 - config.scavPerPlayerMultiplier))
			+ (config.maxBurrows * config.scavPerPlayerMultiplier) * (math.min(waveTeamCount, 8))
		) * config.scavSpawnMultiplier
		maxWaveSize = (
			(config.maxScavs * (1 - config.scavPerPlayerMultiplier))
			+ (config.maxScavs * config.scavPerPlayerMultiplier) * waveTeamCount
		) * config.scavSpawnMultiplier
		minWaveSize = (
			(config.minScavs * (1 - config.scavPerPlayerMultiplier))
			+ (config.minScavs * config.scavPerPlayerMultiplier) * waveTeamCount
		) * config.scavSpawnMultiplier
	end
	updatePlayerScaling()
	local bossTime = (config.bossTime + config.gracePeriod)
	local currentMaxWaveSize = minWaveSize
	local endlessLoopCounter = 1
	local pastFirstBoss = false
	function updateDifficultyForSurvival()
		t = GetGameSeconds
		config.gracePeriod = t - 1
		bossAnger = 0 -- re-enable scav spawning
		techAnger = 0
		waveParameters.waveTechAnger = 0
		playerAggression = 0
		bossAngerAggressionLevel = 0
		pastFirstBoss = true
		nSpawnedBosses = 0
		nKilledBosses = 0
		nTotalBosses = nTotalBosses + 1
		SetGameRulesParam("scavBossesTotal", nTotalBosses)
		SetGameRulesParam("scavBossesKilled", nKilledBosses)
		bossResistance = {}
		aliveBossesMaxHealth = 0
		bosses.resistances = bossResistance
		bosses.statuses = {}
		SetGameRulesParam("scavBossAnger", math.floor(bossAnger))
		SetGameRulesParam("scavTechAnger", math.floor(techAnger))
		local nextDifficulty
		difficultyCounter = difficultyCounter + 1
		endlessLoopCounter = endlessLoopCounter + 1
		if config.difficultyParameters[difficultyCounter] then
			nextDifficulty = config.difficultyParameters[difficultyCounter]
			config.bossResistanceMult = nextDifficulty.bossResistanceMult
			config.damageMod = nextDifficulty.damageMod
			config.healthMod = nextDifficulty.healthMod
		else
			difficultyCounter = difficultyCounter - 1
			nextDifficulty = config.difficultyParameters[difficultyCounter]
			config.scavSpawnMultiplier = config.scavSpawnMultiplier + 1
			config.bossResistanceMult = config.bossResistanceMult + 0.5
			config.damageMod = config.damageMod + 0.25
			config.healthMod = config.healthMod + 0.25
		end
		config.bossName = nextDifficulty.bossName
		bossOwnsStagger = UnitDefNames[config.bossName].customParams.ownstagger ~= nil
		config.burrowSpawnRate = nextDifficulty.burrowSpawnRate
		config.turretSpawnRate = nextDifficulty.turretSpawnRate
		config.bossSpawnMult = nextDifficulty.bossSpawnMult
		config.spawnChance = nextDifficulty.spawnChance
		config.maxScavs = nextDifficulty.maxScavs
		config.minScavs = nextDifficulty.minScavs
		config.maxBurrows = nextDifficulty.maxBurrows
		config.maxXP = nextDifficulty.maxXP
		config.angerBonus = nextDifficulty.angerBonus
		config.bossTime = math.ceil(nextDifficulty.bossTime / (endlessLoopCounter / 2))
		bossStagger = {
			Health = nextDifficulty.bossStagger.health,
			CurrentHealth = nextDifficulty.bossStagger.health - 1,
			Time = nextDifficulty.bossStagger.time,
			CurrentTimer = nextDifficulty.bossStagger.time + 1,
			currentlyStaggered = false,
		}

		bossTime = (config.bossTime + config.gracePeriod)
		updatePlayerScaling()
		config.scavSpawnRate = nextDifficulty.scavSpawnRate
		currentMaxWaveSize = minWaveSize
		SetGameRulesParam("ScavBossAngerGain_Base", 100 / config.bossTime)
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Game Rules
	--

	SetGameRulesParam("scavBossTime", bossTime)
	SetGameRulesParam("scavBossAnger", math.floor(bossAnger))
	SetGameRulesParam("scavTechAnger", math.floor(techAnger))
	SetGameRulesParam("scavGracePeriod", config.gracePeriod)
	SetGameRulesParam("scavDifficulty", config.difficulty)
	SetGameRulesParam("ScavBossAngerGain_Base", 100 / config.bossTime)
	SetGameRulesParam("ScavBossAngerGain_Aggression", 0)
	SetGameRulesParam("ScavBossAngerGain_Eco", 0)

	function scavEvent(type, num, tech)
		SendToUnsynced("ScavEvent", type, num, tech)
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Spawn Dynamics
	--

	local positionCheckLibrary = require("luarules/gadgets/include/position_checks")
	local ScavStartboxXMin, ScavStartboxZMin, ScavStartboxXMax, ScavStartboxZMax =
		EnemyLib.GetAdjustedStartBox(scavAllyTeamID, config.burrowSize * 1.5)

	--[[

		-> table containing all squads
		squadsTable = {
			[1] = {
				squadRole = "assault"/"raid"
				squadUnits = {unitID, unitID, unitID}
				squadLife = numberOfWaves
			}
		}

		-> reference table to quickly check which unit is in which squad, and if it has a squad at all.
		unitSquadTable = {
			[unitID] = [squadID]
		}


	]]
	function squadManagerKillerLoop() -- Kills squads that have been alive for too long (most likely stuck somewhere on the map)
		--squadsTable
		local burrowCount = SetCount(burrows)
		for i = 1, #squadsTable do
			squadsTable[i].squadLife = squadsTable[i].squadLife - 1
			if squadsTable[i].squadLife < 3 and squadsTable[i].squadRegroupEnabled then
				squadsTable[i].squadRegroupEnabled = false
			end
			-- Spring.Echo("SquadLifeReport - SquadID: #".. i .. ", LifetimeRemaining: ".. squadsTable[i].squadLife)

			-- below 0 when there were too few burrows at the end of its life
			if squadsTable[i].squadLife <= 0 and not squadsTable[i].squadExpired then
				-- Spring.Echo("Life is 0, time to do some killing")
				if #squadsTable[i].squadUnits > 0 and burrowCount > 2 then
					squadsTable[i].squadExpired = true
					if squadsTable[i].squadBurrow and nSpawnedBosses == 0 then
						if Spring.GetUnitIsDead(squadsTable[i].squadBurrow) == false then
							squadsTable[i].squadBurrow = nil
						end
					end
					-- Spring.Echo("There are some units to kill, so let's kill them")
					for _, unitID in ipairs(squadsTable[i].squadUnits) do
						WorkQueue.push(deathQueue, { unitID = unitID, squad = squadsTable[i] })
					end
				end
			end
		end
	end

	local function killExpiredUnit(expired)
		local squadID = unitSquadTable[expired.unitID]
		if not squadID or squadsTable[squadID] ~= expired.squad then
			return 0 -- dead or given away since then; another unit can have its ID
		end
		DestroyUnit(expired.unitID, true, false)
	end

	function killExpiredUnits()
		WorkQueue.drain(deathQueue, killExpiredUnit)
	end

	function squadUnitGiveOrders(unitID, role, targetx, targety, targetz)
		if unitCowardCooldown[unitID] then
			return
		end
		local defID = GetUnitDefID(unitID)
		if config.scavBehaviours.ALWAYSMOVE[defID] then
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(
				unitID,
				CMD.MOVE,
				{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
				{ "shift" }
			)
		elseif config.scavBehaviours.ALWAYSFIGHT[defID] then
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(
				unitID,
				CMD.FIGHT,
				{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
				{ "shift" }
			)
		elseif role == "assault" or role == "artillery" then
			GiveOrderToUnit(
				unitID,
				CMD.FIGHT,
				{ targetx + mRandom(-256, 256), targety, targetz + mRandom(-256, 256) },
				{}
			)
		elseif role == "raid" then
			GiveOrderToUnit(
				unitID,
				CMD.MOVE,
				{ targetx + mRandom(-256, 256), targety, targetz + mRandom(-256, 256) },
				{}
			)
		elseif role == "aircraft" then
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(unitID, CMD.FIGHT, { pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) }, {})
		elseif role == "kamikaze" then
			GiveOrderToUnit(
				unitID,
				CMD.MOVE,
				{ targetx + mRandom(-256, 256), targety, targetz + mRandom(-256, 256) },
				{}
			)
		elseif role == "healer" then
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(unitID, CMD.STOP, {}, {})
			if math.random() < 0.75 then
				GiveOrderToUnit(
					unitID,
					CMD.RESURRECT,
					{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
					{ "shift" }
				)
			end
			if math.random() < 0.75 then
				GiveOrderToUnit(
					unitID,
					CMD.CAPTURE,
					{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
					{ "shift" }
				)
			end
			if math.random() < 0.75 then
				GiveOrderToUnit(
					unitID,
					CMD.REPAIR,
					{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
					{ "shift" }
				)
			end
			GiveOrderToUnit(
				unitID,
				CMD.RESURRECT,
				{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
				{ "shift" }
			)
			GiveOrderToUnit(
				unitID,
				CMD.FIGHT,
				{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
				{ "shift" }
			)
		end
	end

	--or Spring.GetGameSeconds() <= config.gracePeriod
	-- Orders the whole squad when its target or regrouping changed, otherwise only idleUnitID.
	function squadCommanderGiveOrders(squadID, targetx, targety, targetz, idleUnitID)
		local units = squadsTable[squadID].squadUnits
		local role = squadsTable[squadID].squadRole
		if #units > 0 and squadsTable[squadID].target and squadsTable[squadID].target.x then
			if squadsTable[squadID].squadRegroupEnabled then
				local xmin = 999999
				local xmax = 0
				local zmin = 999999
				local zmax = 0
				local xsum = 0
				local zsum = 0
				local count = 0
				for i, unitID in pairs(units) do
					if ValidUnitID(unitID) and not GetUnitIsDead(unitID) and not GetUnitNeutral(unitID) then
						local x, y, z = Spring.GetUnitPosition(unitID)
						if x < xmin then
							xmin = x
						end
						if z < zmin then
							zmin = z
						end
						if x > xmax then
							xmax = x
						end
						if z > zmax then
							zmax = z
						end
						xsum = xsum + x
						zsum = zsum + z
						count = count + 1
					end
				end
				-- Calculate average unit position
				if count > 0 then
					local xaverage = xsum / count
					local zaverage = zsum / count
					if
						xmin < xaverage - 512
						or xmax > xaverage + 512
						or zmin < zaverage - 512
						or zmax > zaverage + 512
					then
						targetx = xaverage
						targetz = zaverage
						targety = Spring.GetGroundHeight(targetx, targetz)
						role = "raid"
						squadsTable[squadID].squadNeedsRegroup = true
					else
						squadsTable[squadID].squadNeedsRegroup = false
					end
				end
			else
				squadsTable[squadID].squadNeedsRegroup = false
			end

			if
				squadsTable[squadID].squadNeedsRefresh
				or (squadsTable[squadID].squadNeedsRegroup == true and squadsTable[squadID].squadRegrouping == false)
				or (squadsTable[squadID].squadNeedsRegroup == false and squadsTable[squadID].squadRegrouping == true)
			then
				for i, unitID in pairs(units) do
					if ValidUnitID(unitID) and not GetUnitIsDead(unitID) and not GetUnitNeutral(unitID) then
						squadUnitGiveOrders(unitID, role, targetx, targety, targetz)
					end
				end
				squadsTable[squadID].squadNeedsRefresh = false
				if squadsTable[squadID].squadNeedsRegroup == true then
					squadsTable[squadID].squadRegrouping = true
				elseif squadsTable[squadID].squadNeedsRegroup == false then
					squadsTable[squadID].squadRegrouping = false
				end
			elseif idleUnitID then
				squadUnitGiveOrders(idleUnitID, role, targetx, targety, targetz)
			end
		end
	end

	function refreshSquad(squadID) -- Get new target for a squad
		local pos, pickedTarget = getRandomEnemyPos()
		--Spring.Echo(pos.x, pos.y, pos.z, pickedTarget)
		unitTargetPool[squadID] = pickedTarget
		squadsTable[squadID].target = pos
		-- Spring.MarkerAddPoint (squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z, "Squad #" .. squadID .. " target")
		squadsTable[squadID].squadNeedsRefresh = true
	end

	local function refreshSquadsTargeting(unitID)
		for squad = 1, #squadsTable do -- not ipairs(unitTargetPool): a squad without a target unit is a hole in it
			if unitTargetPool[squad] == unitID then
				refreshSquad(squad)
			end
		end
	end

	function createSquad(newSquad)
		-- Spring.Echo("----------------------------------------------------------------------------------------------------------------------------")
		-- Check if there's any free squadID to recycle
		local squadID = 0
		if #squadsTable == 0 then
			squadID = 1
			-- Spring.Echo("First squad, #".. squadID)
		else
			for i = 1, #squadsTable do
				-- Spring.Echo("Attempt to recycle squad #" .. i .. ". Containing " .. SetCount(squadsTable[i].squadUnits) .. " units.")
				if #squadsTable[i].squadUnits == 0 then -- Yes, we found one empty squad to recycle
					squadID = i
					-- Spring.Echo("Recycled squad, #".. squadID)
					break
				elseif i == #squadsTable then -- No, there's no empty squad, we need to create new one
					squadID = i + 1
					-- Spring.Echo("Created new squad, #".. squadID)
				end
			end
		end

		if squadID ~= 0 then -- If it's 0 then we f***** up somewhere
			local role = "assault"
			if not newSquad.role then
				if mRandom(0, 100) <= 60 then
					role = "raid"
				end
			else
				role = newSquad.role
			end
			if not newSquad.life then
				newSquad.life = math.ceil(10 * modOptions.scav_spawntimemult)
			end

			squadsTable[squadID] = {
				squadUnits = newSquad.units,
				squadLife = newSquad.life,
				squadRole = role,
				squadRegroupEnabled = newSquad.regroupenabled,
				squadRegrouping = newSquad.regrouping,
				squadNeedsRegroup = newSquad.needsregroup,
				squadNeedsRefresh = newSquad.needsrefresh,
				squadBurrow = newSquad.burrow,
			}

			-- Spring.Echo("Created Scav Squad, containing " .. #squadsTable[squadID].squadUnits .. " units!")
			-- Spring.Echo("Role: " .. squadsTable[squadID].squadRole)
			-- Spring.Echo("Lifetime: " .. squadsTable[squadID].squadLife)
			for i = 1, #squadsTable[squadID].squadUnits do
				local unitID = squadsTable[squadID].squadUnits[i]
				unitSquadTable[unitID] = squadID
				-- Spring.Echo("#".. i ..", ID: ".. unitID .. ", Name:" .. UnitDefs[Spring.GetUnitDefID(unitID)].name)
			end
			refreshSquad(squadID)
		else
			-- Spring.Echo("Failed to create new squad, something went wrong")
		end
		return squadID
		-- Spring.Echo("----------------------------------------------------------------------------------------------------------------------------")
	end

	function manageAllSquads() -- Get new target for all squads that need it
		for i = 1, #squadsTable do
			if unitTargetPool[i] == nil and mRandom(1, 100) == 1 then
				refreshSquad(i)
			end
		end
	end

	function getScavSpawnLoc(burrowID, size)
		local x, y, z
		local bx, by, bz = GetUnitPosition(burrowID)
		if not bx or not bz then
			return false
		end

		local tries = 0
		local s = config.spawnSquare

		repeat
			x = mRandom(bx - s, bx + s)
			z = mRandom(bz - s, bz + s)
			s = s + config.spawnSquareIncrement
			tries = tries + 1
			if x >= MAPSIZEX then
				x = (MAPSIZEX - mRandom(1, 40))
			elseif x <= 0 then
				x = mRandom(1, 40)
			end
			if z >= MAPSIZEZ then
				z = (MAPSIZEZ - mRandom(1, 40))
			elseif z <= 0 then
				z = mRandom(1, 40)
			end
		until (TestBuildOrder(size, x, by, z, 1) == 2 and not GetGroundBlocked(x, z)) or (tries > maxTries)

		y = GetGroundHeight(x, z)
		return x, y, z
	end

	function getNearestScavBeacon(tx, ty, tz)
		local nearestBurrow = nil
		local nearestDistance = 999999
		for burrowID, burrow in pairs(burrows) do
			local bx, by, bz = GetUnitPosition(burrowID)
			if bx and by and bz then
				local distance = math.ceil((math.abs(tx - bx) + math.abs(ty - by) + math.abs(tz - bz)) * 0.5)
				if distance < nearestDistance then
					nearestDistance = distance
					nearestBurrow = burrowID
				end
			end
		end
		return nearestBurrow, nearestDistance
	end

	-- The squads for a burrow are for land or sea only, so one on a shoreline or in deadly water goes by its own height.
	function getBurrowSurface(burrowID)
		local x, y, z = GetUnitPosition(burrowID)
		local surface = positionCheckLibrary.LandOrSeaCheck(x, y, z, config.burrowSize)
		if surface ~= "land" and surface ~= "sea" then
			surface = GetGroundHeight(x, z) > 0 and "land" or "sea"
		end
		return surface
	end

	function SpawnRandomOffWaveSquad(burrowID, scavType, count)
		if gameOver then
			return
		end

		waveParameters.commanders.waveCommanderCount = 0
		waveParameters.commanders.waveDecoyCommanderCount = 0

		local squadCounter = 0
		if scavType then
			if not count then
				count = 1
			end
			if UnitDefNames[scavType] then
				for j = 1, count, 1 do
					if mRandom() <= config.spawnChance or j == 1 then
						squadCounter = squadCounter + 1
						WorkQueue.push(
							spawnQueue,
							{ burrow = burrowID, unitName = scavType, team = scavTeamID, squadID = squadCounter }
						)
					end
				end
			elseif not UnitDefNames[scavType] then
				Spring.Echo("[ERROR] Invalid Scav Unit Name", scavType)
			else
				Spring.Echo("[ERROR] Invalid Scav Squad", scavType)
			end
		else
			squadCounter = 0
			local squad
			local airRandom = mRandom(1, 100)
			local specialRandom = mRandom(1, 100)
			local surface = getBurrowSurface(burrowID)

			if
				waveParameters.waveTechAnger > config.airStartAnger
				and airRandom <= waveParameters.waveAirPercentage
			then
				for _ = 1, 1000 do
					local potentialSquad
					if specialRandom <= waveParameters.waveSpecialPercentage then
						if surface == "land" then
							potentialSquad =
								squadSpawnOptions.specialAirLand[mRandom(1, #squadSpawnOptions.specialAirLand)]
						elseif surface == "sea" then
							potentialSquad =
								squadSpawnOptions.specialAirSea[mRandom(1, #squadSpawnOptions.specialAirSea)]
						end
					else
						if surface == "land" then
							potentialSquad = squadSpawnOptions.basicAirLand[mRandom(1, #squadSpawnOptions.basicAirLand)]
						elseif surface == "sea" then
							potentialSquad = squadSpawnOptions.basicAirSea[mRandom(1, #squadSpawnOptions.basicAirSea)]
						end
					end
					if potentialSquad then
						if
							(
								potentialSquad.minAnger <= waveParameters.waveTechAnger
								and potentialSquad.maxAnger >= waveParameters.waveTechAnger
							)
							or (
								specialRandom <= 1
								and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
								and math.max(40, potentialSquad.maxAnger - 30) >= waveParameters.waveTechAnger
							)
						then -- Super Squad
							squad = potentialSquad
							break
						end
					end
				end
			else
				for _ = 1, 1000 do
					local potentialSquad
					if specialRandom <= waveParameters.waveSpecialPercentage then
						if surface == "land" then
							potentialSquad = squadSpawnOptions.specialLand[mRandom(1, #squadSpawnOptions.specialLand)]
						elseif surface == "sea" then
							potentialSquad = squadSpawnOptions.specialSea[mRandom(1, #squadSpawnOptions.specialSea)]
						end
						if potentialSquad then
							if
								(
									potentialSquad.minAnger <= waveParameters.waveTechAnger
									and potentialSquad.maxAnger >= waveParameters.waveTechAnger
								)
								or (
									specialRandom <= 1
									and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
									and math.max(40, potentialSquad.maxAnger - 30) >= waveParameters.waveTechAnger
								)
							then -- Super Squad
								squad = potentialSquad
								break
							end
						end
					else
						if surface == "land" then
							potentialSquad = squadSpawnOptions.basicLand[mRandom(1, #squadSpawnOptions.basicLand)]
						elseif surface == "sea" then
							potentialSquad = squadSpawnOptions.basicSea[mRandom(1, #squadSpawnOptions.basicSea)]
						end
						if potentialSquad then
							if
								(
									potentialSquad.minAnger <= waveParameters.waveTechAnger
									and potentialSquad.maxAnger >= waveParameters.waveTechAnger
								)
								or (
									specialRandom <= 1
									and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
									and math.max(40, potentialSquad.maxAnger - 30) >= waveParameters.waveTechAnger
								)
							then -- Super Squad
								squad = potentialSquad
								break
							end
						end
					end
				end
			end
			if squad then
				for _, squadTable in pairs(squad.units) do
					local unitNumber = squadTable.count
					local scavName = squadTable.unit
					if UnitDefNames[scavName] and unitNumber and unitNumber > 0 then
						for j = 1, unitNumber, 1 do
							if mRandom() <= config.spawnChance or j == 1 then
								squadCounter = squadCounter + 1
								WorkQueue.push(spawnQueue, {
									burrow = burrowID,
									unitName = scavName,
									team = scavTeamID,
									squadID = squadCounter,
								})
							end
						end
					elseif not UnitDefNames[scavName] then
						Spring.Echo("[ERROR] Invalid Scav Unit Name", scavName)
					else
						Spring.Echo("[ERROR] Invalid Scav Squad", scavName)
					end
				end
			end
			if mRandom() <= config.spawnChance then
				squad = nil
				squadCounter = 0
				for _ = 1, 1000 do
					local potentialSquad
					if surface == "land" then
						potentialSquad = squadSpawnOptions.healerLand[mRandom(1, #squadSpawnOptions.healerLand)]
					elseif surface == "sea" then
						potentialSquad = squadSpawnOptions.healerSea[mRandom(1, #squadSpawnOptions.healerSea)]
					end
					if potentialSquad then
						if
							potentialSquad.minAnger <= waveParameters.waveTechAnger
							and potentialSquad.maxAnger >= waveParameters.waveTechAnger
						then -- Super Squad
							squad = potentialSquad
							break
						end
					end
				end
				if squad then
					for _, squadTable in pairs(squad.units) do
						local unitNumber = squadTable.count
						local scavName = squadTable.unit
						if UnitDefNames[scavName] and unitNumber and unitNumber > 0 then
							for j = 1, unitNumber, 1 do
								if mRandom() <= config.spawnChance or j == 1 then
									squadCounter = squadCounter + 1
									WorkQueue.push(spawnQueue, {
										burrow = burrowID,
										unitName = scavName,
										team = scavTeamID,
										squadID = squadCounter,
									})
								end
							end
						elseif not UnitDefNames[scavName] then
							Spring.Echo("[ERROR] Invalid Scav Unit Name", scavName)
						else
							Spring.Echo("[ERROR] Invalid Scav Squad", scavName)
						end
					end
				end
			end
			if mRandom() <= 0.5 then
				for name, data in pairs(squadSpawnOptions.commanders) do
					if
						mRandom() <= config.spawnChance
						and mRandom(1, commanderOptionCount) == 1
						and not waveParameters.commanders.waveCommanders[name]
						and data.minAnger <= waveParameters.waveTechAnger
						and data.maxAnger >= waveParameters.waveTechAnger
						and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames[name].id) < data.maxAlive
						and CommandersPopulation + waveParameters.commanders.waveCommanderCount
							< limitTeamCount * 0.5 * (techAnger * 0.01)
					then
						waveParameters.commanders.waveCommanders[name] = true
						waveParameters.commanders.waveCommanderCount = waveParameters.commanders.waveCommanderCount + 1
						WorkQueue.push(
							spawnQueue,
							{ burrow = burrowID, unitName = name, team = scavTeamID, squadID = 1 }
						)
						break
					end
				end
			else
				for name, data in pairs(squadSpawnOptions.decoyCommanders) do
					if
						mRandom() <= config.spawnChance
						and mRandom(1, decoyCommanderOptionCount) == 1
						and not waveParameters.commanders.waveDecoyCommanders[name]
						and data.minAnger <= waveParameters.waveTechAnger
						and data.maxAnger >= waveParameters.waveTechAnger
						and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames[name].id) < data.maxAlive
						and DecoyCommandersPopulation + waveParameters.commanders.waveDecoyCommanderCount
							< limitTeamCount * 0.5 * (techAnger * 0.01)
					then
						waveParameters.commanders.waveDecoyCommanders[name] = true
						waveParameters.commanders.waveDecoyCommanderCount = waveParameters.commanders.waveDecoyCommanderCount
							+ 1
						WorkQueue.push(
							spawnQueue,
							{ burrow = burrowID, unitName = name, team = scavTeamID, squadID = 1 }
						)
						break
					end
				end
			end
		end
		return squadCounter
	end

	local function publishBurrowCount()
		SetGameRulesParam("scav_hiveCount", SetCount(burrows) - SetCount(bossIDs)) -- a living boss is in burrows too
	end

	function SetupBurrow(unitID, x, y, z)
		burrows[unitID] = {}
		SetUnitBlocking(unitID, false, false)
		setScavXP(unitID)
	end

	function SpawnBurrow(number)
		local foundLocation = false
		for i = 1, (number or 1) do
			local canSpawnBurrow = false
			local spread = config.burrowSize * 1.5
			local spawnPosX, spawnPosY, spawnPosZ

			if config.burrowSpawnType ~= "avoid" then
				if config.useScum and (canSpawnBurrow and GetGameSeconds >= config.gracePeriodInitial) then -- Attempt #1, find position in creep/scum (skipped if creep is disabled)
					if spread < MAPSIZEX - spread and spread < MAPSIZEZ - spread then
						for _ = 1, 1000 do
							spawnPosX = mRandom(spread, MAPSIZEX - spread)
							spawnPosZ = mRandom(spread, MAPSIZEZ - spread)
							spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
							canSpawnBurrow =
								positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
							if canSpawnBurrow then
								canSpawnBurrow =
									positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
							end
							if canSpawnBurrow then
								canSpawnBurrow = GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ)
							end
							if canSpawnBurrow then -- this is for case where they have no startbox. We don't want them spawning on top of your stuff.
								canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									true,
									true
								)
							end
							if canSpawnBurrow then
								break
							end
						end
					end
				end

				if not canSpawnBurrow then -- Attempt #3 Find some good position in Spawnbox (not Startbox)
					if lsx1 + spread < lsx2 - spread and lsz1 + spread < lsz2 - spread then
						for _ = 1, 1000 do
							spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
							spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
							spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
							canSpawnBurrow =
								positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
							if canSpawnBurrow then
								canSpawnBurrow =
									positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
							end
							if canSpawnBurrow then
								canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									true,
									true
								)
							end
							if canSpawnBurrow then
								canSpawnBurrow = positionCheckLibrary.VisibilityCheck(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									false,
									false
								)
							end
							if canSpawnBurrow then
								break
							end
						end
					end
				end

				if not canSpawnBurrow then -- Attempt #2 Force spawn in Startbox, ignore any kind of player vision
					if
						ScavStartboxXMin + spread < ScavStartboxXMax - spread
						and ScavStartboxZMin + spread < ScavStartboxZMax - spread
					then
						for _ = 1, 100 do
							spawnPosX, spawnPosZ = StartboxLib.GetRandomPos(scavAllyTeamID, spread)
							if not spawnPosX then
								break
							end
							spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
							canSpawnBurrow =
								positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
							if canSpawnBurrow then
								canSpawnBurrow =
									positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
							end
							if canSpawnBurrow and noScavStartbox then -- this is for case where they have no startbox. We don't want them spawning on top of your stuff.
								canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									true,
									true
								)
							end
							if canSpawnBurrow then
								break
							end
						end
					end
				end
			else -- Avoid Players burrow setup. Spawns anywhere that isn't in player sensor range.
				if lsx1 + spread < lsx2 - spread and lsz1 + spread < lsz2 - spread then
					for _ = 1, 100 do -- Attempt #1 Avoid all sensors
						spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
						spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
						spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
						canSpawnBurrow =
							positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
						if canSpawnBurrow then
							canSpawnBurrow =
								positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
						end
						if canSpawnBurrow then
							canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
								spawnPosX,
								spawnPosY,
								spawnPosZ,
								spread,
								scavAllyTeamID,
								true,
								true,
								true
							)
						end
						if canSpawnBurrow then
							break
						end
					end

					if not canSpawnBurrow then -- Attempt #2 Don't avoid radars
						for _ = 1, 100 do
							spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
							spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
							spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
							canSpawnBurrow =
								positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
							if canSpawnBurrow then
								canSpawnBurrow =
									positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
							end
							if canSpawnBurrow then
								canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									true,
									false
								)
							end
							if canSpawnBurrow then
								break
							end
						end
					end

					if not canSpawnBurrow then -- Attempt #3 Only avoid LoS
						for _ = 1, 100 do
							spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
							spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
							spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
							canSpawnBurrow =
								positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
							if canSpawnBurrow then
								canSpawnBurrow =
									positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
							end
							if canSpawnBurrow then
								canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
									spawnPosX,
									spawnPosY,
									spawnPosZ,
									spread,
									scavAllyTeamID,
									true,
									false,
									false
								)
							end
							if canSpawnBurrow then
								break
							end
						end
					end
				end
			end

			if
				canSpawnBurrow
				and (
					positionCheckLibrary.LandOrSeaCheck(spawnPosX, spawnPosY, spawnPosZ, config.burrowSize)
						== "mixed"
					or positionCheckLibrary.LandOrSeaCheck(spawnPosX, spawnPosY, spawnPosZ, config.burrowSize)
						== "death"
				)
			then
				canSpawnBurrow = false
			end

			if canSpawnBurrow and GetGameSeconds < config.gracePeriodInitial * 0.9 then -- Don't spawn new burrows in existing creep during grace period - Force them to spread as much as they can..... AT LEAST THAT'S HOW IT'S SUPPOSED TO WORK, lol.
				canSpawnBurrow = not GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ)
			end

			if canSpawnBurrow then
				foundLocation = true
				for name, data in pairs(config.burrowUnitsList) do
					if
						math.random() <= config.spawnChance
						and data.minAnger < math.max(1, techAnger)
						and data.maxAnger > math.max(1, techAnger)
						and not GG.UnitTypeLimits.IsAtLimit(scavTeamID, UnitDefNames[name].id)
					then
						local burrowID = CreateUnit(name, spawnPosX, spawnPosY, spawnPosZ, mRandom(0, 3), scavTeamID)
						if burrowID then
							SetupBurrow(burrowID, spawnPosX, spawnPosY, spawnPosZ)
							scavEvent("burrowSpawn")
							Spring.SpawnCEG("commander-spawn-alwaysvisible", spawnPosX, spawnPosY, spawnPosZ, 0, 0, 0)
							if GG.SpawnEnvironmentalLightning then
								GG.SpawnEnvironmentalLightning("commanderspawn", spawnPosX, spawnPosY, spawnPosZ)
							end
							Spring.PlaySoundFile(
								"commanderspawn-mono",
								0.15,
								spawnPosX,
								spawnPosY,
								spawnPosZ,
								0,
								0,
								0,
								"sfx"
							)
							GG.ComSpawnDefoliate(spawnPosX, spawnPosY, spawnPosZ)
							break
						end
					end
				end
			else
				timeOfLastSpawn = GetGameSeconds
				--playerAggression = playerAggression + (config.angerBonus*(bossAnger*0.01))
			end
		end
		return foundLocation
	end

	function updateBossLife()
		local totalHealth = 0
		local totalMaxHealth = 0
		aliveBossesMaxHealth = 0
		for bossID, status in pairs(bosses.statuses) do
			if status.isDead then
				totalMaxHealth = totalMaxHealth + status.maxHealth
			else
				local health, maxHealth = GetUnitHealth(bossID)
				if not health then
					status.isDead = true
					totalMaxHealth = totalMaxHealth + status.maxHealth
				else
					table.mergeInPlace(status, { health = health, maxHealth = maxHealth })

					totalHealth = totalHealth + health
					aliveBossesMaxHealth = aliveBossesMaxHealth + maxHealth
					totalMaxHealth = totalMaxHealth + maxHealth
				end
			end
		end

		if next(bossIDs) ~= nil and not bossOwnsStagger then
			local boltsPerBoss = math.ceil(256 / SetCount(bossIDs)) -- shared, so that many bosses do not flood the clients
			if bossStagger.currentlyStaggered == false then
				if bossStagger.CurrentHealth > 0 then
					SetGameRulesParam(
						"scavBossStaggerPercentage",
						math.ceil((bossStagger.CurrentHealth / bossStagger.Health) * 100)
					)
					for bossID, _ in pairs(bossIDs) do
						Spring.SetUnitHealth(bossID, { paralyze = 0 })
					end
				else
					bossStagger.currentlyStaggered = true
					bossStagger.CurrentTimer = bossStagger.Time + 0
					for bossID, _ in pairs(bossIDs) do
						local ux, uy, uz = Spring.GetUnitPosition(bossID)
						Spring.AddUnitDamage(bossID, 0, 1600000)
						Spring.SetUnitHealth(bossID, { paralyze = 16000000 })
						for j = 1, math.min(50, boltsPerBoss) do
							if GG.SpawnEnvironmentalLightning then
								GG.SpawnEnvironmentalLightning(
									"scavradiation",
									ux + math.random(-1000, 1000),
									uy + 100,
									uz + math.random(-1000, 1000)
								)
							else
								SpawnCEG(
									"scavradiation-lightning",
									ux + math.random(-1000, 1000),
									uy + 100,
									uz + math.random(-1000, 1000),
									0,
									0,
									0
								)
							end
						end
					end
					SetGameRulesParam(
						"scavBossStaggerPercentage",
						math.ceil((1 - (bossStagger.CurrentTimer / bossStagger.Time)) * 100)
					)
				end
			end

			if bossStagger.currentlyStaggered == true then
				bossStagger.CurrentTimer = bossStagger.CurrentTimer - 1
				if bossStagger.CurrentTimer > 0 then
					SetGameRulesParam(
						"scavBossStaggerPercentage",
						math.ceil((1 - (bossStagger.CurrentTimer / bossStagger.Time)) * 100)
					)
					for bossID, _ in pairs(bossIDs) do
						local ux, uy, uz = Spring.GetUnitPosition(bossID)
						Spring.AddUnitDamage(bossID, 0, 1600000)
						Spring.SetUnitHealth(bossID, { paralyze = 16000000 })
						for j = 1, math.min(10, boltsPerBoss) do
							if GG.SpawnEnvironmentalLightning then
								GG.SpawnEnvironmentalLightning(
									"scavradiation",
									ux + math.random(-500, 500),
									uy + 100,
									uz + math.random(-500, 500)
								)
							else
								SpawnCEG(
									"scavradiation-lightning",
									ux + math.random(-500, 500),
									uy + 100,
									uz + math.random(-500, 500),
									0,
									0,
									0
								)
							end
						end
					end
				else
					bossStagger.currentlyStaggered = false
					bossStagger.Time = bossStagger.Time + 5
					bossStagger.CurrentTimer = bossStagger.Time + 0
					bossStagger.Health = bossStagger.Health * 1.1
					bossStagger.CurrentHealth = bossStagger.Health
					SetGameRulesParam(
						"scavBossStaggerPercentage",
						math.ceil((bossStagger.CurrentHealth / bossStagger.Health) * 100)
					)
				end
			end

			if bossStagger.currentlyStaggered == false and bossStagger.CurrentHealth <= 0 then
				bossStagger.CurrentTimer = bossStagger.CurrentTimer - 1
			end

			SetGameRulesParam("scavBossStaggerActive", bossStagger.currentlyStaggered)
		end
		if totalMaxHealth and totalMaxHealth > 0 then
			SetGameRulesParam("scavBossHealth", math.floor(0.5 + ((totalHealth / totalMaxHealth) * 100)))
			ScavBossHealthPercentage = math.floor(0.5 + ((totalHealth / totalMaxHealth) * 100))
		else
			SetGameRulesParam("scavBossHealth", 0)
			ScavBossHealthPercentage = 0
		end
		SetGameRulesParam("pveBossInfo", Json.encode(bosses))
	end

	function SpawnBoss()
		if GG.UnitTypeLimits.IsAtLimit(scavTeamID, UnitDefNames[config.bossName].id) then
			return nil
		end

		local bestScore = 0
		local bestBurrowID
		local sx, sy, sz
		for burrowID, _ in pairs(burrows) do
			-- Try to spawn the boss at the 'best' burrow
			local x, y, z = GetUnitPosition(burrowID)
			if x and y and z and not bossIDs[burrowID] then
				local score = 0
				score = mRandom(1, 1000)
				if score > bestScore then
					bestScore = score
					bestBurrowID = burrowID
					sx = x
					sy = y
					sz = z
				end
			end
		end

		if sx and sy and sz then
			--if bestBurrowID then
			--	Spring.DestroyUnit(bestBurrowID, true, false)
			--end
			return CreateUnit(config.bossName, sx, sy, sz, mRandom(0, 3), scavTeamID), bestBurrowID
		end

		local x, z, y
		local tries = 0
		local canSpawnBoss = false
		repeat
			x, z = StartboxLib.GetRandomPos(scavAllyTeamID)
			if not x then
				break
			end
			y = GetGroundHeight(x, z)
			tries = tries + 1
			canSpawnBoss = positionCheckLibrary.FlatAreaCheck(x, y, z, 128, 30, true)

			if canSpawnBoss then
				if tries < maxTries * 3 then
					canSpawnBoss = positionCheckLibrary.VisibilityCheckEnemy(
						x,
						y,
						z,
						config.burrowSize,
						scavAllyTeamID,
						true,
						true,
						true
					)
				else
					canSpawnBoss = positionCheckLibrary.VisibilityCheckEnemy(
						x,
						y,
						z,
						config.burrowSize,
						scavAllyTeamID,
						true,
						true,
						false
					)
				end
			end

			if canSpawnBoss then
				canSpawnBoss = positionCheckLibrary.OccupancyCheck(x, y, z, config.burrowSize * 0.25)
			end

			if canSpawnBoss then
				canSpawnBoss = positionCheckLibrary.MapEdgeCheck(x, y, z, 256)
			end

		until canSpawnBoss == true or tries >= maxTries * 6

		if canSpawnBoss then
			return CreateUnit(config.bossName, x, y, z, mRandom(0, 3), scavTeamID)
		else
			for i = 1, 100 do
				x, z = StartboxLib.GetRandomPos(scavAllyTeamID)
				if not x then
					break
				end
				y = GetGroundHeight(x, z)

				canSpawnBoss = positionCheckLibrary.FlatAreaCheck(x, y, z, 128, 30, true)
				if canSpawnBoss then
					canSpawnBoss = positionCheckLibrary.MapEdgeCheck(x, y, z, 128)
				end
				if canSpawnBoss then
					canSpawnBoss = positionCheckLibrary.OccupancyCheck(x, y, z, 128)
				end
				if canSpawnBoss then
					return CreateUnit(config.bossName, x, y, z, mRandom(0, 3), scavTeamID)
				end
			end
		end
		return nil
	end

	local function calculateDifficultyMultiplier(peakScavPower, totalPlayerTeamPower)
		if peakScavPower == 0 or peakScavPower == nil or totalPlayerTeamPower == 0 or totalPlayerTeamPower == nil then
			return false
		end

		local ratio = peakScavPower / totalPlayerTeamPower
		if ratio >= upperScavPowerRatio then
			dynamicDifficulty = 0
		elseif ratio <= lowerScavPowerRatio then
			dynamicDifficulty = 1
		else
			dynamicDifficulty = (upperScavPowerRatio - ratio) / (upperScavPowerRatio - lowerScavPowerRatio)
		end

		dynamicDifficultyClamped = minDynamicDifficulty
			+ (dynamicDifficulty * (maxDynamicDifficulty - minDynamicDifficulty))

		return true
	end

	function Wave()
		if gameOver then
			return
		end

		peakScavPower = GG.PowerLib.TeamPeakPower(scavTeamID)
		totalPlayerTeamPower = GG.PowerLib.TotalPlayerTeamsPower()
		local couldDetermineDifficulty = calculateDifficultyMultiplier(peakScavPower, totalPlayerTeamPower)
		squadManagerKillerLoop()

		Spring.Log(
			"Dynamic Difficulty",
			LOG.INFO,
			"Scavengers dynamicDifficultyClamped:  " .. tostring(dynamicDifficultyClamped)
		)

		waveParameters.baseCooldown = waveParameters.baseCooldown - 1
		waveParameters.airWave.cooldown = waveParameters.airWave.cooldown - 1
		waveParameters.basicWave.cooldown = waveParameters.basicWave.cooldown - 1
		waveParameters.specialWave.cooldown = waveParameters.specialWave.cooldown - 1
		waveParameters.smallWave.cooldown = waveParameters.smallWave.cooldown - 1
		waveParameters.largerWave.cooldown = waveParameters.largerWave.cooldown - 1
		waveParameters.hugeWave.cooldown = waveParameters.hugeWave.cooldown - 1
		waveParameters.epicWave.cooldown = waveParameters.epicWave.cooldown - 1
		--waveParameters.frontbusters.cooldown = waveParameters.frontbusters.cooldown - 1

		if not couldDetermineDifficulty then
			return -- scavs were reported to have zero peak power, most likely
		end

		waveParameters.waveSpecialPercentage = mRandom(5, 50)
		waveParameters.waveAirPercentage = mRandom(10, 25)

		waveParameters.waveSizeMultiplier = 1
		waveParameters.waveTimeMultiplier = 1

		--waveParameters.frontbusters.units = {}
		--waveParameters.frontbusters.unitCount = 0

		waveParameters.commanders.waveCommanders = {}
		waveParameters.commanders.waveCommanderCount = 0

		waveParameters.commanders.waveDecoyCommanders = {}
		waveParameters.commanders.waveDecoyCommanderCount = 0

		if waveParameters.baseCooldown <= 0 or math.max(1, techAnger) < config.tierConfiguration[2].minAnger then
			-- special waves
			if math.max(1, techAnger) < config.tierConfiguration[2].minAnger then
				waveParameters.waveSizeMultiplier =
					math.min(waveParameters.waveSizeMultiplier, math.max(1, techAnger) * 0.1)
				waveParameters.waveTimeMultiplier =
					math.min(waveParameters.waveTimeMultiplier, math.max(1, techAnger) * 0.1)

				waveParameters.waveAirPercentage = 20
				waveParameters.waveSpecialPercentage = 0
			elseif
				waveParameters.waveTechAnger > config.airStartAnger
				and waveParameters.airWave.cooldown <= 0
				and mRandom() <= config.spawnChance
			then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.airWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = 0
				waveParameters.waveAirPercentage = 50
				waveParameters.waveSizeMultiplier = 2
				waveParameters.waveTimeMultiplier = 0.5
			elseif waveParameters.specialWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.specialWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = 50
				waveParameters.waveAirPercentage = 0
			elseif waveParameters.basicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.basicWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = 0
				waveParameters.waveAirPercentage = 0
			elseif waveParameters.smallWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.smallWave.cooldown = mRandom(0, 10)

				waveParameters.waveSizeMultiplier = 0.5
				waveParameters.waveTimeMultiplier = 0.5
			elseif waveParameters.largerWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.largerWave.cooldown = mRandom(0, 25)

				waveParameters.waveSizeMultiplier = 1.5
				waveParameters.waveTimeMultiplier = 1.25

				waveParameters.waveAirPercentage = mRandom(5, 20)
				waveParameters.waveSpecialPercentage = mRandom(5, 40)
			elseif waveParameters.hugeWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.hugeWave.cooldown = mRandom(0, 50)

				waveParameters.waveSizeMultiplier = 3
				waveParameters.waveTimeMultiplier = 1.5

				waveParameters.waveAirPercentage = mRandom(5, 15)
				waveParameters.waveSpecialPercentage = mRandom(5, 25)
			elseif waveParameters.epicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.epicWave.cooldown = mRandom(0, 100)

				waveParameters.waveSizeMultiplier = 5
				waveParameters.waveTimeMultiplier = 2.5

				waveParameters.waveAirPercentage = mRandom(5, 10)
				waveParameters.waveSpecialPercentage = mRandom(5, 10)
			end
		end

		local cCount = 0
		local loopCounter = 0
		local squadCounter = 0

		waveParameters.waveTechAnger = math.min(999, techAnger * dynamicDifficultyClamped)
		waveParameters.waveSizeMultiplier = waveParameters.waveSizeMultiplier * dynamicDifficultyClamped

		local burrowSurfaces = {} -- getBurrowSurface per burrow, cached for the duration of this wave
		repeat
			loopCounter = loopCounter + 1
			for burrowID in pairs(burrows) do
				if mRandom() <= config.spawnChance then
					squadCounter = 0
					local airRandom = mRandom(1, 100)
					local specialRandom = mRandom(1, 100)
					local squad
					local surface = burrowSurfaces[burrowID]
					if not surface then
						surface = getBurrowSurface(burrowID)
						burrowSurfaces[burrowID] = surface
					end
					if
						waveParameters.waveTechAnger > config.airStartAnger
						and airRandom <= waveParameters.waveAirPercentage
					then
						for _ = 1, 1000 do
							local potentialSquad
							if specialRandom <= waveParameters.waveSpecialPercentage then
								if surface == "land" then
									potentialSquad =
										squadSpawnOptions.specialAirLand[mRandom(1, #squadSpawnOptions.specialAirLand)]
								elseif surface == "sea" then
									potentialSquad =
										squadSpawnOptions.specialAirSea[mRandom(1, #squadSpawnOptions.specialAirSea)]
								end
							else
								if surface == "land" then
									potentialSquad =
										squadSpawnOptions.basicAirLand[mRandom(1, #squadSpawnOptions.basicAirLand)]
								elseif surface == "sea" then
									potentialSquad =
										squadSpawnOptions.basicAirSea[mRandom(1, #squadSpawnOptions.basicAirSea)]
								end
							end
							if potentialSquad then
								if
									(
										potentialSquad.minAnger <= waveParameters.waveTechAnger
										and potentialSquad.maxAnger >= waveParameters.waveTechAnger
									)
									or (
										specialRandom <= 1
										and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
										and math.max(40, potentialSquad.maxAnger - 30)
											>= waveParameters.waveTechAnger
									)
								then -- Super Squad
									squad = potentialSquad
									break
								end
							end
						end
					else
						for _ = 1, 1000 do
							local potentialSquad
							if specialRandom <= waveParameters.waveSpecialPercentage then
								if surface == "land" then
									potentialSquad =
										squadSpawnOptions.specialLand[mRandom(1, #squadSpawnOptions.specialLand)]
								elseif surface == "sea" then
									potentialSquad =
										squadSpawnOptions.specialSea[mRandom(1, #squadSpawnOptions.specialSea)]
								end
								if potentialSquad then
									if
										(
											potentialSquad.minAnger <= waveParameters.waveTechAnger
											and potentialSquad.maxAnger >= waveParameters.waveTechAnger
										)
										or (
											specialRandom <= 1
											and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
											and math.max(40, potentialSquad.maxAnger - 30)
												>= waveParameters.waveTechAnger
										)
									then -- Super Squad
										squad = potentialSquad
										break
									end
								end
							else
								if surface == "land" then
									potentialSquad =
										squadSpawnOptions.basicLand[mRandom(1, #squadSpawnOptions.basicLand)]
								elseif surface == "sea" then
									potentialSquad = squadSpawnOptions.basicSea[mRandom(1, #squadSpawnOptions.basicSea)]
								end
								if potentialSquad then
									if
										(
											potentialSquad.minAnger <= waveParameters.waveTechAnger
											and potentialSquad.maxAnger >= waveParameters.waveTechAnger
										)
										or (
											specialRandom <= 1
											and math.max(10, potentialSquad.minAnger - 30) <= waveParameters.waveTechAnger
											and math.max(40, potentialSquad.maxAnger - 30)
												>= waveParameters.waveTechAnger
										)
									then -- Super Squad
										squad = potentialSquad
										break
									end
								end
							end
						end
					end
					if squad then
						for _, squadTable in pairs(squad.units) do
							local unitNumber = squadTable.count
							local scavName = squadTable.unit
							if UnitDefNames[scavName] and unitNumber and unitNumber > 0 then
								for j = 1, unitNumber, 1 do
									if mRandom() <= config.spawnChance or j == 1 then
										squadCounter = squadCounter + 1
										WorkQueue.push(spawnQueue, {
											burrow = burrowID,
											unitName = scavName,
											team = scavTeamID,
											squadID = squadCounter,
										})
										cCount = cCount + 1
									end
								end
							elseif not UnitDefNames[scavName] then
								Spring.Echo("[ERROR] Invalid Scav Unit Name", scavName)
							else
								Spring.Echo("[ERROR] Invalid Scav Squad", scavName)
							end
						end
					end
					if mRandom() <= config.spawnChance and loopCounter == 1 then
						squad = nil
						squadCounter = 0
						for _ = 1, 1000 do
							local potentialSquad
							if surface == "land" then
								potentialSquad = squadSpawnOptions.healerLand[mRandom(1, #squadSpawnOptions.healerLand)]
							elseif surface == "sea" then
								potentialSquad = squadSpawnOptions.healerSea[mRandom(1, #squadSpawnOptions.healerSea)]
							end
							if potentialSquad then
								if
									potentialSquad.minAnger <= waveParameters.waveTechAnger
									and potentialSquad.maxAnger >= waveParameters.waveTechAnger
								then -- Super Squad
									squad = potentialSquad
									break
								end
							end
						end
						if squad then
							for _, squadTable in pairs(squad.units) do
								local unitNumber = squadTable.count
								local scavName = squadTable.unit
								if UnitDefNames[scavName] and unitNumber and unitNumber > 0 then
									for j = 1, unitNumber, 1 do
										if mRandom() <= config.spawnChance or j == 1 then
											squadCounter = squadCounter + 1
											WorkQueue.push(spawnQueue, {
												burrow = burrowID,
												unitName = scavName,
												team = scavTeamID,
												squadID = squadCounter,
											})
											cCount = cCount + 1
										end
									end
								elseif not UnitDefNames[scavName] then
									Spring.Echo("[ERROR] Invalid Scav Unit Name", scavName)
								else
									Spring.Echo("[ERROR] Invalid Scav Squad", scavName)
								end
							end
						end
					end
					if mRandom() <= 0.5 then
						for name, data in pairs(squadSpawnOptions.commanders) do
							if
								mRandom() <= config.spawnChance
								and mRandom(1, commanderOptionCount) == 1
								and not waveParameters.commanders.waveCommanders[name]
								and data.minAnger <= waveParameters.waveTechAnger
								and data.maxAnger >= waveParameters.waveTechAnger
								and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames[name].id) < data.maxAlive
								and CommandersPopulation + waveParameters.commanders.waveCommanderCount
									< limitTeamCount * (techAnger * 0.01)
							then
								waveParameters.commanders.waveCommanders[name] = true
								waveParameters.commanders.waveCommanderCount = waveParameters.commanders.waveCommanderCount
									+ 1
								WorkQueue.push(
									spawnQueue,
									{ burrow = burrowID, unitName = name, team = scavTeamID, squadID = 1 }
								)
								cCount = cCount + 1
								break
							end
						end
					else
						for name, data in pairs(squadSpawnOptions.decoyCommanders) do
							if
								mRandom() <= config.spawnChance
								and mRandom(1, decoyCommanderOptionCount) == 1
								and not waveParameters.commanders.waveDecoyCommanders[name]
								and data.minAnger <= waveParameters.waveTechAnger
								and data.maxAnger >= waveParameters.waveTechAnger
								and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames[name].id) < data.maxAlive
								and DecoyCommandersPopulation
										+ waveParameters.commanders.waveDecoyCommanderCount
									< limitTeamCount * (techAnger * 0.01)
							then
								waveParameters.commanders.waveDecoyCommanders[name] = true
								waveParameters.commanders.waveDecoyCommanderCount = waveParameters.commanders.waveDecoyCommanderCount
									+ 1
								WorkQueue.push(
									spawnQueue,
									{ burrow = burrowID, unitName = name, team = scavTeamID, squadID = 1 }
								)
								cCount = cCount + 1
								break
							end
						end
					end
					--if mRandom() <= config.spawnChance and waveParameters.frontbusters.cooldown <= 0 then
					--	for attempt = 1,10 do
					--		local squad = squadSpawnOptions.frontbusters[math.random(1, #squadSpawnOptions.frontbusters)]
					--		if squad and squad.surface and ((surface == "land" and squad.surface ~= "sea") or (surface == "sea" and squad.surface ~= "land")) then
					--			if mRandom() <= config.spawnChance and (not waveParameters.frontbusters.units[squad.name]) and squad.minAnger <= waveParameters.waveTechAnger and squad.maxAnger >= waveParameters.waveTechAnger and Spring.GetTeamUnitDefCount(scavTeamID, UnitDefNames[squad.name].id) < squad.maxAlive and waveParameters.frontbusters.unitCount == 0 then
					--				for i = 1, math.ceil(squad.squadSize*config.spawnChance*((waveTeamCount*config.scavPerPlayerMultiplier)+(1-config.scavPerPlayerMultiplier))) do
					--					waveParameters.frontbusters.units[squad.name] = true
					--					waveParameters.frontbusters.unitCount = waveParameters.frontbusters.unitCount + 1
					--					WorkQueue.push(spawnQueue, { burrow = burrowID, unitName = squad.name, team = scavTeamID, squadID = 1, alwaysVisible = true })
					--					cCount = cCount + 1
					--				end
					--				waveParameters.frontbusters.cooldown = math.random(3,5)
					--				break
					--			end
					--		end
					--	end
					--end
				end
			end
		until cCount > currentMaxWaveSize * waveParameters.waveSizeMultiplier
			or loopCounter >= 200 * config.scavSpawnMultiplier

		if config.useWaveMsg then
			scavEvent("wave", cCount)
		end

		-- The next wave waits until all units are created, so take at most a third of the time until it is due.
		local framesToNextWave = config.scavSpawnRate * waveParameters.waveTimeMultiplier * Game.gameSpeed
		spawnQueue.maxDelay = math.clamp(math.floor(framesToNextWave / 3), 1, maxSpawnDelay)

		return cCount
	end

	local function isOnSurface(surfaceType, y)
		return not (surfaceType == "land" and y <= 0 or surfaceType == "sea" and y > 0)
	end

	function spawnCreepStructure(unitDefName, unitSettings, spread)
		local canSpawnStructure = false
		spread = spread or 128
		local spawnPosX, spawnPosY, spawnPosZ

		if config.useScum then -- If creep/scum is enabled, only allow to spawn turrets on the creep
			if spread < MAPSIZEX - spread and spread < MAPSIZEZ - spread then
				for _ = 1, 5 do
					spawnPosX = mRandom(spread, MAPSIZEX - spread)
					spawnPosZ = mRandom(spread, MAPSIZEZ - spread)
					spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
					canSpawnStructure = GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ)
					if canSpawnStructure then
						canSpawnStructure =
							positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
					end
					if canSpawnStructure then
						canSpawnStructure = positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
					end
					if canSpawnStructure then
						canSpawnStructure = positionCheckLibrary.VisibilityCheckEnemy(
							spawnPosX,
							spawnPosY,
							spawnPosZ,
							spread,
							scavAllyTeamID,
							true,
							true,
							true
						)
					end
					if canSpawnStructure then
						break
					end
				end
			end
		else -- Otherwise use Scav LoS as creep with Players sensors being the safety zone
			for _ = 1, 5 do
				spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
				spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
				spawnPosY = Spring.GetGroundHeight(spawnPosX, spawnPosZ)
				canSpawnStructure =
					positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
				if canSpawnStructure then
					canSpawnStructure = positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
				end
				if canSpawnStructure then
					canSpawnStructure = positionCheckLibrary.VisibilityCheckEnemy(
						spawnPosX,
						spawnPosY,
						spawnPosZ,
						spread,
						scavAllyTeamID,
						true,
						true,
						true
					)
				end
				if canSpawnStructure then
					canSpawnStructure = not (
						positionCheckLibrary.VisibilityCheck(
							spawnPosX,
							spawnPosY,
							spawnPosZ,
							spread,
							scavAllyTeamID,
							true,
							false,
							false
						)
					) -- we need to reverse result of this, because we want this to be true when pos is in LoS of Scav team, and the visibility check does the opposite.
				end
				if canSpawnStructure then
					break
				end
			end
		end
		-- The surface is not part of the search, where it would give more sea turrets.
		if canSpawnStructure and isOnSurface(unitSettings.surfaceType, spawnPosY) then
			local structureUnitID =
				Spring.CreateUnit(unitDefName, spawnPosX, spawnPosY, spawnPosZ, mRandom(0, 3), scavTeamID)
			if structureUnitID then
				SetUnitBlocking(structureUnitID, false, false)
				return structureUnitID, spawnPosX, spawnPosY, spawnPosZ
			end
		end
	end

	local function canAddTurret(unitDefName, maxAllowedToSpawn)
		local unitDefID = UnitDefNames[unitDefName].id
		return Spring.GetTeamUnitDefCount(scavTeamID, unitDefID) <= maxAllowedToSpawn
			and not GG.UnitTypeLimits.IsAtLimit(scavTeamID, unitDefID)
	end

	local function placeTurret(turret)
		local uName = turret.unitName
		if not canAddTurret(uName, turret.maxAllowedToSpawn) then -- those placed since the wave count too
			return 0
		end
		local width, depth = GetFootprintSize(UnitDefNames[uName])
		local attempts = 0
		repeat
			attempts = attempts + 1
			local turretUnitID, spawnPosX, spawnPosY, spawnPosZ =
				spawnCreepStructure(uName, turret.settings, (width + depth) / 2 + 32)
			if turretUnitID then
				setScavXP(turretUnitID)
				if UnitDefNames[uName].isFactory then
					Spring.GiveOrderToUnit(turretUnitID, CMD.FIGHT, {
						spawnPosX + mRandom(-256, 256),
						spawnPosY,
						spawnPosZ + mRandom(-256, 256),
					}, { "meta" })
				elseif UnitDefNames[uName].isBuilder then -- only with tweakdefs, our own turrets cannot build
					Spring.GiveOrderToUnit(turretUnitID, CMD.PATROL, {
						spawnPosX + mRandom(-128, 128),
						spawnPosY,
						spawnPosZ + mRandom(-128, 128),
					}, { "meta" })
				end
			end
		until turretUnitID or attempts > 10
	end

	-- Not all in the frame of their wave: the engine levels the ground under each, which takes over a millisecond.
	function placeTurrets()
		if turretWavesRequested > 0 and turretQueue.pending == 0 then
			turretWavesRequested = turretWavesRequested - 1
			spawnCreepStructuresWave()
		end
		WorkQueue.drain(turretQueue, placeTurret)
	end

	function spawnCreepStructuresWave()
		for uName, uSettings in pairs(config.scavTurrets) do
			if not uSettings.maxBossAnger then
				uSettings.maxBossAnger = uSettings.minBossAnger + 100
			end
			if
				uSettings.minBossAnger <= waveParameters.waveTechAnger
				and uSettings.maxBossAnger >= waveParameters.waveTechAnger
			then
				local numOfTurrets = (uSettings.spawnedPerWave * (1 - config.scavPerPlayerMultiplier))
					+ (uSettings.spawnedPerWave * config.scavPerPlayerMultiplier) * (math.min(limitTeamCount, 8))
				local maxExisting = (uSettings.maxExisting * (1 - config.scavPerPlayerMultiplier))
					+ (uSettings.maxExisting * config.scavPerPlayerMultiplier) * (math.min(limitTeamCount, 8))
				local maxAllowedToSpawn
				if waveParameters.waveTechAnger <= 100 then -- i don't know how this works but it does. scales maximum amount of turrets allowed to spawn with techAnger.
					maxAllowedToSpawn = math.ceil(
						maxExisting
							* (
								(waveParameters.waveTechAnger - uSettings.minBossAnger)
								/ (
									math.min(
										100 - uSettings.minBossAnger,
										uSettings.maxBossAnger - uSettings.minBossAnger
									)
								)
							)
					)
				else
					maxAllowedToSpawn = math.ceil(maxExisting * (waveParameters.waveTechAnger * 0.01))
				end
				--Spring.Echo(uName,"MaxExisting",maxExisting,"MaxAllowed",maxAllowedToSpawn)
				for i = 1, math.ceil(numOfTurrets) do
					if
						mRandom() < config.spawnChance * math.min((GetGameSeconds / config.gracePeriodInitial), 1)
						and UnitDefNames[uName]
						and canAddTurret(uName, maxAllowedToSpawn)
					then
						if i <= numOfTurrets or math.random() <= numOfTurrets % 1 then
							WorkQueue.push(
								turretQueue,
								{ unitName = uName, settings = uSettings, maxAllowedToSpawn = maxAllowedToSpawn }
							)
						end
					end
				end
			end
		end
	end

	function SpawnMinions(unitID, unitDefID)
		local unitName = UnitDefs[unitDefID].name
		if config.scavMinions[unitName] then
			local minion = config.scavMinions[unitName][mRandom(1, #config.scavMinions[unitName])]
			SpawnRandomOffWaveSquad(unitID, minion, 4)
		end
	end

	-- Not done at once: gadgets behind this one would see UnitDestroyed before UnitCreated.
	function requestSwap(unitID, swapName)
		if swapName ~= nil then
			WorkQueue.push(swapQueue, { unitID = unitID, name = swapName })
		end
	end

	local function swapUnit(swap)
		local unitID = swap.unitID
		if GetUnitIsDead(unitID) ~= false or Spring.GetUnitTeam(unitID) ~= scavTeamID then
			return 0 -- nothing replaced, so the next one gets its place in this frame
		end
		local x, y, z = GetUnitPosition(unitID)
		local facing = GetUnitBuildFacing(unitID) or 0
		DestroyUnit(unitID, true, true)
		if swap.name then
			CreateUnit(swap.name, x, y, z, facing, scavTeamID)
		end
	end

	function swapUnits()
		WorkQueue.drain(swapQueue, swapUnit)
	end

	--------------------------------------------------------------------------------
	-- Call-ins
	--------------------------------------------------------------------------------
	function gadget:UnitCreated(unitID, unitDefID, unitTeam)
		if unitTeam == scavTeamID then
			local _, maxH = Spring.GetUnitHealth(unitID)
			Spring.SetUnitHealth(unitID, maxH)
			if not UnitDefs[unitDefID].customParams.isscavenger then
				requestSwap(unitID, swapWhenCreated[unitDefID])
				return
			else
				Spring.GiveOrderToUnit(unitID, CMD.FIRE_STATE, { config.defaultScavFirestate }, 0)
				GG.ScavengersSpawnEffectUnitID(unitID)
				if UnitDefs[unitDefID].canCloak then
					Spring.GiveOrderToUnit(unitID, 37382, { 1 }, 0)
				end
				if squadSpawnOptions.commanders[UnitDefs[unitDefID].name] then
					CommandersPopulation = CommandersPopulation + 1
					--Spring.Echo("Scav Commander Population Now: ", CommandersPopulation)
				end
				if squadSpawnOptions.decoyCommanders[UnitDefs[unitDefID].name] then
					DecoyCommandersPopulation = DecoyCommandersPopulation + 1
					--Spring.Echo("Scav Decoy Commander Population Now: ", DecoyCommandersPopulation)
				end
				return
			end
		end

		capturableUnits[unitID % 4][unitID] = true
		squadPotentialTarget:Remove(unitID)
		squadPotentialHighValueTarget:Remove(unitID)
		if not UnitDefs[unitDefID].canMove then
			squadPotentialTarget:Add(unitID)
			if config.highValueTargets[unitDefID] then
				squadPotentialHighValueTarget:Add(unitID)
			end
		end
		if config.ecoBuildingsPenalty[unitDefID] then
			playerAggressionEcoValue = playerAggressionEcoValue
				+ (config.ecoBuildingsPenalty[unitDefID] / (config.bossTime / 3600)) -- scale to 60minutes = 3600seconds boss time
		end
	end

	function gadget:UnitPreDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if
			unitTeam ~= scavTeamID
			and attackerTeam ~= scavTeamID
			and not bossIDs[unitID]
			and not bossIDs[attackerID]
		then
			return damage, 1
		end

		if attackerTeam == scavTeamID then
			damage = damage * config.damageMod
		end

		if unitTeam == scavTeamID then
			damage = damage / config.healthMod
		end

		if bossIDs[unitID] then -- Boss Resistance
			if attackerDefID then
				if weaponID == -1 and damage > 1 then
					damage = 1
				end

				if ScavBossHealthPercentage then
					if ScavBossHealthPercentage > 50 then
						damage = damage * 2
					elseif ScavBossHealthPercentage > 25 then
					elseif ScavBossHealthPercentage > 10 then
						damage = damage * 0.75
					elseif ScavBossHealthPercentage > 5 then
						damage = damage * 0.5
					elseif ScavBossHealthPercentage <= 5 then
						damage = damage * 0.25
					end
				end

				local staggerMult = UnitDefStaggerMultiplier[attackerDefID]
				attackerDefID = tostring(attackerDefID)
				local resistMult = config.bossResistanceMult
				if not bossResistance[attackerDefID] then
					bossResistance[attackerDefID] = {
						damage = damage * 5 * resistMult,
						notify = 0,
					}
				end
				local br = bossResistance[attackerDefID]
				local resistPercent = math.min(br.damage / aliveBossesMaxHealth, 0.95)
				if resistPercent > 0.5 then
					if br.notify == 0 then
						scavEvent("bossResistance", tonumber(attackerDefID))
						br.notify = 1
					end
				end

				local staggerDamage = math.max(damage * 0.25, math.min(damage * (1 - resistPercent) * 2, damage))
				bossStagger.CurrentHealth = bossStagger.CurrentHealth
					- staggerDamage * staggerMult / math.sqrt(nTotalBosses)

				if bossStagger.currentlyStaggered then
					damage = damage - (damage * resistPercent * 0.5)
					bossStagger.CurrentTimer = bossStagger.CurrentTimer - (damage * 0.0001)
					local ux, uy, uz = Spring.GetUnitPosition(unitID)
					if GG.SpawnEnvironmentalLightning then
						GG.SpawnEnvironmentalLightning(
							"scavradiation",
							ux + math.random(-500, 500),
							uy + 100,
							uz + math.random(-500, 500)
						)
					else
						SpawnCEG(
							"scavradiation-lightning",
							ux + math.random(-500, 500),
							uy + 100,
							uz + math.random(-500, 500),
							0,
							0,
							0
						)
					end
				else
					damage = damage - (damage * resistPercent)
				end

				br.damage = br.damage + (damage * 5 * resistMult)
				br.percent = resistPercent
			else
				damage = 1
			end
			return damage
		end

		if attackerID and bossIDs[attackerID] then -- Boss Resistance
			if ScavBossHealthPercentage then
				if ScavBossHealthPercentage > 50 then
					damage = damage * 0.25
				elseif ScavBossHealthPercentage > 25 then
					damage = damage * 0.5
				elseif ScavBossHealthPercentage > 10 then
					damage = damage * 0.75
				elseif ScavBossHealthPercentage > 5 then
				elseif ScavBossHealthPercentage <= 5 then
					damage = damage * 2
				end
			end
		end
		return damage, 1
	end

	-- A jump away from its meal costs the boss most of its hunger, and it gets no other order while it eats.
	local function isEating(unitID)
		return Spring.GetUnitRulesParam(unitID, "scavboss_eating") == 1
			or (Spring.GetUnitRulesParam(unitID, "scavboss_feed_state") or 0) > 0
	end

	UnitReactionsTimeout = {}
	UnitLifetimeResetTimeout = {}
	function gadget:UnitDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if unitTeam ~= scavTeamID and attackerTeam ~= scavTeamID and not bossIDs[unitID] then
			return
		end

		if not UnitReactionsTimeout[unitID] then
			UnitReactionsTimeout[unitID] = 0
		end
		if UnitReactionsTimeout[unitID] and UnitReactionsTimeout[unitID] < GetGameSeconds - 2 then
			if
				config.scavBehaviours.SKIRMISH[attackerDefID]
				and (unitTeam ~= scavTeamID)
				and (attackerTeam == scavTeamID)
				and attackerID
				and (mRandom() < config.scavBehaviours.SKIRMISH[attackerDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ux, uy, uz = GetUnitPosition(unitID)
				local x, y, z = GetUnitPosition(attackerID)
				if x and ux then
					local angle = math.atan2(ux - x, uz - z)
					local sinA, cosA = math.sin(angle), math.cos(angle)
					local distance = mRandom(
						math.ceil(config.scavBehaviours.SKIRMISH[attackerDefID].distance * 0.75),
						math.floor(config.scavBehaviours.SKIRMISH[attackerDefID].distance * 1.25)
					)
					local dx, dz = sinA * distance, cosA * distance
					if
						config.scavBehaviours.SKIRMISH[attackerDefID].teleport
						and (unitTeleportCooldown[attackerID] or 1) < GetGameFrame
						and positionCheckLibrary.FlatAreaCheck(x - dx, y, z - dz, 64, 30, false)
						and positionCheckLibrary.MapEdgeCheck(x - dx, y, z - dz, 64)
						and positionCheckLibrary.OccupancyCheck(x - dx, y, z - dz, 64)
					then
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, x, y, z)
						SetUnitPosition(attackerID, x - dx, z - dz)
						GiveOrderToUnit(attackerID, CMD.STOP, 0, 0)
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, x - dx, y, z - dz)
						unitTeleportCooldown[attackerID] = GetGameFrame
							+ config.scavBehaviours.SKIRMISH[attackerDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(attackerID, CMD.MOVE, { x - dx, y, z - dz }, {})
					end
					unitCowardCooldown[attackerID] = GetGameFrame + 900
				end
			elseif
				config.scavBehaviours.COWARD[unitDefID]
				and (unitTeam == scavTeamID)
				and attackerID
				and (mRandom() < config.scavBehaviours.COWARD[unitDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local curH, maxH = GetUnitHealth(unitID)
				if curH and maxH and curH < (maxH * 0.8) and not isEating(unitID) then
					local ax, ay, az = GetUnitPosition(attackerID)
					local x, y, z = GetUnitPosition(unitID)
					if x and ax then
						local angle = math.atan2(ax - x, az - z)
						local sinA, cosA = math.sin(angle), math.cos(angle)
						local distance = mRandom(
							math.ceil(config.scavBehaviours.COWARD[unitDefID].distance * 0.75),
							math.floor(config.scavBehaviours.COWARD[unitDefID].distance * 1.25)
						)
						local dx, dz = sinA * distance, cosA * distance
						if
							config.scavBehaviours.COWARD[unitDefID].teleport
							and (unitTeleportCooldown[unitID] or 1) < GetGameFrame
							and positionCheckLibrary.FlatAreaCheck(x - dx, y, z - dz, 64, 30, false)
							and positionCheckLibrary.MapEdgeCheck(x - dx, y, z - dz, 64)
							and positionCheckLibrary.OccupancyCheck(x - dx, y, z - dz, 64)
						then
							GG.ScavengersSpawnEffectUnitDefID(unitDefID, x, y, z)
							SetUnitPosition(unitID, x - dx, z - dz)
							GiveOrderToUnit(unitID, CMD.STOP, 0, 0)
							GG.ScavengersSpawnEffectUnitDefID(unitDefID, x - dx, y, z - dz)
							unitTeleportCooldown[unitID] = GetGameFrame
								+ config.scavBehaviours.COWARD[unitDefID].teleportcooldown * 30
						else
							GiveOrderToUnit(unitID, CMD.MOVE, { x - dx, y, z - dz }, {})
						end
						unitCowardCooldown[unitID] = GetGameFrame + 900
					end
				end
			elseif
				config.scavBehaviours.BERSERK[unitDefID]
				and (unitTeam == scavTeamID)
				and attackerID
				and (mRandom() < config.scavBehaviours.BERSERK[unitDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ax, ay, az = GetUnitPosition(attackerID)
				local x, y, z = GetUnitPosition(unitID)
				local separation = GetUnitSeparation(unitID, attackerID)
				if ax and separation < (config.scavBehaviours.BERSERK[unitDefID].distance or 10000) then
					ax = ax + mRandom(-256, 256)
					az = az + mRandom(-256, 256)
					if
						config.scavBehaviours.BERSERK[unitDefID].teleport
						and (unitTeleportCooldown[unitID] or 1) < GetGameFrame
						and positionCheckLibrary.FlatAreaCheck(ax, ay, az, 128, 30, false)
						and positionCheckLibrary.MapEdgeCheck(ax, ay, az, 128)
						and positionCheckLibrary.OccupancyCheck(ax, ay, az, 64)
					then
						GG.ScavengersSpawnEffectUnitDefID(unitDefID, x, y, z)
						SetUnitPosition(unitID, ax, ay, az)
						GiveOrderToUnit(unitID, CMD.STOP, 0, 0)
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, ax, ay, az)
						unitTeleportCooldown[unitID] = GetGameFrame
							+ config.scavBehaviours.BERSERK[unitDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(unitID, CMD.MOVE, { ax, ay, az }, {})
					end
					unitCowardCooldown[unitID] = GetGameFrame + 900
				end
			elseif
				config.scavBehaviours.BERSERK[attackerDefID]
				and (unitTeam ~= scavTeamID)
				and (attackerTeam == scavTeamID)
				and attackerID
				and (mRandom() < config.scavBehaviours.BERSERK[attackerDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ax, ay, az = GetUnitPosition(unitID)
				local x, y, z = GetUnitPosition(attackerID)
				local separation = GetUnitSeparation(unitID, attackerID)
				if ax and separation < (config.scavBehaviours.BERSERK[attackerDefID].distance or 10000) then
					ax = ax + mRandom(-256, 256)
					az = az + mRandom(-256, 256)
					if
						config.scavBehaviours.BERSERK[attackerDefID].teleport
						and (unitTeleportCooldown[attackerID] or 1) < GetGameFrame
						and positionCheckLibrary.FlatAreaCheck(ax, ay, az, 128, 30, false)
						and positionCheckLibrary.MapEdgeCheck(ax, ay, az, 128)
						and positionCheckLibrary.OccupancyCheck(ax, ay, az, 64)
					then
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, x, y, z)
						SetUnitPosition(attackerID, ax, ay, az)
						GiveOrderToUnit(attackerID, CMD.STOP, 0, 0)
						GG.ScavengersSpawnEffectUnitDefID(unitDefID, ax, ay, az)
						unitTeleportCooldown[attackerID] = GetGameFrame
							+ config.scavBehaviours.BERSERK[attackerDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(attackerID, CMD.MOVE, { ax, ay, az }, {})
					end
					unitCowardCooldown[attackerID] = GetGameFrame + 900
				end
			end
		end

		if bossIDs[unitID] then
			if attackerTeam and attackerTeam ~= scavTeamID then
				bosses.playerDamages[tostring(attackerTeam)] = (bosses.playerDamages[tostring(attackerTeam)] or 0)
					+ damage
			end
		end

		if not UnitLifetimeResetTimeout[unitID] then
			UnitLifetimeResetTimeout[unitID] = 0
		end
		if
			(unitTeam == scavTeamID or attackerTeam == scavTeamID)
			and UnitLifetimeResetTimeout[unitID] < GetGameSeconds - 60
		then
			UnitLifetimeResetTimeout[unitID] = GetGameSeconds
			if
				unitID
				and unitSquadTable[unitID]
				and squadsTable[unitSquadTable[unitID]]
				and squadsTable[unitSquadTable[unitID]].squadLife
				and squadsTable[unitSquadTable[unitID]].squadLife < 2
			then
				squadsTable[unitSquadTable[unitID]].squadLife = 10
			end
			if
				attackerID
				and unitSquadTable[attackerID]
				and squadsTable[unitSquadTable[attackerID]]
				and squadsTable[unitSquadTable[attackerID]].squadLife
				and squadsTable[unitSquadTable[attackerID]].squadLife < 2
			then
				squadsTable[unitSquadTable[attackerID]].squadLife = 10
			end
		end
	end

	function gadget:Initialize()
		if GetGameFrame > 0 then -- reloaded during the game, so there is no GameStart
			gadget:SetInitialSpawnBox()
		end
	end

	function gadget:GameStart()
		gadget:SetInitialSpawnBox()
	end

	function gadget:SetInitialSpawnBox()
		if
			config.burrowSpawnType == "initialbox"
			or config.burrowSpawnType == "alwaysbox"
			or config.burrowSpawnType == "initialbox_post"
		then
			local _, _, _, _, _, luaAllyID = Spring.GetTeamInfo(scavTeamID, false)
			if luaAllyID then
				lsx1, lsz1, lsx2, lsz2 = ScavStartboxXMin, ScavStartboxZMin, ScavStartboxXMax, ScavStartboxZMax
				if not lsx1 or not lsz1 or not lsx2 or not lsz2 then
					config.burrowSpawnType = "avoid"
					Spring.Log(
						gadget:GetInfo().name,
						LOG.INFO,
						"No Scav start box available, Burrow Placement set to 'Avoid Players'"
					)
					noScavStartbox = true
				elseif not StartboxLib.HasStartbox(scavAllyTeamID) then
					config.burrowSpawnType = "avoid"
					Spring.Log(
						gadget:GetInfo().name,
						LOG.INFO,
						"No Scav start box available, Burrow Placement set to 'Avoid Players'"
					)
					noScavStartbox = true
				end
			end
		end
		if not lsx1 then
			lsx1 = 0
		end
		if not lsz1 then
			lsz1 = 0
		end
		if not lsx2 then
			lsx2 = Game.mapSizeX
		end
		if not lsz2 then
			lsz2 = Game.mapSizeZ
		end
	end

	local function finishSquad()
		local units = squadCreationQueue.units
		for i = #units, 1, -1 do
			if GetUnitIsDead(units[i]) ~= false or Spring.GetUnitTeam(units[i]) ~= scavTeamID then
				table.remove(units, i)
			end
		end
		if #units > 0 then
			local squadID = createSquad(squadCreationQueue)
			local target = squadsTable[squadID].target
			squadCommanderGiveOrders(squadID, target.x, target.y, target.z)
		end
		squadCreationQueue = table.copy(squadCreationQueueDefaults)
	end

	local function spawnQueuedScav(defs)
		if defs.squadID == 1 then
			finishSquad()
		end
		if GetUnitIsDead(defs.burrow) ~= false or not UnitDefNames[defs.unitName] then
			return 0 -- nothing created, so the next one gets its place in this frame
		end

		local x, y, z = getScavSpawnLoc(defs.burrow, UnitDefNames[defs.unitName].id)
		local unitID = not GG.UnitTypeLimits.IsAtLimit(defs.team, UnitDefNames[defs.unitName].id)
			and CreateUnit(defs.unitName, x, y, z, mRandom(0, 3), defs.team)
		if unitID then
			if defs.burrow and not squadCreationQueue.burrow then
				squadCreationQueue.burrow = defs.burrow
			end
			squadCreationQueue.units[#squadCreationQueue.units + 1] = unitID
			if config.scavBehaviours.HEALER[UnitDefNames[defs.unitName].id] then
				squadCreationQueue.role = "healer"
				squadCreationQueue.regroupenabled = false
				if squadCreationQueue.life < math.ceil(20 * modOptions.scav_spawntimemult) then
					squadCreationQueue.life = math.ceil(20 * modOptions.scav_spawntimemult)
				end
			end
			if config.scavBehaviours.ARTILLERY[UnitDefNames[defs.unitName].id] then
				squadCreationQueue.role = "artillery"
				squadCreationQueue.regroupenabled = false
			end
			local isKamikaze = config.scavBehaviours.KAMIKAZE[UnitDefNames[defs.unitName].id]
			if isKamikaze or UnitDefNames[defs.unitName].canFly then
				squadCreationQueue.role = isKamikaze and "kamikaze" or "aircraft"
				squadCreationQueue.regroupenabled = false
				if squadCreationQueue.life < math.ceil(100 * modOptions.scav_spawntimemult) then
					squadCreationQueue.life = math.ceil(100 * modOptions.scav_spawntimemult)
				end
			end
			if defs.alwaysVisible then
				Spring.SetUnitAlwaysVisible(unitID, true)
			end

			setScavXP(unitID)
		end
	end

	function SpawnScavs()
		WorkQueue.drain(spawnQueue, spawnQueuedScav)
		if spawnQueue.pending == 0 and #squadCreationQueue.units > 0 then
			if mRandom(1, 5) == 1 then
				squadCreationQueue.regroupenabled = false
			end
			finishSquad()
		end
	end

	function updateSpawnBoss()
		if nSpawnedBosses < nTotalBosses and not gameOver then
			-- spawn boss if not exists
			local bossID = SpawnBoss()
			if bossID then
				nSpawnedBosses = nSpawnedBosses + 1
				bossIDs[bossID] = true
				bosses.statuses[tostring(bossID)] = {}

				local bossSquad = table.copy(squadCreationQueueDefaults)
				bossSquad.life = 999999
				bossSquad.role = "raid"
				bossSquad.units = { bossID }
				createSquad(bossSquad)
				if nSpawnedBosses == 1 then -- the escort of the first boss waits in it when the next ones come
					spawnQueue = newSpawnQueue()
				end
				scavEvent("boss") -- notify unsynced about boss spawn
				local _, bossMaxHP = GetUnitHealth(bossID)
				Spring.SetUnitHealth(bossID, math.max(bossMaxHP * (techAnger * 0.01), bossMaxHP * 0.2))
				SetUnitExperience(bossID, 0)
				timeOfLastWave = t
				burrows[bossID] = {}
				SetUnitBlocking(bossID, false, false)
				if nSpawnedBosses == 1 then
					for burrowID, _ in pairs(burrows) do
						if mRandom() < config.spawnChance then
							SpawnRandomOffWaveSquad(burrowID)
						else
							SpawnRandomOffWaveSquad(burrowID)
						end
					end
				end
				Spring.SetGameRulesParam("BossFightStarted", 1)
				Spring.SetUnitAlwaysVisible(bossID, true)
			end
		end
	end

	function updateScavSpawnBox()
		if config.burrowSpawnType == "initialbox_post" or config.burrowSpawnType == "initialbox" then
			lsx1 = math.max(ScavStartboxXMin - ((MAPSIZEX * 0.01) * (techAnger + 15)), 0)
			lsz1 = math.max(ScavStartboxZMin - ((MAPSIZEZ * 0.01) * (techAnger + 15)), 0)
			lsx2 = math.min(ScavStartboxXMax + ((MAPSIZEX * 0.01) * (techAnger + 15)), MAPSIZEX)
			lsz2 = math.min(ScavStartboxZMax + ((MAPSIZEZ * 0.01) * (techAnger + 15)), MAPSIZEZ)
			if not lsx2 or lsx2 - lsx1 < 512 then
				lsx1 = math.max(0, math.floor((lsx1 + lsx2) / 2) - 256)
				lsx2 = lsx1 + 512
			end
			if not lsz2 or lsz2 - lsz1 < 512 then
				lsz1 = math.max(0, math.floor((lsz1 + lsz2) / 2) - 256)
				lsz2 = lsz1 + 512
			end
		end
	end

	function gadget:TrySpawnBurrow()
		local maxSpawnRetries = math.floor((config.gracePeriodInitial - t) / spawnRetryTimeDiv)
		local spawned = SpawnBurrow()
		timeOfLastSpawn = t
		if not fullySpawned then
			local burrowCount = SetCount(burrows)
			if burrowCount > 1 then
				fullySpawned = true
			elseif spawnRetries >= maxSpawnRetries or firstSpawn then
				spawnAreaMultiplier = spawnAreaMultiplier + 1
				ScavStartboxXMin, ScavStartboxZMin, ScavStartboxXMax, ScavStartboxZMax =
					EnemyLib.GetAdjustedStartBox(scavAllyTeamID, config.burrowSize * 1.5 * spawnAreaMultiplier)
				gadget:SetInitialSpawnBox()
				spawnRetries = 0
			else
				spawnRetries = spawnRetries + 1
			end
		end
		if firstSpawn and spawned then
			timeOfLastWave = (config.gracePeriodInitial + 10) - config.scavSpawnRate
			firstSpawn = false
		end
	end

	local announcedFirstWave = false
	function gadget:GameFrame(n)
		GetGameSeconds = n / 30
		GetGameFrame = n

		if announcedFirstWave == false and GetGameSeconds > config.gracePeriodInitial then
			scavEvent("firstWave")
			announcedFirstWave = true
		end
		-- remove initial commander (no longer required)
		if n == 1 then
			PutScavAlliesInScavTeam(n)
			local units = GetTeamUnits(scavTeamID)
			for _, unitID in ipairs(units) do
				DestroyUnit(unitID, false, true)
			end
		end

		if gameOver then
			return
		end

		swapUnits()
		killExpiredUnits()

		local scavTeamUnitCount = GetTeamUnitCount(scavTeamID) or 0
		if scavTeamUnitCount < scavUnitCap then
			SpawnScavs()
		end

		if n % 30 == 16 then
			t = GetGameSeconds
			local burrowCount = SetCount(burrows)
			playerAggression = playerAggression * 0.995
			playerAggressionLevel = math.floor(playerAggression)
			SetGameRulesParam("scavPlayerAggressionLevel", playerAggressionLevel)
			if nSpawnedBosses == 0 then
				currentMaxWaveSize = (minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
			else
				currentMaxWaveSize = math.ceil(
					(minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
						* (config.bossFightWaveSizeScale * 0.01)
				)
			end
			if pastFirstBoss or modOptions.scav_graceperiodmult <= 1 then
				techAnger = (t - config.gracePeriodInitial)
					/ ((bossTime / modOptions.scav_bosstimemult) - config.gracePeriodInitial)
					* 100
			else
				techAnger = (t - (config.gracePeriodInitial / modOptions.scav_graceperiodmult))
					/ ((bossTime / modOptions.scav_bosstimemult) - (config.gracePeriodInitial / modOptions.scav_graceperiodmult))
					* 100
			end
			--techAnger = (t - config.gracePeriodInitial) / ((bossTime/(modOptions.scav_bosstimemult)) - config.gracePeriodInitial) * 100
			techAnger = math.ceil(techAnger * ((config.economyScale * 0.5) + 0.5))
			techAnger = math.clamp(techAnger, 0, 999)

			if t < config.gracePeriodInitial then
				bossAnger = 0
				minBurrows = math.ceil(math.max(4, 2 * (math.min(limitTeamCount, 8))) * (t / config.gracePeriodInitial))
			else
				if nSpawnedBosses == 0 then
					bossAnger = math.ceil(
						(t - config.gracePeriod) / (bossTime - config.gracePeriod) * 100 + bossAngerAggressionLevel
					)
					bossAnger = math.clamp(bossAnger, 0, 100)
					minBurrows = 1
				else
					bossAnger = 100
					if modOptions.scav_endless then
						minBurrows = 4
					else
						minBurrows = 1
					end
				end
				bossAngerAggressionLevel = bossAngerAggressionLevel
					+ ((playerAggression * 0.01) / (config.bossTime / 3600))
					+ playerAggressionEcoValue
				SetGameRulesParam("ScavBossAngerGain_Aggression", (playerAggression * 0.01) / (config.bossTime / 3600))
				SetGameRulesParam("ScavBossAngerGain_Eco", playerAggressionEcoValue)
			end
			SetGameRulesParam("scavBossAnger", math.floor(bossAnger))
			SetGameRulesParam("scavTechAnger", math.floor(techAnger))

			if bossAnger >= 100 or (burrowCount <= 1 and t > config.gracePeriod + 60) then
				-- check if the boss should be alive
				updateSpawnBoss()
			end
			updateBossLife()

			if
				burrowCount < minBurrows
				or (config.burrowSpawnRate < t - timeOfLastSpawn and burrowCount < maxBurrows)
			then
				if (config.burrowSpawnType == "initialbox") and (t > config.gracePeriodInitial) then
					config.burrowSpawnType = "initialbox_post"
				end
				gadget:TrySpawnBurrow(t)
				publishBurrowCount()
			elseif config.burrowSpawnRate < t - timeOfLastSpawn and burrowCount >= maxBurrows then
				timeOfLastSpawn = t
			end

			if t > config.gracePeriodInitial + 5 then
				if
					burrowCount > 0
					and spawnQueue.pending == 0
					and ((config.scavSpawnRate * waveParameters.waveTimeMultiplier) < (t - timeOfLastWave))
				then
					Wave()
					timeOfLastWave = t
				end
			end

			updateScavSpawnBox()
		end
		if n % ((math.ceil(config.turretSpawnRate)) * 30) == 0 and n > 900 and scavTeamUnitCount < scavUnitCap then
			turretWavesRequested = turretWavesRequested + 1
		end
		placeTurrets()
		local squadID = ((n % (#squadsTable * 3)) + 1) / 3 --*3 and /3 for lowering the rate of commands
		if squadID and squadsTable[squadID] and squadsTable[squadID].squadRegroupEnabled then
			local targetx, targety, targetz =
				squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z
			if targetx then
				squadCommanderGiveOrders(squadID, targetx, targety, targetz)
			else
				refreshSquad(squadID)
			end
		end
		if n % 7 == 3 then
			local scavs = GetTeamUnits(scavTeamID)
			for i = 1, #scavs do
				local unitID = scavs[i]
				local defID
				-- constant 1/33 roll first so the def lookups only run for units that pass it;
				-- 1/33 * 1/count keeps the old 1/(33*count) odds
				if mRandom(1, 33) == 1 then
					defID = GetUnitDefID(unitID)
					if
						defID
						and mRandom(1, math.max(1, GetTeamUnitDefCount(scavTeamID, defID))) == 1
						and mRandom() < config.spawnChance
					then
						SpawnMinions(unitID, defID)
					end
				end
				if math.random(1, 10) == 1 and unitCowardCooldown[unitID] and (n > unitCowardCooldown[unitID]) then
					unitCowardCooldown[unitID] = nil
					GiveOrderToUnit(unitID, CMD.STOP, 0, 0)
				end
				if
					(math.random(1, 10) == 1 or bossIDs[unitID])
					and not isStatic[GetUnitDefID(unitID)]
					and GetUnitCommandCount(unitID) == 0
				then
					if unitCowardCooldown[unitID] then
						unitCowardCooldown[unitID] = nil
					end
					local squadID = unitSquadTable[unitID]
					if squadID then
						local targetx, targety, targetz =
							squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z
						if targetx then
							squadCommanderGiveOrders(squadID, targetx, targety, targetz, unitID)
						else
							refreshSquad(squadID)
						end
					else
						local pos = getRandomEnemyPos()
						defID = defID or GetUnitDefID(unitID)
						GiveOrderToUnit(unitID, CMD.STOP, {}, {})
						if defID and config.scavBehaviours.HEALER[defID] then
							if mRandom() < 0.75 then
								GiveOrderToUnit(
									unitID,
									CMD.RESURRECT,
									{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
									{ "shift" }
								)
							end
							if mRandom() < 0.75 then
								GiveOrderToUnit(
									unitID,
									CMD.CAPTURE,
									{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
									{ "shift" }
								)
							end
							if mRandom() < 0.75 then
								GiveOrderToUnit(
									unitID,
									CMD.REPAIR,
									{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
									{ "shift" }
								)
							end
							GiveOrderToUnit(
								unitID,
								CMD.RESURRECT,
								{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256), 20000 },
								{ "shift" }
							)
						end
						if config.scavBehaviours.ALWAYSMOVE[defID] then
							GiveOrderToUnit(
								unitID,
								CMD.MOVE,
								{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
								{ "shift" }
							)
						elseif config.scavBehaviours.ALWAYSFIGHT[defID] then
							GiveOrderToUnit(
								unitID,
								CMD.FIGHT,
								{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
								{ "shift" }
							)
						elseif
							mRandom() <= 0.5
							and (
								config.scavBehaviours.SKIRMISH[defID]
								or config.scavBehaviours.COWARD[defID]
								or config.scavBehaviours.HEALER[defID]
								or config.scavBehaviours.ARTILLERY[defID]
							)
						then
							GiveOrderToUnit(
								unitID,
								CMD.FIGHT,
								{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
								{ "shift", "meta" }
							)
						else
							GiveOrderToUnit(
								unitID,
								CMD.MOVE,
								{ pos.x + mRandom(-256, 256), pos.y, pos.z + mRandom(-256, 256) },
								{ "shift" }
							)
						end
					end
				end
			end
		end

		if n % 7 == 2 then
			if not captureRuns then
				captureRuns = 0
			end
			captureRuns = (captureRuns + 1) % 4

			-- Removing and inserting a key to a table in next/pairs corrupts the iterator.
			-- Snapshot the quarter handled this pass (into a reused buffer) and loop only those.
			local candidates = capturableUnits[captureRuns]
			local capturableIDs = capturableScratch
			local capturableCount = 0
			for unitID in pairs(candidates) do
				capturableCount = capturableCount + 1
				capturableIDs[capturableCount] = unitID
			end
			local techAngerCaptureMult = math.max(0.1, (techAnger / 100))
			local IsPosInRaptorScum = GG.IsPosInRaptorScum
			for i = 1, capturableCount do
				local unitID = capturableIDs[i]
				if candidates[unitID] then
					-- only units standing in scum can be captured, so check that before pulling health/def/team
					local ux, uy, uz = GetUnitPosition(unitID)
					local health, maxHealth, _, captureLevel
					if ux and IsPosInRaptorScum(ux, uy, uz) then
						health, maxHealth, _, captureLevel = GetUnitHealth(unitID)
					end
					if health then
						local captureProgress = captureProgressBase[GetUnitDefID(unitID)] * techAngerCaptureMult -- really wack formula that i really don't want to explain.
						if health < maxHealth then
							captureProgress = captureProgress / math.max(0.000001, (health / maxHealth) ^ 3)
						end
						captureProgress = math.min(0.05, captureProgress)
						if Spring.GetUnitTeam(unitID) ~= scavTeamID then
							if captureLevel + captureProgress >= 0.99 then
								SpawnCEG("scavmist", ux, uy + 100, uz, 0, 0, 0)
								SpawnCEG("scavradiation", ux, uy + 100, uz, 0, 0, 0)
								if GG.SpawnEnvironmentalLightning then
									GG.SpawnEnvironmentalLightning("scavradiation", ux, uy + 100, uz)
								else
									SpawnCEG("scavradiation-lightning", ux, uy + 100, uz, 0, 0, 0)
								end
								TransferUnit(unitID, scavTeamID, false)
								if ValidUnitID(unitID) then
									SetUnitHealth(unitID, { capture = 0.95 })
									SetUnitHealth(unitID, { health = maxHealth })
									SendToUnsynced("unitCaptureFrame", unitID, 0.95)
									GG.ScavengersSpawnEffectUnitID(unitID)
									GG.addUnitToCaptureDecay(unitID)
								end
							else
								SetUnitHealth(unitID, { capture = math.min(captureLevel + captureProgress, 1) })
								SendToUnsynced("unitCaptureFrame", unitID, math.min(captureLevel + captureProgress, 1))
								SpawnCEG("scaspawn-trail", ux, uy, uz, 0, 0, 0)
								GG.ScavengersSpawnEffectUnitID(unitID)
								if mRandom() <= 0.1 then
									SpawnCEG("scavmist", ux, uy + 100, uz, 0, 0, 0)
								end
								GG.addUnitToCaptureDecay(unitID)
							end
						end
					end
				end
			end
		end
		manageAllSquads()
	end

	function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
		if oldTeam == scavTeamID then
			if unitSquadTable[unitID] then
				for index, id in ipairs(squadsTable[unitSquadTable[unitID]].squadUnits) do
					if id == unitID then
						table.remove(squadsTable[unitSquadTable[unitID]].squadUnits, index)
					end
				end
				unitSquadTable[unitID] = nil
			end
			capturableUnits[unitID % 4][unitID] = true
			unitCowardCooldown[unitID] = nil
			if newTeam ~= gaiaTeamID and not UnitDefs[unitDefID].canMove then
				squadPotentialTarget:Add(unitID)
				if config.highValueTargets[unitDefID] then
					squadPotentialHighValueTarget:Add(unitID)
				end
			end
		end

		if newTeam == scavTeamID then
			squadPotentialTarget:Remove(unitID)
			squadPotentialHighValueTarget:Remove(unitID)
			capturableUnits[unitID % 4][unitID] = nil
			refreshSquadsTargeting(unitID)

			if not UnitDefs[unitDefID].customParams.isscavenger then
				requestSwap(unitID, swapWhenCaptured[unitDefID])
				return
			else
				GiveOrderToUnit(unitID, CMD.FIRE_STATE, { config.defaultScavFirestate }, 0)
				GG.ScavengersSpawnEffectUnitID(unitID)
				if UnitDefs[unitDefID].canCloak then
					GiveOrderToUnit(unitID, 37382, { 1 }, 0)
				end
				if squadSpawnOptions.commanders[UnitDefs[unitDefID].name] then
					CommandersPopulation = CommandersPopulation + 1
					--Spring.Echo("Scav Commander Population Now: ", CommandersPopulation)
				end
				if squadSpawnOptions.decoyCommanders[UnitDefs[unitDefID].name] then
					DecoyCommandersPopulation = DecoyCommandersPopulation + 1
					--Spring.Echo("Scav Decoy Commander Population Now: ", DecoyCommandersPopulation)
				end
				return
			end
		end
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
		if unitTeam == scavTeamID then
			if string.find(UnitDefs[unitDefID].name, "scavbeacon") then
				if mRandom() <= config.spawnChance then
					turretWavesRequested = turretWavesRequested + 1
				end
			end
			if UnitDefs[unitDefID].customParams.isscavenger then
				if squadSpawnOptions.commanders[UnitDefs[unitDefID].name] then
					CommandersPopulation = CommandersPopulation - 1
					--Spring.Echo("Scav Commander Population Now: ", CommandersPopulation)
				end
				if squadSpawnOptions.decoyCommanders[UnitDefs[unitDefID].name] then
					DecoyCommandersPopulation = DecoyCommandersPopulation - 1
					--Spring.Echo("Scav Decoy Commander Population Now: ", DecoyCommandersPopulation)
				end
			end
		end

		if unitSquadTable[unitID] then
			for index, id in ipairs(squadsTable[unitSquadTable[unitID]].squadUnits) do
				if id == unitID then
					table.remove(squadsTable[unitSquadTable[unitID]].squadUnits, index)
					break
				end
			end
			unitSquadTable[unitID] = nil
		end

		if unitTeam == scavTeamID then -- squadBurrow is always one of our own units
			for index, _ in ipairs(squadsTable) do
				if squadsTable[index].squadBurrow == unitID then
					squadsTable[index].squadBurrow = nil
				end
			end
		end

		squadPotentialTarget:Remove(unitID)
		squadPotentialHighValueTarget:Remove(unitID)
		capturableUnits[unitID % 4][unitID] = nil
		refreshSquadsTargeting(unitID)

		if unitTeam == scavTeamID then
			local kills = GetGameRulesParam("scav" .. "Kills") or 0
			SetGameRulesParam("scav" .. "Kills", kills + 1)
		end

		if bossIDs[unitID] then
			nKilledBosses = nKilledBosses + 1
			bossIDs[unitID] = nil
			table.mergeInPlace(bosses.statuses, { [tostring(unitID)] = { isDead = true, health = 0 } })
			SetGameRulesParam("scavBossesKilled", nKilledBosses)

			if nKilledBosses >= nTotalBosses then
				Spring.SetGameRulesParam("BossFightStarted", 0)

				if modOptions.scav_endless then
					updateDifficultyForSurvival()
					Spring.SetGameRulesParam("scavBossAnger", 0)
					Spring.SetGameRulesParam("scavBossHealth", 0)
					Spring.SetGameRulesParam("scavTechAnger", 0)
				else
					gameOver = GetGameFrame + 200
					Spring.SetGameRulesParam("scavBossAnger", 0)
					Spring.SetGameRulesParam("scavBossHealth", 0)
					Spring.SetGameRulesParam("scavTechAnger", 0)

					if not killedScavsAllyTeam then
						killedScavsAllyTeam = true

						-- kill scav team
						Spring.KillTeam(scavTeamID)

						-- check if scavengers are in the same allyteam and alive
						local scavengersFoundAlive = false
						for _, teamID in ipairs(Spring.GetTeamList(scavAllyTeamID)) do
							local luaAI = Spring.GetTeamLuaAI(teamID)
							if
								luaAI
								and luaAI:find("Scavengers")
								and not select(3, Spring.GetTeamInfo(teamID, false))
							then
								scavengersFoundAlive = true
							end
						end

						-- kill whole allyteam
						if not scavengersFoundAlive then
							for _, teamID in ipairs(Spring.GetTeamList(scavAllyTeamID)) do
								if not select(3, Spring.GetTeamInfo(teamID, false)) then
									Spring.KillTeam(teamID)
								end
							end
						end
					end
				end
			end
		end

		if burrows[unitID] and not gameOver then
			burrows[unitID] = nil
			if attackerID and Spring.GetUnitTeam(attackerID) ~= scavTeamID then
				playerAggression = playerAggression + (config.angerBonus / config.scavSpawnMultiplier)
				config.maxXP = config.maxXP * 1.01
			end

			publishBurrowCount()
			-- elseif unitTeam == scavTeamID and UnitDefs[unitDefID].isBuilding and (attackerID and Spring.GetUnitTeam(attackerID) ~= scavTeamID) then
			-- 	playerAggression = playerAggression + ((config.angerBonus/config.scavSpawnMultiplier)*0.01)
		end
		if unitTeleportCooldown[unitID] then
			unitTeleportCooldown[unitID] = nil
		end
		unitCowardCooldown[unitID] = nil
		UnitReactionsTimeout[unitID] = nil
		UnitLifetimeResetTimeout[unitID] = nil
		if unitTeam ~= scavTeamID and config.ecoBuildingsPenalty[unitDefID] then
			playerAggressionEcoValue = playerAggressionEcoValue
				- (config.ecoBuildingsPenalty[unitDefID] / (config.bossTime / 3600)) -- scale to 60minutes = 3600seconds boss time
		end
	end

	function gadget:UnitFinished(unitID, unitDefID, unitTeam)
		if unitTeam ~= scavTeamID and unitTeam ~= gaiaTeamID then
			local unitTech = tonumber(UnitDefs[unitDefID].customParams.techlevel)
			HumanTechLevel = math.max(HumanTechLevel, unitTech)
		end
		if unitTeam ~= scavTeamID then
			capturableUnits[unitID % 4][unitID] = true
		end
	end

	function gadget:TeamDied(teamID)
		if humanTeams[teamID] then
			humanTeams[teamID] = nil
			deadTeamCount = deadTeamCount + 1
			updatePlayerScaling()
		end
		--computerTeams[teamID] = nil
	end

	--function gadget:FeatureCreated(featureID, featureAllyTeamID)
	--
	--end
	--
	--function gadget:FeatureDestroyed(featureID, featureAllyTeamID)
	--
	--end

	function gadget:GameOver()
		-- don't end game in survival mode
		if config.difficulty ~= config.difficulties.survival then
			gameOver = GetGameFrame
		end
	end

	-- function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions, cmdTag, playerID, fromSynced, fromLua)
	-- 	if teamID == scavTeamID and cmdID == CMD.SELFD then
	-- 		return false
	-- 	else
	-- 		return true
	-- 	end
	-- end
else -- UNSYNCED
	function WrapToLuaUI(_, type, num, tech)
		if Script.LuaUI("ScavEvent") then
			local scavEventArgs = {}
			if type ~= nil then
				scavEventArgs.type = type
			end
			if num ~= nil then
				scavEventArgs.number = num
			end
			if tech ~= nil then
				scavEventArgs.tech = tech
			end
			Script.LuaUI.ScavEvent(scavEventArgs)
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("ScavEvent", WrapToLuaUI)
	end
end

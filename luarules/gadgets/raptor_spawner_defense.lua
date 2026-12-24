if BAR.Utilities.Gametype.IsRaptors() and not BAR.Utilities.Gametype.IsScavengers() then
	Spring.Log("Raptor Defense Spawner", LOG.INFO, "Raptor Defense Spawner Activated!")
else
	Spring.Log("Raptor Defense Spawner", LOG.INFO, "Raptor Defense Spawner Deactivated!")
	return false
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Raptor Defense Spawner",
		desc = "Spawns burrows and raptors",
		author = "TheFatController/quantum, Damgam",
		date = "27 February, 2012",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local EnemyLib = require("luarules/gadgets/include/SpawnerEnemyLib")
local StartboxLib = require("luarules/gadgets/include/startbox_utilities")
local config = require("luarules/configs/raptor_spawn_defs")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	-- SYNCED CODE
	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Speed-ups
	if tracy == nil then
		--Spring.Echo("Gadgetside tracy: No support detected, replacing tracy.* with function stubs.")
		-- Built in a local and rawset, so the language server does not read the
		-- stubs as competing definitions of the engine's `tracy` global -- which
		-- makes every tracy.* call site disagree about its parameters.
		local tracyStub = {}
		tracyStub.ZoneBeginN = function() end
		tracyStub.ZoneBegin = function() end
		tracyStub.ZoneEnd = function() end
		tracyStub.Message = function() end
		tracyStub.ZoneName = function() end
		tracyStub.ZoneText = function() end
		rawset(_G, "tracy", tracyStub)
	end
	--

	local ValidUnitID = Spring.ValidUnitID
	local GetUnitNeutral = Spring.GetUnitNeutral
	local GetTeamList = Spring.GetTeamList
	local GetTeamLuaAI = Spring.GetTeamLuaAI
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
	local GetUnitTeam = Spring.GetUnitTeam
	local SetUnitHealth = Spring.SetUnitHealth
	local SetUnitAlwaysVisible = Spring.SetUnitAlwaysVisible
	local KillTeam = Spring.KillTeam
	local GetTeamInfo = Spring.GetTeamInfo
	local GetPlayerList = Spring.GetPlayerList
	local GetPlayerInfo = Spring.GetPlayerInfo
	local AssignPlayerToTeam = Spring.AssignPlayerToTeam
	local CreateFeature = Spring.CreateFeature
	local SetFeatureMoveCtrl = Spring.SetFeatureMoveCtrl
	local SetFeatureVelocity = Spring.SetFeatureVelocity
	local SetFeatureResources = Spring.SetFeatureResources
	local SetFeatureHealth = Spring.SetFeatureHealth
	local GetFeatureHealth = Spring.GetFeatureHealth
	local GetFeatureDefID = Spring.GetFeatureDefID
	local SpawnCEG = Spring.SpawnCEG

	local mRandom = math.random
	local math = math
	local Game = Game
	local table = table
	local ipairs = ipairs
	local pairs = pairs
	local modOptions = Spring.GetModOptions()

	local MAPSIZEX = Game.mapSizeX
	local MAPSIZEZ = Game.mapSizeZ

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	Spring.SetGameRulesParam("BossFightStarted", 0)
	local nKilledQueens = 0
	local nSpawnedQueens = 0
	local nTotalQueens = modOptions.raptor_queen_count or 1
	local maxTries = 30
	local raptorUnitCap = math.floor(Game.maxUnits * 0.8)
	local minBurrows = 1
	local timeOfLastSpawn = -999999
	local timeOfLastWave = 0
	local t = 0 -- game time in secondstarget
	local queenAnger = 0
	local techAnger = 0
	local aliveBossesMaxHealth = 0
	local playerAggression = 0
	local playerAggressionLevel = 0
	local playerAggressionEcoValue = 0
	local queenAngerAggressionLevel = 0
	local difficultyCounter = config.difficulty
	local waveParameters = {
		waveCounter = 0,
		firstWavesBoost = modOptions.raptor_firstwavesboost,
		baseCooldown = 5,
		waveSizeMultiplier = 1,
		waveTimeMultiplier = 1,
		waveAirPercentage = 20,
		waveSpecialPercentage = 33,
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
	}
	local squadSpawnOptions = config.squadSpawnOptionsTable
	--local miniBossCooldown = 0
	local firstSpawn = true
	local fullySpawned = false
	local spawnRetries = 0
	local spawnRetryTimeDiv = 20
	local spawnAreaMultiplier = 2
	local gameOver = nil
	local humanTeams = {}
	local spawnQueue = {}
	local spawnQueueIndex = 1 -- the entry to spawn next, the ones before it are done
	local minSpawnsPerFrame = 2
	local waveSpawnsPerFrame = minSpawnsPerFrame
	local turretWaveRequested = false
	local deathQueue = {}
	local queenResistance = {}
	local queenStagger = {
		Health = config.queenStagger.health,
		CurrentHealth = config.queenStagger.health - 1,
		Time = config.queenStagger.time,
		CurrentTimer = config.queenStagger.time + 1,
		currentlyStaggered = false,
	}
	local queenIDs = {}
	local bosses = { resistances = queenResistance, statuses = {}, playerDamages = {} }
	local raptorTeamID = BAR.Utilities.GetRaptorTeamID()
	local raptorAllyTeamID = BAR.Utilities.GetRaptorAllyTeamID()
	local lsx1, lsz1, lsx2, lsz2 = 0, 0, Game.mapSizeX, Game.mapSizeZ
	local burrows = {}
	local aliveEggsTable = {}
	local squadsTable = {}
	local unitSquadTable = {}
	local squadTargetsByEcoWeight = {}
	local unitTargetPool = {}
	local unitCowardCooldown = {}
	local unitTeleportCooldown = {}
	local squadCreationQueue = {
		units = {},
		role = false,
		life = math.ceil(10 * modOptions.raptor_spawntimemult),
		regroupenabled = true,
		regrouping = false,
		needsregroup = false,
		needsrefresh = true,
	}
	squadCreationQueueDefaults = {
		units = {},
		role = false,
		life = math.ceil(10 * modOptions.raptor_spawntimemult),
		regroupenabled = true,
		regrouping = false,
		needsregroup = false,
		needsrefresh = true,
	}

	local isObject = {}
	local isStatic = {}
	local isStaticBuilder = {}
	local needsFirestateOrder = {}
	UnitDefStaggerMultiplier = {}
	for udefID, def in ipairs(UnitDefs) do
		if def.modCategories.object or def.customParams.objectify then
			isObject[udefID] = true
		end
		isStatic[udefID] = def.isImmobile or nil
		isStaticBuilder[udefID] = def.isStaticBuilder or nil
		if def.fireState ~= config.defaultRaptorFirestate then
			needsFirestateOrder[udefID] = true
		end
		if def.customParams.bossStaggerMultiplier then
			UnitDefStaggerMultiplier[udefID] = tonumber(def.customParams.bossStaggerMultiplier)
		else
			UnitDefStaggerMultiplier[udefID] = 1
		end
	end

	--------------------------------------------------------------------------------
	-- Teams
	--------------------------------------------------------------------------------

	local teams = GetTeamList()
	for _, teamID in ipairs(teams) do
		local teamLuaAI = GetTeamLuaAI(teamID)
		if teamID ~= raptorTeamID then
			humanTeams[teamID] = true
		end
	end

	local gaiaTeamID = GetGaiaTeamID()

	humanTeams[gaiaTeamID] = nil
	local humanTeamCount = 0
	for _ in pairs(humanTeams) do
		humanTeamCount = humanTeamCount + 1
	end

	local function PutRaptorAlliesInRaptorTeam(n)
		local players = GetPlayerList()
		for i = 1, #players do
			local player = players[i]
			local name, active, spectator, teamID, allyTeamID = GetPlayerInfo(player, false)
			if allyTeamID == raptorAllyTeamID and not spectator then
				AssignPlayerToTeam(player, raptorTeamID)
				local units = GetTeamUnits(teamID)
				raptorteamhasplayers = true
				for u = 1, #units do
					DestroyUnit(units[u], false, true)
				end
				KillTeam(teamID)
			end
		end

		local raptorAllies = GetTeamList(raptorAllyTeamID)
		for i = 1, #raptorAllies do
			local _, _, _, AI = GetTeamInfo(raptorAllies[i], false)
			local LuaAI = GetTeamLuaAI(raptorAllies[i])
			if (AI or LuaAI) and raptorAllies[i] ~= raptorTeamID then
				local units = GetTeamUnits(raptorAllies[i])
				for u = 1, #units do
					DestroyUnit(units[u], false, true)
					KillTeam(raptorAllies[i])
				end
			end
		end
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Utility

	local SetListUtilities = require("common/SetList")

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
		-- Pre-opt: 224 us, sigma 105 us!
		-- Post-opt: 3 us, sigma 1us
		tracy.ZoneBeginN("Raptors:getRandomEnemyPos")
		local pos = {}
		local pickedTarget = nil

		local ecoTierMaxProbability = 1

		for weight, units in pairs(squadTargetsByEcoWeight) do
			ecoTierMaxProbability = ecoTierMaxProbability + weight * units.count
		end

		local random = mRandom(1, ecoTierMaxProbability)
		ecoTierMaxProbability = 1

		-- 10 tries to find a valid target
		for try = 1, 10 do
			for weight, units in pairs(squadTargetsByEcoWeight) do
				if units.count then
					ecoTierMaxProbability = ecoTierMaxProbability + weight * units.count

					if random <= ecoTierMaxProbability then
						local target = units:GetRandom()
						if ValidUnitID(target) and not GetUnitIsDead(target) and not GetUnitNeutral(target) then
							-- Spring.Echo("Targeting eco: " .. random .. " found " .. UnitDefs[Spring.GetUnitDefID(target)].name);

							local x, y, z = GetUnitPosition(target)
							pos = { x = x + mRandom(-32, 32), y = y, z = z + mRandom(-32, 32) }
							pickedTarget = target
							break
						end
					end
				end
			end

			if pos.x then
				break
			end
		end

		if not pos.x then
			pos = getRandomMapPos()
		end
		tracy.ZoneEnd()
		return pos, pickedTarget
	end

	function setRaptorXP(unitID)
		local maxXP = config.maxXP
		local queenAnger = queenAnger or 0
		local xp = mRandom(0, math.ceil((queenAnger * 0.01) * maxXP * 1000)) * 0.001
		SetUnitExperience(unitID, xp)
		return xp
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Difficulty
	--
	config.gracePeriodInitial = config.gracePeriod + 0
	local maxBurrows = (
		(config.maxBurrows * (1 - config.raptorPerPlayerMultiplier))
		+ (config.maxBurrows * config.raptorPerPlayerMultiplier) * (math.min(humanTeamCount, 8))
	) * config.raptorSpawnMultiplier
	local queenTime = (config.queenTime + config.gracePeriod)
	local maxWaveSize = (
		(config.maxRaptors * (1 - config.raptorPerPlayerMultiplier))
		+ (config.maxRaptors * config.raptorPerPlayerMultiplier) * humanTeamCount
	) * config.raptorSpawnMultiplier
	local minWaveSize = (
		(config.minRaptors * (1 - config.raptorPerPlayerMultiplier))
		+ (config.minRaptors * config.raptorPerPlayerMultiplier) * humanTeamCount
	) * config.raptorSpawnMultiplier
	local currentMaxWaveSize = minWaveSize
	local endlessLoopCounter = 1
	local pastFirstQueen = false
	function updateDifficultyForSurvival()
		t = GetGameSeconds
		config.gracePeriod = t - 1
		queenAnger = 0 -- re-enable raptor spawning
		techAnger = 0
		playerAggression = 0
		queenAngerAggressionLevel = 0
		pastFirstQueen = true
		nSpawnedQueens = 0
		nKilledQueens = 0
		queenResistance = {}
		aliveBossesMaxHealth = 0
		bosses.resistances = queenResistance
		bosses.statuses = {}
		SetGameRulesParam("raptorQueenAnger", math.floor(queenAnger))
		SetGameRulesParam("raptorTechAnger", math.floor(techAnger))
		local nextDifficulty
		difficultyCounter = difficultyCounter + 1
		endlessLoopCounter = endlessLoopCounter + 1
		if config.difficultyParameters[difficultyCounter] then
			nextDifficulty = config.difficultyParameters[difficultyCounter]
			config.queenResistanceMult = nextDifficulty.queenResistanceMult
			config.damageMod = nextDifficulty.damageMod
			config.healthMod = nextDifficulty.healthMod
		else
			difficultyCounter = difficultyCounter - 1
			nextDifficulty = config.difficultyParameters[difficultyCounter]
			config.raptorSpawnMultiplier = config.raptorSpawnMultiplier + 1
			config.queenResistanceMult = config.queenResistanceMult + 0.5
			config.damageMod = config.damageMod + 0.25
			config.healthMod = config.healthMod + 0.25
		end
		config.queenName = nextDifficulty.queenName
		config.burrowSpawnRate = nextDifficulty.burrowSpawnRate
		config.turretSpawnRate = nextDifficulty.turretSpawnRate
		config.queenSpawnMult = nextDifficulty.queenSpawnMult
		config.spawnChance = nextDifficulty.spawnChance
		config.maxRaptors = nextDifficulty.maxRaptors
		config.minRaptors = nextDifficulty.minRaptors
		config.maxBurrows = nextDifficulty.maxBurrows
		config.maxXP = nextDifficulty.maxXP
		config.angerBonus = nextDifficulty.angerBonus
		config.queenTime = math.ceil(nextDifficulty.queenTime / (endlessLoopCounter / 2))
		queenStagger = {
			Health = nextDifficulty.queenStagger.health,
			CurrentHealth = nextDifficulty.queenStagger.health - 1,
			Time = nextDifficulty.queenStagger.time,
			CurrentTimer = nextDifficulty.queenStagger.time + 1,
			currentlyStaggered = false,
		}

		queenTime = (config.queenTime + config.gracePeriod)
		maxBurrows = (
			(config.maxBurrows * (1 - config.raptorPerPlayerMultiplier))
			+ (config.maxBurrows * config.raptorPerPlayerMultiplier) * (math.min(humanTeamCount, 8))
		) * config.raptorSpawnMultiplier
		maxWaveSize = (
			(config.maxRaptors * (1 - config.raptorPerPlayerMultiplier))
			+ (config.maxRaptors * config.raptorPerPlayerMultiplier) * humanTeamCount
		) * config.raptorSpawnMultiplier
		minWaveSize = (
			(config.minRaptors * (1 - config.raptorPerPlayerMultiplier))
			+ (config.minRaptors * config.raptorPerPlayerMultiplier) * humanTeamCount
		) * config.raptorSpawnMultiplier
		config.raptorSpawnRate = nextDifficulty.raptorSpawnRate
		currentMaxWaveSize = minWaveSize
		SetGameRulesParam("RaptorQueenAngerGain_Base", 100 / config.queenTime)
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Game Rules
	--

	SetGameRulesParam("raptorQueenTime", queenTime)
	SetGameRulesParam("raptorQueenAnger", math.floor(queenAnger))
	SetGameRulesParam("raptorTechAnger", math.floor(techAnger))
	SetGameRulesParam("raptorGracePeriod", config.gracePeriod)
	SetGameRulesParam("raptorDifficulty", config.difficulty)
	SetGameRulesParam("RaptorQueenAngerGain_Base", 100 / config.queenTime)
	SetGameRulesParam("RaptorQueenAngerGain_Aggression", 0)
	SetGameRulesParam("RaptorQueenAngerGain_Eco", 0)

	local function raptorEvent(type, num, tech)
		SendToUnsynced("RaptorEvent", type, num, tech)
	end

	--------------------------------------------------------------------------------
	--------------------------------------------------------------------------------
	--
	-- Spawn Dynamics
	--

	local positionCheckLibrary = require("luarules/gadgets/include/position_checks")
	local RaptorStartboxXMin, RaptorStartboxZMin, RaptorStartboxXMax, RaptorStartboxZMax =
		EnemyLib.GetAdjustedStartBox(raptorAllyTeamID, config.burrowSize * 1.5 * spawnAreaMultiplier)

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

			if squadsTable[i].squadLife <= 0 then
				-- Spring.Echo("Life is 0, time to do some killing")
				if #squadsTable[i].squadUnits > 0 and burrowCount > 2 then
					if squadsTable[i].squadBurrow and nSpawnedQueens == 0 then
						if GetUnitIsDead(squadsTable[i].squadBurrow) == false then
							squadsTable[i].squadBurrow = nil
						end
					end
					-- Spring.Echo("There are some units to kill, so let's kill them")
					-- Spring.Echo("----------------------------------------------------------------------------------------------------------------------------")
					local destroyQueue = {}
					for j, unitID in pairs(squadsTable[i].squadUnits) do
						if unitID then
							destroyQueue[#destroyQueue + 1] = unitID
							-- Spring.Echo("Killing old unit. ID: ".. unitID .. ", Name:" .. UnitDefs[Spring.GetUnitDefID(unitID)].name)
						end
					end
					for j = 1, #destroyQueue do
						-- Spring.Echo("Destroying Unit. ID: ".. unitID .. ", Name:" .. UnitDefs[Spring.GetUnitDefID(unitID)].name)
						if GetUnitTeam(destroyQueue[j]) == raptorTeamID then
							DestroyUnit(destroyQueue[j], true, false)
						end
					end
					destroyQueue = nil
					-- Spring.Echo("----------------------------------------------------------------------------------------------------------------------------")
				end
			end
		end
	end

	local function giveSquadOrder(unitID, role, targetx, targety, targetz)
		if role == "assault" or role == "healer" or role == "artillery" then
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
		elseif role == "aircraft" or role == "kamikaze" then
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(unitID, CMD.FIGHT, { pos.x, pos.y, pos.z }, {})
		end
	end

	--or GetGameSeconds <= config.gracePeriod
	function squadCommanderGiveOrders(squadID, targetx, targety, targetz)
		tracy.ZoneBeginN("Raptors:squadCommanderGiveOrders")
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
						local x, y, z = GetUnitPosition(unitID)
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
						targety = GetGroundHeight(targetx, targetz)
						squadsTable[squadID].regroupPos = { x = targetx, y = targety, z = targetz }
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
						-- Spring.Echo("GiveOrderToUnit #" .. i)
						if not unitCowardCooldown[unitID] then
							giveSquadOrder(unitID, role, targetx, targety, targetz)
						end
					end
				end
				squadsTable[squadID].squadNeedsRefresh = false
				if squadsTable[squadID].squadNeedsRegroup == true then
					squadsTable[squadID].squadRegrouping = true
				elseif squadsTable[squadID].squadNeedsRegroup == false then
					squadsTable[squadID].squadRegrouping = false
				end
			end
		end
		tracy.ZoneEnd()
	end

	function refreshSquad(squadID) -- Get new target for a squad
		tracy.ZoneBeginN("Raptors:refreshSquad")
		local pos, pickedTarget = getRandomEnemyPos()
		--Spring.Echo(pos.x, pos.y, pos.z, pickedTarget)
		unitTargetPool[squadID] = pickedTarget
		squadsTable[squadID].target = pos
		-- Spring.MarkerAddPoint (squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z, "Squad #" .. squadID .. " target")
		local targetx, targety, targetz =
			squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z
		squadsTable[squadID].squadNeedsRefresh = true
		--squadCommanderGiveOrders(squadID, targetx, targety, targetz)
		tracy.ZoneEnd()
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
				newSquad.life = math.ceil(10 * modOptions.raptor_spawntimemult)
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

			-- Spring.Echo("Created Raptor Squad, containing " .. #squadsTable[squadID].squadUnits .. " units!")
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
		local gaveOrders = false
		for i = 1, #squadsTable do
			if mRandom(1, 100) == 1 and unitTargetPool[i] == nil then
				refreshSquad(i)
			end
			if not gaveOrders and squadsTable[i].squadNeedsRefresh and #squadsTable[i].squadUnits > 0 then
				local target = squadsTable[i].target
				squadCommanderGiveOrders(i, target.x, target.y, target.z)
				gaveOrders = true -- one squad per frame
			end
		end
	end

	function getRaptorSpawnLoc(burrowID, size)
		if not burrowID then
			return false
		end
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

	function SpawnRandomOffWaveSquad(burrowID, raptorType, count)
		if gameOver then
			return
		end
		local squadCounter = 0
		if raptorType then
			if not count then
				count = 1
			end
			if UnitDefNames[raptorType] then
				for j = 1, count, 1 do
					if mRandom() <= config.spawnChance or j == 1 then
						squadCounter = squadCounter + 1
						table.insert(
							spawnQueue,
							{ burrow = burrowID, unitName = raptorType, team = raptorTeamID, squadID = squadCounter }
						)
					end
				end
			elseif not UnitDefNames[raptorType] then
				Spring.Echo("[ERROR] Invalid Raptor Unit Name", raptorType)
			else
				Spring.Echo("[ERROR] Invalid Raptor Squad", raptorType)
			end
		else
			squadCounter = 0
			local squad
			local specialRandom = mRandom(1, 100)
			for _ = 1, 1000 do
				if specialRandom <= waveParameters.waveSpecialPercentage then
					local potentialSquad = squadSpawnOptions.special[mRandom(1, #squadSpawnOptions.special)]
					if
						(potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger)
						or (
							specialRandom <= 1
							and math.max(10, potentialSquad.minAnger - 30) <= techAnger
							and math.max(40, potentialSquad.maxAnger - 30) >= techAnger
						)
					then -- Super Squad
						squad = potentialSquad
						break
					end
				else
					local potentialSquad = squadSpawnOptions.basic[mRandom(1, #squadSpawnOptions.basic)]
					if potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger then
						squad = potentialSquad
						break
					end
				end
			end
			if squad then
				for _, squadTable in pairs(squad.units) do
					local unitNumber = squadTable.count
					local raptorName = squadTable.unit
					if UnitDefNames[raptorName] and unitNumber and unitNumber > 0 then
						for j = 1, unitNumber, 1 do
							if mRandom() <= config.spawnChance or j == 1 then
								squadCounter = squadCounter + 1
								table.insert(spawnQueue, {
									burrow = burrowID,
									unitName = raptorName,
									team = raptorTeamID,
									squadID = squadCounter,
								})
							end
						end
					elseif not UnitDefNames[raptorName] then
						Spring.Echo("[ERROR] Invalid Raptor Unit Name", raptorName)
					else
						Spring.Echo("[ERROR] Invalid Raptor Squad", raptorName)
					end
				end
			end
		end
		return squadCounter
	end

	function SetupBurrow(unitID, x, y, z)
		burrows[unitID] = 0
		SetUnitBlocking(unitID, false, false)
		if isStaticBuilder[config.burrowDef] then -- keeps the order for good, to repair and reclaim in its range
			local pos = getRandomEnemyPos()
			GiveOrderToUnit(unitID, CMD.FIGHT, { pos.x, pos.y, pos.z }, {})
		end
		setRaptorXP(unitID)
	end

	function SpawnBurrow(number)
		local foundLocation = false
		tracy.ZoneBeginN("Raptors:SpawnBurrow")
		for i = 1, (number or 1) do
			local canSpawnBurrow = false
			local spread = config.burrowSize * 1.5
			local spawnPosX, spawnPosY, spawnPosZ

			if config.useScum then -- Attempt #1, find position in creep/scum (skipped if creep is disabled or alwaysbox is enabled)
				if spread < MAPSIZEX - spread and spread < MAPSIZEZ - spread then
					for _ = 1, 100 do
						spawnPosX = mRandom(spread, MAPSIZEX - spread)
						spawnPosZ = mRandom(spread, MAPSIZEZ - spread)
						spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
						canSpawnBurrow =
							positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
						if canSpawnBurrow then
							canSpawnBurrow =
								positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
						end
						if canSpawnBurrow then
							canSpawnBurrow = GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ)
						end
						if canSpawnBurrow then
							break
						end
					end
				end
			end

			if (not canSpawnBurrow) and config.burrowSpawnType ~= "avoid" then -- Attempt #2 Force spawn in Startbox, ignore any kind of player vision
				local spreadStartBox = math.clamp(
					spread,
					0,
					0.5 * math.min(RaptorStartboxXMax - RaptorStartboxXMin, RaptorStartboxZMax - RaptorStartboxZMin)
				)
				for _ = 1, 100 do
					spawnPosX, spawnPosZ = StartboxLib.GetRandomPos(raptorAllyTeamID, spreadStartBox, 1)
					if not spawnPosX then
						break
					end
					spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
					canSpawnBurrow =
						positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spreadStartBox, 30, true)
					if canSpawnBurrow then
						canSpawnBurrow =
							positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spreadStartBox)
					end
					if canSpawnBurrow and noRaptorStartbox then -- this is for case where they have no startbox. We don't want them spawning on top of your stuff.
						canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
							spawnPosX,
							spawnPosY,
							spawnPosZ,
							spreadStartBox,
							raptorAllyTeamID,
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

			-- Ensure a good outline of the Spawnbox (not Startbox)
			local spawnMinX = lsx1 + spread
			local spawnMaxX = lsx2 - spread
			local spawnMinZ = lsz1 + spread
			local spawnMaxZ = lsz2 - spread
			spawnMinX, spawnMaxX = math.min(spawnMinX, spawnMaxX), math.max(spawnMinX, spawnMaxX)
			spawnMinZ, spawnMaxZ = math.min(spawnMinZ, spawnMaxZ), math.max(spawnMinZ, spawnMaxZ)

			if not canSpawnBurrow then -- Attempt #3 Find some good position in Spawnbox (not Startbox)
				for _ = 1, 100 do
					spawnPosX = mRandom(spawnMinX, spawnMaxX)
					spawnPosZ = mRandom(spawnMinZ, spawnMaxZ)
					spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
					canSpawnBurrow =
						positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
					if canSpawnBurrow then
						canSpawnBurrow = positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
					end
					if canSpawnBurrow then
						canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
							spawnPosX,
							spawnPosY,
							spawnPosZ,
							spread,
							raptorAllyTeamID,
							true,
							true,
							true
						)
					end
					if canSpawnBurrow then
						canSpawnBurrow = not (
							positionCheckLibrary.VisibilityCheck(
								spawnPosX,
								spawnPosY,
								spawnPosZ,
								spread,
								raptorAllyTeamID,
								true,
								false,
								false
							)
						) -- we need to reverse result of this, because we want this to be true when pos is in LoS of Raptor team, and the visibility check does the opposite.
					end
					if canSpawnBurrow then
						break
					end
				end
			end

			if config.burrowSpawnType == "avoid" then -- Last Resort for Avoid Players burrow setup. Spawns anywhere that isn't in player sensor range
				for _ = 1, 100 do -- Attempt #1 Avoid all sensors
					spawnPosX = mRandom(spawnMinX, spawnMaxX)
					spawnPosZ = mRandom(spawnMinZ, spawnMaxZ)
					spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
					canSpawnBurrow =
						positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true)
					if canSpawnBurrow then
						canSpawnBurrow = positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread)
					end
					if canSpawnBurrow then
						canSpawnBurrow = positionCheckLibrary.VisibilityCheckEnemy(
							spawnPosX,
							spawnPosY,
							spawnPosZ,
							spread,
							raptorAllyTeamID,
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
						spawnPosX = mRandom(spawnMinX, spawnMaxX)
						spawnPosZ = mRandom(spawnMinZ, spawnMaxZ)
						spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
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
								raptorAllyTeamID,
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
						spawnPosX = mRandom(spawnMinX, spawnMaxX)
						spawnPosZ = mRandom(spawnMinZ, spawnMaxZ)
						spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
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
								raptorAllyTeamID,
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
			if
				(canSpawnBurrow and GetGameSeconds < config.gracePeriodInitial * 0.9)
				or (canSpawnBurrow and config.burrowSpawnType == "avoid")
			then -- Don't spawn new burrows in existing creep during grace period - Force them to spread as much as they can..... AT LEAST THAT'S HOW IT'S SUPPOSED TO WORK, lol.
				canSpawnBurrow = not GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ)
			end

			if canSpawnBurrow then
				foundLocation = true
				if not GG.UnitTypeLimits.IsAtLimit(raptorTeamID, config.burrowDef) then
					local burrowID =
						CreateUnit(config.burrowName, spawnPosX, spawnPosY, spawnPosZ, mRandom(0, 3), raptorTeamID)
					if burrowID then
						SetupBurrow(burrowID, spawnPosX, spawnPosY, spawnPosZ)
					end
				end
			else
				timeOfLastSpawn = GetGameSeconds
				--playerAggression = playerAggression + (config.angerBonus*(queenAnger*0.01))
			end
		end
		tracy.ZoneEnd()
		return foundLocation
	end

	function updateQueenHealth()
		local totalHealth = 0
		local totalMaxHealth = 0
		aliveBossesMaxHealth = 0
		for bossID, status in pairs(bosses.statuses) do
			if status.isDead then
				totalMaxHealth = totalMaxHealth + status.maxHealth
			else
				local health, maxHealth = GetUnitHealth(bossID)
				table.mergeInPlace(status, { health = health, maxHealth = maxHealth })

				totalHealth = totalHealth + health
				aliveBossesMaxHealth = aliveBossesMaxHealth + maxHealth
				totalMaxHealth = totalMaxHealth + maxHealth
			end
		end

		if next(queenIDs) ~= nil then
			local boltsPerQueen = math.ceil(256 / SetCount(queenIDs)) -- 256 is all that can be shown at once
			if queenStagger.currentlyStaggered == false then
				if queenStagger.CurrentHealth > 0 then
					SetGameRulesParam(
						"raptorQueenStaggerPercentage",
						math.ceil((queenStagger.CurrentHealth / queenStagger.Health) * 100)
					)
					for queenID, _ in pairs(queenIDs) do
						Spring.SetUnitHealth(queenID, { paralyze = 0 })
					end
				else
					queenStagger.currentlyStaggered = true
					queenStagger.CurrentTimer = queenStagger.Time + 0
					for queenID, _ in pairs(queenIDs) do
						local ux, uy, uz = Spring.GetUnitPosition(queenID)
						Spring.AddUnitDamage(queenID, 0, 1600000)
						Spring.SetUnitHealth(queenID, { paralyze = 16000000 })
						for j = 1, math.min(50, boltsPerQueen) do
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
						"raptorQueenStaggerPercentage",
						math.ceil((1 - (queenStagger.CurrentTimer / queenStagger.Time)) * 100)
					)
				end
			end

			if queenStagger.currentlyStaggered == true then
				queenStagger.CurrentTimer = queenStagger.CurrentTimer - 1
				if queenStagger.CurrentTimer > 0 then
					SetGameRulesParam(
						"raptorQueenStaggerPercentage",
						math.ceil((1 - (queenStagger.CurrentTimer / queenStagger.Time)) * 100)
					)
					for queenID, _ in pairs(queenIDs) do
						local ux, uy, uz = Spring.GetUnitPosition(queenID)
						Spring.AddUnitDamage(queenID, 0, 1600000)
						Spring.SetUnitHealth(queenID, { paralyze = 16000000 })
						for j = 1, math.min(10, boltsPerQueen) do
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
					queenStagger.currentlyStaggered = false
					queenStagger.Time = queenStagger.Time + 5
					queenStagger.CurrentTimer = queenStagger.Time + 0
					queenStagger.Health = queenStagger.Health * 1.1
					queenStagger.CurrentHealth = queenStagger.Health
					SetGameRulesParam(
						"raptorQueenStaggerPercentage",
						math.ceil((queenStagger.CurrentHealth / queenStagger.Health) * 100)
					)
				end
			end

			if queenStagger.currentlyStaggered == false and queenStagger.CurrentHealth <= 0 then
				queenStagger.CurrentTimer = queenStagger.CurrentTimer - 1
			end

			SetGameRulesParam("raptorQueenStaggerActive", queenStagger.currentlyStaggered)
		end

		if totalMaxHealth and totalMaxHealth > 0 then
			SetGameRulesParam("raptorQueenHealth", math.floor(0.5 + ((totalHealth / totalMaxHealth) * 100)))
			RaptorQueenHealthPercentage = math.floor(0.5 + ((totalHealth / totalMaxHealth) * 100))
		else
			SetGameRulesParam("raptorQueenHealth", 0)
			RaptorQueenHealthPercentage = 0
		end

		SetGameRulesParam("pveBossInfo", Json.encode(bosses))
	end

	function SpawnQueen()
		if GG.UnitTypeLimits.IsAtLimit(raptorTeamID, UnitDefNames[config.queenName].id) then
			return nil
		end

		local bestScore = 0
		local bestBurrowID
		local sx, sy, sz
		for burrowID, _ in pairs(burrows) do
			-- Try to spawn the queen at the 'best' burrow
			local x, y, z = GetUnitPosition(burrowID)
			if x and y and z and not queenIDs[burrowID] then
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
			--	DestroyUnit(bestBurrowID, true, false)
			--end
			return CreateUnit(config.queenName, sx, sy, sz, mRandom(0, 3), raptorTeamID), bestBurrowID
		end

		local x, z, y
		local tries = 0
		local canSpawnQueen = false
		repeat
			x, z = StartboxLib.GetRandomPos(raptorAllyTeamID, 0, 1)
			if not x then
				break
			end
			y = GetGroundHeight(x, z)
			tries = tries + 1
			canSpawnQueen = positionCheckLibrary.FlatAreaCheck(x, y, z, 128, 30, true)

			if canSpawnQueen then
				if tries < maxTries * 3 then
					canSpawnQueen = positionCheckLibrary.VisibilityCheckEnemy(
						x,
						y,
						z,
						config.burrowSize,
						raptorAllyTeamID,
						true,
						true,
						true
					)
				else
					canSpawnQueen = positionCheckLibrary.VisibilityCheckEnemy(
						x,
						y,
						z,
						config.burrowSize,
						raptorAllyTeamID,
						true,
						true,
						false
					)
				end
			end

			if canSpawnQueen then
				canSpawnQueen = positionCheckLibrary.OccupancyCheck(x, y, z, config.burrowSize * 0.25)
			end

			if canSpawnQueen then
				canSpawnQueen = positionCheckLibrary.MapEdgeCheck(x, y, z, 256)
			end

		until canSpawnQueen == true or tries >= maxTries * 6

		if canSpawnQueen then
			return CreateUnit(config.queenName, x, y, z, mRandom(0, 3), raptorTeamID)
		else
			for i = 1, 100 do
				x, z = StartboxLib.GetRandomPos(raptorAllyTeamID, 0, 1)
				if not x then
					break
				end
				y = GetGroundHeight(x, z)

				canSpawnQueen = positionCheckLibrary.StartboxCheck(x, y, z, raptorAllyTeamID)
				if canSpawnQueen then
					canSpawnQueen = positionCheckLibrary.FlatAreaCheck(x, y, z, 128, 30, true)
				end
				if canSpawnQueen then
					canSpawnQueen = positionCheckLibrary.MapEdgeCheck(x, y, z, 128)
				end
				if canSpawnQueen then
					canSpawnQueen = positionCheckLibrary.OccupancyCheck(x, y, z, 128)
				end
				if canSpawnQueen then
					return CreateUnit(config.queenName, x, y, z, mRandom(0, 3), raptorTeamID)
				end
			end
		end
		return nil
	end

	function Wave()
		if gameOver then
			return
		end

		squadManagerKillerLoop()
		waveParameters.waveCounter = waveParameters.waveCounter + 1
		waveParameters.baseCooldown = waveParameters.baseCooldown - 1
		waveParameters.airWave.cooldown = waveParameters.airWave.cooldown - 1
		waveParameters.basicWave.cooldown = waveParameters.basicWave.cooldown - 1
		waveParameters.specialWave.cooldown = waveParameters.specialWave.cooldown - 1
		waveParameters.smallWave.cooldown = waveParameters.smallWave.cooldown - 1
		waveParameters.largerWave.cooldown = waveParameters.largerWave.cooldown - 1
		waveParameters.hugeWave.cooldown = waveParameters.hugeWave.cooldown - 1
		waveParameters.epicWave.cooldown = waveParameters.epicWave.cooldown - 1

		waveParameters.waveSpecialPercentage = mRandom(5, 25)
		waveParameters.waveAirPercentage = mRandom(5, 33)

		waveParameters.waveSizeMultiplier = mRandom(5, 20) * 0.1
		waveParameters.waveTimeMultiplier = mRandom(5, 20) * 0.1

		if waveParameters.baseCooldown <= 0 then
			-- special waves
			if
				techAnger > config.airStartAnger
				and waveParameters.airWave.cooldown <= 0
				and mRandom() <= config.spawnChance
			then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.airWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = mRandom(5, 25)
				waveParameters.waveAirPercentage = 75
				waveParameters.waveSizeMultiplier = 2
				waveParameters.waveTimeMultiplier = 2
			elseif waveParameters.specialWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.specialWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = 50
				waveParameters.waveAirPercentage = mRandom(5, 33)

				waveParameters.waveSizeMultiplier = 2
				waveParameters.waveTimeMultiplier = 2
			elseif waveParameters.basicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.basicWave.cooldown = mRandom(0, 10)

				waveParameters.waveSpecialPercentage = 0
				waveParameters.waveAirPercentage = 0

				waveParameters.waveSizeMultiplier = 2
				waveParameters.waveTimeMultiplier = 2
			elseif waveParameters.smallWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.smallWave.cooldown = mRandom(0, 10)

				waveParameters.waveSizeMultiplier = 0.5
				waveParameters.waveTimeMultiplier = 0.5
			elseif waveParameters.largerWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.largerWave.cooldown = mRandom(0, 25)

				waveParameters.waveSizeMultiplier = 1.5
				waveParameters.waveTimeMultiplier = 1.5

				waveParameters.waveAirPercentage = mRandom(5, 20)
				waveParameters.waveSpecialPercentage = mRandom(5, 20)
			elseif waveParameters.hugeWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.hugeWave.cooldown = mRandom(0, 50)

				waveParameters.waveSizeMultiplier = 3
				waveParameters.waveTimeMultiplier = 2

				waveParameters.waveAirPercentage = mRandom(5, 15)
				waveParameters.waveSpecialPercentage = mRandom(5, 15)
			elseif waveParameters.epicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
				waveParameters.baseCooldown = mRandom(0, 2)
				waveParameters.epicWave.cooldown = mRandom(0, 100)

				waveParameters.waveSizeMultiplier = 5
				waveParameters.waveTimeMultiplier = 2.5

				waveParameters.waveAirPercentage = mRandom(5, 10)
				waveParameters.waveSpecialPercentage = mRandom(5, 10)
			end
		end

		waveParameters.waveSizeMultiplier = waveParameters.waveSizeMultiplier * waveParameters.firstWavesBoost

		local cCount = 0
		local loopCounter = 0
		local squadCounter = 0

		repeat
			loopCounter = loopCounter + 1
			for burrowID in pairs(burrows) do
				if mRandom() <= config.spawnChance then
					squadCounter = 0
					local airRandom = mRandom(1, 100)
					local specialRandom = mRandom(1, 100)
					local squad
					if techAnger > config.airStartAnger and airRandom <= waveParameters.waveAirPercentage then
						for _ = 1, 1000 do
							if specialRandom <= waveParameters.waveSpecialPercentage then
								local potentialSquad =
									squadSpawnOptions.specialAir[mRandom(1, #squadSpawnOptions.specialAir)]
								if
									(potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger)
									or (
										specialRandom <= 1
										and math.max(10, potentialSquad.minAnger - 30) <= techAnger
										and math.max(40, potentialSquad.maxAnger - 30) >= techAnger
									)
								then -- Super Squad
									squad = potentialSquad
									break
								end
							else
								local potentialSquad =
									squadSpawnOptions.basicAir[mRandom(1, #squadSpawnOptions.basicAir)]
								if potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger then
									squad = potentialSquad
									break
								end
							end
						end
					else
						for _ = 1, 1000 do
							if specialRandom <= waveParameters.waveSpecialPercentage then
								local potentialSquad = squadSpawnOptions.special[mRandom(1, #squadSpawnOptions.special)]
								if
									(potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger)
									or (
										specialRandom <= 1
										and math.max(10, potentialSquad.minAnger - 30) <= techAnger
										and math.max(40, potentialSquad.maxAnger - 30) >= techAnger
									)
								then -- Super Squad
									squad = potentialSquad
									break
								end
							else
								local potentialSquad = squadSpawnOptions.basic[mRandom(1, #squadSpawnOptions.basic)]
								if potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger then
									squad = potentialSquad
									break
								end
							end
						end
					end
					if squad then
						for _, squadTable in pairs(squad.units) do
							local unitNumber = squadTable.count
							local raptorName = squadTable.unit
							if UnitDefNames[raptorName] and unitNumber and unitNumber > 0 then
								for j = 1, unitNumber, 1 do
									if mRandom() <= config.spawnChance or j == 1 then
										squadCounter = squadCounter + 1
										table.insert(spawnQueue, {
											burrow = burrowID,
											unitName = raptorName,
											team = raptorTeamID,
											squadID = squadCounter,
										})
										cCount = cCount + 1
									end
								end
							elseif not UnitDefNames[raptorName] then
								Spring.Echo("[ERROR] Invalid Raptor Unit Name", raptorName)
							else
								Spring.Echo("[ERROR] Invalid Raptor Squad", raptorName)
							end
						end
					end
					if loopCounter <= 1 then
						squad = nil
						squadCounter = 0
						for _ = 1, 1000 do
							local potentialSquad = squadSpawnOptions.healer[mRandom(1, #squadSpawnOptions.healer)]
							if potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger then -- Super Squad
								squad = potentialSquad
								break
							end
						end
						if squad then
							for _, squadTable in pairs(squad.units) do
								local unitNumber = squadTable.count
								local raptorName = squadTable.unit
								if UnitDefNames[raptorName] and unitNumber and unitNumber > 0 then
									for j = 1, unitNumber, 1 do
										if mRandom() <= config.spawnChance or j == 1 then
											squadCounter = squadCounter + 1
											table.insert(spawnQueue, {
												burrow = burrowID,
												unitName = raptorName,
												team = raptorTeamID,
												squadID = squadCounter,
											})
											cCount = cCount + 1
										end
									end
								elseif not UnitDefNames[raptorName] then
									Spring.Echo("[ERROR] Invalid Raptor Unit Name", raptorName)
								else
									Spring.Echo("[ERROR] Invalid Raptor Squad", raptorName)
								end
							end
						end
					end
				end
			end
		until cCount > currentMaxWaveSize * waveParameters.waveSizeMultiplier
			or loopCounter >= 200 * config.raptorSpawnMultiplier

		if config.useWaveMsg then
			raptorEvent("wave", cCount)
		end

		waveParameters.firstWavesBoost = math.max(1, waveParameters.firstWavesBoost - 1)

		-- done in a third of the time to the next wave, which needs an empty spawnQueue
		local spawnFrames = config.raptorSpawnRate * waveParameters.waveTimeMultiplier * 30 / 3
		waveSpawnsPerFrame = math.max(minSpawnsPerFrame, math.ceil(cCount / spawnFrames))

		return cCount
	end

	function spawnCreepStructure(unitDefName, spread)
		tracy.ZoneBeginN("Raptors:spawnCreepStructure")
		local canSpawnStructure = false
		spread = spread or 128
		local spawnPosX, spawnPosY, spawnPosZ

		if config.useScum then -- If creep/scum is enabled, only allow to spawn turrets on the creep
			if spread < MAPSIZEX - spread and spread < MAPSIZEZ - spread then
				local flatCheck, occupancyCheck, scumCheck = 0, 0, 0
				for _ = 1, 5 do
					spawnPosX = mRandom(spread, MAPSIZEX - spread)
					spawnPosZ = mRandom(spread, MAPSIZEZ - spread)
					spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
					canSpawnStructure = GG.IsPosInRaptorScum(spawnPosX, spawnPosY, spawnPosZ) -- first, as the cheapest and the one that rejects the most
					scumCheck = scumCheck + 1
					if canSpawnStructure then
						canSpawnStructure =
							positionCheckLibrary.FlatAreaCheck(spawnPosX, spawnPosY, spawnPosZ, spread, 30, true) -- 90% of map should be flat
						flatCheck = flatCheck + 1
					end
					if canSpawnStructure then
						canSpawnStructure = positionCheckLibrary.OccupancyCheck(spawnPosX, spawnPosY, spawnPosZ, spread) -- spread about 96 is suspicious, Probably this fails the most ofte
						occupancyCheck = occupancyCheck + 1
					end
					if canSpawnStructure then
						break
					end
				end
			end
			if tracy then
				--tracy.Message(string.format("spawnCreepStructure: %s, flatCheck=%d, occupancyCheck=%d, scumCheck=%d", unitDefName, flatCheck, occupancyCheck, scumCheck))
				-- testing determined that its mostly occupancy and scum check failing, as expected
			end
		else -- Otherwise use Raptor LoS as creep with Players sensors being the safety zone
			for _ = 1, 5 do
				spawnPosX = mRandom(lsx1 + spread, lsx2 - spread)
				spawnPosZ = mRandom(lsz1 + spread, lsz2 - spread)
				spawnPosY = GetGroundHeight(spawnPosX, spawnPosZ)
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
						raptorAllyTeamID,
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
							raptorAllyTeamID,
							true,
							false,
							false
						)
					) -- we need to reverse result of this, because we want this to be true when pos is in LoS of Raptor team, and the visibility check does the opposite.
				end
				if canSpawnStructure then
					break
				end
			end
		end

		if canSpawnStructure then
			local structureUnitID =
				CreateUnit(unitDefName, spawnPosX, spawnPosY, spawnPosZ, mRandom(0, 3), raptorTeamID)
			if structureUnitID then
				SetUnitBlocking(structureUnitID, false, false)
				tracy.ZoneEnd()
				return structureUnitID, spawnPosX, spawnPosY, spawnPosZ
			else
				if tracy then
					tracy.Message(
						string.format(
							"spawnCreepStructure: Failed to spawn %s at %d*%d*%d ",
							unitDefName,
							spawnPosX,
							spawnPosY,
							spawnPosZ
						)
					)
				end
			end
		end
		tracy.ZoneEnd()
	end

	function spawnCreepStructuresWave()
		tracy.ZoneBeginN("Raptors:spawnCreepStructuresWave")
		for uName, uSettings in pairs(config.raptorTurrets) do
			if not UnitDefNames[uName] then
				-- skip unknown unit names from config
			else
				if not uSettings.maxQueenAnger then
					uSettings.maxQueenAnger = uSettings.minQueenAnger + 100
				end
				if uSettings.minQueenAnger <= techAnger and uSettings.maxQueenAnger >= techAnger then
					local numOfTurrets = (uSettings.spawnedPerWave * (1 - config.raptorPerPlayerMultiplier))
						+ (uSettings.spawnedPerWave * config.raptorPerPlayerMultiplier)
							* (math.min(humanTeamCount, 8))
					local maxExisting = (uSettings.maxExisting * (1 - config.raptorPerPlayerMultiplier))
						+ (uSettings.maxExisting * config.raptorPerPlayerMultiplier) * (math.min(humanTeamCount, 8))
					local maxAllowedToSpawn
					if techAnger <= 100 then -- i don't know how this works but it does. scales maximum amount of turrets allowed to spawn with techAnger.
						maxAllowedToSpawn = math.ceil(
							maxExisting
								* (
									(techAnger - uSettings.minQueenAnger)
									/ (
										math.min(
											100 - uSettings.minQueenAnger,
											uSettings.maxQueenAnger - uSettings.minQueenAnger
										)
									)
								)
						)
					else
						maxAllowedToSpawn = math.ceil(maxExisting * (techAnger * 0.01))
					end
					--Spring.Echo(uName,"MaxExisting",maxExisting,"MaxAllowed",maxAllowedToSpawn)
					local currentCountOfTurretDef = GetTeamUnitDefCount(raptorTeamID, UnitDefNames[uName].id)

					for i = 1, math.ceil(numOfTurrets) do
						if
							mRandom()
								< config.spawnChance * math.min((GetGameSeconds / config.gracePeriodInitial), 1)
							and (currentCountOfTurretDef <= maxAllowedToSpawn)
							and not GG.UnitTypeLimits.IsAtLimit(raptorTeamID, UnitDefNames[uName].id)
						then
							if i <= numOfTurrets or mRandom() <= numOfTurrets % 1 then
								local attempts = 0
								local footprintX = UnitDefNames[uName].xsize -- why the fuck is this footprint *2??????
								local footprintZ = UnitDefNames[uName].zsize -- why the fuck is this footprint *2??????
								local footprintAvg = 128
								if footprintX and footprintZ then
									footprintAvg = (footprintX + footprintZ) * 4 -- this is about (8 + 8) * 4 == 64 on average
								end
								repeat
									attempts = attempts + 1
									local turretUnitID, spawnPosX, spawnPosY, spawnPosZ =
										spawnCreepStructure(uName, footprintAvg + 32) -- call with 96 on average
									if turretUnitID then
										currentCountOfTurretDef = currentCountOfTurretDef + 1
										setRaptorXP(turretUnitID)
										if isStaticBuilder[UnitDefNames[uName].id] then
											GiveOrderToUnit(turretUnitID, CMD.PATROL, {
												spawnPosX + mRandom(-128, 128),
												spawnPosY,
												spawnPosZ + mRandom(-128, 128),
											}, { "meta" })
										end
									end
								until turretUnitID or attempts > 10
							end
						end
					end
				end
			end -- if UnitDefNames[uName]
		end
		tracy.ZoneEnd()
	end

	function SpawnMinions(unitID, unitDefID)
		local unitName = UnitDefs[unitDefID].name
		if config.raptorMinions[unitName] then
			local minion = config.raptorMinions[unitName][mRandom(1, #config.raptorMinions[unitName])]
			SpawnRandomOffWaveSquad(unitID, minion, 4)
		end
	end

	--------------------------------------------------------------------------------
	-- Call-ins
	--------------------------------------------------------------------------------

	function gadget:UnitCreated(unitID, unitDefID, unitTeam)
		local unitDef = UnitDefs[unitDefID]

		if unitTeam == raptorTeamID then
			if needsFirestateOrder[unitDefID] then
				GiveOrderToUnit(unitID, CMD.FIRE_STATE, { config.defaultRaptorFirestate }, 0)
			end
			if unitDef.canCloak then
				GiveOrderToUnit(unitID, 37382, { 1 }, 0)
			end
			return
		end

		-- For each squadTargetsByEcoWeight, remove them
		for _, unitList in pairs(squadTargetsByEcoWeight) do
			unitList:Remove(unitID)
		end

		-- If a wall
		if isObject[unitDefID] then
			return
		end

		if not unitDef.canMove or (unitDef.customParams and unitDef.customParams.iscommander) then
			-- Calculate an eco value based on energy and metal production
			local ecoValue = 1
			if unitDef.energyMake then
				ecoValue = ecoValue + unitDef.energyMake
			end
			if unitDef.energyUpkeep and unitDef.energyUpkeep < 0 then
				ecoValue = ecoValue - unitDef.energyUpkeep
			end
			if unitDef.windGenerator then
				ecoValue = ecoValue + unitDef.windGenerator * 0.75
			end
			if unitDef.tidalGenerator then
				ecoValue = ecoValue + unitDef.tidalGenerator * 15
			end
			if unitDef.extractsMetal and unitDef.extractsMetal > 0 then
				ecoValue = ecoValue + 200
			end
			if unitDef.customParams and unitDef.customParams.energyconv_capacity then
				ecoValue = ecoValue + tonumber(unitDef.customParams.energyconv_capacity) / 2
			end

			-- Decoy fusion support
			if unitDef.customParams and unitDef.customParams.decoyfor == "armfus" then
				ecoValue = ecoValue + 1000
			end

			-- Make it extra risky to build T2 eco
			if
				unitDef.customParams
				and unitDef.customParams.techlevel
				and tonumber(unitDef.customParams.techlevel) > 1
			then
				ecoValue = ecoValue * tonumber(unitDef.customParams.techlevel) * 2
			end

			-- Anti-nuke - add value to force players to go T2 economy, rather than staying T1
			if
				unitDef.customParams
				and (unitDef.customParams.unitgroup == "antinuke" or unitDef.customParams.unitgroup == "nuke")
			then
				ecoValue = 1000
			end
			-- Spring.Echo("Built units eco value: " .. ecoValue)

			-- Ends up building an object like:
			-- {
			--  0: [non-eco]
			--	25: [t1 windmill, t1 solar, t1 mex],
			--	75: [adv solar]
			--	1000: [fusion]
			--	3000: [adv fusion]
			-- }

			if not squadTargetsByEcoWeight[ecoValue] then
				squadTargetsByEcoWeight[ecoValue] = SetListUtilities.NewSetListNoTable()
			end

			squadTargetsByEcoWeight[ecoValue]:Add(unitID)
		end

		if config.ecoBuildingsPenalty[unitDefID] then
			playerAggressionEcoValue = playerAggressionEcoValue
				+ (config.ecoBuildingsPenalty[unitDefID] / (config.queenTime / 3600)) -- scale to 60minutes = 3600seconds queen time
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
			unitTeam ~= raptorTeamID
			and attackerTeam ~= raptorTeamID
			and not queenIDs[unitID] -- a queen can have been given away
			and not queenIDs[attackerID]
		then
			return damage, 1
		end

		if unitTeam == raptorTeamID then
			if
				attackerTeam == raptorTeamID
				and not (attackerDefID and config.raptorBehaviours.ALLOWFRIENDLYFIRE[attackerDefID])
			then
				return 0
			end
			damage = damage / config.healthMod
		end

		if attackerTeam == raptorTeamID then
			damage = damage * config.damageMod
		end

		if queenIDs[unitID] then -- Queen Resistance
			if attackerDefID then
				if weaponID == -1 and damage > 1 then
					damage = 1
				end

				if RaptorQueenHealthPercentage then
					if RaptorQueenHealthPercentage > 50 then
						damage = damage * 2
					elseif RaptorQueenHealthPercentage > 25 then
					elseif RaptorQueenHealthPercentage > 10 then
						damage = damage * 0.75
					elseif RaptorQueenHealthPercentage > 5 then
						damage = damage * 0.5
					elseif RaptorQueenHealthPercentage <= 5 then
						damage = damage * 0.25
					end
				end

				attackerDefID = tostring(attackerDefID)
				local resistMult = config.queenResistanceMult
				if not queenResistance[attackerDefID] then
					queenResistance[attackerDefID] = {
						damage = damage * 5 * resistMult,
						notify = 0,
					}
				end
				local qr = queenResistance[attackerDefID]
				local resistPercent = math.min(qr.damage / aliveBossesMaxHealth, 0.95)
				if resistPercent > 0.5 then
					if qr.notify == 0 then
						raptorEvent("queenResistance", tonumber(attackerDefID))
						qr.notify = 1
					end
				end
				if UnitDefStaggerMultiplier[attackerDefID] then
					queenStagger.CurrentHealth = queenStagger.CurrentHealth
						- (
							math.max(
								damage * 0.25,
								(math.min((damage * (1 - resistPercent) * 2), damage)) / nTotalQueens
							) * UnitDefStaggerMultiplier[attackerDefID]
						)
				else
					queenStagger.CurrentHealth = queenStagger.CurrentHealth
						- (math.max(damage * 0.25, math.min((damage * (1 - resistPercent) * 2), damage)) / nTotalQueens)
				end

				if queenStagger.currentlyStaggered then
					damage = damage - (damage * resistPercent * 0.5)
					queenStagger.CurrentTimer = queenStagger.CurrentTimer - (damage * 0.0001)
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

				qr.damage = qr.damage + (damage * 5 * resistMult)
				qr.percent = resistPercent
			else
				damage = 1
			end
			return damage
		end
		if attackerID and queenIDs[attackerID] then -- Boss Resistance
			if RaptorQueenHealthPercentage then
				if RaptorQueenHealthPercentage > 50 then
					damage = damage * 0.25
				elseif RaptorQueenHealthPercentage > 25 then
					damage = damage * 0.5
				elseif RaptorQueenHealthPercentage > 10 then
					damage = damage * 0.75
				elseif RaptorQueenHealthPercentage > 5 then
				elseif RaptorQueenHealthPercentage <= 5 then
					damage = damage * 2
				end
			end
		end
		return damage, 1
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
		if
			unitTeam ~= raptorTeamID
			and attackerTeam ~= raptorTeamID
			and not queenIDs[unitID]
			and not config.raptorBehaviours.SKIRMISH[attackerDefID] -- these two also act for other teams' raptors
			and not config.raptorBehaviours.BERSERK[attackerDefID]
		then
			return
		end

		if not UnitReactionsTimeout[unitID] then
			UnitReactionsTimeout[unitID] = 0
		end
		if UnitReactionsTimeout[unitID] < GetGameSeconds - 2 then
			if
				config.raptorBehaviours.SKIRMISH[attackerDefID]
				and (unitTeam ~= raptorTeamID)
				and attackerID
				and (mRandom() < config.raptorBehaviours.SKIRMISH[attackerDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ux, uy, uz = GetUnitPosition(unitID)
				local x, y, z = GetUnitPosition(attackerID)
				if x and ux then
					local angle = math.atan2(ux - x, uz - z)
					local sinA, cosA = math.sin(angle), math.cos(angle)
					local distance = mRandom(
						math.ceil(config.raptorBehaviours.SKIRMISH[attackerDefID].distance * 0.75),
						math.floor(config.raptorBehaviours.SKIRMISH[attackerDefID].distance * 1.25)
					)
					local dx, dz = sinA * distance, cosA * distance
					if
						config.raptorBehaviours.SKIRMISH[attackerDefID].teleport
						and (unitTeleportCooldown[attackerID] or 1) < GetGameFrame
						and positionCheckLibrary.FlatAreaCheck(x - dx, y, z - dz, 64, 30, false)
						and positionCheckLibrary.MapEdgeCheck(x - dx, y, z - dz, 64)
					then
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, x, y, z)
						SetUnitPosition(attackerID, x - dx, z - dz)
						GiveOrderToUnit(attackerID, CMD.STOP, 0, 0)
						GG.ScavengersSpawnEffectUnitDefID(attackerDefID, x - dx, y, z - dz)
						unitTeleportCooldown[attackerID] = GetGameFrame
							+ config.raptorBehaviours.SKIRMISH[attackerDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(attackerID, CMD.MOVE, { x - dx, y, z - dz }, {})
					end
					unitCowardCooldown[attackerID] = GetGameFrame + 900
				end
			elseif
				config.raptorBehaviours.COWARD[unitDefID]
				and (unitTeam == raptorTeamID)
				and attackerID
				and (mRandom() < config.raptorBehaviours.COWARD[unitDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local curH, maxH = GetUnitHealth(unitID)
				if curH and maxH and curH < (maxH * 0.8) then
					local ax, ay, az = GetUnitPosition(attackerID)
					local x, y, z = GetUnitPosition(unitID)
					if x and ax then
						local angle = math.atan2(ax - x, az - z)
						local sinA, cosA = math.sin(angle), math.cos(angle)
						local distance = mRandom(
							math.ceil(config.raptorBehaviours.COWARD[unitDefID].distance * 0.75),
							math.floor(config.raptorBehaviours.COWARD[unitDefID].distance * 1.25)
						)
						local dx, dz = sinA * distance, cosA * distance
						if
							config.raptorBehaviours.COWARD[unitDefID].teleport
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
								+ config.raptorBehaviours.COWARD[unitDefID].teleportcooldown * 30
						else
							GiveOrderToUnit(unitID, CMD.MOVE, { x - dx, y, z - dz }, {})
						end
						unitCowardCooldown[unitID] = GetGameFrame + 900
					end
				end
			elseif
				config.raptorBehaviours.BERSERK[unitDefID]
				and (unitTeam == raptorTeamID)
				and attackerID
				and (mRandom() < config.raptorBehaviours.BERSERK[unitDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ax, ay, az = GetUnitPosition(attackerID)
				local x, y, z = GetUnitPosition(unitID)
				local separation = GetUnitSeparation(unitID, attackerID)
				if ax and separation < (config.raptorBehaviours.BERSERK[unitDefID].distance or 10000) then
					ax = ax + mRandom(-128, 128)
					az = az + mRandom(-128, 128)
					if
						config.raptorBehaviours.BERSERK[unitDefID].teleport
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
							+ config.raptorBehaviours.BERSERK[unitDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(unitID, CMD.MOVE, { ax, ay, az }, {})
					end
					unitCowardCooldown[unitID] = GetGameFrame + 900
				end
			elseif
				config.raptorBehaviours.BERSERK[attackerDefID]
				and (unitTeam ~= raptorTeamID)
				and attackerID
				and (mRandom() < config.raptorBehaviours.BERSERK[attackerDefID].chance)
				and unitTeam ~= attackerTeam
			then
				UnitReactionsTimeout[unitID] = GetGameSeconds
				local ax, ay, az = GetUnitPosition(unitID)
				local x, y, z = GetUnitPosition(attackerID)
				local separation = GetUnitSeparation(unitID, attackerID)
				if ax and separation < (config.raptorBehaviours.BERSERK[attackerDefID].distance or 10000) then
					ax = ax + mRandom(-128, 128)
					az = az + mRandom(-128, 128)
					if
						config.raptorBehaviours.BERSERK[attackerDefID].teleport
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
							+ config.raptorBehaviours.BERSERK[attackerDefID].teleportcooldown * 30
					else
						GiveOrderToUnit(attackerID, CMD.MOVE, { ax, ay, az }, {})
					end
					unitCowardCooldown[attackerID] = GetGameFrame + 900
				end
			end
		end

		if queenIDs[unitID] then
			if attackerTeam and attackerTeam ~= raptorTeamID then
				bosses.playerDamages[tostring(attackerTeam)] = (bosses.playerDamages[tostring(attackerTeam)] or 0)
					+ damage
			end
		end

		if not UnitLifetimeResetTimeout[unitID] then
			UnitLifetimeResetTimeout[unitID] = 0
		end
		if
			(unitTeam == raptorTeamID or attackerTeam == raptorTeamID)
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

	function gadget:GameStart()
		gadget:SetInitialSpawnBox()
	end

	function gadget:SetInitialSpawnBox()
		if
			config.burrowSpawnType == "initialbox"
			or config.burrowSpawnType == "alwaysbox"
			or config.burrowSpawnType == "initialbox_post"
		then
			local _, _, _, _, _, luaAllyID = GetTeamInfo(raptorTeamID, false)
			if luaAllyID then
				lsx1, lsz1, lsx2, lsz2 = RaptorStartboxXMin, RaptorStartboxZMin, RaptorStartboxXMax, RaptorStartboxZMax
				if not lsx1 or not lsz1 or not lsx2 or not lsz2 then
					config.burrowSpawnType = "avoid"
					Spring.Log(
						gadget:GetInfo().name,
						LOG.INFO,
						"No Raptor start box available, Burrow Placement set to 'Avoid Players'"
					)
					noRaptorStartbox = true
				elseif not StartboxLib.HasStartbox(raptorAllyTeamID) then
					config.burrowSpawnType = "avoid"
					Spring.Log(
						gadget:GetInfo().name,
						LOG.INFO,
						"No Raptor start box available, Burrow Placement set to 'Avoid Players'"
					)
					noRaptorStartbox = true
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

	local function clearSpawnQueue()
		spawnQueue = {}
		spawnQueueIndex = 1
		waveSpawnsPerFrame = minSpawnsPerFrame
	end

	local function finishSquad()
		if mRandom(1, 5) == 1 then
			squadCreationQueue.regroupenabled = false
		end
		local squadID = createSquad(squadCreationQueue)
		squadCreationQueue = table.copy(squadCreationQueueDefaults)
		local target = squadsTable[squadID].target
		squadCommanderGiveOrders(squadID, target.x, target.y, target.z)
	end

	local function SpawnRaptors()
		local spawnsPerFrame = math.max(waveSpawnsPerFrame, math.ceil((#spawnQueue - spawnQueueIndex + 1) / 600))
		local spawns = 0
		while true do
			local defs = spawnQueue[spawnQueueIndex]
			if #squadCreationQueue.units > 0 and (not defs or defs.squadID == 1) then
				finishSquad()
				if spawnsPerFrame == minSpawnsPerFrame and defs then
					return
				end
			end
			if not defs then
				if spawnQueueIndex > 1 then
					clearSpawnQueue()
				end
				return
			end
			if spawns >= spawnsPerFrame then
				return
			end
			spawnQueueIndex = spawnQueueIndex + 1

			local x, y, z = getRaptorSpawnLoc(defs.burrow, config.raptorBehaviours.PROBE_UNIT)
			if x and y and z then
				spawns = spawns + 1
				local unitID = not GG.UnitTypeLimits.IsAtLimit(defs.team, UnitDefNames[defs.unitName].id)
					and CreateUnit(defs.unitName, x, y, z, mRandom(0, 3), defs.team)

				if unitID then
					if defs.burrow and not squadCreationQueue.burrow then
						squadCreationQueue.burrow = defs.burrow
					end
					squadCreationQueue.units[#squadCreationQueue.units + 1] = unitID
					if config.raptorBehaviours.HEALER[UnitDefNames[defs.unitName].id] then
						squadCreationQueue.role = "healer"
						squadCreationQueue.regroupenabled = false
						if squadCreationQueue.life < math.ceil(100 * modOptions.raptor_spawntimemult) then
							squadCreationQueue.life = math.ceil(100 * modOptions.raptor_spawntimemult)
						end
					end
					if config.raptorBehaviours.ARTILLERY[UnitDefNames[defs.unitName].id] then
						squadCreationQueue.role = "artillery"
						squadCreationQueue.regroupenabled = false
						if squadCreationQueue.life < math.ceil(100 * modOptions.raptor_spawntimemult) then
							squadCreationQueue.life = math.ceil(100 * modOptions.raptor_spawntimemult)
						end
					end
					if config.raptorBehaviours.KAMIKAZE[UnitDefNames[defs.unitName].id] then
						squadCreationQueue.role = "kamikaze"
						squadCreationQueue.regroupenabled = false
						if squadCreationQueue.life < math.ceil(100 * modOptions.raptor_spawntimemult) then
							squadCreationQueue.life = math.ceil(100 * modOptions.raptor_spawntimemult)
						end
					end
					if UnitDefNames[defs.unitName].canFly then
						squadCreationQueue.role = "aircraft"
						squadCreationQueue.regroupenabled = false
						if squadCreationQueue.life < math.ceil(100 * modOptions.raptor_spawntimemult) then
							squadCreationQueue.life = math.ceil(100 * modOptions.raptor_spawntimemult)
						end
					end

					setRaptorXP(unitID)
				end
			end
		end
	end

	local function updateSpawnQueen()
		if nSpawnedQueens < nTotalQueens and not gameOver then
			-- spawn queen if not exists
			local queenID = SpawnQueen()
			if queenID then
				nSpawnedQueens = nSpawnedQueens + 1
				queenIDs[queenID] = true
				bosses.statuses[tostring(queenID)] = {}

				local queenSquad = table.copy(squadCreationQueueDefaults)
				queenSquad.life = 999999
				queenSquad.role = "raid"
				queenSquad.units = { queenID }
				createSquad(queenSquad)
				clearSpawnQueue()
				raptorEvent("queen") -- notify unsynced about queen spawn
				local _, queenMaxHP = GetUnitHealth(queenID)
				SetUnitHealth(queenID, math.max(queenMaxHP * (techAnger * 0.01), queenMaxHP * 0.2))
				SetUnitExperience(queenID, 0)
				timeOfLastWave = t
				if nSpawnedQueens == 1 then
					for burrowID, _ in pairs(burrows) do
						if mRandom() < config.spawnChance then
							SpawnRandomOffWaveSquad(burrowID, config.miniBosses[mRandom(1, #config.miniBosses)], 1)
							SpawnRandomOffWaveSquad(burrowID)
						else
							SpawnRandomOffWaveSquad(burrowID)
						end
					end
				end
				SetGameRulesParam("BossFightStarted", 1)
				SetUnitAlwaysVisible(queenID, true)
			end
			return
		end

		if not queenStagger.currentlyStaggered then
			for queenID, _ in pairs(queenIDs) do
				if mRandom() < config.spawnChance / 15 then
					for i = 1, config.queenSpawnMult do
						SpawnMinions(queenID, GetUnitDefID(queenID))
						SpawnMinions(queenID, GetUnitDefID(queenID))
					end
				end
			end
		end
	end

	function updateRaptorSpawnBox()
		if config.burrowSpawnType == "initialbox_post" then
			lsx1 = math.max(RaptorStartboxXMin - ((MAPSIZEX * 0.01) * techAnger), 0)
			lsz1 = math.max(RaptorStartboxZMin - ((MAPSIZEZ * 0.01) * techAnger), 0)
			lsx2 = math.min(RaptorStartboxXMax + ((MAPSIZEX * 0.01) * techAnger), MAPSIZEX)
			lsz2 = math.min(RaptorStartboxZMax + ((MAPSIZEZ * 0.01) * techAnger), MAPSIZEZ)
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

	local raptorEggColors =
		{ "pink", "white", "red", "blue", "darkgreen", "purple", "green", "yellow", "darkred", "acidgreen" }

	function spawnRandomEgg(x, y, z, name)
		local unit = UnitDefNames[name]

		local featureValueMetal = math.ceil(unit.metalCost)
		local featureValueEnergy = featureValueMetal

		local size
		local color
		local chance

		if featureValueMetal <= 1500 then
			size = "s"
			chance = 0.33
		elseif featureValueMetal <= 7500 then
			size = "m"
			chance = 0.66
			featureValueMetal = math.ceil(featureValueMetal * 0.66)
			featureValueEnergy = math.ceil(featureValueEnergy * 0.66)
		else
			size = "l"
			chance = 1
			featureValueMetal = math.ceil(featureValueMetal * 0.33)
			featureValueEnergy = math.ceil(featureValueEnergy * 0.33)
		end

		if mRandom() <= chance then
			if config.raptorEggs[name] and config.raptorEggs[name] ~= "" then
				color = config.raptorEggs[name]
			else
				color = raptorEggColors[mRandom(1, #raptorEggColors)]
			end

			local egg =
				CreateFeature("raptor_egg_" .. size .. "_" .. color, x, y + 20, z, mRandom(-32768, 32767), raptorTeamID)
			if egg then
				SetFeatureMoveCtrl(egg, false, 1, 1, 1, 1, 1, 1, 1, 1, 1)
				SetFeatureVelocity(egg, mRandom(-30, 30) * 0.01, mRandom(150, 350) * 0.01, mRandom(-30, 30) * 0.01)
				SetFeatureResources(
					egg,
					featureValueMetal,
					featureValueEnergy,
					featureValueMetal * 10,
					1.0,
					featureValueMetal,
					featureValueEnergy
				)
			end
		end
	end

	function decayRandomEggs()
		tracy.ZoneBeginN("Raptors:decayRandomEggs")
		for eggID, _ in pairs(aliveEggsTable) do
			if mRandom(1, 18) == 1 then -- scaled to decay 1000hp egg in about 1 and half minutes +/- RNG
				--local fx, fy, fz = Spring.GetFeaturePosition(eggID)
				SetFeatureHealth(eggID, GetFeatureHealth(eggID) - 40, true)
			end
		end
		tracy.ZoneEnd()
	end

	function gadget:TrySpawnBurrow(t)
		local maxSpawnRetries = math.floor((config.gracePeriodInitial - t) / spawnRetryTimeDiv)
		local spawned = SpawnBurrow()
		timeOfLastSpawn = t
		if not fullySpawned then
			local burrowCount = SetCount(burrows)
			if burrowCount > 1 then
				fullySpawned = true
			elseif spawnRetries >= maxSpawnRetries or firstSpawn then
				spawnAreaMultiplier = spawnAreaMultiplier + 1
				RaptorStartboxXMin, RaptorStartboxZMin, RaptorStartboxXMax, RaptorStartboxZMax =
					EnemyLib.GetAdjustedStartBox(raptorAllyTeamID, config.burrowSize * 1.5 * spawnAreaMultiplier)
				gadget:SetInitialSpawnBox()
				spawnRetries = 0
			else
				spawnRetries = spawnRetries + 1
			end
		end
		if firstSpawn and spawned then
			timeOfLastWave = (config.gracePeriodInitial + 10) - config.raptorSpawnRate
			firstSpawn = false
		end
	end

	local announcedFirstWave = false
	function gadget:GameFrame(n)
		GetGameSeconds = n / 30
		GetGameFrame = n

		if announcedFirstWave == false and GetGameSeconds > config.gracePeriodInitial then
			raptorEvent("firstWave")
			announcedFirstWave = true
		end
		-- remove initial commander (no longer required)
		if n == 1 then
			PutRaptorAlliesInRaptorTeam(n)
			local units = GetTeamUnits(raptorTeamID)
			for _, unitID in ipairs(units) do
				DestroyUnit(unitID, false, true)
			end
		end

		if gameOver then
			return
		end

		local raptorTeamUnitCount = GetTeamUnitCount(raptorTeamID) or 0
		if raptorTeamUnitCount < raptorUnitCap then
			tracy.ZoneBeginN("Raptors:SpawnRaptors")
			SpawnRaptors()
			tracy.ZoneEnd()
		end

		for unitID, defs in pairs(deathQueue) do
			if ValidUnitID(unitID) and not GetUnitIsDead(unitID) then
				DestroyUnit(unitID, defs.selfd or false, defs.reclaimed or false)
			end
		end

		if n % 30 == 16 then
			t = GetGameSeconds
			local burrowCount = SetCount(burrows)
			playerAggression = playerAggression * 0.995
			playerAggressionLevel = math.floor(playerAggression)
			SetGameRulesParam("raptorPlayerAggressionLevel", playerAggressionLevel)
			if nSpawnedQueens == 0 then
				currentMaxWaveSize = (minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
			else
				currentMaxWaveSize = math.ceil(
					(minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
						* (config.bossFightWaveSizeScale * 0.01)
				)
			end
			if pastFirstQueen or modOptions.raptor_graceperiodmult <= 1 then
				techAnger = (t - config.gracePeriodInitial)
					/ ((queenTime / modOptions.raptor_queentimemult) - config.gracePeriodInitial)
					* 100
			else
				techAnger = (t - (config.gracePeriodInitial / modOptions.raptor_graceperiodmult))
					/ ((queenTime / modOptions.raptor_queentimemult) - (config.gracePeriodInitial / modOptions.raptor_graceperiodmult))
					* 100
			end

			techAnger = math.ceil(techAnger * ((config.economyScale * 0.5) + 0.5))
			techAnger = math.clamp(techAnger, 0, 999)

			if t < config.gracePeriod then
				queenAnger = 0
				minBurrows = math.ceil(math.max(4, 2 * (math.min(humanTeamCount, 8))) * (t / config.gracePeriodInitial))
			else
				if nSpawnedQueens == 0 then
					queenAnger = math.clamp(
						math.ceil((t - config.gracePeriod) / (queenTime - config.gracePeriod) * 100)
							+ queenAngerAggressionLevel,
						0,
						100
					)
					minBurrows = 1
				else
					queenAnger = 100
					if modOptions.raptor_endless then
						minBurrows = 4
					else
						minBurrows = 1
					end
				end
				queenAngerAggressionLevel = queenAngerAggressionLevel
					+ ((playerAggression * 0.01) / (config.queenTime / 3600))
					+ playerAggressionEcoValue
				SetGameRulesParam(
					"RaptorQueenAngerGain_Aggression",
					(playerAggression * 0.01) / (config.queenTime / 3600)
				)
				SetGameRulesParam("RaptorQueenAngerGain_Eco", playerAggressionEcoValue)
			end
			SetGameRulesParam("raptorQueenAnger", math.floor(queenAnger))
			SetGameRulesParam("raptorTechAnger", math.floor(techAnger))

			if queenAnger >= 100 or (burrowCount <= 1 and t > config.gracePeriod) then
				-- check if the queen should be alive
				updateSpawnQueen()
			end
			updateQueenHealth()

			if
				burrowCount < minBurrows
				or (config.burrowSpawnRate < t - timeOfLastSpawn and burrowCount < maxBurrows)
			then
				if (config.burrowSpawnType == "initialbox") and (t > config.gracePeriodInitial) then
					config.burrowSpawnType = "initialbox_post"
				end
				gadget:TrySpawnBurrow(t)
				raptorEvent("burrowSpawn")
				SetGameRulesParam("raptor_hiveCount", SetCount(burrows))
			elseif config.burrowSpawnRate < t - timeOfLastSpawn and burrowCount >= maxBurrows then
				timeOfLastSpawn = t
			end

			if t > config.gracePeriodInitial + 5 then
				if
					burrowCount > 0
					and next(spawnQueue) == nil
					and ((config.raptorSpawnRate * waveParameters.waveTimeMultiplier) < (t - timeOfLastWave))
				then
					Wave()
					timeOfLastWave = t
				end
			end

			updateRaptorSpawnBox()
		end
		if turretWaveRequested or (n % ((math.ceil(config.turretSpawnRate)) * 30) == 0 and n > 900) then
			turretWaveRequested = false
			if raptorTeamUnitCount < raptorUnitCap then
				spawnCreepStructuresWave()
			end
		end
		local squadID = ((n % (#squadsTable * 3)) + 1) / 3 --*3 and /3 for lowering the rate of commands
		if
			squadID
			and squadsTable[squadID]
			and (squadsTable[squadID].squadRegroupEnabled or squadsTable[squadID].squadRegrouping)
		then
			local targetx, targety, targetz =
				squadsTable[squadID].target.x, squadsTable[squadID].target.y, squadsTable[squadID].target.z
			if targetx then
				squadCommanderGiveOrders(squadID, targetx, targety, targetz)
			else
				refreshSquad(squadID)
			end
		end
		if n % 7 == 3 then
			local raptors = GetTeamUnits(raptorTeamID)
			for i = 1, #raptors do
				local unitID = raptors[i]
				local defID
				-- constant 1/33 roll first so the def lookups only run for units that pass it;
				-- 1/33 * 1/count keeps the old 1/(33*count) odds
				if mRandom(1, 33) == 1 then
					defID = GetUnitDefID(unitID)
					if
						defID
						and mRandom(1, math.max(1, GetTeamUnitDefCount(raptorTeamID, defID))) == 1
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
					(math.random(1, 5) == 1 or queenIDs[unitID])
					and not isStatic[defID or GetUnitDefID(unitID)]
					and GetUnitCommandCount(unitID) == 0
					and not GetUnitIsDead(unitID)
				then
					if unitCowardCooldown[unitID] then
						unitCowardCooldown[unitID] = nil
					end
					local squad = squadsTable[unitSquadTable[unitID]]
					if squad then
						local pos = squad.squadRegrouping and squad.regroupPos or squad.target
						giveSquadOrder(unitID, squad.squadRegrouping and "raid" or squad.squadRole, pos.x, pos.y, pos.z)
					else
						local pos = getRandomEnemyPos()
						GiveOrderToUnit(unitID, CMD.FIGHT, { pos.x, pos.y, pos.z }, {})
					end
				end
			end
		end
		if n % 6 == 2 then
			decayRandomEggs()
		end
		manageAllSquads()
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
		if unitTeam == raptorTeamID then
			if config.useEggs then
				local x, y, z = GetUnitPosition(unitID)
				spawnRandomEgg(x, y, z, UnitDefs[unitDefID].name)
			end
			if unitDefID == config.burrowDef then
				if mRandom() <= config.spawnChance then
					turretWaveRequested = true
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
		elseif unitTeam == raptorTeamID then
			table.removeFirst(squadCreationQueue.units, unitID)
		end

		if unitTeam == raptorTeamID then -- squadBurrow is always one of our own units
			for index, _ in ipairs(squadsTable) do
				if squadsTable[index].squadBurrow == unitID then
					squadsTable[index].squadBurrow = nil
				end
			end
		end

		for _, unitList in pairs(squadTargetsByEcoWeight) do
			unitList:Remove(unitID)
		end

		for squad in ipairs(unitTargetPool) do
			if unitTargetPool[squad] == unitID then
				refreshSquad(squad)
			end
		end

		if unitTeam == raptorTeamID then
			local kills = GetGameRulesParam("raptor" .. "Kills") or 0
			SetGameRulesParam("raptor" .. "Kills", kills + 1)
		end

		if queenIDs[unitID] then
			nKilledQueens = nKilledQueens + 1
			queenIDs[unitID] = nil
			table.mergeInPlace(bosses.statuses, { [tostring(unitID)] = { isDead = true, health = 0 } })
			SetGameRulesParam("raptorQueensKilled", nKilledQueens)

			if nKilledQueens >= nTotalQueens then
				SetGameRulesParam("BossFightStarted", 0)
				if modOptions.raptor_endless then
					updateDifficultyForSurvival()
					SetGameRulesParam("raptorQueenAnger", 0)
					SetGameRulesParam("raptorQueenHealth", 0)
					SetGameRulesParam("raptorTechAnger", 0)
				else
					gameOver = GetGameFrame + 200
					SetGameRulesParam("raptorQueenAnger", 0)
					SetGameRulesParam("raptorQueenHealth", 0)
					SetGameRulesParam("raptorTechAnger", 0)
					clearSpawnQueue()

					if not killedRaptorsAllyTeam then
						killedRaptorsAllyTeam = true

						-- kill raptor team
						KillTeam(raptorTeamID)

						-- check if scavengers are in the same allyteam and alive
						local scavengersFoundAlive = false
						for _, teamID in ipairs(GetTeamList(raptorAllyTeamID)) do
							local luaAI = GetTeamLuaAI(teamID)
							if luaAI and luaAI:find("Scavengers") and not select(3, GetTeamInfo(teamID, false)) then
								scavengersFoundAlive = true
							end
						end

						-- kill whole allyteam
						if not scavengersFoundAlive then
							for _, teamID in ipairs(GetTeamList(raptorAllyTeamID)) do
								if not select(3, GetTeamInfo(teamID, false)) then
									KillTeam(teamID)
								end
							end
						end
					end
				end
			end
		end

		if burrows[unitID] and not gameOver then
			local kills = GetGameRulesParam(config.burrowName .. "Kills") or 0
			SetGameRulesParam(config.burrowName .. "Kills", kills + 1)

			burrows[unitID] = nil
			if attackerID and GetUnitTeam(attackerID) ~= raptorTeamID then
				playerAggression = playerAggression + (config.angerBonus / config.raptorSpawnMultiplier)
				config.maxXP = config.maxXP * 1.01
			end

			for i = spawnQueueIndex, #spawnQueue do
				if spawnQueue[i].burrow == unitID then
					spawnQueue[i].burrow = nil -- not spawned
				end
			end

			SetGameRulesParam("raptor_hiveCount", SetCount(burrows))
		elseif
			unitTeam == raptorTeamID
			and UnitDefs[unitDefID].isBuilding
			and (attackerID and GetUnitTeam(attackerID) ~= raptorTeamID)
		then
			playerAggression = playerAggression + ((config.angerBonus / config.raptorSpawnMultiplier) * 0.1)
		end
		if unitTeleportCooldown[unitID] then
			unitTeleportCooldown[unitID] = nil
		end
		unitCowardCooldown[unitID] = nil
		UnitReactionsTimeout[unitID] = nil
		UnitLifetimeResetTimeout[unitID] = nil
		if unitTeam ~= raptorTeamID and config.ecoBuildingsPenalty[unitDefID] then
			playerAggressionEcoValue = playerAggressionEcoValue
				- (config.ecoBuildingsPenalty[unitDefID] / (config.queenTime / 3600)) -- scale to 60minutes = 3600seconds queen time
		end
	end

	function gadget:TeamDied(teamID)
		if humanTeams[teamID] then
			humanTeams[teamID] = nil
			humanTeamCount = humanTeamCount - 1
		end
		--computerTeams[teamID] = nil
	end

	function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
		if newTeam == raptorTeamID then
			return false
		else
			return true
		end
	end

	function gadget:FeatureCreated(featureID, featureAllyTeamID)
		if featureAllyTeamID == raptorAllyTeamID then
			local egg = string.find(FeatureDefs[GetFeatureDefID(featureID)].name, "raptor_egg")
			if egg then
				aliveEggsTable[featureID] = true
			end
		end
	end

	function gadget:FeatureDestroyed(featureID, featureAllyTeamID)
		if aliveEggsTable[featureID] then
			aliveEggsTable[featureID] = nil
		end
	end

	function gadget:GameOver()
		-- don't end game in survival mode
		if config.difficulty ~= config.difficulties.survival then
			gameOver = GetGameFrame
		end
	end

	-- function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions, cmdTag, playerID, fromSynced, fromLua)
	-- 	if teamID == raptorTeamID and cmdID == CMD.SELFD then
	-- 		return false
	-- 	else
	-- 		return true
	-- 	end
	-- end
else -- UNSYNCED
	local hasRaptorEvent = false
	local mRandom = math.random

	local function HasRaptorEvent(ce)
		hasRaptorEvent = (ce ~= "0")
	end

	local function WrapToLuaUI(_, type, num, tech)
		if hasRaptorEvent then
			local raptorEventArgs = {}
			if type ~= nil then
				raptorEventArgs.type = type
			end
			if num ~= nil then
				raptorEventArgs.number = num
			end
			if tech ~= nil then
				raptorEventArgs.tech = tech
			end
			Script.LuaUI.RaptorEvent(raptorEventArgs)
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("RaptorEvent", WrapToLuaUI)
		gadgetHandler:AddChatAction("HasRaptorEvent", HasRaptorEvent, "toggles hasRaptorEvent setting")
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveChatAction("HasRaptorEvent")
	end

	local nocolorshift = { 0, 0, 0 }
	local colorshiftcache = { 0, 0, 0 }
	if gl.SetUnitBufferUniforms then
		function gadget:UnitCreated(unitID, unitDefID, unitTeam)
			if string.find(UnitDefs[unitDefID].name, "raptor") then
				gl.SetUnitBufferUniforms(unitID, nocolorshift, 8)
				colorshiftcache[1] = mRandom(-100, 100) * 0.0001 -- hue (hue hue)
				colorshiftcache[2] = mRandom(-200, 200) * 0.0001 -- saturation
				colorshiftcache[3] = mRandom(-200, 200) * 0.0001 -- brightness
				gl.SetUnitBufferUniforms(unitID, colorshiftcache, 8)
			end
		end
	end
end

-- waves.lua -------------------------------------------------------------------
-- What the burrows send: waves, the squads between them, commanders and minions.
-- A squad waits as one entry of spawnQueue, and SpawnFromQueue creates its units a few per frame.

local PveConfig = require("luarules/pve/config")

---@param pve PveContext
return function(pve)
	local GetGroundBlocked = Spring.GetGroundBlocked
	local GetGroundHeight = Spring.GetGroundHeight
	local GetTeamUnitDefCount = Spring.GetTeamUnitDefCount
	local GetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
	local GetUnitPosition = Spring.GetUnitPosition
	local TestBuildOrder = Spring.TestBuildOrder

	local mRandom = math.random
	local mathCeil = math.ceil
	local mathMax = math.max
	local mathMin = math.min

	local MAPSIZEX, MAPSIZEZ = Game.mapSizeX, Game.mapSizeZ ---@type integer, integer
	local MAX_TRIES = 30 -- for a place next to a burrow
	local MINION_CHANCE = 0.13 -- per second for each type of unit that has minions, multiplied by spawnChance
	local MINION_COUNT = 4

	local config = pve.config
	local mode = pve.mode
	local pveTeamID = pve.pveTeamID
	local burrows = pve.burrows
	local spawnQueue = pve.spawnQueue
	local spawnBudget = pve.budgets.spawns
	local probeUnit = config.behaviours.PROBE_UNIT

	local firstWaveSecond = config.gracePeriodInitial + 10
	pve.timeOfLastWave = firstWaveSecond - config.spawnRate
	-- 0 at the start of a game. A reload forgets how many waves there were, so this is estimated.
	local wavesBefore = mathMax(0, mathCeil((pve.gameSeconds - firstWaveSecond) / config.spawnRate))

	local waveParameters = pve.waveParameters
	waveParameters.firstWavesBoost = mathMax(1, (pve.options.firstWavesBoost or 1) - wavesBefore)
	waveParameters.baseCooldown = 5
	waveParameters.waveSizeMultiplier = 1
	waveParameters.waveTimeMultiplier = 1
	waveParameters.waveAirPercentage = 20
	waveParameters.waveSpecialPercentage = 33
	PveConfig.startWaveTypes(waveParameters, config)

	--------------------------------------------------------------------------------
	-- Squads
	--------------------------------------------------------------------------------

	-- One of each type always comes, the others with the odds of spawnChance.
	function pve.queueSquad(burrowID, squad)
		local units, role = {}, nil
		for _, entry in ipairs(squad.units) do
			local unitDefID = UnitDefNames[entry.unit].id
			local unitRole = config.roleOfDef[unitDefID]
			role = unitRole and unitRole.name or role
			for i = 1, entry.count do
				if mRandom() <= config.spawnChance or i == 1 then
					units[#units + 1] = unitDefID
				end
			end
		end
		if #units > 0 then
			spawnQueue[#spawnQueue + 1] = { burrow = burrowID, units = units, role = role, next = 1 }
			pve.spawnPending = pve.spawnPending + #units
		end
		return #units
	end

	local function getBurrowSurface(burrowID)
		local x, _, z = GetUnitPosition(burrowID)
		---@cast x number
		---@cast z number
		return GetGroundHeight(x, z) > 0 and "land" or "sea"
	end

	---@return integer units
	local function queueRandomSquad(burrowID, surface, canBeAir)
		local anger = waveParameters.waveTechAnger
		local airRandom = canBeAir and mRandom(1, 100) or 101
		local specialRandom = mRandom(1, 100)
		local isAir = anger > config.airStartAnger and airRandom <= waveParameters.waveAirPercentage
		local isSpecial = specialRandom <= waveParameters.waveSpecialPercentage
		local isSuperSquad = specialRandom <= 1 and (isSpecial or config.waveRules.earlyBasicSquads)
		local kind = isSpecial and "special" or "basic"
		local squad = PveConfig.pickSquad(config.squadPools, kind, isAir, surface, anger, isSuperSquad)
		return squad and pve.queueSquad(burrowID, squad) or 0
	end

	---@return integer units
	local function queueHealers(burrowID, surface)
		local healerChance = config.waveRules.healerChance or config.spawnChance
		if healerChance < 1 and mRandom() > healerChance then
			return 0
		end
		local anger = waveParameters.waveTechAnger
		local squad = PveConfig.pickSquad(config.squadPools, "healer", false, surface, anger, false)
		return squad and pve.queueSquad(burrowID, squad) or 0
	end

	--------------------------------------------------------------------------------
	-- Commanders: each of them once per wave, and as many as there are player teams at tech anger 100
	--------------------------------------------------------------------------------

	local function newCommanderList(options)
		local names = {}
		for _, name in ipairs(table.sortedKeys(options or {})) do
			local def = UnitDefNames[name] ---@type UnitDef?
			if def then
				names[#names + 1] = name
			end
		end
		return { options = options, names = names, population = 0, sent = {}, sentCount = 0 }
	end

	local commanders = newCommanderList(config.squadSpawnOptionsTable.commanders)
	local decoyCommanders = newCommanderList(config.squadSpawnOptionsTable.decoyCommanders)
	local hasCommanders = #commanders.names > 0 or #decoyCommanders.names > 0

	local function startCommanderWave(list)
		list.sent, list.sentCount, list.population = {}, 0, 0
		for _, name in ipairs(list.names) do
			list.population = list.population + GetTeamUnitDefCount(pveTeamID, UnitDefNames[name].id)
		end
	end

	---@return integer units
	local function queueCommander(burrowID, share)
		if not hasCommanders then
			return 0
		end
		local list = mRandom() <= 0.5 and commanders or decoyCommanders
		local maxPopulation = pve.limitTeamCount * share * (pve.techAnger * 0.01)
		if list.population + list.sentCount >= maxPopulation then
			return 0
		end
		local anger = waveParameters.waveTechAnger
		for _, name in ipairs(list.names) do
			local options = list.options[name]
			if
				not list.sent[name]
				and options.minAnger <= anger
				and options.maxAnger >= anger
				and mRandom() <= config.spawnChance
				and mRandom(1, #list.names) == 1
				and GetTeamUnitDefCount(pveTeamID, UnitDefNames[name].id) < options.maxAlive
			then
				list.sent[name] = true
				list.sentCount = list.sentCount + 1
				return pve.queueSquad(burrowID, { units = { { unit = name, count = 1 } } })
			end
		end
		return 0
	end

	--------------------------------------------------------------------------------
	-- Waves
	--------------------------------------------------------------------------------

	local announcedFirstWave = false

	function pve.announceFirstWave()
		if not announcedFirstWave and pve.gameSeconds > config.gracePeriodInitial then
			announcedFirstWave = true
			pve.sendEvent("firstWave")
		end
	end

	local timeOfLastLifeLoss = 0 ---@type number second

	function pve.tryWave()
		local t = pve.gameSeconds
		local waveInterval = config.spawnRate * waveParameters.waveTimeMultiplier
		if t <= config.gracePeriodInitial + 5 or waveInterval >= t - pve.timeOfLastWave or not next(burrows) then
			return
		end
		if waveInterval < t - timeOfLastLifeLoss then -- once per interval, however long the wave has to wait
			timeOfLastLifeLoss = t
			pve.squadManagerKillerLoop()
		end
		if pve.spawnPending == 0 and pve.getFreeSlots() > 0 then
			pve.Wave()
			pve.timeOfLastWave = t
		end
	end

	function pve.Wave()
		PveConfig.coolDownWaveTypes(waveParameters, config.waveTypes)
		local difficultyScale = 1 ---@type number?
		if mode.difficultyScale then
			difficultyScale = mode.difficultyScale()
		end
		if not difficultyScale then
			return 0
		end
		PveConfig.chooseWaveType(waveParameters, config, waveParameters.waveTechAnger, pve.techAnger)
		if config.waveRules.keepsWaveAnger then
			waveParameters.waveTechAnger = mathMin(999, pve.techAnger * difficultyScale)
		end
		waveParameters.waveSizeMultiplier = waveParameters.waveSizeMultiplier
			* waveParameters.firstWavesBoost
			* difficultyScale
		waveParameters.firstWavesBoost = mathMax(1, waveParameters.firstWavesBoost - 1)
		startCommanderWave(commanders)
		startCommanderWave(decoyCommanders)

		local cCount = 0
		local loopCounter = 0
		repeat
			loopCounter = loopCounter + 1
			for burrowID in pairs(burrows) do
				if mRandom() <= config.spawnChance then
					local surface = getBurrowSurface(burrowID)
					cCount = cCount + queueRandomSquad(burrowID, surface, true)
					if loopCounter == 1 then
						cCount = cCount + queueHealers(burrowID, surface)
					end
					cCount = cCount + queueCommander(burrowID, 1)
				end
			end
		until cCount > pve.currentMaxWaveSize * waveParameters.waveSizeMultiplier
			or loopCounter >= 200 * config.spawnMultiplier

		if config.useWaveMsg then
			pve.sendEvent("wave", mathMin(cCount, pve.getFreeSlots()))
		end

		-- the next wave needs an empty spawnQueue, so this one takes at most a third of the time until then
		local framesToNextWave = config.spawnRate * waveParameters.waveTimeMultiplier * 30
		pve.waveSpawnsPerFrame = mathMax(spawnBudget.perFrame, mathCeil(cCount / (framesToNextWave / 3)))

		return cCount
	end

	--------------------------------------------------------------------------------
	-- Between the waves
	--------------------------------------------------------------------------------

	function pve.SpawnRandomOffWaveSquad(burrowID, unitName, count)
		if unitName then
			if not UnitDefNames[unitName] then
				Spring.Echo("[ERROR] Invalid PvE Unit Name", unitName)
				return 0
			end
			return pve.queueSquad(burrowID, { units = { { unit = unitName, count = count or 1 } } })
		end

		local offWave = config.waveRules.offWave or {}
		local surface = getBurrowSurface(burrowID)
		local squadCounter = queueRandomSquad(burrowID, surface, offWave.air)
		if offWave.healers then
			squadCounter = squadCounter + queueHealers(burrowID, surface)
		end
		return squadCounter + queueCommander(burrowID, 0.5)
	end

	local minionsOfDef = {} ---@type table<UnitDefID, string[]?>
	for name, minions in pairs(config.minions) do
		local def = UnitDefNames[name] ---@type UnitDef?
		if def then
			minionsOfDef[def.id] = minions
		end
	end
	local minionCallers = table.sortedKeys(minionsOfDef) -- unitDefIDs

	function pve.queueMinions(unitID, unitDefID)
		local minions = minionsOfDef[unitDefID]
		if minions then
			pve.SpawnRandomOffWaveSquad(unitID, minions[mRandom(1, #minions)], MINION_COUNT)
		end
	end

	function pve.SpawnMinions()
		for i = 1, #minionCallers do
			local unitDefID = minionCallers[i]
			if GetTeamUnitDefCount(pveTeamID, unitDefID) > 0 and mRandom() < MINION_CHANCE * config.spawnChance then
				local callers = GetTeamUnitsByDefs(pveTeamID, unitDefID)
				if callers and callers[1] then
					pve.queueMinions(callers[mRandom(1, #callers)] --[[@as UnitID]], unitDefID)
				end
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Creation
	--------------------------------------------------------------------------------

	function pve.getBurrowSpawnLoc(burrowID, unitDefID)
		local bx, by, bz = GetUnitPosition(burrowID)
		if not bx then
			return nil
		end

		local x, z
		local tries = 0
		local s = config.spawnSquare
		repeat
			x = mRandom(bx - s, bx + s)
			z = mRandom(bz - s, bz + s)
			s = s + config.spawnSquareIncrement
			tries = tries + 1
			if x >= MAPSIZEX then
				x = MAPSIZEX - mRandom(1, 40)
			elseif x <= 0 then
				x = mRandom(1, 40)
			end
			if z >= MAPSIZEZ then
				z = MAPSIZEZ - mRandom(1, 40)
			elseif z <= 0 then
				z = mRandom(1, 40)
			end
		until (TestBuildOrder(unitDefID, x, by, z, 1) == 2 and not GetGroundBlocked(x, z)) or tries > MAX_TRIES

		return x, GetGroundHeight(x, z), z
	end

	local function spawnNextUnit(entry)
		local unitDefID = entry.units[entry.next]
		entry.next = entry.next + 1
		pve.spawnPending = pve.spawnPending - 1
		if not pve.hasFreeSlot(unitDefID) then -- before the costly search for a place
			return
		end

		local x, y, z = pve.getBurrowSpawnLoc(entry.burrow, probeUnit or unitDefID)
		---@cast y number
		---@cast z number
		local unitID = x and pve.createUnit(unitDefID, x, y, z)
		if unitID then
			if not entry.squadID then
				entry.squadID = pve.createSquad({ units = {}, role = entry.role, isFilling = true })
			end
			pve.addToSquad(entry.squadID, unitID)
			pve.setPveXP(unitID)
		end
	end

	function pve.clearSpawnQueue()
		local entry = spawnQueue[pve.spawnQueueIndex]
		if entry and entry.squadID then
			pve.finishSquad(entry.squadID)
		end
		for i = #spawnQueue, 1, -1 do
			spawnQueue[i] = nil
		end
		pve.spawnQueueIndex = 1
		pve.spawnPending = 0
		pve.waveSpawnsPerFrame = spawnBudget.perFrame
	end

	function pve.SpawnFromQueue()
		-- Kept until the queue is empty: going by a shrinking queue, the last ones would wait longer than maxDelay.
		pve.waveSpawnsPerFrame = mathMax(pve.waveSpawnsPerFrame, mathCeil(pve.spawnPending / spawnBudget.maxDelay))
		local spawns = 0 -- also the ones that a limit refuses
		while spawns < pve.waveSpawnsPerFrame and spawnQueue[pve.spawnQueueIndex] and not pve.gameOver do
			local entry = spawnQueue[pve.spawnQueueIndex]
			if pve.isPveUnit(entry.burrow) or pve.bossIDs[entry.burrow] then -- a boss also when it was given away
				spawnNextUnit(entry)
				spawns = spawns + 1
			else -- the rest of the squad does not come
				pve.spawnPending = pve.spawnPending - (#entry.units - entry.next + 1)
				entry.next = #entry.units + 1
			end

			if entry.next > #entry.units then
				if entry.squadID then
					pve.finishSquad(entry.squadID)
				end
				pve.spawnQueueIndex = pve.spawnQueueIndex + 1
				if not spawnQueue[pve.spawnQueueIndex] then
					pve.clearSpawnQueue()
				end
			end
		end
	end
end

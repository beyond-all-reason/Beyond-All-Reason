-- burrows.lua -----------------------------------------------------------------
-- Everything that is placed on the map: the box where burrows can spawn, the searches for a place, burrows and turrets.

local PositionChecks = require("luarules/gadgets/include/position_checks")
local PveFormulas = require("luarules/pve/formulas")
local StartboxLib = require("luarules/gadgets/include/startbox_utilities")

---@param pve PveContext
return function(pve)
	local GetTeamUnitDefCount = Spring.GetTeamUnitDefCount
	local SetUnitBlocking = Spring.SetUnitBlocking
	local GetFootprintSize = BAR.Utilities.GetFootprintSize

	local mRandom = math.random
	local mathCeil = math.ceil
	local mathFloor = math.floor
	local mathMax = math.max
	local mathMin = math.min

	local MAPSIZEX, MAPSIZEZ = Game.mapSizeX, Game.mapSizeZ ---@type integer, integer
	local HEIGHT_TOLERANCE = 30 -- elmos around a burrow or turret
	local SPAWN_BOX_GROWTH = 0.01 -- of the map, to each side, for each point of tech anger
	local MIN_SPAWN_BOX = 512 -- elmos, after the grace period
	local SPAWN_RETRY_TIME = 20 -- seconds of the grace period left for each failed try before the start box is widened
	local NO_SCUM_SHARE = 0.9 -- of the grace period, in which burrows keep off the scum so that they spread out
	local MAX_TEAMS_FOR_TURRETS = 8
	local META = { "meta" }

	local config = pve.config
	local mode = pve.mode
	local pveTeamID, pveAllyTeamID = pve.pveTeamID, pve.pveAllyTeamID
	local rules = config.burrowRules
	local burrows, bossIDs, searches = pve.burrows, pve.bossIDs, pve.searches
	local positionTests = pve.budgets.positionTests
	local noFogOfWar = Spring.GetModOptions().disable_fogofwar

	--------------------------------------------------------------------------------
	-- Spawn box
	--------------------------------------------------------------------------------

	local startBox = { minX = 0, minZ = 0, maxX = MAPSIZEX, maxZ = MAPSIZEZ } -- around a polygon, and widened when small
	local realStartBoxSize = math.huge ---@type number the shorter side, not widened
	local spawnBox = table.copy(startBox)
	local spawnAreaMultiplier = 2 -- the start box counts as at least this many burrows wide

	local function adjustSide(sideMin, sideMax, mapSize, minSize)
		local missing = minSize - (sideMax - sideMin)
		if missing <= 0 then
			return sideMin, sideMax
		end
		local added = mathCeil(missing / 2)
		return mathMax(sideMin - added, 0), mathMin(sideMax + added, mapSize)
	end

	local function readStartBox()
		local minX, minZ, maxX, maxZ = StartboxLib.GetBounds(pveAllyTeamID)
		if not (minX and minZ and maxX and maxZ) then
			return
		end
		realStartBoxSize = mathMin(maxX - minX, maxZ - minZ)
		local minSize = config.burrowSize * 1.5 * spawnAreaMultiplier
		startBox.minX, startBox.maxX = adjustSide(minX, maxX, MAPSIZEX, minSize)
		startBox.minZ, startBox.maxZ = adjustSide(minZ, maxZ, MAPSIZEZ, minSize)
	end

	-- While the files load the box is still the one of the start script. game_startbox_config.lua makes it the whole map
	-- unless players choose their places in game: burrows then avoid the players, but stay inside the box read here.
	readStartBox()

	function pve.SetInitialSpawnBox()
		if config.burrowSpawnType == "avoid" then
			return
		end
		table.mergeInPlace(spawnBox, startBox)
		if not StartboxLib.HasStartbox(pveAllyTeamID) then
			config.burrowSpawnType = "avoid"
			Spring.Log(
				"PvE Spawner Defense",
				LOG.INFO,
				"No start box for the PvE team, burrow placement set to 'Avoid Players'"
			)
		end
	end

	local function growSide(sideMin, sideMax, mapSize, anger)
		local growth = mapSize * SPAWN_BOX_GROWTH * anger
		sideMin, sideMax = mathMax(sideMin - growth, 0), mathMin(sideMax + growth, mapSize)
		if sideMax - sideMin < MIN_SPAWN_BOX then
			sideMin = mathMax(0, mathFloor((sideMin + sideMax) / 2) - MIN_SPAWN_BOX / 2)
			sideMax = sideMin + MIN_SPAWN_BOX
		end
		return sideMin, sideMax
	end

	function pve.updateSpawnBox()
		local lead = rules.spawnBoxLead[config.burrowSpawnType]
		if lead then
			local anger = pve.techAnger + lead
			spawnBox.minX, spawnBox.maxX = growSide(startBox.minX, startBox.maxX, MAPSIZEX, anger)
			spawnBox.minZ, spawnBox.maxZ = growSide(startBox.minZ, startBox.maxZ, MAPSIZEZ, anger)
		end
	end

	--------------------------------------------------------------------------------
	-- Position searches: one after another, each step by step until a place is found
	--------------------------------------------------------------------------------

	local search ---@type PvePositionSearch? the first one of searches, once it has started
	local step ---@type PvePlacementStep
	local stepIndex = 0
	local spread = 0 ---@type number
	local inset = 0 ---@type number from the edge of the start box
	local minX, maxX, minZ, maxZ = 0, 0, 0, 0 ---@type number, number, number, number
	local hideFromLos, hideFromAir, hideFromRadar = false, false, false

	local function pickPosition()
		if step.area == "startbox" then
			return StartboxLib.GetRandomPos(pveAllyTeamID, inset)
		end
		return mRandom(minX, maxX), mRandom(minZ, maxZ)
	end

	local function isOwnLosRight(x, y, z)
		return noFogOfWar -- VisibilityCheck looks for units then, as it does for hideFrom
			or PositionChecks.VisibilityCheck(x, y, z, spread, pveAllyTeamID, true, false, false) ~= step.ownLos
	end

	local function isGoodPosition(x, y, z) -- the cheap tests that reject the most first
		return (step.area ~= "scum" or GG.IsPosInRaptorScum(x, y, z))
			and (step.ownLos == nil or isOwnLosRight(x, y, z))
			and (not step.edgeRadius or PositionChecks.MapEdgeCheck(x, y, z, step.edgeRadius))
			and PositionChecks.FlatAreaCheck(x, y, z, step.flatRadius or spread, HEIGHT_TOLERANCE, true)
			and PositionChecks.OccupancyCheck(x, y, z, step.freeRadius or spread)
			and (
				not step.hideFrom
				or PositionChecks.VisibilityCheckEnemy(
					x,
					y,
					z,
					step.hideRadius or spread,
					pveAllyTeamID,
					hideFromLos,
					hideFromAir,
					hideFromRadar
				)
			)
	end

	local tries = { tries = 0, maxTries = 0, pick = pickPosition, isGood = isGoodPosition } -- of the step

	---@param current PvePositionSearch
	local function startStep(current, index)
		stepIndex = index
		step = current.steps[index] --[[@as PvePlacementStep]]
		spread = current.spread
		tries.tries, tries.maxTries = 0, step.tries
		if step.area == "startbox" then
			local size = mathMin(startBox.maxX - startBox.minX, startBox.maxZ - startBox.minZ)
			spread = mathMin(spread, size * 0.5)
			-- places are taken from the real box: one too narrow for the inset keeps half of its width for them
			inset = realStartBoxSize < spread * 2 and realStartBoxSize * 0.25 or spread
		elseif step.area == "spawnbox" then
			local x1, x2 = spawnBox.minX + spread, spawnBox.maxX - spread
			local z1, z2 = spawnBox.minZ + spread, spawnBox.maxZ - spread
			minX, maxX = mathMin(x1, x2), mathMax(x1, x2) -- turned around in a box that is too small
			minZ, maxZ = mathMin(z1, z2), mathMax(z1, z2)
		else
			minX, maxX = spread, MAPSIZEX - spread
			minZ, maxZ = spread, MAPSIZEZ - spread
			if current.avoidScum or minX >= maxX or minZ >= maxZ then
				tries.maxTries = 0
			end
		end
		local hideFrom = step.hideFrom
		if hideFrom then
			hideFromLos = table.contains(hideFrom, "los")
			hideFromAir = table.contains(hideFrom, "air")
			hideFromRadar = table.contains(hideFrom, "radar")
		end
	end

	local function isOnSurface(surface, y)
		return not (surface == "land" and y <= 0 or surface == "sea" and y > 0)
	end

	local function isAtShore(x, y, z)
		local surface = PositionChecks.LandOrSeaCheck(x, y, z, config.burrowSize)
		return surface == "mixed" or surface == "death"
	end

	local function finishSearch(x, y, z)
		local finished = table.remove(searches, 1)
		search = nil
		if
			x
			and not (finished.avoidShore and isAtShore(x, y, z))
			and not (finished.avoidScum and GG.IsPosInRaptorScum(x, y, z))
		then
			finished.place(x, y, z)
		elseif finished.fail then
			finished.fail()
		end
	end

	function pve.startSearch(newSearch)
		searches[#searches + 1] = newSearch
	end

	function pve.searchPositions()
		local testsLeft = positionTests
		while testsLeft > 0 and searches[1] do
			local current = searches[1] --[[@as PvePositionSearch]]
			if search ~= current then
				search = current
				startStep(current, 1)
			end
			local triesBefore = tries.tries
			local x, y, z = PositionChecks.continueSearch(tries, testsLeft)
			testsLeft = testsLeft - (tries.tries - triesBefore)
			if x and isOnSurface(current.surface, y) then
				finishSearch(x, y, z)
				return -- one placement per frame
			elseif x or tries.tries >= tries.maxTries then -- a place on the wrong surface ends its step too
				if current.steps[stepIndex + 1] then
					startStep(current, stepIndex + 1)
				else
					finishSearch()
				end
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Burrows
	--------------------------------------------------------------------------------

	local burrowNames = config.burrowOrder or table.sortedKeys(config.burrowUnitsList)

	local timeOfLastSpawn = -999999 ---@type number second
	local isSpawningBurrow = false -- its place is still searched for
	local firstSpawn = true
	local isNewGame = pve.frame == 0 -- else the gadget was reloaded
	local failingSince ---@type number? second of the first search without a place
	local usesWholeMap = false
	local fullySpawned = false -- once two burrows stood at the same time
	local spawnRetries = 0

	local function SetupBurrow(unitID)
		burrows[unitID] = true
		SetUnitBlocking(unitID, false, false)
		pve.setPveXP(unitID)
	end

	local function publishBurrowCount()
		if pve.gameOver then
			return -- the interface goes on showing how many there were
		end
		local count = 0
		for burrowID in pairs(burrows) do
			if not bossIDs[burrowID] then
				count = count + 1
			end
		end
		pve.setRulesParam("burrowCount", count)
	end

	-- For a start box without any flat free ground, where no burrow, wave or boss would ever come.
	local function useWholeMap()
		usesWholeMap = true
		config.burrowSpawnType = "avoid"
		table.mergeInPlace(spawnBox, { minX = 0, minZ = 0, maxX = MAPSIZEX, maxZ = MAPSIZEZ })
		local message =
			"No place in the start box of the PvE team, burrow placement set to 'Avoid Players' on the whole map"
		Spring.Log("PvE Spawner Defense", LOG.INFO, message)
	end

	-- Until two burrows stand at the same time, searches widen a start box that can be too small for them.
	local function onBurrowSearched(foundLocation)
		isSpawningBurrow = false
		publishBurrowCount()

		if not fullySpawned then
			local burrowCount = table.count(burrows)
			local maxSpawnRetries = mathFloor((config.gracePeriodInitial - pve.gameSeconds) / SPAWN_RETRY_TIME)
			if burrowCount > 1 then
				fullySpawned = true
			elseif spawnRetries >= maxSpawnRetries or firstSpawn then
				spawnAreaMultiplier = spawnAreaMultiplier + 1
				readStartBox()
				pve.SetInitialSpawnBox()
				spawnRetries = 0
			else
				spawnRetries = spawnRetries + 1
			end
		end

		if foundLocation then
			if firstSpawn and isNewGame then -- a boss that came before it has set another time
				pve.timeOfLastWave = config.gracePeriodInitial + 10 - config.spawnRate
			end
			firstSpawn = false
		elseif firstSpawn and not usesWholeMap and not next(burrows) then -- after a reload some can stand already
			failingSince = failingSince or pve.gameSeconds
			if pve.gameSeconds - failingSince >= rules.wholeMapDelay then
				useWholeMap()
			end
		end
	end

	local function placeBurrow(x, y, z)
		local anger = mathMax(1, pve.techAnger)
		for _, name in ipairs(burrowNames) do
			local row = config.burrowUnitsList[name]
			if row.minAnger < anger and row.maxAnger > anger and mRandom() <= (row.chance or config.spawnChance) then
				local burrowID = pve.createUnit(UnitDefNames[name].id, x, y, z, nil, true)
				if burrowID then
					SetupBurrow(burrowID)
					pve.sendEvent("burrowSpawn")
					if mode.onBurrowSpawned then
						mode.onBurrowSpawned(burrowID, x, y, z)
					end
					break
				end
			end
		end
		onBurrowSearched(true)
	end

	function pve.SpawnBurrow()
		isSpawningBurrow = true
		pve.startSearch({
			steps = config.placement[config.burrowSpawnType],
			spread = config.burrowSize * 1.5,
			avoidScum = rules.neverOnScum[config.burrowSpawnType]
				or pve.gameSeconds < config.gracePeriodInitial * NO_SCUM_SHARE,
			avoidShore = rules.avoidsShores,
			place = placeBurrow,
			fail = onBurrowSearched,
		})
	end

	function pve.updateBurrows()
		if isSpawningBurrow then
			return
		end
		local burrowCount = table.count(burrows)
		local isTimeForOne = config.burrowSpawnRate < pve.gameSeconds - timeOfLastSpawn
		if burrowCount < pve.minBurrows or (isTimeForOne and burrowCount < pve.maxBurrows) then
			if config.burrowSpawnType == "initialbox" and pve.gameSeconds > config.gracePeriodInitial then
				config.burrowSpawnType = "initialbox_post"
			end
			pve.SpawnBurrow()
			timeOfLastSpawn = pve.gameSeconds
		elseif isTimeForOne then
			timeOfLastSpawn = pve.gameSeconds
		end
	end

	function pve.onBurrowDestroyed()
		if mRandom() <= config.spawnChance then
			pve.turretWaveRequested = true
		end
	end

	function pve.takeBurrowBack(unitID)
		burrows[unitID] = true
		publishBurrowCount()
	end

	function pve.forgetBurrow(unitID)
		burrows[unitID] = nil
		publishBurrowCount()
		local spawnQueue = pve.spawnQueue
		for i = pve.spawnQueueIndex, #spawnQueue do
			if spawnQueue[i].burrow == unitID then
				spawnQueue[i].burrow = nil -- the rest of its squad does not come: another unit can get its ID
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Turrets
	--------------------------------------------------------------------------------

	local turretTypes = {}
	for _, name in ipairs(table.sortedKeys(config.turrets)) do
		local def = UnitDefNames[name] ---@type table?
		if def then
			local width, depth = GetFootprintSize(def)
			turretTypes[#turretTypes + 1] = {
				settings = config.turrets[name],
				unitDefID = def.id,
				spread = (width + depth) / 2 + 32, -- about 96
				isFactory = def.isFactory,
				isBuilder = def.isStaticBuilder,
			}
		end
	end
	local turretsPending = 0 -- their places are still searched for

	local function spawnCreepStructure(turretType, x, y, z)
		local unitID = pve.createUnit(turretType.unitDefID, x, y, z)
		if unitID then
			SetUnitBlocking(unitID, false, false)
			pve.setPveXP(unitID)
			if turretType.isFactory then -- for what it builds
				local goalX, goalZ = x + mRandom(-256, 256), z + mRandom(-256, 256)
				pve.giveOrder(unitID, CMD.FIGHT, goalX, y, goalZ, nil, META)
			elseif turretType.isBuilder then -- only with tweakdefs, our own turrets cannot build
				local goalX, goalZ = x + mRandom(-128, 128), z + mRandom(-128, 128)
				pve.giveOrder(unitID, CMD.PATROL, goalX, y, goalZ, nil, META)
			end
		end
	end

	function pve.spawnCreepStructuresWave()
		if turretsPending > 0 then
			pve.turretWaveRequested = true -- it waits, or slow searches would pile up in front of the burrows
			return
		end
		pve.turretWaveRequested = false

		local anger = pve.waveParameters.waveTechAnger
		local share, teams = config.perPlayerMultiplier, mathMin(pve.limitTeamCount, MAX_TEAMS_FOR_TURRETS)
		local chance = config.spawnChance * mathMin(pve.gameSeconds / config.gracePeriodInitial, 1)
		for _, turretType in ipairs(turretTypes) do
			local settings = turretType.settings
			if settings.minAnger <= anger and settings.maxAnger >= anger then
				local unitDefID = turretType.unitDefID
				local numOfTurrets = PveFormulas.scaleByPlayers(settings.spawnedPerWave, share, teams)
				local maxExisting = PveFormulas.scaleByPlayers(settings.maxExisting, share, teams)
				local maxAllowedToSpawn =
					PveFormulas.allowedTurrets(maxExisting, settings.minAnger, settings.maxAnger, anger)

				local function place(x, y, z)
					turretsPending = turretsPending - 1
					if GetTeamUnitDefCount(pveTeamID, unitDefID) <= maxAllowedToSpawn then -- the others of the wave count too
						spawnCreepStructure(turretType, x, y, z)
					end
				end
				local function fail()
					turretsPending = turretsPending - 1
				end

				local hasRoom = GetTeamUnitDefCount(pveTeamID, unitDefID) <= maxAllowedToSpawn
					and not GG.UnitTypeLimits.IsAtLimit(pveTeamID, unitDefID)
				for i = 1, mathCeil(numOfTurrets) do
					if mRandom() < chance and hasRoom and (i <= numOfTurrets or mRandom() <= numOfTurrets % 1) then
						turretsPending = turretsPending + 1
						pve.startSearch({
							steps = config.placement.turret,
							spread = turretType.spread,
							surface = settings.surfaceType,
							place = place,
							fail = fail,
						})
					end
				end
			end
		end
	end
end

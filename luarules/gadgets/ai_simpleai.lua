local enabled = false
local SimpleAITeamIDs = {}
local SimpleAITeamIDsCount = 0
local SimpleFactoriesCount = {}
local SimpleFactories = {}
local SimpleT1Mexes = {}
local SimpleFactoryDelay = {}
local isDefenderAI = {}
local isConstructorAI = {}
local teams = Spring.GetTeamList()
for i = 1, #teams do
	local teamID = teams[i]
	local luaAI = Spring.GetTeamLuaAI(teamID)
	if
		luaAI
		and luaAI ~= ""
		and (
			string.sub(luaAI, 1, 8) == "SimpleAI"
			or string.sub(luaAI, 1, 15) == "SimpleCheaterAI"
			or string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
			or string.sub(luaAI, 1, 19) == "SimpleConstructorAI"
		)
	then
		enabled = true
		SimpleAITeamIDsCount = SimpleAITeamIDsCount + 1
		SimpleAITeamIDs[SimpleAITeamIDsCount] = teamID
		SimpleFactoriesCount[teamID] = 0
		SimpleFactories[teamID] = {}
		SimpleT1Mexes[teamID] = 0
		SimpleFactoryDelay[teamID] = 0
		isDefenderAI[teamID] = string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
		isConstructorAI[teamID] = string.sub(luaAI, 1, 19) == "SimpleConstructorAI"
	end
end
teams = nil

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "SimpleAI",
		desc = "123",
		author = "Damgam",
		date = "2020",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = enabled,
	}
end

if not enabled then
	return
end

-- Each team's turn lasts this many frames, in which every one of its units is visited once.
local SLOT_FRAMES = 15

-- A builder looks for a building position in circles that grow by a ring width, a few rings per visit.
local SEARCH_RINGS = 20
local SEARCH_RING_WIDTH = 300
local SEARCH_RINGS_PER_VISIT = 5

local wind = Game.windMax
local mapsizeX = Game.mapSizeX
local mapsizeZ = Game.mapSizeZ
local random = math.random
local min = math.min
local CMD_MOVE = CMD.MOVE
local CMD_RECLAIM = CMD.RECLAIM
local CMD_REPAIR = CMD.REPAIR
local CMD_FIGHT = CMD.FIGHT
local CMD_FIRE_STATE = CMD.FIRE_STATE
local CMD_MOVE_STATE = CMD.MOVE_STATE
local CMD_MANUALFIRE = CMD.MANUALFIRE
local CMD_ATTACK = CMD.ATTACK
local CMD_DGUN = CMD.DGUN
local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK
local OPT_SHIFT = CMD.OPT_SHIFT
local OPT_SHIFT_ALT_CTRL = CMD.OPT_SHIFT + CMD.OPT_ALT + CMD.OPT_CTRL
local math_ceil = math.ceil
local math_sqrt = math.sqrt
local math_huge = math.huge
local mapdiagonal = math_ceil(math_sqrt(mapsizeX * mapsizeX + mapsizeZ * mapsizeZ))
local mapcenterX = mapsizeX / 2
local mapcenterZ = mapsizeZ / 2

local MakeHashedPosTable = require("luarules/gadgets/include/hashpostable")
local HashPosTable = MakeHashedPosTable()

local positionCheckLibrary = require("luarules/gadgets/include/position_checks")
local unitRestrictions = require("common/configs/unit_restrictions_config")

local workQueue = require("luarules/gadgets/include/work_queue")
local newSweep, sweep = workQueue.newSweep, workQueue.sweep

-- manually appoint units to avoid making
-- (note that transports, stockpilers and objects/walls are auto skipped)
local BadUnitsList = {}
if Game.gameShortName == "BYAR" then
	BadUnitsList = {
		-- some depth charge launchers
		"armdl",
		"cordl",
		"legctl",
	}
end

local function RandomChoice(self)
	-- lazy initialization
	if self.array == nil then
		local array = {}
		for k, v in pairs(self) do
			if k ~= "RandomChoice" then
				array[#array + 1] = k
			end
		end
		self.array = array
		self.arraycount = #array
	end
	return self.array[random(1, self.arraycount)]
end

-- Notes:
-- These tables have unitDefID keys, and values of just numbers as weights
-- We are overloading the key "RandomChoice" with a function that lazily initializes an array to randomly choose from
-- Usage: Call SimpleCommanderDefs:RandomChoice() at any time to get a random unitDefID key from the table
-- TODO: make the randomChoice a weighted random choice instead of uniform!
-- SimpleCommanderDefs:RandomChoice()
-- SimpleCommanderDefs.RandomChoice(SimpleCommanderDefs)

local SimpleManualFireDefs = {}
local SimpleCommanderDefs = { RandomChoice = RandomChoice } ---@type table
local SimpleFactoriesDefs = { RandomChoice = RandomChoice } ---@type table
local SimpleConstructorDefs = { RandomChoice = RandomChoice } ---@type table
local SimpleExtractorDefs = { RandomChoice = RandomChoice } ---@type table
local SimpleGeneratorDefs = { RandomChoice = RandomChoice }
local SimpleConverterDefs = { RandomChoice = RandomChoice }
local SimpleTurretDefs = { RandomChoice = RandomChoice }
local SimpleUndefinedBuildingDefs = { RandomChoice = RandomChoice }
local SimpleUndefinedUnitDefs = { RandomChoice = RandomChoice }

local BuildOptions = {} ---@type table<integer, table?> {unitDefHasBuildOptions = {1= buildOpt0, RandomChoice = RandomChoice}}

local isBuilding = {}
local isCommander = {}
local actingDefs = {} -- defs that get orders; the other units are skipped
local isWaterMap = unitRestrictions.shouldShowWaterUnits()
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isBuilding then
		isBuilding[unitDefID] = { unitDef.xsize, unitDef.zsize }
	end
	if unitDef.customParams.iscommander then
		isCommander[unitDefID] = { unitDef.xsize, unitDef.zsize }
	end

	local skip = false
	for a = 1, #BadUnitsList do
		if BadUnitsList[a] == unitDef.name then
			skip = true
			break
		end
	end

	-- minelayers
	if unitDef.customParams.minesweeper then
		skip = true
	end
	-- transports
	if unitDef.transportCapacity > 0 then
		skip = true
	end
	-- objects/walls
	if unitDef.modCategories.object or unitDef.customParams.objectify then
		skip = true
	end

	-- never placeable: geothermals (buildings only go next to own ones, not on vents) and water buildings on a dry map
	if unitDef.needGeo or (not isWaterMap and unitDef.isImmobile and unitRestrictions.isWaterUnit[unitDefID]) then
		skip = true
	end

	if not skip then
		if #unitDef.weapons > 0 then
			for i = 1, #unitDef.weapons do
				local wDef = WeaponDefs[unitDef.weapons[i].weaponDef]

				---@diagnostic disable
				if wDef.manualFire then
					if SimpleManualFireDefs[unitDefID] then
						SimpleManualFireDefs[unitDefID] = {
							math.max(wDef.range, SimpleManualFireDefs[unitDefID][1]),
							math.min(wDef.reload, SimpleManualFireDefs[unitDefID][2]),
							SimpleManualFireDefs[unitDefID][3] or unitDef.canManualFire,
							SimpleManualFireDefs[unitDefID][4] or wDef.stockpile,
						}
					elseif wDef.range and wDef.range > 0 then
						SimpleManualFireDefs[unitDefID] = {
							wDef.range,
							wDef.reload,
							unitDef.canManualFire,
							wDef.stockpile,
						}
					else
						skip = true
						break
					end
				end
				---@diagnostic enable
			end
		end
	end

	if not skip then
		if unitDef.customParams.iscommander then
			SimpleCommanderDefs[unitDefID] = 1
		elseif unitDef.isFactory and #unitDef.buildOptions > 0 then
			SimpleFactoriesDefs[unitDefID] = 1
		elseif unitDef.canMove and unitDef.isBuilder and #unitDef.buildOptions > 0 then
			SimpleConstructorDefs[unitDefID] = 1
		elseif unitDef.extractsMetal > 0 or unitDef.customParams.metal_extractor then
			SimpleExtractorDefs[unitDefID] = 1
		elseif
			unitDef.isImmobile
			and (
				(unitDef.energyMake > 19 and (not unitDef.energyUpkeep or unitDef.energyUpkeep < 10))
				or (unitDef.windGenerator > 0 and wind > 10)
				or unitDef.tidalGenerator > 0
				or unitDef.customParams.solar
			)
		then
			SimpleGeneratorDefs[unitDefID] = 1
		elseif unitDef.customParams.energyconv_capacity and unitDef.customParams.energyconv_efficiency then
			SimpleConverterDefs[unitDefID] = 1
		elseif unitDef.isBuilding and #unitDef.weapons > 0 then
			SimpleTurretDefs[unitDefID] = 1
		elseif unitDef.isImmobile then
			SimpleUndefinedBuildingDefs[unitDefID] = 1
		else
			SimpleUndefinedUnitDefs[unitDefID] = 1
		end
		if #unitDef.buildOptions > 0 then
			BuildOptions[unitDefID] = { RandomChoice = RandomChoice }
			for i = 1, #unitDef.buildOptions do
				BuildOptions[unitDefID][unitDef.buildOptions[i]] = 1
			end
		end
	end

	if
		SimpleManualFireDefs[unitDefID]
		or SimpleCommanderDefs[unitDefID]
		or SimpleFactoriesDefs[unitDefID]
		or SimpleConstructorDefs[unitDefID]
		or SimpleUndefinedUnitDefs[unitDefID]
	then
		actingDefs[unitDefID] = true
	end
end

local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
local spGetGroundHeight = Spring.GetGroundHeight
local spGetGroundInfo = Spring.GetGroundInfo
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetTeamResources = Spring.GetTeamResources
local spTestBuildOrder = Spring.TestBuildOrder
local spGetFullBuildQueue = Spring.GetFullBuildQueue
local spGetTeamUnits = Spring.GetTeamUnits
local spGetAllUnits = Spring.GetAllUnits
local spSetTeamResource = Spring.SetTeamResource
local spGetUnitStockpile = Spring.GetUnitStockpile

-- The team whose slot it is and its units at the start of the slot, some of which may be gone by now.
local slotTeamID ---@type integer
local slotUnits = {} ---@type table<integer, integer>
local slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
local slotAllUnits ---@type table<integer, integer>? every unit on the map, fetched when the slot first needs it
local slotAttacksFar = false

local searchRing = {} -- builderID -> ring to continue at after a failed search

local orderParams = { 0, 0, 0, 0 }
local function GiveOrderAt(unitID, cmdID, x, y, z, param4, options)
	orderParams[1], orderParams[2], orderParams[3], orderParams[4] = x, y, z, param4
	spGiveOrderToUnit(unitID, cmdID, orderParams, options)
end

local function MoveToOwnBuilding(unitID, tries, options)
	for _ = 1, tries do
		local targetUnit = slotUnits[random(1, #slotUnits)]
		local targetDefID = spGetUnitDefID(targetUnit)
		if targetDefID and isBuilding[targetDefID] and spGetUnitTeam(targetUnit) == slotTeamID then
			local x, y, z = spGetUnitPosition(targetUnit)
			GiveOrderAt(unitID, CMD_MOVE, x + random(-100, 100), y, z + random(-100, 100), nil, options)
			return true
		end
	end
	return false
end

local function FightTowards(unitID, targetUnit)
	local x, y, z = spGetUnitPosition(targetUnit)
	GiveOrderAt(unitID, CMD_FIGHT, x + random(-100, 100), y, z + random(-100, 100), nil, OPT_SHIFT_ALT_CTRL)
end

local function GetHealthPercentage(unitID)
	local health, maxHealth = spGetUnitHealth(unitID)
	return health / maxHealth * 100
end

local function SimpleGetClosestMexSpot(x, z)
	--tracy.ZoneBeginN("SimpleAI:SimpleGetClosestMexSpot")
	local bestSpot
	local bestDist = math_huge
	local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or nil
	if metalSpots then
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local dx, dz = x - spot.x, z - spot.z
			local dist = dx * dx + dz * dz
			if dist < bestDist then
				local units = spGetUnitsInCylinder(spot.x, spot.z, 128)
				if units and #units == 0 then
					bestSpot = spot
					bestDist = dist
				end
			end
		end
	else
		-- optimize for metal maps a bit
		local searchwidth = HashPosTable.resolution / 2 - 32
		for hashposindex = 1, HashPosTable.numPos do
			local tilecenterx, tilecenterz = HashPosTable:GetNthCenter(x, z, hashposindex)
			for attempt = 1, 5 do
				local posx = tilecenterx + random(-searchwidth, searchwidth)
				local posz = tilecenterz + random(-searchwidth, searchwidth)
				local posy = spGetGroundHeight(posx, posz)
				if posy then
					local _, _, hasmetal = spGetGroundInfo(posx, posz)
					if hasmetal and hasmetal > 0.1 then
						local flat = positionCheckLibrary.FlatAreaCheck(posx, posy, posz, 64, 25, true)
						if flat then
							local unoccupied = positionCheckLibrary.OccupancyCheck(posx, posy, posz, 48)
							if unoccupied then
								bestSpot = { x = posx, y = posy, z = posz }
								break
							end
						end
					end
				end
			end
			if bestSpot then
				break
			end
		end
	end
	--tracy.ZoneEnd()
	return bestSpot
end

-- Places the building next to one of the team's own, looking in growing circles around the builder.
-- Returns true when the order was given.
local function SimpleBuildOrder(cUnitID, building)
	--tracy.ZoneBeginN("SimpleAI:SimpleBuildOrder")
	local cunitposx, _, cunitposz = spGetUnitPosition(cUnitID)
	local firstRing = searchRing[cUnitID] or 1
	local lastRing = min(firstRing + SEARCH_RINGS_PER_VISIT - 1, SEARCH_RINGS)
	searchRing[cUnitID] = nil

	for ring = firstRing, lastRing do
		local units = spGetUnitsInCylinder(cunitposx, cunitposz, ring * SEARCH_RING_WIDTH)
		local numUnits = #units
		if numUnits > 1 then
			for _ = 1, min(numUnits, 5 + ring * 2) do
				local buildnear = units[random(1, numUnits)]
				local refDefID = spGetUnitDefID(buildnear)
				local refEntry = refDefID and (isBuilding[refDefID] or isCommander[refDefID])
				if refEntry and spGetUnitTeam(buildnear) == slotTeamID then
					local refx, _, refz = spGetUnitPosition(buildnear)
					local reffootx = refEntry[1] * 8
					local reffootz = refEntry[2] * 8
					local spacing = random(64, 128)
					local testspacing = spacing * 0.75
					local r = random(0, 3)
					local rx = 0
					local rz = 0
					if r == 0 then
						rz = reffootz + spacing
					elseif r == 1 then
						rx = reffootx + spacing
					elseif r == 2 then
						rz = -reffootz - spacing
					else
						rx = -reffootx - spacing
					end

					local bposx = refx + rx
					local bposz = refz + rz
					local bposy = spGetGroundHeight(bposx, bposz)
					if spTestBuildOrder(building, bposx, bposy, bposz, r) == 2 then
						local nearbyunits = spGetUnitsInRectangle(
							bposx - testspacing,
							bposz - testspacing,
							bposx + testspacing,
							bposz + testspacing
						)
						if #nearbyunits == 0 then
							GiveOrderAt(cUnitID, -building, bposx, bposy, bposz, r, OPT_SHIFT)
							--tracy.ZoneEnd()
							return true
						end
					end
				end
			end
		end
	end

	if lastRing < SEARCH_RINGS then
		searchRing[cUnitID] = lastRing + 1
	end
	--tracy.ZoneEnd()
	return false
end

local function SimpleConstructionProjectSelection(unitID, unitDefID, unitTeam, type)
	--tracy.ZoneBeginN("SimpleAI:SimpleConstructionProjectSelection")
	local success = false

	local mcurrent, mstorage, _, _, _ = spGetTeamResources(unitTeam, "metal")
	local ecurrent, estorage, _, _, _ = spGetTeamResources(unitTeam, "energy")
	local unitposx, _, unitposz = spGetUnitPosition(unitID)
	local mexspotpos = SimpleGetClosestMexSpot(unitposx, unitposz)

	local buildOptions = BuildOptions[unitDefID]
	local searched = false -- one build position search per visit
	for b1 = 1, 10 do
		local placement -- project to place next to an own building
		SimpleFactoryDelay[unitTeam] = SimpleFactoryDelay[unitTeam] - 1
		local r = random(0, 20)
		if (mexspotpos and SimpleT1Mexes[unitTeam] < 3) and type == "Commander" then
			local project = SimpleExtractorDefs:RandomChoice()
			if buildOptions and buildOptions[project] then
				GiveOrderAt(unitID, -project, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
				success = true
			end
		elseif ecurrent < estorage * 0.75 or r == 0 then
			local project = SimpleGeneratorDefs:RandomChoice()
			if buildOptions and buildOptions[project] then
				placement = project
			end
		elseif mcurrent < mstorage * 0.30 or r == 1 then
			if (not mexspotpos) and (ecurrent > estorage * 0.85 or r == 1) then
				local project = SimpleConverterDefs:RandomChoice()
				if buildOptions and buildOptions[project] then
					placement = project
				end
			elseif mexspotpos and type ~= "Commander" then
				local project = SimpleExtractorDefs:RandomChoice()
				if buildOptions and buildOptions[project] then
					GiveOrderAt(unitID, -project, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
					success = true
					for xoffset = 100, -100, -200 do
						for zoffset = 100, -100, -200 do
							local projectturret = SimpleTurretDefs:RandomChoice()
							if buildOptions[projectturret] then
								GiveOrderAt(
									unitID,
									-projectturret,
									mexspotpos.x + xoffset,
									mexspotpos.y,
									mexspotpos.z + zoffset,
									random(0, 3),
									OPT_SHIFT
								)
							end
						end
					end
				end
			end
		elseif r == 2 or r == 3 or r == 4 or r == 5 then
			local project = SimpleTurretDefs:RandomChoice()
			if buildOptions and buildOptions[project] then
				placement = project
			end
		elseif
			SimpleFactoriesCount[unitTeam] < 1
			or ((mcurrent > mstorage * 0.75 and ecurrent > estorage * 0.75) and SimpleFactoryDelay[unitTeam] <= 0)
		then
			local project = SimpleFactoriesDefs:RandomChoice()
			if buildOptions and buildOptions[project] and (SimpleFactories[unitTeam][project] or 0) < 1 then
				placement = project
			end
		elseif r == 11 then
			success = MoveToOwnBuilding(unitID, 10, OPT_SHIFT_ALT_CTRL)
		elseif (r == 12 or r == 13) and type ~= "Commander" then
			GiveOrderAt(
				unitID,
				r == 12 and CMD_RECLAIM or CMD_REPAIR,
				mapcenterX + random(-100, 100),
				spGetGroundHeight(mapcenterX, mapcenterZ),
				mapcenterZ + random(-100, 100),
				mapdiagonal,
				0
			)
			success = true
		else
			local r2 = random(0, 1)
			local project = (r2 == 0 and SimpleUndefinedBuildingDefs or SimpleTurretDefs):RandomChoice()
			if buildOptions and buildOptions[project] then
				placement = project
			end
		end
		if placement and not searched then
			searched = true
			success = SimpleBuildOrder(unitID, placement)
			if success and SimpleFactoriesDefs[placement] then
				SimpleFactoryDelay[unitTeam] = 30
			end
		end
		if success then
			break
		end
	end --tracy.ZoneEnd()
end

local function SimpleFactoryProjectSelection(unitID, unitDefID, unitTeam)
	if #spGetFullBuildQueue(unitID) >= 5 then
		return
	end
	local mcurrent, mstorage = spGetTeamResources(unitTeam, "metal")
	local buildOptions = BuildOptions[unitDefID]
	for _ = 1, 10 do
		local r = random(0, 5)
		local wantsConstructor = r == 0 or mcurrent > mstorage * 0.9 or isConstructorAI[unitTeam]
		local project = (wantsConstructor and SimpleConstructorDefs or SimpleUndefinedUnitDefs):RandomChoice()
		if buildOptions[project] then
			local x, y, z = spGetUnitPosition(unitID)
			GiveOrderAt(unitID, -project, x, y, z, 0, 0)
			return
		end
	end
end

local function FireManualWeapon(unitID, manualFire)
	local range, reload, canManualFire, stockpiles = manualFire[1], manualFire[2], manualFire[3], manualFire[4]
	if stockpiles and spGetUnitStockpile(unitID) <= 0 then
		return
	end
	if random(0, math_ceil(reload / (SimpleAITeamIDsCount * 2))) ~= 0 then
		return
	end
	local nearestEnemy = spGetUnitNearestEnemy(unitID, range, true, true, false)
	if nearestEnemy then
		local enemyX, _, enemyZ = spGetUnitPosition(nearestEnemy)
		local cmdID = canManualFire and CMD_MANUALFIRE or CMD_ATTACK
		GiveOrderAt(unitID, cmdID, enemyX, spGetGroundHeight(enemyX, enemyZ), enemyZ, 0)
	end
end

local function DefendCommander(unitID, unitTeam)
	local ecurrent, estorage = spGetTeamResources(unitTeam, "energy")
	local nearestEnemyCloak = spGetUnitNearestEnemy(unitID, 2000, false)
	spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, nearestEnemyCloak and ecurrent > 1000 and 1 or 0, 0)

	local nearestEnemy = spGetUnitNearestEnemy(unitID, 250, true)
	if not nearestEnemy then
		return
	end
	if GetHealthPercentage(unitID) <= 30 then
		MoveToOwnBuilding(unitID, 10, 0)
		return
	end

	if ecurrent < estorage * 0.9 then
		spSetTeamResource(unitTeam, "e", estorage * 0.9)
	end
	spGiveOrderToUnit(unitID, CMD_DGUN, nearestEnemy, 0)
	local x, y, z = spGetUnitPosition(unitID)
	local nearestEnemies = spGetUnitsInCylinder(x, z, 300)
	local nearestEnemyTeam = spGetUnitTeam(nearestEnemy)
	for i = 1, #nearestEnemies do
		local enemy = nearestEnemies[i]
		if enemy ~= nearestEnemy and spGetUnitTeam(enemy) == nearestEnemyTeam then
			spGiveOrderToUnit(unitID, CMD_DGUN, enemy, OPT_SHIFT)
		end
	end
	GiveOrderAt(unitID, CMD_MOVE, x, y, z, nil, OPT_SHIFT)
end

local function DefendConstructor(unitID)
	local nearestEnemy = spGetUnitNearestEnemy(unitID, 500, true)
	if nearestEnemy then
		if GetHealthPercentage(unitID) > 90 then
			spGiveOrderToUnit(unitID, CMD_RECLAIM, nearestEnemy, 0)
		else
			MoveToOwnBuilding(unitID, 100, 0)
		end
	end
end

local function SendArmyUnit(unitID, unitTeam)
	if isDefenderAI[unitTeam] then
		slotAllUnits = slotAllUnits or spGetAllUnits()
		local allyTeamID = spGetUnitAllyTeam(unitID)
		for _ = 1, 10 do
			local targetUnit = slotAllUnits[random(1, #slotAllUnits)]
			if spGetUnitAllyTeam(targetUnit) == allyTeamID then
				FightTowards(unitID, targetUnit)
				return
			end
		end
	else
		local targetUnit = spGetUnitNearestEnemy(unitID, 2000, false)
			or (slotAttacksFar and spGetUnitNearestEnemy(unitID, 999999, false))
		if targetUnit then
			FightTowards(unitID, targetUnit)
		end
	end
end

local function VisitUnit(unitID)
	local unitDefID = spGetUnitDefID(unitID)
	if not (unitDefID and actingDefs[unitDefID]) or spGetUnitTeam(unitID) ~= slotTeamID then
		return
	end
	local isIdle = spGetUnitCommandCount(unitID) == 0

	if SimpleManualFireDefs[unitDefID] then
		FireManualWeapon(unitID, SimpleManualFireDefs[unitDefID])
	end

	if SimpleCommanderDefs[unitDefID] then
		DefendCommander(unitID, slotTeamID)
		if isIdle then
			SimpleConstructionProjectSelection(unitID, unitDefID, slotTeamID, "Commander")
		end
	elseif SimpleConstructorDefs[unitDefID] then
		DefendConstructor(unitID)
		if isIdle then
			SimpleConstructionProjectSelection(unitID, unitDefID, slotTeamID, "Builder")
		end
	elseif isIdle and SimpleFactoriesDefs[unitDefID] then
		SimpleFactoryProjectSelection(unitID, unitDefID, slotTeamID)
	elseif isIdle and SimpleUndefinedUnitDefs[unitDefID] then
		SendArmyUnit(unitID, slotTeamID)
	end
end

local function StartSlot(n)
	local teamID = SimpleAITeamIDs[(n / SLOT_FRAMES) % SimpleAITeamIDsCount + 1]
	local mcurrent, mstorage = spGetTeamResources(teamID, "metal")
	local ecurrent, estorage = spGetTeamResources(teamID, "energy")

	-- resource boost (teamID is always in SimpleAITeamIDs)
	if mcurrent < mstorage * 0.20 then
		spSetTeamResource(teamID, "m", mstorage * 0.25)
	end
	if ecurrent < estorage * 0.20 then
		spSetTeamResource(teamID, "e", estorage * 0.25)
	end

	slotTeamID = teamID
	slotUnits = spGetTeamUnits(teamID)
	slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
	slotAllUnits = nil
	slotAttacksFar = n % 3600 <= SLOT_FRAMES * SimpleAITeamIDsCount
end

-- Builders stop at one factory per type, commanders at three extractors.
local function CountUnit(unitDefID, teamID, change)
	if SimpleFactoriesDefs[unitDefID] then
		SimpleFactoriesCount[teamID] = SimpleFactoriesCount[teamID] + change
		SimpleFactories[teamID][unitDefID] = (SimpleFactories[teamID][unitDefID] or 0) + change
	elseif SimpleExtractorDefs[unitDefID] then
		SimpleT1Mexes[teamID] = SimpleT1Mexes[teamID] + change
	end
end

function gadget:GameOver()
	gadgetHandler:RemoveGadget(self)
end

if gadgetHandler:IsSyncedCode() then
	function gadget:Initialize()
		for i = 1, SimpleAITeamIDsCount do
			local teamID = SimpleAITeamIDs[i]
			local units = spGetTeamUnits(teamID)
			for k = 1, #units do
				if not spGetUnitIsDead(units[k]) then
					CountUnit(spGetUnitDefID(units[k]), teamID, 1)
				end
			end
		end
	end

	function gadget:GameFrame(n)
		if n % SLOT_FRAMES == 0 then
			StartSlot(n)
		end
		sweep(slotSweep, slotUnits, VisitUnit)
	end

	function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
		if SimpleFactories[unitTeam] then
			spGiveOrderToUnit(unitID, CMD_FIRE_STATE, 2, 0)
			spGiveOrderToUnit(unitID, CMD_MOVE_STATE, 2, 0)
		end
	end

	function gadget:UnitFinished(unitID, unitDefID, unitTeam)
		if SimpleFactories[unitTeam] then
			spGiveOrderToUnit(unitID, CMD_FIRE_STATE, 2, 0)
			spGiveOrderToUnit(unitID, CMD_MOVE_STATE, 2, 0)
		end
	end

	function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
		if SimpleFactories[unitTeam] then
			CountUnit(unitDefID, unitTeam, 1)
		end
	end

	function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
		if SimpleFactories[unitTeam] then
			CountUnit(unitDefID, unitTeam, -1)
			searchRing[unitID] = nil
		end
	end
end

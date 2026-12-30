local enabled = false
local SimpleAITeamIDs = {} ---@type integer[]
local SimpleAITeamIDsCount = 0
local SimpleFactoriesCount = {}
local SimpleFactories = {}
local SimpleT1Mexes = {}
local SimpleFactoryDelay = {}
local isDefenderAI = {}
local isConstructorAI = {}
local antiAirCount = {}
local antiAirWanted = {}
local isAdopted = {} ---@type table<integer, true?> teamID -> true for teams that joined during the game
local needsCount = {} ---@type table<integer, true?> teamID -> true for new teams, whose units the next frame counts
local allyTeamOf = {} ---@type table<integer, integer> teamID -> allyTeamID, of every team

local function AddTeam(teamID, isDefender, isConstructor)
	needsCount[teamID] = true
	SimpleAITeamIDsCount = SimpleAITeamIDsCount + 1
	SimpleAITeamIDs[SimpleAITeamIDsCount] = teamID
	SimpleFactoriesCount[teamID] = 0
	SimpleFactories[teamID] = {}
	SimpleT1Mexes[teamID] = 0
	SimpleFactoryDelay[teamID] = 0
	antiAirCount[teamID] = 0
	antiAirWanted[teamID] = 0
	isDefenderAI[teamID] = isDefender
	isConstructorAI[teamID] = isConstructor
end

for _, teamID in ipairs(Spring.GetTeamList() or {}) do
	local luaAI = Spring.GetTeamLuaAI(teamID)
	allyTeamOf[teamID] = Spring.GetTeamAllyTeamID(teamID)
	if luaAI and luaAI ~= "" then
		if
			string.sub(luaAI, 1, 8) == "SimpleAI"
			or string.sub(luaAI, 1, 15) == "SimpleCheaterAI"
			or string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
			or string.sub(luaAI, 1, 19) == "SimpleConstructorAI"
		then
			enabled = true
			local isDefender = string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
			AddTeam(teamID, isDefender, string.sub(luaAI, 1, 19) == "SimpleConstructorAI")
		end
	elseif select(4, Spring.GetTeamInfo(teamID, false)) then
		enabled = true -- an AI that runs on a player's machine, whose team can lose it
	end
end
-- for the dev command
enabled = enabled or BAR.Utilities.Gametype.IsSinglePlayer()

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

if not gadgetHandler:IsSyncedCode() then
	return false
end

-- Each team's turn lasts this many frames, in which every one of its units is visited once.
local SLOT_FRAMES = 15

-- A builder looks for a building position in circles that grow by a ring width, a few rings per visit.
local SEARCH = {
	RINGS = 20,
	RING_WIDTH = 300,
	RINGS_PER_VISIT = 5,
}

-- Projects a team's builders consider after ordering a factory before another one.
local FACTORY_DELAY_TRIES = 30

-- Buildings that store this much are left out, as each raises the level that the resource boost fills up to.
local STORAGE_BUILDING = 1000

local AREA_WORK_RADIUS = 1000
-- An area reclaim or repair order may never end by itself, so it is stopped after this many frames.
local AREA_WORK_FRAMES = 900

-- Water deeper than this parts the builders on land from those on water.
local SHORE_DEPTH = 20

-- A builder that stays within the radius for this long without work cannot reach its place. The engine keeps the order.
local STUCK = {
	FRAMES = 300,
	RADIUS = 64,
}

-- Further metal spots are left to the constructors.
local COMMANDER_MEX_RANGE = 1500

-- An extractor this close to a metal spot occupies it.
local METAL_SPOT_RADIUS = 128

local FACTORY_QUEUE_LIMIT = 5

-- The engine ends a builder's FIGHT order within 64 elmos of its goal.
local NANO_TURRET_GOAL_DISTANCE = 100

-- Energy per second while moving; units with a more expensive cloak stay visible.
local MAX_CLOAK_COST = 40

local BUILDER_SIGHT_RANGE = 500

local COMMANDER_CARE = {
	-- Below its retreat health, in percent, a commander stays out of danger until it reaches the resume health.
	RETREAT_HEALTH = 50,
	CAREFUL_RETREAT_HEALTH = 75,
	RESUME_HEALTH = 85,
	HOME_RANGE = 1500,
	-- The base at the start stands while the team has a building within this range.
	START_BASE_RANGE = 1000,

	DGUN_RANGE = 250,
	DGUN_FOLLOW_UP_RANGE = 300,
	-- The d-gun cannot fire under water, where its order would block the commander's queue.
	DGUN_MIN_HEIGHT = -30,
	-- Its shot passes over targets that are deeper. Large raptors that float count as such, too.
	DGUN_TARGET_MIN_HEIGHT = -20,

	THREAT_RANGE = 1000,
	REFUGE_DRAWS = 30,
	-- Distance that a refuge keeps from the weapon range of the threat.
	REFUGE_MARGIN = 200,
	STEP_AWAY = 500,
	REACT_FRAMES = 150,

	DODGE_FRAMES = 300,
	DODGE_DISTANCE = 120,
	DODGE_MAX_HEIGHT_CHANGE = 60,
}

local ANTI_AIR = {
	-- Aircraft count as seen within this range of a building.
	BASE_SIGHT_RANGE = 1500,
	-- Turrets that a team wants after seeing an aircraft; every loss to one adds another.
	SEEN = 2,
	-- No project adds anti-air turrets from this number on.
	MAX = 8,
	-- The first turrets among the build options that fit the depth are the cheap ones.
	CHOICES = 2,
}

local wind = Game.windMax
local mapsizeX = Game.mapSizeX --[[@as number]]
local mapsizeZ = Game.mapSizeZ --[[@as number]]
local random = math.random
local min = math.min
local max = math.max
local CMD_STOP = CMD.STOP
local CMD_MOVE = CMD.MOVE
local CMD_RECLAIM = CMD.RECLAIM
local CMD_REPAIR = CMD.REPAIR
local CMD_FIGHT = CMD.FIGHT
local CMD_FIRE_STATE = CMD.FIRE_STATE
local CMD_MOVE_STATE = CMD.MOVE_STATE
local CMD_REPEAT = CMD.REPEAT
local CMD_MANUALFIRE = CMD.MANUALFIRE
local CMD_ATTACK = CMD.ATTACK
local CMD_DGUN = CMD.DGUN
local CMD_INSERT = CMD.INSERT
local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK
local OPT_ALT = CMD.OPT_ALT
local OPT_SHIFT = CMD.OPT_SHIFT
local OPT_ALT_CTRL = OPT_ALT + CMD.OPT_CTRL
local OPT_SHIFT_ALT_CTRL = OPT_SHIFT + OPT_ALT_CTRL
local math_abs = math.abs
local math_ceil = math.ceil
local math_clamp = math.clamp
local math_huge = math.huge
local math_sqrt = math.sqrt
local mapcenterX = mapsizeX / 2
local deathmode = Spring.GetModOptions().deathmode

local MakeHashedPosTable = require("luarules/gadgets/include/hashpostable")
local HashPosTable = MakeHashedPosTable()

local positionCheckLibrary = require("luarules/gadgets/include/position_checks")
local unitRestrictions = require("common/configs/unit_restrictions_config")

local workQueue = require("luarules/gadgets/include/work_queue")
local newSweep, sweep = workQueue.newSweep, workQueue.sweep

-- manually appoint units to avoid making
-- (note that transports and objects/walls are auto skipped)
local BadUnitsList = {}
if Game.gameShortName == "BYAR" then
	BadUnitsList = table.toSet({
		-- some depth charge launchers
		"armdl",
		"cordl",
		"legctl",
	})
end

local SimpleManualFireDefs = {}
local SimpleCommanderDefs = {}
local SimpleFactoriesDefs = {}
local SimpleConstructorDefs = {}
local SimpleExtractorDefs = {} -- unitDefID -> extractsMetal
local SimpleGeneratorDefs = {}
local SimpleConverterDefs = {}
local SimpleTurretDefs = {}
local SimpleAntiAirTurretDefs = {} -- also in SimpleTurretDefs
local SimpleUndefinedBuildingDefs = {}
local SimpleUndefinedUnitDefs = {}

local isBuilding = {} ---@type table<integer, table> unitDefID -> footprint
local isCommander = {} ---@type table<integer, table> unitDefID -> footprint
local canFly = {}
local canResurrect = {}
local isNanoTurret = {}
local isSupport = {} -- unarmed army units, which stay with the team's buildings
local isArmyBuilder = {} -- army units that the engine treats as builders, such as spies
local cloaksWhenFinished = {}
local dgunImmune = {}
local maxWeaponRange = {}
local buildDistance = {}
local minGroundHeight = {} -- unitDefID -> lowest ground it can stand on
local maxGroundHeight = {}
local actingDefs = {} -- defs that get orders; the other units are skipped
local blocked = {} -- defs that no team can build this game
local isWaterMap = unitRestrictions.shouldShowWaterUnits()
local isWindDisabled = unitRestrictions.isWindDisabled()
for unitDefID, unitDef in pairs(UnitDefs) do
	maxWeaponRange[unitDefID] = unitDef.maxWeaponRange
	buildDistance[unitDefID] = unitDef.buildDistance
	minGroundHeight[unitDefID] = -unitDef.maxWaterDepth
	maxGroundHeight[unitDefID] = -unitDef.minWaterDepth
	if unitDef.canFly or unitDef.customParams.iscommander or not unitDef.modCategories.notsub then
		dgunImmune[unitDefID] = true
	end
	if unitDef.isBuilding then
		isBuilding[unitDefID] = { unitDef.xsize, unitDef.zsize }
	end
	if unitDef.customParams.iscommander then
		isCommander[unitDefID] = { unitDef.xsize, unitDef.zsize }
	end
	if unitDef.canFly then
		canFly[unitDefID] = true
	end
	if unitDef.canResurrect then
		canResurrect[unitDefID] = true
	end
	if unitDef.customParams.isnanoturret then
		isNanoTurret[unitDefID] = true
	end
	if
		unitDef.canCloak
		and unitDef.canMove
		and not unitDef.customParams.iscommander
		and unitDef.cloakCostMoving <= MAX_CLOAK_COST
	then
		cloaksWhenFinished[unitDefID] = true
	end
	if
		unitDef.customParams.modoption_blocked
		or unitDef.maxThisUnit == 0
		or tonumber(unitDef.customParams.maxthisunit) == 0
		or (isWindDisabled and unitRestrictions.isWind[unitDefID])
	then
		blocked[unitDefID] = true
	end

	local skip = BadUnitsList[unitDef.name] or false

	-- minelayers
	if unitDef.customParams.minesweeper then
		skip = true
	end
	-- transports
	if unitDef.transportCapacity > 0 then
		skip = true
	end
	-- drones follow the orders of their carrier
	if unitDef.customParams.drone then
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

	local armed = false
	if not skip then
		if #unitDef.weapons > 0 then
			for i = 1, #unitDef.weapons do
				local wDef = WeaponDefs[unitDef.weapons[i].weaponDef]

				---@diagnostic disable
				if wDef.interceptor == 0 then
					armed = true
				end
				if wDef.manualFire then
					local blastRadius = wDef.stockpile and wDef.damageAreaOfEffect or 0
					if SimpleManualFireDefs[unitDefID] then
						SimpleManualFireDefs[unitDefID] = {
							math.max(wDef.range, SimpleManualFireDefs[unitDefID][1]),
							math.min(wDef.reload, SimpleManualFireDefs[unitDefID][2]),
							SimpleManualFireDefs[unitDefID][3] or unitDef.canManualFire,
							SimpleManualFireDefs[unitDefID][4] or wDef.stockpile,
							math.max(blastRadius, SimpleManualFireDefs[unitDefID][5]),
							math.max(wDef.energyCost, SimpleManualFireDefs[unitDefID][6]),
						}
					elseif wDef.range and wDef.range > 0 then
						SimpleManualFireDefs[unitDefID] = {
							wDef.range,
							wDef.reload,
							unitDef.canManualFire,
							wDef.stockpile,
							blastRadius,
							wDef.energyCost,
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
			SimpleExtractorDefs[unitDefID] = unitDef.extractsMetal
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
			if unitDef.customParams.unitgroup == "aa" then
				SimpleAntiAirTurretDefs[unitDefID] = 1
			end
		elseif unitDef.isImmobile then
			if unitDef.metalStorage < STORAGE_BUILDING and unitDef.energyStorage < STORAGE_BUILDING then
				SimpleUndefinedBuildingDefs[unitDefID] = 1
			end
		else
			SimpleUndefinedUnitDefs[unitDefID] = 1
			isSupport[unitDefID] = not armed and not unitDef.canFly
			isArmyBuilder[unitDefID] = unitDef.isBuilder
		end
	end

	if
		SimpleManualFireDefs[unitDefID]
		or SimpleCommanderDefs[unitDefID]
		or SimpleFactoriesDefs[unitDefID]
		or SimpleConstructorDefs[unitDefID]
		or SimpleUndefinedUnitDefs[unitDefID]
		or isNanoTurret[unitDefID]
	then
		actingDefs[unitDefID] = true
	end
end

local function OptionsIn(unitDef, defs, leftOut)
	local options = {}
	local buildOptions = unitDef.buildOptions
	for i = 1, #buildOptions do
		local optionDefID = buildOptions[i]
		if defs[optionDefID] and not blocked[optionDefID] and not (leftOut and leftOut[optionDefID]) then
			options[#options + 1] = optionDefID
		end
	end
	return options
end

local BuildOptions = {} ---@type table<integer, table<string, integer[]>> builderDefID -> kind -> unitDefIDs
for unitDefID, unitDef in pairs(UnitDefs) do
	if SimpleCommanderDefs[unitDefID] or SimpleFactoriesDefs[unitDefID] or SimpleConstructorDefs[unitDefID] then
		BuildOptions[unitDefID] = {
			extractors = OptionsIn(unitDef, SimpleExtractorDefs),
			generators = OptionsIn(unitDef, SimpleGeneratorDefs),
			converters = OptionsIn(unitDef, SimpleConverterDefs),
			turrets = OptionsIn(unitDef, SimpleTurretDefs),
			antiAirTurrets = OptionsIn(unitDef, SimpleAntiAirTurretDefs),
			otherTurrets = OptionsIn(unitDef, SimpleTurretDefs, SimpleAntiAirTurretDefs),
			factories = OptionsIn(unitDef, SimpleFactoriesDefs),
			undefinedBuildings = OptionsIn(unitDef, SimpleUndefinedBuildingDefs),
			constructors = OptionsIn(unitDef, SimpleConstructorDefs),
			undefinedUnits = OptionsIn(unitDef, SimpleUndefinedUnitDefs),
		}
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
local spGetUnitLastAttacker = Spring.GetUnitLastAttacker
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitWorkerTask = Spring.GetUnitWorkerTask
local spGetUnitIsStunned = Spring.GetUnitIsStunned
local spIsUnitInLos = Spring.IsUnitInLos
local spGetTeamResources = Spring.GetTeamResources
local spTestBuildOrder = Spring.TestBuildOrder
local spGetFactoryCommandCount = Spring.GetFactoryCommandCount
local spGetTeamUnits = Spring.GetTeamUnits
local spGetAllUnits = Spring.GetAllUnits
local spSetTeamResource = Spring.SetTeamResource
local spGetUnitStockpile = Spring.GetUnitStockpile

-- The team whose slot it is and its units at the start of the slot, some of which may be gone by now.
local slotTeamID ---@type integer
local slotFrame = 0 -- frame at which the slot began
local slotUnits = {} ---@type table<integer, integer>
local slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
local slotAllUnits ---@type table<integer, integer>? every unit on the map, fetched when the slot first needs it
local slotAttacksFar = false

-- The units that a team had when it joined, until each one got its first orders.
local firstOrders = {
	UNITS_PER_FRAME = 6, -- each one costs up to 0.1 ms
	waiting = {}, ---@type table<integer, table<integer, true?>?> teamID -> unitIDs
	left = 0, ---@type integer units that can still get them in this frame
}

local searchRing = {} -- builderID -> ring to continue at after a failed search
local areaWorkEnds = {} ---@type table<integer, integer?> builderID -> frame from which its area order is stopped
local lastMexSpot = {} ---@type table<integer, table> builderID -> spot it was last sent to, left out of its next lookup
local unreachableSpots = {} ---@type table<integer, table<table, true>> builderID -> spots it got stuck on the way to
local buildWaits = {} ---@type table<integer, table?> builderID -> where and since when it stands without work
local antiAirFailed = {} -- builderID -> true when it found no place for an anti-air turret at its last visit

local allyCommanders = {} ---@type table<integer, integer> allyTeamID -> commanders alive, of every ally team
local aiCommanders = {} ---@type table<integer, integer> commanderID -> teamID, of the teams played here
local commanderHome = {} ---@type table<integer, { x: number, z: number }> teamID -> where its commanders are at home
local commanderStart = {} ---@type table<integer, { x: number, z: number }> teamID -> its first home
local interruptedBuild = {} ---@type table<integer, number[]?> commanderID -> build order that its shots replaced
local lastHealth = {} ---@type table<integer, number> commanderID -> health at the previous care pass
local commanderRetreats = {} -- commanderID -> true while it stays out of danger
local nextMove = {} ---@type table<integer, integer> commanderID -> frame from which it may dodge or retreat elsewhere

-- Returns nil when the list is empty or the team may not build the pick at the moment.
local function RandomOption(list, builderDefID)
	if #list == 0 then
		return nil
	end
	local pick = list[random(1, #list)]
	local buildBlocking = GG.BuildBlocking
	if buildBlocking and buildBlocking.IsUnitBlocked(pick, slotTeamID, builderDefID) then
		return nil
	end
	return pick
end

local function FitsDepth(unitDefID, groundHeight)
	return groundHeight >= minGroundHeight[unitDefID] and groundHeight <= maxGroundHeight[unitDefID]
end

-- One of the first turrets in the list that fit the ground height at the builder.
local function RandomAntiAirTurret(turrets, builderDefID, x, z)
	local groundHeight = spGetGroundHeight(x, z)
	local fitting = {}
	for i = 1, #turrets do
		if #fitting < ANTI_AIR.CHOICES and FitsDepth(turrets[i], groundHeight) then
			fitting[#fitting + 1] = turrets[i]
		end
	end
	return RandomOption(fitting, builderDefID)
end

local orderParams = { 0, 0, 0, 0 }
local function GiveOrderAt(unitID, cmdID, x, y, z, param4, options)
	orderParams[1], orderParams[2], orderParams[3], orderParams[4] = x, y, z, param4
	spGiveOrderToUnit(unitID, cmdID, orderParams, options)
end

-- Stays on the map, as the engine refuses orders outside of it.
local function GiveOrderNearUnit(unitID, cmdID, targetUnit, options)
	local x, y, z = spGetUnitPosition(targetUnit)
	x = math_clamp(x + random(-100, 100), 0, mapsizeX - 1)
	z = math_clamp(z + random(-100, 100), 0, mapsizeZ - 1)
	GiveOrderAt(unitID, cmdID, x, y, z, nil, options)
end

local function RandomOwnBuilding(tries)
	for _ = 1, tries do
		local targetUnit = slotUnits[random(1, #slotUnits)]
		local targetDefID = spGetUnitDefID(targetUnit)
		if targetDefID and isBuilding[targetDefID] and spGetUnitTeam(targetUnit) == slotTeamID then
			return targetUnit
		end
	end
	return nil
end

local function MoveToOwnBuilding(unitID, tries, options)
	local targetUnit = RandomOwnBuilding(tries)
	if targetUnit then
		GiveOrderNearUnit(unitID, CMD_MOVE, targetUnit, options)
	end
	return targetUnit ~= nil
end

-- ALT makes builders resurrect wrecks, but other units keep shooting at paralysed targets with it.
local function FightTowards(unitID, unitDefID, targetUnit)
	GiveOrderNearUnit(unitID, CMD_FIGHT, targetUnit, canResurrect[unitDefID] and OPT_ALT_CTRL or 0)
end

local function GetHealthPercentage(unitID)
	local health, maxHealth = spGetUnitHealth(unitID)
	return health / maxHealth * 100
end

-- The loss of the commander can end the game for the team.
local function IsCareful(teamID)
	return deathmode == "own_com"
		or ((deathmode == "com" or deathmode == "dominion") and allyCommanders[allyTeamOf[teamID]] == 1)
end

local function IsNearHome(home, x, z)
	local dx, dz = x - home.x, z - home.z
	return dx * dx + dz * dz <= COMMANDER_CARE.HOME_RANGE * COMMANDER_CARE.HOME_RANGE
end

local function MoveHome(unitID, teamID, options)
	local home = commanderHome[teamID]
	GiveOrderAt(unitID, CMD_MOVE, home.x, spGetGroundHeight(home.x, home.z), home.z, nil, options)
end

-- The type of an enemy that is only on radar is not known.
local function NoticeAircraft(teamID, enemy)
	if enemy and canFly[spGetUnitDefID(enemy)] and spIsUnitInLos(enemy, allyTeamOf[teamID]) then
		antiAirWanted[teamID] = max(antiAirWanted[teamID], ANTI_AIR.SEEN)
	end
end

local function AnswerAirAttack(teamID, lostTurrets)
	local wanted = min(antiAirCount[teamID] + lostTurrets + 1, ANTI_AIR.MAX)
	antiAirWanted[teamID] = max(antiAirWanted[teamID], wanted)
end

-- Returns the spot, the exact position of the only extractor on it when that is an own weaker one, or nil when taken.
local function GetExtractorPlace(spot, extractorDefID)
	local units = spGetUnitsInCylinder(spot.x, spot.z, METAL_SPOT_RADIUS)
	local place = spot
	for i = 1, #units do
		local extractsMetal = SimpleExtractorDefs[spGetUnitDefID(units[i])] ---@type number?
		if extractsMetal then
			local isWeaker = extractsMetal < SimpleExtractorDefs[extractorDefID]
			if place ~= spot or not isWeaker or spGetUnitTeam(units[i]) ~= slotTeamID then
				return nil
			end
			local x, y, z = spGetUnitPosition(units[i])
			place = { x = x, y = y, z = z }
		end
	end
	return place
end

-- Returns the position for the extractor and the metal spot it belongs to, which is nil on a metal map.
-- With a home, only positions near it count.
local function SimpleGetClosestMexSpot(x, z, extractorDefID, maxDistSq, builderID, home)
	--tracy.ZoneBeginN("SimpleAI:SimpleGetClosestMexSpot")
	local bestPos, bestSpot
	local bestDist = maxDistSq
	local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or nil
	if metalSpots then
		local lastSpot, unreachable = lastMexSpot[builderID], unreachableSpots[builderID]
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local dx, dz = x - spot.x, z - spot.z
			local dist = dx * dx + dz * dz
			local isLeftOut = spot == lastSpot or (unreachable and unreachable[spot])
			if dist < bestDist and not isLeftOut and (not home or IsNearHome(home, spot.x, spot.z)) then
				-- spot.y is outdated when map_waterlevel has moved the ground.
				local fits = FitsDepth(extractorDefID, spGetGroundHeight(spot.x, spot.z))
				local place = fits and GetExtractorPlace(spot, extractorDefID)
				if place and spTestBuildOrder(extractorDefID, place.x, place.y, place.z, 0) ~= 0 then
					bestPos, bestSpot = place, spot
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
				local dx, dz = x - posx, z - posz
				local posy = spGetGroundHeight(posx, posz)
				if posy and dx * dx + dz * dz < bestDist and (not home or IsNearHome(home, posx, posz)) then
					local _, _, hasmetal = spGetGroundInfo(posx, posz)
					if hasmetal and hasmetal > 0.1 then
						local flat = positionCheckLibrary.FlatAreaCheck(posx, posy, posz, 64, 25, true)
						if flat then
							local unoccupied = positionCheckLibrary.OccupancyCheck(posx, posy, posz, 48)
							if unoccupied and spTestBuildOrder(extractorDefID, posx, posy, posz, 0) ~= 0 then
								bestPos = { x = posx, y = posy, z = posz }
								break
							end
						end
					end
				end
			end
			if bestPos then
				break
			end
		end
	end
	--tracy.ZoneEnd()
	return bestPos, bestSpot
end

-- The way to a place across the shore can be long or missing. Compares the ground where the builder would stand to build.
local function IsAcrossShore(builderDefID, x, z, placeX, placeZ)
	local dx, dz = x - placeX, z - placeZ
	local scale = min(buildDistance[builderDefID] / math_sqrt(dx * dx + dz * dz), 1)
	local standHeight = spGetGroundHeight(placeX + dx * scale, placeZ + dz * scale)
	return (standHeight < -SHORE_DEPTH) ~= (spGetGroundHeight(x, z) < -SHORE_DEPTH)
end

-- Places the building next to one of the team's own, looking in growing circles around the builder.
-- With a home, only positions near it count. Returns true when it gave an order.
local function SimpleBuildOrder(cUnitID, building, home)
	--tracy.ZoneBeginN("SimpleAI:SimpleBuildOrder")
	local cunitposx, _, cunitposz = spGetUnitPosition(cUnitID)
	local builderDefID = spGetUnitDefID(cUnitID)
	-- A builder on water may have no place for the first factory there.
	local isFirstFactory = SimpleFactoriesDefs[building] and SimpleFactoriesCount[slotTeamID] < 1
	local crossesShore = canFly[builderDefID] or isFirstFactory
	local firstRing = searchRing[cUnitID] or 1
	local lastRing = min(firstRing + SEARCH.RINGS_PER_VISIT - 1, SEARCH.RINGS)
	searchRing[cUnitID] = nil
	local acrossShore ---@type integer? own unit with a free position next to it that is only left out for the shore

	for ring = firstRing, lastRing do
		local units = spGetUnitsInCylinder(cunitposx, cunitposz, ring * SEARCH.RING_WIDTH, slotTeamID)
		local numUnits = #units
		if numUnits > 0 then
			for _ = 1, min(numUnits, 5 + ring * 2) do
				local buildnear = units[random(1, numUnits)]
				local refDefID = spGetUnitDefID(buildnear)
				local refEntry = refDefID and (isBuilding[refDefID] or isCommander[refDefID])
				if refEntry then
					local refx, _, refz = spGetUnitPosition(buildnear)
					local reffootx = refEntry[1] * 8
					local reffootz = refEntry[2] * 8
					local spacing = random(64, 128)
					local testspacing = spacing * 0.75
					local r = random(0, 3)
					local rx = 0 ---@type number
					local rz = 0 ---@type number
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
					local nearbyunits = (not home or IsNearHome(home, bposx, bposz))
						and spGetUnitsInRectangle(
							bposx - testspacing,
							bposz - testspacing,
							bposx + testspacing,
							bposz + testspacing
						)
					if nearbyunits and #nearbyunits == 0 then
						local bposy = spGetGroundHeight(bposx, bposz)
						if spTestBuildOrder(building, bposx, bposy, bposz, r) == 2 then
							if crossesShore or not IsAcrossShore(builderDefID, cunitposx, cunitposz, bposx, bposz) then
								GiveOrderAt(cUnitID, -building, bposx, bposy, bposz, r, OPT_SHIFT)
								if SimpleFactoriesDefs[building] then
									SimpleFactoryDelay[slotTeamID] = FACTORY_DELAY_TRIES
								end
								--tracy.ZoneEnd()
								return true
							end
							acrossShore = buildnear
						end
					end
				end
			end
		end
	end

	if lastRing < SEARCH.RINGS then
		searchRing[cUnitID] = lastRing + 1
	elseif acrossShore then
		-- Otherwise a builder on water whose team builds on land would stay idle.
		GiveOrderNearUnit(cUnitID, CMD_MOVE, acrossShore, 0)
		--tracy.ZoneEnd()
		return true
	end
	--tracy.ZoneEnd()
	return false
end

-- A factory type the team does not own yet, among those that have something to produce.
local function RandomNewFactory(factories, unitTeam, builderDefID)
	local candidates = {}
	for i = 1, #factories do
		local factoryDefID = factories[i]
		local products = BuildOptions[factoryDefID]
		local isOwned = (SimpleFactories[unitTeam][factoryDefID] or 0) > 0
		if not isOwned and #products.constructors + #products.undefinedUnits > 0 then
			candidates[#candidates + 1] = factoryDefID
		end
	end
	return RandomOption(candidates, builderDefID)
end

local function SimpleConstructionProjectSelection(unitID, unitDefID, unitTeam, type)
	--tracy.ZoneBeginN("SimpleAI:SimpleConstructionProjectSelection")
	local success = false

	local mcurrent, mstorage, _, _, _ = spGetTeamResources(unitTeam, "metal")
	local ecurrent, estorage, _, _, _ = spGetTeamResources(unitTeam, "energy")
	local rich = mcurrent > mstorage * 0.75 and ecurrent > estorage * 0.75
	local unitposx, unitposy, unitposz = spGetUnitPosition(unitID)

	-- Careful and retreating commanders stay near their team's home.
	local isRetreating = commanderRetreats[unitID]
	local home = type == "Commander" and (isRetreating or IsCareful(unitTeam)) and commanderHome[unitTeam] or nil
	if home and not IsNearHome(home, unitposx, unitposz) then
		MoveHome(unitID, unitTeam, 0)
		return
	end

	local options = BuildOptions[unitDefID]
	local turrets = antiAirCount[unitTeam] < ANTI_AIR.MAX and options.turrets or options.otherTurrets
	local needsMetal = mcurrent < mstorage * 0.30
	local wantsFirstExtractors = type == "Commander" and SimpleT1Mexes[unitTeam] < 3 and not isRetreating
	local extractorDefID, mexspot
	local mexspotpos -- nil until looked up, false when there is none
	local newFactory -- nil until looked up, false when there is none
	local searched = false -- one build position search per visit

	-- After a failed search the next visit is left to the other projects, as there may be no place for a turret.
	local antiAirDefID = antiAirCount[unitTeam] < antiAirWanted[unitTeam]
		and not antiAirFailed[unitID]
		and RandomAntiAirTurret(options.antiAirTurrets, unitDefID, unitposx, unitposz)
	antiAirFailed[unitID] = nil
	if antiAirDefID then
		searched = true
		if SimpleBuildOrder(unitID, antiAirDefID, home) then
			return
		end
		antiAirFailed[unitID] = true
	end

	for b1 = 1, 10 do
		local placement -- project to place next to an own building
		SimpleFactoryDelay[unitTeam] = SimpleFactoryDelay[unitTeam] - 1
		local r = random(0, 20)
		-- Rolls above 10 stay with the other projects, as a missing factory type may have no place on this map.
		local wantsFactory = SimpleFactoriesCount[unitTeam] < 1
			or (SimpleFactoryDelay[unitTeam] <= 0 and ((rich and r <= 10) or r == 6))
		if wantsFactory and newFactory == nil then
			newFactory = RandomNewFactory(options.factories, unitTeam, unitDefID) or false
		end
		if mexspotpos == nil and (wantsFirstExtractors or needsMetal or r == 1) then
			extractorDefID = RandomOption(options.extractors, unitDefID)
			if extractorDefID then
				local maxDistSq = type == "Commander" and COMMANDER_MEX_RANGE * COMMANDER_MEX_RANGE or math_huge
				mexspotpos, mexspot =
					SimpleGetClosestMexSpot(unitposx, unitposz, extractorDefID, maxDistSq, unitID, home)
			end
			if not mexspotpos then
				mexspotpos = false
				lastMexSpot[unitID] = nil
			end
		end
		if wantsFirstExtractors and mexspotpos then
			GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
			lastMexSpot[unitID] = mexspot
			success = true
		elseif r == 6 and newFactory then
			-- Before the resources, which take nearly every other roll of a team that spends all it has.
			placement = newFactory
		elseif #options.generators > 0 and (ecurrent < estorage * 0.75 or r == 0) then
			placement = RandomOption(options.generators, unitDefID)
		elseif mexspotpos and type ~= "Commander" and (needsMetal or r == 1) then
			GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
			lastMexSpot[unitID] = mexspot
			success = true
			local isUpgrade = mexspot and mexspotpos ~= mexspot
			for xoffset = 100, -100, -200 do
				for zoffset = 100, -100, -200 do
					local turretDefID = not isUpgrade and random(0, 3) == 0 and RandomOption(turrets, unitDefID)
					if turretDefID then
						GiveOrderAt(
							unitID,
							-turretDefID,
							mexspotpos.x + xoffset,
							mexspotpos.y,
							mexspotpos.z + zoffset,
							random(0, 3),
							OPT_SHIFT
						)
					end
				end
			end
		elseif
			not mexspotpos
			and #options.converters > 0
			and ((needsMetal and ecurrent > estorage * 0.85) or r == 1)
		then
			placement = RandomOption(options.converters, unitDefID)
		elseif r == 2 or r == 3 or r == 4 or r == 5 then
			placement = RandomOption(turrets, unitDefID)
		elseif newFactory and wantsFactory then
			placement = newFactory
		elseif r == 11 and not home then
			success = MoveToOwnBuilding(unitID, 10, OPT_SHIFT_ALT_CTRL)
		elseif (r == 12 or r == 13) and type ~= "Commander" and not searched then
			local cmdID = r == 12 and CMD_RECLAIM or CMD_REPAIR
			GiveOrderAt(unitID, cmdID, unitposx, unitposy, unitposz, AREA_WORK_RADIUS, 0)
			areaWorkEnds[unitID] = slotFrame + AREA_WORK_FRAMES
			success = true
		else
			local r2 = random(0, 1)
			placement = RandomOption(r2 == 0 and options.undefinedBuildings or turrets, unitDefID)
		end
		if placement and not searched then
			searched = true
			success = SimpleBuildOrder(unitID, placement, home)
		end
		if success then
			break
		end
	end --tracy.ZoneEnd()
end

local function SimpleFactoryProjectSelection(unitID, unitDefID, unitTeam)
	if spGetFactoryCommandCount(unitID) >= FACTORY_QUEUE_LIMIT then
		return
	end
	local mcurrent, mstorage = spGetTeamResources(unitTeam, "metal")
	local options = BuildOptions[unitDefID]
	local r = random(0, 5)
	local wantsConstructor = r == 0 or (r <= 2 and mcurrent > mstorage * 0.9) or isConstructorAI[unitTeam]
	local wanted, other = options.undefinedUnits, options.constructors
	if wantsConstructor then
		wanted, other = other, wanted
	end
	local project = RandomOption(wanted, unitDefID) or RandomOption(other, unitDefID)
	if project then
		local x, y, z = spGetUnitPosition(unitID)
		GiveOrderAt(unitID, -project, x, y, z, 0, 0)
	end
end

local function IsOwnBaseWithin(unitID, x, z, radius)
	local allyTeamID = spGetUnitAllyTeam(unitID)
	local units = spGetUnitsInCylinder(x, z, radius)
	for i = 1, #units do
		local otherDefID = spGetUnitDefID(units[i])
		if (isBuilding[otherDefID] or isCommander[otherDefID]) and spGetUnitAllyTeam(units[i]) == allyTeamID then
			return true
		end
	end
	return false
end

local function FireManualWeapon(unitID, manualFire)
	local range, reload, canManualFire, stockpiles = manualFire[1], manualFire[2], manualFire[3], manualFire[4]
	local blastRadius = manualFire[5]
	if stockpiles and spGetUnitStockpile(unitID) <= 0 then
		return
	end
	if random(0, math_ceil(reload / (SimpleAITeamIDsCount * 2))) ~= 0 then
		return
	end
	local nearestEnemy = spGetUnitNearestEnemy(unitID, range, true, true, false)
	if nearestEnemy then
		local enemyX, _, enemyZ = spGetUnitPosition(nearestEnemy)
		if stockpiles then
			if IsOwnBaseWithin(unitID, enemyX, enemyZ, blastRadius) then
				return
			end
		elseif canFly[spGetUnitDefID(nearestEnemy)] then
			return -- the shot goes to the ground below it and would replace the unit's queue
		end
		local cmdID = canManualFire and CMD_MANUALFIRE or CMD_ATTACK
		GiveOrderAt(unitID, cmdID, enemyX, spGetGroundHeight(enemyX, enemyZ), enemyZ, 0)
	end
end

local function CloakCommander(unitID, unitTeam)
	local ecurrent = spGetTeamResources(unitTeam, "energy")
	local nearestEnemyCloak = spGetUnitNearestEnemy(unitID, 2000, false)
	spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, nearestEnemyCloak and ecurrent > 1000 and 1 or 0, 0)
end

local function IsInDgunReach(unitID, enemy, range)
	local x, y, z = spGetUnitPosition(unitID)
	local enemyX, enemyY, enemyZ = spGetUnitPosition(enemy)
	---@cast x number
	---@cast enemyX number
	local dx, dz = enemyX - x, enemyZ - z
	return y >= COMMANDER_CARE.DGUN_MIN_HEIGHT
		and enemyY >= COMMANDER_CARE.DGUN_TARGET_MIN_HEIGHT
		and dx * dx + dz * dz <= range * range
end

-- The engine pursues the target of an attack order for as long as it is on radar.
local function PursuesDgunTarget(unitID)
	local cmdID, _, _, enemy = spGetUnitCurrentCommand(unitID)
	---@cast enemy integer
	return cmdID == CMD_DGUN
		and spGetUnitDefID(enemy) ~= nil
		and not IsInDgunReach(unitID, enemy, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE)
end

local function ResumeBuild(unitID)
	local build = interruptedBuild[unitID]
	if build then
		GiveOrderAt(unitID, build[1], build[2], build[3], build[4], build[5], OPT_SHIFT)
	end
end

local function DgunEnemy(unitID, unitTeam, nearestEnemy)
	local ecurrent, estorage = spGetTeamResources(unitTeam, "energy")
	if ecurrent < estorage * 0.9 and not isAdopted[unitTeam] then
		spSetTeamResource(unitTeam, "e", estorage * 0.9)
	end
	if not commanderRetreats[unitID] then
		-- A step aside or a wreck on the site can be in front of the build order.
		for i = 1, 2 do
			local cmdID, _, _, buildX, buildY, buildZ, facing = spGetUnitCurrentCommand(unitID, i)
			if cmdID and cmdID < 0 then
				interruptedBuild[unitID] = { cmdID, buildX, buildY, buildZ, facing }
				break
			end
		end
	end
	spGiveOrderToUnit(unitID, CMD_DGUN, nearestEnemy, 0)
	if commanderRetreats[unitID] then
		MoveHome(unitID, unitTeam, OPT_SHIFT)
		return
	end
	local x, y, z = spGetUnitPosition(unitID)
	-- An adopted team has to pay for each shot, so it gets one at a time.
	local nearestEnemies = isAdopted[unitTeam] and {} or spGetUnitsInCylinder(x, z, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE)
	local nearestEnemyTeam = spGetUnitTeam(nearestEnemy)
	for i = 1, #nearestEnemies do
		local enemy = nearestEnemies[i]
		local isOfTeam = enemy ~= nearestEnemy and spGetUnitTeam(enemy) == nearestEnemyTeam
		if
			isOfTeam
			and not dgunImmune[spGetUnitDefID(enemy)]
			and IsInDgunReach(unitID, enemy, COMMANDER_CARE.DGUN_FOLLOW_UP_RANGE)
		then
			spGiveOrderToUnit(unitID, CMD_DGUN, enemy, OPT_SHIFT)
		end
	end
	GiveOrderAt(unitID, CMD_MOVE, x, y, z, nil, OPT_SHIFT)
	ResumeBuild(unitID)
end

-- The nearest place out of the threat's reach and not towards it: the team's home, a building nearby or a step away.
local function FindRefuge(x, z, teamID, threat)
	local places = { commanderHome[teamID] }
	local position = { x = x, z = z }
	local units = spGetTeamUnits(teamID)
	---@cast units integer[]
	for _ = 1, COMMANDER_CARE.REFUGE_DRAWS do
		local unitID = units[random(1, #units)] --[[@as integer]]
		if isBuilding[spGetUnitDefID(unitID)] then
			local placeX, _, placeZ = spGetUnitPosition(unitID)
			-- Within this range of its home the commander also works when it cannot reach it.
			if IsNearHome(position, placeX, placeZ) then
				places[#places + 1] = { x = placeX, z = placeZ }
			end
		end
	end

	local threatX, _, threatZ = spGetUnitPosition(threat)
	---@cast threatX number
	local toThreatX, toThreatZ = threatX - x, threatZ - z
	local safeDist = maxWeaponRange[spGetUnitDefID(threat)] + COMMANDER_CARE.REFUGE_MARGIN
	local refuge ---@type { x: number, z: number }?
	local refugeDistSq = math_huge
	for i = 1, #places do
		local place = places[i]
		local dx, dz = place.x - x, place.z - z
		local threatDx, threatDz = place.x - threatX, place.z - threatZ
		local distSq = dx * dx + dz * dz
		local isSafe = threatDx * threatDx + threatDz * threatDz > safeDist * safeDist
		if isSafe and distSq < refugeDistSq and dx * toThreatX + dz * toThreatZ <= 0 then
			refuge, refugeDistSq = place, distSq
		end
	end
	if refuge then
		return refuge
	end

	local scale = COMMANDER_CARE.STEP_AWAY / max(math_sqrt(toThreatX * toThreatX + toThreatZ * toThreatZ), 1)
	return {
		x = math_clamp(x - toThreatX * scale, 0, mapsizeX - 1),
		z = math_clamp(z - toThreatZ * scale, 0, mapsizeZ - 1),
	}
end

-- Returns true when the commander was sent somewhere.
local function RetreatCommander(unitID, teamID, attacker)
	nextMove[unitID] = slotFrame + COMMANDER_CARE.REACT_FRAMES
	local x, _, z = spGetUnitPosition(unitID)
	local threat = attacker or spGetUnitNearestEnemy(unitID, COMMANDER_CARE.THREAT_RANGE, true)
	if threat and not canFly[spGetUnitDefID(threat)] then
		commanderHome[teamID] = FindRefuge(x, z, teamID, threat)
	elseif IsNearHome(commanderHome[teamID], x, z) then
		return false
	end
	MoveHome(unitID, teamID, 0)
	return true
end

-- A step aside, out of the blast of the next shell; the commander's queue continues after it.
local insertParams = { 0, CMD_MOVE, 0, 0, 0, 0 } ---@type number[]
local function DodgeAttacker(unitID, attacker)
	if not attacker or canFly[spGetUnitDefID(attacker)] then
		return
	end
	local x, y, z = spGetUnitPosition(unitID)
	local attackerX, _, attackerZ = spGetUnitPosition(attacker)
	---@cast x number
	---@cast attackerX number
	local dx, dz = attackerX - x, attackerZ - z
	local step = random(0, 1) == 0 and COMMANDER_CARE.DODGE_DISTANCE or -COMMANDER_CARE.DODGE_DISTANCE
	local scale = step / max(math_sqrt(dx * dx + dz * dz), 1)
	local goalX = math_clamp(x - dz * scale, 0, mapsizeX - 1)
	local goalZ = math_clamp(z + dx * scale, 0, mapsizeZ - 1)
	local goalY = spGetGroundHeight(goalX, goalZ)
	if math_abs(goalY - y) <= COMMANDER_CARE.DODGE_MAX_HEIGHT_CHANGE then
		insertParams[4], insertParams[5], insertParams[6] = goalX, goalY, goalZ
		spGiveOrderToUnit(unitID, CMD_INSERT, insertParams, OPT_ALT)
	end
end

-- An own building still stands at the start, no armed enemy is seen there and the last attacker is no turret.
local function IsStartSafe(unitID, teamID)
	-- The home belongs to all commanders of the team, so it stays where another one of them retreats to.
	for otherID in pairs(commanderRetreats) do
		if aiCommanders[otherID] == teamID then
			return false
		end
	end
	local attacker = spGetUnitLastAttacker(unitID)
	if attacker and isBuilding[spGetUnitDefID(attacker)] then
		return false
	end
	local start = commanderStart[teamID]
	local allyTeamID = allyTeamOf[teamID]
	local units = spGetUnitsInCylinder(start.x, start.z, COMMANDER_CARE.START_BASE_RANGE)
	local stands = false ---@type boolean
	for i = 1, #units do
		local otherDefID = spGetUnitDefID(units[i])
		if spGetUnitTeam(units[i]) == teamID then
			if isBuilding[otherDefID] then
				stands = true
			end
		elseif
			spGetUnitAllyTeam(units[i]) ~= allyTeamID
			and maxWeaponRange[otherDefID] > 0
			and not canFly[otherDefID]
			and spIsUnitInLos(units[i], allyTeamID)
		then
			return false
		end
	end
	return stands
end

-- The only place that gives a commander defence orders, in every slot, whatever team's it is.
local function CareForCommander(unitID, teamID)
	local health, maxHealth = spGetUnitHealth(unitID)
	---@cast health number
	local healthPercentage = health / maxHealth * 100
	local lostHealth = health < (lastHealth[unitID] or 0)
	lastHealth[unitID] = health

	local retreatHealth = IsCareful(teamID) and COMMANDER_CARE.CAREFUL_RETREAT_HEALTH or COMMANDER_CARE.RETREAT_HEALTH
	if healthPercentage >= COMMANDER_CARE.RESUME_HEALTH then
		commanderRetreats[unitID] = nil
		if commanderHome[teamID] ~= commanderStart[teamID] and IsStartSafe(unitID, teamID) then
			commanderHome[teamID] = commanderStart[teamID]
		end
	elseif not commanderRetreats[unitID] and healthPercentage < retreatHealth then
		commanderRetreats[unitID] = true
		nextMove[unitID] = nil
		interruptedBuild[unitID] = nil
	end

	local attacker = lostHealth and spGetUnitLastAttacker(unitID)
	if attacker and canFly[spGetUnitDefID(attacker)] then
		AnswerAirAttack(teamID, 0)
	end

	local nearestEnemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
	NoticeAircraft(teamID, nearestEnemy)
	local isTarget = nearestEnemy and not dgunImmune[spGetUnitDefID(nearestEnemy)]
	local manualFire = isAdopted[teamID] and SimpleManualFireDefs[spGetUnitDefID(unitID)]
	-- Without the energy for its shot the order would never end.
	local canShoot = not manualFire or spGetTeamResources(teamID, "energy") >= manualFire[6]
	if canShoot and isTarget and IsInDgunReach(unitID, nearestEnemy, COMMANDER_CARE.DGUN_RANGE) then
		DgunEnemy(unitID, teamID, nearestEnemy)
		return
	end

	local moveFrame = nextMove[unitID]
	local reacts = lostHealth and slotFrame >= (moveFrame or 0)
	if commanderRetreats[unitID] then
		local isSent = (reacts or not moveFrame) and RetreatCommander(unitID, teamID, attacker)
		if not isSent and spGetUnitCurrentCommand(unitID) == CMD_DGUN then
			MoveHome(unitID, teamID, 0)
		end
	elseif PursuesDgunTarget(unitID) or (not canShoot and spGetUnitCurrentCommand(unitID) == CMD_DGUN) then
		spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		ResumeBuild(unitID)
	elseif reacts and spGetUnitCurrentCommand(unitID) ~= CMD_MOVE then
		nextMove[unitID] = slotFrame + COMMANDER_CARE.DODGE_FRAMES
		if random(1, 2) == 1 then
			DodgeAttacker(unitID, attacker)
		end
	end
end

local function DefendConstructor(unitID)
	local nearestEnemy = spGetUnitNearestEnemy(unitID, BUILDER_SIGHT_RANGE, true)
	NoticeAircraft(slotTeamID, nearestEnemy)
	if nearestEnemy and not canFly[spGetUnitDefID(nearestEnemy)] then
		if GetHealthPercentage(unitID) > 90 then
			spGiveOrderToUnit(unitID, CMD_RECLAIM, nearestEnemy, 0)
		else
			MoveToOwnBuilding(unitID, 100, 0)
		end
	end
end

local function SendArmyUnit(unitID, unitDefID, unitTeam)
	if isDefenderAI[unitTeam] then
		slotAllUnits = slotAllUnits or spGetAllUnits()
		local allyTeamID = spGetUnitAllyTeam(unitID)
		for _ = 1, 10 do
			local targetUnit = slotAllUnits[random(1, #slotAllUnits)]
			if spGetUnitAllyTeam(targetUnit) == allyTeamID then
				FightTowards(unitID, unitDefID, targetUnit)
				return
			end
		end
	elseif isSupport[unitDefID] then
		local targetUnit = RandomOwnBuilding(10)
		if targetUnit then
			FightTowards(unitID, unitDefID, targetUnit)
		end
	else
		local targetUnit = spGetUnitNearestEnemy(unitID, 2000, false)
			or (slotAttacksFar and spGetUnitNearestEnemy(unitID, 999999, false))
		if targetUnit then
			FightTowards(unitID, unitDefID, targetUnit)
		end
	end
end

-- Repairs, assists and reclaims in reach for good, as an immobile builder never arrives at the goal.
local function StartNanoTurret(unitID)
	local x, y, z = spGetUnitPosition(unitID)
	---@cast x number
	local offset = x < mapcenterX and NANO_TURRET_GOAL_DISTANCE or -NANO_TURRET_GOAL_DISTANCE
	GiveOrderAt(unitID, CMD_FIGHT, x + offset, y, z, nil, 0)
end

-- Army builders keep a FIGHT order whose goal they cannot reach, so the far attack replaces it.
local function NeedsArmyOrder(unitID, unitDefID)
	return (slotAttacksFar and isArmyBuilder[unitDefID]) or spGetUnitCommandCount(unitID) == 0
end

-- Stops a builder that neither moves nor works for its build order, and leaves out the metal spot it was sent to.
local function ReleaseStuckBuilder(unitID)
	local cmdID = spGetUnitCurrentCommand(unitID)
	local task = spGetUnitWorkerTask(unitID) ---@type integer?
	-- GetUnitIsStunned is also true for units under construction or transported.
	if not cmdID or cmdID >= 0 or task or spGetUnitIsStunned(unitID) then
		buildWaits[unitID] = nil
		return
	end
	local x, _, z = spGetUnitPosition(unitID)
	---@cast x number
	local wait = buildWaits[unitID]
	if not wait or math_abs(x - wait.x) > STUCK.RADIUS or math_abs(z - wait.z) > STUCK.RADIUS then
		wait = wait or {}
		wait.x, wait.z, wait.frame = x, z, slotFrame
		buildWaits[unitID] = wait
	elseif slotFrame - wait.frame >= STUCK.FRAMES then
		local spot = lastMexSpot[unitID] ---@type table?
		if spot and SimpleExtractorDefs[-cmdID] then
			unreachableSpots[unitID] = unreachableSpots[unitID] or {}
			unreachableSpots[unitID][spot] = true
		end
		buildWaits[unitID] = nil
		spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
	end
end

-- Ends what the unit did before its team joined, once and before it gets any other order.
local function GiveFirstOrders(unitID, teamID)
	local waiting = firstOrders.waiting[teamID]
	if not (waiting and waiting[unitID]) then
		return
	end
	waiting[unitID] = nil
	firstOrders.left = firstOrders.left - 1
	if spGetUnitIsDead(unitID) then
		return
	end
	local unitDefID = spGetUnitDefID(unitID)
	gadget:UnitGiven(unitID, unitDefID, teamID, teamID)
	-- A stop does not reach the build queue, which other AIs pause with a wait. A second wait ends the first.
	local queue = SimpleFactoriesDefs[unitDefID] and Spring.GetFactoryCommands(unitID, 1) ---@type Command[]?
	if queue and queue[1] and queue[1].id == CMD.WAIT then
		spGiveOrderToUnit(unitID, CMD.WAIT, 0, 0)
	end
end

local function VisitUnit(unitID)
	local unitDefID = spGetUnitDefID(unitID)
	local waiting = firstOrders.waiting[slotTeamID]
	local isWaiting = waiting and waiting[unitID]
	if not (unitDefID and (actingDefs[unitDefID] or isWaiting)) or spGetUnitTeam(unitID) ~= slotTeamID then
		return
	end

	if isWaiting then
		if firstOrders.left > 0 then
			GiveFirstOrders(unitID, slotTeamID)
		end
		return -- other orders from its next visit on, a new building in the same frame would cost too much
	end

	if SimpleManualFireDefs[unitDefID] and not SimpleCommanderDefs[unitDefID] then
		FireManualWeapon(unitID, SimpleManualFireDefs[unitDefID])
	end

	if SimpleCommanderDefs[unitDefID] then
		CloakCommander(unitID, slotTeamID)
		ReleaseStuckBuilder(unitID)
		if spGetUnitCommandCount(unitID) == 0 then
			interruptedBuild[unitID] = nil
			SimpleConstructionProjectSelection(unitID, unitDefID, slotTeamID, "Commander")
		end
	elseif SimpleConstructorDefs[unitDefID] then
		local areaWorkEnd = areaWorkEnds[unitID]
		if areaWorkEnd and slotFrame >= areaWorkEnd then
			areaWorkEnds[unitID] = nil
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		end
		ReleaseStuckBuilder(unitID)
		DefendConstructor(unitID)
		if spGetUnitCommandCount(unitID) == 0 then
			areaWorkEnds[unitID] = nil
			SimpleConstructionProjectSelection(unitID, unitDefID, slotTeamID, "Builder")
		end
	elseif SimpleFactoriesDefs[unitDefID] then
		SimpleFactoryProjectSelection(unitID, unitDefID, slotTeamID)
	elseif isNanoTurret[unitDefID] then
		if spGetUnitCommandCount(unitID) == 0 then
			StartNanoTurret(unitID)
		end
	elseif SimpleUndefinedUnitDefs[unitDefID] and NeedsArmyOrder(unitID, unitDefID) then
		SendArmyUnit(unitID, unitDefID, slotTeamID)
	end
end

local function StartSlot(n)
	local teamID = SimpleAITeamIDs[(n / SLOT_FRAMES) % SimpleAITeamIDsCount + 1]

	-- Resource boost. Not for an adopted team, whose allies can take what it has again and again.
	if not isAdopted[teamID] then
		local mcurrent, mstorage = spGetTeamResources(teamID, "metal")
		local ecurrent, estorage = spGetTeamResources(teamID, "energy")
		if mcurrent < mstorage * 0.20 then
			spSetTeamResource(teamID, "m", mstorage * 0.25)
		end
		if ecurrent < estorage * 0.20 then
			spSetTeamResource(teamID, "e", estorage * 0.25)
		end
	end

	slotTeamID = teamID
	slotFrame = n
	slotUnits = spGetTeamUnits(teamID)
	slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
	slotAllUnits = nil
	slotAttacksFar = n % 3600 < SLOT_FRAMES * SimpleAITeamIDsCount

	local lookout = #slotUnits > 0 and RandomOwnBuilding(10)
	if lookout then
		NoticeAircraft(teamID, spGetUnitNearestEnemy(lookout, ANTI_AIR.BASE_SIGHT_RANGE, true))
	end
end

local function SetStates(unitID)
	spGiveOrderToUnit(unitID, CMD_FIRE_STATE, 2, 0)
	spGiveOrderToUnit(unitID, CMD_MOVE_STATE, 2, 0)
end

-- Builders stop at one factory per type, commanders at three extractors, a team at the anti-air turrets it wants.
local function CountUnit(unitDefID, teamID, change)
	if SimpleFactoriesDefs[unitDefID] then
		SimpleFactoriesCount[teamID] = SimpleFactoriesCount[teamID] + change
		SimpleFactories[teamID][unitDefID] = (SimpleFactories[teamID][unitDefID] or 0) + change
	elseif SimpleExtractorDefs[unitDefID] then
		SimpleT1Mexes[teamID] = SimpleT1Mexes[teamID] + change
	elseif SimpleAntiAirTurretDefs[unitDefID] then
		antiAirCount[teamID] = antiAirCount[teamID] + change
	end
end

local function CountCommander(unitDefID, teamID, change)
	if isCommander[unitDefID] then
		local allyTeamID = allyTeamOf[teamID]
		allyCommanders[allyTeamID] = (allyCommanders[allyTeamID] or 0) + change
	end
end

local function AddUnit(unitID, unitDefID, teamID)
	CountCommander(unitDefID, teamID, 1)
	if not SimpleFactories[teamID] then
		return
	end
	CountUnit(unitDefID, teamID, 1)
	if SimpleCommanderDefs[unitDefID] then
		aiCommanders[unitID] = teamID
		if not commanderHome[teamID] then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			commanderStart[teamID] = { x = x, z = z }
			commanderHome[teamID] = commanderStart[teamID]
		end
	end
end

local function ForgetUnit(unitID)
	searchRing[unitID] = nil
	areaWorkEnds[unitID] = nil
	lastMexSpot[unitID] = nil
	unreachableSpots[unitID] = nil
	buildWaits[unitID] = nil
	interruptedBuild[unitID] = nil
	antiAirFailed[unitID] = nil
	aiCommanders[unitID] = nil
	lastHealth[unitID] = nil
	commanderRetreats[unitID] = nil
	nextMove[unitID] = nil
end

-- Every unit of the new teams, but only the commanders of the others, which nobody counts while the gadget sleeps.
local function CountUnits()
	allyCommanders = {}
	for teamID in pairs(allyTeamOf) do
		if needsCount[teamID] then
			needsCount[teamID] = nil
			SimpleFactoriesCount[teamID], SimpleFactories[teamID] = 0, {}
			SimpleT1Mexes[teamID], antiAirCount[teamID] = 0, 0
			local units = spGetTeamUnits(teamID)
			for i = 1, #units do
				if not spGetUnitIsDead(units[i]) then
					AddUnit(units[i], spGetUnitDefID(units[i]), teamID)
				end
			end
		else
			for unitDefID in pairs(isCommander) do
				local hasAny = Spring.GetTeamUnitDefCount(teamID, unitDefID) > 0
				local commanders = hasAny and Spring.GetTeamUnitsByDefs(teamID, unitDefID) or {}
				for i = 1, #commanders do
					if not spGetUnitIsDead(commanders[i]) then
						CountCommander(unitDefID, teamID, 1)
					end
				end
			end
		end
	end
end

-- Without a team to play, the gadget sleeps. GameOver stays.
local function SetCallIns(isAwake)
	local callIns = { "GameFrame", "UnitFinished", "UnitGiven", "UnitDestroyed", "MetaUnitAdded", "MetaUnitRemoved" }
	for i = 1, #callIns do
		if isAwake then
			gadgetHandler:UpdateCallIn(callIns[i])
		else
			gadgetHandler:RemoveCallIn(callIns[i])
		end
	end
end

local SimpleAI = { isAdopted = isAdopted } -- GG.SimpleAI, for teams whose own AI is gone

-- Plays a living team from the next frame on, until it is released. It gets no free resources.
function SimpleAI.AdoptTeam(teamID)
	if SimpleFactories[teamID] then
		return
	end
	-- The handler adds the callins when the running one has ended, so the units created until then are missed. The next
	-- frame counts them.
	AddTeam(teamID, false, false)
	isAdopted[teamID] = true
	SetCallIns(true)

	-- Orders for all units in one frame would cost too much, so they wait for their visits.
	local waiting = {}
	local units = spGetTeamUnits(teamID)
	for i = 1, #units do
		local unitID = units[i]
		waiting[unitID] = true
		local isCommanderSought = not commanderHome[teamID] and SimpleCommanderDefs[spGetUnitDefID(unitID)]
		if isCommanderSought and not spGetUnitIsDead(unitID) then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			commanderHome[teamID] = { x = x, z = z }
		end
	end
	firstOrders.waiting[teamID] = waiting

	-- IsStartSafe moves the home to the start point, where the base should be.
	local spawnPoint = GG.teamStartPoints and GG.teamStartPoints[teamID]
	local startX, _, startZ, isValid = Spring.GetTeamStartPosition(teamID)
	---@cast startX number
	---@cast startZ number
	if spawnPoint then
		commanderStart[teamID] = { x = spawnPoint[1], z = spawnPoint[3] }
	elseif isValid then
		commanderStart[teamID] = { x = startX, z = startZ }
	else
		commanderStart[teamID] = commanderHome[teamID]
	end
	commanderHome[teamID] = commanderHome[teamID] or commanderStart[teamID]
end

-- Gives an adopted team back. Its units finish their orders, except for the area work that may never end.
function SimpleAI.ReleaseTeam(teamID)
	if not isAdopted[teamID] then
		return
	end
	local units = spGetTeamUnits(teamID)
	for i = 1, #units do
		local unitID = units[i]
		if areaWorkEnds[unitID] then
			-- The engine puts an order for one target in front of the area order: the target, then the same area.
			local cmdID, _, _, _, _, _, param4, param5 = spGetUnitCurrentCommand(unitID)
			if (cmdID == CMD_RECLAIM or cmdID == CMD_REPAIR) and (param5 or param4) == AREA_WORK_RADIUS then
				spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
			end
		end
		ForgetUnit(unitID)
	end

	table.removeFirst(SimpleAITeamIDs, teamID)
	SimpleAITeamIDsCount = SimpleAITeamIDsCount - 1
	SimpleFactoriesCount[teamID] = nil
	SimpleFactories[teamID] = nil
	SimpleT1Mexes[teamID] = nil
	SimpleFactoryDelay[teamID] = nil
	antiAirCount[teamID] = nil
	antiAirWanted[teamID] = nil
	isDefenderAI[teamID] = nil
	isConstructorAI[teamID] = nil
	isAdopted[teamID] = nil
	needsCount[teamID] = nil
	firstOrders.waiting[teamID] = nil
	commanderHome[teamID] = nil
	commanderStart[teamID] = nil
	if slotTeamID == teamID then
		slotUnits = {}
	end
	if SimpleAITeamIDsCount == 0 then
		SetCallIns(false)
	end
end

-- /luarules simpleai [adopt [teamID] | release [teamID]], without a teamID for the caller's own team.
-- For the player in single player, or with the devhelpers permission. Cheats alone do not allow it.
local function DevCommand(_, _, words, playerID)
	local name, _, isSpectator, ownTeamID = Spring.GetPlayerInfo(playerID, false)
	if isSpectator or not BAR.Utilities.Gametype.IsSinglePlayer() then -- one player with spectators is single player too
		local allowed = _G.permissions and _G.permissions.devhelpers
		if not (allowed and (allowed[BAR.Utilities.GetAccountID(playerID)] or allowed[name])) then
			Spring.SendMessageToPlayer(playerID, "[SimpleAI] needs the devhelpers permission")
			return true
		end
	end
	local command, teamID = words[1], tonumber(words[2]) --[[@as integer?]]
	if not words[2] and not isSpectator then -- spectators have team 0
		teamID = ownTeamID
	end
	local answer ---@type string
	if not command and SimpleAITeamIDsCount > 0 then
		for _, listedID in ipairs(SimpleAITeamIDs) do
			Spring.Echo("[SimpleAI] team " .. listedID .. " is " .. (isAdopted[listedID] and "adopted" or "real"))
		end
		return true
	elseif not command then
		answer = "plays no team"
	elseif not teamID or (command ~= "adopt" and command ~= "release") then
		answer = "usage: simpleai | simpleai adopt [teamID] | simpleai release [teamID]"
	elseif not allyTeamOf[teamID] then
		answer = "no team " .. teamID
	elseif command == "release" then
		answer = "team " .. teamID .. (isAdopted[teamID] and " released" or " is not adopted")
		SimpleAI.ReleaseTeam(teamID)
	elseif teamID == Spring.GetGaiaTeamID() then
		answer = "team " .. teamID .. " is Gaia"
	elseif SimpleFactories[teamID] then
		answer = "team " .. teamID .. " is a SimpleAI team already"
	elseif select(3, Spring.GetTeamInfo(teamID, false)) or #spGetTeamUnits(teamID) == 0 then
		answer = "team " .. teamID .. " is dead or has no units"
	else
		SimpleAI.AdoptTeam(teamID)
		answer = "team " .. teamID .. " adopted"
	end
	Spring.Echo("[SimpleAI] " .. answer)
	return true
end

function gadget:GameOver()
	-- The game can end during a frame. An adoption later in that frame would attach the callins again after the removal.
	GG.SimpleAI = nil
	gadgetHandler:RemoveGadget(self)
end

function gadget:Initialize()
	GG.SimpleAI = SimpleAI
	gadgetHandler:AddChatAction("simpleai", DevCommand, "")
	if SimpleAITeamIDsCount > 0 then
		CountUnits()
	else
		SetCallIns(false)
	end
end

function gadget:Shutdown()
	GG.SimpleAI = nil
	gadgetHandler:RemoveChatAction("simpleai")
end

function gadget:GameFrame(n)
	if next(needsCount) then
		CountUnits()
	end
	firstOrders.left = firstOrders.UNITS_PER_FRAME
	-- The last team can be released earlier in the frame.
	if n % SLOT_FRAMES == 0 and SimpleAITeamIDsCount > 0 then
		StartSlot(n)
		for unitID, teamID in pairs(aiCommanders) do
			GiveFirstOrders(unitID, teamID) -- a later stop would end its defence
			CareForCommander(unitID, teamID)
		end
	end
	sweep(slotSweep, slotUnits, VisitUnit)
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		GiveFirstOrders(unitID, unitTeam) -- a later stop could leave it standing in its factory
		SetStates(unitID)
		if cloaksWhenFinished[unitDefID] then
			spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, 1, 0)
		end
	end
end

function gadget:UnitGiven(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		SetStates(unitID)
		spGiveOrderToUnit(unitID, CMD_REPEAT, 0, 0)
	end
end

function gadget:UnitDestroyed(_, unitDefID, unitTeam, _, attackerDefID, attackerTeam)
	if canFly[attackerDefID] and SimpleFactories[unitTeam] and allyTeamOf[attackerTeam] ~= allyTeamOf[unitTeam] then
		-- MetaUnitRemoved comes first and has taken a lost turret off the count.
		AnswerAirAttack(unitTeam, SimpleAntiAirTurretDefs[unitDefID] and 1 or 0)
	end
end

function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	AddUnit(unitID, unitDefID, unitTeam)
end

function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	CountCommander(unitDefID, unitTeam, -1)
	if SimpleFactories[unitTeam] then
		CountUnit(unitDefID, unitTeam, -1)
		ForgetUnit(unitID)
		local waiting = firstOrders.waiting[unitTeam]
		if waiting then
			waiting[unitID] = nil
		end
	end
end

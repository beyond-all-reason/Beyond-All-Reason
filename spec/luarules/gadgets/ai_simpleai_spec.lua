local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/ai_simpleai.lua"
local SLOT_FRAMES = 15
local ENEMY_TEAM = 20

local COMMANDER, CONSTRUCTOR, FACTORY, TANK = 1, 2, 3, 4
local MEX, SOLAR, GEO, TIDAL = 5, 6, 7, 8
local CONVERTER, TURRET, TORPEDO_LAUNCHER, RADAR = 9, 10, 11, 12
local PLANE, SILO, DRONE, RESURRECTOR, MISSILE_TANK = 14, 15, 16, 17, 18
local NANO_TURRET, ADVANCED_MEX, ANTINUKE_TRUCK, SPY = 19, 20, 21, 22
local ARTILLERY, SUBMARINE = 23, 28
local ANTI_AIR, SECOND_ANTI_AIR, THIRD_ANTI_AIR, FLOATING_ANTI_AIR = 24, 25, 26, 27

local CMD = { MOVE = 10, FIGHT = 16, RECLAIM = 90, REPAIR = 40, FIRE_STATE = 45, MOVE_STATE = 50, ATTACK = 20 }
CMD.STOP, CMD.INSERT, CMD.MANUALFIRE, CMD.DGUN, CMD.REPEAT = 0, 1, 105, 105, 115
CMD.OPT_SHIFT, CMD.OPT_CTRL, CMD.OPT_ALT = 32, 64, 128
local WANT_CLOAK = 37382
---@type table<integer, boolean>
local STATE_COMMANDS = { [CMD.FIRE_STATE] = true, [CMD.MOVE_STATE] = true, [CMD.REPEAT] = true, [WANT_CLOAK] = true }

local function unitDef(name, fields)
	local def = {
		name = name,
		xsize = 4,
		zsize = 4,
		customParams = {},
		modCategories = { notsub = true },
		weapons = {},
		buildOptions = {},
		transportCapacity = 0,
		metalStorage = 0,
		energyStorage = 0,
		extractsMetal = 0,
		energyMake = 0,
		windGenerator = 0,
		tidalGenerator = 0,
		maxWeaponRange = 0,
		buildDistance = 128,
		minWaterDepth = -10e6,
		maxWaterDepth = 10e6,
	}
	for key, value in pairs(fields) do
		def[key] = value
	end
	return def
end

local function buildingDef(name, fields)
	local def = unitDef(name, fields)
	def.isBuilding, def.isImmobile = true, true
	return def
end

local EVERY_BUILDING = { FACTORY, MEX, SOLAR, GEO, TIDAL, CONVERTER, TURRET, TORPEDO_LAUNCHER, RADAR }
local UNIT_DEFS = {
	[COMMANDER] = unitDef("com", {
		canMove = true,
		isBuilder = true,
		buildOptions = EVERY_BUILDING,
		customParams = { iscommander = true },
		weapons = { { weaponDef = 2 } },
		canManualFire = true,
	}),
	[CONSTRUCTOR] = unitDef("con", { canMove = true, isBuilder = true, buildOptions = EVERY_BUILDING }),
	[FACTORY] = buildingDef("lab", { isFactory = true, buildOptions = { CONSTRUCTOR, TANK } }),
	[TANK] = unitDef("tank", { canMove = true, weapons = { { weaponDef = 1 } } }),
	[MEX] = buildingDef("mex", { extractsMetal = 0.001 }),
	[SOLAR] = buildingDef("solar", { energyMake = 20 }),
	[GEO] = buildingDef("geo", { energyMake = 300, needGeo = true }),
	[TIDAL] = buildingDef("tidal", { tidalGenerator = 1, minWaterDepth = 20 }),
	[CONVERTER] = buildingDef("conv", { customParams = { energyconv_capacity = 70, energyconv_efficiency = 0.01 } }),
	[TURRET] = buildingDef("llt", { weapons = { { weaponDef = 1 } } }),
	[TORPEDO_LAUNCHER] = buildingDef("legctl", { weapons = { { weaponDef = 1 } } }),
	[RADAR] = buildingDef("rad", {}),
	[PLANE] = unitDef("plane", { canMove = true, canFly = true }),
	[SILO] = buildingDef("silo", { weapons = { { weaponDef = 3 } } }),
	[DRONE] = unitDef("drone", { canMove = true, canFly = true, customParams = { drone = 1 } }),
	[RESURRECTOR] = unitDef("rectr", { canMove = true, isBuilder = true, canResurrect = true }),
	[MISSILE_TANK] = unitDef("mtank", { canMove = true, weapons = { { weaponDef = 2 } }, canManualFire = true }),
	[NANO_TURRET] = unitDef("nanotc", { isImmobile = true, isBuilder = true, customParams = { isnanoturret = true } }),
	[ADVANCED_MEX] = buildingDef("moho", { extractsMetal = 0.004 }),
	[ANTINUKE_TRUCK] = unitDef("scab", { canMove = true, weapons = { { weaponDef = 4 } } }),
	[SPY] = unitDef("spy", { canMove = true, isBuilder = true, weapons = { { weaponDef = 1 } } }),
	[ARTILLERY] = unitDef("art", { canMove = true, weapons = { { weaponDef = 1 } }, maxWeaponRange = 1200 }),
	[SUBMARINE] = unitDef("sub", { canMove = true, weapons = { { weaponDef = 1 } }, modCategories = {} }),
}
for i, unitDefID in ipairs({ ANTI_AIR, SECOND_ANTI_AIR, THIRD_ANTI_AIR, FLOATING_ANTI_AIR }) do
	local floats = unitDefID == FLOATING_ANTI_AIR
	UNIT_DEFS[unitDefID] = buildingDef("aa" .. i, {
		weapons = { { weaponDef = 1 } },
		customParams = { unitgroup = "aa" },
		minWaterDepth = floats and 2 or nil,
		maxWaterDepth = not floats and 0 or nil,
	})
end
local WEAPON_DEFS = {
	{ range = 300, reload = 1, interceptor = 0 },
	{ range = 250, reload = 1, interceptor = 0, manualFire = true },
	{ range = 9000, reload = 30, interceptor = 0, manualFire = true, stockpile = true, damageAreaOfEffect = 640 },
	{ range = 2000, reload = 1, interceptor = 1, stockpile = true },
}

---@class SimpleAISpecUnit
---@field defID integer
---@field team integer
---@field x number
---@field y number? 50 by default, the height of the ground
---@field z number
---@field commands integer?
---@field currentCommand integer? the first of the commands, when it was ordered here
---@field currentParams number[]? of that command
---@field nextCommand integer? the second of the commands, when it was ordered here
---@field nextParams number[]? of that command
---@field isWorking boolean? builds, repairs or reclaims
---@field isDisabled boolean? under construction, paralysed or transported
---@field queue integer? units a factory has yet to build
---@field stockpile integer? missiles of a launcher, 1 by default
---@field dead boolean? in its death animation
---@field health number? of 100
---@field attacker integer? the last unit that hit it
---@field hiddenFrom integer? the ally team that has it on radar only
---@field unseen boolean? neither in sight nor on radar of its enemies

---@class SimpleAISpecWorld
---@field synced boolean
---@field units table<integer, SimpleAISpecUnit>
---@field aiTeams integer
---@field allyTeams table<integer, integer> teamID -> allyTeamID; the AI teams are allies by default
---@field humanTeam integer? one of the AI teams that a human plays instead
---@field modOptions table
---@field luaAI string the AI that plays them
---@field metal number share of the storage
---@field energy number share of the storage
---@field resourcesSet table<string, number> "m" or "e" -> the last amount set, which does not change the shares
---@field groundHeight number
---@field minHeight number
---@field metalSpots table[]|false false on a metal map
---@field waterlevel number how far the ground sank after the metal spots were listed
---@field ledgeFromX number from this x on the ground is higher
---@field ledgeFromZ number from this z on the ground is higher
---@field ledgeHeight number by this much
---@field blockedUntilX number building positions with a lower x are not free
---@field unplaceableDef integer? a building that fits nowhere
---@field blockedDefs table<integer, integer> def -> builder def that GG.BuildBlocking refuses it to, on team 0
---@field windMax number the minimum is 0
---@field ordersKeepBusy boolean given orders other than states count as commands until a stop
---@field unitDefs table<integer, table>
---@field random fun(low: integer, high: integer): integer
---@field orders { unitID: integer, cmdID: integer, params: table, options: any }[]
---@field ringQueries number[] radius of each circle a builder searched
---@field mexQueries integer
---@field enemy integer? the only unit that counts as an enemy
---@field visits table<integer, integer> unitID -> times an army unit looked for enemies
---@field visitCount integer sum of visits
---@field queries integer calls about one unit other than its def

---@return SimpleAISpecWorld
local function newWorld(fields)
	local world = {
		synced = true,
		units = {},
		aiTeams = 1,
		allyTeams = {},
		modOptions = {},
		luaAI = "SimpleAI",
		metal = 0.5,
		energy = 0.8,
		resourcesSet = {},
		groundHeight = 50,
		minHeight = 10,
		metalSpots = {},
		waterlevel = 0,
		ledgeFromX = math.huge,
		ledgeFromZ = math.huge,
		ledgeHeight = 100,
		blockedUntilX = 0,
		blockedDefs = {},
		windMax = 20,
		ordersKeepBusy = false,
		unitDefs = UNIT_DEFS,
		random = math.random,
		orders = {},
		ringQueries = {},
		mexQueries = 0,
		visits = {},
		visitCount = 0,
		queries = 0,
	}
	for key, value in pairs(fields or {}) do
		world[key] = value
	end
	return world
end

---@param world SimpleAISpecWorld
local function loadGadget(world)
	local function unitIDsWhere(test)
		local unitIDs = {}
		for unitID, unit in pairs(world.units) do
			if test(unit) then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		table.sort(unitIDs)
		return unitIDs
	end

	-- The engine raises when the unitID is no number.
	local function checkUnitID(unitID)
		assert(type(unitID) == "number", "asked about no unit")
	end

	-- A read of one property of a unit, nil once the unit is gone.
	local function reader(read)
		return function(unitID, ...)
			checkUnitID(unitID)
			world.queries = world.queries + 1
			local unit = world.units[unitID]
			if unit then
				return read(unit, ...)
			end
		end
	end

	local function always()
		return true
	end

	local function allyTeamOf(teamID)
		return world.allyTeams[teamID] or (teamID == ENEMY_TEAM and 1 or 0)
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return world.synced
			end,
		},
		tracy = { ZoneBeginN = function() end, ZoneEnd = function() end },
		includes = {
			["luarules/gadgets/include/position_checks.lua"] = { FlatAreaCheck = always, OccupancyCheck = always },
		},
		GG = {
			resource_spot_finder = { metalSpotsList = world.metalSpots },
			BuildBlocking = {
				IsUnitBlocked = function(unitDefID, teamID, builderDefID)
					return teamID == 0 and builderDefID ~= nil and world.blockedDefs[unitDefID] == builderDefID
				end,
			},
		},
		BAR = {},
		UnitDefs = world.unitDefs,
		WeaponDefs = WEAPON_DEFS,
		CMD = CMD,
		GameCMD = { WANT_CLOAK = WANT_CLOAK },
		Game = { gameShortName = "BYAR", mapSizeX = 8192, mapSizeZ = 8192, windMin = 0, windMax = world.windMax },
		math = {
			random = function(low, high)
				assert(low <= high, "empty interval")
				return world.random(low, high)
			end,
			clamp = function(value, low, high)
				return math.min(math.max(value, low), high)
			end,
		},
		Spring = {
			GetTeamList = function()
				local teams = { ENEMY_TEAM }
				for teamID = 0, world.aiTeams - 1 do
					teams[#teams + 1] = teamID
				end
				return teams
			end,
			GetTeamLuaAI = function(teamID)
				return teamID ~= ENEMY_TEAM and teamID ~= world.humanTeam and world.luaAI or ""
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, true, "", allyTeamOf(teamID)
			end,
			GetTeamAllyTeamID = allyTeamOf,
			GetModOptions = function()
				return world.modOptions
			end,
			GetGroundExtremes = function()
				return world.minHeight, 100, world.minHeight, 100
			end,
			GetGroundHeight = function(x, z)
				for _, spot in ipairs(world.metalSpots or {}) do
					if spot.x == x and spot.z == z then
						return spot.y - world.waterlevel
					end
				end
				local isOnLedge = x >= world.ledgeFromX or z >= world.ledgeFromZ
				return world.groundHeight + (isOnLedge and world.ledgeHeight or 0)
			end,
			GetTeamResources = function(_, resource)
				return world[resource] * 1000, 1000
			end,
			SetTeamResource = function(_, resource, amount)
				world.resourcesSet[resource] = amount
			end,
			GetTeamUnits = function(teamID)
				return unitIDsWhere(function(unit)
					return unit.team == teamID
				end)
			end,
			GetAllUnits = function()
				return unitIDsWhere(always)
			end,
			GetUnitsInCylinder = function(x, z, radius, teamID)
				if radius == 128 then
					world.mexQueries = world.mexQueries + 1
				else
					world.ringQueries[#world.ringQueries + 1] = radius
				end
				return unitIDsWhere(function(unit)
					return (not teamID or unit.team == teamID) and (unit.x - x) ^ 2 + (unit.z - z) ^ 2 <= radius ^ 2
				end)
			end,
			GetUnitsInRectangle = function(x1, z1, x2, z2)
				return unitIDsWhere(function(unit)
					return unit.x >= x1 and unit.x <= x2 and unit.z >= z1 and unit.z <= z2
				end)
			end,
			GetGroundInfo = function()
				return 0, "metal", 1
			end,
			TestBuildOrder = function(defID, x, _, z)
				if x < world.blockedUntilX or defID == world.unplaceableDef then
					return 0
				end
				local mobiles = unitIDsWhere(function(unit)
					local canMove = world.unitDefs[unit.defID].canMove
					return canMove and math.abs(unit.x - x) < 32 and math.abs(unit.z - z) < 32
				end)
				return #mobiles > 0 and 1 or 2
			end,
			GetUnitDefID = function(unitID)
				checkUnitID(unitID)
				return world.units[unitID] and world.units[unitID].defID
			end,
			GetUnitIsDead = reader(function(unit)
				return unit.dead or false
			end),
			GetUnitTeam = reader(function(unit)
				return unit.team
			end),
			GetUnitAllyTeam = reader(function(unit)
				return allyTeamOf(unit.team)
			end),
			IsUnitInLos = reader(function(unit, allyTeamID)
				return not unit.unseen and unit.hiddenFrom ~= allyTeamID
			end),
			GetUnitLastAttacker = reader(function(unit)
				return world.units[unit.attacker] and unit.attacker
			end),
			GetUnitCurrentCommand = reader(function(unit, index)
				local cmdID, params = unit.currentCommand, unit.currentParams
				if index == 2 then
					cmdID, params = unit.nextCommand, unit.nextParams
				end
				if (unit.commands or 0) >= (index or 1) and cmdID then
					return cmdID, 0, 1, unpack(params)
				end
			end),
			GetUnitWorkerTask = reader(function(unit)
				if unit.isWorking then
					return CMD.REPAIR, 1
				end
			end),
			GetUnitIsStunned = reader(function(unit)
				return unit.isDisabled or false
			end),
			GetUnitStockpile = reader(function(unit)
				for _, weapon in ipairs(world.unitDefs[unit.defID].weapons) do
					if WEAPON_DEFS[weapon.weaponDef].stockpile then
						return unit.stockpile or 1, 0, 0
					end
				end
			end),
			GetUnitPosition = reader(function(unit)
				return unit.x, unit.y or 50, unit.z
			end),
			GetUnitHealth = reader(function(unit)
				return unit.health or 100, 100
			end),
			GetUnitCommandCount = reader(function(unit)
				return unit.commands or 0
			end),
			GetUnitNearestEnemy = function(unitID, range, useLOS)
				local unit = assert(world.units[unitID], "asked about a unit that is gone")
				world.visits[unitID] = (world.visits[unitID] or 0) + 1
				world.visitCount = world.visitCount + 1
				local enemy = world.enemy and world.units[world.enemy]
				if enemy and enemy.unseen and useLOS ~= false then
					return
				end
				if enemy and (enemy.x - unit.x) ^ 2 + (enemy.z - unit.z) ^ 2 <= range ^ 2 then
					return world.enemy
				end
			end,
			GetFactoryCommandCount = reader(function(unit)
				if world.unitDefs[unit.defID].isFactory then
					return unit.queue or 0
				end
			end),
			GiveOrderToUnit = function(unitID, cmdID, params, options)
				params = type(params) == "table" and { unpack(params) } or { params }
				world.orders[#world.orders + 1] = { unitID = unitID, cmdID = cmdID, params = params, options = options }
				local unit = world.units[unitID]
				if cmdID == CMD.STOP then
					unit.commands = 0
				elseif world.ordersKeepBusy and not STATE_COMMANDS[cmdID] then
					unit.commands = (unit.commands or 0) + 1
					local isInsert = cmdID == CMD.INSERT
					if options ~= CMD.OPT_SHIFT or unit.commands == 1 then
						unit.nextCommand = isInsert and unit.currentCommand or nil
						unit.nextParams = unit.currentParams
						unit.currentCommand = isInsert and params[2] or cmdID
						unit.currentParams = isInsert and { unpack(params, 4) } or params
					elseif not unit.nextCommand then
						unit.nextCommand, unit.nextParams = cmdID, params
					end
				end
			end,
		},
	})
	local loaded = SpecEnv.include(env, GADGET_PATH)
	if world.synced then
		env.gadget:Initialize()
	end
	return env.gadget, loaded
end

---@param world SimpleAISpecWorld
local function addUnit(world, unitID, defID, team, x, z)
	world.units[unitID] = { defID = defID, team = team, x = x or 4000, z = z or 4000 }
end

---Gives the world definitions of its own, in which the constructor has these build options.
---@param world SimpleAISpecWorld
local function setConstructorOptions(world, buildOptions)
	local unitDefs = table.shallowCopy(world.unitDefs) ---@type table<integer, table>
	unitDefs[CONSTRUCTOR] = unitDef("con", { canMove = true, isBuilder = true, buildOptions = buildOptions })
	world.unitDefs = unitDefs
end

---@return integer[] visitsPerFrame first..last
local function runFrames(gadget, world, first, last)
	local perFrame = {}
	for frame = first, last do
		local before = world.visitCount
		gadget:GameFrame(frame)
		perFrame[#perFrame + 1] = world.visitCount - before
	end
	return perFrame
end

---One turn of a game with one SimpleAI.
local function runTurn(gadget, turn)
	for frame = (turn - 1) * SLOT_FRAMES, turn * SLOT_FRAMES - 1 do
		gadget:GameFrame(frame)
	end
end

local function ordersOf(world, cmdID)
	local found = {}
	for _, order in ipairs(world.orders) do
		if order.cmdID == cmdID then
			found[#found + 1] = order
		end
	end
	return found
end

local function buildOrders(world, defID)
	return ordersOf(world, -defID)
end

-- Every roll gives the project roll its value; draws over other ranges take their lowest value.
local function projectRoll(value)
	return function(low, high)
		return low == 0 and high == 20 and value or low
	end
end

-- Every project roll is a high one, which leads to no factory; the other draws are random.
local function highProjectRoll(low, high)
	return low == 0 and high == 20 and high or math.random(low, high)
end

-- Picks from a list go through it in order.
local function cyclingPicks()
	local pick = 0 ---@type number
	return function(low, high)
		if low ~= 1 then
			return low
		end
		pick = pick % high + 1
		return pick
	end
end

describe("SimpleAI turns", function()
	for _, aiTeams in ipairs({ 1, 8 }) do
		it("visits each of 2000 units per team once per turn, spread over its frames, with AIs: " .. aiTeams, function()
			local world = newWorld({ aiTeams = aiTeams })
			for i = 0, aiTeams * 2000 - 1 do
				addUnit(world, i + 1, TANK, i % aiTeams)
			end
			local gadget = loadGadget(world)

			-- Outside the frames in which idle units also look across the whole map.
			local round = SLOT_FRAMES * aiTeams
			local first = 2 * round
			local perFrame = runFrames(gadget, world, first, first + round - 1)

			assert.are.equal(math.ceil(2000 / SLOT_FRAMES), math.max(unpack(perFrame)))
			for unitID = 1, aiTeams * 2000 do
				assert.are.equal(1, world.visits[unitID])
			end
		end)
	end

	it("skips units that died or changed team during the turn", function()
		local world = newWorld()
		for unitID = 1, 30 do
			addUnit(world, unitID, TANK, 0)
		end
		local gadget = loadGadget(world)
		runFrames(gadget, world, 30, 34)
		local dead, taken = 0, 0
		for unitID = 1, 30 do
			if not world.visits[unitID] then
				dead, taken = taken, unitID
			end
		end
		world.units[dead] = nil
		world.units[taken].team = ENEMY_TEAM
		runFrames(gadget, world, 35, 44)

		for unitID = 1, 30 do
			assert.are.equal((unitID ~= dead and unitID ~= taken) and 1 or nil, world.visits[unitID])
		end
	end)

	it("leaves units created during the turn for the next one", function()
		local world = newWorld()
		addUnit(world, 1, TANK, 0)
		local gadget = loadGadget(world)
		runFrames(gadget, world, 30, 35)
		addUnit(world, 2, TANK, 0)
		runFrames(gadget, world, 36, 44)
		assert.is_nil(world.visits[2])
		runFrames(gadget, world, 45, 59)
		assert.are.equal(1, world.visits[2])
	end)

	it("asks about none of the buildings that take no orders, except the one that looks for aircraft", function()
		local world = newWorld()
		for unitID, defID in ipairs({ MEX, SOLAR, TURRET, RADAR }) do
			addUnit(world, unitID, defID, 0)
		end
		local gadget = loadGadget(world)
		world.queries = 0
		runTurn(gadget, 1)
		assert.are.equal(1, world.queries)
	end)

	it("passes over a team without units", function()
		local world = newWorld({ aiTeams = 2 })
		addUnit(world, 1, TANK, 1)
		local gadget = loadGadget(world)
		runTurn(gadget, 3)
		runTurn(gadget, 4)
		assert.are.same({ 1 }, world.visits)
	end)

	it("asks to be unloaded in the unsynced state without reading the unit definitions", function()
		local _, loaded = loadGadget(newWorld({ synced = false, unitDefs = false }))
		assert.is_false(loaded)
	end)
end)

describe("SimpleAI builders", function()
	it("order one extractor, on the closest free spot, looked up once", function()
		local world = newWorld({
			metal = 0.1,
			random = projectRoll(20),
			metalSpots = { { x = 4500, y = 50, z = 4000 }, { x = 4200, y = 50, z = 4000 } },
		})
		addUnit(world, 1, CONSTRUCTOR, 0)
		runTurn(loadGadget(world), 1)
		local orders = buildOrders(world, MEX)
		assert.are.equal(1, #orders)
		assert.are.same({ 4200, 50, 4000, 0 }, orders[1].params)
		assert.are.equal(CMD.OPT_SHIFT, orders[1].options)
		assert.are.equal(2, world.mexQueries)

		local corners = {}
		for i, order in ipairs(buildOrders(world, TURRET)) do
			corners[i] = order.params
		end
		assert.are.same(
			{ { 4300, 50, 4100, 0 }, { 4300, 50, 3900, 0 }, { 4100, 50, 4100, 0 }, { 4100, 50, 3900, 0 } },
			corners
		)
	end)

	for roll, lookups in pairs({ [20] = 0, [1] = 1 }) do
		it("look for a metal spot only when a project needs one, with roll: " .. roll, function()
			local world = newWorld({ random = projectRoll(roll), metalSpots = { { x = 4200, y = 50, z = 4000 } } })
			addUnit(world, 1, SOLAR, 0)
			addUnit(world, 2, CONSTRUCTOR, 0)
			runTurn(loadGadget(world), 1)
			assert.are.equal(lookups, world.mexQueries)
			assert.are.equal(lookups, #buildOrders(world, MEX))
		end)
	end

	it("try another project after finding no building position", function()
		local rolls = { 0, 20 }
		local world = newWorld({
			metal = 0.1,
			blockedUntilX = 4200,
			metalSpots = { { x = 4200, y = 50, z = 4000 } },
			random = function(low, high)
				return low == 0 and high == 20 and table.remove(rolls, 1) or low
			end,
		})
		addUnit(world, 1, CONSTRUCTOR, 0)
		addUnit(world, 2, SOLAR, 0)
		runTurn(loadGadget(world), 1)
		assert.are.equal(0, #buildOrders(world, SOLAR))
		assert.are.equal(1, #buildOrders(world, MEX))
	end)

	it("find their own building at once among 200 units of another team", function()
		local world = newWorld({ energy = 0.1, random = projectRoll(20) })
		for unitID = 1, 200 do
			addUnit(world, unitID, SOLAR, ENEMY_TEAM, 4200)
		end
		addUnit(world, 201, SOLAR, 0)
		addUnit(world, 202, CONSTRUCTOR, 0)
		runTurn(loadGadget(world), 1)
		local orders = buildOrders(world, SOLAR)
		assert.are.equal(1, #orders)
		assert.are.same({ 4000, 50, 4096, 0 }, orders[1].params)
	end)

	it("keep a building clear of a unit close to its position", function()
		local world = newWorld({ energy = 0.1, random = projectRoll(20) })
		addUnit(world, 1, SOLAR, 0)
		addUnit(world, 2, CONSTRUCTOR, 0)
		addUnit(world, 3, TANK, ENEMY_TEAM, 4040, 4096)
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		assert.are.equal(0, #buildOrders(world, SOLAR))
		world.units[3] = nil
		runTurn(gadget, 2)
		assert.are.same({ 4000, 50, 4096, 0 }, buildOrders(world, SOLAR)[1].params)
	end)

	it("search five circles per visit, further out after a failed search, and start over after the last", function()
		local world = newWorld({ blockedUntilX = math.huge, energy = 0.1 })
		addUnit(world, 1, CONSTRUCTOR, 0)
		addUnit(world, 2, SOLAR, 0)
		local gadget = loadGadget(world)
		for turn, first in ipairs({ 300, 1800, 3300, 4800, 300 }) do
			world.ringQueries = {}
			runTurn(gadget, turn)
			assert.are.same({ first, first + 300, first + 600, first + 900, first + 1200 }, world.ringQueries)
		end
	end)

	it("leave a full base next to them for a free place further away", function()
		local world = newWorld({ blockedUntilX = 5500, energy = 0.1, random = highProjectRoll })
		addUnit(world, 1, CONSTRUCTOR, 0, 4000)
		addUnit(world, 2, SOLAR, 0, 4000)
		for unitID = 3, 12 do
			addUnit(world, unitID, SOLAR, 0, 6000)
		end
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		assert.are.equal(0, #buildOrders(world, SOLAR))
		runTurn(gadget, 2)
		assert.are.equal(1, #buildOrders(world, SOLAR))
	end)

	it("reach a base far away over several visits", function()
		local world = newWorld({ energy = 0.1, random = highProjectRoll })
		addUnit(world, 1, CONSTRUCTOR, 0, 1000, 1000)
		for unitID = 2, 10 do
			addUnit(world, unitID, SOLAR, 0, 5000, 1000)
		end
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		runTurn(gadget, 2)
		assert.are.equal(0, #buildOrders(world, SOLAR))
		assert.are.equal(3000, world.ringQueries[#world.ringQueries])
		runTurn(gadget, 3)
		assert.are.equal(1, #buildOrders(world, SOLAR))
		assert.are.equal(4200, world.ringQueries[#world.ringQueries])

		world.ringQueries = {}
		runTurn(gadget, 4)
		assert.are.equal(300, world.ringQueries[1])
	end)

	it("never pick geothermals, water buildings on a dry map or torpedo launchers", function()
		local world = newWorld({ energy = 0.1 })
		addUnit(world, 1, CONSTRUCTOR, 0)
		addUnit(world, 2, SOLAR, 0)
		local gadget = loadGadget(world)
		for turn = 1, 200 do
			world.energy = turn % 2 == 0 and 0.1 or 0.8
			runTurn(gadget, turn)
		end
		assert.is_true(#buildOrders(world, SOLAR) > 0)
		assert.is_true(#buildOrders(world, TURRET) > 0)
		assert.are.equal(0, #buildOrders(world, GEO))
		assert.are.equal(0, #buildOrders(world, TIDAL))
		assert.are.equal(0, #buildOrders(world, TORPEDO_LAUNCHER))
	end)

	it("never pick a unit on the list of bad units", function()
		local names = { "armdl", "cordl", "legctl", "armtl" }
		local world = newWorld({ unitDefs = table.shallowCopy(UNIT_DEFS) })
		local buildOptions = {}
		for i, name in ipairs(names) do
			buildOptions[i] = 20 + i
			world.unitDefs[20 + i] = buildingDef(name, { weapons = { { weaponDef = 1 } } })
		end
		setConstructorOptions(world, buildOptions)
		addUnit(world, 1, CONSTRUCTOR, 0)
		addUnit(world, 2, SOLAR, 0)
		local gadget = loadGadget(world)
		for turn = 1, 200 do
			runTurn(gadget, turn)
		end

		local ordered = {}
		for i, name in ipairs(names) do
			ordered[name] = #buildOrders(world, buildOptions[i]) > 0
		end
		assert.are.same({ armdl = false, cordl = false, legctl = false, armtl = true }, ordered)
	end)

	it("pick water buildings on a map with water", function()
		local world = newWorld({ energy = 0.1, minHeight = -100 })
		addUnit(world, 1, CONSTRUCTOR, 0)
		addUnit(world, 2, SOLAR, 0)
		local gadget = loadGadget(world)
		for turn = 1, 50 do
			runTurn(gadget, turn)
		end
		assert.is_true(#buildOrders(world, TIDAL) > 0)
	end)

	for cause, case in pairs({
		["a modoption"] = { def = { customParams = { modoption_blocked = true } } },
		["a unit limit of 0"] = { def = { maxThisUnit = 0 } },
		["a limit of 0 in its definition"] = { def = { customParams = { maxthisunit = "0" } } },
		["too little wind"] = { def = { windGenerator = 1 }, windMax = 9 },
		["its storage of metal"] = { def = { metalStorage = 1000 } },
		["its storage of energy"] = { def = { energyStorage = 1000 } },
	}) do
		it("pass over a building ruled out by " .. cause, function()
			local BLOCKED = 13
			local world = newWorld({ windMax = case.windMax })
			world.random = function(low, high)
				return (low == 1 or high == 20) and high or low -- the last entry of every list
			end
			setConstructorOptions(world, { RADAR, BLOCKED })
			world.unitDefs[BLOCKED] = buildingDef("blocked", case.def)
			addUnit(world, 1, CONSTRUCTOR, 0)
			addUnit(world, 2, FACTORY, 0)
			runTurn(loadGadget(world), 1)
			assert.are.equal(0, #buildOrders(world, BLOCKED))
			assert.are.equal(1, #buildOrders(world, RADAR))
		end)
	end

	for cause, block in pairs({
		["for the whole game"] = function(world)
			world.unitDefs = table.shallowCopy(UNIT_DEFS)
			world.unitDefs[MEX] =
				buildingDef("mex", { extractsMetal = 0.001, customParams = { modoption_blocked = true } })
		end,
		["for its team at the moment"] = function(world)
			world.blockedDefs[MEX] = COMMANDER
		end,
	}) do
		it("go on with other projects when a commander's extractors are blocked " .. cause, function()
			local world = newWorld({ random = projectRoll(20), metalSpots = { { x = 4200, y = 50, z = 4000 } } })
			block(world)
			addUnit(world, 1, SOLAR, 0)
			addUnit(world, 2, COMMANDER, 0)
			runTurn(loadGadget(world), 1)
			assert.are.equal(0, #buildOrders(world, MEX))
			assert.are.equal(1, #buildOrders(world, FACTORY))
		end)
	end

	it("put a turret only at the corners of an extractor whose roll is 0", function()
		local rolls = { 1, 0, 2, 3, 1 } -- the third one is the facing of the turret
		local world = newWorld({
			metal = 0.1,
			metalSpots = { { x = 4200, y = 50, z = 4000 } },
			random = function(low, high)
				return low == 0 and (high == 3 and table.remove(rolls, 1) or high == 20 and high) or low
			end,
		})
		addUnit(world, 1, CONSTRUCTOR, 0)
		runTurn(loadGadget(world), 1)
		assert.are.equal(1, #buildOrders(world, MEX))
		local turrets = buildOrders(world, TURRET)
		assert.are.equal(1, #turrets)
		assert.are.same({ 4300, 50, 3900, 2 }, turrets[1].params)
	end)

	for name, case in pairs({
		["a generator below three quarters of the energy"] = { energy = 0.74, expected = SOLAR },
		["no generator from there on"] = { energy = 0.75, expected = RADAR },
		["a generator on one roll at any energy"] = { energy = 0.8, roll = 0, expected = SOLAR },
		["a converter with little metal and much energy"] = { metal = 0.29, energy = 0.9, expected = CONVERTER },
		["a converter on one roll with any resources"] = { roll = 1, expected = CONVERTER },
		["no converter when a commander has a free metal spot"] = {
			defID = COMMANDER,
			metal = 0.1,
			energy = 0.9,
			spotX = 4500,
			expected = RADAR,
		},
	}) do
		it("order " .. name, function()
			local world = newWorld({
				metal = case.metal,
				energy = case.energy,
				random = projectRoll(case.roll or 20),
				metalSpots = { case.spotX and { x = case.spotX, y = 50, z = 4000 } },
			})
			addUnit(world, 1, FACTORY, 0)
			addUnit(world, 2, case.defID or CONSTRUCTOR, 0)
			for unitID = 3, 5 do
				addUnit(world, unitID, MEX, 0, 1000)
			end
			runTurn(loadGadget(world), 1)
			for _, defID in ipairs({ SOLAR, CONVERTER, RADAR }) do
				assert.are.equal(defID == case.expected and 1 or 0, #buildOrders(world, defID))
			end
		end)
	end

	for name, case in pairs({
		["a commander with enough extractors and a free spot"] = { defID = COMMANDER, energy = 0.8, spotX = 4500 },
		["a constructor without a free spot"] = { energy = 0.8 },
		["a constructor that can build no converter"] = { energy = 0.9, options = { SOLAR, RADAR } },
		["a constructor that can build no generator"] = { energy = 0.1, options = { RADAR } },
	}) do
		it("give " .. name .. " another project while resources are low", function()
			local world = newWorld({
				metal = 0.1,
				energy = case.energy,
				metalSpots = { case.spotX and { x = case.spotX, y = 50, z = 4000 } },
				random = projectRoll(20),
			})
			setConstructorOptions(world, case.options or EVERY_BUILDING)
			addUnit(world, 1, FACTORY, 0)
			addUnit(world, 2, case.defID or CONSTRUCTOR, 0)
			for unitID = 3, 5 do
				addUnit(world, unitID, MEX, 0, 1000)
			end
			runTurn(loadGadget(world), 1)
			assert.are.equal(1, #buildOrders(world, RADAR))
		end)
	end

	for name, case in pairs({
		["that is too deep"] = { mex = { extractsMetal = 0.001, maxWaterDepth = 20 }, nearY = -100, expected = 4500 },
		["that is too shallow"] = { mex = { extractsMetal = 0.001, minWaterDepth = 15 }, farY = -50, expected = 4500 },
		["that a changed water level made too deep, but not one it made deep enough"] = {
			mex = { extractsMetal = 0.001, minWaterDepth = 15, maxWaterDepth = 60 },
			nearY = -50,
			farY = 10,
			waterlevel = 30,
			expected = 4500,
		},
		["that is blocked"] = { blockedUntilX = 4300, expected = 4500 },
		["with an extractor, but not one with a tank"] = { nearUnit = MEX, farUnit = TANK, expected = 4500 },
	}) do
		it("pass over a metal spot " .. name, function()
			local world = newWorld({
				metal = 0.1,
				minHeight = -100,
				waterlevel = case.waterlevel,
				blockedUntilX = case.blockedUntilX,
				random = projectRoll(20),
				metalSpots = {
					{ x = 4200, y = case.nearY or 50, z = 4000 },
					{ x = 4500, y = case.farY or 50, z = 4000 },
				},
				unitDefs = table.shallowCopy(UNIT_DEFS),
			})
			world.unitDefs[MEX] = case.mex and buildingDef("mex", case.mex) or UNIT_DEFS[MEX]
			addUnit(world, 1, CONSTRUCTOR, 0)
			if case.nearUnit then
				addUnit(world, 2, case.nearUnit, ENEMY_TEAM, 4200)
				addUnit(world, 3, case.farUnit, ENEMY_TEAM, 4500)
			end
			runTurn(loadGadget(world), 1)
			local orders = buildOrders(world, MEX)
			assert.are.equal(1, #orders)
			assert.are.equal(case.expected, orders[1].params[1])
		end)
	end

	for name, case in pairs({
		["the next one"] = { farX = 4500, expected = { 4200, 4500, 4200 } },
		["the next one, also by a commander"] = { defID = COMMANDER, farX = 4500, expected = { 4200, 4500, 4200 } },
		["another project once"] = { expected = { 4200, false, 4200 } },
		["the same one when it was given to a lost unit with the same ID"] = {
			farX = 4500,
			lost = true,
			expected = { 4200, 4200, 4200 },
		},
	}) do
		it("follow an order for a metal spot that came to nothing with " .. name, function()
			local world = newWorld({
				metal = 0.1,
				random = projectRoll(20),
				metalSpots = { { x = 4200, y = 50, z = 4000 }, case.farX and { x = case.farX, y = 50, z = 4000 } },
			})
			addUnit(world, 1, case.defID or CONSTRUCTOR, 0)
			local gadget = loadGadget(world)
			local ordered = {}
			for turn = 1, 3 do
				world.orders = {}
				runTurn(gadget, turn)
				local order = buildOrders(world, MEX)[1]
				ordered[turn] = order and order.params[1] or false
				if case.lost then
					gadget:MetaUnitRemoved(1, CONSTRUCTOR, 0)
				end
			end
			assert.are.same(case.expected, ordered)
		end)
	end

	it("give up a metal spot for good when they get stuck on the way to it", function()
		local world = newWorld({
			metal = 0.1,
			random = projectRoll(20),
			metalSpots = { { x = 4200, y = 50, z = 4000 }, { x = 4500, y = 50, z = 4000 } },
			ordersKeepBusy = true,
		})
		addUnit(world, 1, FACTORY, 0)
		addUnit(world, 2, CONSTRUCTOR, 0)
		local gadget = loadGadget(world)
		local ordered = {}
		for turn = 1, 43 do
			world.orders = {}
			runTurn(gadget, turn)
			local order = buildOrders(world, MEX)[1] or buildOrders(world, RADAR)[1]
			ordered[#ordered + 1] = order and { turn, order.cmdID, order.params[1], #ordersOf(world, CMD.STOP) }
		end
		-- The wait of 300 frames starts in the turn after the order.
		assert.are.same({ { 1, -MEX, 4200, 0 }, { 22, -MEX, 4500, 1 }, { 43, -RADAR, 4000, 1 } }, ordered)

		gadget:MetaUnitRemoved(2, CONSTRUCTOR, 0) -- the next builder has the same ID
		world.orders, world.units[2].commands = {}, 0
		runTurn(gadget, 44)
		assert.are.equal(4200, buildOrders(world, MEX)[1].params[1])
	end)

	for name, case in pairs({
		["that stand without work"] = { stops = 1 },
		["that stand without work, also a commander"] = { defID = COMMANDER, stops = 1 },
		["but not those that work"] = { isWorking = true, stops = 0 },
		["that are pushed about in one place"] = { sway = 64, stops = 1 },
		["on their way to an extractor on a metal map"] = { cmdID = -MEX, stops = 1 },
		["but not those that move"] = { step = 65, stops = 0 },
		["but not those that creep along"] = { step = 3.25, stops = 0 },
		["but not those that creep along the other axis"] = { step = 3.25, axis = "z", stops = 0 },
		["but not those with another order"] = { cmdID = CMD.MOVE, stops = 0 },
	}) do
		it("end the build orders of builders " .. name, function()
			local world = newWorld()
			addUnit(world, 2, case.defID or CONSTRUCTOR, 0, 1000)
			local unit = world.units[2]
			unit.commands, unit.currentCommand, unit.currentParams = 1, case.cmdID or -SOLAR, { 6000, 50, 4000, 0 }
			unit.isWorking = case.isWorking
			local gadget = loadGadget(world)
			for turn = 1, 21 do
				assert.are.equal(0, #ordersOf(world, CMD.STOP))
				runTurn(gadget, turn)
				local axis = case.axis or "x"
				unit[axis] = unit[axis] + (case.step or 0) + (case.sway or 0) * (turn % 2 == 0 and -1 or 1)
			end
			assert.are.equal(case.stops, #ordersOf(world, CMD.STOP))
		end)
	end

	it("end a build order 300 frames after the builder came to a stop on its way", function()
		local world = newWorld()
		addUnit(world, 2, CONSTRUCTOR, 0, 1000)
		local unit = world.units[2]
		unit.commands, unit.currentCommand, unit.currentParams = 1, -SOLAR, { 6000, 50, 4000, 0 }
		local gadget = loadGadget(world)
		local stops = {}
		for turn = 1, 26 do
			unit.x = turn <= 5 and 1000 + turn * 100 or unit.x
			world.orders = {}
			runTurn(gadget, turn)
			stops[#stops + 1] = #ordersOf(world, CMD.STOP) > 0 and turn or nil
		end
		assert.are.same({ 25 }, stops)
	end)

	it("count no time as stuck that an earlier unit with the same ID waited", function()
		local world = newWorld()
		addUnit(world, 2, CONSTRUCTOR, 0, 1000)
		local unit = world.units[2]
		unit.commands, unit.currentCommand, unit.currentParams = 1, -SOLAR, { 6000, 50, 4000, 0 }
		local gadget = loadGadget(world)
		for turn = 1, 30 do
			if turn == 11 then
				gadget:MetaUnitRemoved(2, CONSTRUCTOR, 0)
				gadget:MetaUnitAdded(2, CONSTRUCTOR, 0)
			end
			runTurn(gadget, turn)
		end
		assert.are.equal(0, #ordersOf(world, CMD.STOP))
		runTurn(gadget, 31)
		assert.are.equal(1, #ordersOf(world, CMD.STOP))
	end)

	it("give up a metal spot only for an extractor, and only for the builder that got stuck", function()
		for order, expected in pairs({ [-SOLAR] = { [2] = 1, [3] = 1 }, [-MEX] = { [2] = 0, [3] = 1 } }) do
			local world = newWorld({
				metal = 0.1,
				random = projectRoll(20),
				metalSpots = { { x = 4200, y = 50, z = 4000 } },
				ordersKeepBusy = true,
			})
			addUnit(world, 1, FACTORY, 0)
			addUnit(world, 2, CONSTRUCTOR, 0)
			local gadget = loadGadget(world)
			runTurn(gadget, 1)
			world.units[2].currentCommand = order
			for turn = 2, 22 do
				runTurn(gadget, turn)
			end
			world.orders, world.units[2].commands = {}, 0
			addUnit(world, 3, CONSTRUCTOR, 0)
			runTurn(gadget, 23)
			local found = { [2] = 0, [3] = 0 }
			for _, extractorOrder in ipairs(buildOrders(world, MEX)) do
				found[extractorOrder.unitID] = found[extractorOrder.unitID] + 1
			end
			assert.are.same(expected, found)
		end
	end)

	for name, defID in pairs({ constructor = CONSTRUCTOR, commander = COMMANDER }) do
		it("count no time as stuck in which they are under construction or paralysed, as a " .. name, function()
			local world = newWorld({
				metal = 0.1,
				random = projectRoll(20),
				metalSpots = { { x = 4200, y = 50, z = 4000 } },
				ordersKeepBusy = true,
			})
			addUnit(world, 2, defID, 0)
			local unit = world.units[2]
			unit.isDisabled = true
			local gadget = loadGadget(world)
			local stops = {}
			for turn = 1, 90 do
				unit.isDisabled = turn <= 30 or (turn > 40 and turn <= 65)
				world.orders = {}
				runTurn(gadget, turn)
				if #ordersOf(world, CMD.STOP) > 0 then
					stops[#stops + 1] = turn
				end
			end
			-- The last wait of 300 frames starts in turn 66.
			assert.are.same({ 86 }, stops)
		end)
	end

	local OTHER_FACTORY = 13

	-- A builder near a building at 4200 along the axis, with water from the shore on.
	local function shoreWorld(case)
		local defID, builderDefID, team = case.defID or SOLAR, case.builder or CONSTRUCTOR, case.team or 0
		local axis = case.axis or "z"
		local world = newWorld({
			aiTeams = 2,
			energy = defID == SOLAR and 0.1 or 0.8,
			random = projectRoll(defID == FACTORY and 6 or 20),
			ledgeHeight = -50 - (case.depth or 21),
		})
		world[axis == "x" and "ledgeFromX" or "ledgeFromZ"] = case.shore
		setConstructorOptions(world, { defID })
		world.unitDefs[OTHER_FACTORY] = UNIT_DEFS[FACTORY]
		local builderDef = table.shallowCopy(world.unitDefs[builderDefID])
		builderDef.canFly, builderDef.buildDistance = case.canFly, case.reach or 128
		world.unitDefs[builderDefID] = builderDef
		addUnit(world, 1, SOLAR, team)
		addUnit(world, 2, builderDefID, team)
		world.units[1][axis], world.units[2][axis] = 4200, case.from or 4000
		if case.ownedFactory then
			addUnit(world, 3, case.ownedFactory, 0, 1000, 1000)
		end
		return world
	end

	-- The building gets a neighbour at 4296, for which a builder at 4000 stands at 4168.
	for name, case in pairs({
		["on their side of the shore"] = { shore = 4150, expected = 0 },
		["on their side of the shore as a commander"] = { builder = COMMANDER, shore = 4150, expected = 0 },
		["on the other side when it is in reach from theirs"] = { shore = 4200, expected = 1 },
		["on the other side when it is in reach from where they are"] = { from = 4240, shore = 4200, expected = 1 },
		["on the other side when their arm is long enough"] = { shore = 4150, reach = 200, expected = 1 },
		["on land when they are on water"] = { from = 4500, shore = 4450, expected = 0 },
		["across shallow water"] = { shore = 4150, depth = 20, expected = 1 },
		["across the shore when they fly"] = { shore = 4150, canFly = true, expected = 1 },
		["across the shore for the first factory"] = { shore = 4150, defID = FACTORY, expected = 1 },
		["across the shore for the first factory of a team whose ally has one"] = {
			team = 1,
			ownedFactory = FACTORY,
			shore = 4150,
			defID = FACTORY,
			expected = 1,
		},
		["on their side of the shore for the second factory"] = {
			ownedFactory = OTHER_FACTORY,
			shore = 4150,
			defID = FACTORY,
			expected = 0,
		},
		["on their side of a shore along the other axis"] = { axis = "x", shore = 4050, expected = 0 },
		["on the other side of a shore along the other axis when it is in reach"] = {
			axis = "x",
			shore = 4150,
			expected = 1,
		},
	}) do
		it("place a building " .. name, function()
			local world = shoreWorld(case)
			runTurn(loadGadget(world), (case.team or 0) + 1)
			assert.are.equal(case.expected, #buildOrders(world, case.defID or SOLAR))
		end)
	end

	for name, case in pairs({
		["for a generator"] = {},
		["for a factory, which does not delay the next one"] = { defID = FACTORY, ownedFactory = OTHER_FACTORY },
		["as a careful commander"] = { builder = COMMANDER, deathmode = "com" },
		["unless no place is free there"] = { isFull = true },
	}) do
		it("go across the shore when they find all places there, " .. name, function()
			case.from, case.shore = 4500, 4450
			local world = shoreWorld(case)
			world.aiTeams, world.modOptions = 1, { deathmode = case.deathmode }
			world.blockedUntilX = case.isFull and math.huge or 0
			local gadget = loadGadget(world)
			for turn = 1, 4 do
				assert.are.same({}, ordersOf(world, CMD.MOVE))
				runTurn(gadget, turn)
			end
			local move = { unitID = 2, cmdID = CMD.MOVE, params = { 3900, 50, 4100 }, options = 0 }
			assert.are.same(case.isFull and {} or { move }, ordersOf(world, CMD.MOVE))
			assert.are.equal(0, #buildOrders(world, case.defID or SOLAR))

			world.units[2].x, world.units[2].z = 3900, 4100
			runTurn(gadget, 5)
			assert.are.equal(case.isFull and 0 or 1, #buildOrders(world, case.defID or SOLAR))
		end)
	end

	it("consider no other project for the visit in which they go across the shore", function()
		local world = shoreWorld({ defID = FACTORY, ownedFactory = OTHER_FACTORY, from = 4500, shore = 4450 })
		local rolls = {} ---@type integer[]
		world.aiTeams = 1
		world.random = function(low, high)
			return high == 20 and table.remove(rolls, 1) or low
		end
		local gadget = loadGadget(world)
		local moves = {}
		for turn = 1, 4 do
			world.orders, rolls = {}, { 6, 11 } -- the second one leads to an own building
			runTurn(gadget, turn)
			moves[turn] = {}
			for i, order in ipairs(ordersOf(world, CMD.MOVE)) do
				moves[turn][i] = order.options
			end
		end
		local queued = CMD.OPT_SHIFT + CMD.OPT_ALT + CMD.OPT_CTRL
		assert.are.same({ { queued }, { queued }, { queued }, { 0 } }, moves)
	end)

	for name, case in pairs({
		["their own weaker extractor exactly in its place, without turrets"] = {
			onSpot = { { defID = MEX, team = 0 } },
			expected = { { 4208, 50, 3992, 0 } },
		},
		["no extractor of an enemy"] = { onSpot = { { defID = MEX, team = ENEMY_TEAM } } },
		["no extractor of an ally"] = { onSpot = { { defID = MEX, team = 1 } } },
		["no extractor as good as the new one"] = { onSpot = { { defID = ADVANCED_MEX, team = 0 } } },
		["no extractor of two"] = { onSpot = { { defID = MEX, team = 0 }, { defID = MEX, team = 0 } } },
	}) do
		it("replace " .. name, function()
			local world = newWorld({
				aiTeams = 2,
				metal = 0.1,
				random = projectRoll(20),
				blockedUntilX = 4204, -- the spot itself, but not the place of the extractor on it
				metalSpots = { { x = 4200, y = 50, z = 4000 } },
			})
			setConstructorOptions(world, { ADVANCED_MEX, TURRET })
			addUnit(world, 1, CONSTRUCTOR, 0)
			for i, extractor in ipairs(case.onSpot) do
				addUnit(world, 1 + i, extractor.defID, extractor.team, 4208, 3992)
			end
			runTurn(loadGadget(world), 1)

			local places = {}
			for i, order in ipairs(buildOrders(world, ADVANCED_MEX)) do
				places[i] = order.params
			end
			assert.are.same(case.expected or {}, places)
			if case.expected then
				assert.are.equal(0, #buildOrders(world, TURRET))
			end
		end)
	end

	for spotX, builders in pairs({ [5499] = { 2, 3 }, [5500] = { 3 } }) do
		it("leave a metal spot far from the commander to the constructors, with the spot at " .. spotX, function()
			local world = newWorld({
				metal = 0.1,
				random = projectRoll(20),
				metalSpots = { { x = spotX, y = 50, z = 4000 } },
			})
			addUnit(world, 1, SOLAR, 0)
			addUnit(world, 2, COMMANDER, 0)
			addUnit(world, 3, CONSTRUCTOR, 0)
			runTurn(loadGadget(world), 1)
			local found = {}
			for i, order in ipairs(buildOrders(world, MEX)) do
				found[i] = order.unitID
			end
			table.sort(found)
			assert.are.same(builders, found)
			assert.are.equal(2 - #builders, #buildOrders(world, FACTORY))
		end)
	end

	it("order extractors where they fit on a metal map, near the commander", function()
		local world = newWorld({ random = projectRoll(20), metalSpots = false, blockedUntilX = 3700 })
		addUnit(world, 1, COMMANDER, 0)
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		runTurn(gadget, 2)
		local orders = buildOrders(world, MEX)
		assert.are.equal(2, #orders)
		for _, order in ipairs(orders) do
			assert.is_true(order.params[1] >= 3700)
		end

		world.orders, world.blockedUntilX = {}, 6000
		runTurn(gadget, 3)
		assert.are.equal(0, #buildOrders(world, MEX))
	end)

	it("place a building next to a commander that is alone", function()
		local world = newWorld({ energy = 0.1, random = highProjectRoll })
		addUnit(world, 1, COMMANDER, 0)
		runTurn(loadGadget(world), 1)
		assert.are.equal(1, #buildOrders(world, SOLAR))
	end)
end)

describe("SimpleAI area work", function()
	local world ---@type SimpleAISpecWorld
	local LIMIT_TURN = 900 / SLOT_FRAMES + 1 -- the order is given in turn 1

	before_each(function()
		world = newWorld({ random = projectRoll(12), ordersKeepBusy = true })
		addUnit(world, 1, FACTORY, 0, 3000, 2600)
		addUnit(world, 2, CONSTRUCTOR, 0, 3000, 2500)
	end)

	for roll, cmdID in pairs({ [12] = CMD.RECLAIM, [13] = CMD.REPAIR }) do
		it("stays around the constructor, with roll: " .. roll, function()
			world.random = projectRoll(roll)
			runTurn(loadGadget(world), 1)
			assert.are.same(
				{ { unitID = 2, cmdID = cmdID, params = { 3000, 50, 2500, 1000 }, options = 0 } },
				ordersOf(world, cmdID)
			)
		end)
	end

	it("is not for commanders", function()
		world.units[2].defID = COMMANDER
		runTurn(loadGadget(world), 1)
		assert.are.equal(0, #ordersOf(world, CMD.RECLAIM))
		assert.are.equal(1, #buildOrders(world, RADAR))
	end)

	it("is stopped after its time limit for another project", function()
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.random = projectRoll(20)
		for turn = 2, LIMIT_TURN - 1 do
			runTurn(gadget, turn)
		end
		assert.are.equal(0, #ordersOf(world, CMD.STOP) + #buildOrders(world, RADAR))
		runTurn(gadget, LIMIT_TURN)
		assert.are.equal(1, #ordersOf(world, CMD.STOP))
		assert.are.equal(1, #buildOrders(world, RADAR))
	end)

	it("is stopped once, before the constructor turns to a close enemy", function()
		local gadget = loadGadget(world)
		for turn = 1, LIMIT_TURN - 1 do
			runTurn(gadget, turn)
		end
		world.orders, world.enemy = {}, 9
		addUnit(world, 9, TANK, ENEMY_TEAM, 3100, 2500)
		runTurn(gadget, LIMIT_TURN)
		runTurn(gadget, LIMIT_TURN + 1)
		local orders = {}
		for _, order in ipairs(world.orders) do
			if order.unitID == 2 then
				orders[#orders + 1] = { order.cmdID, order.params[1] }
			end
		end
		assert.are.same({ { CMD.STOP, 0 }, { CMD.RECLAIM, 9 }, { CMD.RECLAIM, 9 } }, orders)
	end)

	it("of a lost constructor does not stop a later unit with its ID", function()
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		gadget:MetaUnitRemoved(2, CONSTRUCTOR, 0)
		for turn = 2, LIMIT_TURN do
			runTurn(gadget, turn)
		end
		assert.are.equal(0, #ordersOf(world, CMD.STOP))
	end)

	it("that ended early does not stop the next project", function()
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.random = projectRoll(20)
		world.units[2].commands, world.units[2].isWorking = 0, true
		for turn = 2, LIMIT_TURN do
			runTurn(gadget, turn)
		end
		assert.are.equal(1, #buildOrders(world, RADAR))
		assert.are.equal(0, #ordersOf(world, CMD.STOP))
	end)

	it("is no answer to a failed search for a building position", function()
		local rolls = { 0 }
		world.blockedUntilX = math.huge
		world.random = function(low, high)
			return low == 0 and high == 20 and (table.remove(rolls, 1) or 12) or low
		end
		runTurn(loadGadget(world), 1)
		assert.are.same({}, rolls)
		assert.are.equal(0, #ordersOf(world, CMD.RECLAIM))
	end)
end)

describe("SimpleAI factories", function()
	local BOTH = { CONSTRUCTOR, TANK }

	for name, case in pairs({
		["their only unit at once among 200 others"] = { options = { TANK }, roll = 5, others = 200, expected = TANK },
		["an army unit when they have no constructor"] = { options = { TANK }, roll = 0, expected = TANK },
		["a constructor when they have no army unit"] = { options = { CONSTRUCTOR }, roll = 5, expected = CONSTRUCTOR },
		["an army unit with much metal"] = { options = BOTH, roll = 3, metal = 0.95, expected = TANK },
		["more constructors with much metal"] = { options = BOTH, roll = 2, metal = 0.95, expected = CONSTRUCTOR },
		["no more constructors with a little less metal"] = { options = BOTH, roll = 2, metal = 0.85, expected = TANK },
		["a unit when their own type is blocked"] = { options = { TANK }, roll = 5, isBlocked = true, expected = TANK },
		["nothing when every unit is blocked"] = { options = { TANK }, roll = 5, blocked = true },
		["one more unit with four in the queue"] = { options = BOTH, roll = 5, queue = 4, expected = TANK },
		["nothing with five units in the queue"] = { options = BOTH, roll = 5, queue = 5 },
		["only constructors for a SimpleConstructorAI"] = {
			luaAI = "SimpleConstructorAI",
			options = BOTH,
			roll = 5,
			expected = CONSTRUCTOR,
		},
		["an army unit for a SimpleConstructorAI when they have no constructor"] = {
			luaAI = "SimpleConstructorAI",
			options = { TANK },
			roll = 5,
			expected = TANK,
		},
	}) do
		it("order " .. name, function()
			local world = newWorld({
				luaAI = case.luaAI,
				metal = case.metal,
				unitDefs = table.shallowCopy(UNIT_DEFS),
				random = function(low, high)
					return low == 0 and high == 5 and case.roll or low
				end,
			})
			for unitDefID = 101, 100 + (case.others or 0) do
				world.unitDefs[unitDefID] = unitDef("tank" .. unitDefID, { canMove = true })
			end
			world.unitDefs[TANK] =
				unitDef("tank", { canMove = true, customParams = { modoption_blocked = case.blocked } })
			world.unitDefs[FACTORY] = buildingDef("lab", {
				isFactory = true,
				buildOptions = case.options,
				maxThisUnit = case.isBlocked and 0 or nil,
			})
			addUnit(world, 1, FACTORY, 0)
			world.units[1].queue = case.queue
			runTurn(loadGadget(world), 1)

			local ordered = {}
			for i, order in ipairs(world.orders) do
				ordered[i] = -order.cmdID
			end
			assert.are.same({ case.expected }, ordered)
		end)
	end
end)

describe("SimpleAI orders", function()
	local world ---@type SimpleAISpecWorld

	before_each(function()
		world = newWorld({ random = projectRoll(20), enemy = 9 })
		addUnit(world, 1, SOLAR, 0)
		addUnit(world, 9, TANK, ENEMY_TEAM, 4100)
	end)

	-- Each goal is 100 beside its target: the building at 4000 or the enemy at 4100.
	for name, case in pairs({
		["an army unit to fight towards the enemy"] = { defID = TANK, goalX = 4000, options = 0 },
		["an unarmed aircraft towards the enemy"] = { defID = PLANE, goalX = 4000, options = 0 },
		["a mobile anti-nuke to an own building"] = { defID = ANTINUKE_TRUCK, goalX = 3900, options = 0 },
		["a unit that can resurrect to an own building"] = {
			defID = RESURRECTOR,
			goalX = 3900,
			options = CMD.OPT_ALT + CMD.OPT_CTRL,
		},
	}) do
		it("send " .. name, function()
			addUnit(world, 2, case.defID, 0, 2500)
			runTurn(loadGadget(world), 1)
			local order = { unitID = 2, cmdID = CMD.FIGHT, params = { case.goalX, 50, 3900 }, options = case.options }
			assert.are.same({ order }, world.orders)
		end)
	end

	for name, lose in pairs({
		["is gone"] = function()
			world.units[1] = nil
		end,
		["belongs to the enemy"] = function()
			world.units[1].team = ENEMY_TEAM
		end,
	}) do
		it("send support units nowhere once the only building " .. name, function()
			for unitID = 2, 30 do
				addUnit(world, unitID, RESURRECTOR, 0, 2500)
			end
			local gadget = loadGadget(world)
			runFrames(gadget, world, 0, 4)
			assert.is_true(#world.orders > 0)
			world.orders = {}
			lose()
			runFrames(gadget, world, 5, SLOT_FRAMES - 1)
			assert.are.same({}, world.orders)
		end)
	end

	it("replace the order of an army unit of the builder kind once per far attack", function()
		for unitID, defID in pairs({ [2] = SPY, [3] = TANK, [4] = RESURRECTOR }) do
			addUnit(world, unitID, defID, 0, 1000)
			world.units[unitID].commands = 1
		end
		local gadget = loadGadget(world)
		local attacks = {}
		for turn = 1, 3600 / SLOT_FRAMES + 2 do
			world.orders = {}
			runTurn(gadget, turn)
			for _, order in ipairs(ordersOf(world, CMD.FIGHT)) do
				attacks[order.unitID] = attacks[order.unitID] or {}
				table.insert(attacks[order.unitID], { turn, order.params[1] })
			end
		end
		local second = 3600 / SLOT_FRAMES + 1
		assert.are.same({
			[2] = { { 1, 4000 }, { second, 4000 } }, -- towards the enemy at 4100
			[4] = { { 1, 3900 }, { second, 3900 } }, -- towards the building at 4000
		}, attacks)
	end)

	it("send the army of each AI far away once per window", function()
		world.aiTeams, world.units[9].x = 2, 7000
		addUnit(world, 2, TANK, 0, 1000)
		addUnit(world, 3, TANK, 1, 1000)
		local gadget = loadGadget(world)
		for turn = 1, 6 do
			runTurn(gadget, turn)
		end
		local senders = {}
		for i, order in ipairs(ordersOf(world, CMD.FIGHT)) do
			senders[i] = order.unitID
		end
		assert.are.same({ 2, 3 }, senders)
	end)

	it("send the army of a SimpleDefenderAI to units of its allies", function()
		world.luaAI, world.aiTeams, world.random = "SimpleDefenderAI", 2, cyclingPicks()
		addUnit(world, 1, TANK, 0, 2500)
		addUnit(world, 2, SOLAR, ENEMY_TEAM, 1000)
		addUnit(world, 3, SOLAR, 1, 6000)
		runTurn(loadGadget(world), 1)
		assert.are.same(
			{ { unitID = 1, cmdID = CMD.FIGHT, params = { 5900, 50, 3900 }, options = 0 } },
			ordersOf(world, CMD.FIGHT)
		)
	end)

	it("start idle nano turrets once, towards the middle of the map", function()
		world.ordersKeepBusy = true
		for unitID, x in ipairs({ 3000, 5000, 3000 }) do
			addUnit(world, unitID, NANO_TURRET, 0, x)
		end
		world.units[3].commands = 1
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		runTurn(gadget, 2)
		table.sort(world.orders, function(a, b)
			return a.unitID < b.unitID
		end)
		assert.are.same({
			{ unitID = 1, cmdID = CMD.FIGHT, params = { 3100, 50, 4000 }, options = 0 },
			{ unitID = 2, cmdID = CMD.FIGHT, params = { 4900, 50, 4000 }, options = 0 },
		}, world.orders)
	end)

	for name, case in pairs({
		["a new spy"] = { def = { canMove = true, cloakCostMoving = 40 }, cloaks = 1 },
		["no unit with an expensive cloak"] = { def = { canMove = true, cloakCostMoving = 41 }, cloaks = 0 },
		["no building"] = { def = { cloakCostMoving = 0 }, cloaks = 0 },
		["no commander"] = {
			def = { canMove = true, cloakCostMoving = 40, customParams = { iscommander = true } },
			cloaks = 0,
		},
	}) do
		it("cloak " .. name, function()
			case.def.canCloak = true
			world.unitDefs = table.shallowCopy(UNIT_DEFS)
			world.unitDefs[SPY] = unitDef("spy", case.def)
			addUnit(world, 2, SPY, 0)
			loadGadget(world):UnitFinished(2, SPY, 0)
			local orders = ordersOf(world, WANT_CLOAK)
			assert.are.equal(case.cloaks, #orders)
			assert.are.equal(case.cloaks == 1 and 1 or nil, orders[1] and orders[1].params[1])
		end)
	end

	for name, case in pairs({
		["lower"] = { at = 50, offset = -100, goal = 0 },
		["upper"] = { at = 8150, offset = 100, goal = 8191 },
	}) do
		it("stay on the map at its " .. name .. " edge", function()
			world.random = function(low)
				return low == -100 and case.offset or low
			end
			addUnit(world, 2, TANK, 0, case.at, case.at)
			addUnit(world, 9, TANK, ENEMY_TEAM, case.at, case.at)
			runTurn(loadGadget(world), 1)
			assert.are.same({ case.goal, 50, case.goal }, ordersOf(world, CMD.FIGHT)[1].params)
		end)
	end

	it("leave drones to their carrier", function()
		addUnit(world, 2, DRONE, 0, 2500)
		runTurn(loadGadget(world), 1)
		assert.are.same({}, world.orders)
	end)

	it("set the states of new and received units, and end the orders of received ones", function()
		local gadget = loadGadget(world)
		addUnit(world, 2, TANK, 0)
		gadget:UnitFinished(2, TANK, 0)
		gadget:UnitFinished(9, TANK, ENEMY_TEAM)
		local fireAtWill = { unitID = 2, cmdID = CMD.FIRE_STATE, params = { 2 }, options = 0 }
		local roam = { unitID = 2, cmdID = CMD.MOVE_STATE, params = { 2 }, options = 0 }
		assert.are.same({ fireAtWill, roam }, world.orders)

		world.orders = {}
		gadget:UnitGiven(2, TANK, 0, 1)
		gadget:UnitGiven(9, TANK, ENEMY_TEAM, 0)
		local stop = { unitID = 2, cmdID = CMD.STOP, params = { 0 }, options = 0 }
		local repeatOff = { unitID = 2, cmdID = CMD.REPEAT, params = { 0 }, options = 0 }
		assert.are.same({ stop, fireAtWill, roam, repeatOff }, world.orders)
	end)

	it("make a healthy constructor reclaim a close enemy and a damaged one flee to an own building", function()
		addUnit(world, 2, CONSTRUCTOR, 0)
		world.units[2].commands = 1
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.units[2].health = 90
		runTurn(gadget, 2)
		assert.are.same({
			{ unitID = 2, cmdID = CMD.RECLAIM, params = { 9 }, options = 0 },
			{ unitID = 2, cmdID = CMD.MOVE, params = { 3900, 50, 3900 }, options = 0 },
		}, world.orders)
	end)

	it("give an idle constructor no project on top of its reclaim of a close enemy", function()
		world.ordersKeepBusy = true
		addUnit(world, 2, CONSTRUCTOR, 0)
		runTurn(loadGadget(world), 1)
		assert.are.same({ { unitID = 2, cmdID = CMD.RECLAIM, params = { 9 }, options = 0 } }, world.orders)
	end)

	for name, case in pairs({
		["a commander"] = { defID = COMMANDER, target = { 9 } },
		["an army unit"] = { defID = MISSILE_TANK, target = { 4100, 50, 4000, 0 } },
	}) do
		it("give " .. name .. " nothing else to do on top of its shot at a close enemy", function()
			world.ordersKeepBusy = true
			addUnit(world, 2, case.defID, 0)
			runTurn(loadGadget(world), 1)
			assert.are.same(case.target, ordersOf(world, CMD.MANUALFIRE)[1].params)
			assert.are.equal(0, #ordersOf(world, CMD.FIGHT) + #buildOrders(world, FACTORY))
		end)
	end

	for name, case in pairs({
		["a healthy constructor"] = { defID = CONSTRUCTOR, health = 100 },
		["a damaged constructor"] = { defID = CONSTRUCTOR, health = 50 },
		["a healthy commander"] = { defID = COMMANDER, health = 100 },
		["a damaged commander"] = { defID = COMMANDER, health = 20 },
		["an army unit with a manual weapon"] = { defID = MISSILE_TANK, health = 100 },
	}) do
		it("leave " .. name .. " at work below a flying enemy", function()
			world.units[9].defID = PLANE
			addUnit(world, 2, case.defID, 0)
			world.units[2].commands, world.units[2].health = 1, case.health
			runTurn(loadGadget(world), 1)
			assert.are.equal(#ordersOf(world, WANT_CLOAK), #world.orders)
		end)
	end

	it("leave a constructor at work next to an enemy that it does not see", function()
		world.units[9].unseen = true
		addUnit(world, 2, CONSTRUCTOR, 0)
		world.units[2].commands = 1
		runTurn(loadGadget(world), 1)
		assert.are.same({}, world.orders)
	end)

	it("make a commander shoot the close units next to its target that the d-gun can hit", function()
		addUnit(world, 2, COMMANDER, 0)
		addUnit(world, 10, PLANE, ENEMY_TEAM, 4150)
		addUnit(world, 11, TANK, ENEMY_TEAM, 4300)
		addUnit(world, 12, COMMANDER, ENEMY_TEAM, 4200)
		addUnit(world, 13, TANK, ENEMY_TEAM, 4301)
		addUnit(world, 14, SUBMARINE, ENEMY_TEAM, 4200)
		addUnit(world, 15, TANK, ENEMY_TEAM, 4200)
		world.units[15].y = -21
		runTurn(loadGadget(world), 1)
		local shots = {}
		for i, order in ipairs(ordersOf(world, CMD.DGUN)) do
			shots[i] = { order.params, order.options }
		end
		assert.are.same({ { { 9 }, 0 }, { { 11 }, CMD.OPT_SHIFT } }, shots)
	end)

	for name, case in pairs({
		["fire past an own army unit"] = { defID = TANK, team = 0, shots = 1 },
		["hold fire at an own building"] = { defID = SOLAR, team = 0, shots = 0 },
		["hold fire at an allied building"] = { defID = SOLAR, team = 1, shots = 0 },
		["hold fire at an own commander"] = { defID = COMMANDER, team = 0, shots = 0 },
		["hold fire at an own building at the end of its blast"] = { defID = SOLAR, team = 0, x = 4740, shots = 0 },
		["fire past an own building further away"] = { defID = SOLAR, team = 0, x = 4741, shots = 1 },
		["fire at an enemy building"] = { defID = SOLAR, team = ENEMY_TEAM, shots = 1 },
		["wait for a missile"] = { defID = TANK, team = 0, stockpile = 0, shots = 0 },
	}) do
		it("make a missile launcher " .. name, function()
			world.aiTeams = 2
			world.units[1] = nil
			addUnit(world, 2, SILO, 0, 1000, 1000)
			world.units[2].stockpile = case.stockpile
			addUnit(world, 3, case.defID, case.team, case.x or 4600)
			runTurn(loadGadget(world), 1)
			assert.are.equal(case.shots, #ordersOf(world, CMD.ATTACK))
		end)
	end

	it("reach idle units only, factories also with a rally point", function()
		addUnit(world, 2, TANK, 0, 3000)
		addUnit(world, 3, CONSTRUCTOR, 0, 3000)
		addUnit(world, 4, FACTORY, 0, 3000)
		for unitID = 2, 4 do
			world.units[unitID].commands = 1
		end
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		local order = { unitID = 4, cmdID = -CONSTRUCTOR, params = { 3000, 50, 4000, 0 }, options = 0 }
		assert.are.same({ order }, world.orders)

		world.orders = {}
		for unitID = 2, 4 do
			world.units[unitID].commands = 0
		end
		runTurn(gadget, 2)
		assert.are.equal(3, #world.orders)
		assert.are.equal(2, ordersOf(world, CMD.FIGHT)[1].unitID)
		assert.are.equal(3, buildOrders(world, RADAR)[1].unitID)
		assert.are.equal(4, buildOrders(world, CONSTRUCTOR)[1].unitID)
	end)

	it("give a commander three extractors, and another one when it loses one", function()
		world.enemy = nil
		world.metalSpots[1] = { x = 4500, y = 50, z = 4000 }
		addUnit(world, 2, COMMANDER, 0)
		addUnit(world, 3, MEX, 0, 1000)
		addUnit(world, 4, MEX, 0, 1000)
		local gadget = loadGadget(world)
		gadget:MetaUnitAdded(5, MEX, 0)
		runTurn(gadget, 1)
		assert.are.equal(0, #buildOrders(world, MEX))
		gadget:MetaUnitRemoved(5, MEX, 0)
		runTurn(gadget, 2)
		assert.are.equal(1, #buildOrders(world, MEX))
	end)
end)

describe("SimpleAI commander care", function()
	local world ---@type SimpleAISpecWorld
	local gadget ---@type table

	-- Its first position is the home of its team. The enemy reaches it from there.
	before_each(function()
		world = newWorld({ random = projectRoll(20), ordersKeepBusy = true })
		addUnit(world, 2, COMMANDER, 0)
		addUnit(world, 9, ARTILLERY, ENEMY_TEAM, 5000)
		world.units[2].commands = 1
	end)

	-- Orders of the commander in the turn, other than about its cloak.
	local function careOrders(turn)
		world.orders = {}
		runTurn(gadget, turn)
		local orders = {}
		for _, order in ipairs(world.orders) do
			if order.unitID == 2 and order.cmdID ~= WANT_CLOAK then
				orders[#orders + 1] = { order.cmdID, order.params, order.options }
			end
		end
		return orders
	end

	-- A first turn at full health, then one after a hit by the enemy.
	local function ordersAfterHit(health)
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.units[2].health, world.units[2].attacker = health, 9
		return careOrders(2)
	end

	local function moveTo(x, options)
		return { CMD.MOVE, { x, 50, 4000 }, options or 0 }
	end

	for name, case in pairs({
		["the last commander of the allies"] = { deathmode = "com", retreats = true },
		["the last commander of the allies in dominion"] = { deathmode = "dominion", retreats = true },
		["one of two commanders of the allies"] = { deathmode = "com", others = { 1 }, retreats = false },
		["the last commander next to one of an enemy"] = { deathmode = "com", others = { ENEMY_TEAM }, retreats = true },
		["the last commander after an ally lost his"] = { deathmode = "com", others = { 1 }, lost = 3, retreats = true },
		["no commander next to one of an allied human"] = {
			deathmode = "com",
			others = { 1 },
			humanTeam = 1,
			retreats = false,
		},
		["the last commander after an allied human lost his"] = {
			deathmode = "com",
			others = { 1 },
			humanTeam = 1,
			lost = 3,
			retreats = true,
		},
		["any commander when each team needs its own"] = { deathmode = "own_com", others = { 1 }, retreats = true },
		["no commander when all builders count"] = { deathmode = "builders", retreats = false },
		["no commander when all units count"] = { deathmode = "killall", retreats = false },
		["no commander in a game without an end"] = { deathmode = "neverend", retreats = false },
	}) do
		it("makes careful " .. name, function()
			world.aiTeams, world.humanTeam, world.modOptions = 2, case.humanTeam, { deathmode = case.deathmode }
			for i, team in ipairs(case.others or {}) do
				addUnit(world, 2 + i, COMMANDER, team, 1000, 1000)
			end
			gadget = loadGadget(world)
			if case.lost then
				gadget:MetaUnitRemoved(case.lost, COMMANDER, 1)
				world.units[case.lost] = nil
			end
			world.units[2].health, world.units[2].attacker = 75, 9
			assert.are.same({}, careOrders(1))
			world.units[2].health = 74
			assert.are.equal(case.retreats and CMD.MOVE or CMD.INSERT, careOrders(2)[1][1])
		end)
	end

	-- The artillery at 5000 reaches everything from 3800 on, and the margin ends at 3600.
	for name, case in pairs({
		["to a building out of range, not to nearer ones"] = { buildings = { 3950, 3600, 2500 }, goal = 2500 },
		["to the nearest of the buildings out of range"] = { buildings = { 2500, 3599, 3000 }, goal = 3599 },
		["a step away when the only building is behind the attacker"] = {
			attacker = TANK,
			distance = 150,
			buildings = { 5000 },
			goal = 3500,
		},
		["a step away when the only building is far away"] = { buildings = { 2499 }, goal = 3500 },
		["a step away without a building"] = { buildings = {}, goal = 3500 },
		["no further than the edge of the map"] = { at = 300, buildings = {}, goal = 0 },
	}) do
		for _, axis in ipairs({ "x", "z" }) do
			it("sends a hurt commander " .. name .. ", along the axis: " .. axis, function()
				world.random = cyclingPicks()
				local at = case.at or 4000
				addUnit(world, 9, case.attacker or ARTILLERY, ENEMY_TEAM)
				world.units[2][axis], world.units[9][axis] = at, at + (case.distance or 1000)
				for i, place in ipairs(case.buildings) do
					addUnit(world, 9 + i, SOLAR, 0)
					world.units[9 + i][axis] = place
				end
				local goal = { x = 4000, z = 4000, [axis] = case.goal }
				assert.are.same({ { CMD.MOVE, { goal.x, 50, goal.z }, 0 } }, ordersAfterHit(49))
			end)
		end
	end

	it("sends a hurt commander far from home to a building near itself", function()
		addUnit(world, 1, SOLAR, 0, 5600)
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.units[2].x, world.units[9].x = 6500, 7500
		world.units[2].health, world.units[2].attacker = 49, 9
		assert.are.same({ moveTo(5600) }, careOrders(2))
	end)

	it("lets a commander build again when it cannot reach a building across the map", function()
		world.modOptions, world.random = { deathmode = "com" }, cyclingPicks()
		addUnit(world, 1, SOLAR, 0, 3800)
		addUnit(world, 3, SOLAR, 0, 200)
		assert.are.same({ moveTo(3500) }, ordersAfterHit(70))
		world.units[2].x, world.units[2].health, world.units[2].commands = 3000, 100, 0
		assert.is_true(careOrders(3)[1][1] < 0)
	end)

	it("does not move the home again while a retreating commander is not hit", function()
		world.enemy, world.units[2].health = 9, 49
		gadget = loadGadget(world)
		assert.are.same({ moveTo(3500) }, careOrders(1))
		for turn = 2, 25 do
			assert.are.same({}, careOrders(turn))
		end
	end)

	it("sends a hurt commander home when that is out of range and nearer than its buildings", function()
		addUnit(world, 1, SOLAR, 0, 3900)
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.units[2].x, world.units[9].x = 5000, 6000
		world.units[2].health, world.units[2].attacker = 49, 9
		assert.are.same({ moveTo(4000) }, careOrders(2))
	end)

	for name, case in pairs({
		["away from an enemy that it sees"] = { enemyX = 5000, expected = { moveTo(3500) } },
		["nowhere from an enemy further away"] = { enemyX = 5001, expected = {} },
		["nowhere from an enemy that it does not see"] = { enemyX = 4800, unseen = true, expected = {} },
	}) do
		it("sends a hurt commander " .. name, function()
			world.enemy, world.units[2].health = 9, 49
			world.units[9].x, world.units[9].unseen = case.enemyX, case.unseen
			gadget = loadGadget(world)
			assert.are.same(case.expected, careOrders(1))
		end)
	end

	it("does not send a commander away from an old attacker when a lost ally makes it careful", function()
		world.aiTeams, world.modOptions = 2, { deathmode = "com" }
		addUnit(world, 3, COMMANDER, 1, 1000, 1000)
		world.units[2].health, world.units[2].attacker = 74, 9
		gadget = loadGadget(world)
		assert.are.same({}, careOrders(1))
		gadget:MetaUnitRemoved(3, COMMANDER, 1)
		assert.are.same({}, careOrders(2))
	end)

	it("sends a hurt commander to a building of its own team in the slot of another one", function()
		world.random, world.aiTeams, world.units[2].team = cyclingPicks(), 2, 1
		addUnit(world, 3, SOLAR, 1, 3000)
		addUnit(world, 4, SOLAR, 0, 3500)
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		runTurn(gadget, 2)
		world.units[2].health, world.units[2].attacker = 49, 9
		assert.are.same({ moveTo(3000) }, careOrders(3))
	end)

	for name, case in pairs({
		["home without an enemy when it is far from there"] = { x = 5600, expected = { moveTo(4000) } },
		["home from an aircraft when it is far from there"] = { x = 5600, plane = true, expected = { moveTo(4000) } },
		["nowhere from an aircraft when it is near home"] = { x = 5400, plane = true, expected = {} },
	}) do
		it("sends a hurt commander " .. name, function()
			gadget = loadGadget(world)
			runTurn(gadget, 1)
			world.units[2].x, world.units[2].health = case.x, 49
			world.units[9].defID, world.units[2].attacker = PLANE, case.plane and 9 or nil
			assert.are.same(case.expected, careOrders(2))
		end)
	end

	it("chooses another way every ten turns at most while a retreating commander is hit", function()
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		world.units[2].attacker = 9
		local turns = {}
		for turn = 2, 21 do
			world.units[2].health = 50 - turn / 2
			for _, order in ipairs(careOrders(turn)) do
				assert.are.same(moveTo(3500), order)
				turns[#turns + 1] = turn
			end
		end
		assert.are.same({ 2, 12 }, turns)
	end)

	it("keeps a hurt commander at work without extractor trips until it has recovered", function()
		world.ordersKeepBusy, world.units[2].commands = false, 0
		world.metalSpots = { { x = 4200, y = 50, z = 4000 }, { x = 4500, y = 50, z = 4000 } }
		gadget = loadGadget(world)
		local projects = {}
		for turn, health in ipairs({ 50, 49, 84, 85 }) do
			world.units[2].health = health
			projects[turn] = -careOrders(turn)[1][1]
		end
		assert.are.same({ MEX, FACTORY, FACTORY, MEX }, projects)
	end)

	it("shoots a close enemy before the way back to its place, or home when retreating", function()
		world.enemy = 9
		gadget = loadGadget(world)
		world.units[2].x, world.units[9].x = 3800, 3900
		local shot = { CMD.DGUN, { 9 }, 0 }
		assert.are.same({ shot, moveTo(3800, CMD.OPT_SHIFT) }, careOrders(1))
		addUnit(world, 10, TANK, ENEMY_TEAM, 3950)
		world.units[2].attacker = 9
		for i, health in ipairs({ 49, 40 }) do
			world.units[2].health = health
			assert.are.same({ shot, moveTo(4000, CMD.OPT_SHIFT) }, careOrders(1 + i))
		end
	end)

	for name, case in pairs({
		["an enemy tank at the end of its range"] = { x = 4250, shots = 1 },
		["no enemy tank further away"] = { x = 4251, shots = 0 },
		["no enemy tank that it does not see"] = { unseen = true, shots = 0 },
		["an enemy tank from shallow water"] = { y = -30, shots = 1 },
		["no enemy from deep water"] = { y = -31, shots = 0 },
		["an enemy tank in shallow water"] = { enemyY = -20, shots = 1 },
		["no enemy tank in deep water"] = { enemyY = -21, shots = 0 },
		["no enemy commander"] = { defID = COMMANDER, shots = 0 },
		["no aircraft"] = { defID = PLANE, shots = 0 },
		["no submarine"] = { defID = SUBMARINE, shots = 0 },
	}) do
		it("shoots " .. name, function()
			world.enemy = 9
			addUnit(world, 9, case.defID or TANK, ENEMY_TEAM, case.x or 4100)
			world.units[9].unseen, world.units[9].y, world.units[2].y = case.unseen, case.enemyY, case.y
			gadget = loadGadget(world)
			assert.are.equal(case.shots * 2, #careOrders(1))
			assert.are.equal(case.shots, #ordersOf(world, CMD.DGUN))
		end)
	end

	it("gives the team of a commander the energy for its shot", function()
		world.enemy, world.energy, world.units[9].x = 9, 0.5, 4100
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		assert.are.same({ e = 900 }, world.resourcesSet)
	end)

	for name, case in pairs({
		["when it gets away"] = { x = 4301, expected = { CMD.STOP, -FACTORY } },
		["not while it is close"] = { x = 4300, expected = {} },
		["from deep water"] = { x = 4300, y = -31, expected = { CMD.STOP, -FACTORY } },
		["when it dives"] = { x = 4300, enemyY = -21, expected = { CMD.STOP, -FACTORY } },
	}) do
		it("ends the pursuit of an enemy by a healthy commander, " .. name, function()
			world.enemy, world.units[9].x = 9, 4200
			gadget = loadGadget(world)
			assert.are.equal(CMD.DGUN, careOrders(1)[1][1])
			world.units[9].x, world.units[9].y, world.units[2].y = case.x, case.enemyY, case.y
			local commands = {}
			for i, order in ipairs(careOrders(2)) do
				commands[i] = order[1]
			end
			assert.are.same(case.expected, commands)
		end)
	end

	it("goes on with the building that its shots interrupted, unless it retreats or was idle since", function()
		local place = { 4100, 50, 4000, 1 }
		local shot, back = { CMD.DGUN, { 9 }, 0 }, moveTo(4000, CMD.OPT_SHIFT)
		local build = { -SOLAR, place, CMD.OPT_SHIFT }
		world.enemy, world.units[9].x = 9, 4200
		world.units[2].currentCommand, world.units[2].currentParams = -SOLAR, place
		gadget = loadGadget(world)
		assert.are.same({ shot, back, build }, careOrders(1))
		assert.are.same({ shot, back, build }, careOrders(2)) -- the current order is the shot by now
		world.units[9].x = 4301
		assert.are.same({ { CMD.STOP, { 0 }, 0 }, build }, careOrders(3))

		world.units[9].x, world.units[2].commands, world.random = 6000, 0, projectRoll(11)
		careOrders(4)
		assert.are.same({}, ordersOf(world, CMD.DGUN))
		world.units[9].x, world.units[2].currentCommand = 4200, CMD.MOVE
		assert.are.same({ shot, back }, careOrders(5))

		world.units[2].currentCommand, world.units[2].currentParams = -SOLAR, place
		assert.are.same({ shot, back, build }, careOrders(6))
		world.units[2].currentCommand, world.units[2].currentParams = -SOLAR, place
		world.units[2].health = 49
		assert.are.same({ shot, back }, careOrders(7))
		world.units[2].health = 85
		assert.are.same({ shot, back }, careOrders(8))

		local otherPlace = { 4100, 50, 3900, 2 }
		for i, buildPlace in ipairs({ place, otherPlace }) do
			world.units[2].currentCommand, world.units[2].currentParams = -SOLAR, buildPlace
			assert.are.same({ shot, back, { -SOLAR, buildPlace, CMD.OPT_SHIFT } }, careOrders(8 + i))
		end
		gadget:MetaUnitRemoved(2, COMMANDER, 0) -- the next commander has the same ID
		gadget:MetaUnitAdded(2, COMMANDER, 0)
		assert.are.same({ shot, back }, careOrders(11))
	end)

	it("goes on with the building when an attacker comes close during a step aside", function()
		local place = { 4100, 50, 4000, 1 }
		world.units[2].currentCommand, world.units[2].currentParams = -SOLAR, place
		assert.are.equal(CMD.INSERT, ordersAfterHit(90)[1][1])
		world.enemy, world.units[9].x = 9, 4200
		local shot, back = { CMD.DGUN, { 9 }, 0 }, moveTo(4000, CMD.OPT_SHIFT)
		assert.are.same({ shot, back, { -SOLAR, place, CMD.OPT_SHIFT } }, careOrders(3))
	end)

	it("goes on with the first of two buildings in its queue", function()
		local place = { 4100, 50, 4000, 1 }
		local unit = world.units[2]
		unit.commands, unit.currentCommand, unit.currentParams = 2, -SOLAR, place
		unit.nextCommand, unit.nextParams = -RADAR, { 4100, 50, 3900, 2 }
		world.enemy, world.units[9].x = 9, 4200
		gadget = loadGadget(world)
		assert.are.same({ -SOLAR, place, CMD.OPT_SHIFT }, careOrders(1)[3])
	end)

	it("calls a retreating commander back from the pursuit of an enemy", function()
		world.units[2].health = 49
		gadget = loadGadget(world)
		assert.are.same({}, careOrders(1))
		world.enemy, world.units[9].x = 9, 4100
		assert.are.equal(CMD.DGUN, careOrders(2)[1][1])
		world.units[9].x = 4400
		assert.are.same({ moveTo(4000) }, careOrders(3))
		assert.are.same({}, careOrders(4))
	end)

	for name, case in pairs({
		["to one side"] = { side = 0, at = { 4000, 4000 }, attackerAt = { 5000, 4000 }, goal = { 4000, 4120 } },
		["to the other side"] = { side = 1, at = { 4000, 4000 }, attackerAt = { 5000, 4000 }, goal = { 4000, 3880 } },
		["up to the upper edge of the map"] = { side = 1, at = { 50, 50 }, attackerAt = { 1050, 50 }, goal = { 50, 0 } },
		["up to the left edge of the map"] = { side = 0, at = { 50, 50 }, attackerAt = { 50, 1050 }, goal = { 0, 50 } },
	}) do
		it("steps aside in front of the commander's queue after a hit, " .. name, function()
			world.random = function(low, high)
				return low == 0 and high == 1 and case.side or low
			end
			world.units[2].x, world.units[2].z = unpack(case.at)
			world.units[9].x, world.units[9].z = unpack(case.attackerAt)
			local dodge = { CMD.INSERT, { 0, CMD.MOVE, 0, case.goal[1], 50, case.goal[2] }, CMD.OPT_ALT }
			assert.are.same({ dodge }, ordersAfterHit(90))
		end)
	end

	it("retreats at once after a step aside", function()
		assert.are.equal(CMD.INSERT, ordersAfterHit(90)[1][1])
		world.units[2].health = 49
		assert.are.same({ moveTo(3500) }, careOrders(3))
	end)

	it("does not step aside on the way of its retreat, also after it has recovered", function()
		assert.are.same({ moveTo(3500) }, ordersAfterHit(49))
		world.units[2].health = 86
		assert.are.same({}, careOrders(3))
		world.units[2].health = 84
		assert.are.same({}, careOrders(13))
		world.units[2].currentCommand, world.units[2].health = nil, 83
		assert.are.equal(CMD.INSERT, careOrders(14)[1][1])
	end)

	for name, change in pairs({
		["a close enemy that it can shoot"] = function()
			world.enemy, world.units[9].x = 9, 4100
		end,
		["an aircraft"] = function()
			world.units[9].defID = PLANE
		end,
		["a lost attacker"] = function()
			world.units[9] = nil
		end,
	}) do
		it("does not step aside for " .. name, function()
			change()
			ordersAfterHit(90)
			assert.are.equal(0, #ordersOf(world, CMD.INSERT))
		end)
	end

	for height, steps in pairs({ [60] = 1, [61] = 0, [-60] = 1, [-61] = 0 }) do
		it("steps aside only onto ground of about its height, with a ledge of " .. height, function()
			world.ledgeFromZ, world.ledgeHeight = 4100, height
			assert.are.equal(steps, #ordersAfterHit(90))
		end)
	end

	it("steps aside for every second roll, with one roll in twenty turns under steady fire", function()
		local rolls = { 2, 1, 2, 1 }
		world.random = function(low, high)
			return low == 1 and high == 2 and table.remove(rolls, 1) or low
		end
		gadget = loadGadget(world)
		world.units[2].attacker = 9
		local turns = {}
		for turn = 1, 81 do
			world.units[2].health = 100 - turn / 2
			if #careOrders(turn) > 0 then
				turns[#turns + 1] = turn
				world.units[2].currentCommand = nil -- the step is done
			end
		end
		assert.are.same({ 22, 62 }, turns)
	end)

	for name, case in pairs({
		["a building position"] = { defID = SOLAR },
		["a metal spot"] = { defID = MEX, metalSpots = { { x = 5600, y = 50, z = 4000 } } },
		["a place on a metal map"] = { defID = MEX, metalSpots = false, blockedUntilX = 5600 },
	}) do
		it("leaves " .. name .. " far from home alone when careful or hurt", function()
			for _, state in ipairs({ { "builders", 100, 1 }, { "builders", 49, 0 }, { "com", 100, 0 } }) do
				local deathmode, health, expected = unpack(state)
				world.orders, world.energy = {}, 0.1
				world.modOptions = { deathmode = deathmode }
				world.metalSpots = case.metalSpots == nil and {} or case.metalSpots
				world.blockedUntilX = case.blockedUntilX or 0
				addUnit(world, 1, SOLAR, 0, 5600)
				addUnit(world, 2, COMMANDER, 0)
				gadget = loadGadget(world)
				world.units[2].x, world.units[2].health = 5400, health
				runTurn(gadget, 1)
				assert.are.equal(expected, #buildOrders(world, case.defID))
			end
		end)
	end

	for name, case in pairs({
		["calls an idle one back"] = { roll = 20, x = 5501, expected = CMD.MOVE },
		["lets an idle one build up to the end of the range"] = { roll = 20, x = 5500, expected = -RADAR },
		["does not send an idle one to another building"] = { roll = 11, x = 4000, expected = -RADAR },
	}) do
		it("keeps a careful commander near home: " .. name, function()
			world.modOptions, world.random = { deathmode = "com" }, projectRoll(case.roll)
			addUnit(world, 1, FACTORY, 0)
			gadget = loadGadget(world)
			world.units[2].x, world.units[2].commands = case.x, 0
			assert.are.equal(case.expected, careOrders(1)[1][1])
		end)
	end

	it("lets constructors build far from the home of a careful commander", function()
		world.modOptions, world.energy = { deathmode = "com" }, 0.1
		addUnit(world, 1, SOLAR, 0, 6000)
		addUnit(world, 3, CONSTRUCTOR, 0, 6000)
		runTurn(loadGadget(world), 1)
		assert.are.equal(1, #buildOrders(world, SOLAR))
	end)

	it("moves the home to where a commander retreated", function()
		world.modOptions = { deathmode = "com" }
		assert.are.same({ moveTo(3500) }, ordersAfterHit(74))
		world.units[2].health, world.units[2].commands, world.units[2].x = 100, 0, 5600
		assert.are.same({ moveTo(3500) }, careOrders(3))
	end)

	for name, case in pairs({
		["to the start when the base there stands"] = { goal = 4000 },
		["nowhere before the commander has recovered"] = { health = 84, goal = 3500 },
		["nowhere without a building at the start"] = { buildingX = 2999, goal = 3500 },
		["nowhere for a building of an enemy at the start"] = { team = ENEMY_TEAM, goal = 3500 },
		["nowhere while the turret that hit the commander stands"] = { attacker = TURRET, goal = 3500 },
		["nowhere while an armed enemy is seen in the base"] = { attackerX = 5000, goal = 3500 },
		["to the start while an armed enemy in the base is not seen"] = {
			attackerX = 5000,
			unseen = true,
			goal = 4000,
		},
		["to the start while an armed enemy in the base is only on radar"] = {
			attackerX = 5000,
			hiddenFrom = 0,
			goal = 4000,
		},
		["to the start with an unarmed enemy in the base"] = { attacker = TANK, attackerX = 5000, goal = 4000 },
		["to the start with an enemy aircraft over the base"] = { guest = { PLANE, ENEMY_TEAM }, goal = 4000 },
		["to the start with an armed ally in the base"] = { guest = { ARTILLERY, 1 }, goal = 4000 },
		["to the start with an own army unit in the base"] = { guest = { ARTILLERY, 0 }, goal = 4000 },
		["nowhere with only an own army unit at the start"] = {
			guest = { ARTILLERY, 0 },
			buildingX = 2999,
			goal = 3500,
		},
		["nowhere for a building of an ally at the start"] = { team = 1, goal = 3500 },
		["nowhere while another commander of the team retreats"] = {
			guest = { COMMANDER, 0 },
			guestHealth = 74,
			goal = 3500,
		},
		["to the start while another commander of the team is well"] = { guest = { COMMANDER, 0 }, goal = 4000 },
		["to the start while a commander of an allied team retreats"] = {
			guest = { COMMANDER, 1 },
			guestHealth = 74,
			goal = 4000,
		},
	}) do
		it("moves the home back " .. name, function()
			world.aiTeams, world.modOptions = 2, { deathmode = "own_com" }
			local unitDefs = table.shallowCopy(world.unitDefs) ---@type table<integer, table>
			unitDefs[PLANE] = unitDef("plane", { canMove = true, canFly = true, maxWeaponRange = 500 })
			world.unitDefs = unitDefs
			addUnit(world, 10, SOLAR, case.team or 0, case.buildingX or 3900)
			if case.guest then
				addUnit(world, 11, case.guest[1], case.guest[2], 3900)
				world.units[11].commands, world.units[11].health = 1, case.guestHealth
			end
			assert.are.same({ moveTo(3500) }, ordersAfterHit(74))
			world.units[9].defID, world.units[9].unseen = case.attacker or ARTILLERY, case.unseen
			world.units[9].x, world.units[9].hiddenFrom = case.attackerX or 5001, case.hiddenFrom
			world.units[2].health, world.units[2].commands, world.units[2].x = case.health or 85, 0, 5600
			assert.are.same({ moveTo(case.goal) }, careOrders(3))
		end)
	end

	it("moves the home back to the start also when the commander need not be careful", function()
		world.modOptions = { deathmode = "builders" }
		addUnit(world, 10, SOLAR, 0, 3900)
		assert.are.same({ moveTo(3500) }, ordersAfterHit(49))
		world.units[9].x, world.units[2].health = 5001, 85
		careOrders(3)
		world.units[2].x, world.units[2].health, world.units[2].attacker = 5600, 49, nil
		assert.are.same({ moveTo(4000) }, careOrders(4))
	end)

	it("takes the health of a replaced commander for no hit, and does not wait for its last step aside", function()
		assert.are.equal(CMD.INSERT, ordersAfterHit(90)[1][1])
		gadget:MetaUnitRemoved(2, COMMANDER, 0)
		gadget:MetaUnitAdded(2, COMMANDER, 0)
		world.units[2].currentCommand, world.units[2].health = nil, 80
		assert.are.same({}, careOrders(3))
		world.units[2].health = 70
		assert.are.equal(CMD.INSERT, careOrders(4)[1][1])
	end)

	it("keeps the home of the team, but not the retreat of a commander that was replaced", function()
		world.modOptions, world.metalSpots = { deathmode = "com" }, { { x = 4200, y = 50, z = 4000 } }
		world.units[2].health = 40
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		gadget:MetaUnitRemoved(2, COMMANDER, 0)
		world.units[2].health = 30
		assert.are.same({}, careOrders(2))

		world.units[2] = { defID = COMMANDER, team = 0, x = 5600, z = 4000, health = 80 }
		gadget:MetaUnitAdded(2, COMMANDER, 0)
		assert.are.same({ moveTo(4000) }, careOrders(3))
		world.units[2].x, world.units[2].commands = 4000, 0
		assert.are.equal(-MEX, careOrders(4)[1][1])
	end)
end)

describe("SimpleAI anti-air", function()
	local world ---@type SimpleAISpecWorld
	local gadget ---@type table

	before_each(function()
		world = newWorld({
			energy = 0.1,
			random = projectRoll(20),
			allyTeams = { [0] = 2, [1] = 2 },
		})
		local buildOptions = { SOLAR, MEX, TURRET, ANTI_AIR, SECOND_ANTI_AIR, THIRD_ANTI_AIR, RADAR }
		setConstructorOptions(world, buildOptions)
		world.unitDefs[COMMANDER] = unitDef("com", {
			canMove = true,
			isBuilder = true,
			buildOptions = buildOptions,
			customParams = { iscommander = true },
		})
		addUnit(world, 1, SOLAR, 0)
		addUnit(world, 2, CONSTRUCTOR, 0)
	end)

	local function addEnemy(defID, x)
		world.enemy = 9
		addUnit(world, 9, defID, ENEMY_TEAM, x)
	end

	local function addTurrets(count)
		for unitID = 101, 100 + count do
			addUnit(world, unitID, ANTI_AIR, 0, 1000, 1000)
		end
	end

	-- What the builders order in these turns. Anti-air turrets stand at the end of the turn.
	local function projects(first, last)
		local ordered = {}
		for turn = first, last do
			world.orders = {}
			runTurn(gadget, turn)
			for _, order in ipairs(world.orders) do
				local defID = -order.cmdID
				if defID > 0 then
					ordered[#ordered + 1] = defID
				end
				if defID == ANTI_AIR then
					local team = world.units[order.unitID].team
					addUnit(world, 200 + turn, ANTI_AIR, team, 1000, 1000)
					gadget:MetaUnitAdded(200 + turn, ANTI_AIR, team)
				end
			end
		end
		return ordered
	end

	-- Each enemy is at the end of the sight range of one, and out of that of the other.
	for observer, case in pairs({
		["a constructor"] = { defID = CONSTRUCTOR, buildingX = 2800, enemyX = 4500 },
		["a commander"] = { defID = COMMANDER, buildingX = 2800, enemyX = 4500 },
		["a building"] = { defID = CONSTRUCTOR, buildingX = 4500, enemyX = 6000 },
	}) do
		for name, enemy in pairs({
			["comes first when it sees an aircraft"] = { defID = PLANE, expected = ANTI_AIR },
			["does not come first when an aircraft is too far away"] = { defID = PLANE, offset = 1, expected = SOLAR },
			["does not come first when it has something on radar"] = {
				defID = PLANE,
				hiddenFrom = 2,
				expected = SOLAR,
			},
			["does not come first when it sees a ground unit"] = { defID = TANK, expected = SOLAR },
		}) do
			it("of " .. observer .. " " .. name, function()
				addUnit(world, 1, SOLAR, 0, case.buildingX)
				addUnit(world, 2, case.defID, 0)
				addEnemy(enemy.defID, case.enemyX + (enemy.offset or 0))
				world.units[9].hiddenFrom = enemy.hiddenFrom
				gadget = loadGadget(world)
				assert.are.same({ enemy.expected }, projects(1, 1))
			end)
		end
	end

	it("ends at two turrets after a sighting, and one that is lost is replaced", function()
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		assert.are.same({ ANTI_AIR, ANTI_AIR, SOLAR, SOLAR }, projects(1, 4))
		world.units[201] = nil
		gadget:MetaUnitRemoved(201, ANTI_AIR, 0)
		assert.are.same({ ANTI_AIR, SOLAR }, projects(5, 6))
	end)

	it("is one of the first two types that the builder can build", function()
		world.random = function(low, high)
			return low == 1 and high or low
		end
		addUnit(world, 3, SOLAR, 0) -- the last unit found, next to which the builder builds
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		assert.are.same({ SECOND_ANTI_AIR }, projects(1, 1))
	end)

	for name, case in pairs({
		["on land"] = { groundHeight = 50, options = { FLOATING_ANTI_AIR, ANTI_AIR }, expected = ANTI_AIR },
		["on water"] = {
			groundHeight = -50,
			options = { ANTI_AIR, SECOND_ANTI_AIR, FLOATING_ANTI_AIR },
			expected = FLOATING_ANTI_AIR,
		},
	}) do
		it("is of a type that can stand where the builder is, " .. name, function()
			world.minHeight, world.groundHeight = -100, case.groundHeight
			world.unitDefs[CONSTRUCTOR].buildOptions = case.options
			addEnemy(PLANE, 4400)
			gadget = loadGadget(world)
			assert.are.same({ case.expected }, projects(1, 1))
		end)
	end

	it("leaves no other project for the visit", function()
		world.metal, world.energy = 0.1, 0.8
		world.metalSpots = { { x = 4200, y = 50, z = 4000 } }
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		assert.are.same({ ANTI_AIR }, projects(1, 1))
	end)

	for deathmode, expected in pairs({ builders = { ANTI_AIR }, own_com = {} }) do
		it("keeps a careful commander near home, with deathmode: " .. deathmode, function()
			world.modOptions = { deathmode = deathmode }
			addUnit(world, 1, SOLAR, 0, 5600)
			addUnit(world, 2, COMMANDER, 0)
			addEnemy(PLANE, 5800)
			gadget = loadGadget(world)
			world.units[2].x = 5400
			assert.are.same(expected, projects(1, 1))
		end)
	end

	it("is wanted in the same number after another sighting or a loss with fewer turrets", function()
		addTurrets(4)
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		gadget:UnitDestroyed(50, TANK, 0, 9, PLANE, ENEMY_TEAM, 1)
		for unitID = 101, 103 do
			world.units[unitID] = nil
			gadget:MetaUnitRemoved(unitID, ANTI_AIR, 0)
		end
		gadget:UnitDestroyed(51, TANK, 0, 9, PLANE, ENEMY_TEAM, 1)
		assert.are.same({ ANTI_AIR, ANTI_AIR, ANTI_AIR, ANTI_AIR, SOLAR }, projects(1, 5))
	end)

	for name, case in pairs({
		["a turret"] = { roll = 2, count = 1 },
		["any other building"] = { roll = 20, count = 1 },
		["any other building of a commander"] = { defID = COMMANDER, roll = 20, count = 1 },
		["the corners of an extractor"] = { roll = 20, metal = 0.1, count = 4 },
	}) do
		it("is no choice from the eighth turret on for " .. name, function()
			world.energy, world.metal = 0.8, case.metal or 0.5
			world.metalSpots = case.metal and { { x = 4200, y = 50, z = 4000 } } or {}
			local defID = case.defID or CONSTRUCTOR
			world.unitDefs[defID].buildOptions = { MEX, ANTI_AIR, TURRET }
			addUnit(world, 2, defID, 0)
			world.random = function(low, high)
				return low == 0 and (high == 20 and case.roll or high == 1 and 1) or low
			end
			addTurrets(7)
			gadget = loadGadget(world)
			runTurn(gadget, 1)
			assert.are.equal(case.count, #buildOrders(world, ANTI_AIR))
			gadget:MetaUnitAdded(108, ANTI_AIR, 0)
			gadget:MetaUnitRemoved(2, defID, 0) -- forgets the metal spot
			world.orders = {}
			runTurn(gadget, 2)
			assert.are.equal(0, #buildOrders(world, ANTI_AIR))
			assert.are.equal(case.count, #buildOrders(world, TURRET))
		end)
	end

	it("is wanted by the team of the commander that saw the aircraft, not by the one whose slot it is", function()
		world.aiTeams = 2
		addUnit(world, 1, SOLAR, 0, 1000)
		addUnit(world, 2, CONSTRUCTOR, 0, 1000)
		addUnit(world, 3, COMMANDER, 1)
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		assert.are.same({ SOLAR, ANTI_AIR, SOLAR }, projects(1, 3))
	end)

	for name, case in pairs({
		["gains a turret for a unit lost to an enemy aircraft"] = { attacker = PLANE, expected = { ANTI_AIR, SOLAR } },
		["gains the eighth turret"] = { attacker = PLANE, turrets = 7, expected = { ANTI_AIR, SOLAR } },
		["gains no ninth turret"] = { attacker = PLANE, turrets = 8, expected = { SOLAR, SOLAR } },
		["gains a turret on top of the replacement of one lost to an enemy aircraft"] = {
			attacker = PLANE,
			turrets = 2,
			lostTurret = 101,
			expected = { ANTI_AIR, ANTI_AIR, SOLAR },
		},
		["ignores a unit lost to an allied aircraft"] = {
			attacker = PLANE,
			attackerTeam = 1,
			expected = { SOLAR, SOLAR },
		},
		["ignores a unit lost to a ground unit"] = { attacker = TANK, expected = { SOLAR, SOLAR } },
		["ignores a unit lost without an attacker"] = { expected = { SOLAR, SOLAR } },
		["ignores a unit that another team lost"] = {
			attacker = PLANE,
			attackerTeam = 0,
			team = ENEMY_TEAM,
			expected = { SOLAR, SOLAR },
		},
	}) do
		it(name, function()
			world.aiTeams = 2
			addTurrets(case.turrets or 3)
			gadget = loadGadget(world)
			local attackerTeam = case.attacker and (case.attackerTeam or ENEMY_TEAM)
			local lostDefID = case.lostTurret and ANTI_AIR or TANK
			world.units[case.lostTurret or 50] = nil
			gadget:MetaUnitRemoved(case.lostTurret or 50, lostDefID, case.team or 0)
			gadget:UnitDestroyed(50, lostDefID, case.team or 0, case.attacker and 9, case.attacker, attackerTeam, 1)
			assert.are.same(case.expected, projects(1, #case.expected * 2 - 1)) -- the ally's turns are in between
		end)
	end

	for name, case in pairs({
		["gains a turret when an aircraft that nobody sees hits the commander"] = {
			attacker = PLANE,
			expected = { ANTI_AIR, SOLAR },
		},
		["ignores a hit of the commander by a ground unit"] = { attacker = ARTILLERY, expected = { SOLAR, SOLAR } },
	}) do
		it(name, function()
			addTurrets(3)
			addUnit(world, 2, COMMANDER, 0)
			addUnit(world, 9, case.attacker, ENEMY_TEAM, 6000)
			world.units[2].attacker = 9
			gadget = loadGadget(world)
			assert.are.same({ SOLAR }, projects(1, 1))
			world.units[2].health = 90
			assert.are.same(case.expected, projects(2, 3))
		end)
	end

	for name, prepare in pairs({
		["that has none among its options"] = function()
			world.unitDefs[CONSTRUCTOR].buildOptions = { SOLAR, TURRET }
		end,
		["that may not build it at the moment"] = function()
			world.blockedDefs[ANTI_AIR] = CONSTRUCTOR
		end,
	}) do
		it("does not keep a builder from its usual projects " .. name, function()
			prepare()
			addEnemy(PLANE, 4400)
			gadget = loadGadget(world)
			assert.are.same({ SOLAR }, projects(1, 1))
		end)
	end

	it("uses up the search for a position of the visit, after which an extractor is still ordered", function()
		world.metal, world.energy, world.blockedUntilX = 0.1, 0.8, 4200
		world.metalSpots = { { x = 4200, y = 50, z = 4000 } }
		world.unitDefs[CONSTRUCTOR].buildOptions = { SOLAR, MEX, ANTI_AIR }
		addEnemy(PLANE, 4400)
		local rolls = { 0, 20 }
		world.random = function(low, high)
			return low == 0 and (high == 20 and table.remove(rolls, 1) or high) or low
		end
		gadget = loadGadget(world)
		assert.are.same({ MEX }, projects(1, 1))
		assert.are.same({ 300, 600, 900, 1200, 1500 }, world.ringQueries)
	end)

	it("leaves every other visit to the usual projects while it fits nowhere", function()
		world.unplaceableDef = ANTI_AIR
		addEnemy(PLANE, 4400)
		gadget = loadGadget(world)
		for turn, expected in ipairs({ {}, { SOLAR }, {}, { SOLAR }, {} }) do
			assert.are.same(expected, projects(turn, turn))
		end
		gadget:MetaUnitRemoved(2, CONSTRUCTOR, 0) -- the next builder has the same ID
		world.unplaceableDef = nil
		assert.are.same({ ANTI_AIR }, projects(6, 6))
	end)
end)

describe("SimpleAI factory count", function()
	local world ---@type SimpleAISpecWorld
	local gadget ---@type table

	local function factoriesOrdered(turn)
		world.orders = {}
		runTurn(gadget, turn)
		return #buildOrders(world, FACTORY)
	end

	before_each(function()
		world = newWorld({ random = projectRoll(6) })
		addUnit(world, 1, SOLAR, 0) -- the first unit found, next to which the builder builds
		addUnit(world, 2, FACTORY, 0)
		addUnit(world, 3, CONSTRUCTOR, 0)
	end)

	it("starts from the factories already on the map", function()
		gadget = loadGadget(world)
		assert.are.equal(0, factoriesOrdered(1))
	end)

	it("leaves out a factory that is being destroyed", function()
		world.units[2].dead = true
		gadget = loadGadget(world)
		assert.are.equal(1, factoriesOrdered(1))
	end)

	it("follows captures and gifts", function()
		gadget = loadGadget(world)
		world.units[2].team = ENEMY_TEAM
		gadget:MetaUnitRemoved(2, FACTORY, 0)
		gadget:MetaUnitAdded(2, FACTORY, ENEMY_TEAM)
		assert.are.equal(1, factoriesOrdered(1))

		world.units[2].team = 0
		gadget:MetaUnitAdded(2, FACTORY, 0)
		assert.are.equal(0, factoriesOrdered(2))
	end)

	it("keeps counting a factory type while one of two is left", function()
		addUnit(world, 4, FACTORY, 0)
		world.metal, world.energy = 0.8, 0.8
		gadget = loadGadget(world)
		world.units[4] = nil
		gadget:MetaUnitRemoved(4, FACTORY, 0)
		assert.are.equal(0, factoriesOrdered(1))
		world.units[2] = nil
		gadget:MetaUnitRemoved(2, FACTORY, 0)
		assert.are.equal(1, factoriesOrdered(2))
	end)

	it("lets a team without a factory order one again when the first order was lost", function()
		world.units[2] = nil
		gadget = loadGadget(world)
		assert.are.equal(1, factoriesOrdered(1))
		assert.are.equal(1, factoriesOrdered(2))
	end)

	local AIR_FACTORY = 13

	-- A second factory type that the team does not own, among the options of the constructor.
	local function addAirFactory(buildOptions, product)
		setConstructorOptions(world, buildOptions or { FACTORY, AIR_FACTORY, RADAR })
		world.unitDefs[AIR_FACTORY] = buildingDef("ap", { isFactory = true, buildOptions = { product or PLANE } })
	end

	for name, case in pairs({
		["another building when a rich team owns every type"] = { metal = 0.8, roll = 6, expected = RADAR },
		["a new type for a rich team"] = { metal = 0.8, roll = 10, missing = true, expected = AIR_FACTORY },
		["other buildings on high rolls, as the new type may fit nowhere"] = {
			metal = 0.8,
			roll = 14,
			missing = true,
			expected = RADAR,
		},
		["another building for a team that is rich in metal only"] = {
			metal = 0.8,
			energy = 0.5,
			roll = 10,
			missing = true,
			expected = RADAR,
		},
		["a new type that produces only constructors"] = {
			metal = 0.8,
			roll = 6,
			missing = true,
			product = CONSTRUCTOR,
			expected = AIR_FACTORY,
		},
		["a new type for a team that is not rich, on one roll"] = {
			metal = 0.5,
			roll = 6,
			missing = true,
			expected = AIR_FACTORY,
		},
		["another building for a team that is not rich, on the next roll"] = {
			metal = 0.5,
			roll = 7,
			missing = true,
			expected = RADAR,
		},
		["no new type that has nothing to produce"] = {
			metal = 0.8,
			roll = 6,
			missing = true,
			product = GEO,
			expected = RADAR,
		},
	}) do
		it("leads to " .. name, function()
			world.metal, world.energy, world.random = case.metal, case.energy or 0.8, projectRoll(case.roll)
			if case.missing then
				addAirFactory(nil, case.product)
			end
			gadget = loadGadget(world)
			runTurn(gadget, 1)
			assert.are.equal(1, #buildOrders(world, case.expected))
			assert.are.equal(case.expected == AIR_FACTORY and 0 or 1, #buildOrders(world, RADAR))
		end)
	end

	for name, case in pairs({
		["a generator"] = { energy = 0.1 },
		["an extractor"] = { energy = 0.9, spotX = 4200 },
		["a converter"] = { energy = 0.9 },
	}) do
		it("leads to a new type on one roll also when the team needs " .. name, function()
			addAirFactory({ SOLAR, MEX, CONVERTER, FACTORY, AIR_FACTORY })
			world.metal, world.energy = 0.1, case.energy
			world.metalSpots = { case.spotX and { x = case.spotX, y = 50, z = 4000 } }
			gadget = loadGadget(world)
			runTurn(gadget, 1)
			assert.are.equal(1, #buildOrders(world, AIR_FACTORY))
		end)
	end

	it("delays the next factory by thirty projects after ordering one", function()
		addAirFactory()
		gadget = loadGadget(world)
		local turns = {}
		for turn = 1, 32 do
			world.orders = {}
			runTurn(gadget, turn)
			if #buildOrders(world, AIR_FACTORY) > 0 then
				turns[#turns + 1] = turn
			end
		end
		assert.are.same({ 1, 31 }, turns)
	end)

	it("does not delay the next factory after finding no position for one", function()
		addAirFactory({ FACTORY, AIR_FACTORY, MEX })
		world.metalSpots, world.blockedUntilX = { { x = 4200, y = 50, z = 4000 } }, 4200
		local rolls = { 6, 1, 6 }
		world.random = function(low, high)
			return low == 0 and high == 20 and (table.remove(rolls, 1) or high) or low
		end
		gadget = loadGadget(world)
		runTurn(gadget, 1)
		assert.are.equal(1, #buildOrders(world, MEX))
		world.blockedUntilX = 0
		runTurn(gadget, 2)
		assert.are.equal(1, #buildOrders(world, AIR_FACTORY))
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/ai_simpleai.lua"
local SLOT_FRAMES = 15
local ENEMY_TEAM = 20

local COMMANDER, CONSTRUCTOR, FACTORY, TANK = 1, 2, 3, 4
local MEX, SOLAR, GEO, TIDAL = 5, 6, 7, 8
local CONVERTER, TURRET, TORPEDO_LAUNCHER, STORAGE = 9, 10, 11, 12

local CMD = { MOVE = 10, FIGHT = 16, RECLAIM = 90, REPAIR = 40, FIRE_STATE = 45, MOVE_STATE = 50, ATTACK = 20 }
CMD.MANUALFIRE, CMD.DGUN = 105, 105
CMD.OPT_SHIFT, CMD.OPT_CTRL, CMD.OPT_ALT = 32, 64, 128

local function unitDef(name, fields)
	local def = {
		name = name,
		xsize = 4,
		zsize = 4,
		customParams = {},
		modCategories = {},
		weapons = {},
		buildOptions = {},
		transportCapacity = 0,
		extractsMetal = 0,
		energyMake = 0,
		windGenerator = 0,
		tidalGenerator = 0,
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

local EVERY_BUILDING = { FACTORY, MEX, SOLAR, GEO, TIDAL, CONVERTER, TURRET, TORPEDO_LAUNCHER, STORAGE }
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
	[TANK] = unitDef("tank", { canMove = true }),
	[MEX] = buildingDef("mex", { extractsMetal = 0.001 }),
	[SOLAR] = buildingDef("solar", { energyMake = 20 }),
	[GEO] = buildingDef("geo", { energyMake = 300, needGeo = true }),
	[TIDAL] = buildingDef("tidal", { tidalGenerator = 1, minWaterDepth = 20 }),
	[CONVERTER] = buildingDef("conv", { customParams = { energyconv_capacity = 70, energyconv_efficiency = 0.01 } }),
	[TURRET] = buildingDef("llt", { weapons = { { weaponDef = 1 } } }),
	[TORPEDO_LAUNCHER] = buildingDef("legctl", { weapons = { { weaponDef = 1 } } }),
	[STORAGE] = buildingDef("mstor", {}),
}

---@class SimpleAISpecWorld
---@field units table<integer, { defID: integer, team: integer, x: number, z: number, commands: integer?, health: number? }>
---@field aiTeams integer
---@field metal number share of the storage
---@field energy number share of the storage
---@field minHeight number
---@field metalSpots table[]
---@field blockedUntilX number building positions with a lower x are not free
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
		units = {},
		aiTeams = 1,
		metal = 0.5,
		energy = 0.8,
		minHeight = 10,
		metalSpots = {},
		blockedUntilX = 0,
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

	-- A read of one property of a unit, nil once the unit is gone.
	local function reader(read)
		return function(unitID)
			world.queries = world.queries + 1
			local unit = world.units[unitID]
			if unit then
				return read(unit)
			end
		end
	end

	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		tracy = { ZoneBeginN = function() end, ZoneEnd = function() end },
		includes = { ["luarules/gadgets/include/position_checks.lua"] = {} },
		GG = { resource_spot_finder = { metalSpotsList = world.metalSpots } },
		BAR = {},
		UnitDefs = world.unitDefs,
		WeaponDefs = { { range = 300, reload = 1 }, { range = 250, reload = 1, manualFire = true } },
		CMD = CMD,
		GameCMD = { WANT_CLOAK = 37382 },
		Game = { gameShortName = "BYAR", mapSizeX = 8192, mapSizeZ = 8192, windMin = 5, windMax = 20 },
		math = {
			random = function(low, high)
				return world.random(low, high)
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
				return teamID ~= ENEMY_TEAM and "SimpleAI" or ""
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, true, "", teamID
			end,
			GetModOptions = function()
				return {}
			end,
			GetGroundExtremes = function()
				return world.minHeight, 100, world.minHeight, 100
			end,
			GetGroundHeight = function()
				return 50
			end,
			GetTeamResources = function(_, resource)
				return world[resource] * 1000, 1000
			end,
			SetTeamResource = function() end,
			GetTeamUnits = function(teamID)
				return unitIDsWhere(function(unit)
					return unit.team == teamID
				end)
			end,
			GetUnitsInCylinder = function(x, z, radius)
				if radius == 128 then
					world.mexQueries = world.mexQueries + 1
				else
					world.ringQueries[#world.ringQueries + 1] = radius
				end
				return unitIDsWhere(function(unit)
					return (unit.x - x) ^ 2 + (unit.z - z) ^ 2 <= radius ^ 2
				end)
			end,
			GetUnitsInRectangle = function()
				return {}
			end,
			TestBuildOrder = function(_, x)
				return x < world.blockedUntilX and 0 or 2
			end,
			GetUnitDefID = function(unitID)
				return world.units[unitID] and world.units[unitID].defID
			end,
			GetUnitIsDead = function()
				return false
			end,
			GetUnitTeam = reader(function(unit)
				return unit.team
			end),
			GetUnitPosition = reader(function(unit)
				return unit.x, 50, unit.z
			end),
			GetUnitHealth = reader(function(unit)
				return unit.health or 100, 100
			end),
			GetUnitCommandCount = reader(function(unit)
				return unit.commands or 0
			end),
			GetUnitNearestEnemy = function(unitID, range)
				local unit = assert(world.units[unitID], "asked about a unit that is gone")
				world.visits[unitID] = (world.visits[unitID] or 0) + 1
				world.visitCount = world.visitCount + 1
				local enemy = world.enemy and world.units[world.enemy]
				if enemy and (enemy.x - unit.x) ^ 2 + (enemy.z - unit.z) ^ 2 <= range ^ 2 then
					return world.enemy
				end
			end,
			GetFullBuildQueue = function()
				return {}
			end,
			GiveOrderToUnit = function(unitID, cmdID, params, options)
				params = type(params) == "table" and { unpack(params) } or { params }
				world.orders[#world.orders + 1] = { unitID = unitID, cmdID = cmdID, params = params, options = options }
			end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	env.gadget:Initialize()
	return env.gadget
end

---@param world SimpleAISpecWorld
local function addUnit(world, unitID, defID, team, x, z)
	world.units[unitID] = { defID = defID, team = team, x = x or 4000, z = z or 4000 }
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

	it("asks nothing about buildings that take no orders", function()
		local world = newWorld()
		for unitID, defID in ipairs({ MEX, SOLAR, TURRET, STORAGE }) do
			addUnit(world, unitID, defID, 0)
		end
		runTurn(loadGadget(world), 1)
		assert.are.equal(0, world.queries)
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
		assert.are.equal(4, #buildOrders(world, TURRET))
		assert.are.equal(2, world.mexQueries)
	end)

	it("try another project after finding no building position", function()
		local rolls = { 0, 20 }
		local world = newWorld({
			metal = 0.1,
			blockedUntilX = math.huge,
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
		local world = newWorld({ blockedUntilX = 5500, energy = 0.1 })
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
		local world = newWorld({ energy = 0.1 })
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
		world.unitDefs[CONSTRUCTOR] = unitDef("con", { canMove = true, isBuilder = true, buildOptions = buildOptions })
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
end)

describe("SimpleAI orders", function()
	local world ---@type SimpleAISpecWorld

	before_each(function()
		world = newWorld({ random = projectRoll(20), enemy = 9 })
		addUnit(world, 1, SOLAR, 0)
		addUnit(world, 9, TANK, ENEMY_TEAM, 4100)
	end)

	it("send an army unit to fight towards the enemy", function()
		addUnit(world, 2, TANK, 0, 2500)
		runTurn(loadGadget(world), 1)
		local order = { unitID = 2, cmdID = CMD.FIGHT, params = { 4000, 50, 3900 } }
		order.options = CMD.OPT_SHIFT + CMD.OPT_ALT + CMD.OPT_CTRL
		assert.are.same({ order }, world.orders)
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

	it("fire a commander's manual weapon at the enemy's position", function()
		addUnit(world, 2, COMMANDER, 0)
		runTurn(loadGadget(world), 1)
		assert.are.same({ 4100, 50, 4000, 0 }, ordersOf(world, CMD.MANUALFIRE)[1].params)
	end)

	it("reach idle units only, one unit per factory", function()
		addUnit(world, 2, TANK, 0, 3000)
		addUnit(world, 3, CONSTRUCTOR, 0, 3000)
		addUnit(world, 4, FACTORY, 0, 3000)
		for unitID = 2, 4 do
			world.units[unitID].commands = 1
		end
		local gadget = loadGadget(world)
		runTurn(gadget, 1)
		assert.are.same({}, world.orders)

		for unitID = 2, 4 do
			world.units[unitID].commands = 0
		end
		runTurn(gadget, 2)
		assert.are.equal(3, #world.orders)
		assert.are.equal(2, ordersOf(world, CMD.FIGHT)[1].unitID)
		assert.are.equal(3, buildOrders(world, STORAGE)[1].unitID)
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

	it("delays the next factory after ordering one, not after finding no position", function()
		local AIR_FACTORY = 13
		world.unitDefs = { [AIR_FACTORY] = buildingDef("ap", { isFactory = true, buildOptions = { TANK } }) }
		for defID, def in pairs(UNIT_DEFS) do
			world.unitDefs[defID] = def
		end
		world.unitDefs[CONSTRUCTOR] =
			unitDef("con", { canMove = true, isBuilder = true, buildOptions = { FACTORY, AIR_FACTORY, STORAGE } })
		world.metal, world.blockedUntilX = 0.8, math.huge
		local pick = 1
		world.random = function(low, high)
			if low == 1 and high == 2 then -- the two factory types in turn
				pick = 3 - pick
				return pick
			end
			return projectRoll(6)(low, high)
		end
		gadget = loadGadget(world)

		local ordered = {}
		for turn = 1, 3 do
			runTurn(gadget, turn)
			ordered[turn] = #buildOrders(world, AIR_FACTORY)
			world.blockedUntilX = 0
		end
		assert.are.same({ 0, 1, 1 }, ordered)
	end)
end)

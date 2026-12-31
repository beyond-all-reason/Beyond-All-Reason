-- The unit classes of luarules/simpleai/defs.lua, and what luarules/simpleai/economy.lua orders in factories and which
-- factory it adds

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GUN, TASER, INTERCEPTOR = 1, 2, 3
local DRONES, HARMLESS = 4, 5
local WEAPON_DEFS = {
	{ range = 300, interceptor = 0 },
	{ range = 300, interceptor = 0, paralyzer = true },
	{ interceptor = 1 },
	{ range = 1200, interceptor = 0, damages = { [0] = 1 }, customParams = { carried_unit = "drone" } },
	{ range = 1280, interceptor = 0, damages = { [0] = 1 } },
} ---@type table<string, any>[]
for _, weaponDef in ipairs(WEAPON_DEFS) do
	weaponDef.damages, weaponDef.customParams = weaponDef.damages or { [0] = 100 }, weaponDef.customParams or {}
end

local COMMANDER, CONSTRUCTOR, BOT_LAB, VEHICLE_PLANT, AIR_PLANT, HOVER_PLANT, SHIPYARD = 1, 2, 3, 4, 5, 6, 7
local PEEWEE, ROCKO, HAMMER, WARRIOR, RECTOR, ANTI_AIR = 11, 12, 13, 14, 15, 16
local JAMMER, SPY, BOMB, SCOUT, STUNNER, ENGINEER = 17, 18, 19, 20, 21, 22
local AIR_CONSTRUCTOR, HOVER_CONSTRUCTOR, ADVANCED_LAB, GANTRY = 23, 24, 25, 26
local NOT_WANTED = { JAMMER, SPY, BOMB, SCOUT, STUNNER, ENGINEER }
local BUILDER_ID, FACTORY_ID, SECOND_FACTORY_ID = 101, 102, 103

local function unitDef(fields)
	local def = {
		name = "unit",
		xsize = 4,
		zsize = 4,
		deathExplosion = "noweapon",
		canMove = true,
		speed = 60,
		health = 1000,
		metalCost = 100,
		energyCost = 0,
		customParams = {},
		modCategories = { notsub = true },
		weapons = {},
		buildOptions = {},
		transportCapacity = 0,
		metalStorage = 0,
		energyStorage = 0,
		extractsMetal = 0,
		energyMake = 0,
		energyUpkeep = 0,
		radarDistance = 0,
		radarDistanceJam = 0,
		windGenerator = 0,
		tidalGenerator = 0,
		maxWeaponRange = 0,
		buildDistance = 128,
		reclaimSpeed = 0,
		minWaterDepth = -10e6,
		maxWaterDepth = 10e6,
	}
	for key, value in pairs(fields) do
		def[key] = value
	end
	return def
end

local function armed(metalCost, fields)
	local def = unitDef(fields or {})
	def.metalCost, def.weapons = metalCost, def.weapons[1] and def.weapons or { { weaponDef = GUN } }
	return def
end

local function builder(metalCost, buildOptions, fields)
	local def = unitDef(fields or {})
	def.metalCost, def.isBuilder, def.buildOptions = metalCost, true, buildOptions
	return def
end

local function factory(metalCost, buildOptions, fields)
	local def = builder(metalCost, buildOptions, fields)
	def.isFactory, def.isBuilding, def.isImmobile, def.maxWaterDepth = true, true, true, 0
	return def
end

local LAND_FACTORIES = { BOT_LAB, VEHICLE_PLANT }
local EVERY_FACTORY = { AIR_PLANT, HOVER_PLANT, SHIPYARD, VEHICLE_PLANT, BOT_LAB, ADVANCED_LAB, GANTRY }

-- The costs of the army units are those of Armada's bot lab.
local UNIT_DEFS = {
	[COMMANDER] = builder(2500, EVERY_FACTORY, { customParams = { iscommander = true } }),
	[CONSTRUCTOR] = builder(110, LAND_FACTORIES),
	[ENGINEER] = builder(60, { BOT_LAB }),
	[AIR_CONSTRUCTOR] = builder(120, LAND_FACTORIES, { canFly = true }),
	[HOVER_CONSTRUCTOR] = builder(120, LAND_FACTORIES, { modCategories = { notsub = true, hover = true } }),
	[PEEWEE] = armed(75),
	[ROCKO] = armed(120),
	[HAMMER] = armed(130),
	[WARRIOR] = armed(270),
	[RECTOR] = unitDef({ canResurrect = true, isBuilder = true }),
	[ANTI_AIR] = armed(125, { customParams = { unitgroup = "aa" } }),
	[JAMMER] = unitDef({}),
	[SPY] = armed(100, { isBuilder = true }),
	[BOMB] = armed(100, { customParams = { unitgroup = "explo" } }),
	[SCOUT] = armed(21, { modCategories = { notsub = true, groundscout = true } }),
	[STUNNER] = armed(100, { weapons = { { weaponDef = TASER } } }),
	[BOT_LAB] = factory(500, {
		ENGINEER, -- cheaper than the constructor
		CONSTRUCTOR,
		JAMMER,
		SPY,
		BOMB,
		SCOUT,
		STUNNER,
		PEEWEE,
		ROCKO,
		HAMMER,
		WARRIOR,
		RECTOR,
		ANTI_AIR,
	}),
	[VEHICLE_PLANT] = factory(600, { CONSTRUCTOR, HAMMER }),
	[AIR_PLANT] = factory(650, { AIR_CONSTRUCTOR, PEEWEE }),
	[HOVER_PLANT] = factory(670, { HOVER_CONSTRUCTOR, PEEWEE }, { customParams = { techlevel = "1.5" } }),
	[SHIPYARD] = factory(450, { CONSTRUCTOR, PEEWEE }, { minWaterDepth = 30 }),
	[ADVANCED_LAB] = factory(2600, { CONSTRUCTOR, WARRIOR }, { customParams = { techlevel = "2" } }),
	[GANTRY] = factory(7900, { WARRIOR }, { customParams = { techlevel = "3" } }),
}
UNIT_DEFS[SHIPYARD].maxWaterDepth = 10e6

---@class SimpleAIFactoryWorld
---@field ai SimpleAIContext
---@field gadget table
---@field metal number
---@field energy number share of its storage of 1000, like metal
---@field income number? what the engine calls the income
---@field used number so far, next to the metal it is spending
---@field spending number metal per second
---@field excess number so far
---@field sent number so far
---@field height number of the ground at the builder
---@field wetShare number of the map below water
---@field queue integer units that every factory has yet to build
---@field products integer[] ordered in factories
---@field placed integer[] buildings that found a place
---@field fitsNowhere table<integer, boolean?>
---@field isSearching boolean? the search for a place goes on at the next visit
---@field blocked table<integer, boolean?>
---@field slipRoll number
---@field pick integer
---@field draws integer

---Team 0 is played, and it is always its turn.
---@return SimpleAIFactoryWorld
local function newWorld(setup)
	setup = setup or {}
	local world = { metal = 0.5, energy = 0.8, income = setup.income or 0, used = 0, excess = 0, sent = 0, height = 50 }
	world.spending = setup.spending or 0
	world.queue, world.products, world.placed, world.wetShare = 0, {}, {}, setup.wetShare or 0
	world.fitsNowhere, world.blocked, world.slipRoll, world.pick, world.draws = {}, setup.blocked or {}, 99, 1, 0
	local game = SimpleAISupport.load({
		teams = { [0] = setup.luaAI or "SimpleAI", [1] = false },
		teamKeys = { [0] = { simpleai_level = setup.level or "hard" } },
		dials = setup.dials or { menders = 0 },
		spring = {
			GetGroundExtremes = function()
				local lowest = setup.isDry and 10 or -100
				return lowest, 100, lowest, 100
			end,
			GetTeamResources = function(_, resource)
				return world[resource] * 1000, 1000, 0, world.income
			end,
			GetTeamResourceStats = function()
				return world.used + world.spending * world.ai.slotFrame / 30, 0, world.excess, 0, world.sent
			end,
			GetFactoryCommandCount = function()
				return world.queue
			end,
			GetUnitPosition = function()
				return 4000, 50, 4000
			end,
			GetUnitBuildFacing = function()
				return 0
			end,
			GetUnitCurrentCommand = function() end,
			GetGroundHeight = function(x, z)
				return x == 4000 and z == 4000 and world.height or x < world.wetShare * 8192 and -10 or 50
			end,
			GiveOrderToUnit = function(_, cmdID)
				world.products[#world.products + 1] = -cmdID
			end,
		},
	})
	local env, ai = game.env, assert(game.ai)
	env.UnitDefs, env.WeaponDefs = setup.unitDefs or UNIT_DEFS, WEAPON_DEFS
	env.Game.mapSizeX, env.Game.mapSizeZ = 8192, 8192
	env.GG.BuildBlocking = {
		IsUnitBlocked = function(unitDefID)
			return world.blocked[unitDefID] or false
		end,
	}
	env.math.random = function(low, high)
		world.draws = world.draws + 1
		if high == 99 then
			return world.slipRoll
		end
		return high == 20 and 6 or low == 1 and math.min(world.pick, high) or low
	end
	-- Both have run already, without unit defs. Their tables stay the same, so the other files see what they add.
	SpecEnv.include(env, SimpleAISupport.FOLDER .. "defs.lua")(ai)
	ai.SimpleBuildOrder = function(builderID, unitDefID)
		ai.searchRing[builderID] = world.isSearching and 6 or nil
		if world.fitsNowhere[unitDefID] then
			return false
		end
		world.placed[#world.placed + 1] = unitDefID
		return true, true, 4000, 4000, 0
	end
	ai.OpenSpot, ai.AskEscort = function() end, function() end
	SpecEnv.include(env, SimpleAISupport.FOLDER .. "economy.lua")(ai)
	ai.slotTeamID = 0
	world.ai, world.gadget = ai, game.gadget
	return world
end

---What the factory is told to build at one visit.
---@param world SimpleAIFactoryWorld
local function visitFactory(world, factoryID, factoryDefID)
	world.products = {}
	world.ai.SimpleFactoryProjectSelection(factoryID or FACTORY_ID, factoryDefID or BOT_LAB, 0)
	return world.products
end

---The factory that the commander adds at one visit, nil for none.
---@param world SimpleAIFactoryWorld
---@param builderDefID integer? of another builder than the commander
local function newFactory(world, frame, builderDefID)
	world.ai.slotFrame, world.placed = frame or world.ai.slotFrame, {}
	world.ai.teams[0].extractors = 3
	world.ai.DropPlan(BUILDER_ID) -- as the gadget does for an idle builder
	world.ai.SimpleConstructionProjectSelection(BUILDER_ID, builderDefID or COMMANDER, 0)
	return world.placed[1]
end

local function add(world, unitDefID, count)
	world.ai.CountUnit(unitDefID, 0, count or 1)
end

describe("SimpleAI's unit classes", function()
	local function classOf(def, isDry)
		return newWorld({ unitDefs = { [1] = def }, isDry = isDry }).ai.unitClass[1]
	end
	local SCOUTING = { notsub = true, groundscout = true }

	for name, case in pairs({
		["armed units are army"] = { armed(100), "army" },
		["units that resurrect"] = { unitDef({ canResurrect = true }), "resurrector" },
		["units that resurrect, whatever else they are"] = {
			armed(100, { canResurrect = true, isBuilder = true, modCategories = SCOUTING }),
			"resurrector",
		},
		["units without weapons are none"] = { unitDef({}) },
		["units that only shoot missiles down are none"] = { armed(100, { weapons = { { weaponDef = INTERCEPTOR } } }) },
		["units that only paralyze are none"] = { armed(100, { weapons = { { weaponDef = TASER } } }) },
		["units that also paralyze are army"] = {
			armed(100, { weapons = { { weaponDef = TASER }, { weaponDef = GUN } } }),
			"army",
		},
		["units that do no damage, such as Juno bombers, are none"] = {
			armed(100, { weapons = { { weaponDef = HARMLESS } } }),
		},
		["units with a harmless second weapon are army"] = {
			armed(100, { weapons = { { weaponDef = GUN }, { weaponDef = HARMLESS } } }),
			"army",
		},
		["carriers of armed drones are army"] = { armed(100, { weapons = { { weaponDef = DRONES } } }), "army" },
		["carriers that also shoot missiles down are none"] = {
			armed(100, { weapons = { { weaponDef = INTERCEPTOR }, { weaponDef = DRONES } } }),
		},
		["armed builders such as spies are none"] = { armed(100, { isBuilder = true }) },
		["scouts are none"] = { armed(100, { modCategories = SCOUTING }) },
		["crawling bombs are none"] = { armed(100, { customParams = { unitgroup = "explo" } }) },
		["anti-air units"] = { armed(100, { customParams = { unitgroup = "aa" } }), "antiAir" },
		["anti-air units that do no damage to others"] = {
			armed(100, { weapons = { { weaponDef = HARMLESS } }, customParams = { unitgroup = "aa" } }),
			"antiAir",
		},
		["scouts against aircraft are none"] = {
			armed(100, { customParams = { unitgroup = "aa" }, modCategories = SCOUTING }),
		},
		["submarines are none on a dry map"] = {
			armed(100, { customParams = { unitgroup = "sub" } }),
			isDry = true,
		},
		["submarines are army on a map with water"] = {
			armed(100, { customParams = { unitgroup = "sub" } }),
			"army",
		},
	}) do
		it("follow from the unit's fields: " .. name, function()
			assert.are.equal(case[2], classOf(case[1], case.isDry))
		end)
	end

	it("count builders of two or more types of factories as constructors, and factories make the cheapest", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[30] = builder(90, LAND_FACTORIES)
		defs[BOT_LAB] = factory(500, { CONSTRUCTOR, ENGINEER, 30 })
		local ai = newWorld({ unitDefs = defs }).ai
		assert.is_nil(ai.isConstructor[ENGINEER])
		assert.is_true(ai.isConstructor[CONSTRUCTOR])
		assert.are.equal(30, ai.constructorOf[BOT_LAB])
		assert.are.equal(CONSTRUCTOR, ai.constructorOf[VEHICLE_PLANT])
	end)

	it("give factories the kind of their constructor", function()
		local kinds = newWorld().ai.factoryKind
		assert.are.same({
			[BOT_LAB] = "land",
			[VEHICLE_PLANT] = "land",
			[ADVANCED_LAB] = "land",
			[AIR_PLANT] = "air",
			[HOVER_PLANT] = "hover",
			[SHIPYARD] = "water",
			[GANTRY] = "none",
		}, kinds)
	end)

	it("value units by their energy when that is worth more than their metal", function()
		local defs = { [1] = unitDef({ metalCost = 100, energyCost = 2400 }), [2] = unitDef({ energyCost = 600 }) }
		assert.are.same({ 200, 100 }, newWorld({ unitDefs = defs }).ai.buildValue)
	end)
end)

describe("SimpleAI's constructors", function()
	it("are the first two units of a factory", function()
		assert.are.same({ CONSTRUCTOR, CONSTRUCTOR, PEEWEE }, visitFactory(newWorld({ income = 5 })))
	end)

	it("are ordered with the rest of a batch while one unit or none is left in the queue", function()
		local world = newWorld()
		world.queue = 1
		assert.are.equal(3, #visitFactory(world))
		world.queue = 2
		assert.are.equal(0, #visitFactory(world))
	end)

	it("take turns with other units after the first two of the team", function()
		local world = newWorld({ income = 20 })
		assert.are.same({ CONSTRUCTOR, CONSTRUCTOR, HAMMER }, visitFactory(world))
		add(world, CONSTRUCTOR, 2)
		assert.are.same({ CONSTRUCTOR, HAMMER, CONSTRUCTOR }, visitFactory(world))
		add(world, CONSTRUCTOR, 2)
		assert.are.same({ HAMMER }, { visitFactory(world)[1] })
	end)

	for level, perConstructor in pairs({ normal = 8, hard = 5 }) do
		it("are 2, and one more for as much income as the level says: " .. level, function()
			for offset, wanted in pairs({ [-0.1] = 3, [0.1] = 4 }) do
				local world = newWorld({ level = level, income = 2 * perConstructor + offset })
				add(world, CONSTRUCTOR, wanted)
				assert.is_false(table.contains(visitFactory(world), CONSTRUCTOR))
				add(world, CONSTRUCTOR, -1)
				assert.are.equal(CONSTRUCTOR, visitFactory(world)[1])
			end
		end)
	end

	for level, most in pairs({ easy = 2, normal = 6, hard = 6 }) do
		it("are never more than the level allows, however rich the team is: " .. level, function()
			local world = newWorld({ level = level, income = 100 })
			add(world, CONSTRUCTOR, most)
			assert.are_not.equal(CONSTRUCTOR, visitFactory(world)[1])
			add(world, CONSTRUCTOR, -1)
			assert.are.equal(CONSTRUCTOR, visitFactory(world)[1])
		end)
	end

	for level, most in pairs({ easy = 2, normal = 8, hard = 8 }) do
		it("are two more on normal and hard after 300 frames with too much metal: " .. level, function()
			local world = newWorld({ level = level, income = 100, spending = 100 })
			world.metal = 0.9
			add(world, CONSTRUCTOR, most - 1)
			visitFactory(world)
			world.ai.slotFrame = 299
			world.ai.sinceConstructor[FACTORY_ID] = 1
			assert.are.equal(level == "easy" and CONSTRUCTOR or WARRIOR, visitFactory(world)[1])
			world.ai.slotFrame = 300
			world.ai.sinceConstructor[FACTORY_ID] = 1
			assert.are.equal(CONSTRUCTOR, visitFactory(world)[1])
			add(world, CONSTRUCTOR)
			world.ai.sinceConstructor[FACTORY_ID] = 1
			assert.are.equal(WARRIOR, visitFactory(world)[1])
		end)
	end

	for level, chance in pairs({ easy = 25, normal = 10 }) do
		it("are passed over at the chance of the level: " .. level, function()
			local world = newWorld({ level = level })
			world.slipRoll = chance
			assert.are.equal(CONSTRUCTOR, visitFactory(world)[1])
			world.slipRoll = chance - 1
			assert.are.equal(PEEWEE, visitFactory(world)[1])
		end)
	end

	it("have no limit for a SimpleConstructorAI, which makes nothing else while it can", function()
		local world = newWorld({ luaAI = "SimpleConstructorAI", level = "easy" })
		world.slipRoll = 0
		add(world, CONSTRUCTOR, 50)
		assert.are.same({ CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }, visitFactory(world))
		world.blocked[CONSTRUCTOR] = true
		assert.are.equal(PEEWEE, visitFactory(world)[1])
	end)

	it("give way to other units while they are blocked", function()
		assert.are.equal(PEEWEE, visitFactory(newWorld({ blocked = { [CONSTRUCTOR] = true } }))[1])
	end)
end)

describe("SimpleAI's unit mix", function()
	-- A team that has all the constructors it wants.
	local function armyWorld(setup)
		local world = newWorld(setup)
		add(world, CONSTRUCTOR, 10)
		return world
	end

	for income, expected in pairs({ [3] = PEEWEE, [8] = PEEWEE, [20] = HAMMER, [50] = WARRIOR }) do
		it("begins with what costs about 8 seconds of the income: " .. income, function()
			assert.are.equal(expected, visitFactory(armyWorld({ income = income }))[1])
		end)
	end

	it("leaves the type that is most of the army already", function()
		local world = armyWorld({ income = 8 })
		add(world, RECTOR, 2)
		add(world, PEEWEE, 4)
		assert.are.equal(ROCKO, visitFactory(world)[1])
		add(world, ROCKO, 4)
		assert.are.equal(PEEWEE, visitFactory(world)[1])
	end)

	it("weighs the share of the army nearly as much as the cost", function()
		local world = armyWorld({ income = 8 })
		add(world, PEEWEE, 3)
		assert.are.equal(ROCKO, visitFactory(world)[1])
		add(world, ROCKO) -- 65% of the army are still the units with the best cost
		assert.are.equal(HAMMER, visitFactory(world)[1])
	end)

	it("counts the metal of a type and not its units", function()
		local world = armyWorld({ income = 8 })
		add(world, WARRIOR, 2)
		add(world, PEEWEE, 2)
		assert.are.equal(PEEWEE, visitFactory(world)[1])
	end)

	-- Easy takes any of them now and then, by its slips.
	for luaAI, level in pairs({ SimpleAI = "hard", SimpleDefenderAI = "hard", SimpleAIEasy = "easy" }) do
		it("has no support units, spies, bombs, scouts and units that only paralyze, played by " .. luaAI, function()
			local world = armyWorld({ luaAI = luaAI, level = level, income = 8 })
			world.slipRoll = 0
			local ordered = {}
			for visit = 1, 60 do
				world.pick = visit
				for _, unitDefID in ipairs(visitFactory(world)) do
					ordered[unitDefID] = true
				end
			end
			assert.is_true(ordered[PEEWEE])
			for _, unitDefID in ipairs(NOT_WANTED) do
				assert.is_nil(ordered[unitDefID])
			end
		end)
	end

	it("has nothing when the factory makes only units that nobody wants", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[BOT_LAB] = factory(500, NOT_WANTED)
		assert.are.same({}, visitFactory(newWorld({ unitDefs = defs })))
	end)

	it("is the same for a SimpleDefenderAI, constructors included", function()
		local plain, defender = newWorld({ income = 12 }), newWorld({ luaAI = "SimpleDefenderAI", income = 12 })
		for _ = 1, 5 do
			assert.are.same(visitFactory(plain), visitFactory(defender))
			add(plain, CONSTRUCTOR)
			add(defender, CONSTRUCTOR)
		end
	end)

	it("has a resurrector for every 5 army units, up to two", function()
		local world = armyWorld()
		add(world, HAMMER, 4)
		assert.are.equal(PEEWEE, visitFactory(world)[1])
		assert.are.equal(RECTOR, world.products[2]) -- with the unit before it there are 5
		add(world, HAMMER)
		assert.are.equal(RECTOR, visitFactory(world)[1])
		add(world, RECTOR)
		assert.are_not.equal(RECTOR, visitFactory(world)[1])
		add(world, HAMMER, 15)
		assert.are.equal(RECTOR, visitFactory(world)[1])
		add(world, RECTOR)
		assert.are_not.equal(RECTOR, visitFactory(world)[1])
	end)

	-- By the metal in the wrecks that the bots can go to, for an army of 100 units unless told otherwise.
	for name, case in pairs({
		["two without wrecks"] = { metal = 0, bots = 2 },
		["two for less than three times 1500 metal"] = { metal = 4499, bots = 2 },
		["three for as much"] = { metal = 4500, bots = 3 },
		["five at most on hard"] = { metal = 1e6, bots = 5 },
		["three at most on normal"] = { metal = 1e6, bots = 3, level = "normal" },
		["two at most on easy"] = { metal = 1e6, bots = 2, level = "easy" },
		["one for every 5 army units at most"] = { metal = 1e6, bots = 3, army = 19 },
	}) do
		it("has as many resurrectors as wrecks are worth: " .. name, function()
			local world = armyWorld({ level = case.level })
			world.ai.FieldMetal = function(teamID)
				assert.are.equal(0, teamID)
				return case.metal
			end
			add(world, HAMMER, case.army or 100)
			add(world, RECTOR, case.bots - 1)
			assert.are.equal(RECTOR, visitFactory(world)[1])
			add(world, RECTOR)
			assert.are_not.equal(RECTOR, visitFactory(world)[1])
		end)
	end

	-- A HAMMER costs 130 metal, so 12 of them are an army of 1500.
	it("has resurrectors that only repair on top of those, once the army holds 1500 metal", function()
		for menders, most in pairs({ [0] = 2, [2] = 4 }) do
			for hammers, bots in pairs({ [11] = 2, [12] = most }) do
				local world = armyWorld({ dials = { menders = menders } })
				add(world, HAMMER, hammers)
				add(world, RECTOR, bots - 1)
				assert.are.equal(RECTOR, visitFactory(world)[1])
				add(world, RECTOR)
				assert.are_not.equal(RECTOR, visitFactory(world)[1])
			end
		end
	end)

	it("has as many constructors more instead, from the fourth on, without a factory for resurrectors", function()
		for _, case in ipairs({
			{ income = 100, constructors = 7, expected = CONSTRUCTOR }, -- 6 at most on hard
			{ income = 100, constructors = 8 },
			{ income = 100, constructors = 7, hammers = 11 },
			{ income = 100, constructors = 7, other = BOT_LAB },
			{ income = 6, constructors = 4, expected = CONSTRUCTOR }, -- 3 for that income
			{ income = 6, constructors = 3 },
		}) do
			local world = newWorld({ income = case.income, dials = { menders = 2 } })
			add(world, VEHICLE_PLANT)
			add(world, case.other or VEHICLE_PLANT)
			add(world, CONSTRUCTOR, case.constructors)
			add(world, HAMMER, case.hammers or 12)
			world.ai.teams[0].constructorsOrdered = 9
			local product = visitFactory(world, FACTORY_ID, VEHICLE_PLANT)[1]
			assert.are.equal(case.expected or HAMMER, product)
		end
	end)

	-- A WARRIOR costs 270 metal, so 12 of them are an army of 3000.
	it("has one mobile radar from an advanced factory, for an army of 3000 metal and by the dial", function()
		local MOBILE_RADAR, defs = 28, table.shallowCopy(UNIT_DEFS)
		defs[MOBILE_RADAR] = unitDef({ radarDistance = 2200 })
		defs[ADVANCED_LAB] = factory(2600, { WARRIOR, MOBILE_RADAR }, { customParams = { techlevel = "2" } })
		for _, case in ipairs({
			{ warriors = 12, radars = 1 },
			{ warriors = 9, radars = 0 }, -- with the units of this visit
			{ warriors = 12, radars = 0, factoryDefID = BOT_LAB },
			{ warriors = 12, radars = 0, level = "normal" },
		}) do
			local dials = { menders = 0, bots = 0 }
			local world = armyWorld({ unitDefs = defs, level = case.level, income = 50, dials = dials })
			add(world, WARRIOR, case.warriors)
			local products = visitFactory(world, FACTORY_ID, case.factoryDefID or ADVANCED_LAB)
			local radars = table.filterArray(products, function(product)
				return product == MOBILE_RADAR
			end)
			assert.are.equal(case.radars, #radars)
			add(world, MOBILE_RADAR)
			assert.are_not.equal(MOBILE_RADAR, visitFactory(world, FACTORY_ID, ADVANCED_LAB)[1])
		end
	end)

	it("has dearer units when metal lies in stock", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[BOT_LAB] = factory(500, { 30, 31 })
		defs[30], defs[31] = armed(20), armed(600)
		for metal, expected in pairs({ [0.79] = 30, [0.81] = 31 }) do -- 60 seconds of 5 metal, and what lies above half
			local world = newWorld({ unitDefs = defs, income = 5 })
			world.metal = metal
			add(world, 30, 50)
			assert.are.equal(expected, visitFactory(world)[1])
		end
	end)

	it("has anti-air units up to 15% of the army after aircraft were seen", function()
		local world = armyWorld()
		add(world, RECTOR, 2)
		add(world, HAMMER, 12) -- 1560 metal, of which 234 are 15%
		assert.are_not.equal(ANTI_AIR, visitFactory(world)[1])
		world.ai.antiAirWanted[0] = 1
		assert.are.equal(ANTI_AIR, visitFactory(world)[1])
		add(world, ANTI_AIR)
		assert.are.equal(ANTI_AIR, visitFactory(world)[1])
		add(world, ANTI_AIR)
		assert.are_not.equal(ANTI_AIR, visitFactory(world)[1])
	end)

	it("takes the cheapest unit when all cost more than 60 seconds of the income", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[BOT_LAB] = factory(500, { 30, 31, 32 })
		defs[30], defs[31], defs[32] = armed(900), armed(400), armed(500)
		assert.are.same({ 31, 31, 31 }, visitFactory(newWorld({ unitDefs = defs })))
		assert.are.equal(31, visitFactory(newWorld({ unitDefs = defs, income = 6.7 }))[1]) -- the only one within 60 s
	end)

	it("takes an income of 5 for a team without one, so that units of up to 300 metal are not too much", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[BOT_LAB] = factory(500, { 30, 31, 32 })
		defs[30], defs[31], defs[32] = armed(290), armed(280), armed(310)
		local world = armyWorld({ unitDefs = defs })
		add(world, 31, 4)
		assert.are.equal(30, visitFactory(world)[1])
		add(world, 30, 4)
		assert.are.equal(31, visitFactory(world)[1])
	end)

	it("takes the second best while the best one is blocked", function()
		assert.are.equal(ROCKO, visitFactory(armyWorld({ income = 20, blocked = { [HAMMER] = true } }))[1])
	end)

	it("does not depend on chance at a level without slips", function()
		local world = newWorld({ income = 20 })
		world.slipRoll, world.pick = 0, 4
		assert.are.same({ CONSTRUCTOR, CONSTRUCTOR, HAMMER }, visitFactory(world))
		assert.are.equal(0, world.draws)
	end)

	it("takes any unit at the chance of the level", function()
		for level, chance in pairs({ easy = 25, normal = 10 }) do
			local world = armyWorld({ income = 20, level = level })
			world.pick = 4
			world.slipRoll = chance
			assert.are.equal(HAMMER, visitFactory(world)[1])
			world.slipRoll = chance - 1
			assert.are.equal(WARRIOR, visitFactory(world)[1])
		end
	end)
end)

describe("SimpleAI's metal income", function()
	it("is that of the engine at first", function()
		local world = newWorld({ income = 12 })
		visitFactory(world)
		assert.are.equal(12, world.ai.teams[0].metalIncome)
	end)

	for name, arrive in pairs({
		["spent"] = function(world)
			world.used = 80
		end,
		["lost for a full storage"] = function(world)
			world.excess = 80
		end,
		["sent to allies"] = function(world)
			world.sent = 80
		end,
		["given for free, which the engine does not count"] = function(world)
			world.metal = world.metal + 0.08
		end,
	}) do
		it("is an average over 10 seconds of all metal that came in, also of what was " .. name, function()
			local world = newWorld({ income = 10 })
			visitFactory(world)
			arrive(world)
			world.ai.slotFrame = 45
			visitFactory(world)
			assert.are.equal(10, world.ai.teams[0].metalIncome) -- too early for another reading
			world.ai.slotFrame = 60
			visitFactory(world)
			assert.near(16, world.ai.teams[0].metalIncome, 1e-3) -- 40 per second for two of the ten seconds
		end)
	end

	it("is that since the last reading when this was longer ago", function()
		local world = newWorld({ income = 10 })
		visitFactory(world)
		world.used, world.ai.slotFrame = 800, 600
		visitFactory(world)
		assert.near(40, world.ai.teams[0].metalIncome, 1e-3)
	end)
end)

describe("SimpleAI's first factory", function()
	for name, case in pairs({
		["a land factory, although others come first in the list"] = { expected = BOT_LAB, pick = 1 },
		["another land factory for a team that rolls it"] = { expected = VEHICLE_PLANT, pick = 2 },
		["a shipyard where the builder stands in water"] = { height = -40, expected = SHIPYARD },
		["a hover plant when no land factory is allowed"] = { without = LAND_FACTORIES, expected = HOVER_PLANT },
		["an aircraft plant when nothing else is allowed"] = {
			without = { BOT_LAB, VEHICLE_PLANT, HOVER_PLANT, SHIPYARD },
			expected = AIR_PLANT,
		},
		["an advanced factory only when there is no other, and never one without a constructor"] = {
			without = { BOT_LAB, VEHICLE_PLANT, HOVER_PLANT, SHIPYARD, AIR_PLANT },
			expected = ADVANCED_LAB,
		},
		["none when only a factory without a constructor is left"] = {
			without = { BOT_LAB, VEHICLE_PLANT, HOVER_PLANT, SHIPYARD, AIR_PLANT, ADVANCED_LAB },
		},
		["a hover plant on a map with much water"] = { wetShare = 0.5, expected = HOVER_PLANT },
		["a land factory on a map with some water"] = { wetShare = 0.35, expected = VEHICLE_PLANT, pick = 2 },
		-- The builder stands where neither of them fits.
		["a shipyard rather than a hover plant"] = { height = -10, without = LAND_FACTORIES, expected = SHIPYARD },
		["a shipyard rather than a land factory on a map with much water"] = {
			height = -10,
			wetShare = 0.5,
			without = { HOVER_PLANT },
			expected = SHIPYARD,
		},
	}) do
		it("is " .. name, function()
			local world = newWorld({ wetShare = case.wetShare })
			world.pick, world.height = case.pick or 2, case.height or 50
			for _, factoryDefID in ipairs(case.without or {}) do
				world.blocked[factoryDefID] = true
			end
			assert.are.equal(case.expected, newFactory(world))
		end)
	end

	it("is the same type at every visit of a team", function()
		local world = newWorld()
		local first = newFactory(world)
		world.pick = 2
		assert.are.equal(first, newFactory(world))
	end)

	it("is of another kind for 900 frames after a search without a place", function()
		local world = newWorld()
		world.fitsNowhere = { [BOT_LAB] = true, [VEHICLE_PLANT] = true }
		assert.is_nil(newFactory(world, 0))
		assert.are.equal(HOVER_PLANT, newFactory(world, 15))
		assert.are.equal(HOVER_PLANT, newFactory(world, 899))
		assert.is_nil(newFactory(world, 900))
	end)

	it("is of the same kind while the search for a place goes on", function()
		local world = newWorld()
		world.fitsNowhere, world.isSearching = { [BOT_LAB] = true }, true
		assert.is_nil(newFactory(world, 0))
		world.fitsNowhere = {}
		assert.are.equal(BOT_LAB, newFactory(world, 15))
	end)

	it("makes at least one army unit", function()
		local defs = table.shallowCopy(UNIT_DEFS)
		defs[BOT_LAB], defs[VEHICLE_PLANT] = factory(500, { CONSTRUCTOR, SCOUT }), factory(600, { CONSTRUCTOR })
		assert.are.equal(HOVER_PLANT, newFactory(newWorld({ unitDefs = defs })))
	end)

	it("is ordered again when it is lost", function()
		local world = newWorld()
		add(world, BOT_LAB)
		assert.is_nil(newFactory(world))
		add(world, BOT_LAB, -1)
		assert.is_not_nil(newFactory(world))
	end)
end)

describe("SimpleAI's further factories", function()
	-- A team with a bot lab, whose storage is nearly full although it spends its whole income.
	local function richWorld(income, fields, level)
		local world = newWorld({ income = income, spending = income, level = level })
		world.metal = 0.9
		for key, value in pairs(fields or {}) do
			world[key] = value
		end
		add(world, BOT_LAB)
		return world
	end

	it("are another land factory, after 300 frames with more metal than the team spends", function()
		local world = richWorld(12)
		assert.is_nil(newFactory(world, 0))
		assert.is_nil(newFactory(world, 299))
		assert.are.equal(VEHICLE_PLANT, newFactory(world, 300))
	end)

	it("are not for a team that spends its metal or has little energy", function()
		for _, fields in ipairs({ { metal = 0.3 }, { energy = 0.5 } }) do
			local world = richWorld(12, fields)
			for frame = 0, 900, 150 do
				assert.is_nil(newFactory(world, frame))
			end
		end
	end)

	for level, share in pairs({ easy = 0.8, normal = 0.3, hard = 0.3 }) do
		it("need a storage as full as the level says: " .. level, function()
			for offset, expected in pairs({ [-0.01] = false, [0.01] = VEHICLE_PLANT }) do
				local world = richWorld(12, { metal = share + offset }, level)
				newFactory(world, 0)
				assert.are.equal(expected or nil, newFactory(world, 300))
			end
		end)
	end

	it("wait another 300 frames when the metal was spent in between", function()
		local world = richWorld(12)
		assert.is_nil(newFactory(world, 0))
		world.metal = 0.25
		assert.is_nil(newFactory(world, 150))
		world.metal = 0.9
		assert.is_nil(newFactory(world, 300))
		assert.is_nil(newFactory(world, 599))
		assert.are.equal(VEHICLE_PLANT, newFactory(world, 600))
	end)

	it("wait another 300 frames after an order, also while that one is not begun yet", function()
		local world = richWorld(12)
		newFactory(world, 0)
		assert.are.equal(VEHICLE_PLANT, newFactory(world, 300))
		assert.is_nil(newFactory(world, 360)) -- the next reading of the resources
		assert.is_nil(newFactory(world, 659))
		assert.are.equal(VEHICLE_PLANT, newFactory(world, 660))
	end)

	it("are of any type that is not too expensive at the chance of the level", function()
		local ordered = {}
		for _, income in ipairs({ 40, 45 }) do
			for character = 1, 6 do
				local world = richWorld(income, {}, "easy")
				world.slipRoll, world.pick = 24, character
				newFactory(world, 0)
				ordered[newFactory(world, 300)] = income
				world = richWorld(income, {}, "easy")
				world.slipRoll, world.pick = 25, character
				newFactory(world, 0)
				assert.are.equal(VEHICLE_PLANT, newFactory(world, 300))
			end
		end
		assert.are.same({ [AIR_PLANT] = 45, [HOVER_PLANT] = 45, [VEHICLE_PLANT] = 45, [ADVANCED_LAB] = 45 }, ordered)
	end)

	it("are not of a random type when it is the first one", function()
		local world = newWorld({ level = "easy", income = 45 })
		for pick = 1, 6 do
			world.slipRoll, world.pick, world.ai.teams[0].character = 0, pick, nil
			assert.are.equal("land", world.ai.factoryKind[newFactory(world)])
		end
	end)

	for income, expected in pairs({ [7] = false, [8] = SHIPYARD, [9.5] = SHIPYARD, [10.5] = VEHICLE_PLANT }) do
		it("cost at most 60 seconds of the income: " .. income, function()
			local world = richWorld(income, { metal = 0.5 })
			newFactory(world, 0)
			assert.are.equal(expected or nil, newFactory(world, 300))
		end)
	end

	it("cost more when metal lies in stock, which counts as income above half of the storage", function()
		-- It costs 600. 60 seconds bring 300, and with them comes what lies above 500.
		for metal, expected in pairs({ [0.79] = false, [0.81] = VEHICLE_PLANT }) do
			local world = richWorld(5, { metal = metal, blocked = { [SHIPYARD] = true } })
			newFactory(world, 0)
			assert.are.equal(expected or nil, newFactory(world, 300))
		end
	end)

	for level, perFactory in pairs({ easy = 25, normal = 12, hard = 8 }) do
		it("need the income of the level for each one there is, from the third one on: " .. level, function()
			for offset, expected in pairs({ [-0.1] = false, [0.1] = true }) do
				local world = richWorld(2 * perFactory + offset, {}, level)
				add(world, VEHICLE_PLANT)
				newFactory(world, 0)
				assert.are.equal(expected, newFactory(world, 300) ~= nil)
			end
		end)
	end
end)

-- Constructors can build the advanced lab, a hover plant and an aircraft plant, which all are cheap enough by the income.
describe("SimpleAI's first advanced factory", function()
	local ADVANCED_CONSTRUCTOR = 27
	local ADVANCED_DEFS = table.shallowCopy(UNIT_DEFS)
	ADVANCED_DEFS[CONSTRUCTOR] = builder(110, EVERY_FACTORY)
	ADVANCED_DEFS[ADVANCED_CONSTRUCTOR] = builder(430, EVERY_FACTORY, { customParams = { techlevel = "2" } })
	local labFields = { energyCost = 2500, customParams = { techlevel = "2" } }
	ADVANCED_DEFS[ADVANCED_LAB] = factory(2600, { ADVANCED_CONSTRUCTOR, WARRIOR }, labFields)

	-- A team whose metal has overflowed for 300 frames. It holds 850 metal and gets 30 per second, the same of energy.
	local function overflowWorld(fields)
		local world = newWorld({ unitDefs = ADVANCED_DEFS, income = 30, spending = 30 })
		world.metal, world.energy = 0.85, 0.85
		add(world, BOT_LAB)
		add(world, VEHICLE_PLANT)
		add(world, CONSTRUCTOR, 4)
		world.ai.teams[0].nanoTurrets = 2
		for key, value in pairs(fields or {}) do
			world[key] = value
		end
		world.ai.slotFrame = 0
		visitFactory(world)
		world.ai.slotFrame = 300
		return world
	end

	it("comes after both land factories and before all others", function()
		local world = overflowWorld()
		assert.are.equal(ADVANCED_LAB, newFactory(world, nil, CONSTRUCTOR))
		world = overflowWorld()
		add(world, VEHICLE_PLANT, -1)
		assert.are.equal(VEHICLE_PLANT, newFactory(world, nil, CONSTRUCTOR))
	end)

	for name, change in pairs({
		["during an alarm"] = function(world)
			world.ai.armies[0] = { alarm = { x = 4000, z = 4000, strength = 100, answerAt = 0, last = 300 } }
		end,
		["with 3 constructors"] = function(world)
			add(world, CONSTRUCTOR, -1)
		end,
		["with one construction turret"] = function(world)
			world.ai.teams[0].nanoTurrets = 1
		end,
		["with one of its level already"] = function(world)
			add(world, GANTRY)
		end,
	}) do
		it("gives way to a hover plant " .. name, function()
			local world = overflowWorld()
			change(world)
			assert.are.equal(HOVER_PLANT, newFactory(world, nil, CONSTRUCTOR))
		end)
	end

	it("waits, like all other factories, until the stock and 60 seconds of the income pay for it", function()
		for name, fields in pairs({ metal = { metal = 0.79 }, energy = { energy = 0.69 } }) do
			local world = overflowWorld(fields)
			assert.is_nil(newFactory(world, nil, CONSTRUCTOR), name)
			world[name] = fields[name] + 0.02
			assert.are.equal(ADVANCED_LAB, newFactory(world, 360, CONSTRUCTOR), name)
		end
	end)

	it("is not passed over by a slip, nor by the commander, which cannot build it", function()
		local world = overflowWorld({ metal = 0.79 })
		world.ai.levelOf[0], world.slipRoll = table.merge(world.ai.levelOf[0], { slip = 1 }), 0
		assert.is_nil(newFactory(world, nil, CONSTRUCTOR))
		assert.is_nil(newFactory(overflowWorld()))
	end)

	it("gives way to a hover plant when it finds no place", function()
		local world = overflowWorld()
		world.fitsNowhere[ADVANCED_LAB] = true
		assert.is_nil(newFactory(world, nil, CONSTRUCTOR))
		assert.are.equal(HOVER_PLANT, newFactory(world, nil, CONSTRUCTOR))
	end)

	it("is not tried again for 3600 frames then, by no builder", function()
		local world = overflowWorld()
		world.fitsNowhere[ADVANCED_LAB] = true
		assert.is_nil(newFactory(world, nil, CONSTRUCTOR))
		world.fitsNowhere[ADVANCED_LAB] = nil
		for frame, expected in pairs({ [3899] = HOVER_PLANT, [3900] = ADVANCED_LAB }) do
			world.ai.leftOutNeeds[BUILDER_ID] = nil -- as for another one
			world.ai.teams[0].overflowSince = 0
			assert.are.equal(expected, newFactory(world, frame, CONSTRUCTOR))
		end
	end)

	it("does not keep the commander from other factories during that time", function()
		local world = overflowWorld()
		world.ai.teams[0].noAdvancedUntil = 3900
		assert.is_not_nil(newFactory(world))
	end)

	it("makes two advanced constructors first, however many others there are", function()
		local world = newWorld({ unitDefs = ADVANCED_DEFS, income = 45, level = "easy" })
		world.slipRoll = 0
		add(world, CONSTRUCTOR, 6)
		local first = visitFactory(world, SECOND_FACTORY_ID, ADVANCED_LAB)
		assert.are.same({ ADVANCED_CONSTRUCTOR, ADVANCED_CONSTRUCTOR, WARRIOR }, first)
		add(world, ADVANCED_CONSTRUCTOR, 2)
		assert.are.equal(WARRIOR, visitFactory(world, SECOND_FACTORY_ID, ADVANCED_LAB)[1])
		add(world, ADVANCED_CONSTRUCTOR, -1)
		assert.are.equal(ADVANCED_CONSTRUCTOR, visitFactory(world, SECOND_FACTORY_ID, ADVANCED_LAB)[1])
	end)
end)

describe("SimpleAI's main factory", function()
	it("is the first one, and the next one that has a turn after its loss", function()
		local world = newWorld()
		local ai, gadget = world.ai, world.gadget
		gadget:MetaUnitAdded(FACTORY_ID, BOT_LAB, 0)
		gadget:MetaUnitAdded(SECOND_FACTORY_ID, VEHICLE_PLANT, 0)
		assert.are.equal(FACTORY_ID, ai.mainFactory[0])
		gadget:MetaUnitRemoved(SECOND_FACTORY_ID, VEHICLE_PLANT, 0)
		assert.are.equal(FACTORY_ID, ai.mainFactory[0])
		gadget:MetaUnitRemoved(FACTORY_ID, BOT_LAB, 0)
		assert.is_nil(ai.mainFactory[0])
		world.queue = 3
		visitFactory(world, SECOND_FACTORY_ID, VEHICLE_PLANT)
		assert.are.equal(SECOND_FACTORY_ID, ai.mainFactory[0])
	end)

	it("is found at an adoption with the other units of the team, and forgotten at the release", function()
		local world = newWorld()
		local ai, defs = world.ai, { [1] = BOT_LAB, [2] = CONSTRUCTOR, [3] = HAMMER, [4] = HAMMER, [5] = RECTOR }
		local game = SimpleAISupport.load({
			teams = { [0] = false },
			spring = {
				GetTeamUnits = function()
					return { 1, 2, 3, 4, 5 }
				end,
				GetUnitDefID = function(unitID)
					return defs[unitID]
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitCurrentCommand = function() end,
			},
		})
		local adopted = assert(game.ai)
		for _, name in ipairs({ "unitClass", "isConstructor", "metalCost", "SimpleFactoriesDefs" }) do
			for unitDefID, value in pairs(ai[name]) do
				adopted[name][unitDefID] = value
			end
		end
		adopted.AdoptTeam(0)
		game.gadget:MetaUnitAdded(5, RECTOR, 0) -- before the units are counted, which must not count it twice
		adopted.CountUnits()
		assert.are.equal(1, adopted.mainFactory[0])
		local team = adopted.teams[0]
		assert.are.same(
			{ 1, 2, 260, 1, { [HAMMER] = 2 } },
			{ team.constructors, team.armyUnits, team.armyMetal, team.resurrectors, team.army }
		)
		adopted.sinceConstructor[1] = 1
		adopted.ReleaseTeam(0)
		assert.are.same({ {}, {}, {} }, { adopted.mainFactory, adopted.teams, adopted.sinceConstructor })
	end)
end)

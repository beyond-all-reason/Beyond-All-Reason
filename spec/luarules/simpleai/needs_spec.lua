-- What builders are sent to do by luarules/simpleai/economy.lua: the needs of their team, the most urgent first
--
-- Where things fit is not its business: the functions for places, metal spots and fields of wrecks are replaced here.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local FACTORY, MEX, RADAR = SimpleAISupport.FACTORY, SimpleAISupport.MEX, SimpleAISupport.RADAR
local SOLAR, ADVANCED_SOLAR, WIND = SimpleAISupport.SOLAR, SimpleAISupport.ADVANCED_SOLAR, SimpleAISupport.WIND
local CONVERTER, NANO_TURRET = SimpleAISupport.CONVERTER, SimpleAISupport.NANO_TURRET
local ADVANCED_MEX, ENERGY_STORAGE = SimpleAISupport.ADVANCED_MEX, SimpleAISupport.ENERGY_STORAGE
local TURRET, HEAVY_TURRET, AA_TURRET = SimpleAISupport.TURRET, SimpleAISupport.HEAVY_TURRET, SimpleAISupport.AA_TURRET
local GUARD, RECLAIM, REPAIR, STOP, MOVE = 25, 90, 40, 0, 10
local TURN = 15
local FACTORY_ID, BUILDER_ID = 100, 1 -- further builders have the next IDs

local UNIT_DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
local commanderDef = table.shallowCopy(UNIT_DEFS[COMMANDER]) ---@type table<string, any>
commanderDef.energyMake = 30
UNIT_DEFS[COMMANDER] = commanderDef
for unitDefID, upkeep in pairs({ [MEX] = 3, [ADVANCED_MEX] = 20 }) do
	local extractorDef = table.shallowCopy(UNIT_DEFS[unitDefID]) ---@type table<string, any>
	extractorDef.energyUpkeep = upkeep
	UNIT_DEFS[unitDefID] = extractorDef
end

-- A base that needs nothing at an income of 5 metal and 100 energy while there is no metal spot to take.
local BASE = { FACTORY, MEX, MEX, MEX, RADAR }

---@class SimpleAINeedsWorld
---@field game SimpleAISpecGame
---@field ai SimpleAIContext
---@field team SimpleAITeam
---@field spots integer that can still be taken
---@field upgrades table? the place of the weaker extractor that the next one replaces
---@field fitsNowhere table<integer, boolean?>
---@field isSearching boolean? the search for a place goes on at the next visit
---@field isAcrossShore boolean? the only place is there, so the builder walks to it first
---@field onSearch fun()? runs at each search for a place
---@field isInReach boolean? the order to build starts the building at once, as in the engine
---@field near integer[]? the units that the last building should be next to
---@field slipRoll integer
---@field pauseRoll integer percent
---@field draws integer
---@field field { x: number, z: number }? the best field of wrecks, whoever asks
---@field ranges number[] of the searches for a field
---@field claims table<integer, string?> builderID -> need of its plan when it claimed a field, until it gives that up

-- Without setup.storages the team counts an energy storage, so that a high income asks for none.
---@return SimpleAINeedsWorld
local function newWorld(setup)
	setup = setup or {}
	local world = { spots = setup.spots or 0, fitsNowhere = {}, slipRoll = 99, pauseRoll = 100, draws = 0 }
	world.field, world.ranges, world.claims = setup.field, {}, {}
	local units = {}
	for i, unitDefID in ipairs(setup.base or BASE) do
		units[FACTORY_ID + i - 1] = { defID = unitDefID, team = 0, x = 1000 + 100 * i, z = 1000 }
	end
	for i, unitDefID in ipairs(setup.builders or { CONSTRUCTOR }) do
		units[BUILDER_ID + i - 1] = { defID = unitDefID, team = 0, x = 1000, z = 900 + 50 * i }
	end
	local game ---@type SimpleAISpecGame
	game = SimpleAISupport.load({
		teams = setup.teams or { [0] = setup.luaAI or "SimpleAI", [1] = "" },
		teamKeys = { [0] = { simpleai_level = setup.level or "hard" } },
		modOptions = setup.modOptions,
		incomeMultiplier = setup.incomeMultiplier,
		unitDefs = UNIT_DEFS,
		units = units,
		features = setup.wrecks,
		windMax = setup.windMax or 10.3, -- a solar collector gives a little more for its cost than 5.15 of wind
		random = function(low, high)
			world.draws = world.draws + 1
			return high == 99 and world.slipRoll or low == 70 and world.pauseRoll or high == 1000 and 501 or low
		end,
		spring = {
			-- States, whose commands have no number in the specs, keep no unit busy.
			GiveOrderToUnit = function(unitID, cmdID, params, options)
				if cmdID then
					params = type(params) == "table" and { unpack(params) } or { params }
					local order =
						{ unitID = unitID, cmdID = cmdID, params = params, options = options, frame = game.frame }
					game.orders[#game.orders + 1] = order
					game.units[unitID].commands = cmdID ~= STOP and 1 or 0
					if cmdID < 0 and world.isInReach then
						local defID = -cmdID --[[@as integer]]
						game.add(500, { defID = defID, team = 0, x = 1500, z = 1500, isBeingBuilt = true }, unitID)
					end
				end
			end,
		},
		afterFile = {
			["builders.lua"] = function(ai)
				function ai.OpenSpot(teamID, builderID)
					if world.spots < 1 then
						if units[builderID].defID ~= COMMANDER then
							ai.teams[teamID].noSpotUntil = ai.slotFrame + 300
						end
						return
					end
					world.spots = world.spots - 1
					local spot = { x = 3000 + 200 * world.spots, y = 50, z = 3000 }
					return world.upgrades or spot, spot, MEX
				end
				function ai.SimpleBuildOrder(builderID, unitDefID, _, near)
					world.near = near
					if world.onSearch then
						world.onSearch()
					end
					if world.isAcrossShore then
						ai.GiveOrderAt(builderID, 10, 1500, 50, 1500, nil, 0)
						return true
					end
					ai.searchRing[builderID] = world.isSearching and 6 or nil
					if world.isSearching or world.fitsNowhere[unitDefID] then
						return false
					end
					ai.GiveOrderAt(builderID, -unitDefID, 1500, 50, 1500, 0, 0)
					return true, true
				end
			end,
			["wrecks.lua"] = not setup.wrecks and function(ai)
				function ai.BestField(_, _, _, range)
					world.ranges[#world.ranges + 1] = range
					if world.field then
						return world.field.x, world.field.z, 7
					end
				end
				function ai.ClaimField(unitID, cell)
					assert.are.equal(7, cell)
					world.claims[unitID] = ai.plans[unitID] and ai.plans[unitID].need or "no plan"
				end
				function ai.ReleaseField(unitID)
					world.claims[unitID] = nil
				end
			end,
		},
	})
	game.gadget:Initialize()
	world.game, world.ai, world.team = game, game.ai, assert(game.ai).teams[0]
	local resources = game.resources[0]
	resources.metal.income, resources.energy.income = setup.metal or 5, setup.energy or 100
	resources.energy.stock = setup.stock or 500
	world.team.energyStorages = setup.storages or 1
	for name, value in pairs(setup.team or {}) do
		world.team[name] = value
	end
	return world
end

---Runs whole turns of the team.
---@param world SimpleAINeedsWorld
local function runTurns(world, turns)
	world.game.run(world.game.frame, world.game.frame + turns * TURN - 1)
	world.game.frame = world.game.frame + 1
end

local function lastOrder(world, unitID)
	for i = #world.game.orders, 1, -1 do
		if world.game.orders[i].unitID == unitID then
			return world.game.orders[i]
		end
	end
end

---What a builder does after its next visit when it has nothing to do: the unitDefID of a building, or minus the command.
---@param world SimpleAINeedsWorld
local function projectOf(world, builderID)
	builderID = builderID or BUILDER_ID
	world.game.units[builderID].commands = 0
	local before = lastOrder(world, builderID)
	runTurns(world, 1)
	local order = lastOrder(world, builderID)
	return order ~= before and -order.cmdID or nil
end

---@return integer unitID of the last one
local function addUnits(world, unitDefID, count, builderID)
	local unitID ---@type integer
	for _ = 1, count do
		unitID = 200 + #world.game.orders + table.count(world.game.units) --[[@as integer]]
		world.game.add(unitID, { defID = unitDefID, team = 0, x = 1500, z = 1500, commands = 1 }, builderID)
	end
	return unitID
end

describe("SimpleAI's needs", function()
	it("leave a builder of a complete base the guard of the main factory", function()
		local world = newWorld()
		assert.are.equal(-GUARD, projectOf(world))
		assert.are.same({ FACTORY_ID }, lastOrder(world, BUILDER_ID).params)
	end)

	-- For 7 metal per second and 3 extractors a team wants 107 energy.
	for name, case in pairs({
		["a factory when there is none"] = { { base = { MEX } }, FACTORY },
		["no other factory while one is planned"] = { { base = { MEX }, isPlanned = "factory" }, RADAR },
		["an anti-air turret when aircraft were seen"] = { { antiAir = 1, energy = 0 }, AA_TURRET },
		["energy for its metal and extractors before a free spot"] = { { metal = 7, energy = 106, spots = 1 }, SOLAR },
		["a free spot when there is as much"] = { { metal = 7, energy = 108, spots = 1 }, MEX },
		["a construction turret for the income of the level"] = { { metal = 12.1, energy = 900 }, NANO_TURRET },
		["none below that income"] = { { metal = 11.9, energy = 900 }, -GUARD },
		["a converter with much energy in stock"] = { { stock = 860 }, CONVERTER },
		["none with less"] = { { stock = 850 }, -GUARD },
		["none while a spot is free"] = { { stock = 860, spots = 1 }, MEX },
		["a turret for a quarter of the army's metal"] = { { team = { armyMetalBuilt = 10 } }, TURRET },
		["no further turret for a quarter of it"] = { { team = { armyMetalBuilt = 400, turretMetal = 101 } }, -GUARD },
		["a further turret for more"] = { { team = { armyMetalBuilt = 408, turretMetal = 101 } }, TURRET },
		["a radar when there is none"] = { { team = { radars = 0 } }, RADAR },
		["no second radar"] = { { mexes = 9, energy = 200 }, -GUARD },
		["no more energy for its metal while the storage is nearly full"] = { { metal = 7.9, stock = 860 }, CONVERTER },
		["more energy while it is less full"] = { { metal = 7.9, stock = 850 }, SOLAR },
		["the turret before the radar"] = { { team = { radars = 0, armyMetalBuilt = 10 } }, TURRET },
		["the converter before the turret"] = { { stock = 860, team = { armyMetalBuilt = 10 } }, CONVERTER },
		["the construction turret before a free spot"] = { { metal = 12.1, energy = 900, spots = 1 }, NANO_TURRET },
	}) do
		it("give a builder " .. name, function()
			local setup, expected = case[1], case[2]
			local world = newWorld(setup)
			world.ai.antiAirWanted[0] = setup.antiAir or 0
			addUnits(world, MEX, setup.mexes or 0)
			if setup.isPlanned then
				world.team.planned[setup.isPlanned] = 1
			end
			assert.are.equal(expected, projectOf(world))
		end)
	end

	-- For 5 metal per second and the 3 extractors it wants 79 energy.
	for name, case in pairs({
		["3 more for an extractor"] = { MEX, 82 },
		["20 more for an advanced one"] = { ADVANCED_MEX, 99 },
	}) do
		it("ask for the energy that the extractors use: " .. name, function()
			for offset, expected in pairs({ [-0.5] = SOLAR, [0.5] = -GUARD }) do
				local world = newWorld({ energy = case[2] + offset })
				addUnits(world, case[1], 1)
				assert.are.equal(expected, projectOf(world))
			end
		end)
	end

	it("differ by 20% between teams in how many turrets they are", function()
		for character, expected in pairs({ [1] = -GUARD, [1000] = TURRET }) do
			local world = newWorld({ team = { armyMetalBuilt = 400, turretMetal = 100, character = character } })
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("send the construction turret next to the main factory, and nothing else", function()
		local world = newWorld({ metal = 12.1, energy = 900 })
		assert.are.equal(NANO_TURRET, projectOf(world))
		assert.are.same({ FACTORY_ID }, world.near)
		addUnits(world, NANO_TURRET, 1, BUILDER_ID)
		world.team.radars = 0
		assert.are.equal(RADAR, projectOf(world))
		assert.is_nil(world.near)
	end)

	-- The factory stands at 1100, 1000.
	it("leave a construction turret to builders up to 1500 from the main factory, unless metal piles up", function()
		for _, case in ipairs({ { 2600, 0, NANO_TURRET }, { 2601, 499, -GUARD }, { 2601, 500, NANO_TURRET } }) do
			local world = newWorld({ metal = 12.1, energy = 900 })
			local builder = world.game.units[BUILDER_ID]
			builder.x, builder.z = case[1], 1000
			world.game.resources[0].metal.stock = case[2]
			assert.are.equal(case[3], projectOf(world))
		end
	end)

	it("send a turret, but no radar, next to the units within 600 of an alarm that the team reacts to", function()
		for _, case in ipairs({
			{ team = { armyMetalBuilt = 100 }, answerAt = 15, expected = TURRET, near = { 101, 102, 103, 104 } },
			{ team = { armyMetalBuilt = 100 }, answerAt = 16, expected = TURRET },
			{ team = { radars = 0 }, answerAt = 15, expected = RADAR },
		}) do
			local world = newWorld({ team = case.team })
			world.game.units[BUILDER_ID].commands = 1
			runTurns(world, 1)
			-- The base stands at 1100 to 1500, 1000, and an enemy next to it.
			world.game.units[900] = { defID = TURRET, team = 1, x = 1500, z = 1400 }
			world.ai.armies[0].alarm = { x = 1500, z = 1500, strength = 100, answerAt = case.answerAt, last = 0 }
			assert.are.equal(case.expected, projectOf(world))
			assert.are.same(case.near, world.near)
		end
	end)

	it("add generators while little energy is in stock, whatever the income, with one builder on the way", function()
		local world = newWorld({ stock = 151 })
		assert.are.equal(-GUARD, projectOf(world))
		world.game.resources[0].energy.stock = 149
		runTurns(world, 4) -- until the next reading of the resources
		assert.are.equal(SOLAR, projectOf(world))
		assert.are.equal(-GUARD, projectOf(world, addUnits(world, CONSTRUCTOR, 1)))
		world.team.planned.energy = 20 + 1e-6 -- a sum of decimal numbers can end next to zero
		assert.are.equal(SOLAR, projectOf(world))
	end)

	it("count the energy that new generators will give, before it comes in", function()
		local world = newWorld({ energy = 65 })
		assert.are.equal(SOLAR, projectOf(world))
		world.team.energyOutput = 65
		addUnits(world, SOLAR, 1, BUILDER_ID)
		assert.are.equal(-GUARD, projectOf(world))
	end)

	it("count half of that energy for a team with half of the income", function()
		-- It wants 79 energy, and its generators should give 140.
		for bonus, expected in pairs({ [0.5] = SOLAR, [1] = -GUARD }) do
			local world = newWorld({ energy = 65, incomeMultiplier = { [0] = bonus }, team = { energyOutput = 140 } })
			assert.are.equal(expected, projectOf(world))
			assert.are.equal(expected == SOLAR and 10 or 0, world.team.planned.energy)
		end
	end)

	it("count the energy that came in for free", function()
		local world = newWorld({ energy = 65 })
		runTurns(world, 1)
		world.game.units[BUILDER_ID].commands = 1
		world.game.resources[0].energy.spent = 600 -- 60 per second on the average of ten seconds
		runTurns(world, 4)
		assert.are.equal(-GUARD, projectOf(world))
	end)

	it("replace a lost factory at once, before the metal for it is there and before all other needs", function()
		for _, level in ipairs({ "hard", "easy" }) do
			local team = { armyMetalBuilt = 1000, radars = 0 }
			local setup = { builders = { COMMANDER }, level = level, metal = 0, energy = 50, spots = 9, team = team }
			local world = newWorld(setup)
			world.slipRoll = 0
			world.game.remove(FACTORY_ID, 1)
			assert.are.equal(FACTORY, projectOf(world))
		end
	end)

	it("give a ruined team extractors and energy before the next factory, whoever builds", function()
		for _, builderDefID in ipairs({ COMMANDER, CONSTRUCTOR }) do
			local world = newWorld({ builders = { builderDefID }, energy = 30, spots = 9 })
			for unitID = FACTORY_ID, FACTORY_ID + 1 do -- the factory and one of three extractors
				world.game.remove(unitID, 1)
			end
			world.team.energyOutput = 30
			for _, expected in ipairs({ MEX, SOLAR, FACTORY }) do
				assert.are.equal(expected, projectOf(world))
				addUnits(world, expected, 1, BUILDER_ID)
			end
		end
	end)

	it("do not hold up a ruined team that finds no metal spot", function()
		local world = newWorld({ base = {}, energy = 50, spots = 1, team = { noSpotUntil = 300 } })
		assert.are.equal(FACTORY, projectOf(world))
	end)

	for _, luaAI in ipairs({ "SimpleDefenderAI", "SimpleAI" }) do
		it("give turrets, radars and generators in the same order to " .. luaAI, function()
			local world =
				newWorld({ luaAI = luaAI, energy = 65, team = { energyOutput = 65, radars = 0, armyMetalBuilt = 600 } })
			local projects = {}
			for i = 1, 5 do
				projects[i] = projectOf(world)
				if projects[i] > 0 then
					addUnits(world, projects[i], 1, BUILDER_ID)
				end
			end
			assert.are.same({ SOLAR, TURRET, TURRET, RADAR, -GUARD }, projects)
		end)
	end

	it("give a SimpleConstructorAI turrets by its constructors, as it has no army", function()
		for luaAI, expected in pairs({ SimpleConstructorAI = TURRET, SimpleAI = -GUARD }) do
			local world = newWorld({ luaAI = luaAI, builders = { COMMANDER } })
			addUnits(world, CONSTRUCTOR, 1)
			assert.are.equal(expected, projectOf(world))
		end
	end)
end)

describe("SimpleAI's energy for a d-gun shot that costs 500", function()
	-- A constructor that looks for a project, and a commander at work.
	local function newCommanderWorld(setup)
		setup.builders = { CONSTRUCTOR, COMMANDER }
		local world = newWorld(setup)
		world.ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 0, 500 }
		world.game.resources[0].energy.storage = setup.storage or 1000
		world.game.units[2].commands = 1
		if setup.isDead then
			world.game.remove(2, 1)
		end
		return world
	end

	for name, case in pairs({
		["is a need below 600 in stock"] = { { stock = 599 }, SOLAR },
		["is none from 600 on"] = { { stock = 600 }, -GUARD },
		["is none without a commander"] = { { stock = 599, isDead = true }, -GUARD },
		["is a need for a team that sees all, too"] = {
			{ stock = 599, modOptions = { simpleai_fullsight = true } },
			SOLAR,
		},
		["is a need while a full storage is too small for it"] = { { stock = 590, storage = 590 }, SOLAR },
		["holds up no converter without a commander"] = { { stock = 590, storage = 590, isDead = true }, CONVERTER },
	}) do
		it(name, function()
			local world = newCommanderWorld(case[1])
			assert.are.equal(case[2], projectOf(world))
			assert.are.equal(-GUARD, case[2] == SOLAR and projectOf(world, addUnits(world, CONSTRUCTOR, 1)) or -GUARD)
		end)
	end

	it("is that of the own commander only", function()
		local teams = { [0] = "SimpleAI", [1] = "SimpleAI" }
		local world = newWorld({ stock = 599, teams = teams })
		world.ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 0, 500 }
		world.game.add(50, { defID = COMMANDER, team = 1, x = 7000, z = 7000, commands = 1 })
		assert.are.equal(-GUARD, projectOf(world))
	end)

	it("is no need before the first factory, which a team without income builds as well", function()
		local setup = { base = { MEX, MEX }, metal = 0, energy = 30, stock = 100, spots = 1 }
		local world = newCommanderWorld(setup)
		for _, expected in ipairs({ MEX, SOLAR, FACTORY }) do
			assert.are.equal(expected, projectOf(world))
			addUnits(world, expected, 1, BUILDER_ID)
			world.game.resources[0].energy.stock = world.game.resources[0].energy.stock - 30
		end
	end)

	it("puts off what costs more than that while the stock is below it and falls", function()
		for name, case in pairs({
			["falls"] = { before = 700, expected = HEAVY_TURRET },
			["rises"] = { before = 500, expected = NANO_TURRET },
			["falls without a commander"] = { before = 700, isDead = true, expected = NANO_TURRET },
		}) do
			local setup = { metal = 12.1, energy = 900, stock = case.before, isDead = case.isDead }
			setup.team = { armyMetalBuilt = 10 }
			local world = newCommanderWorld(setup)
			world.game.units[BUILDER_ID].commands = 1
			world.team.planned.energy = 20 -- another builder is on the way to a generator
			runTurns(world, 1) -- the factory reads the resources
			world.game.resources[0].energy.stock = 599
			runTurns(world, 4)
			assert.are.equal(case.expected, projectOf(world), name)
		end
	end)
end)

describe("SimpleAI's choice of a building", function()
	for name, case in pairs({
		["a solar collector with an average wind of 5.1"] = { { windMax = 10.2 }, SOLAR },
		["a wind generator with an average wind of 5.2"] = { { windMax = 10.4 }, WIND },
		["no advanced one that costs more energy than 20 seconds bring"] = { { energy = 224 }, SOLAR },
		["an advanced one for a team that can pay its energy"] = { { energy = 226 }, ADVANCED_SOLAR },
		["no advanced one above 60 seconds of the metal income"] = {
			{ metal = 6.9, energy = 80, isRich = true },
			SOLAR,
		},
		["an advanced one for just as much"] = { { metal = 7, energy = 80, isRich = true }, ADVANCED_SOLAR },
	}) do
		it("is " .. name, function()
			local setup = case[1]
			setup.metal = setup.metal or 20
			local world = newWorld(setup)
			if setup.isRich then
				world.game.resources[0].energy = { stock = 3500, storage = 5000, income = setup.energy, spent = 0 }
			end
			assert.are.equal(case[2], projectOf(world))
		end)
	end

	it("is the cheaper one of two that do the same", function()
		local world = newWorld({ metal = 20, energy = 900, team = { radars = 0, nanoTurrets = 9 } })
		world.ai.BuildOptions[CONSTRUCTOR].radars = { SimpleAISupport.SILO, RADAR, SimpleAISupport.SILO }
		assert.are.equal(RADAR, projectOf(world))
	end)

	it("is never a silo, whatever the team can pay", function()
		for _, metal in ipairs({ 20, 25, 30 }) do
			local world = newWorld({ metal = metal, energy = 900, team = { armyMetalBuilt = 1e4, nanoTurrets = 9 } })
			assert.are.equal(HEAVY_TURRET, projectOf(world))
		end
	end)

	it("is no turret below a quarter of 20 seconds of the income, but any one against aircraft", function()
		local team = { armyMetalBuilt = 1e4, nanoTurrets = 9 }
		for metal, expected in pairs({ [19.9] = TURRET, [20.1] = -GUARD }) do -- it costs 100 metal, the other one 80
			local world = newWorld({ metal = metal, energy = 900, team = team })
			world.game.blockedDefs[HEAVY_TURRET] = true
			assert.are.equal(expected, projectOf(world))
			world.ai.antiAirWanted[0] = 1
			assert.are.equal(AA_TURRET, projectOf(world))
		end
	end)

	it("is the turret nearest to 20 seconds of the income, and none above 60", function()
		-- Both fit as well at 10, the middle of 100 and 400 metal.
		for metal, expected in pairs({ [5] = TURRET, [9.9] = TURRET, [10.1] = HEAVY_TURRET, [20] = HEAVY_TURRET }) do
			local world = newWorld({ metal = metal, energy = 900, team = { armyMetalBuilt = 1000, nanoTurrets = 9 } })
			assert.are.equal(expected, projectOf(world))
		end
		for metal, expected in pairs({ [6.6] = -GUARD, [6.7] = HEAVY_TURRET }) do
			local world = newWorld({ metal = metal, energy = 900, team = { armyMetalBuilt = 1000 } })
			world.game.blockedDefs[TURRET] = true
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("is the next best one while the best is blocked", function()
		local world = newWorld({ energy = 0 })
		world.game.blockedDefs[SOLAR] = true
		assert.are.equal(WIND, projectOf(world))
	end)
end)

describe("SimpleAI's plans", function()
	local FOUR = { CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }

	it("keep four builders from answering one shortage", function()
		local world = newWorld({ builders = FOUR, energy = 65, team = { radars = 0, armyMetalBuilt = 100 } })
		runTurns(world, 1)
		local projects = {}
		for builderID = 1, 4 do
			projects[-lastOrder(world, builderID).cmdID] = true
		end
		assert.are.same({ [SOLAR] = true, [TURRET] = true, [RADAR] = true, [-GUARD] = true }, projects)
	end)

	for name, finish in pairs({
		["idle"] = function(world)
			world.game.units[1].commands = 0
		end,
		["stopped because it is stuck"] = function(world)
			runTurns(world, 23)
		end,
		["dead"] = function(world)
			world.game.remove(1, 1)
		end,
		["given away"] = function(world)
			world.game.gadget:MetaUnitRemoved(1, CONSTRUCTOR, 0)
			world.game.units[1].team = 1
		end,
	}) do
		it("end when their builder is " .. name, function()
			local world = newWorld({ builders = { CONSTRUCTOR, CONSTRUCTOR }, energy = 65 })
			world.game.units[2].commands = 1
			assert.are.equal(SOLAR, projectOf(world, 1))
			assert.are.equal(-GUARD, projectOf(world, 2))
			local before = #world.game.orders
			finish(world)
			world.game.units[2].commands = 0
			runTurns(world, 1)
			local solars = 0
			for i = before + 1, #world.game.orders do
				solars = solars + (world.game.orders[i].cmdID == -SOLAR and 1 or 0)
			end
			assert.are.equal(1, solars)
		end)
	end

	it("count an extractor once, on the way and under construction, and an upgrade not at all", function()
		local world = newWorld({ spots = 2 })
		assert.are.equal(MEX, projectOf(world))
		assert.are.equal(1, world.team.planned.extractor)
		assert.are.equal(1, table.count(world.ai.claims[0]))
		addUnits(world, MEX, 1, BUILDER_ID)
		assert.are.same({ 0, 4 }, { world.team.planned.extractor, world.team.extractors })
		world.upgrades = { x = 1200, y = 50, z = 1000 }
		assert.are.equal(MEX, projectOf(world))
		assert.are.equal(0, world.team.planned.extractor)
		assert.are.same({ 1200, 50, 1000, 0 }, lastOrder(world, BUILDER_ID).params)
	end)

	it("are over at once when the builder has the place in reach and starts within the order", function()
		for need, setup in pairs({ energy = { energy = 65 }, extractor = { spots = 1 } }) do
			local world = newWorld(setup)
			world.isInReach = true
			projectOf(world)
			assert.are.equal(need == "energy" and SOLAR or MEX, world.game.units[500].defID)
			assert.is_nil(world.ai.plans[BUILDER_ID])
			assert.are.equal(0, world.team.planned[need])
			-- What it started before does not end the plan.
			world = newWorld(setup)
			world.game.units[BUILDER_ID].commands = 1
			addUnits(world, RADAR, 1, BUILDER_ID)
			projectOf(world)
			assert.is_true(world.team.planned[need] > 0)
		end
	end)

	it("are not made by a constructor that is not finished", function()
		local world = newWorld({ energy = 65 })
		world.game.units[BUILDER_ID].isBeingBuilt = true
		assert.is_nil(projectOf(world))
		assert.are.equal(0, world.team.planned.energy)
		world.game.units[BUILDER_ID].isBeingBuilt = nil
		assert.are.equal(SOLAR, projectOf(world))
	end)

	-- Dying units still get their visits, after their team has forgotten them.
	it("are not made in a death animation, in which a factory does not become the main one either", function()
		local world = newWorld()
		for unitID, unitDefID in pairs({ [BUILDER_ID] = CONSTRUCTOR, [FACTORY_ID] = FACTORY }) do
			world.game.units[unitID].dead = true
			world.game.gadget:MetaUnitRemoved(unitID, unitDefID, 0)
		end
		runTurns(world, 2)
		assert.are.equal(0, world.team.planned.factory)
		assert.is_nil(world.ai.mainFactory[0])
	end)
end)

describe("SimpleAI's opening", function()
	-- What a commander alone builds, each one finished before the next.
	local function openingOf(setup, projects)
		setup.builders, setup.base = { COMMANDER }, setup.base or {}
		setup.energy = 30
		local world, built = newWorld(setup), {}
		world.slipRoll = setup.slipRoll or 99
		for i = 1, projects do
			built[i] = projectOf(world)
			addUnits(world, built[i], 1, BUILDER_ID)
		end
		return built, world
	end

	it("is three extractors, 50 energy per second and the factory", function()
		assert.are.same({ MEX, MEX, MEX, SOLAR, FACTORY }, (openingOf({ spots = 9 }, 5)))
		assert.are.same({ MEX, MEX, MEX, WIND, WIND, FACTORY }, (openingOf({ spots = 9, windMax = 20 }, 6)))
	end)

	it("needs no less than 50 energy per second", function()
		for energy, expected in pairs({ [49] = SOLAR, [50] = FACTORY }) do
			local world = newWorld({ builders = { COMMANDER }, base = { MEX, MEX, MEX }, energy = energy })
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("counts what stands already", function()
		assert.are.same({ MEX, FACTORY }, (openingOf({ spots = 9, base = { MEX, MEX, SOLAR } }, 2)))
	end)

	it("goes on without a spot in reach", function()
		assert.are.same({ MEX, SOLAR, FACTORY }, (openingOf({ spots = 1 }, 3)))
	end)

	it("ends with other needs when the team may build no factory", function()
		local world = newWorld({ builders = { COMMANDER }, base = { MEX, MEX, MEX, SOLAR }, energy = 30, spots = 9 })
		world.fitsNowhere[FACTORY], world.fitsNowhere[SimpleAISupport.SECOND_FACTORY] = true, true
		assert.are.equal(RADAR, projectOf(world))
	end)

	it("has no slips and no pauses", function()
		local setup = { spots = 9, level = "easy", slipRoll = 0 }
		assert.are.same({ MEX, MEX, MEX, SOLAR, FACTORY }, (openingOf(setup, 5)))
	end)

	it("does not wait for the turn of the team", function()
		local world =
			newWorld({ builders = { COMMANDER }, base = {}, spots = 9, teams = { [0] = "SimpleAI", [1] = "SimpleAI" } })
		world.game.run(0, 14)
		assert.are.equal(1, #world.game.orders)
		world.game.units[BUILDER_ID].commands = 0
		world.game.run(15, 15) -- the turn of team 1
		assert.are.equal(2, #world.game.orders)
	end)

	it("puts its buildings next to those of its own team, also in the turn of another one", function()
		local asked = {}
		local world = newWorld({
			builders = { COMMANDER },
			base = { MEX, MEX, MEX },
			energy = 30,
			teams = { [0] = "SimpleAI", [1] = "SimpleAI" },
		})
		world.onSearch = function()
			asked[#asked + 1] = world.ai.slotTeamID
		end
		world.game.run(0, 14)
		world.game.units[BUILDER_ID].commands = 0
		world.game.run(15, 15) -- the turn of team 1
		assert.are.same({ 0, 0 }, asked)
		assert.are.equal(1, world.ai.slotTeamID)
	end)

	it("is over with the first factory", function()
		local _, world = openingOf({ spots = 9 }, 5)
		world.team.energyOutput = 900
		assert.are.equal(MEX, projectOf(world)) -- the fourth
	end)
end)

describe("SimpleAI's slips", function()
	for level, chance in pairs({ easy = 25, normal = 10 }) do
		it("take the second need at the chance of the level: " .. level, function()
			local setup = { level = level, team = { armyMetalBuilt = 100, radars = 0 } }
			local world = newWorld(setup)
			world.slipRoll, world.pauseRoll = chance, 0
			assert.are.equal(TURRET, projectOf(world))
			world = newWorld(setup)
			world.pauseRoll = 0
			world.slipRoll = chance - 1 --[[@as integer]]
			assert.are.equal(RADAR, projectOf(world))
		end)
	end

	it("change nothing when only one need is open", function()
		local world = newWorld({ level = "easy", team = { radars = 0 } })
		world.slipRoll, world.pauseRoll = 0, 0
		assert.are.equal(RADAR, projectOf(world))
	end)

	it("do not pass over energy, without which all else stops", function()
		local world = newWorld({ level = "easy", energy = 65, team = { radars = 0 } })
		world.slipRoll, world.pauseRoll = 0, 0
		assert.are.equal(SOLAR, projectOf(world))
	end)

	it("do not happen on a level without them", function()
		local world = newWorld({ team = { armyMetalBuilt = 100, radars = 0 } })
		world.slipRoll = 0
		assert.are.equal(TURRET, projectOf(world))
	end)
end)

describe("SimpleAI's pauses", function()
	-- The frames that a builder waits before its project, in whole turns.
	local function pauseOf(setup, pauseRoll)
		local world = newWorld(setup)
		world.pauseRoll = pauseRoll
		assert.is_nil(projectOf(world))
		local frame = 0
		while not lastOrder(world, BUILDER_ID) do
			frame = world.game.frame
			runTurns(world, 1)
			assert(frame < 1000)
		end
		return frame
	end

	it("last as long as the level says, give or take 30%", function()
		assert.are.equal(120, pauseOf({ level = "normal" }, 100))
		assert.are.equal(90, pauseOf({ level = "normal" }, 70))
		assert.are.equal(150, pauseOf({ level = "normal" }, 130)) -- 156 frames without the half turn before the first visit
		assert.are.equal(300, pauseOf({ level = "easy" }, 100))
	end)

	-- A turn of 8 teams lasts 120 frames, half of which the builder has waited before its first visit.
	it("are shorter by half a turn of all teams", function()
		local teams = {}
		for teamID = 0, 7 do
			teams[teamID] = "SimpleAI"
		end
		for level, turns in pairs({ normal = 2, easy = 3 }) do
			local world = newWorld({ level = level, teams = teams })
			runTurns(world, 8 * turns - 8)
			assert.is_nil(lastOrder(world, BUILDER_ID))
			runTurns(world, 8)
			assert.are.equal(GUARD, assert(lastOrder(world, BUILDER_ID)).cmdID)
		end
	end)

	it("do not happen on the hard level, which has none", function()
		assert.are.equal(-GUARD, projectOf(newWorld({ level = "hard" })))
	end)

	it("begin anew for another builder with the same ID", function()
		local world = newWorld({ level = "normal", energy = 65 })
		assert.is_nil(projectOf(world))
		world.game.gadget:MetaUnitRemoved(BUILDER_ID, CONSTRUCTOR, 0)
		world.game.gadget:MetaUnitAdded(BUILDER_ID, CONSTRUCTOR, 0)
		runTurns(world, 8)
		assert.is_nil(lastOrder(world, BUILDER_ID))
		runTurns(world, 1)
		assert.is_not_nil(lastOrder(world, BUILDER_ID))
	end)

	it("come again before the next project, but not after the guard of a factory", function()
		local world = newWorld({ level = "normal", energy = 65, team = { energyOutput = 65 } })
		assert.is_nil(projectOf(world))
		runTurns(world, 8)
		assert.are.equal(SOLAR, -lastOrder(world, BUILDER_ID).cmdID)
		addUnits(world, SOLAR, 1, BUILDER_ID)
		assert.is_nil(projectOf(world))
		runTurns(world, 8)
		assert.are.equal(GUARD, lastOrder(world, BUILDER_ID).cmdID)
		assert.are.equal(-GUARD, projectOf(world))
	end)
end)

describe("SimpleAI's searches for a place", function()
	it("go on at the next visit without another pause", function()
		local world = newWorld({ level = "normal", team = { radars = 0 } })
		world.isSearching, world.pauseRoll = true, 0
		assert.is_nil(projectOf(world))
		world.isSearching, world.pauseRoll = nil, 100
		assert.are.equal(RADAR, projectOf(world))
	end)

	it("have their own order and no plan when they lead across the shore", function()
		local world = newWorld({ energy = 65, team = { radars = 0 } })
		world.isAcrossShore = true
		assert.are.equal(-MOVE, projectOf(world))
		assert.are.equal(1, world.game.units[BUILDER_ID].commands)
		assert.is_nil(world.ai.plans[BUILDER_ID])
		world.isAcrossShore = nil
		assert.are.equal(SOLAR, projectOf(world))
	end)

	it("begin anew after a visit without a need", function()
		local world = newWorld({ team = { radars = 0 } })
		world.isSearching = true
		projectOf(world)
		world.team.radars, world.isSearching = 1, nil
		assert.are.equal(-GUARD, projectOf(world))
		assert.is_nil(world.ai.searchRing[BUILDER_ID])
	end)

	it("without a place leave the need to other builders for 900 frames", function()
		local world = newWorld({ builders = { CONSTRUCTOR, CONSTRUCTOR }, energy = 65 })
		world.fitsNowhere[SOLAR] = true
		world.game.units[2].commands = 1
		assert.is_nil(projectOf(world, 1))
		world.fitsNowhere = {}
		assert.are.equal(-GUARD, projectOf(world, 1))
		assert.are.equal(SOLAR, projectOf(world, 2))
		addUnits(world, SOLAR, 1, 2)
		world.game.resources[0].energy.income = 60
		world.team.energyOutput = 0
		world.game.remove(2)
		world.game.units[1].commands = 1
		runTurns(world, 56)
		assert.is_true(world.game.frame <= 900)
		assert.are.equal(-GUARD, projectOf(world, 1))
		assert.are.equal(SOLAR, projectOf(world, 1))
	end)
end)

describe("SimpleAI's builders without a need", function()
	---@return SimpleAIAlarm
	local function pastAlarm(last)
		return { x = 1700, z = 1800, strength = 100, answerAt = last, last = last }
	end

	it("reclaim or repair once where the last alarm was, by the metal in stock", function()
		for stock, expected in pairs({ [490] = RECLAIM, [510] = REPAIR }) do
			local world = newWorld({ builders = { CONSTRUCTOR, CONSTRUCTOR } })
			world.game.resources[0].metal.stock = stock
			world.team.pastAlarm = pastAlarm(0)
			world.game.units[2].commands = 1
			assert.are.equal(-expected, projectOf(world, 1))
			assert.are.same({ 1700, 50, 1800, 1000 }, lastOrder(world, 1).params)
			assert.are.equal(-GUARD, projectOf(world, 2))
			assert.is_nil(world.team.pastAlarm)
		end
	end)

	it("end that after 900 frames", function()
		local world = newWorld({ team = { pastAlarm = pastAlarm(0) } })
		assert.are.equal(-REPAIR, projectOf(world))
		runTurns(world, 59)
		assert.are.equal(REPAIR, lastOrder(world, BUILDER_ID).cmdID)
		runTurns(world, 1)
		assert.are.equal(GUARD, lastOrder(world, BUILDER_ID).cmdID)
	end)

	it("do not go there after 5400 frames", function()
		for age, expected in pairs({ [5399] = -REPAIR, [5400] = -GUARD }) do
			local world = newWorld({ team = { pastAlarm = pastAlarm(-age) } })
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("do not go there as a commander", function()
		local world = newWorld({ builders = { COMMANDER }, team = { pastAlarm = pastAlarm(0) } })
		assert.are.equal(-GUARD, projectOf(world))
		assert.is_not_nil(world.team.pastAlarm)
	end)

	for name, builderDefID in pairs({ constructor = CONSTRUCTOR, commander = COMMANDER }) do
		it("end the guard of the factory after 450 frames and look for a need again, as a " .. name, function()
			local world = newWorld({ builders = { builderDefID } })
			assert.are.equal(-GUARD, projectOf(world))
			world.team.radars = 0
			runTurns(world, 29)
			assert.are.equal(GUARD, lastOrder(world, BUILDER_ID).cmdID)
			runTurns(world, 1)
			assert.are.equal(-RADAR, lastOrder(world, BUILDER_ID).cmdID)
			local radar = lastOrder(world, BUILDER_ID)
			world.game.units[BUILDER_ID].isWorking = true
			runTurns(world, 35)
			assert.are.equal(radar, lastOrder(world, BUILDER_ID))
		end)
	end

	it("go on with their guard while there is nothing else to do, without another order", function()
		local world = newWorld()
		assert.are.equal(-GUARD, projectOf(world))
		local guard = lastOrder(world, BUILDER_ID)
		world.game.units[BUILDER_ID].repairs = 77 -- the unit in the factory
		runTurns(world, 95)
		assert.are.equal(guard, lastOrder(world, BUILDER_ID))
		world.team.radars, world.isSearching = 0, true
		runTurns(world, 40)
		assert.are.equal(guard, lastOrder(world, BUILDER_ID)) -- also while they look for a place
		world.isSearching = nil
		runTurns(world, 1)
		assert.are.equal(-RADAR, lastOrder(world, BUILDER_ID).cmdID)
	end)

	it("wait in the same queue as idle ones when their guard is over", function()
		local builders = {}
		for i = 1, 40 do
			builders[i] = CONSTRUCTOR
		end
		local world = newWorld({ builders = builders })
		runTurns(world, 30)
		world.team.armyMetalBuilt = 1e6
		world.onSearch = function()
			world.ai.queriesLeft = 0 -- so a frame has room for one of them
		end
		-- The turn visits three units per frame, from the last to the first, and the five buildings before the builders.
		world.game.run(450, 453)
		local turrets = {}
		for unitID = 1, 40 do
			turrets[#turrets + 1] = lastOrder(world, unitID).cmdID == -TURRET and unitID or nil
		end
		assert.are.same({ 38, 39, 40 }, turrets)
	end)

	it("guard the next factory when they lost the first one", function()
		local world = newWorld()
		assert.are.equal(-GUARD, projectOf(world))
		local nextID = addUnits(world, FACTORY, 1)
		world.game.remove(FACTORY_ID, 1)
		runTurns(world, 30)
		assert.are.same({ nextID }, lastOrder(world, BUILDER_ID).params)
	end)

	it("are not called back from the way home when the time of their guard is over", function()
		local world = newWorld({ builders = { COMMANDER }, modOptions = { deathmode = "own_com" } })
		assert.are.equal(-GUARD, projectOf(world))
		world.game.units[BUILDER_ID].x = 5000
		runTurns(world, 30)
		local wayHome = lastOrder(world, BUILDER_ID)
		assert.are.equal(MOVE, wayHome.cmdID)
		runTurns(world, 10)
		assert.are.equal(wayHome, lastOrder(world, BUILDER_ID))
	end)

	it("are not stopped by the end of a guard that they left early, nor by that of a lost one", function()
		for _, isLost in ipairs({ true, false }) do
			local world = newWorld()
			assert.are.equal(-GUARD, projectOf(world))
			if isLost then
				world.game.gadget:MetaUnitRemoved(BUILDER_ID, CONSTRUCTOR, 0)
				world.game.gadget:MetaUnitAdded(BUILDER_ID, CONSTRUCTOR, 0)
			else
				world.team.radars = 0
				assert.are.equal(RADAR, projectOf(world))
				world.game.units[BUILDER_ID].isWorking = true
			end
			runTurns(world, 35)
			assert.are_not.equal(STOP, lastOrder(world, BUILDER_ID).cmdID)
		end
	end)

	it("guard nothing when no kind of factory finds a place", function()
		local world = newWorld({ base = { RADAR, MEX } })
		world.fitsNowhere[FACTORY], world.fitsNowhere[SimpleAISupport.SECOND_FACTORY] = true, true
		assert.is_nil(projectOf(world))
		assert.is_nil(projectOf(world))
	end)

	it("guard a factory far from home only while the commander need not be careful", function()
		for deathmode, expected in pairs({ own_com = false, neverend = -GUARD }) do
			local world = newWorld({ builders = { COMMANDER }, modOptions = { deathmode = deathmode } })
			world.game.units[FACTORY_ID].x = 5000
			assert.are.equal(expected or nil, projectOf(world))
		end
	end)

	it("guard no factory far from the home to which the commander had to go", function()
		local world = newWorld({ builders = { COMMANDER }, modOptions = { deathmode = "neverend" } })
		world.game.units[FACTORY_ID].x = 5000
		world.ai.commanderStart[0] = { x = 7000, z = 7000 } -- where nothing stands any more
		assert.is_nil(projectOf(world))
	end)
end)

describe("SimpleAI's harvest of wrecks", function()
	local FIELD = { x = 3000, z = 2000 }

	-- A team that lacks metal, next to a field.
	local function newHarvestWorld(setup)
		setup = setup or {}
		setup.field = setup.field or FIELD
		local world = newWorld(setup)
		world.game.resources[0].metal.stock = setup.metalStock or 499
		world.pauseRoll = 0
		return world
	end

	it("is an order to reclaim within 400 of the place, the metal before the trees", function()
		local world = newHarvestWorld()
		assert.are.equal(-RECLAIM, projectOf(world))
		local order = lastOrder(world, BUILDER_ID)
		assert.are.same({ 3000, 50, 2000, 400 }, order.params)
		assert.are.equal(64, order.options) -- CTRL
	end)

	for name, case in pairs({
		["after a factory"] = { { base = { MEX, MEX, MEX }, energy = 50 }, FACTORY },
		["after anti-air turrets"] = { { antiAir = 1 }, AA_TURRET },
		["after energy"] = { { energy = 0 }, SOLAR },
		["after a construction turret"] = { { metal = 12.1, energy = 900 }, NANO_TURRET },
		["after the energy storage"] = { { energy = 900, storages = 0 }, ENERGY_STORAGE },
		["before a free metal spot"] = { { spots = 1 }, -RECLAIM },
		["before a converter, a turret and a radar"] = {
			{ stock = 860, team = { armyMetalBuilt = 10, radars = 0 } },
			-RECLAIM,
		},
	}) do
		it("comes " .. name, function()
			local world = newHarvestWorld(case[1])
			world.ai.antiAirWanted[0] = case[1].antiAir or 0
			assert.are.equal(case[2], projectOf(world))
		end)
	end

	it("waits for the extractors of a team that lost its factory", function()
		assert.are.equal(MEX, projectOf(newHarvestWorld({ base = { MEX }, spots = 1 })))
	end)

	for name, case in pairs({
		["at a level that does not harvest"] = { { level = "easy" } },
		["for a SimpleDefenderAI"] = { { luaAI = "SimpleDefenderAI" } },
		["with the metal storage half full"] = { { metalStock = 500 } },
		["with as many harvesters as the level has: hard"] = { { harvesters = 3 } },
		["with one less than that"] = { { harvesters = 2 }, isOpen = true },
		["with as many harvesters as the level has: normal"] = { { level = "normal", harvesters = 1 } },
		["with none on normal"] = { { level = "normal" }, isOpen = true },
	}) do
		it((case.isOpen and "goes on " or "does not happen, nor ask for a field, ") .. name, function()
			local setup = case[1]
			local world = newHarvestWorld(setup)
			world.game.units[BUILDER_ID].commands = 1
			runTurns(world, 1)
			world.team.planned.wreck = setup.harvesters or 0
			assert.are.equal(case.isOpen and -RECLAIM or -GUARD, projectOf(world))
			assert.are.equal(case.isOpen and 1 or 0, #world.ranges)
		end)
	end

	it("does not happen without a field, and holds nothing up", function()
		local world = newHarvestWorld({ spots = 1 })
		world.field = nil
		assert.are.equal(MEX, projectOf(world))
	end)

	it("reaches as far as the level says, for a commander 1000", function()
		for level, range in pairs({ normal = 1500, hard = 6000 }) do
			local world = newHarvestWorld({ level = level })
			projectOf(world)
			assert.are.same({ range }, world.ranges)
			world = newHarvestWorld({ level = level, builders = { COMMANDER } })
			projectOf(world)
			assert.are.same({ 1000 }, world.ranges)
		end
	end)

	-- With the real wrecks.lua. The home is at 1000, 950 and the factory at 1100, 1000.
	it("takes a commander no further than 1000 from its home, but not a constructor", function()
		for x, expected in pairs({ [2000] = { -RECLAIM, -RECLAIM }, [2001] = { -GUARD, -RECLAIM } }) do
			for i, builderDefID in ipairs({ COMMANDER, CONSTRUCTOR }) do
				local wrecks = {}
				for featureID = 1, 5 do
					wrecks[featureID] = { defID = SimpleAISupport.WRECK, x = x, z = 950 }
				end
				local world = newHarvestWorld({ builders = { builderDefID }, wrecks = wrecks })
				world.game.units[BUILDER_ID].commands = 1
				runTurns(world, 20) -- reads every cell of the map
				assert.are.equal(expected[i], projectOf(world))
				if expected[i] == -RECLAIM then
					assert.are.same({ x, 50, 950, 400 }, lastOrder(world, BUILDER_ID).params)
				end
			end
		end
	end)

	-- With the real wrecks.lua and builders.lua.
	it("goes on during an alarm, but not within 800 of its place", function()
		for distance, expected in pairs({ [799] = -GUARD, [800] = -RECLAIM }) do
			local wrecks = {}
			for featureID = 1, 5 do
				wrecks[featureID] = { defID = SimpleAISupport.WRECK, x = 3000, z = 950 }
			end
			local world = newHarvestWorld({ wrecks = wrecks })
			world.game.units[BUILDER_ID].commands = 1
			runTurns(world, 20) -- reads every cell of the map
			local alarm = { x = 3000 + distance, z = 950, strength = 100, answerAt = 0, last = world.game.frame }
			world.ai.armies[0].alarm = alarm
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("is planned before the field is claimed, as a new plan gives up the claim of the last one", function()
		local world = newHarvestWorld()
		projectOf(world)
		assert.are.same({ [BUILDER_ID] = "wreck" }, world.claims)
		assert.are.equal(1, world.team.planned.wreck)
	end)

	it("is the work of as many builders as the level says, the others go on", function()
		for level, harvesters in pairs({ normal = 1, hard = 3 }) do
			local builders = { CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }
			local world = newHarvestWorld({ level = level, builders = builders, spots = 9 })
			runTurns(world, 1)
			local orders = { [RECLAIM] = 0, [-MEX] = 0 }
			for builderID = 1, 4 do
				local cmdID = lastOrder(world, builderID).cmdID
				orders[cmdID] = orders[cmdID] + 1
			end
			assert.are.same({ [RECLAIM] = harvesters, [-MEX] = 4 - harvesters }, orders)
			assert.are.equal(harvesters, world.team.planned.wreck)
		end
	end)

	-- The builder stands at 1000, 950 and walks 40 elmos per second.
	it("ends 900 frames after the builder should be there, when it asks again", function()
		for distance, turns in pairs({ [0] = 60, [3000] = 150 + 60 }) do
			for name, field in pairs({ ["for the same field"] = true, ["without another field"] = false }) do
				local world = newHarvestWorld({ field = { x = 1000 + distance, z = 950 } })
				assert.are.equal(-RECLAIM, projectOf(world))
				local first = lastOrder(world, BUILDER_ID)
				world.field = field and world.field or nil
				runTurns(world, turns - 1)
				assert.are.equal(first, lastOrder(world, BUILDER_ID), name)
				runTurns(world, 1)
				assert.are.equal(field and RECLAIM or GUARD, lastOrder(world, BUILDER_ID).cmdID, name)
				assert.are_not.equal(first, lastOrder(world, BUILDER_ID), name)
				assert.are.equal(field and 1 or 0, world.team.planned.wreck)
				assert.are.same(field and { [BUILDER_ID] = "wreck" } or {}, world.claims)
			end
		end
	end)

	it("is followed by the pause of the level like a building", function()
		local world = newHarvestWorld({ level = "normal", field = { x = 1000, z = 950 } })
		assert.are.equal(-RECLAIM, projectOf(world))
		local first = lastOrder(world, BUILDER_ID)
		world.pauseRoll = 100
		runTurns(world, 67)
		assert.are.equal(first, lastOrder(world, BUILDER_ID))
		runTurns(world, 1)
		assert.are_not.equal(first, lastOrder(world, BUILDER_ID))
	end)

	it("ends when the metal storage is more than 80% full, also while the factory is busy", function()
		local world = newHarvestWorld()
		world.game.units[FACTORY_ID].queue = 5
		assert.are.equal(-RECLAIM, projectOf(world))
		world.ai.plans[77] = { teamID = 1, need = "wreck", amount = 1 } -- another team's harvester
		world.ai.areaWorkEnds[77] = 5000
		world.game.resources[0].metal.stock = 800
		runTurns(world, 6)
		assert.are.equal(RECLAIM, lastOrder(world, BUILDER_ID).cmdID)
		world.game.resources[0].metal.stock = 801
		runTurns(world, 2)
		assert.are_not.equal(RECLAIM, lastOrder(world, BUILDER_ID).cmdID)
		assert.are.equal(0, world.team.planned.wreck)
		assert.are.equal(5000, world.ai.areaWorkEnds[77])
	end)

	it("does not end the way of other builders with a full storage", function()
		local world = newHarvestWorld({ builders = { CONSTRUCTOR, CONSTRUCTOR }, energy = 65 })
		assert.are.equal(SOLAR, projectOf(world, 2))
		local order = lastOrder(world, 2)
		assert.are.equal(RECLAIM, lastOrder(world, 1).cmdID)
		world.game.units[2].isWorking = true
		world.game.resources[0].metal.stock = 1000
		runTurns(world, 2)
		assert.are.equal(order, lastOrder(world, 2))
		assert.is_nil(world.ai.areaWorkEnds[2])
	end)

	it("ends the search for a place that the builder had begun", function()
		local world = newHarvestWorld({ energy = 65 })
		world.isSearching = true
		assert.is_nil(projectOf(world))
		assert.are.equal(6, world.ai.searchRing[BUILDER_ID])
		world.team.energyOutput = 900
		assert.are.equal(-RECLAIM, projectOf(world))
		assert.is_nil(world.ai.searchRing[BUILDER_ID])
	end)
end)

describe("SimpleAI's energy storage", function()
	for level, income in pairs({ easy = 600, normal = 400, hard = 250 }) do
		it("is built from the energy income of the level on: " .. level, function()
			for offset, expected in pairs({ [-1] = -GUARD, [0] = ENERGY_STORAGE }) do
				local world = newWorld({ level = level, energy = income + offset, storages = 0 })
				world.pauseRoll = 0
				assert.are.equal(expected, projectOf(world))
			end
		end)
	end

	it("waits until the energy for the d-gun is in stock", function()
		for stock, expected in pairs({ [599] = -GUARD, [600] = ENERGY_STORAGE }) do
			local world = newWorld({ builders = { CONSTRUCTOR, COMMANDER }, energy = 250, storages = 0, stock = stock })
			world.ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 0, 500 }
			world.game.units[2].commands = 1
			world.team.planned.energy = 20 -- another builder is on the way to a generator
			assert.are.equal(expected, projectOf(world))
		end
	end)

	for name, case in pairs({
		["after a construction turret"] = { { metal = 12.1, energy = 900 }, NANO_TURRET },
		["before a free metal spot"] = { { energy = 250, spots = 1 }, ENERGY_STORAGE },
		["before a converter, a turret and a radar"] = {
			{ energy = 250, stock = 860, team = { armyMetalBuilt = 10, radars = 0 } },
			ENERGY_STORAGE,
		},
	}) do
		it("comes " .. name, function()
			case[1].storages = 0
			assert.are.equal(case[2], projectOf(newWorld(case[1])))
		end)
	end

	it("is one, also with two builders in one turn, and another one only after its loss", function()
		local world = newWorld({ builders = { CONSTRUCTOR, CONSTRUCTOR }, energy = 900, storages = 0 })
		local function projects()
			world.game.units[1].commands, world.game.units[2].commands = 0, 0
			local before = #world.game.orders
			runTurns(world, 1)
			local storages = 0
			for i = before + 1, #world.game.orders do
				storages = storages + (world.game.orders[i].cmdID == -ENERGY_STORAGE and 1 or 0)
			end
			return storages
		end
		assert.are.equal(1, projects())
		local builderID = lastOrder(world, 1).cmdID == -ENERGY_STORAGE and 1 or 2
		local storageID = addUnits(world, ENERGY_STORAGE, 1, builderID)
		world.game.units[storageID].isBeingBuilt = true
		assert.are.same({ 1, 0 }, { world.team.energyStorages, world.team.planned.storage })
		assert.are.equal(0, projects())
		world.game.units[storageID].isBeingBuilt = nil
		assert.are.equal(0, projects())
		world.game.remove(storageID, 1)
		assert.are.equal(1, projects())
	end)
end)

-- The three shares of what the team holds without an energy storage: 15%, half and 85%, the last with 75% of the rest.
describe("SimpleAI's marks for little and much energy", function()
	-- What the team can hold without the energy storage, what the engine says that it can hold, and the highest mark.
	for name, case in pairs({
		["without an energy storage"] = { own = 1000, total = 1000, high = 850 },
		["with one"] = { own = 1000, total = 7000, high = 5350, has = true },
		["with one under construction"] = { own = 1000, total = 1000, high = 850, has = true, isBeingBuilt = true },
		["with one under construction and much storage of its own"] = {
			own = 8000,
			total = 8000,
			high = 6800,
			has = true,
			isBeingBuilt = true,
		},
		["with a paralysed one"] = { own = 1000, total = 1000, high = 850, has = true, isParalysed = true },
	}) do
		local function newStorageWorld(share, setup)
			setup.stock, setup.storages = share * case.own, 0
			local world = newWorld(setup)
			world.game.resources[0].energy.storage = case.total
			world.game.blockedDefs[ADVANCED_SOLAR] = true -- which only a large stock can pay
			if case.has then
				local storage = world.game.units[addUnits(world, ENERGY_STORAGE, 1)]
				storage.isBeingBuilt, storage.isParalysed = case.isBeingBuilt, case.isParalysed
			end
			return world
		end

		it("ask for generators when it is low: " .. name, function()
			for share, expected in pairs({ [0.149] = SOLAR, [0.151] = -GUARD }) do
				assert.are.equal(expected, projectOf(newStorageWorld(share, {})))
			end
		end)

		-- Converters of the game keep 75% of all storage. A team that holds no more than that wants no others beside them.
		it("ask for converters and no generators when nearly all storage is full: " .. name, function()
			for offset, expected in pairs({ [-1] = SOLAR, [1] = CONVERTER }) do
				local share = (case.high + offset) / case.own
				assert.are.equal(expected, projectOf(newStorageWorld(share, { metal = 7.9 })))
			end
		end)

		it("ask for another factory when metal overflows and it is over half: " .. name, function()
			for share, expected in pairs({ [0.499] = -GUARD, [0.501] = SimpleAISupport.SECOND_FACTORY }) do
				local world = newStorageWorld(share, { metal = 12, energy = 200, team = { nanoTurrets = 9 } })
				world.game.resources[0].metal.stock = 900
				world.game.units[BUILDER_ID].commands = 1
				runTurns(world, 24)
				assert.are.equal(expected, projectOf(world))
			end
		end)
	end

	it("note down for the cloak what the finished energy storage adds", function()
		local world = newWorld({ storages = 0 })
		runTurns(world, 1)
		assert.are.equal(0, world.team.addedStorage)
		local storageID = addUnits(world, ENERGY_STORAGE, 1)
		world.game.units[storageID].isBeingBuilt = true
		runTurns(world, 4)
		assert.are.equal(0, world.team.addedStorage)
		world.game.units[storageID].isBeingBuilt = nil
		runTurns(world, 4)
		assert.are.equal(6000, world.team.addedStorage)
		world.game.remove(storageID, 1)
		runTurns(world, 4)
		assert.are.equal(0, world.team.addedStorage)
	end)
end)

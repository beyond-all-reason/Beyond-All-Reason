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
local METAL_STORAGE, ADVANCED_CONSTRUCTOR = SimpleAISupport.METAL_STORAGE, SimpleAISupport.ADVANCED_CONSTRUCTOR
local GUARD, RECLAIM, REPAIR, STOP, MOVE = 25, 90, 40, 0, 10
local TURN = 15
local FACTORY_ID, BUILDER_ID = 100, 1 -- further builders have the next IDs

-- With what the commander makes of energy and extractors use.
local function defsLike(unitDefs)
	local defs = table.shallowCopy(unitDefs)
	local commanderDef = table.shallowCopy(defs[COMMANDER]) ---@type table<string, any>
	commanderDef.energyMake = 30
	defs[COMMANDER] = commanderDef
	for unitDefID, upkeep in pairs({ [MEX] = 3, [ADVANCED_MEX] = 20 }) do
		local extractorDef = table.shallowCopy(defs[unitDefID]) ---@type table<string, any>
		extractorDef.energyUpkeep = upkeep
		defs[unitDefID] = extractorDef
	end
	return defs
end
local UNIT_DEFS, ADVANCED_DEFS = defsLike(SimpleAISupport.BUILDER_DEFS), defsLike(SimpleAISupport.ADVANCED_DEFS)
local ADVANCED_RADAR = 60
ADVANCED_DEFS[ADVANCED_RADAR] = SimpleAISupport.unitDef(
	"advanced_radar",
	{ isBuilding = true, metalCost = 400, radarDistance = 3500, customParams = { techlevel = "2" } }
)

-- A base that needs nothing at an income of 5 metal and 100 energy while there is no metal spot to take.
local BASE = { FACTORY, MEX, MEX, MEX, RADAR }

---@class SimpleAINeedsWorld
---@field game SimpleAISpecGame
---@field ai SimpleAIContext
---@field team SimpleAITeam
---@field spots integer that can still be taken
---@field spotSearches integer so far
---@field upgrades table? the place of the weaker extractor that the next one replaces
---@field fitsNowhere table<integer, boolean?>
---@field isSearching boolean? the search for a place goes on at the next visit
---@field isAcrossShore boolean? the only place is there, so the builder walks to it first
---@field onSearch fun()? runs at each search for a place
---@field isInReach boolean? the order to build starts the building at once, as in the engine
---@field near integer[]? the units that the last building should be next to
---@field at SimpleAIPlace? the place that it should be near
---@field post string|false the kind of the post that every builder finds for a gun turret, at 1700, 1100
---@field firstGunPost { x: number, z: number }? the post for the first gun turret of the base, whoever asks
---@field firstGunDefID integer? what was last asked for there
---@field outpost { x: number, z: number }? the post before the extractor that every builder finds
---@field outpostsFor table[] of each search for one: the gun turret and the extractor
---@field spotAt { x: number, z: number }? the place of the next spots
---@field closed table<any, true?> "reach", or the unitDefID of a building that has no room
---@field isUnsafe boolean? wherever a builder fled from
---@field hasGap boolean? something of the team has no radar near it, at 1800, 1200
---@field slipRoll integer
---@field pauseRoll integer percent
---@field draws integer
---@field field { x: number, z: number }? the best field of wrecks, whoever asks
---@field ranges number[] of the searches for a field
---@field claims table<integer, string?> builderID -> need of its plan when it claimed a field, until it gives that up

-- Without setup.storages the team counts an energy storage, so that a high income asks for none. Without setup.dials it wants
-- a construction turret for each 9 metal per second, also the first one.
---@return SimpleAINeedsWorld
local function newWorld(setup)
	setup = setup or {}
	local world = { spots = setup.spots or 0, fitsNowhere = {}, slipRoll = 99, pauseRoll = 100, draws = 0 }
	world.field, world.ranges, world.claims = setup.field, {}, {}
	world.post = setup.post == nil and "front" or setup.post
	world.spotSearches, world.outpostsFor, world.closed = 0, {}, {}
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
		dials = table.merge({ nano = 9, nanoPerFactory = 0, nanoFrom = 0 }, setup.dials or {}),
		unitDefs = setup.isAdvanced and ADVANCED_DEFS or UNIT_DEFS,
		units = units,
		features = setup.wrecks,
		windMax = setup.windMax or 10.3, -- a solar collector gives a little more for its cost than 5.15 of wind
		random = function(low, high)
			world.draws = world.draws + 1
			return high == 99 and world.slipRoll or low == 70 and world.pauseRoll or high == 1000 and 501 or low
		end,
		spring = {
			-- States are left out.
			GiveOrderToUnit = function(unitID, cmdID, params, options)
				if not SimpleAISupport.isState(cmdID) then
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
			["failures.lua"] = function(ai)
				function ai.IsClosed(_, unitDefID, _, _, cause)
					return world.closed[cause == "room" and unitDefID or "reach"] or false
				end
			end,
			["builders.lua"] = function(ai)
				function ai.MayBuildAt()
					return not world.isUnsafe
				end
			end,
			["places.lua"] = function(ai)
				function ai.OutpostPost(_, _, gunDefID, extractor)
					table.insert(world.outpostsFor, { gunDefID, extractor })
					return world.outpost
				end
				function ai.OpenSpot(teamID, builderID)
					world.spotSearches = world.spotSearches + 1
					if world.spots < 1 then
						if units[builderID].defID ~= COMMANDER then
							ai.teams[teamID].noSpotUntil = ai.slotFrame + 300
						end
						return
					end
					world.spots = world.spots - 1
					local at = world.spotAt or { x = 3000 + 200 * world.spots, z = 3000 }
					local spot = { x = at.x, y = 50, z = at.z }
					return world.upgrades or spot, spot, MEX
				end
				function ai.FirstGunPost(_, _, gunDefID)
					world.firstGunDefID = gunDefID
					return world.firstGunPost
				end
				function ai.GunPost(_, _, frontGun, cheapGun)
					local gunDefID = world.post == "front" and frontGun or world.post ~= "front" and cheapGun
					if world.post and gunDefID then
						return { kind = world.post, x = 1700, z = 1100, defID = gunDefID } --[[@as SimpleAIPost]]
					end
				end
				-- A first one is wanted after four extractors or by a builder without another need.
				function ai.RadarPost(teamID, _, isIdle)
					local team = ai.teams[teamID]
					if world.hasGap or (team.radars < 1 and (isIdle or team.extractors >= 4)) then
						return 1800, 1200
					end
				end
				function ai.SimpleBuildOrder(builderID, unitDefID, _, near, at)
					world.near, world.at = near, at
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
					return true, true, 1500, 1500, 0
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
		["a construction turret for the income of the level"] = { { metal = 9.1, energy = 900 }, NANO_TURRET },
		["none below that income"] = { { metal = 8.9, energy = 900 }, -GUARD },
		["a converter with much energy in stock"] = { { stock = 860 }, CONVERTER },
		["none with less"] = { { stock = 850 }, -GUARD },
		["none while a spot is free"] = { { stock = 860, spots = 1 }, MEX },
		["a turret for a quarter of the army's metal"] = { { team = { armyMetalBuilt = 10 } }, TURRET },
		["no further turret for a quarter of it"] = { { team = { armyMetalBuilt = 400, turretMetal = 101 } }, -GUARD },
		["a further turret for more"] = { { team = { armyMetalBuilt = 408, turretMetal = 101 } }, TURRET },
		["a radar when there is none"] = { { team = { radars = 0 } }, RADAR },
		["no second radar"] = { { mexes = 9, energy = 200, team = { nanoTurrets = 1 } }, -GUARD },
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

	-- Of 24.1 metal per second. All of it needs energy: 337 per second, and 9 for the extractors.
	it("leave out what allies send for a T2 factory, except for energy", function()
		for _, case in ipairs({
			{ sent = 0, energy = 900, team = { nanoTurrets = 1 }, expected = NANO_TURRET },
			{ sent = 12, energy = 900, team = { nanoTurrets = 1 }, expected = -GUARD },
			{ sent = 0, energy = 900, team = { nanoTurrets = 9 }, antiAir = 3, expected = AA_TURRET },
			{ sent = 12, energy = 900, team = { nanoTurrets = 9 }, antiAir = 3, expected = -GUARD },
			{ sent = 12, energy = 345, team = { nanoTurrets = 9 }, expected = ADVANCED_SOLAR },
		}) do
			local world = newWorld({ metal = 24.1, energy = case.energy, team = case.team })
			world.ai.antiAirWanted[0], world.ai.antiAirCount[0] = case.antiAir or 0, case.antiAir or 0
			world.ai.antiAirWanted[0] = world.ai.antiAirWanted[0] + (case.antiAir and 1 or 0)
			world.team.receivedIncome, world.team.readFrame = case.sent, 0
			world.team.metalIncome, world.team.energyIncome, world.team.energyStock = 24.1, case.energy, 500
			world.team.energyShare = 0.5
			assert.are.equal(case.expected, projectOf(world))
		end
	end)

	-- The factory stands at 1100, 1000.
	it("leave a construction turret to builders up to 1500 from the main factory, unless metal piles up", function()
		for _, case in ipairs({ { 2600, 0, NANO_TURRET }, { 2601, 299, -GUARD }, { 2601, 300, NANO_TURRET } }) do
			local world = newWorld({ metal = 12.1, energy = 900 })
			local builder = world.game.units[BUILDER_ID]
			builder.x, builder.z = case[1], 1000
			world.game.resources[0].metal.stock = case[2]
			assert.are.equal(case[3], projectOf(world))
		end
	end)

	it("send a turret and a radar to the post that waits for one", function()
		for expected, team in pairs({ [TURRET] = { armyMetalBuilt = 100 }, [RADAR] = { radars = 0 } }) do
			local world = newWorld({ team = team })
			assert.are.equal(expected, projectOf(world))
			assert.are.equal(expected == TURRET and 1700 or 1800, assert(world.at).x)
			assert.are.equal(world.at, assert(world.ai.plans[BUILDER_ID]).post)
			assert.is_nil(world.near)
		end
		local world = newWorld({ team = { armyMetalBuilt = 100 }, post = false })
		assert.are.equal(-GUARD, projectOf(world))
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

	it("puts off what costs more than that while the stock is below it and falls, and a gun turret as well", function()
		for name, case in pairs({
			["falls"] = { before = 700, expected = -GUARD },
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
			world.team.steadyOutput = 1000 -- with less it would leave the wind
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
		world.game.run(15, 29) -- the turn of team 1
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
		world.game.run(15, 29) -- the turn of team 1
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

	it("keep the post of a gun turret when the second need, a radar, has none", function()
		local world = newWorld({ level = "easy", team = { armyMetalBuilt = 100 } })
		world.slipRoll, world.pauseRoll = 0, 0
		assert.are.equal(TURRET, projectOf(world))
		assert.are.equal(1700, assert(world.at).x)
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
	local function pauseOf(pause, pauseRoll)
		local world = newWorld({ dials = { pause = pause } })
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
		assert.are.equal(120, pauseOf(120, 100))
		assert.are.equal(90, pauseOf(120, 70))
		assert.are.equal(150, pauseOf(120, 130)) -- 156 frames without the half turn before the first visit
		assert.are.equal(300, pauseOf(300, 100))
	end)

	-- A turn of 8 teams lasts 120 frames, half of which the builder has waited before its first visit.
	it("are shorter by half a turn of all teams", function()
		local teams = {}
		for teamID = 0, 7 do
			teams[teamID] = "SimpleAI"
		end
		for pause, turns in pairs({ [120] = 2, [300] = 3 }) do
			local world = newWorld({ dials = { pause = pause }, teams = teams })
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
		local world = newWorld({ dials = { pause = 120 }, energy = 65 })
		assert.is_nil(projectOf(world))
		world.game.gadget:MetaUnitRemoved(BUILDER_ID, CONSTRUCTOR, 0)
		world.game.gadget:MetaUnitAdded(BUILDER_ID, CONSTRUCTOR, 0)
		runTurns(world, 8)
		assert.is_nil(lastOrder(world, BUILDER_ID))
		runTurns(world, 1)
		assert.is_not_nil(lastOrder(world, BUILDER_ID))
	end)

	it("come again before the next project, but not after the guard of a factory", function()
		local world = newWorld({ dials = { pause = 120 }, energy = 65, team = { energyOutput = 65 } })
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
		-- The turn visits three units per frame: 45, which is a building, 30 and 15, then 44, 29 and 14, and so on.
		world.game.run(450, 453)
		local turrets = {}
		for unitID = 1, 40 do
			turrets[#turrets + 1] = lastOrder(world, unitID).cmdID == -TURRET and unitID or nil
		end
		assert.are.same({ 14, 15, 29, 30 }, turrets)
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
		["with as many harvesters as the dial says: one"] = { { dials = { harvest = 1 }, harvesters = 1 } },
		["with none of one"] = { { dials = { harvest = 1 } }, isOpen = true },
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
			local dials = { harvest = 1 }
			local world = newHarvestWorld({ level = level, dials = dials })
			projectOf(world)
			assert.are.same({ range }, world.ranges)
			world = newHarvestWorld({ level = level, dials = dials, builders = { COMMANDER } })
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

	it("is the work of as many builders as the dial says, the others go on", function()
		for _, harvesters in ipairs({ 1, 3 }) do
			local builders = { CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }
			local world = newHarvestWorld({ dials = { harvest = harvesters }, builders = builders, spots = 9 })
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
				world.game.units[BUILDER_ID].isWorking = true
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
		local world = newHarvestWorld({ dials = { pause = 120 }, field = { x = 1000, z = 950 } })
		world.game.units[BUILDER_ID].isWorking = true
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

	it("ends when the team has lost its last factory", function()
		local world = newHarvestWorld({ builders = { CONSTRUCTOR, COMMANDER }, team = { radars = 0 } })
		world.game.units[1].isWorking = true
		world.game.units[2].commands = 1
		assert.are.equal(-RECLAIM, projectOf(world, 1))
		world.game.remove(FACTORY_ID, 1)
		assert.are.equal(FACTORY, projectOf(world, 2))
		runTurns(world, 1)
		assert.are.equal(-RADAR, lastOrder(world, 1).cmdID)
		assert.are.equal(0, world.team.planned.wreck)

		world = newHarvestWorld()
		assert.are.equal(-RECLAIM, projectOf(world))
		world.game.remove(FACTORY_ID, 1)
		runTurns(world, 1) -- nobody else asks for a project
		assert.are.equal(-FACTORY, lastOrder(world, 1).cmdID)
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

describe("SimpleAI's gun turrets", function()
	for name, case in pairs({
		["a fourth one by its commander"] = { by = COMMANDER, guns = 3, expected = TURRET },
		["no fifth one by its commander"] = { by = COMMANDER, guns = 4, expected = -GUARD },
		["none by its commander when another builder is on the way to the fourth"] = {
			by = COMMANDER,
			guns = 3,
			plannedGuns = 1,
			expected = -GUARD,
		},
		["a fifth one by a constructor"] = { by = CONSTRUCTOR, guns = 4, expected = TURRET },
		["more by the commander of a SimpleDefenderAI"] = {
			by = COMMANDER,
			guns = 9,
			luaAI = "SimpleDefenderAI",
			expected = TURRET,
		},
	}) do
		it("give a team " .. name, function()
			local team = { armyMetalBuilt = 1000, guns = case.guns, plannedGuns = case.plannedGuns }
			local world = newWorld({ builders = { case.by }, luaAI = case.luaAI, team = team })
			assert.are.equal(case.expected, projectOf(world))
		end)
	end

	it("wait while less than 15% of the energy is in stock, also those of a SimpleDefenderAI", function()
		for _, luaAI in ipairs({ "SimpleAI", "SimpleDefenderAI" }) do
			for stock, expected in pairs({ [149] = -GUARD, [151] = TURRET }) do
				local world = newWorld({ luaAI = luaAI, stock = stock, team = { armyMetalBuilt = 1000 } })
				world.team.planned.energy = 20 -- another builder is on the way to a generator
				assert.are.equal(expected, projectOf(world))
			end
		end
	end)

	it("wait for the energy for the d-gun", function()
		for stock, expected in pairs({ [599] = -GUARD, [600] = TURRET }) do
			local world =
				newWorld({ builders = { CONSTRUCTOR, COMMANDER }, stock = stock, team = { armyMetalBuilt = 1000 } })
			world.ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 0, 500 }
			world.game.units[2].commands = 1
			world.team.planned.energy = 20
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("are left out by a commander that finds no room for one near its home", function()
		for deathmode, expected in pairs({ own_com = -GUARD, neverend = false }) do -- in the first one it is careful
			local world = newWorld({
				builders = { COMMANDER },
				modOptions = { deathmode = deathmode },
				team = { armyMetalBuilt = 1000 },
			})
			world.fitsNowhere[TURRET] = true
			assert.is_nil(projectOf(world))
			-- Otherwise the post itself is left out, which it is not here.
			assert.are.equal(expected or nil, projectOf(world))
		end
	end)

	it("are the cheapest ones everywhere but in front, however rich the team is", function()
		for post, expected in pairs({ front = HEAVY_TURRET, alarm = TURRET, base = TURRET, outpost = TURRET }) do
			local team = { armyMetalBuilt = 1e4, nanoTurrets = 9 }
			assert.are.equal(expected, projectOf(newWorld({ metal = 25, energy = 900, team = team, post = post })))
		end
	end)

	it("against aircraft are 2 and one for every 10 metal per second at most, up to 8", function()
		for metal, most in pairs({ [5] = 2, [19.9] = 3, [20.1] = 4, [200] = 8 }) do
			local world = newWorld({ metal = metal, energy = 9000, team = { nanoTurrets = 99 } })
			world.ai.antiAirWanted[0], world.ai.antiAirCount[0] = 8, most
			assert.are.equal(-GUARD, projectOf(world))
			world.ai.antiAirCount[0] = (most - 1) --[[@as integer]]
			assert.are.equal(AA_TURRET, projectOf(world))
		end
	end)
end)

-- With an average wind of 10 a wind generator gives twice as much for its cost as a solar collector.
describe("SimpleAI's mix of generators", function()
	-- For 20 metal per second and 3 extractors a team wants 289 energy.
	local function windyWorld(setup)
		setup.windMax, setup.metal, setup.energy = 20, setup.metal or 20, setup.energy or 200
		setup.team = setup.team or {}
		setup.team.nanoTurrets = 9
		return newWorld(setup)
	end

	it("has wind once a third of what the team wants is steady", function()
		for steady, expected in pairs({ [96] = SOLAR, [97] = WIND }) do
			assert.are.equal(expected, projectOf(windyWorld({ team = { steadyOutput = steady } })))
		end
		local world = windyWorld({ team = { steadyOutput = 97 }, incomeMultiplier = { [0] = 0.5 } })
		assert.are.equal(SOLAR, projectOf(world))
	end)

	it("begins with 3 solar collectors at 12 metal per second and with 5 at 20", function()
		for metal, solars in pairs({ [12] = 3, [20] = 5 }) do
			local world = windyWorld({ metal = metal, energy = 5 })
			for i = 1, solars + 2 do
				local project = projectOf(world)
				assert.are.equal(i <= solars and SOLAR or WIND, project)
				addUnits(world, project, 1, BUILDER_ID)
			end
		end
	end)

	it("does not count what the commander makes", function()
		local world = windyWorld({ metal = 5, energy = 30, builders = { CONSTRUCTOR, COMMANDER } })
		world.game.units[2].commands = 1
		assert.are.equal(30, world.team.energyOutput)
		assert.are.equal(SOLAR, projectOf(world)) -- a third of 79 is less than those 30
	end)

	it("is wind for a builder that has nothing else", function()
		local world = windyWorld({})
		world.ai.BuildOptions[CONSTRUCTOR].generators = { WIND }
		assert.are.equal(WIND, projectOf(world))
	end)
end)

describe("SimpleAI's metal in stock", function()
	-- The team has a metal storage when the engine says that it can hold 3000 more. It wants a construction turret for each
	-- 12 metal per second.
	local function stockWorld(setup)
		setup.isAdvanced, setup.metal, setup.energy = true, setup.metal or 20, setup.energy or 900
		setup.dials = table.merge({ nano = 12 }, setup.dials or {})
		local world = newWorld(setup)
		world.pauseRoll = 0
		local metal = world.game.resources[0].metal
		metal.stock, metal.storage = setup.metalStock, setup.hasStorage and 4000 or 1000
		if setup.hasStorage then
			addUnits(world, METAL_STORAGE, 1)
		end
		return world
	end

	-- What the team does when it could have built things for 330 frames. More builders than one would answer several needs.
	local function overflowWorld(setup)
		local world = stockWorld(setup)
		world.game.units[BUILDER_ID].commands = 1
		runTurns(world, 22)
		return world
	end

	-- Two construction turrets need 24 metal per second, so 4 more, which 60 seconds bring from 240 metal.
	it("counts as income for construction turrets above half of the storage, with a metal storage too", function()
		for seconds, enough in pairs({ [60] = 740, [90] = 860 }) do
			for _, hasStorage in ipairs({ true, false }) do
				for offset, expected in pairs({ [-1] = -GUARD, [1] = NANO_TURRET }) do
					local setup = { metalStock = enough + offset, hasStorage = hasStorage }
					setup.team, setup.dials = { nanoTurrets = 1 }, { stockSeconds = seconds }
					assert.are.equal(expected, projectOf(stockWorld(setup)))
				end
			end
		end
		local setup = { metalStock = 1000, team = { nanoTurrets = 1 }, dials = { stockSeconds = math.huge } }
		assert.are.equal(-GUARD, projectOf(stockWorld(setup)))
	end)

	it("overflows from 30% of the storage on, not counting what metal storages add", function()
		for _, hasStorage in ipairs({ true, false }) do
			for stock, expected in pairs({ [299] = -GUARD, [301] = SimpleAISupport.SECOND_FACTORY }) do
				local setup = { metalStock = stock, hasStorage = hasStorage, stock = 600, team = { nanoTurrets = 9 } }
				assert.are.equal(expected, projectOf(overflowWorld(setup)))
			end
		end
	end)

	-- A team with everything to do, too poor for a third factory. Its income is for one turret for construction.
	it("is spent on turrets for construction, turrets and a storage before energy while it overflows", function()
		for stock, order in pairs({
			[600] = { NANO_TURRET, NANO_TURRET, AA_TURRET, METAL_STORAGE, SOLAR },
			[400] = { AA_TURRET, SOLAR, SOLAR },
		}) do
			local base = { FACTORY, SimpleAISupport.SECOND_FACTORY, MEX, MEX, MEX }
			local setup = { base = base, metal = 12, energy = 100, stock = stock, metalStock = 900 }
			local world = stockWorld(setup)
			world.game.units[BUILDER_ID].commands = 1
			runTurns(world, 45)
			world.ai.antiAirWanted[0] = 1
			local projects = {}
			for i = 1, #order do
				projects[i] = projectOf(world)
				addUnits(world, projects[i], 1, BUILDER_ID)
				if projects[i] == METAL_STORAGE then
					world.game.resources[0].metal.storage = 4000
				end
			end
			assert.are.same(order, projects)
		end
	end)

	it("pays for another factory after one construction turret more than the income asks for", function()
		local setup = { metalStock = 900, stock = 600, metal = 12, team = { nanoTurrets = 1 } }
		local world = overflowWorld(setup)
		assert.are.equal(NANO_TURRET, projectOf(world))
		addUnits(world, NANO_TURRET, 1, BUILDER_ID)
		assert.are.equal(SimpleAISupport.SECOND_FACTORY, projectOf(world))
	end)

	it("allows eight construction turrets instead of four for each factory while it overflows", function()
		for standing, isWanted in pairs({ [7] = true, [8] = false }) do
			local setup = { metalStock = 900, stock = 600, metal = 200, energy = 9000 } ---@type table<string, any>
			setup.team = { nanoTurrets = standing }
			local world, most = overflowWorld(setup), nil ---@type any, integer?
			function world.ai.NanoFactory(_, each)
				most = each
				return 77
			end
			assert.are.equal(isWanted, projectOf(world) == NANO_TURRET)
			assert.are.equal(isWanted and 8 or nil, most)
		end
	end)

	it("sends no more than two builders to construction turrets at a time", function()
		for planned, expected in pairs({ [1] = NANO_TURRET, [2] = -GUARD }) do
			local world = stockWorld({ metal = 60, metalStock = 500 })
			world.team.planned.nano = planned
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("calls a builder from far away for a construction turret, not counting what metal storages add", function()
		for stock, expected in pairs({ [299] = -GUARD, [300] = NANO_TURRET }) do
			local world = stockWorld({ metal = 12.1, metalStock = stock, hasStorage = true })
			world.game.units[BUILDER_ID].x = 2700
			assert.are.equal(expected, projectOf(world))
		end
	end)
end)

describe("SimpleAI's construction turrets", function()
	-- With an income of 5 metal per second, which asks for none, and two factories.
	local function factoriesWorld(mexes, standing, perFactory)
		local world = newWorld({
			base = { FACTORY, SimpleAISupport.SECOND_FACTORY, RADAR },
			energy = 900,
			team = { nanoTurrets = standing },
			dials = { nanoPerFactory = perFactory or 1, nanoFrom = 20 },
		})
		addUnits(world, MEX, mexes)
		return world
	end

	it("are as many as the factories, by the dial, once there are ten extractors", function()
		assert.are.equal(NANO_TURRET, projectOf(factoriesWorld(10, 1)))
		assert.are.equal(-GUARD, projectOf(factoriesWorld(10, 2)))
		assert.are.equal(-GUARD, projectOf(factoriesWorld(9, 1)))
		assert.are.equal(-GUARD, projectOf(factoriesWorld(10, 1, 0)))
		assert.are.equal(NANO_TURRET, projectOf(factoriesWorld(10, 3, 2)))
		-- Those by the income, one here, do not come on top.
		for standing, expected in pairs({ [0] = NANO_TURRET, [1] = -GUARD }) do
			local setup = { metal = 12.1, energy = 900, team = { nanoTurrets = standing } } ---@type table<string, any>
			setup.dials = { nanoPerFactory = 1 }
			setup.base = { FACTORY, MEX, MEX, MEX, MEX, MEX, MEX, RADAR }
			assert.are.equal(expected, projectOf(newWorld(setup)))
		end
	end)

	it("wait for an income of 20 as well, by the dial, or for ten extractors", function()
		for _, case in ipairs({
			{ metal = 19.9, expected = MEX },
			{ metal = 20.1, expected = NANO_TURRET },
			{ metal = 19.9, nanoFrom = 0, expected = NANO_TURRET },
			{ metal = 19.9, mexes = 7, expected = NANO_TURRET },
			{ metal = 19.9, mexes = 6, expected = MEX },
		}) do
			local setup = { metal = case.metal, energy = 900, spots = 1, dials = { nanoFrom = case.nanoFrom or 20 } }
			local world = newWorld(setup)
			addUnits(world, MEX, case.mexes or 0) -- three stand
			assert.are.equal(case.expected, projectOf(world))
		end
	end)

	it("are four for each factory at most, however rich the team is", function()
		for standing, expected in pairs({ [3] = NANO_TURRET, [4] = -GUARD }) do
			local world = newWorld({ metal = 100, energy = 9000, team = { nanoTurrets = standing } })
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("go next to the factory that should have the next one, nowhere when all have enough", function()
		local world = newWorld({ metal = 12.1, energy = 900 })
		function world.ai.NanoFactory()
			return 77
		end
		assert.are.equal(NANO_TURRET, projectOf(world))
		assert.are.same({ 77 }, world.near)
		world = newWorld({ metal = 12.1, energy = 900 })
		function world.ai.NanoFactory() end
		assert.are.equal(-GUARD, projectOf(world))
	end)
end)

describe("SimpleAI's first gun turret of the base", function()
	local POST = { x = 1500, z = 1200 }

	-- A team with four extractors and no army, which could take a metal spot. The factory stands at 1100, 1000.
	local function firstGunWorld(setup)
		local world = newWorld(table.merge({ spots = 1, energy = 120 }, setup or {}))
		world.firstGunPost = POST
		addUnits(world, MEX, (setup or {}).mexes or 1)
		return world
	end

	it("is the cheapest one, before all needs, at its post, and counts for the others", function()
		for _, builderDefID in ipairs({ CONSTRUCTOR, COMMANDER }) do
			local world = firstGunWorld({ builders = { builderDefID }, energy = 60 })
			assert.are.equal(TURRET, projectOf(world))
			assert.are.same({ TURRET, POST }, { world.firstGunDefID, world.at })
			assert.are.same({ "turret", 1 }, { assert(world.ai.plans[BUILDER_ID]).need, world.team.plannedGuns })
		end
	end)

	for name, case in pairs({
		["before the fourth extractor"] = { mexes = 0 },
		["without the dial"] = { dials = { firstGun = math.huge } },
		["by an advanced constructor"] = { builders = { ADVANCED_CONSTRUCTOR }, isAdvanced = true },
		["while the team saves for a T2 factory"] = { isSaving = true },
		["by a builder 1500 from the factory"] = { x = 2610 },
		["for a while after no place was found"] = { leftOut = true },
		["with little energy in stock"] = { stock = 149, isShort = true },
	}) do
		it("is not built " .. name, function()
			local world = firstGunWorld(case)
			world.game.units[BUILDER_ID].x = case.x or 1000
			world.ai.leftOutNeeds[BUILDER_ID] = case.leftOut and { turret = 900 } or nil
			function world.ai.SavesForAdvanced()
				return case.isSaving or false
			end
			world.team.planned.energy = case.isShort and 20 or 0
			assert.are_not.equal(TURRET, projectOf(world))
			assert.is_nil(world.firstGunDefID)
		end)
	end

	it("is no longer asked for when the base has one", function()
		local world = firstGunWorld()
		world.firstGunPost = nil
		assert.are.equal(MEX, projectOf(world))
		assert.are.equal(TURRET, world.firstGunDefID)
	end)
end)

describe("SimpleAI's gun turrets before extractors far from the base", function()
	local POST = { x = 3000, z = 2800 }

	local function outpostWorld(setup)
		setup = table.merge({ dials = { outposts = 0.5 } }, setup or {})
		local world = newWorld(setup)
		world.outpost = setup.post ~= false and POST or nil
		return world
	end

	it("come after the free metal spots, at the post for one", function()
		assert.are.equal(MEX, projectOf(outpostWorld({ spots = 1 })))
		local world = outpostWorld({ stock = 860 }) -- and before a converter
		assert.are.equal(TURRET, projectOf(world))
		assert.are.same({ POST, "outpost" }, { world.at, assert(world.ai.plans[BUILDER_ID]).need })
		assert.are.same({ { TURRET } }, world.outpostsFor)
		assert.are.equal(1, world.team.planned.outpost)
	end)

	for name, case in pairs({
		["without the dial"] = { dials = { outposts = 0 }, isNotAsked = true },
		["when no extractor wants one"] = { post = false },
		["by a commander"] = { builders = { COMMANDER }, isNotAsked = true },
		["by an advanced constructor"] = { builders = { ADVANCED_CONSTRUCTOR }, isAdvanced = true, isNotAsked = true },
		["while another builder is on the way to one"] = { planned = 1, isNotAsked = true },
		["with little energy in stock"] = { stock = 149, isNotAsked = true },
	}) do
		it("are not built " .. name, function()
			local world = outpostWorld(case)
			world.team.planned.outpost = case.planned or 0
			world.team.planned.energy = case.stock and 20 or 0
			assert.are.equal(-GUARD, projectOf(world))
			assert.are.equal(case.isNotAsked and 0 or 1, #world.outpostsFor)
		end)
	end

	it("are the cheapest of a range of 300 at least", function()
		local world = outpostWorld({ metal = 7, energy = 900 }) -- at 5 the other one is too dear
		world.ai.groundRange[TURRET] = 299
		assert.are.equal(HEAVY_TURRET, projectOf(world))
	end)

	-- A team that wants turrets of 102 metal by its army.
	it("do not count for the turrets that the team wants otherwise, until they are gone", function()
		for _, isInReach in ipairs({ true, false }) do
			local world = outpostWorld({ spots = 0, team = { armyMetalBuilt = 408, turretMetal = 50 } })
			world.isInReach, world.game.units[FACTORY_ID].queue = isInReach, 5
			assert.are.equal(TURRET, projectOf(world))
			assert.is_true(not isInReach or world.ai.plans[BUILDER_ID] == nil)
			local gunID = isInReach and 500 or addUnits(world, TURRET, 1, BUILDER_ID)
			world.isInReach, world.outpost = false, nil
			assert.are.same({ 1, 100, 150 }, { world.team.outposts, world.team.outpostMetal, world.team.turretMetal })
			assert.are.equal(TURRET, projectOf(world))
			assert.are.equal("turret", assert(world.ai.plans[BUILDER_ID]).need)
			addUnits(world, TURRET, 1, BUILDER_ID)
			assert.are.equal(-GUARD, projectOf(world))
			world.game.remove(gunID, 1)
			assert.are.same({ 0, 0, 150 }, { world.team.outposts, world.team.outpostMetal, world.team.turretMetal })
			assert.are.equal(-GUARD, projectOf(world))
		end
	end)

	it("do not count for the four that a commander may build", function()
		local team = { armyMetalBuilt = 9000, guns = 4, outposts = 1 }
		assert.are.equal(TURRET, projectOf(newWorld({ builders = { COMMANDER }, team = team })))
		team = { armyMetalBuilt = 9000, guns = 3, plannedGuns = 1 }
		local world = newWorld({ builders = { COMMANDER }, team = team })
		world.team.planned.outpost = 1
		assert.are.equal(TURRET, projectOf(world))
	end)

	-- The factory stands at 1100, 1000. The builder is sent to an extractor at this place, and that is built.
	---@return SimpleAINeedsWorld
	local function builtWorld(x, setup)
		local world = outpostWorld(table.merge({ post = false, spots = 1 }, setup or {}))
		world.spotAt = { x = x, z = 1000 }
		assert.are.equal(MEX, projectOf(world))
		world.game.add(300, { defID = MEX, team = 0, x = x, z = 1000, isBeingBuilt = true }, BUILDER_ID)
		world.outpost, world.outpostsFor, world.spots, world.spotAt = POST, {}, 1, { x = 1500, z = 1000 }
		world.team.planned.outpost = 1 -- another builder is on the way to one, so that the need is not open
		return world
	end

	it("are the next job of the builder of such an extractor", function()
		local world = builtWorld(2101)
		local jobs = world.ai.storedJobs[BUILDER_ID] ---@type any
		assert.is_near(5400, jobs.followUp.ends - world.game.frame, 30)
		assert.are.equal(TURRET, projectOf(world))
		assert.are.same({ { TURRET, { x = 2101, z = 1000 } } }, world.outpostsFor)
		assert.are.same({ POST, "outpost" }, { world.at, assert(world.ai.plans[BUILDER_ID]).need })
		assert.are.same({}, world.ai.storedJobs)
		assert.are.equal(MEX, projectOf(world))
	end)

	it("go on with the search for their place at the next visit", function()
		local world = builtWorld(2101)
		world.isSearching = true
		assert.is_nil(projectOf(world))
		world.isSearching = false
		assert.are.equal(TURRET, projectOf(world))
		assert.are.same({}, world.ai.storedJobs)
	end)

	it("are not that of a commander or of an advanced constructor", function()
		for _, builderDefID in ipairs({ COMMANDER, ADVANCED_CONSTRUCTOR }) do
			local isAdvanced = builderDefID == ADVANCED_CONSTRUCTOR
			local setup = { builders = { builderDefID }, isAdvanced = isAdvanced, post = false, spots = 1 }
			local world = outpostWorld(setup)
			world.spotAt = { x = 2101, z = 1000 }
			assert.is_true(table.contains({ MEX, ADVANCED_MEX }, projectOf(world)))
			assert.are.same({}, world.ai.storedJobs)
		end
	end)

	it("are not that near the base", function()
		local world = builtWorld(2100)
		assert.are.same({}, world.ai.storedJobs)
		assert.are.equal(MEX, projectOf(world))
	end)

	for name, change in pairs({
		["when the extractor was not built"] = function(world)
			world.game.remove(300, 1)
		end,
		["with little energy in stock"] = function(world)
			world.game.resources[0].energy.stock, world.team.planned.energy = 149, 20
		end,
		["too late"] = function(world)
			world.ai.storedJobs[BUILDER_ID].followUp.ends = 1
		end,
		["when the extractor wants none"] = function(world)
			world.outpost = nil
		end,
		["when the builder found no place for one lately"] = function(world)
			world.ai.leftOutNeeds[BUILDER_ID] = { outpost = 9999 }
		end,
		["while the team saves for a T2 factory"] = function(world)
			function world.ai.SavesForAdvanced()
				return true
			end
		end,
	}) do
		it("are not that " .. name, function()
			local world = builtWorld(2101)
			assert.is_not_nil(world.ai.storedJobs[BUILDER_ID])
			change(world)
			runTurns(world, 4) -- until the next reading of the resources
			assert.are.equal(MEX, projectOf(world))
			assert.are.same({}, world.ai.storedJobs)
		end)
	end

	it("are not kept for a better extractor in the place of another one, nor without the dial", function()
		local world = outpostWorld({ post = false, spots = 1 })
		world.upgrades = { x = 3000, y = 50, z = 1000 }
		assert.are.equal(MEX, projectOf(world))
		assert.are.same({}, world.ai.storedJobs)
		world = outpostWorld({ post = false, spots = 1, dials = { outposts = 0 } })
		assert.are.equal(MEX, projectOf(world))
		assert.are.same({}, world.ai.storedJobs)
	end)
end)

describe("SimpleAI's builders that fled from their work", function()
	-- The team wants more energy. The builder was on the way to a solar collector at 2000, 2000.
	---@param setup table?
	---@param job table<string, any>? fields of the stored job
	local function fledWorld(setup, job)
		local world = newWorld(table.merge({ energy = 65, dials = { outposts = 0 } }, setup or {}))
		local stored = { need = "energy", defID = SOLAR, x = 2000, z = 2000, facing = 1, ends = 1800 }
		local jobs = { resumed = table.merge(stored, job or {}) } ---@type any
		world.ai.storedJobs[BUILDER_ID] = jobs
		return world
	end

	---@return number? x of the next building of the builder, 1500 is that of a search
	local function nextPlace(world)
		return projectOf(world) and lastOrder(world, BUILDER_ID).params[1]
	end

	it("go on with it", function()
		local world = fledWorld()
		assert.are.equal(SOLAR, projectOf(world))
		assert.are.same({ 2000, 50, 2000, 1 }, lastOrder(world, BUILDER_ID).params)
		local plan = assert(world.ai.plans[BUILDER_ID])
		assert.are.same({ "energy", 20, 2000, 2000, 1 }, { plan.need, plan.amount, plan.x, plan.z, plan.facing })
	end)

	it("do so once, with a mark at the job until they begin another one", function()
		local world = fledWorld()
		assert.are.equal(2000, nextPlace(world))
		assert.is_true(assert(assert(world.ai.storedJobs[BUILDER_ID]).resumed).isRetry)
		assert.are.equal(1500, nextPlace(world))
		assert.are.same({}, world.ai.storedJobs)
	end)

	it("wait until the place is open again, and do other things until then", function()
		local world = fledWorld()
		world.isUnsafe = true
		assert.are.equal(1500, nextPlace(world))
		world.isUnsafe = false
		assert.are.equal(2000, nextPlace(world))
		world = fledWorld(nil, { ends = 100 })
		world.isUnsafe = true
		runTurns(world, 8)
		world.isUnsafe = false
		assert.are.equal(1500, nextPlace(world))
		assert.are.same({}, world.ai.storedJobs)
	end)

	for name, change in pairs({
		["when they went back once already"] = function(_, job)
			job.isRetry = true
		end,
		["when builders like them cannot get there"] = function(world)
			world.closed.reach = true
		end,
		["when there is no room"] = function(world)
			world.closed[SOLAR] = true
		end,
		["when another builder is on the way there"] = function(world)
			world.ai.SetPlan(99, 0, "radar", 1, RADAR, nil, 2010, 2000, 0)
		end,
		["when the building does not fit any more"] = function(world)
			function world.ai.Fits()
				return false
			end
		end,
		["when they found no place for that need lately"] = function(world)
			world.ai.leftOutNeeds[BUILDER_ID] = { energy = 9999 }
		end,
	}) do
		it("do not go back " .. name, function()
			local world = fledWorld({ spots = 1 })
			change(world, assert(assert(world.ai.storedJobs[BUILDER_ID]).resumed))
			assert.are_not.equal(2000, nextPlace(world))
			assert.are.same({}, world.ai.storedJobs)
		end)
	end

	it("do not go back when the team does not need it any more, or has no factory", function()
		for _, setup in ipairs({ { energy = 200 }, { base = { MEX, MEX, MEX } } }) do
			local world = fledWorld(setup, { need = setup.base and "nano" or nil })
			assert.are_not.equal(2000, nextPlace(world))
			assert.are.same({}, world.ai.storedJobs)
		end
	end)

	it("go back to a radar, but not while the team saves for a T2 factory", function()
		for _, saves in ipairs({ false, true }) do
			local world = fledWorld({ base = { FACTORY, MEX, MEX, MEX } }, { need = "radar", defID = RADAR })
			function world.ai.SavesForAdvanced()
				return saves
			end
			assert.are.equal(not saves, nextPlace(world) == 2000)
		end
	end)

	it("ask for the way of their own side only, as that of others is unknown", function()
		local world = fledWorld()
		local plan = { teamID = 1, need = "radar", defID = RADAR, x = 2010, z = 2000 } ---@type any
		world.ai.plans[99] = plan
		assert.are.equal(2000, nextPlace(world))
	end)

	it("go back to a gun turret before an extractor with its post", function()
		local job = { need = "outpost", defID = TURRET, post = { kind = "outpost", x = 2000, z = 1900 } }
		local world = fledWorld({ energy = 200, dials = { outposts = 0.5 } }, job)
		assert.are.equal(TURRET, projectOf(world))
		assert.are.same(job.post, assert(world.ai.plans[BUILDER_ID]).post)
	end)

	it("take the metal spot again, and build the gun turret before it next", function()
		local job = { need = "extractor", defID = MEX, x = 2400, z = 1000, facing = 0 }
		job.spot = { x = 2400, y = 50, z = 1000 }
		local world = fledWorld({ energy = 200, dials = { outposts = 0.5 } }, job)
		local spot = assert(assert(world.ai.storedJobs[BUILDER_ID]).resumed).spot --[[@as table]]
		assert.are.equal(MEX, projectOf(world))
		assert.are.equal(BUILDER_ID, world.ai.claims[0][spot])
		assert.are.equal(1, world.team.planned.extractor)
		world.game.add(300, { defID = MEX, team = 0, x = 2400, z = 1000 }, BUILDER_ID)
		world.outpost = { x = 2400, z = 800 }
		assert.are.equal(TURRET, projectOf(world))
		-- An extractor of the team in that place is replaced, which adds none.
		world = fledWorld({ energy = 200 }, job)
		world.game.add(300, { defID = MEX, team = 0, x = 2400, z = 1000 })
		assert.are.equal(MEX, projectOf(world))
		assert.are.equal(0, world.team.planned.extractor)
	end)
end)

describe("SimpleAI's metal storage", function()
	-- With little energy, so that its metal does not count as too much. The turns end at the visit in frame 585.
	local function fullWorld(metalStock)
		local world = newWorld({ isAdvanced = true, metal = 6, energy = 900, stock = 400, team = { nanoTurrets = 99 } })
		world.game.resources[0].metal.stock = metalStock
		world.game.units[BUILDER_ID].commands = 1
		runTurns(world, 39)
		assert.are.equal(-GUARD, projectOf(world))
		return world
	end

	it("is for a storage that is more than 80% full for 600 frames", function()
		assert.are.equal(METAL_STORAGE, projectOf(fullWorld(850)))
		assert.are.equal(-GUARD, projectOf(fullWorld(800)))
	end)

	it("counts them anew after it was less full in between", function()
		local world = fullWorld(850)
		world.game.resources[0].metal.stock = 750
		runTurns(world, 4)
		world.game.resources[0].metal.stock = 850
		runTurns(world, 4)
		assert.are.equal(-GUARD, projectOf(world))
	end)

	it("is one, also when its builder begins it before the team reads its resources again", function()
		local world = fullWorld(850)
		assert.are.equal(METAL_STORAGE, projectOf(world))
		world.game.units[addUnits(world, METAL_STORAGE, 1, BUILDER_ID)].isBeingBuilt = true
		assert.are.equal(-GUARD, projectOf(world))
	end)

	it("is one at a time and two at most, by what the storages hold together", function()
		local world = fullWorld(850)
		assert.are.equal(METAL_STORAGE, projectOf(world))
		assert.are.equal(1, world.team.planned.metalStorage)
		world.game.units[BUILDER_ID].isWorking = true
		runTurns(world, 50)
		local metal = world.game.resources[0].metal
		local first = world.game.units[addUnits(world, METAL_STORAGE, 1, BUILDER_ID)]
		first.isBeingBuilt = true
		assert.are.equal(-GUARD, projectOf(world)) -- it was full until now
		runTurns(world, 50)
		assert.are.equal(-GUARD, projectOf(world))
		first.isBeingBuilt, metal.storage, metal.stock = nil, 4000, 3100 -- a full one without the storage
		runTurns(world, 50)
		assert.are.equal(-GUARD, projectOf(world))
		metal.stock = 3900
		runTurns(world, 50)
		assert.are.equal(METAL_STORAGE, projectOf(world))
		addUnits(world, METAL_STORAGE, 1, BUILDER_ID)
		runTurns(world, 50)
		assert.are.equal(-GUARD, projectOf(world))
	end)
end)

describe("SimpleAI's advanced constructors", function()
	local function advancedWorld(setup)
		setup.isAdvanced, setup.builders = true, { ADVANCED_CONSTRUCTOR }
		local world = newWorld(setup)
		local options = world.ai.BuildOptions[ADVANCED_CONSTRUCTOR]
		options.generators, options.antiAirTurrets = { SOLAR }, { AA_TURRET }
		return world
	end

	it("take extractors first and energy next, whatever else is urgent and although others found no spot", function()
		local world = advancedWorld({ spots = 2, energy = 65, team = { noSpotUntil = 900, energyOutput = 65 } })
		world.ai.antiAirWanted[0] = 1
		for _, expected in ipairs({ MEX, MEX, SOLAR, AA_TURRET }) do
			assert.are.equal(expected, projectOf(world))
			addUnits(world, expected, 1, BUILDER_ID)
		end
	end)

	it("take energy first while less than 15% of it is in stock", function()
		for stock, expected in pairs({ [140] = SOLAR, [160] = MEX }) do
			-- Without a commander, whose d-gun asks for more.
			local world = advancedWorld({ spots = 1, energy = 65, stock = stock })
			world.team.commanders = 0
			assert.are.equal(expected, projectOf(world))
		end
	end)

	it("look for a spot again 900 frames after they found none", function()
		local world = advancedWorld({})
		assert.are.equal(-GUARD, projectOf(world))
		world.spots = 1
		for _ = 1, 59 do
			assert.are_not.equal(MEX, projectOf(world))
		end
		assert.are.equal(1, world.spotSearches)
		assert.are.equal(MEX, projectOf(world))
	end)
end)

-- radar_spec.lua tells where they are wanted.
describe("SimpleAI's radars", function()
	it("are one, and one more for every 4 metal per second, up to those of the level", function()
		for level, cases in pairs({
			hard = { [5] = 2, [7.9] = 2, [8.1] = 3, [100] = 8 },
			normal = { [100] = 5 },
			easy = { [100] = 2 },
		}) do
			for metal, most in pairs(cases) do
				for radars, expected in pairs({ [most - 1] = RADAR, [most] = -GUARD }) do
					local team = { radars = radars, nanoTurrets = 99 }
					local world = newWorld({ level = level, metal = metal, energy = 9000, team = team })
					world.hasGap, world.pauseRoll = true, 0
					assert.are.equal(expected, projectOf(world))
				end
			end
		end
	end)

	it("are begun by one builder at a time, by two once two things have none and there are six extractors", function()
		for _, case in ipairs({
			{ uncovered = 2, extractors = 6, onTheWay = 1, expected = RADAR },
			{ uncovered = 2, extractors = 6, onTheWay = 2, expected = -GUARD },
			{ uncovered = 1, extractors = 6, onTheWay = 1, expected = -GUARD },
			{ uncovered = 2, extractors = 5, onTheWay = 1, expected = -GUARD },
		}) do
			local team = { nanoTurrets = 9, extractors = case.extractors }
			local world = newWorld({ metal = 20, energy = 900, team = team })
			function world.ai.UncoveredCount(teamID)
				assert.are.equal(0, teamID)
				return case.uncovered
			end
			world.hasGap, world.team.planned.radar = true, case.onTheWay
			assert.are.equal(case.expected, projectOf(world))
		end
	end)

	it("come before the next metal spot, the first one after four extractors, also while metal overflows", function()
		for _, stock in ipairs({ 100, 900 }) do
			for extractors, expected in pairs({ [3] = MEX, [4] = RADAR }) do
				local setup = { spots = 9, metal = 5, energy = 900, stock = 600, team = { nanoTurrets = 9 } }
				setup.base = { FACTORY, SimpleAISupport.SECOND_FACTORY }
				local world = newWorld(setup)
				world.team.extractors, world.game.resources[0].metal.stock = extractors, stock
				world.game.units[BUILDER_ID].commands = 1
				runTurns(world, 22)
				assert.are.equal(expected, projectOf(world))
			end
		end
	end)

	it("are left out for 900 frames by a builder that has to stay near its home and finds no room there", function()
		local world = newWorld({ builders = { COMMANDER }, modOptions = { deathmode = "own_com" } })
		world.hasGap, world.fitsNowhere[RADAR] = true, true
		assert.is_nil(projectOf(world))
		assert.are.equal(-GUARD, projectOf(world))
		assert.are.equal(900, assert(world.ai.leftOutNeeds[BUILDER_ID]).radar)
	end)

	it("are of tech level 2 above 40 metal per second only, or when no other builder is there", function()
		for _, case in ipairs({
			{ 39.9, CONSTRUCTOR, -GUARD },
			{ 40.1, CONSTRUCTOR, ADVANCED_RADAR },
			{ 39.9, COMMANDER, -GUARD },
			{ 39.9, ADVANCED_CONSTRUCTOR, ADVANCED_RADAR },
		}) do
			local builders = { ADVANCED_CONSTRUCTOR, case[2] }
			local team = { nanoTurrets = 9 }
			local world =
				newWorld({ isAdvanced = true, builders = builders, metal = case[1], energy = 9000, team = team })
			world.ai.BuildOptions[ADVANCED_CONSTRUCTOR].radars = { ADVANCED_RADAR }
			world.hasGap, world.game.units[2].commands = true, 1
			assert.are.equal(case[3], projectOf(world))
		end
	end)
end)

describe("SimpleAI's builders for repair", function()
	local FOUR = { CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR }

	-- The other parts of the AI find something to repair for whom the setup allows it.
	---@return SimpleAINeedsWorld
	local function repairWorld(setup)
		setup.team = table.merge({ armyMetal = 1500 }, setup.team or {})
		setup.dials = table.merge({ menders = 2 }, setup.dials or {})
		local world = newWorld(setup)
		local function goTo(unitID)
			world.ai.GiveOrderAt(unitID, REPAIR, 5000, 50, 5000, 300, 0)
			world.ai.areaWorkEnds[unitID] = world.ai.slotFrame + 900
			return true
		end
		function world.ai.SendRepairer(unitID)
			return setup.hasRepairs ~= false and goTo(unitID)
		end
		function world.ai.HelpWithGun(unitID)
			return setup.hasGun == true and goTo(unitID)
		end
		return world
	end

	for name, case in pairs({
		["two for that dial"] = { menders = 2 },
		["one for a lower dial"] = { menders = 1, dials = { menders = 1 } },
		["none for a dial of 0"] = { menders = 0, dials = { menders = 0 } },
		["none with three constructors"] = { menders = 0, builders = { CONSTRUCTOR, CONSTRUCTOR, CONSTRUCTOR } },
		["none for an army of less than 1500 metal"] = { menders = 0, team = { armyMetal = 1499 } },
		["none while a factory of the team makes resurrection bots"] = { menders = 0, isAdvanced = true },
		["none by a commander"] = { menders = 0, builders = { COMMANDER }, team = { constructors = 4 } },
		["none by an advanced constructor"] = {
			menders = 0,
			builders = { ADVANCED_CONSTRUCTOR },
			team = { constructors = 4 },
			isAdvanced = true,
			base = { SimpleAISupport.SECOND_FACTORY, MEX, MEX, MEX, RADAR },
		},
	}) do
		it("are " .. name, function()
			case.builders = case.builders or FOUR
			local world = repairWorld(case)
			runTurns(world, 1)
			local menders = 0
			for _, plan in pairs(world.ai.plans) do
				menders = menders + (plan.need == "mend" and 1 or 0)
			end
			assert.are.same({ case.menders, case.menders }, { menders, world.team.planned.mend })
		end)
	end

	it("come after turrets for construction and before a metal spot", function()
		local world = repairWorld({ builders = FOUR, metal = 12.1, energy = 900, spots = 9 })
		for unitID = 2, 4 do
			world.game.units[unitID].commands = 1
		end
		assert.are.equal(NANO_TURRET, projectOf(world))
		addUnits(world, NANO_TURRET, 1, BUILDER_ID)
		assert.are.equal(-REPAIR, projectOf(world))
	end)

	it("help with a gun turret in front before all else without a need, but not as a commander", function()
		for builderDefID, expected in pairs({ [CONSTRUCTOR] = -REPAIR, [COMMANDER] = -GUARD }) do
			local setup = { builders = { builderDefID }, hasGun = true, hasRepairs = false }
			setup.team = { pastAlarm = { x = 1700, z = 1800, strength = 100, answerAt = 0, last = 0 } }
			local world = repairWorld(setup)
			assert.are.equal(expected, projectOf(world))
			assert.is_not_nil(world.team.pastAlarm)
		end
	end)

	it("are a commander instead of its guard of the factory when a place is open to it", function()
		for hasRepairs, expected in pairs({ [true] = -REPAIR, [false] = -GUARD }) do
			local world = repairWorld({ builders = { COMMANDER }, hasRepairs = hasRepairs })
			assert.are.equal(expected, projectOf(world))
		end
	end)
end)

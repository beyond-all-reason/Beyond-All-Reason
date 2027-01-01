-- luarules/simpleai/context.lua: what it declares, and when the gadget loads the files that share it

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local ALL_FILES = {
	"context.lua",
	"levels.lua",
	"defs.lua",
	"type_report.lua",
	"orders.lua",
	"sight.lua",
	"targets.lua",
	"failures.lua",
	"army.lua",
	"waves.lua",
	"repair.lua",
	"commander.lua",
	"builders.lua",
	"spots.lua",
	"blocks.lua",
	"places.lua",
	"front.lua",
	"wrecks.lua",
	"techer.lua",
	"cooperation.lua",
	"economy.lua",
	"adoption.lua",
}

local function read(path)
	local file = assert(io.open(path, "r"), path)
	local source = file:read("*a")
	file:close()
	return source
end

describe("SimpleAI's shared table", function()
	it("rejects names that context.lua does not declare", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		assert.has_error(function()
			return ai.slotTeam
		end, "luarules/simpleai/context.lua does not declare ai.slotTeam")
		assert.has_error(function()
			ai.slotTeam = 0
		end, "luarules/simpleai/context.lua does not declare ai.slotTeam")
	end)

	it("takes declared names that have no value yet", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		assert.is_nil(ai.slotTeamID)
		ai.slotTeamID = 0
		assert.are.equal(0, ai.slotTeamID)
	end)

	it("rejects reading a function that no file has defined yet", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		ai.SimpleBuildOrder = nil
		assert.has_error(function()
			return ai.SimpleBuildOrder
		end, "ai.SimpleBuildOrder is read before the file that defines it has loaded")
	end)

	it("declares every name that a file of SimpleAI uses", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		local paths = { SimpleAISupport.GADGET }
		for _, file in ipairs(ALL_FILES) do
			paths[#paths + 1] = SimpleAISupport.FOLDER .. file
		end
		for _, path in ipairs(paths) do
			local uses = 0
			for name in read(path):gsub("%-%-[^\n]*", ""):gmatch("%f[%w_]ai%.([%w_]+)") do
				uses = uses + 1
				assert.has_no_error(function()
					return ai[name]
				end)
			end
			assert.is_true(uses > 0, path)
		end
	end)

	it("has every declared function once all files are loaded", function()
		local ai = SimpleAISupport.load({ teams = { [0] = "SimpleAI" } }).ai
		for name in read(SimpleAISupport.FOLDER .. "context.lua"):gmatch("%-%-%-@field ([%w_]+) fun%(") do
			assert.is_function(ai[name], name)
		end
	end)
end)

describe("SimpleAI's plans", function()
	local BUILDER, SECOND_BUILDER = 1, 2
	local SOLAR, MEX = SimpleAISupport.SOLAR, SimpleAISupport.MEX
	local SPOT = { x = 1200, y = 50, z = 1000 }
	local game, ai, team ---@type SimpleAISpecGame, SimpleAIContext, SimpleAITeam

	-- Team 0 has two constructors with work.
	before_each(function()
		local units = {}
		for unitID = BUILDER, SECOND_BUILDER do
			units[unitID] = { defID = SimpleAISupport.CONSTRUCTOR, team = 0, x = 1000, z = 1000, commands = 1 }
		end
		game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			metalSpots = {}, -- so that an idle builder does not claim it again
			units = units,
		})
		game.gadget:Initialize()
		ai = assert(game.ai)
		team = ai.teams[0]
	end)

	it("count until the construction starts, from where the unit counts itself", function()
		ai.SetPlan(BUILDER, 0, "energy", 20, SOLAR)
		ai.SetPlan(SECOND_BUILDER, 0, "energy", 20, SOLAR)
		assert.are.equal(40, team.planned.energy)
		game.add(9, { defID = SOLAR, team = 0, x = 1100, z = 1000 }, BUILDER)
		assert.are.equal(20, team.planned.energy)
		assert.are.equal(20, team.energyOutput)
		ai.DropPlan(BUILDER)
		assert.are.equal(20, team.planned.energy)
	end)

	it("count turrets by their metal and by number", function()
		ai.SetPlan(BUILDER, 0, "turret", 400, SimpleAISupport.HEAVY_TURRET)
		ai.SetPlan(SECOND_BUILDER, 0, "turret", 100, SimpleAISupport.TURRET)
		assert.are.same({ 500, 2 }, { team.planned.turret, team.plannedGuns })
		ai.SetPlan(BUILDER, 0, "energy", 20, SOLAR)
		game.add(9, { defID = SimpleAISupport.TURRET, team = 0, x = 1100, z = 1000 }, SECOND_BUILDER)
		assert.are.same({ 0, 0, 1 }, { team.planned.turret, team.plannedGuns, team.guns })
	end)

	it("end the guard of their builder when it is idle or gone, not when it begins to build", function()
		local dropped = {}
		function ai.DropEscort(unitID)
			dropped[#dropped + 1] = unitID
		end
		ai.SetPlan(BUILDER, 0, "energy", 20, SOLAR)
		game.add(9, { defID = SOLAR, team = 0, x = 1100, z = 1000 }, BUILDER)
		assert.are.same({}, dropped)
		game.units[BUILDER].commands = 0
		game.run(0, 14)
		assert.are.same({ BUILDER }, dropped)
		game.remove(SECOND_BUILDER)
		assert.are.same({ BUILDER, SECOND_BUILDER }, dropped)
	end)

	it("leave out their metal spot for the builder only when they came to nothing", function()
		ai.SetPlan(BUILDER, 0, "extractor", 1, MEX, SPOT)
		ai.StartPlan(BUILDER, MEX)
		assert.are.same({}, ai.claims[0])
		ai.SetPlan(BUILDER, 0, "extractor", 1, MEX, SPOT)
		ai.DropPlan(BUILDER)
		assert.is_nil(assert(ai.unreachableSpots[BUILDER])[SPOT])
		ai.SetPlan(BUILDER, 0, "extractor", 1, MEX, SPOT)
		ai.DropPlan(BUILDER, true)
		assert.is_true(assert(ai.unreachableSpots[BUILDER])[SPOT])
		assert.is_nil(ai.unreachableSpots[SECOND_BUILDER])
	end)

	it("for a gun or a radar leave that out for the builder for 900 frames, only when they came to nothing", function()
		ai.slotFrame = 30
		for _, need in ipairs({ "turret", "radar", "energy" }) do
			ai.SetPlan(BUILDER, 0, need, 100, SimpleAISupport.TURRET)
			ai.DropPlan(BUILDER, need == "energy")
			assert.are.same({}, ai.leftOutNeeds)
		end
		ai.leftOutNeeds[BUILDER] = { nano = 50 }
		for _, need in ipairs({ "turret", "radar" }) do
			ai.SetPlan(BUILDER, 0, need, 100, SimpleAISupport.TURRET)
			ai.DropPlan(BUILDER, true)
		end
		assert.are.same({ [BUILDER] = { nano = 50, turret = 930, radar = 930 } }, ai.leftOutNeeds)
	end)

	it("close the post that they were for only when they came to nothing", function()
		local closed, post = nil, { x = 1200, z = 1000 }
		function ai.ClosePost(at)
			closed = at
		end
		for _, isInVain in ipairs({ false, true }) do
			ai.SetPlan(BUILDER, 0, "turret", 100, SimpleAISupport.TURRET)
			assert(ai.plans[BUILDER]).post = post
			ai.DropPlan(BUILDER, isInVain)
			assert.are.equal(isInVain and post or nil, closed)
		end
	end)

	it("keep no rest that hides a shortage, whatever the generators give", function()
		for _, output in ipairs({ 8.3, 20, 8.3, 20, 8.3 }) do
			ai.SetPlan(BUILDER, 0, "energy", output, SOLAR)
			ai.SetPlan(SECOND_BUILDER, 0, "energy", 8.8, SOLAR)
		end
		ai.DropPlan(BUILDER)
		ai.DropPlan(SECOND_BUILDER)
		assert.near(0, team.planned.energy, 0.01)
	end)

	it("go on when their builder starts something else", function()
		ai.SetPlan(BUILDER, 0, "energy", 20, SOLAR)
		game.add(9, { defID = SimpleAISupport.WALL, team = 0, x = 1100, z = 1000 }, BUILDER)
		assert.are.equal(20, team.planned.energy)
	end)

	it("know the place and the facing that the order has", function()
		game.units[BUILDER].commands = 0
		game.add(8, { defID = SOLAR, team = 0, x = 1300, z = 1000 })
		game.run(0, 14)
		local plan = assert(ai.plans[BUILDER])
		local order = game.orders[#game.orders] ---@type any
		assert.are.equal(-plan.defID, order.cmdID)
		assert.are.same({ order.params[1], order.params[3], order.params[4] }, { plan.x, plan.z, plan.facing })
	end)

	it("know the place of an extractor", function()
		game.env.GG.resource_spot_finder.metalSpotsList[1] = SPOT
		game.units[BUILDER].commands = 0
		game.run(0, 14)
		local plan = assert(ai.plans[BUILDER])
		assert.are.same({ MEX, SPOT.x, SPOT.z, 0 }, { plan.defID, plan.x, plan.z, plan.facing })
	end)

	it("give up a field of wrecks as soon as they end, and only then", function()
		local released = {} ---@type integer[]
		ai.ReleaseField = function(unitID)
			released[#released + 1] = unitID
		end
		ai.SetPlan(BUILDER, 0, "wreck", 1)
		assert.are.equal(1, team.planned.wreck)
		ai.SetPlan(SECOND_BUILDER, 0, "energy", 20, SOLAR)
		ai.DropPlan(SECOND_BUILDER)
		assert.are.same({}, released)
		ai.DropPlan(BUILDER)
		assert.are.same({ BUILDER }, released)
		assert.are.equal(0, team.planned.wreck)
	end)

	it("replace the one before of the same builder", function()
		ai.SetPlan(BUILDER, 0, "extractor", 1, MEX, SPOT)
		ai.SetPlan(BUILDER, 0, "energy", 20, SOLAR)
		assert.are.equal(0, team.planned.extractor)
		assert.are.equal(20, team.planned.energy)
		assert.are.same({}, ai.claims[0])
	end)

	for name, stop in pairs({
		["becomes idle"] = function()
			game.units[BUILDER].commands = 0
			game.run(0, 14)
		end,
		["is lost"] = function()
			game.remove(BUILDER, 1)
		end,
	}) do
		it("end, with the claim on their metal spot, when the builder " .. name, function()
			ai.SetPlan(BUILDER, 0, "turret", 100, SimpleAISupport.TURRET, SPOT)
			assert.are.equal(BUILDER, ai.claims[0][SPOT])
			stop()
			assert.are.equal(0, team.planned.turret)
			assert.is_nil(ai.claims[0][SPOT])
		end)
	end
end)

describe("SimpleAI's counts", function()
	it("tell the energy, turrets, construction turrets, radars and all army metal of a team", function()
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			windMax = 16,
		})
		game.gadget:Initialize()
		local team = game.ai.teams[0]
		for unitID, name in ipairs({ "WIND", "TURRET", "AA_TURRET", "NANO_TURRET", "RADAR", "TANK" }) do
			game.add(unitID, { defID = SimpleAISupport[name], team = 0, x = 1000, z = 1000 })
		end
		assert.are.same(
			{ 8, 100, 1, 1, 200 },
			{ team.energyOutput, team.turretMetal, team.nanoTurrets, team.radars, team.armyMetalBuilt }
		)
		for unitID = 1, 6 do
			game.remove(unitID)
		end
		assert.are.same(
			{ 0, 0, 0, 0, 200 },
			{ team.energyOutput, team.turretMetal, team.nanoTurrets, team.radars, team.armyMetalBuilt }
		)
	end)

	it("tell turrets by number, steady energy, metal storages and advanced constructors", function()
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
			windMax = 16,
		})
		game.gadget:Initialize()
		local team = game.ai.teams[0]
		local names = { "TURRET", "HEAVY_TURRET", "AA_TURRET", "WIND", "SOLAR", "METAL_STORAGE", "CONSTRUCTOR" }
		names[#names + 1] = "ADVANCED_CONSTRUCTOR"
		for unitID, name in ipairs(names) do
			game.add(unitID, { defID = SimpleAISupport[name], team = 0, x = 1000, z = 1000 })
		end
		assert.are.same({ 2, 20, 28 }, { team.guns, team.steadyOutput, team.energyOutput })
		assert.are.same({ 1, 1, 2 }, { team.metalStorages, team.advancedConstructors, team.constructors })
		for unitID = 1, #names do
			game.remove(unitID)
		end
		assert.are.same({ 0, 0, 0 }, { team.guns, team.steadyOutput, team.energyOutput })
		assert.are.same({ 0, 0, 0 }, { team.metalStorages, team.advancedConstructors, team.constructors })
	end)

	it("tell mobile radars apart from other radars and from the army", function()
		local game = SimpleAISupport.load({ teams = { [0] = "SimpleAI" }, unitDefs = SimpleAISupport.SQUAD_DEFS })
		game.gadget:Initialize()
		local team = game.ai.teams[0]
		for unitID, name in ipairs({ "RADAR_CAR", "JAMMER_CAR", "RADAR" }) do
			game.add(unitID, { defID = SimpleAISupport[name], team = 0, x = 1000, z = 1000 })
		end
		assert.are.same({ 1, 1, 0 }, { team.mobileRadars, team.radars, team.armyMetal })
		game.remove(1)
		assert.are.equal(0, team.mobileRadars)
	end)

	it("tell the energy that the extractors need", function()
		local MEX, defs = 50, table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
		defs[MEX] = SimpleAISupport.unitDef("mex", { isBuilding = true, extractsMetal = 0.004, energyUpkeep = 20 })
		local game = SimpleAISupport.load({ teams = { [0] = "SimpleAI" }, unitDefs = defs })
		game.gadget:Initialize()
		local team = game.ai.teams[0]
		game.add(1, { defID = MEX, team = 0, x = 1000, z = 1000 })
		assert.are.same({ 1, 20 }, { team.extractors, team.extractorEnergy })
		game.remove(1)
		assert.are.same({ 0, 0 }, { team.extractors, team.extractorEnergy })
	end)

	it("tell the energy storages, of real and of adopted teams", function()
		local STORAGE, SOLAR = SimpleAISupport.ENERGY_STORAGE, SimpleAISupport.SOLAR
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = false },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = { [1] = { defID = STORAGE, team = 1, x = 1000, z = 1000, isBeingBuilt = true } },
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		ai.AdoptTeam(1)
		assert.are.equal(0, ai.teams[1].energyStorages)
		ai.CountUnits()
		assert.are.equal(1, ai.teams[1].energyStorages)
		game.add(2, { defID = STORAGE, team = 1, x = 2000, z = 1000 })
		game.add(3, { defID = SOLAR, team = 1, x = 3000, z = 1000 })
		assert.are.equal(2, ai.teams[1].energyStorages)
		game.remove(1)
		assert.are.equal(1, ai.teams[1].energyStorages)
		assert.are.equal(0, ai.teams[0].energyStorages)
	end)
end)

describe("SimpleAI's fields of wrecks", function()
	local CONSTRUCTOR = SimpleAISupport.CONSTRUCTOR

	---@param setup table
	---@return SimpleAISpecGame
	---@return SimpleAIContext
	local function newGame(setup)
		setup.unitDefs = SimpleAISupport.BUILDER_DEFS
		setup.units = { [1] = { defID = CONSTRUCTOR, team = 0, x = 1000, z = 1000 } }
		setup.features = { [1] = { defID = SimpleAISupport.WRECK, x = 1200, z = 1000 } }
		local game = SimpleAISupport.load(setup)
		game.gadget:Initialize()
		local ai = assert(game.ai)
		return game, ai
	end

	it("take a step in each frame in which no turn starts, only while constructors or bots go for them", function()
		for _, case in ipairs({ { 0, 0, 0 }, { 1, 0, 28 }, { 0, 3000, 28 } }) do
			local harvest, botRange, expected = unpack(case)
			local dials = { harvest = harvest, botRange = botRange }
			local game, ai = newGame({ teams = { [0] = "SimpleAI" }, dials = dials })
			local steps = 0
			ai.StepWrecks = function()
				assert.is_true(game.frame % 15 ~= 0)
				steps = steps + 1
			end
			game.run(0, 29)
			assert.are.equal(expected, steps)
		end
	end)

	it("lose the claim of a unit that is lost or whose team is given back", function()
		local game, ai = newGame({ teams = { [0] = "SimpleAI" } })
		local released = {} ---@type integer[]
		ai.ReleaseField = function(unitID)
			released[#released + 1] = unitID
		end
		game.remove(1, 9)
		assert.are.same({ 1 }, released)

		game, ai = newGame({ teams = { [0] = false } })
		ai.AdoptTeam(0)
		released = {}
		ai.ReleaseField = function(unitID)
			released[#released + 1] = unitID
		end
		ai.ReleaseTeam(0)
		assert.are.same({ 1 }, released)
	end)

	it("are read by nobody while no team harvests", function()
		for luaAI, harvests in pairs({ SimpleAIEasy = false, SimpleDefenderAI = false, SimpleAIHard = true }) do
			local game = newGame({ teams = { [0] = luaAI } })
			game.run(0, 59)
			assert.are.equal(harvests, game.featureQueries > 0, luaAI)
		end
	end)
end)

describe("SimpleAI's buildings", function()
	-- Which of the needs a building with these fields can answer.
	local function kindOf(fields)
		local BUILDING = 50
		local defs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
		fields.isBuilding = true
		defs[BUILDING] = SimpleAISupport.unitDef("building", fields)
		local ai = SimpleAISupport.load({
			teams = { [0] = "SimpleAI" },
			unitDefs = defs,
			spring = {
				GetGroundExtremes = function() -- a map with water
					return -200, 100, -200, 100
				end,
			},
		}).ai
		local kind = ai.SimpleAntiAirTurretDefs[BUILDING] and "antiAir"
			or ai.isTurret[BUILDING] and "turret"
			or ai.isRadar[BUILDING] and "radar"
		return kind or false, ai.energyOutput[BUILDING]
	end

	local WEAPONS = SimpleAISupport.WEAPONS
	local AA_SILO = { SimpleAISupport.weapon({ range = 2000, stockpile = true }, { vtol = true }) }
	for name, case in pairs({
		["a gun is a turret"] = { { weapons = WEAPONS.GUN }, "turret" },
		["a gun with a radar is a turret"] = { { weapons = WEAPONS.GUN, radarDistance = 1500 }, "turret" },
		["a gun against aircraft is none"] = {
			{ weapons = WEAPONS.AA_GUN, customParams = { unitgroup = "aa" } },
			"antiAir",
		},
		["missiles in stock against aircraft count as well"] = {
			{ weapons = AA_SILO, customParams = { unitgroup = "aa" } },
			"antiAir",
		},
		["a silo is no turret"] = { { weapons = WEAPONS.SILO }, false },
		["a silo with a little radar is no radar either"] = { { weapons = WEAPONS.SILO, radarDistance = 50 }, false },
		["what shoots down missiles is no turret"] = { { weapons = WEAPONS.INTERCEPTOR, radarDistance = 50 }, false },
		["a shield is no turret"] = { { weapons = WEAPONS.SHIELD }, false },
		["a cannon that reaches across the map is no turret"] = { { weapons = WEAPONS.LONG_CANNON }, false },
		["a silo with a gun is one"] = { { weapons = { WEAPONS.SILO[1], WEAPONS.GUN[1] } }, "turret" },
		["a radar is a radar"] = { { radarDistance = 2100 }, "radar" },
		["a storage is no radar"] = { {}, false },
	}) do
		it("are told apart by their fields: " .. name, function()
			assert.are.equal(case[2], (kindOf(case[1])))
		end)
	end

	it("are listed with their type, radars by side and gun turrets by unitID, those of an ally as well", function()
		local RADAR, TURRET, TANK = SimpleAISupport.RADAR, SimpleAISupport.TURRET, SimpleAISupport.TANK
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "", [2] = "" },
			allyTeams = { [0] = 0, [1] = 1, [2] = 0 },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = { [5] = { defID = RADAR, team = 2, x = 1000, z = 1000 } },
		})
		local ai = assert(game.ai)
		game.gadget:Initialize()
		game.add(6, { defID = RADAR, team = 0, x = 2000, z = 1000 })
		game.add(7, { defID = TURRET, team = 2, x = 3000, z = 1000, isBeingBuilt = true })
		game.add(8, { defID = RADAR, team = 1, x = 4000, z = 1000 })
		game.add(9, { defID = TURRET, team = 1, x = 5000, z = 1000 })
		game.add(10, { defID = TANK, team = 0, x = 6000, z = 1000 })
		assert.are.same({ ai.sites[5], ai.sites[6] }, ai.radarSites[0])
		assert.are.same({}, ai.radarSites[1])
		assert.are.same({ [7] = ai.sites[7] }, ai.gunSites)
		assert.are.same({ RADAR, TURRET }, { ai.sites[6].defID, ai.sites[7].defID })
	end)

	it("give energy from the tide as strong as the map has it", function()
		assert.are.equal(30, (select(2, kindOf({ tidalGenerator = 3 })))) -- a tide of 10
	end)
end)

describe("SimpleAI's armies", function()
	it("hear of every unit that dies, also of an enemy's that nobody attacked", function()
		local TANK, dead = SimpleAISupport.TANK, {}
		local game = SimpleAISupport.load({
			teams = { [0] = "SimpleAI", [1] = "" },
			unitDefs = SimpleAISupport.UNIT_DEFS,
			units = { [1] = { defID = TANK, team = 0, x = 1, z = 1 }, [2] = { defID = TANK, team = 1, x = 9, z = 9 } },
			afterFile = {
				["sight.lua"] = function(ai)
					function ai.NoticeDeath(unitID)
						dead[#dead + 1] = unitID
					end
				end,
			},
		})
		game.gadget:Initialize()
		game.remove(2)
		game.remove(1, 1)
		assert.are.same({ 2, 1 }, dead)
	end)
end)

describe("SimpleAI's files", function()
	local GAMES = {
		["a SimpleAI team"] = { teams = { [0] = "", [1] = "SimpleAI" } },
		["an AI on a player's machine"] = { teams = { [0] = "", [1] = false } },
		["single player"] = { teams = { [0] = "" }, singlePlayer = true },
	}
	for name, setup in pairs(GAMES) do
		it("load with the gadget and not at the first adoption, in a game with " .. name, function()
			local game = SimpleAISupport.load(setup)
			assert.are.same(ALL_FILES, game.files)

			game.gadget:Initialize()
			game.env.GG.SimpleAI.AdoptTeam(0)
			assert.are.same({ [0] = true }, game.env.GG.SimpleAI.isAdopted)
			assert.are.same(ALL_FILES, game.files)
		end)
	end

	it("do not load without a team that SimpleAI could play, or in the unsynced state", function()
		local humans = SimpleAISupport.load({ teams = { [0] = "", [1] = "" } })
		assert.is_false(humans.gadget:GetInfo().enabled)
		assert.are.same({}, humans.files)

		local unsynced = SimpleAISupport.load({ teams = { [0] = "", [1] = "SimpleAI" }, unsynced = true })
		assert.is_false(unsynced.returned)
		assert.are.same({}, unsynced.files)
	end)
end)

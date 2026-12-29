-- luarules/gadgets/ai_simpleai.lua and luarules/simpleai/builders.lua: what SimpleAI may do in one frame, and what it
-- remembers about the metal spots

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local SLOT_FRAMES = 15
local HUMAN_TEAM = 2
local CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX = 1, 2, 3, 4, 5
local ARMY_RANGE = 2000
local CMD_FIGHT = 16

-- With only the 45th tested position free, a search asks 95 times. With the 10 of a project itself that uses up a frame.
local LONG_SEARCH = 45

---@class SimpleAIBudgetWorld
---@field units table<integer, { defID: integer, team: integer, x: number, z: number?, commands: integer, dead: boolean? }>
---@field freeAt number the first free one of the positions that a builder tests
---@field tests integer positions tested since the last build order
---@field blocked table<number, boolean> x of the positions that are never free
---@field queries integer those that the budget counts
---@field radii number[] of the circles asked for
---@field builders integer[] those that got a build order in this frame
---@field orders { x: number, team: integer, slotTeam: integer }[] build orders
---@field projects integer
---@field armySearches integer
---@field enemy integer? the one that army units find
---@field enemyDistance number from every unit
---@field sent integer[] army units that got an order

---@class SimpleAIBudgetGame : SimpleAISpecGame
---@field ai SimpleAIContext

---@param teams table<integer, string|false>
---@param freeAt number?
---@return SimpleAIBudgetWorld world
---@return SimpleAIBudgetGame game
local function newGame(teams, freeAt)
	local world = { units = {}, freeAt = freeAt or LONG_SEARCH, tests = 0, blocked = {}, queries = 0, radii = {} }
	world.builders, world.orders, world.projects, world.armySearches = {}, {}, 0, 0
	world.sent, world.enemyDistance = {}, math.huge
	local game ---@type SimpleAIBudgetGame

	local function unitsWhere(test)
		local unitIDs = {}
		for unitID, unit in pairs(world.units) do
			if test(unit) then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		table.sort(unitIDs)
		return unitIDs
	end
	local function reader(read)
		return function(unitID)
			local unit = world.units[unitID] ---@type table?
			if unit then
				return read(unit)
			end
		end
	end

	local loaded = SimpleAISupport.load({
		teams = teams,
		afterFile = {
			["economy.lua"] = function(ai)
				local StartProject = ai.SimpleConstructionProjectSelection
				function ai.SimpleConstructionProjectSelection(...)
					world.projects = world.projects + 1
					StartProject(...)
				end
			end,
		},
		spring = {
			-- Without the buildings, which get no orders.
			GetTeamUnits = function(teamID)
				return unitsWhere(function(unit)
					return unit.team == teamID and unit.defID ~= SOLAR
				end)
			end,
			GetUnitDefID = reader(function(unit)
				return unit.defID
			end),
			GetUnitTeam = reader(function(unit)
				return unit.team
			end),
			GetUnitIsDead = reader(function(unit)
				return unit.dead or false
			end),
			GetUnitIsBeingBuilt = function()
				return false
			end,
			GetUnitPosition = reader(function(unit)
				return unit.x, 50, unit.z or 1000
			end),
			GetUnitCommandCount = reader(function(unit)
				return unit.commands
			end),
			GetUnitCurrentCommand = function() end,
			GetUnitWorkerTask = function() end,
			GetUnitIsStunned = function()
				return false
			end,
			GetUnitNearestEnemy = function(_, radius)
				world.armySearches = world.armySearches + (radius == ARMY_RANGE and 1 or 0)
				return radius >= world.enemyDistance and world.enemy or nil
			end,
			GetTeamResources = function(_, resource)
				return resource == "energy" and 0 or 500, 1000, 0, 0
			end,
			GetTeamResourceStats = function()
				return 0, 0, 0, 0, 0
			end,
			SetTeamResource = function() end,
			GetGroundHeight = function()
				return 50
			end,
			GetGroundInfo = function()
				return 0, "metal", 1
			end,
			GetGameRulesParam = function() end,
			GetUnitsInCylinder = function(x, _, radius, teamID)
				world.queries = world.queries + 1
				world.radii[#world.radii + 1] = radius
				return unitsWhere(function(unit)
					local isWanted = not teamID or (unit.team == teamID and unit.defID == SOLAR)
					return isWanted and math.abs(unit.x - x) <= radius
				end)
			end,
			GetUnitsInRectangle = function()
				world.queries = world.queries + 1
				return {}
			end,
			TestBuildOrder = function(_, x)
				world.queries, world.tests = world.queries + 1, world.tests + 1
				return not world.blocked[x] and world.tests >= world.freeAt and 2 or 0
			end,
			GiveOrderToUnit = function(unitID, cmdID, params)
				if cmdID == CMD_FIGHT then
					world.units[unitID].commands = 1
					world.sent[#world.sent + 1] = unitID
				elseif (cmdID or 0) < 0 then
					local unit = world.units[unitID]
					unit.commands = 1
					world.tests = 0
					table.insert(world.builders, unitID)
					table.insert(world.orders, { x = params[1], team = unit.team, slotTeam = game.ai.slotTeamID })
				end
			end,
		},
	})

	---@cast loaded SimpleAIBudgetGame
	game = loaded

	-- The gadget finds no unit defs here, so the kinds are entered by hand.
	local ai = game.ai
	ai.actingDefs[CONSTRUCTOR], ai.actingDefs[TANK] = true, true
	ai.SimpleConstructorDefs[CONSTRUCTOR], ai.SimpleUndefinedUnitDefs[TANK] = true, true
	ai.isBuilding[SOLAR], ai.buildDistance[CONSTRUCTOR] = { 2, 2 }, 128
	ai.SimpleExtractorDefs[MEX], ai.SimpleExtractorDefs[ADVANCED_MEX] = 0.001, 0.004
	for _, defID in ipairs({ CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX }) do
		ai.minGroundHeight[defID], ai.maxGroundHeight[defID] = -math.huge, math.huge
		ai.maxWeaponRange[defID] = 0
	end
	local options = { generators = { SOLAR } }
	for _, kind in ipairs({
		"extractors",
		"converters",
		"turrets",
		"antiAirTurrets",
		"nanoTurrets",
		"radars",
		"factories",
	}) do
		options[kind] = {}
	end
	ai.BuildOptions[CONSTRUCTOR] = options
	-- So little energy that every project is a generator.
	ai.energyOutput[SOLAR], ai.energyCost[SOLAR], ai.buildValue[SOLAR] = 0.001, 0, 155
	return world, game
end

---@param world SimpleAIBudgetWorld
local function addUnits(world, first, last, defID, team, x)
	for unitID = first, last do
		world.units[unitID] = { defID = defID, team = team, x = x or 1000, commands = 0 }
	end
end

---@return integer[][] byFrame the builders that got a build order in each frame
local function runFrames(world, game, first, last)
	local byFrame = {}
	for frame = first, last do
		world.builders = {}
		game.gadget:GameFrame(frame)
		byFrame[#byFrame + 1] = world.builders
	end
	return byFrame
end

---A list of one builder per frame, as a turn goes through its units: from the last to the first.
local function oneByOne(from, to)
	local byFrame = {}
	for unitID = from, to, -1 do
		byFrame[#byFrame + 1] = { unitID }
	end
	return byFrame
end

describe("SimpleAI's budget for a frame", function()
	it("lets the idle builders of a big team start one after the other, each once", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()

		for i, builders in ipairs(oneByOne(20, 1)) do
			world.queries = 0
			assert.are.same({ builders }, runFrames(world, game, i - 1, i - 1))
			assert.are.equal(95, world.queries)
		end
		assert.are.same({ {}, {}, {} }, runFrames(world, game, 20, 22))

		for unitID = 1, 20 do
			world.units[unitID].commands = 0
		end
		assert.are.same(oneByOne(20, 1), runFrames(world, game, 30, 49))
	end)

	it("lets a builder start in its own visit while no other one waits", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 15, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		for i, builders in ipairs(oneByOne(15, 1)) do
			assert.are.same({ builders }, runFrames(world, game, i - 1, i - 1))
			assert.are.same({}, game.ai.waitingBuilders)
		end
	end)

	it("counts projects that ask nothing, too", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, CONSTRUCTOR, 0)
		game.ai.BuildOptions[CONSTRUCTOR].generators = {}
		game.gadget:Initialize()
		runFrames(world, game, 0, 0)
		for frame = 1, 5 do
			world.projects = 0
			runFrames(world, game, frame, frame)
			assert.are.equal(10, world.projects)
		end
	end)

	for name, change in pairs({
		["has died"] = function(world, game)
			game.gadget:MetaUnitRemoved(18, CONSTRUCTOR, 0)
			world.units[18] = nil
		end,
		["has left the team"] = function(world, game)
			game.gadget:MetaUnitRemoved(18, CONSTRUCTOR, 0)
			world.units[18].team = HUMAN_TEAM
			game.gadget:MetaUnitAdded(18, CONSTRUCTOR, HUMAN_TEAM)
		end,
		["has got an order"] = function(world)
			world.units[18].commands = 1
		end,
	}) do
		it("passes over a waiting builder that " .. name, function()
			local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
			addUnits(world, 1, 20, CONSTRUCTOR, 0)
			addUnits(world, 101, 150, SOLAR, 0)
			game.gadget:Initialize()
			assert.are.same(oneByOne(20, 19), runFrames(world, game, 0, 1))
			assert.are.equal(0, game.ai.waitingBuilders[18])
			change(world, game)
			assert.are.same(oneByOne(17, 1), runFrames(world, game, 2, 18))
			assert.are.same({ {}, {}, {} }, runFrames(world, game, 19, 21))
		end)
	end

	-- Its unitID can be another unit's by the time that the queue comes to it.
	it("lets no builder wait that is in its death animation", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		game.gadget:MetaUnitRemoved(18, CONSTRUCTOR, 0)
		world.units[18].dead = true
		runFrames(world, game, 0, 1)
		assert.are.equal(0, game.ai.waitingBuilders[17])
		assert.is_nil(game.ai.waitingBuilders[18])
	end)

	it("forgets the waiting builders of a team that is given back", function()
		local world, game = newGame({ [0] = false, [1] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.gadget:Initialize()
		game.env.GG.SimpleAI.AdoptTeam(0)
		runFrames(world, game, 0, 46) -- first orders in the first turn of the team, projects from frame 45 on
		assert.is_truthy(next(game.ai.waitingBuilders))
		game.env.GG.SimpleAI.ReleaseTeam(0)
		for _, builders in ipairs(runFrames(world, game, 47, 100)) do
			assert.are.same({}, builders)
		end
	end)

	it("lets a builder build for its own team in the turn of another one", function()
		local world, game = newGame({ [0] = "SimpleAI", [1] = "SimpleAI" })
		addUnits(world, 1, 20, CONSTRUCTOR, 0, 1000)
		addUnits(world, 101, 150, SOLAR, 0, 1000)
		addUnits(world, 201, 202, CONSTRUCTOR, 1, 9000)
		addUnits(world, 301, 350, SOLAR, 1, 9000)
		game.gadget:Initialize()
		assert.are.same(oneByOne(20, 6), runFrames(world, game, 0, SLOT_FRAMES - 1))
		assert.are.same(oneByOne(5, 3), runFrames(world, game, SLOT_FRAMES, SLOT_FRAMES + 2))
		assert.are.equal(1, game.ai.slotTeamID)
		local rest = { { 2 }, { 1 }, { 202 }, { 201 } }
		assert.are.same(rest, runFrames(world, game, SLOT_FRAMES + 3, SLOT_FRAMES + 6))
		for _, order in ipairs(world.orders) do
			assert.are.equal(order.team, order.slotTeam)
			assert.is_true(math.abs(order.x - (order.team == 0 and 1000 or 9000)) <= 200, order.x)
		end
	end)

	it("starts no project in a frame with the first orders of an adopted team", function()
		local world, game = newGame({ [0] = "SimpleAI", [1] = false })
		addUnits(world, 1, 20, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		addUnits(world, 201, 290, TANK, 1)
		game.gadget:Initialize()
		game.env.GG.SimpleAI.AdoptTeam(1)
		runFrames(world, game, 0, SLOT_FRAMES - 1)
		for _, builders in ipairs(runFrames(world, game, SLOT_FRAMES, 2 * SLOT_FRAMES - 1)) do
			assert.are.same({}, builders)
		end
		assert.are.same(oneByOne(5, 1), runFrames(world, game, 2 * SLOT_FRAMES, 2 * SLOT_FRAMES + 4))
	end)

	it("counts every query of a search, a list of 50 units and the test of a metal spot as several", function()
		for name, metalSpots in pairs({ ["metal spots"] = { { x = 1200, y = 50, z = 1000 } }, ["metal map"] = false }) do
			local world, game = newGame({ [0] = "SimpleAI" }, 12)
			addUnits(world, 1, 1, CONSTRUCTOR, 0)
			addUnits(world, 101, 150, SOLAR, 0)
			game.env.GG.resource_spot_finder = { metalSpotsList = metalSpots }
			game.ai.slotTeamID, game.ai.slotUnits, game.ai.queriesLeft = 0, { 1 }, 100
			assert.is_true(game.ai.SimpleBuildOrder(1, SOLAR))
			assert.are.same({ 72, 26 }, { game.ai.queriesLeft, world.queries }) -- 12 positions in 2 circles
			world.freeAt = metalSpots and 1 or 7
			game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
			assert.is_truthy(game.ai.OpenSpot(0, 1))
			-- The last circle has all 51 units in it, and each of them could be an enemy. A metal map has 256 tiles to sort.
			assert.near((metalSpots and 68 or 58 - 256) - 1 - 51 / 10, game.ai.queriesLeft, 0.1, name)
			assert.are.equal(metalSpots and 29 or 41, world.queries, name)
		end
	end)

	it("counts the time that a search through many metal spots takes, although it asks nothing", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		local metalSpots = {}
		for i = 1, 50 do
			metalSpots[i] = { x = 1000 + i, y = 50, z = 1000 }
		end
		game.env.GG.resource_spot_finder = { metalSpotsList = metalSpots }
		game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
		game.ai.maxGroundHeight[MEX] = 0 -- too deep or too high everywhere
		game.ai.slotTeamID, game.ai.queriesLeft = 0, 300
		assert.is_nil(game.ai.OpenSpot(0, 1))
		assert.near(250, game.ai.queriesLeft, 1e-6)
	end)

	it("counts nothing for metal spots that it knows to be taken, or free when the team has its share", function()
		local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 10, 10, MEX, HUMAN_TEAM)
		local metalSpots = {}
		for i = 1, 100 do
			local spot = { x = 1000 + i, y = 50, z = 1000 }
			metalSpots[i], game.ai.spotUnit[spot] = spot, i % 2 == 0 and 10
		end
		game.env.GG.resource_spot_finder = { metalSpotsList = metalSpots }
		game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
		game.ai.teams[0].extractors = 100
		game.ai.slotTeamID, game.ai.queriesLeft = 0, 100
		assert.is_nil(game.ai.OpenSpot(0, 1))
		assert.are.equal(100, game.ai.queriesLeft)
	end)

	it("ends the search for a place for an extractor at 200 queries", function()
		for name, metalSpots in pairs({ ["metal spots"] = {}, ["metal map"] = false }) do
			local world, game = newGame({ [0] = "SimpleAI" }, math.huge)
			addUnits(world, 1, 1, CONSTRUCTOR, 0)
			for i = 1, metalSpots and 200 or 0 do
				metalSpots[i] = { x = 1000 + i, y = 50, z = 1000 }
			end
			game.env.GG.resource_spot_finder = { metalSpotsList = metalSpots }
			game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
			game.ai.slotTeamID = 0
			for _ = 1, 2 do -- the first search on a metal map also sorts its tiles
				game.ai.queriesLeft = 300
				assert.is_nil(game.ai.OpenSpot(0, 1))
			end
			assert.is_true(game.ai.queriesLeft <= 100 and game.ai.queriesLeft > 90, name)
		end
	end)

	it("lets one builder per frame begin to search in a new part of a metal map", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 0)
		for unitID, x in ipairs({ 1000, 3000, 5000, 5100 }) do
			addUnits(world, unitID, unitID, CONSTRUCTOR, 0, x)
		end
		game.env.GG.resource_spot_finder = { metalSpotsList = false }
		game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
		game.ai.BuildOptions[CONSTRUCTOR].generators = {}
		game.gadget:Initialize()
		-- Without a factory the team wants only three extractors, and below hard its builders pause.
		game.ai.teams[0].factories, game.ai.levelOf[0] = 1, game.ai.LEVELS.hard
		runFrames(world, game, 0, SLOT_FRAMES - 1)
		assert.are.equal(4, #world.orders)
		for unitID = 1, 4 do
			world.units[unitID].x, world.units[unitID].commands = world.units[unitID].x + 1000, 0
		end
		game.ai.waitingBuilders = {}
		assert.are.same({ { 4 }, { 3 }, { 2 }, { 1 } }, runFrames(world, game, 4 * SLOT_FRAMES, 4 * SLOT_FRAMES + 3))
	end)

	it("sends eight army units", function()
		local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
		addUnits(world, 1, 200, TANK, 0)
		addUnits(world, 900, 900, TANK, HUMAN_TEAM)
		world.enemy, world.enemyDistance = 900, 1000
		game.gadget:Initialize()
		for frame = 0, SLOT_FRAMES - 1 do
			world.sent = {}
			runFrames(world, game, frame, frame)
			assert.are.equal(8, #world.sent)
		end
	end)

	it("lets every idle army unit look for enemies in each turn, however many there are", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, TANK, 0)
		game.gadget:Initialize()
		for turn = 0, 1 do
			world.armySearches = 0
			runFrames(world, game, turn * SLOT_FRAMES, (turn + 1) * SLOT_FRAMES - 1)
			assert.are.equal(300, world.armySearches)
		end
	end)

	it("sends the army units that the attack on the whole map had to leave behind in the next turns", function()
		local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
		addUnits(world, 1, 300, TANK, 0)
		addUnits(world, 900, 900, TANK, HUMAN_TEAM)
		world.enemy, world.enemyDistance = 900, 5000
		game.gadget:Initialize()
		local sent = {}
		for turn = 0, 3 do
			world.sent = {}
			runFrames(world, game, turn * SLOT_FRAMES, (turn + 1) * SLOT_FRAMES - 1)
			sent[turn + 1] = #world.sent
		end
		assert.are.same({ 120, 120, 60, 0 }, sent)
		world.units[1].commands = 0
		runFrames(world, game, 4 * SLOT_FRAMES, 5 * SLOT_FRAMES - 1)
		assert.are.equal(0, world.units[1].commands) -- the attack is over
	end)

	it("does not begin an attack on the whole map for units that answer a close enemy later", function()
		local world, game = newGame({ [0] = "SimpleAI", [HUMAN_TEAM] = "" })
		addUnits(world, 1, 150, TANK, 0)
		addUnits(world, 900, 900, TANK, HUMAN_TEAM)
		world.enemy, world.enemyDistance = 900, 1000
		game.gadget:Initialize()
		runFrames(world, game, SLOT_FRAMES, 2 * SLOT_FRAMES - 1)
		assert.are.equal(120, #world.sent)
		world.enemyDistance = 5000
		runFrames(world, game, 2 * SLOT_FRAMES, 3 * SLOT_FRAMES - 1)
		assert.are.equal(120, #world.sent)
	end)

	it("starts no project beside eight army units that look across the whole map", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 1)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 2, 136, TANK, 0)
		addUnits(world, 201, 240, SOLAR, 0)
		game.gadget:Initialize()
		runFrames(world, game, 0, SLOT_FRAMES - 2)
		-- The builder comes last in the turn. The first turn is the one with the attack from afar.
		assert.are.same({ {}, { 1 } }, runFrames(world, game, SLOT_FRAMES - 1, SLOT_FRAMES))
		world.units[1].commands = 0
		runFrames(world, game, SLOT_FRAMES + 1, 2 * SLOT_FRAMES - 2)
		assert.are.same({ { 1 } }, runFrames(world, game, 2 * SLOT_FRAMES - 1, 2 * SLOT_FRAMES - 1))
	end)

	it("ends a long search at the end of a circle, and goes on there in the next visit", function()
		local world, game = newGame({ [0] = "SimpleAI" }, math.huge)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.ai.slotTeamID, game.ai.searchRing[1] = 0, 11
		for _, radii in ipairs({ { 3300, 3600, 3900, 4200 }, { 4500, 4800, 5100 }, { 5400, 5700, 6000 }, { 300 } }) do
			world.radii = {}
			assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR))
			assert.are.same(radii, { unpack(world.radii, 1, #radii) })
			assert.is_true(#world.radii == #radii or radii[1] == 300)
		end
	end)

	it("tries twelve places next to the unit that a building is for, before the circles and only once", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 12)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 101, SOLAR, 0)
		addUnits(world, 102, 102, SOLAR, 0, 6000)
		game.ai.slotTeamID, game.ai.slotUnits = 0, { 1 }
		assert.are.same({ true, true }, { game.ai.SimpleBuildOrder(1, SOLAR, nil, 102) })
		assert.is_true(math.abs(world.orders[1].x - 6000) < 200)
		assert.are.same({}, world.radii)

		world.tests, world.freeAt = 0, math.huge
		assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR, nil, 102))
		assert.are.same({ 300, 600, 900, 1200 }, world.radii)
		assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR, nil, 102))
		assert.are.equal(1500, world.radii[5])
	end)
end)

describe("SimpleAI's search for a metal spot", function()
	local world ---@type SimpleAIBudgetWorld
	local game ---@type SimpleAIBudgetGame
	local near, far = { x = 1200, y = 50, z = 1000 }, { x = 1600, y = 50, z = 1000 }

	local function load(teams, spots)
		world, game = newGame(teams, 0)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		game.env.GG.resource_spot_finder = { metalSpotsList = spots }
		game.gadget:Initialize()
		game.ai.slotTeamID = 0
	end

	before_each(function()
		load({ [0] = "SimpleAI", [HUMAN_TEAM] = "" }, { far, near })
	end)

	---@return table? place
	---@return table? spot
	---@return integer queries
	local function search(extractorDefID)
		world.queries = 0
		game.ai.BuildOptions[CONSTRUCTOR].extractors = { extractorDefID or MEX }
		local place, spot = game.ai.OpenSpot(0, 1)
		return place, spot, world.queries
	end

	local function add(unitID, team, x)
		addUnits(world, unitID, unitID, MEX, team, x)
		game.gadget:MetaUnitAdded(unitID, MEX, team)
	end

	it("asks about a spot once, until an extractor of any team comes or goes there", function()
		assert.are.same({ near, near, 3 }, { search() }) -- a question, the look for enemies and the test of the position
		assert.are.same({ near, near, 2 }, { search() })
		add(10, HUMAN_TEAM, 1210)
		assert.are.same({ far, far, 4 }, { search() })
		assert.are.same({ far, far, 2 }, { search() })
		game.gadget:MetaUnitRemoved(10, MEX, HUMAN_TEAM)
		world.units[10] = nil
		assert.are.same({ near, near, 3 }, { search() })
	end)

	it("does not ask again because of an extractor that is far away along either axis", function()
		search()
		for unitID, z in pairs({ [10] = 1000, [11] = 5000 }) do
			world.units[unitID] = { defID = MEX, team = 0, x = z == 1000 and 5000 or 1200, z = z, commands = 0 }
			game.gadget:MetaUnitAdded(unitID, MEX, 0)
			assert.are.same({ near, near, 2 }, { search() })
		end
	end)

	it("asks again about the spot of an extractor that was moved before it died", function()
		add(10, 0, 1210)
		assert.are.equal(near, select(2, search(ADVANCED_MEX)))
		world.units[10].x = 5000
		game.gadget:MetaUnitRemoved(10, MEX, 0)
		world.units[10] = nil
		assert.are.same({ near, near, 3 }, { search(ADVANCED_MEX) })
	end)

	it("asks again while the extractor there is in its death animation", function()
		add(10, HUMAN_TEAM, 1210)
		world.units[10].dead = true
		game.gadget:MetaUnitRemoved(10, MEX, HUMAN_TEAM)
		assert.are.equal(far, search())
		world.units[10] = nil -- without an event
		assert.are.equal(near, search())
	end)

	it("asks again about all spots after a time in which no team was played", function()
		load({ [0] = false }, { far, near })
		game.env.GG.SimpleAI.AdoptTeam(0)
		assert.are.equal(near, search())
		game.env.GG.SimpleAI.ReleaseTeam(0)
		addUnits(world, 10, 10, MEX, 0, 1200) -- without an event
		game.env.GG.SimpleAI.AdoptTeam(0)
		assert.are.equal(far, search())
	end)

	it("offers the exact place of a single weaker extractor of the team", function()
		add(10, 0, 1210)
		assert.are.equal(far, search(MEX))
		assert.are.same({ { x = 1210, y = 50, z = 1000 }, near, 2 }, { search(ADVANCED_MEX) })
		world.units[10].team = HUMAN_TEAM
		assert.are.equal(far, search(ADVANCED_MEX))
		world.units[10].team = 0
		add(11, 0, 1190)
		assert.are.equal(far, search(ADVANCED_MEX))
	end)

	it("goes on with the next nearest when nothing can be built at the nearest", function()
		local other = { x = 800, y = 50, z = 1000 } -- as near as the nearest
		load({ [0] = "SimpleAI" }, { far, near, other })
		assert.are.equal(near, search())
		world.blocked[near.x] = true
		assert.are.equal(other, search())
		world.blocked[other.x] = true
		assert.are.equal(far, search())
		world.blocked[far.x] = true
		assert.are.same({ nil, nil, 6 }, { search() })
	end)
end)

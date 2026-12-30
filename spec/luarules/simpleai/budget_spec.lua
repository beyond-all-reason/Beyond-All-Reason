-- luarules/gadgets/ai_simpleai.lua and luarules/simpleai/builders.lua: what SimpleAI may do in one frame, and what it
-- remembers about the metal spots

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local SLOT_FRAMES = 15
local HUMAN_TEAM = 2
local CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX = 1, 2, 3, 4, 5
local CMD_MOVE = 10

-- The 50 buildings of a team stand in a row, 208 apart, and have 200 places beside them. With only the 15th tested one free
-- a search takes 97 queries: 2 for the list of buildings, 20 for that of the places, and 5 for each one tested. With the 10
-- of a project itself that uses up a frame.
local LONG_SEARCH = 15

---@class SimpleAIBudgetWorld
---@field units table<integer, { defID: integer, team: integer, x: number, z: number?, commands: integer, dead: boolean? }>
---@field freeAt number the first free one of the positions that a builder tests
---@field tests integer positions tested since the last build order
---@field tested { x: number, z: number }[] all that were ever tested
---@field blocked table<number, boolean> x of the positions that are never free
---@field queries integer those that the budget counts
---@field radii number[] of the circles asked for
---@field builders integer[] those that got a build order in this frame
---@field orders { x: number, team: integer, slotTeam: integer }[] build orders
---@field projects integer
---@field sent integer[] army units that were sent to where they gather, and stand idle again at once

---@class SimpleAIBudgetGame : SimpleAISpecGame
---@field ai SimpleAIContext

---@param teams table<integer, string|false>
---@param freeAt number?
---@return SimpleAIBudgetWorld world
---@return SimpleAIBudgetGame game
local function newGame(teams, freeAt)
	local world = { units = {}, freeAt = freeAt or LONG_SEARCH, tests = 0, blocked = {}, queries = 0, radii = {} }
	world.builders, world.orders, world.projects, world.sent, world.tested = {}, {}, 0, {}, {}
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
			-- GetTeamUnits leaves out the buildings.
			["levels.lua"] = function(ai)
				local CountUnits = ai.CountUnits
				function ai.CountUnits()
					CountUnits()
					for unitID, unit in pairs(world.units) do
						if unit.defID == SOLAR then
							ai.sites[unitID] = ai.NewSite(SOLAR, unit.x, unit.z, 0)
						end
					end
				end
			end,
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
			GetUnitNearestEnemy = function() end,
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
			TestBuildOrder = function(_, x, _, z)
				world.queries, world.tests = world.queries + 1, world.tests + 1
				world.tested[#world.tested + 1] = { x = x, z = z }
				return not world.blocked[x] and world.tests >= world.freeAt and 2 or 0
			end,
			GiveOrderToUnit = function(unitID, cmdID, params)
				if cmdID == CMD_MOVE then
					world.sent[#world.sent + 1] = unitID
				elseif (cmdID or 0) < 0 then
					local unit = world.units[unitID]
					unit.commands = 1
					world.tests = 0
					for _, site in pairs(game.ai.sites) do
						site.taken = nil -- the next search is as long
					end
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
	ai.fixedSize[SOLAR], ai.buildDistance[CONSTRUCTOR] = { x = 16, z = 16 }, 128
	function ai.EnemySide()
		return 0, 0, 1
	end
	ai.SimpleExtractorDefs[MEX], ai.SimpleExtractorDefs[ADVANCED_MEX] = 0.001, 0.004
	for _, defID in ipairs({ CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX }) do
		ai.minGroundHeight[defID], ai.maxGroundHeight[defID] = -math.huge, math.huge
		ai.maxWeaponRange[defID] = 0
		ai.threat[defID], ai.standsOnLand[defID] = 0, true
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
		local z = defID == SOLAR and 1000 + unitID % 100 * 208 or nil -- on the build grid
		world.units[unitID] = { defID = defID, team = team, x = x or 1000, z = z, commands = 0 }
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
			assert.are.equal(31, world.queries) -- one list, and two questions about each place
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

	it("counts projects that ask nothing, and each step of a scan as much as one of them", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, CONSTRUCTOR, 0)
		game.ai.BuildOptions[CONSTRUCTOR].generators = {}
		game.gadget:Initialize()
		world.projects = 0
		runFrames(world, game, 0, 0)
		assert.are.equal(5, world.projects) -- half of the others
		for frame = 1, 5 do
			world.projects = 0
			runFrames(world, game, frame, frame)
			-- Without a unit to read the scan has two steps, and the next one comes 60 frames later.
			assert.are.equal(frame <= 2 and 9 or 10, world.projects)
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
		-- It also searches the open ground around its start, where places cost less.
		local world, game = newGame({ [0] = false, [1] = "SimpleAI" }, 25)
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
			game.ai.CountUnits()
			assert.is_true(game.ai.SimpleBuildOrder(1, SOLAR))
			assert.are.same({ 18, 25 }, { game.ai.queriesLeft, world.queries }) -- 12 places
			world.freeAt = metalSpots and 1 or 7
			game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
			assert.is_truthy(game.ai.OpenSpot(0, 1))
			-- A metal map has 256 tiles to sort.
			assert.near(metalSpots and 14 or 4 - 256, game.ai.queriesLeft, 0.1, name)
			assert.are.equal(metalSpots and 27 or 39, world.queries, name)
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
		local metalSpots, spotUnit = {}, {}
		for i = 1, 100 do
			local spot = { x = 1000 + i, y = 50, z = 1000 }
			metalSpots[i], spotUnit[spot] = spot, i % 2 == 0 and 10
		end
		game.ai.spotUnits[0] = spotUnit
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

	it("sends eight army units, and in the next turns the rest of 300 idle ones", function()
		local world, game = newGame({ [0] = "SimpleAI" })
		addUnits(world, 1, 300, TANK, 0)
		game.gadget:Initialize()
		local sent, timesSent = {}, {}
		for frame = 0, 4 * SLOT_FRAMES - 1 do
			world.sent = {}
			runFrames(world, game, frame, frame)
			assert.is_true(#world.sent <= 8)
			local turn = math.floor(frame / SLOT_FRAMES) + 1
			sent[turn] = (sent[turn] or 0) + #world.sent
			for _, unitID in ipairs(world.sent) do
				timesSent[unitID] = (timesSent[unitID] or 0) + 1
			end
		end
		assert.are.same({ 120, 120, 60, 0 }, sent)
		for unitID = 1, 300 do
			assert.are.equal(1, timesSent[unitID])
		end
	end)

	it("ends a long search at 200 queries, also inside a circle, and goes on there in the next visit", function()
		local world, game = newGame({ [0] = "SimpleAI" }, math.huge)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.ai.CountUnits()
		game.ai.slotTeamID = 0
		local wasTested, lastDistance = {}, 0
		-- The 200 places beside the 50 buildings. The list gets shorter, which leaves more queries for tests.
		for visit, expected in ipairs({ 36, 37, 38, 38, 39, 12 }) do
			world.tested, world.radii, game.ai.queriesLeft = {}, {}, 1000
			assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR))
			assert.are.equal(300, world.radii[1])
			assert.are.equal(expected, #world.tested)
			assert.is_true(visit == 6 or #world.radii == 1 and math.abs(game.ai.queriesLeft - 797.5) <= 2.5)
			for _, place in ipairs(world.tested) do
				local name = place.x .. ", " .. place.z
				-- From 8191 on all are as far away as the others.
				local distance = math.min(math.floor(math.sqrt((place.x - 1000) ^ 2 + (place.z - 1000) ^ 2)), 8191)
				assert.is_nil(wasTested[name])
				assert.is_true(distance >= lastDistance)
				wasTested[name], lastDistance = true, distance
			end
		end
	end)

	it("begins again when the builder looks for a place for something else", function()
		local world, game = newGame({ [0] = "SimpleAI" }, math.huge)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.ai.CountUnits()
		game.ai.slotTeamID, game.ai.fixedSize[MEX] = 0, { x = 16, z = 16 }
		game.ai.SimpleBuildOrder(1, SOLAR)
		local first = world.tested[1]
		world.tested = {}
		game.ai.SimpleBuildOrder(1, MEX)
		assert.are.same(first, world.tested[1])
	end)

	it("tries the places next to the units that a building is for, before the circles and only once", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 5)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 101, SOLAR, 0)
		addUnits(world, 102, 103, SOLAR, 0, 6000)
		game.ai.CountUnits()
		game.ai.slotTeamID, game.ai.slotUnits = 0, { 1 }
		local isOrdered, isPlaced, x = game.ai.SimpleBuildOrder(1, SOLAR, nil, { 102, 103 })
		assert.are.same({ true, true, assert(world.orders[1]).x }, { isOrdered, isPlaced, x })
		assert.is_true(math.abs(assert(x) - 6000) < 200)
		assert.are.same({}, world.radii)

		world.tests, world.freeAt = 0, math.huge
		assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR, nil, { 102 }))
		assert.are.same({ 300, 600, 900, 1200 }, world.radii)
		assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR, nil, { 102 }))
		assert.are.equal(1500, world.radii[5])
	end)

	it("begins with the circles when there is no such unit", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 1)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 101, SOLAR, 0)
		game.ai.CountUnits()
		game.ai.slotTeamID, game.ai.slotUnits = 0, { 1 }
		assert.is_true(game.ai.SimpleBuildOrder(1, SOLAR, nil, {}))
		assert.are.same({ 300 }, world.radii)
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

	it("asks about a free spot each time, and once about a taken one until an extractor comes or goes there", function()
		for _, team in ipairs({ 0, HUMAN_TEAM }) do
			assert.are.same({ near, near, 2 }, { search() }) -- a question and the test of the position
			assert.are.same({ near, near, 2 }, { search() })
			add(10, team, 1210)
			assert.are.same({ far, far, 3 }, { search() })
			assert.are.same({ far, far, 2 }, { search() })
			game.gadget:MetaUnitRemoved(10, MEX, team)
			world.units[10] = nil
			assert.are.same({ near, near, 2 }, { search() })
		end
	end)

	it("does not ask again because of an extractor that is far away along either axis", function()
		add(10, 0, 1210)
		search()
		for unitID, z in pairs({ [11] = 1000, [12] = 5000 }) do
			local x = z == 1000 and 5000 or 1200
			world.units[unitID] = { defID = MEX, team = HUMAN_TEAM, x = x, z = z, commands = 0 }
			game.gadget:MetaUnitAdded(unitID, MEX, HUMAN_TEAM)
			assert.are.same({ far, far, 2 }, { search() })
		end
	end)

	it("asks again about the spot of an extractor that was moved before it died", function()
		add(10, 0, 1210)
		assert.are.equal(near, select(2, search(ADVANCED_MEX)))
		world.units[10].x = 5000
		game.gadget:MetaUnitRemoved(10, MEX, 0)
		world.units[10] = nil
		assert.are.same({ near, near, 2 }, { search(ADVANCED_MEX) })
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
		assert.are.same({ { x = 1210, y = 50, z = 1000 }, near, 1 }, { search(ADVANCED_MEX) })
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

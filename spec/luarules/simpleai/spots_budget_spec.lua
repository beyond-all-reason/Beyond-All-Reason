-- luarules/simpleai/spots.lua: what the search for a metal spot costs, and what SimpleAI remembers about the spots

local BudgetWorld = VFS.Include("spec/luarules/simpleai/budget_world.lua")

local newGame, addUnits, runFrames = BudgetWorld.newGame, BudgetWorld.addUnits, BudgetWorld.runFrames
local SLOT_FRAMES, HUMAN_TEAM = BudgetWorld.SLOT_FRAMES, BudgetWorld.HUMAN_TEAM
local CONSTRUCTOR, MEX, ADVANCED_MEX = BudgetWorld.CONSTRUCTOR, BudgetWorld.MEX, BudgetWorld.ADVANCED_MEX

describe("SimpleAI's budget for the search for a metal spot", function()
	it("counts every query, and the test of a metal spot as several", function()
		for name, metalSpots in pairs({ ["metal spots"] = { { x = 1200, y = 50, z = 1000 } }, ["metal map"] = false }) do
			local world, game = newGame({ [0] = "SimpleAI" }, metalSpots and 1 or 7)
			addUnits(world, 1, 1, CONSTRUCTOR, 0)
			game.env.GG.resource_spot_finder = { metalSpotsList = metalSpots }
			game.ai.slotTeamID, game.ai.queriesLeft = 0, 100
			game.ai.BuildOptions[CONSTRUCTOR].extractors = { MEX }
			assert.is_truthy(game.ai.OpenSpot(0, 1))
			-- A metal map has 256 tiles to sort.
			assert.near(metalSpots and 96 or 86 - 256, game.ai.queriesLeft, 0.1, name)
			assert.are.equal(metalSpots and 2 or 14, world.queries, name)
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

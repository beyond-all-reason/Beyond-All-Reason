-- luarules/simpleai/places.lua: what the search for a place costs, and how it goes on in the next visit. base_spec.lua tests
-- which places it finds.

local BudgetWorld = VFS.Include("spec/luarules/simpleai/budget_world.lua")

local newGame, addUnits = BudgetWorld.newGame, BudgetWorld.addUnits
local CONSTRUCTOR, SOLAR, MEX = BudgetWorld.CONSTRUCTOR, BudgetWorld.SOLAR, BudgetWorld.MEX

describe("SimpleAI's budget for the search for a place", function()
	it("counts every query, and a list of 50 units as several", function()
		local world, game = newGame({ [0] = "SimpleAI" }, 12)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 150, SOLAR, 0)
		game.ai.slotTeamID, game.ai.slotUnits, game.ai.queriesLeft = 0, { 1 }, 100
		game.ai.CountUnits()
		assert.is_true(game.ai.SimpleBuildOrder(1, SOLAR))
		assert.are.same({ 18, 25 }, { game.ai.queriesLeft, world.queries }) -- 12 places
	end)

	it("ends it at 200 queries, also inside a circle, and it goes on there in the next visit", function()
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
end)

describe("SimpleAI's search for a place", function()
	it("is given up after 10 visits in a crowded base", function()
		local world, game = newGame({ [0] = "SimpleAI" }, math.huge)
		addUnits(world, 1, 1, CONSTRUCTOR, 0)
		addUnits(world, 101, 300, SOLAR, 0)
		game.ai.CountUnits()
		game.ai.slotTeamID = 0
		for visit = 1, 11 do
			world.tested, game.ai.queriesLeft = {}, 1000
			assert.is_false(game.ai.SimpleBuildOrder(1, SOLAR))
			assert.are.equal(visit <= 10, world.tested[1] ~= nil and game.ai.searchRing[1] ~= nil)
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

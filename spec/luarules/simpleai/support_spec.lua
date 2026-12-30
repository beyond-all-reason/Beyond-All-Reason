-- spec/luarules/simpleai/support.lua: its features and free places answer like the engine

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, PLANE, SOLAR = SimpleAISupport.TANK, SimpleAISupport.PLANE, SimpleAISupport.SOLAR
local WRECK, TREE, VENT = SimpleAISupport.WRECK, SimpleAISupport.TREE, SimpleAISupport.VENT
local LONG = 50 -- a building of 32 by 96 elmos

---@param setup table?
---@return table Spring
---@return SimpleAISpecGame
local function newGame(setup)
	setup = setup or {}
	setup.teams = { [0] = "SimpleAI", [1] = "" }
	setup.unitDefs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
	setup.unitDefs[LONG] = SimpleAISupport.unitDef("long", { isBuilding = true, xsize = 4, zsize = 12 })
	local game = SimpleAISupport.load(setup)
	return game.env.Spring, game
end

describe("The features of SimpleAI's spec world", function()
	it("tell what they are, where they are and what is left of them", function()
		local Spring, game = newGame({ features = { [3] = { defID = WRECK, x = 1000, z = 2000, metal = 40 } } })
		assert.are.equal(WRECK, Spring.GetFeatureDefID(3))
		assert.are.equal("tank", game.env.FeatureDefs[WRECK].customParams.fromunit)
		assert.are.same({ 1000, 0, 2000 }, { Spring.GetFeaturePosition(3) })
		assert.are.same({ 40, 120, 0, 0, 1, 100 }, { Spring.GetFeatureResources(3) })
		assert.are.equal(3, game.featureQueries)
		game.features[3] = nil
		assert.are.equal(0, select("#", Spring.GetFeatureResources(3)))
	end)

	it("are listed by their place, in a circle also by their size", function()
		local Spring, game = newGame()
		game.features[7] = { defID = TREE, x = 1100, z = 1000 }
		game.features[2] = { defID = WRECK, x = 1000, z = 1000, radius = 30 }
		assert.are.same({ 2, 7 }, Spring.GetFeaturesInRectangle(1000, 1000, 1100, 1100))
		assert.are.same({}, Spring.GetFeaturesInRectangle(1001, 1000, 1099, 1100))
		assert.are.same({ 2 }, Spring.GetFeaturesInCylinder(1040, 1000, 20))
		assert.are.same({}, Spring.GetFeaturesInCylinder(1060, 1000, 30))
	end)

	it("are named by TestBuildOrder when they are in the way, but one that nobody can reclaim blocks", function()
		local Spring, game = newGame()
		assert.are.same({ 2 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
		game.features[5] = { defID = WRECK, x = 1000, z = 1050 }
		assert.are.same({ 2, 5 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
		assert.are.same({ 2 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 1) }) -- turned away from it
		game.features[5].defID = VENT
		assert.are.same({ 0 }, { Spring.TestBuildOrder(LONG, 1000, 50, 1000, 0) })
	end)
end)

describe("The free places of SimpleAI's spec world", function()
	it("tell where a unit can stand, with and without what is in its way", function()
		local Spring, game = newGame({
			isImpassableAt = function(_, x)
				return x > 3000
			end,
		})
		game.features[1] = { defID = WRECK, x = 1000, z = 1000 }
		game.units[1] = { defID = SOLAR, team = 0, x = 2000, z = 1000 }
		for x, expected in pairs({ [500] = true, [1000] = false, [2000] = false, [4000] = false }) do
			assert.are.equal(expected, Spring.TestMoveOrder(TANK, x, 50, 1000), x)
		end
		assert.is_true(Spring.TestMoveOrder(TANK, 1000, 50, 1000, 0, 0, 0, true, false))
		assert.is_true(Spring.TestMoveOrder(TANK, 4000, 50, 1000, 0, 0, 0, false))
		assert.is_false(Spring.TestMoveOrder(PLANE, 500, 50, 1000))
		assert.is_false(Spring.TestMoveOrder(SOLAR, 500, 50, 1000))
		assert.is_false(Spring.TestMoveOrder(TANK, -1, 50, 1000))
	end)

	it("tell the facing of a building in sight only", function()
		local Spring, game = newGame({
			units = {
				[1] = { defID = SOLAR, team = 0, x = 1000, z = 1000, facing = 3 },
				[2] = { defID = SOLAR, team = 1, x = 2000, z = 1000, facing = 2, seenBy = { [0] = "radar" } },
			},
		})
		assert.are.equal(3, Spring.GetUnitBuildFacing(1))
		game.readTeam = 0
		assert.are.equal(3, Spring.GetUnitBuildFacing(1))
		assert.is_nil(Spring.GetUnitBuildFacing(2))
	end)

	it("keep the asked distance to all that is fixed, on the build grid", function()
		local Spring, game = newGame()
		assert.are.same({ 1008, 50, 992 }, { Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 64, 6, 0) })
		game.units[1] = { defID = SOLAR, team = 0, x = 1008, z = 992 }
		local x, _, z = Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 320, 6, 0)
		assert.are.equal(32 + 48, math.max(math.abs(x - 1008), math.abs(z - 992)))
		assert.are.same({ -1, 0, 0 }, { Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 32, 6, 0) })
		game.units[1].defID = TANK
		game.units[1].x = 3000
		assert.are.equal(1008, (Spring.ClosestBuildPos(0, SOLAR, 1003, 0, 990, 32, 6, 0)))
	end)

	it("turn directions into headings and facings", function()
		local Spring = newGame()
		for facing, direction in pairs({ [0] = { 0.1, 1 }, [1] = { 1, 0.1 }, [2] = { 0.1, -1 }, [3] = { -1, 0.1 } }) do
			local heading = Spring.GetHeadingFromVector(direction[1], direction[2])
			assert.are.equal(facing, Spring.GetFacingFromHeading(heading))
		end
		assert.are.equal(16384, Spring.GetHeadingFromVector(1, 0))
		assert.are.equal(2, Spring.GetFacingFromHeading(Spring.GetHeadingFromVector(0, -1)))
	end)
end)

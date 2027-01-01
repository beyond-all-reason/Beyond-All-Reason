-- luarules/simpleai/failures.lua: where the ground lets a builder stand to work on a place, and what a side remembers of the
-- places where one failed. builders_spec.lua tells when that is noted, spots_spec.lua and base_spec.lua who asks for it.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, MEX, SOLAR = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.MEX, SimpleAISupport.SOLAR
local HOVER, SHIP = SimpleAISupport.HOVER_CONSTRUCTOR, SimpleAISupport.SHIP_CONSTRUCTOR
local TEAM, ALLY, ENEMY = 0, 1, 2
local PLANE = 90
local DEFS = table.shallowCopy(SimpleAISupport.SEA_DEFS)
DEFS[PLANE] = SimpleAISupport.unitDef("air_constructor", { speed = 200, canFly = true, isBuilder = true })

-- The island of seaSetup has its middle at 2000, 4000, with land up to 700 from there and a shore up to 900.
local ON_LAND, ON_SHORE, DEEP = { 2000, 3600 }, { 2800, 4000 }, { 3200, 4000 }

---@param setup table?
---@return SimpleAIContext ai
---@return SimpleAISpecGame game
local function load(setup)
	local game = SimpleAISupport.load(SimpleAISupport.seaSetup(table.merge({
		teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "SimpleAI" },
		allyTeams = { [TEAM] = 1, [ALLY] = 1, [ENEMY] = 0 },
		unitDefs = DEFS,
		startPositions = { [TEAM] = { x = 2000, z = 4000 }, [ALLY] = { x = 2000, z = 4000 } },
	}, setup or {})))
	return assert(game.ai), game
end

describe("The ground near a place for a builder of SimpleAI", function()
	local function canStand(ai, unitDefID, place, reach, from)
		return ai.CanStandNear(unitDefID, place[1], place[2], reach or 128, from and from[1], from and from[2])
	end

	it("decides by how the type moves", function()
		local ai = load()
		for unitDefID, expected in pairs({
			[CONSTRUCTOR] = { true, true, false },
			[HOVER] = { true, true, true },
			[SHIP] = { false, true, true },
			[PLANE] = { true, true, true },
		}) do
			local found = { canStand(ai, unitDefID, ON_LAND), canStand(ai, unitDefID, ON_SHORE) }
			found[3] = canStand(ai, unitDefID, DEEP)
			assert.are.same(expected, found, DEFS[unitDefID].name)
		end
	end)

	it("counts within 80% of the reach of the builder", function()
		local ai = load()
		-- The shore ends 300 from the place.
		assert.is_false(canStand(ai, CONSTRUCTOR, DEEP, 370))
		ai = load()
		assert.is_true(canStand(ai, CONSTRUCTOR, DEEP, 380))
	end)

	it("counts only as far as the builder reaches up or down, but a hover reaches down from the water", function()
		for height, expected in pairs({ [170] = true, [180] = false }) do
			-- A pillar that only aircraft stand on, above ground of 50.
			local ai = load({
				cliffs = { { 1950, 3950, 2050, 4050 } },
				groundHeight = function(x, z)
					return math.max(math.abs(x - 2000), math.abs(z - 4000)) <= 50 and height or 50
				end,
			})
			assert.are.equal(expected, canStand(ai, CONSTRUCTOR, { 2000, 4000 }, 150))
		end
		local pit = load({
			cliffs = { { 1950, 3950, 2050, 4050 } },
			groundHeight = function(x, z)
				return math.max(math.abs(x - 2000), math.abs(z - 4000)) <= 50 and -300 or -50
			end,
		})
		assert.is_true(canStand(pit, HOVER, { 2000, 4000 }, 150))
	end)

	it("counts on the side of the water where a builder on land comes from", function()
		-- Water from 3000 to 3600 parts the map.
		local ai = load({
			groundHeight = function(x)
				return x > 3000 and x < 3600 and -60 or 50
			end,
		})
		local far = { 5000, 4000 }
		assert.is_true(canStand(ai, CONSTRUCTOR, far))
		assert.is_true(canStand(ai, CONSTRUCTOR, far, 128, { 6000, 4000 }))
		assert.is_false(canStand(ai, CONSTRUCTOR, far, 128, { 2000, 4000 }))
		assert.is_true(canStand(ai, HOVER, far, 128, { 2000, 4000 }))
	end)

	it("counts in water that a builder on land stands in, also when it comes from there", function()
		-- Shallow up to 4000, then land.
		local ai = load({
			groundHeight = function(x)
				return x < 4000 and -18 or 50
			end,
			spring = {
				TestMoveOrder = function(_, _, y)
					return y >= -20
				end,
			},
		})
		local dry, wet, wetToo = { 5000, 4000 }, { 3000, 4000 }, { 2000, 4000 }
		for _, way in ipairs({ { dry, wet }, { wet, dry }, { wet, wetToo } }) do
			assert.is_true(canStand(ai, CONSTRUCTOR, way[2], 128, way[1]))
		end
	end)

	it("is asked for once for each type, and again when the ground has moved", function()
		local asked, rise = 0, 0
		local ai = load({
			groundHeight = function()
				return -60 + rise
			end,
			spring = {
				TestMoveOrder = function(unitDefID, _, y)
					asked = asked + 1
					return unitDefID == HOVER or y > -20
				end,
			},
		})
		ai.queriesLeft = 10
		for _ = 1, 3 do
			assert.is_false(canStand(ai, CONSTRUCTOR, DEEP))
		end
		assert.are.same({ 9, 9 }, { asked, ai.queriesLeft })
		for _ = 1, 3 do
			assert.is_true(canStand(ai, HOVER, DEEP))
		end
		assert.are.same({ 10, 9 }, { asked, ai.queriesLeft })
		rise = 50
		assert.is_true(canStand(ai, CONSTRUCTOR, DEEP))
	end)
end)

describe("A place where a builder of SimpleAI failed", function()
	local X, Z = 1000, 1000 -- its cell of 256 elmos goes from 768 to 1023
	local ai ---@type SimpleAIContext

	before_each(function()
		ai = load()
	end)

	it("that it could not get to is closed for its kind of movement and for all teams of its side", function()
		ai.LogFailure(TEAM, CONSTRUCTOR, X, Z, "reach")
		for _, case in ipairs({
			{ TEAM, CONSTRUCTOR, true },
			{ ALLY, CONSTRUCTOR, true },
			{ TEAM, SimpleAISupport.COMMANDER, true },
			{ TEAM, HOVER, false },
			{ TEAM, PLANE, false },
			{ ENEMY, CONSTRUCTOR, false },
		}) do
			assert.are.equal(case[3], ai.IsClosed(case[1], case[2], X, Z))
		end
		for x, expected in pairs({ [767] = false, [768] = true, [1023] = true, [1024] = false }) do
			assert.are.equal(expected, ai.IsClosed(TEAM, CONSTRUCTOR, x, Z))
		end
	end)

	it("stays open to an ally within 1,500 of its own base, until that one fails there too", function()
		for distance, expected in pairs({ [1500] = false, [1501] = true }) do
			local base = { x = X + distance, z = Z }
			ai = load({ startPositions = { [TEAM] = { x = X, z = Z }, [ALLY] = base } })
			ai.LogFailure(TEAM, CONSTRUCTOR, X, Z, "reach")
			ai.LogFailure(TEAM, MEX, X, Z, "room")
			assert.is_true(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
			assert.is_true(ai.IsClosed(ALLY, MEX, X, Z, "room"))
			assert.are.equal(expected, ai.IsClosed(ALLY, CONSTRUCTOR, X, Z))
			ai.LogFailure(ALLY, CONSTRUCTOR, X, Z, "reach")
			assert.is_true(ai.IsClosed(ALLY, CONSTRUCTOR, X, Z))
		end
	end)

	it("for want of room is closed for that type of building alone", function()
		ai.LogFailure(TEAM, MEX, X, Z, "room")
		assert.is_true(ai.IsClosed(ALLY, MEX, X, Z, "room"))
		assert.is_false(ai.IsClosed(TEAM, SOLAR, X, Z, "room"))
		assert.is_false(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
	end)

	it("is open to aircraft, whatever befell one", function()
		ai.LogFailure(TEAM, PLANE, X, Z, "reach")
		assert.is_false(ai.IsClosed(TEAM, PLANE, X, Z))
	end)

	it("is closed for a minute, and twice as long after each later failure, up to 16 minutes", function()
		for _, minutes in ipairs({ 1, 2, 4, 8, 16, 16 }) do
			ai.LogFailure(TEAM, CONSTRUCTOR, X, Z, "reach")
			local ends = ai.slotFrame + minutes * 1800
			ai.slotFrame = ends - 1
			assert.is_true(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
			ai.slotFrame = ends
			assert.is_false(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
		end
		ai.slotFrame = ai.slotFrame + 28800 -- as long as it was ever closed, without a failure
		ai.LogFailure(TEAM, CONSTRUCTOR, X, Z, "reach")
		ai.slotFrame = ai.slotFrame + 1800
		assert.is_false(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
	end)

	it("is not closed for longer by another one that was on its way already", function()
		ai.LogFailure(TEAM, CONSTRUCTOR, X, Z, "reach")
		ai.slotFrame = 900
		ai.LogFailure(ALLY, CONSTRUCTOR, X, Z, "reach")
		ai.slotFrame = 1800
		assert.is_false(ai.IsClosed(TEAM, CONSTRUCTOR, X, Z))
	end)
end)

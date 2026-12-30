-- luarules/simpleai/wrecks.lua: the map of wreck fields, the best one for a unit, and claims. Then the resurrection
-- bots, which go there.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, COMMANDER = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.COMMANDER
local SOLAR, TANK, FACTORY = SimpleAISupport.SOLAR, SimpleAISupport.TANK, SimpleAISupport.FACTORY
local WRECK, HEAP, TREE, ROCK = SimpleAISupport.WRECK, SimpleAISupport.HEAP, SimpleAISupport.TREE, SimpleAISupport.ROCK
local FIXED_WRECK = 50 -- cannot be reclaimed
local BOT, PLANE_BUILDER, SHIP_BUILDER, HOVER_BUILDER = 60, 61, 62, 63
local MOVE, FIGHT = 10, 16
local TURN, FAR = 15, 100000

local featureDefs = table.shallowCopy(SimpleAISupport.FEATURE_DEFS)
featureDefs[FIXED_WRECK] = table.merge(featureDefs[WRECK], { reclaimable = false })

-- The constructor walks 36 elmos and reclaims (1.05 * 80 + 135) / 6 = 36.5 metal per second.
local unitDefs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
for unitDefID, fields in pairs({
	[CONSTRUCTOR] = { speed = 36, reclaimSpeed = 80 },
	[COMMANDER] = { speed = 36, reclaimSpeed = 300, isBuilder = true, customParams = { iscommander = true } },
	[BOT] = { speed = 78, reclaimSpeed = 200, isBuilder = true, canResurrect = true },
	[PLANE_BUILDER] = { speed = 36, reclaimSpeed = 80, canFly = true },
	[SHIP_BUILDER] = { speed = 36, reclaimSpeed = 80, minWaterDepth = 10, maxWaterDepth = 10e6 },
	[HOVER_BUILDER] = { speed = 36, reclaimSpeed = 80, modCategories = { hover = true, notsub = true } },
}) do
	fields.buildOptions = {}
	unitDefs[unitDefID] = SimpleAISupport.unitDef("unit" .. unitDefID, fields)
end

local function newGame(setup)
	local world = {
		teams = { [0] = "SimpleAI" },
		unitDefs = unitDefs,
		featureDefs = featureDefs,
		dials = { harvest = 1, harvestRange = 6000 },
		random = function(low)
			return low
		end,
	}
	for key, value in pairs(setup) do
		world[key] = value
	end
	local game = SimpleAISupport.load(world)
	game.gadget:Initialize()
	return game, assert(game.ai)
end

-- The whole map of 16 * 16 cells.
local function scan(ai)
	for _ = 1, 256 do
		ai.StepWrecks()
	end
end

describe("SimpleAI's map of wrecks", function()
	it("is read one cell per step, in the same order every time", function()
		local read = {}
		local _, ai = newGame({
			mapSize = 1024,
			spring = {
				GetFeaturesInRectangle = function(x1, z1, x2, z2)
					read[#read + 1] = { x1, z1, x2, z2 }
					return {}
				end,
			},
		})
		for step = 1, 6 do
			ai.StepWrecks()
			assert.are.equal(step, #read)
		end
		local first, second = { 0, 0, 512, 512 }, { 512, 0, 1024, 512 }
		assert.are.same({ first, second, { 0, 512, 512, 1024 }, { 512, 512, 1024, 1024 }, first, second }, read)
	end)

	it("takes its reads from the budget of the frame, more for a long list", function()
		local features = {}
		for featureID = 1, 30 do
			features[featureID] = { defID = TREE, x = 100, z = 100 }
		end
		local _, ai = newGame({ features = features })
		ai.queriesLeft = 50
		ai.StepWrecks()
		assert.is_near(50 - 1 - 3, ai.queriesLeft, 1e-3)
		ai.StepWrecks()
		assert.is_near(50 - 1 - 3 - 1, ai.queriesLeft, 1e-3)
	end)

	it("asks nothing about a tree or a rock but its type", function()
		local features = { [1] = { defID = TREE, x = 9, z = 9 }, [2] = { defID = ROCK, x = 9, z = 9 } }
		local game, ai = newGame({ features = features })
		ai.StepWrecks()
		assert.are.equal(1 + 2, game.featureQueries)
	end)

	it("is not read while no team harvests, not even for resurrection bots", function()
		for harvest = 0, 1 do
			local game = newGame({
				dials = { harvest = harvest, harvestRange = 6000 },
				units = {
					[1] = { defID = SOLAR, team = 0, x = 200, z = 200 },
					[2] = { defID = BOT, team = 0, x = 300, z = 200 },
					[3] = { defID = CONSTRUCTOR, team = 0, x = 200, z = 300 },
				},
				features = { [1] = { defID = WRECK, x = 100, z = 100 } },
			})
			game.run(0, 59)
			assert.are.equal(harvest > 0, game.featureQueries > 0)
		end
	end)

	-- Features at 2300, 2000 and on, 10 elmos apart: what they are, or what is left of them. Then the place of the field.
	for name, case in pairs({
		["a wreck is one"] = { { { WRECK } }, 2300 },
		["two heaps with 100 metal are one"] = { { { HEAP }, { HEAP } }, 2300 },
		["less than 100 metal is none"] = { { { HEAP, 49 }, { HEAP } }, nil },
		["what is left counts, not what there was"] = { { { WRECK, 99 } }, nil },
		["trees and rocks are none, whatever they hold"] = { { { TREE }, { ROCK, 500 }, { TREE, 500 } }, nil },
		["rocks do not add to wrecks"] = { { { HEAP }, { ROCK }, { ROCK } }, nil },
		["wrecks that cannot be reclaimed do not count"] = { { { FIXED_WRECK } }, nil },
		["the richest wreck is its place"] = { { { HEAP }, { ROCK, 900 }, { WRECK }, { HEAP } }, 2320 },
	}) do
		it("knows fields: " .. name, function()
			local features = {}
			for i, feature in ipairs(case[1]) do
				features[i] = { defID = feature[1], metal = feature[2], x = 2290 + 10 * i, z = 2000 }
			end
			local _, ai = newGame({
				units = { [1] = { defID = CONSTRUCTOR, team = 0, x = 2000, z = 2000 } },
				features = features,
			})
			scan(ai)
			assert.are.equal(case[2], (ai.BestField(0, 1, CONSTRUCTOR, FAR)))
		end)
	end
end)

describe("SimpleAI's best wreck field", function()
	local BUILDER, ALLY, ENEMY, FRIEND = 1, 2, 3, 4 -- the friend is of the same team
	local NEAR, SECOND = 2360, 3440 -- where the two fields lie, at z = 2000

	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext

	-- Four constructors at 2000, 2000 and a field for each of the pairs of metal and distance, along x.
	local function load(fields, setup)
		local features, units = {}, {}
		for i, field in ipairs(fields) do
			features[i] = { defID = WRECK, metal = field[1], x = 2000 + field[2], z = 2000 }
		end
		for unitID, teamID in pairs({ [BUILDER] = 0, [ALLY] = 2, [ENEMY] = 1, [FRIEND] = 0 }) do
			units[unitID] = { defID = CONSTRUCTOR, team = teamID, x = 2000, z = 2000 }
		end
		local world = {
			teams = { [0] = "SimpleAI", [1] = "SimpleAI", [2] = "SimpleAI" },
			allyTeams = { [2] = 0 },
			startPositions = { [0] = { x = 2000, z = 2000 }, [2] = { x = 2000, z = 2000 } },
			units = units,
			features = features,
		}
		for key, value in pairs(setup or {}) do
			world[key] = value
		end
		game, ai = newGame(world)
		scan(ai)
	end

	local function loadTwo(setup)
		load({ { 300, NEAR - 2000 }, { 300, SECOND - 2000 } }, setup)
	end

	-- The x of the field that the unit gets.
	local function best(unitID, range, unitDefID)
		unitID = unitID or BUILDER
		return (ai.BestField(game.units[unitID].team, unitID, unitDefID or CONSTRUCTOR, range or FAR))
	end

	local function claim(unitID)
		local x, _, cell = ai.BestField(game.units[unitID].team, unitID, CONSTRUCTOR, FAR)
		ai.ClaimField(unitID, cell --[[@as integer]])
		return x
	end

	-- 120 metal at 360 elmos: 120 / (10 s + 3.3 s) = 9.0 per second. 600 metal take 16.4 s of work.
	for name, case in pairs({
		["the nearer of two equal ones"] = { { { 300, 1440 }, { 300, 360 } }, 360 },
		["one with five times the metal four times as far away"] = { { { 120, 360 }, { 600, 1440 } }, 1440 }, -- 10.6
		["not one with five times the metal six times as far away"] = { { { 120, 360 }, { 600, 2160 } }, 360 }, -- 7.8
		["not more for metal above 600"] = { { { 120, 360 }, { 20000, 2160 } }, 360 },
		["one that gives just 3 metal per second"] = { { { 100, 1080 } }, 1080 }, -- 100 / (30 s + 2.7 s)
		["none that gives less"] = { { { 100, 1116 } }, nil }, -- 100 / (31 s + 2.7 s)
		["600 metal within 6,500 elmos"] = { { { 600, 6050 } }, 6050 }, -- 600 / (168 s + 16.4 s)
		["none without wrecks"] = { {}, nil },
	}) do
		it("is " .. name, function()
			load(case[1])
			assert.are.equal(case[2] and 2000 + case[2], best())
		end)
	end

	it("depends on what the unit reclaims per second, also with the unit reworks", function()
		load({ { 100, 1092 } }) -- 100 / (30.3 s + 2.7 s) = 3.02
		assert.are.equal(3092, best())
		load({ { 100, 1092 } }, { modOptions = { proposed_unit_reworks = true } }) -- 100 / (30.3 s + 3.1 s) = 2.99
		assert.is_nil(best())
		load({ { 100, 1140 } }) -- 100 / (31.7 s + 2.7 s) = 2.9
		assert.is_nil(best())
		assert.are.equal(3140, best(BUILDER, FAR, COMMANDER)) -- 100 / (31.7 s + 1.3 s) = 3.03
	end)

	it("comes with its cell and place", function()
		load({ { 300, 360 } })
		assert.are.same({ 2360, 2000, ai.CellAt(2360, 2000) }, { ai.BestField(0, BUILDER, CONSTRUCTOR, FAR) })
	end)

	it("lies within the range of the start, or of the main factory once there is one", function()
		loadTwo()
		assert.are.equal(NEAR, best(BUILDER, 360))
		assert.is_nil(best(BUILDER, 359))
		game.units[9] = { defID = FACTORY, team = 0, x = SECOND + 300, z = 2000 }
		ai.mainFactory[0] = 9
		assert.are.equal(SECOND, best(BUILDER, 300))
		assert.is_nil(best(BUILDER, 299))
	end)

	it("lies within the range of its home for a commander", function()
		loadTwo()
		ai.mainFactory[0] = FRIEND
		ai.commanderHome[0] = { x = SECOND, z = 2100 }
		assert.are.equal(SECOND, best(BUILDER, 400, COMMANDER))
		assert.are.equal(NEAR, best(BUILDER, 400))
	end)

	for name, change in pairs({
		["next to a known armed enemy"] = function()
			SimpleAISupport.know(ai, ai.CellAt(NEAR, 2000 - 512), { mobile = 100 })
		end,
		["beside a known enemy building"] = function()
			SimpleAISupport.know(ai, ai.CellAt(NEAR, 2000), { worth = 100 })
		end,
		["where an enemy destroyed a builder"] = function()
			ai.danger[0][1] = { x = NEAR, z = 1500, ends = 100 }
		end,
		["where there is an alarm"] = function()
			local army = { alarm = { x = NEAR, z = 1500, strength = 100, answerAt = 0, last = 0 } }
			ai.armies[0] = army --[[@as SimpleAIArmy]]
		end,
	}) do
		it("is not one " .. name, function()
			loadTwo()
			assert.are.equal(NEAR, best())
			change()
			assert.are.equal(SECOND, best())
		end)
	end

	it("is one that this kind of unit can get to", function()
		-- The nearer field lies in a lake.
		loadTwo({
			groundHeight = function(x, z)
				return math.abs(x - NEAR) < 200 and math.abs(z - 2000) < 200 and -50 or 50
			end,
		})
		assert.are.equal(SECOND, best())
		for _, unitDefID in ipairs({ PLANE_BUILDER, HOVER_BUILDER, SHIP_BUILDER }) do
			assert.are.equal(NEAR, best(BUILDER, FAR, unitDefID))
		end
		game.features[1] = nil
		scan(ai)
		assert.is_nil(best(BUILDER, FAR, SHIP_BUILDER))
	end)

	describe("with claims", function()
		it("is none that another unit of the same side goes to", function()
			for _, otherID in ipairs({ FRIEND, ALLY }) do
				loadTwo()
				assert.are.equal(NEAR, claim(otherID))
				assert.are.equal(SECOND, best())
				ai.ReleaseField(otherID)
				ai.ReleaseField(otherID)
				ai.ReleaseField(BUILDER) -- has none
				assert.are.equal(NEAR, best())
			end
		end)

		it("can be one that an enemy goes to", function()
			loadTwo()
			assert.are.equal(NEAR, claim(ENEMY))
			assert.are.equal(NEAR, best())
		end)

		it("leaves only the last claim of a unit", function()
			loadTwo()
			claim(FRIEND)
			ai.ClaimField(FRIEND, ai.CellAt(SECOND, 2000))
			assert.are.equal(NEAR, best())
		end)
	end)

	describe("after a visit in vain", function()
		it("is another one for that unit alone, for 5,400 frames", function()
			loadTwo()
			ai.slotFrame = 1000
			claim(BUILDER)
			ai.slotFrame = 1900
			ai.ReleaseField(BUILDER)
			assert.are.equal(SECOND, best())
			assert.are.equal(NEAR, best(FRIEND))
			ai.slotFrame = 1900 + 5399
			assert.are.equal(SECOND, best())
			ai.slotFrame = 1900 + 5400
			assert.are.equal(NEAR, best())
		end)

		it("is the same one again when it lost metal", function()
			loadTwo()
			claim(BUILDER)
			ai.slotFrame = 900
			ai.ReleaseField(BUILDER)
			game.features[1].metal = 299
			assert.are.equal(NEAR, best())
		end)

		-- It was called away, or its way is longer than the straight line, by which its time is reckoned.
		it("is the same one again while the unit is on the way", function()
			load({ { 600, 5000 } })
			for i, walked in ipairs({ 0, 1080, 1080, 100, 99 }) do
				ai.slotFrame = 900 * i
				ai.ReleaseField(BUILDER)
				game.units[BUILDER].x = game.units[BUILDER].x + walked
				assert.are.equal(walked ~= 99 and 7000 or nil, best())
				if walked ~= 99 then
					claim(BUILDER)
				end
			end
		end)

		it("is the same one again when the unit did something else since", function()
			for frames, expected in pairs({ [600] = SECOND, [601] = NEAR }) do
				loadTwo()
				claim(BUILDER)
				ai.slotFrame = 900
				ai.ReleaseField(BUILDER)
				ai.slotFrame = 900 + frames
				assert.are.equal(expected, best())
			end
		end)
	end)

	it("is read again before a unit goes there", function()
		for metal, expected in pairs({ [0] = SECOND, [99] = SECOND, [100] = NEAR }) do
			loadTwo()
			game.features[1].metal = metal
			assert.are.equal(expected, best())
		end
		-- 120 metal at 360 elmos give 9.0 per second, 600 at 1440 give 10.6
		load({ { 600, 360 }, { 600, 1440 } })
		game.features[1].metal = 120
		assert.are.equal(SECOND, best())
		game.features[2] = nil
		assert.are.equal(NEAR, best())
	end)

	it("costs one read of its cell, also when nothing changed", function()
		loadTwo()
		game.featureQueries, ai.queriesLeft = 0, 50
		best()
		assert.are.equal(4, game.featureQueries) -- the list, then type, metal and place of the wreck
		assert.is_near(50 - 1.1 - 2 * 256 / 200, ai.queriesLeft, 1e-3) -- it looks through all cells before and after
	end)

	it("costs no more than four reads when all wrecks are gone", function()
		local fields = {}
		for i = 1, 8 do
			fields[i] = { 300, 300 + 512 * (i - 1) }
		end
		load(fields)
		for i = 1, 8 do
			game.features[i] = nil
		end
		game.featureQueries = 0
		assert.is_nil(best())
		assert.are.equal(4, game.featureQueries)
	end)
end)

describe("SimpleAI's resurrection bots", function()
	local HOME, FIRST, SECOND, ENEMY = 1, 2, 3, 9
	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext

	-- One building at 2000, 2000 and two bots beside it. Fields at 3000 and 5000.
	local function load(setup)
		local world = {
			teams = { [0] = "SimpleAI", [1] = "" },
			startPositions = { [0] = { x = 2000, z = 2000 } },
			units = {
				[HOME] = { defID = SOLAR, team = 0, x = 2000, z = 2000 },
				[FIRST] = { defID = BOT, team = 0, x = 2300, z = 2000 },
			},
			features = {
				[1] = { defID = WRECK, x = 3000, z = 2000, metal = 300 },
				[2] = { defID = WRECK, x = 5000, z = 2000, metal = 300 },
			},
		}
		for key, value in pairs(setup or {}) do
			world[key] = value
		end
		game, ai = newGame(world)
		scan(ai)
	end

	-- The orders of one turn: unitID, command, x, z.
	local function turn(frame)
		local before = #game.orders
		game.run(frame, frame + TURN - 1)
		local orders = {}
		for i = before + 1, #game.orders do
			local order = game.orders[i]
			orders[i - before] = { order.unitID, order.cmdID, order.params[1], order.params[3] }
		end
		return orders
	end

	local function firstOrder()
		return assert(game.orders[1])
	end

	local AT_HOME = { { FIRST, FIGHT, 1900, 1900 } } -- the lowest roll of 100 to either side

	it("go to the best field, resurrect there, and are left alone until they are done", function()
		load()
		assert.are.same({ { FIRST, FIGHT, 3000, 2000 } }, turn(0))
		assert.are.equal(128 + 64, firstOrder().options)
		assert.are.equal(50, firstOrder().params[2])
		assert.are.same({}, turn(TURN))
		game.features[1] = nil
		game.units[FIRST].commands = 0
		assert.are.same({ { FIRST, FIGHT, 5000, 2000 } }, turn(2 * TURN))
	end)

	it("go to different fields, and leave theirs to the other one when they are lost", function()
		load()
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		-- The last unit of a team has the first visit.
		assert.are.same({ { SECOND, FIGHT, 3000, 2000 }, { FIRST, FIGHT, 5000, 2000 } }, turn(0))
		game.units[FIRST].commands = 0
		game.remove(SECOND, 1)
		assert.are.same({ { FIRST, FIGHT, 3000, 2000 } }, turn(TURN))
	end)

	it("give up a field when they are done, also without another one", function()
		load({ features = { [1] = { defID = WRECK, x = 3000, z = 2000, metal = 300 } } })
		turn(0)
		game.units[FIRST].commands = 0
		assert.are.same(AT_HOME, turn(TURN)) -- it came no closer
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		assert.are.same({ { SECOND, FIGHT, 3000, 2000 } }, turn(2 * TURN))
	end)

	it("stay with the buildings when no field is in the range of the level", function()
		load({ dials = { harvest = 1, harvestRange = 999 } })
		assert.are.same(AT_HOME, turn(0))
		load({ dials = { harvest = 1, harvestRange = 1000 } })
		assert.are.same({ { FIRST, FIGHT, 3000, 2000 } }, turn(0))
	end)

	it("walk away from an armed enemy, also from their work", function()
		load()
		turn(0)
		game.units[ENEMY] = { defID = TANK, team = 1, x = 2700, z = 2000, seenBy = { [0] = "los" } }
		assert.are.same({ { FIRST, MOVE, 1800, 2000 } }, turn(TURN))
		assert.are.same({}, turn(2 * TURN))
	end)

	it("do as before in a team that does not harvest, with a field and an enemy in sight", function()
		load({ dials = { harvest = 0, harvestRange = 6000 } })
		game.units[ENEMY] = { defID = TANK, team = 1, x = 2700, z = 2000, seenBy = { [0] = "los" } }
		assert.are.same(AT_HOME, turn(0))
		assert.are.equal(128 + 64, firstOrder().options)
		assert.are.same({}, turn(TURN))
	end)

	it("take no field before they are finished", function()
		load()
		game.units[FIRST].isBeingBuilt = true
		assert.are.same(AT_HOME, turn(0))
		game.units[FIRST].isBeingBuilt, game.units[FIRST].commands = nil, 0
		assert.are.same({ { FIRST, FIGHT, 3000, 2000 } }, turn(TURN))
	end)
end)

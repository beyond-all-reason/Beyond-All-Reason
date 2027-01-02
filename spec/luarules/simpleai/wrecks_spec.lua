-- luarules/simpleai/wrecks.lua: the map of wreck fields, the best one for a unit, and claims. Then the resurrection
-- bots, which go there.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, COMMANDER = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.COMMANDER
local SOLAR, TANK, FACTORY = SimpleAISupport.SOLAR, SimpleAISupport.TANK, SimpleAISupport.FACTORY
local WRECK, HEAP, TREE, ROCK = SimpleAISupport.WRECK, SimpleAISupport.HEAP, SimpleAISupport.TREE, SimpleAISupport.ROCK
local FIXED_WRECK = 50 -- cannot be reclaimed
local BOT, PLANE_BUILDER, SHIP_BUILDER, HOVER_BUILDER = 60, 61, 62, 63
local STOP, MOVE, REPAIR, RECLAIM, RESURRECT = 0, 10, 40, 90, 125
local META, SHIFT, CTRL, ALT = 4, 32, 64, 128
local TURN, FAR = 15, 100000
local DIALS = { harvest = 1, harvestRange = 6000, bots = 2, botRange = 6000, front = 1 }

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

---@param setup table of its dials only those that differ from DIALS
local function newGame(setup)
	local world = {
		teams = { [0] = "SimpleAI" },
		unitDefs = unitDefs,
		featureDefs = featureDefs,
		random = function(low)
			return low
		end,
	}
	for key, value in pairs(setup) do
		world[key] = value
	end
	world.dials = table.merge(table.merge(SimpleAISupport.ROUND_6_OFF, DIALS), setup.dials or {})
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

	it("is read for constructors or for resurrection bots, and not while no team sends either", function()
		for _, case in ipairs({ { 0, 0, false }, { 1, 0, true }, { 0, 6000, true } }) do
			local game = newGame({
				dials = { harvest = case[1], botRange = case[2] },
				units = {
					[1] = { defID = SOLAR, team = 0, x = 200, z = 200 },
					[2] = { defID = BOT, team = 0, x = 300, z = 200 },
					[3] = { defID = CONSTRUCTOR, team = 0, x = 200, z = 300 },
				},
				features = { [1] = { defID = WRECK, x = 100, z = 100 } },
			})
			game.run(0, 59)
			assert.are.equal(case[3], game.featureQueries > 0)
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
		game.add(9, { defID = FACTORY, team = 0, x = SECOND + 300, z = 2000 })
		assert.are.equal(SECOND, best(BUILDER, 300))
		assert.is_nil(best(BUILDER, 299))
	end)

	it("lies within the range of its home for a commander", function()
		loadTwo()
		game.add(9, { defID = FACTORY, team = 0, x = 2000, z = 2000 })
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

	it("is none that a unit of its side and its kind of movement did not get to", function()
		loadTwo({ startPositions = { [0] = { x = 7000, z = 7000 } } })
		ai.LogFailure(2, CONSTRUCTOR, NEAR, 2000, "reach")
		assert.are.equal(SECOND, best())
		assert.are.equal(NEAR, best(BUILDER, FAR, PLANE_BUILDER))
		assert.are.equal(NEAR, best(ENEMY))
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

	-- One building at 2000, 2000 and a bot beside it. Fields at 3000 and 5000. Repairs are done at 2000, 2600.
	local function load(setup)
		local world = {
			teams = { [0] = "SimpleAI", [1] = "" },
			startPositions = { [0] = { x = 2000, z = 2000 } },
			afterFile = {
				["repair.lua"] = function(newAI)
					function newAI.RepairPlace()
						return 2000, 2600
					end
				end,
			},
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
		game.resources[0].metal.stock, game.resources[0].energy.stock = 499, 1000 -- of 1000 each
	end

	-- The orders of one turn: unitID, command, x, z, options, and the radius of an area.
	local function turn(frame)
		local before = #game.orders
		game.run(frame, frame + TURN - 1)
		local orders = {}
		for i = before + 1, #game.orders do
			local order = game.orders[i]
			local x, _, z, radius = unpack(order.params)
			orders[i - before] = { order.unitID, order.cmdID, x, z, order.options, radius }
		end
		return orders
	end

	local function reclaimAt(x, unitID)
		return { unitID or FIRST, RECLAIM, x, 2000, CTRL, 400 }
	end

	-- With ALT the repairs never end by themselves.
	local GO_HOME = { { FIRST, MOVE, 2000, 2600, 0 }, { FIRST, REPAIR, 2000, 2600, ALT + SHIFT, 500 } }

	it("reclaim at the best field while metal is short, and are left alone until they are done", function()
		load()
		assert.are.same({ reclaimAt(3000) }, turn(0))
		assert.are.equal(50, assert(game.orders[1]).params[2])
		assert.are.same({}, turn(TURN))
		game.features[1] = nil
		game.units[FIRST].commands = 0
		assert.are.same({ reclaimAt(5000) }, turn(2 * TURN))
	end)

	-- Never a FIGHT order, in which the engine repairs before it touches a wreck.
	it("resurrect with metal and energy over half and reclaim the rest, and else repair", function()
		local RESURRECT_FIRST =
			{ { FIRST, RESURRECT, 3000, 2000, META, 400 }, { FIRST, RECLAIM, 3000, 2000, CTRL + SHIFT, 400 } }
		for _, case in ipairs({
			{ 499, 0, { reclaimAt(3000) } },
			{ 500, 500, RESURRECT_FIRST },
			{ 1000, 500, RESURRECT_FIRST },
			{ 500, 499, GO_HOME },
		}) do
			load()
			game.resources[0].metal.stock, game.resources[0].energy.stock = case[1], case[2]
			assert.are.same(case[3], turn(0))
		end
	end)

	it("stop reclaiming over 80% metal, but not resurrecting", function()
		load()
		turn(0)
		game.resources[0].metal.stock, game.resources[0].energy.stock = 800, 0
		assert.are.same({}, turn(TURN))
		game.resources[0].metal.stock = 801
		assert.are.same(GO_HOME, turn(2 * TURN))

		load()
		game.resources[0].metal.stock = 801
		assert.are.equal(2, #turn(0))
		game.resources[0].energy.stock = 0
		assert.are.same({}, turn(TURN)) -- at the resurrection
		game.units[FIRST].commands = 1 -- at what is left to reclaim
		assert.are.same(GO_HOME, turn(2 * TURN))
	end)

	-- 700 elmos take 269 frames.
	it("choose again 900 frames after they should have arrived, but not in the middle of a resurrection", function()
		load()
		turn(0)
		assert.are.same({}, turn(1155))
		assert.are.same({ reclaimAt(5000) }, turn(1170)) -- it came no closer to the first field
		for _, task in ipairs({ RESURRECT, REPAIR }) do
			load()
			turn(0)
			game.units[FIRST].task = task
			assert.are.same({}, turn(1170))
			game.units[FIRST].task = nil
			assert.are.same({ reclaimAt(5000) }, turn(1185))
		end
	end)

	it("go to different fields, and leave theirs to the other one when they are lost", function()
		load()
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		-- The last unit of a team has the first visit.
		assert.are.same({ reclaimAt(3000, SECOND), reclaimAt(5000) }, turn(0))
		game.units[FIRST].commands = 0
		game.remove(SECOND)
		assert.are.same({ reclaimAt(3000) }, turn(TURN))
	end)

	it("give up a field when they are done, also without another one", function()
		load({ features = { [1] = { defID = WRECK, x = 3000, z = 2000, metal = 300 } } })
		turn(0)
		game.units[FIRST].commands = 0
		assert.are.same(GO_HOME, turn(TURN)) -- it came no closer
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		assert.are.same({ reclaimAt(3000, SECOND) }, turn(2 * TURN))
	end)

	it("have a range of their own, whatever the constructors of the team do", function()
		for _, harvest in ipairs({ 0, 1 }) do
			load({ dials = { harvest = harvest, harvestRange = 0, botRange = 999 } })
			assert.are.same(GO_HOME, turn(0))
			load({ dials = { harvest = harvest, harvestRange = 0, botRange = 1000 } })
			assert.are.same({ reclaimAt(3000) }, turn(0))
		end
	end)

	it("never go to a field in a team without a range for them", function()
		load({ dials = { botRange = 0 } })
		assert.are.same(GO_HOME, turn(0))
		game.units[FIRST].commands = 0
		for frame = TURN, 20 * TURN, TURN do
			for _, order in ipairs(turn(frame)) do
				assert.are.equal(2600, order[4])
			end
		end
	end)

	describe("without a field", function()
		local function wreckAt(x)
			game.features[1] = { defID = WRECK, x = x, z = 2000, metal = 300 }
			scan(ai)
		end

		it("rest for 300 frames before they look for one again", function()
			load({ features = {} })
			assert.are.same(GO_HOME, turn(0))
			wreckAt(3000)
			game.units[FIRST].commands = 0
			for frame = TURN, 300 - TURN, TURN do
				assert.are.same({}, turn(frame))
			end
			assert.are.same({ reclaimAt(3000) }, turn(300))
		end)

		it("also leave their repairs for it after that time, but go on with them when there is still none", function()
			load({ features = {} })
			turn(0)
			assert.are.same({}, turn(300))
			wreckAt(3000)
			assert.are.same({}, turn(300 + TURN))
			assert.are.same({ reclaimAt(3000) }, turn(600))
		end)

		it("repair without a walk when they stand there already", function()
			load({ features = {} })
			game.units[FIRST].z = 2200 -- 500 away
			assert.are.same({ { FIRST, REPAIR, 2000, 2600, ALT, 500 } }, turn(0))
		end)

		it("go to another repair place when the first one is gone, but not for a small step", function()
			for x, orders in pairs({ [2250] = 0, [2251] = 2 }) do
				load({ features = {} })
				turn(0)
				ai.RepairPlace = function()
					return x, 2600
				end
				assert.are.same({}, turn(300 - TURN))
				assert.are.equal(orders, #turn(300))
			end
		end)

		it("wait for a frame with queries left to look for one", function()
			load()
			ai.slotTeamID, ai.queriesLeft = 0, 0
			ai.VisitResurrector(FIRST, BOT, 0)
			assert.are.same({}, game.orders)
			ai.queriesLeft = 1
			ai.VisitResurrector(FIRST, BOT, 0)
			assert.are.equal(1, #game.orders)
		end)
	end)

	it("only repair when the team wants so many for that, and go to fields again when it wants fewer", function()
		load()
		local wanted = 1
		ai.MendersWanted = function()
			return wanted
		end
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		local orders = turn(0)
		assert.are.same({ [SECOND] = 0 }, ai.menders) -- the last unit of a team has the first visit
		assert.are.same({ SECOND, REPAIR }, { orders[2][1], orders[2][2] })
		assert.are.same(reclaimAt(3000), orders[3])
		game.units[FIRST].task = RECLAIM
		game.units[SECOND].x, game.units[SECOND].z, game.units[SECOND].commands = 2000, 2600, 1 -- it has arrived
		for frame = TURN, 600, TURN do
			assert.are.same({}, turn(frame))
		end

		game.units[FIRST].commands, game.units[FIRST].task = 0, nil -- done with its field, but the other one repairs already
		game.features[1] = nil
		assert.are.same({ reclaimAt(5000) }, turn(615))
		game.remove(SECOND)
		assert.are.same({}, ai.menders)
		game.units[FIRST].commands = 0
		assert.are.same(GO_HOME, turn(630)) -- in its place
		wanted, game.units[FIRST].x = 0, 2500 -- closer to the field than before, else it would avoid it
		assert.are.same({ reclaimAt(5000) }, turn(930))
		assert.are.same({}, ai.menders)
	end)

	it("walk away from an armed enemy, also from their work, and leave the field to others", function()
		load()
		turn(0)
		game.units[ENEMY] = { defID = TANK, team = 1, x = 2700, z = 2000, seenBy = { [0] = "los" } }
		assert.are.same({ { FIRST, MOVE, 1800, 2000, 0 } }, turn(TURN))
		assert.are.same({}, turn(2 * TURN))
		game.units[ENEMY] = nil
		game.units[SECOND] = { defID = BOT, team = 0, x = 2300, z = 2000 }
		assert.are.same({ reclaimAt(3000, SECOND) }, turn(3 * TURN))
	end)

	it("get no order before they are finished", function()
		load()
		game.units[FIRST].isBeingBuilt = true
		assert.are.same({}, turn(0))
		game.units[FIRST].isBeingBuilt = nil
		assert.are.same({ reclaimAt(3000) }, turn(TURN))
	end)
end)

describe("A unit on its way to wrecks for SimpleAI", function()
	local UNIT = 1

	-- Visits a unit with such an order in every turn, after work(its entry in the world, frame).
	---@return integer? frame in which it was stopped, up to 600
	---@return SimpleAIContext ai
	---@return number? x of the field that it would take next
	local function visit(defID, cmdID, work)
		local game, ai = newGame({
			startPositions = { [0] = { x = 2000, z = 2000 } },
			units = { [UNIT] = { defID = defID, team = 0, x = 2000, z = 2000 } },
			features = {
				[1] = { defID = WRECK, x = 2400, z = 2000, metal = 300 },
				[2] = { defID = WRECK, x = 3400, z = 2000, metal = 300 },
			},
		})
		scan(ai)
		local x, z, cell = ai.BestField(0, UNIT, defID, FAR)
		assert.are.equal(2400, x)
		ai.ClaimField(UNIT, cell --[[@as integer]])
		ai.areaWorkEnds[UNIT] = 2000
		game.env.Spring.GiveOrderToUnit(UNIT, cmdID, { x, 50, z, 400 }, 0)
		for frame = 0, 600, TURN do
			game.frame, ai.slotFrame = frame, frame
			if work then
				work(game.units[UNIT], frame)
			end
			ai.ReleaseStuckBuilder(UNIT)
			local last = game.orders[#game.orders]
			if last.cmdID == STOP then
				return frame, ai, (ai.BestField(0, UNIT, defID, FAR))
			end
		end
		return nil, ai
	end

	for name, unit in pairs({
		["constructor"] = { CONSTRUCTOR, RECLAIM },
		["bot that reclaims"] = { BOT, RECLAIM },
		["bot that resurrects"] = { BOT, RESURRECT },
	}) do
		it("gives its field up after 300 frames without a step or work, and avoids it, as a " .. name, function()
			local frame, ai, nextX = visit(unit[1], unit[2])
			assert.are.equal(300, frame)
			assert.are.equal(3400, nextX)
			assert.is_nil(ai.areaWorkEnds[UNIT])
			ai.slotFrame = 300 + 5400
			assert.are.equal(2400, (ai.BestField(0, UNIT, unit[1], FAR)))
		end)

		it("goes on while it works or walks, as a " .. name, function()
			local function work(world)
				world.task = unit[2]
			end
			local function walk(world)
				world.x = world.x + 5 -- 65 in 195 frames
			end
			assert.is_nil((visit(unit[1], unit[2], work)))
			assert.is_nil((visit(unit[1], unit[2], walk)))
		end)

		it("counts from its last work, as a " .. name, function()
			assert.are.equal(450, (visit(unit[1], unit[2], function(world, frame)
				world.task = frame < 150 and unit[2] or nil
			end)))
		end)
	end

	it("takes another field at once, as a bot", function()
		local game, ai = newGame({
			startPositions = { [0] = { x = 2000, z = 2000 } },
			units = { [UNIT] = { defID = BOT, team = 0, x = 2000, z = 2000 } },
			features = {
				[1] = { defID = WRECK, x = 2400, z = 2000, metal = 300 },
				[2] = { defID = WRECK, x = 3400, z = 2000, metal = 300 },
			},
		})
		game.resources[0].metal.stock = 0
		scan(ai)
		game.run(0, 330)
		local given = {}
		for i, order in ipairs(game.orders) do
			given[i] = { order.cmdID, order.params[1] }
		end
		assert.are.same({ { RECLAIM, 2400 }, { STOP, 0 }, { RECLAIM, 3400 } }, given)
	end)
end)

describe("The metal in the fields of SimpleAI's resurrection bots", function()
	local BASE, ALLY_BASE, ENEMY_BASE = 1, 2, 3

	-- Fields of 300 metal at 3000 and 600 at 5000. The two teams of one side have their factories at 2000.
	local function load(dials)
		local game, ai = newGame({
			teams = { [0] = "SimpleAI", [1] = "SimpleAI", [2] = "SimpleAI" },
			allyTeams = { [2] = 0 },
			dials = dials,
			units = {
				[BASE] = { defID = FACTORY, team = 0, x = 2000, z = 2000 },
				[ALLY_BASE] = { defID = FACTORY, team = 2, x = 2000, z = 2000 },
				[ENEMY_BASE] = { defID = FACTORY, team = 1, x = 2000, z = 2000 },
			},
			features = {
				[1] = { defID = WRECK, x = 3000, z = 2000, metal = 300 },
				[2] = { defID = WRECK, x = 5000, z = 2000, metal = 600 },
			},
		})
		return game, ai
	end

	-- After a reading of the whole map, which the first step of the next one ends.
	local function read(ai)
		scan(ai)
		ai.StepWrecks()
	end

	it("is shared between the teams of a side, but not with the enemy", function()
		local game, ai = load()
		assert.are.equal(0, ai.FieldMetal(0))
		read(ai)
		assert.are.same({ 450, 900, 450 }, { ai.FieldMetal(0), ai.FieldMetal(1), ai.FieldMetal(2) })
		game.remove(ALLY_BASE)
		assert.are.equal(900, ai.FieldMetal(0)) -- the ally can build no bots
		game.features[2] = nil
		read(ai)
		read(ai)
		assert.are.same({ 300, 300, 0 }, { ai.FieldMetal(0), ai.FieldMetal(1), ai.FieldMetal(2) })
	end)

	it("leaves out allies that send no bots, by either dial", function()
		for _, dial in ipairs({ "bots", "botRange" }) do
			local _, ai = load()
			ai.levelOf[2] = table.merge(ai.levelOf[2], { [dial] = 0 })
			read(ai)
			assert.are.equal(900, ai.FieldMetal(0))
		end
	end)

	it("counts none beyond their range", function()
		for range, metal in pairs({ [999] = 0, [1000] = 150, [2999] = 150, [3000] = 450 }) do
			local _, ai = load({ botRange = range })
			read(ai)
			assert.are.equal(metal, ai.FieldMetal(0))
		end
	end)

	it("counts none where they may not go", function()
		local _, ai = load()
		SimpleAISupport.know(ai, ai.CellAt(5000, 2000), { mobile = 100 })
		read(ai)
		assert.are.equal(150, ai.FieldMetal(0))
	end)
end)

-- luarules/simpleai/places.lua: the gun turret before an extractor far from the base, with the dial `outposts`, and beside which
-- factory the next turret for construction belongs. posts_spec.lua tests all other posts for guns.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR, TANK = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK
local MEX, FACTORY, NANO_TURRET = SimpleAISupport.MEX, SimpleAISupport.FACTORY, SimpleAISupport.NANO_TURRET
local GUN = SimpleAISupport.TURRET -- its range is 300 and its strength 200
local TEAM, ENEMY = 0, 1
local BUILDER, OTHER_BUILDER = 1, 2
local MAIN, SECOND = 11, 12
local NO_GUN = { baseTurrets = 0 }

local DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
DEFS[NANO_TURRET] = table.merge(DEFS[NANO_TURRET], { metalCost = 1000 }) -- stands alone

---@class SimpleAIOutpostGame : SimpleAISpecGame
---@field ai SimpleAIContext

---A constructor of TEAM at 6000, 4000, whose turn it is, and buildings: defID, x, z. Their unitIDs count from 11. The enemy is
---in the east.
---@param setup table?
---@return SimpleAIOutpostGame
local function load(buildings, setup)
	setup = setup or {}
	local game = SimpleAISupport.load(table.merge({
		teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
		unitDefs = DEFS,
		metalSpots = {},
		units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 6000, z = 4000, commands = 1 } },
		mapSize = 16384,
	}, table.merge(setup, { dials = table.merge({ outposts = 0.5 }, table.merge(NO_GUN, setup.dials or {})) })))
	---@cast game SimpleAIOutpostGame
	game.gadget:Initialize()
	function game.ai.EnemySide()
		return 1, 1, 0
	end
	game.ai.slotTeamID = TEAM
	for i, building in ipairs(buildings) do
		game.add(10 + i, { defID = building[1], team = TEAM, x = building[2], z = building[3], facing = 3 })
	end
	return game
end

-- Fourteen extractors in the base, and the others, whose unitIDs count from 26.
local function withBase(...)
	local buildings = { { FACTORY, 4000, 4000 } }
	for i = 1, 14 do
		buildings[#buildings + 1] = { MEX, 3300 + 200 * (i % 2), 3350 + 80 * i }
	end
	table.append(buildings, { ... })
	return buildings
end

---@return any post x, z, nil for none
local function postOf(game, extractor)
	game.ai.queriesLeft = 100
	local post = game.ai.OutpostPost(TEAM, BUILDER, GUN, extractor)
	return post and { post.x, post.z }
end

---The whole search of the builder.
---@return boolean? isPlaced
---@return number? x
---@return number? z
local function place(game, building, factoryID, post)
	for _ = 1, 40 do
		game.ai.queriesLeft = 100
		local _, isPlaced, x, z = game.ai.SimpleBuildOrder(BUILDER, building, nil, { factoryID }, post)
		if isPlaced or not game.ai.searchRing[BUILDER] then
			return isPlaced, x, z
		end
	end
	error("the search does not end")
end

describe("SimpleAI's gun before an outer extractor", function()
	local NEAR, FAR = { MEX, 6200, 4000 }, { MEX, 7000, 5000 }

	it("stands 200 from it towards the enemy", function()
		local game = load(withBase(NEAR, FAR))
		assert.are.same({ 6400, 4000 }, postOf(game))
		assert.are.same({ 7200, 5000 }, postOf(game, { x = 7000, z = 5000 })) -- of the one that is asked for
		local post = game.ai.OutpostPost(TEAM, BUILDER, GUN)
		local _, isPlaced, x, z = game.ai.SimpleBuildOrder(BUILDER, GUN, nil, nil, post)
		assert.are.same({ true, 6400, 4000 }, { isPlaced, x, z })
	end)

	it("keeps to the enemy's side and to its range where that place is taken", function()
		for _, isBlocked in ipairs({
			function(x, z)
				return (x - 6400) ^ 2 + (z - 4000) ^ 2 < 120 ^ 2
			end,
			function(x)
				return x > 6350
			end,
			function(x)
				return x > 6210
			end,
		}) do
			local game = load(withBase(NEAR, FAR), {
				isBlockedAt = function(_, x, z)
					return isBlocked(x, z)
				end,
			})
			local isPlaced, x, z = place(game, GUN, nil, game.ai.OutpostPost(TEAM, BUILDER, GUN))
			assert.are.equal(not isBlocked(6300, 4100), isPlaced or false)
			if isPlaced and x and z then
				local distance = math.sqrt((x - 6200) ^ 2 + (z - 4000) ^ 2)
				assert.is_true(distance >= 140 and distance <= 300 and x - 6200 >= 0.4 * distance)
			else
				assert.are.same({ 7200, 5000 }, postOf(game)) -- for a while, as at every post
			end
		end
	end)

	it("keeps to its range, to 330 at most, and apart from other guns", function()
		for _, case in ipairs({ { 180, 0, 0, 180 }, { 600, 100, 0, 330 }, { 600, 340, 0 }, { 800, 0, 690, 330 } }) do
			local range, blocked, other, most = case[1], case[2], case[3], case[4]
			local game = load(withBase(NEAR), {
				isBlockedAt = function(_, x, z)
					local distance = math.sqrt((x - 6200) ^ 2 + (z - 4000) ^ 2)
					return distance < blocked or (range == 180 and math.abs(x - 6380) < 20 and z == 4000)
				end,
			})
			game.ai.groundRange[GUN] = range
			game.add(30, { defID = MEX, team = TEAM, x = 3900, z = 3200 })
			if other > 0 then
				game.add(31, { defID = GUN, team = TEAM, x = 6200 + other, z = 4000 })
			end
			local post = assert(game.ai.OutpostPost(TEAM, BUILDER, GUN))
			assert.are.equal(6200 + math.min(range, 200), post.x)
			local isPlaced, x, z = place(game, GUN, nil, post)
			if isPlaced and x and z then
				assert.is_true((x - 6200) ^ 2 + (z - 4000) ^ 2 <= (most or 0) ^ 2)
				assert.is_true(other == 0 or math.sqrt((x - 6200 - other) ^ 2 + (z - 4000) ^ 2) >= 600)
			else
				assert.is_true(most == nil or other > 0 or range == 180)
			end
		end
	end)

	it("stays closed where it found no place, also when the enemy turns out to be elsewhere", function()
		local game = load(withBase(NEAR, FAR))
		game.ai.ClosePost(assert(game.ai.OutpostPost(TEAM, BUILDER, GUN)))
		function game.ai.EnemySide()
			return 0, 0, 1
		end
		assert.are.same({ 7000, 5200 }, postOf(game))
	end)

	it("is one for so many outer extractors as the dial says", function()
		local guarded = { GUN, 6400, 4100 }
		assert.is_nil(postOf(load(withBase(NEAR, FAR, guarded))))
		assert.is_not_nil(postOf(load(withBase(NEAR, FAR, { MEX, 7400, 3000 }, guarded))))
		assert.is_not_nil(postOf(load(withBase(NEAR, FAR, guarded), { dials = { outposts = 1 } })))
		assert.is_nil(postOf(load(withBase(NEAR, FAR, { MEX, 7400, 3000 }), { dials = { outposts = 0 } })))
		local game = load(withBase(NEAR, FAR, { MEX, 7020, 5000 }), { dials = { outposts = 0 } })
		game.remove(28, ENEMY)
		assert.is_nil(postOf(game))
	end)

	it("counts one that a builder is on the way to", function()
		local game = load(withBase(NEAR, FAR))
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "outpost", 1, GUN, nil, 6400, 4000, 0)
		assert.is_nil(postOf(game))
	end)

	it("is always one where the side lost an extractor before", function()
		local game = load(withBase(NEAR, FAR, { GUN, 6400, 4100 }, { MEX, 7020, 5000 }))
		game.remove(29, ENEMY)
		assert.are.same({ 7200, 5000 }, postOf(game))
		game = load(withBase(NEAR, FAR, { GUN, 6400, 4100 }, { MEX, 7020, 5000 }))
		game.remove(29) -- replaced, or given up
		assert.is_nil(postOf(game))
		game = load({ { FACTORY, 4000, 4000 }, NEAR, FAR, { MEX, 7020, 5000 } }) -- with few extractors too
		game.remove(14, ENEMY)
		assert.are.same({ 7200, 5000 }, postOf(game))
	end)

	it("waits for sixteen extractors, and is for those more than 1000 from the main factory", function()
		assert.is_nil(postOf(load(withBase(NEAR))))
		assert.is_nil(postOf(load(withBase({ MEX, 4990, 4000 }, { MEX, 4900, 4200 }))))
		assert.is_not_nil(postOf(load(withBase({ MEX, 5010, 4000 }, { MEX, 4900, 4200 }))))
	end)

	it("is for builders within 1500, and for no commander", function()
		for x, expected in pairs({ [4710] = true, [4690] = false }) do -- of NEAR
			local game = load(withBase(NEAR, FAR))
			game.units[BUILDER].x = x
			assert.are.equal(expected, postOf(game) ~= nil)
		end
		local game = load(withBase(NEAR, FAR))
		game.units[BUILDER].defID = COMMANDER
		assert.is_nil(postOf(game))
	end)

	it("does not need a safe place, but one that no stronger enemy is known at", function()
		local game = load(withBase(NEAR, FAR))
		game.ai.danger[0][1] = { x = 6400, z = 4000, ends = 100 }
		assert.are.same({ 6400, 4000 }, postOf(game))
		for strength, expected in pairs({ [200] = 6400, [201] = 7200 }) do
			game = load(withBase(NEAR, FAR))
			-- The cells around the first post do not touch the second one.
			SimpleAISupport.know(game.ai, game.ai.CellAt(6000, 3700), { mobile = strength }, TEAM)
			assert.are.equal(expected, assert(postOf(game))[1])
		end
	end)

	it("may be there when allied units hold it against them", function()
		for cover, expected in pairs({ [0] = 7200, [1.5] = 6400 }) do
			local game = load(withBase(NEAR, FAR), {
				dials = { cover = cover },
				afterFile = {
					["army.lua"] = function(ai)
						function ai.IsCovered()
							return true
						end
					end,
				},
			})
			SimpleAISupport.know(game.ai, game.ai.CellAt(6000, 3700), { mobile = 900 }, TEAM)
			assert.are.equal(expected, assert(postOf(game))[1])
		end
	end)

	it("is not where the builder or one like it cannot get to, nor where the gun does not fit", function()
		local game = load(withBase(NEAR, FAR))
		game.ai.LogFailure(TEAM, CONSTRUCTOR, 6400, 4000, "reach")
		assert.are.same({ 7200, 5000 }, postOf(game))
		game = load(withBase(NEAR, FAR))
		game.ai.LogFailure(TEAM, GUN, 6400, 4000, "room")
		assert.are.same({ 7200, 5000 }, postOf(game))
		game = load(withBase(NEAR, FAR), { cliffs = { { 6250, 3800, 6600, 4200 } } })
		assert.are.same({ 7200, 5000 }, postOf(game))
		game = load(withBase(NEAR, FAR), {
			unitDefs = table.merge(DEFS, { [GUN] = table.merge(DEFS[GUN], { maxWaterDepth = 0 }) }),
			groundHeight = function(x, z)
				return x > 6300 and z < 4300 and -60 or 50
			end,
		})
		assert.are.same({ 7200, 5000 }, postOf(game))
	end)
end)

describe("SimpleAI's next turret for construction", function()
	-- Reaches 400, so it belongs to a factory within 370.
	local function turretsAt(count, x)
		local turrets = {}
		for i = 1, count do
			turrets[i] = { NANO_TURRET, x + 100, 3800 + 80 * i }
		end
		return turrets
	end

	local function loadFactories(atMain, atSecond, setup)
		local buildings = { { FACTORY, 4000, 4000 }, { FACTORY, 7000, 4000 } }
		table.append(buildings, turretsAt(atMain, 4000))
		table.append(buildings, turretsAt(atSecond, 7000))
		return load(buildings, setup)
	end

	it("is for the factory with the fewest in reach, the main one of several, four for each at most", function()
		for _, case in ipairs({ { 0, 0, MAIN }, { 1, 0, SECOND }, { 1, 1, MAIN }, { 2, 3, MAIN }, { 4, 3, SECOND } }) do
			assert.are.equal(case[3], loadFactories(case[1], case[2]).ai.NanoFactory(TEAM, 4))
		end
		local game = loadFactories(0, 0)
		game.ai.mainFactory[TEAM] = SECOND
		assert.are.equal(SECOND, game.ai.NanoFactory(TEAM, 4))
		assert.is_nil(loadFactories(4, 4).ai.NanoFactory(TEAM, 4))
		assert.are.equal(MAIN, loadFactories(4, 4).ai.NanoFactory(TEAM, 5))
		assert.is_nil(load({}).ai.NanoFactory(TEAM, 4))
	end)

	it("counts those on their way, and only those in reach", function()
		local game = loadFactories(0, 0)
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "nano", 1, NANO_TURRET, nil, 4200, 4000, 0)
		assert.are.equal(SECOND, game.ai.NanoFactory(TEAM, 4))
		for x, expected in pairs({ [4360] = SECOND, [4380] = MAIN }) do
			game = load({ { FACTORY, 4000, 4000 }, { FACTORY, 7000, 4000 }, { NANO_TURRET, x, 4000 } })
			assert.are.equal(expected, game.ai.NanoFactory(TEAM, 4))
		end
	end)

	it("is for each of two factories side by side, as a turret counts for the nearest one only", function()
		local buildings = { { FACTORY, 4000, 4000 }, { FACTORY, 4200, 4000 } }
		table.append(buildings, turretsAt(4, 3800))
		assert.are.equal(SECOND, load(buildings).ai.NanoFactory(TEAM, 4))
		table.append(buildings, turretsAt(4, 4200))
		assert.is_nil(load(buildings).ai.NanoFactory(TEAM, 4))
	end)

	it("is not for a factory under construction", function()
		local game = loadFactories(1, 0)
		game.units[SECOND].isBeingBuilt = true
		assert.are.equal(MAIN, game.ai.NanoFactory(TEAM, 4))
	end)

	it("stands beside that factory, wherever its builder and the main one are", function()
		for _, metalCost in ipairs({ 210, 1000 }) do -- in a block, and alone
			local defs =
				table.merge(DEFS, { [NANO_TURRET] = table.merge(DEFS[NANO_TURRET], { metalCost = metalCost }) })
			local game = loadFactories(0, 0, { unitDefs = defs })
			game.units[BUILDER].x = 4200
			for i = 1, 2 do
				local _, x, z = place(game, NANO_TURRET, SECOND)
				assert.is_true(x and z and (x - 7000) ^ 2 + (z - 4000) ^ 2 <= 370 ^ 2)
				---@cast x number
				---@cast z number
				local block = game.ai.teams[TEAM].blocks[1]
				assert.are.equal(metalCost == 210, block ~= nil)
				assert.is_true(not block or i == 1 or #game.ai.teams[TEAM].blocks == 1) -- the same one again
				game.add(50 + #game.orders, { defID = NANO_TURRET, team = TEAM, x = x, z = z })
			end
			local _, x = place(game, NANO_TURRET, MAIN)
			assert.is_true(x and math.abs(x - 4000) <= 370)
		end
	end)

	it("is for another factory for 900 frames after none found a place beside this one", function()
		local game = loadFactories(1, 0, {
			isBlockedAt = function(_, x)
				return x > 6000
			end,
		})
		assert.is_falsy(place(game, NANO_TURRET, game.ai.NanoFactory(TEAM, 4)))
		assert.are.equal(MAIN, game.ai.NanoFactory(TEAM, 4))
		game.ai.slotFrame = 900
		assert.are.equal(SECOND, game.ai.NanoFactory(TEAM, 4))
	end)

	it("is looked for beside the same factory in all visits of a search", function()
		local game = loadFactories(0, 0, {
			isBlockedAt = function(_, x)
				return x > 6000
			end,
		})
		for i = 0, 99 do -- to ask about the sides of all takes more than one visit
			local x, z = 6750 + 50 * (i % 10), 3750 + 50 * math.floor(i / 10)
			game.add(100 + i, { defID = SimpleAISupport.RADAR, team = TEAM, x = x, z = z })
		end
		game.ai.queriesLeft = 100
		assert.is_false((game.ai.SimpleBuildOrder(BUILDER, NANO_TURRET, nil, { SECOND })))
		assert.is_not_nil(game.ai.searchRing[BUILDER])
		assert.is_falsy(place(game, NANO_TURRET, MAIN))
		assert.are.equal(MAIN, game.ai.NanoFactory(TEAM, 4))
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "nano", 1, NANO_TURRET, nil, 4200, 4000, 0)
		assert.are.equal(MAIN, game.ai.NanoFactory(TEAM, 4)) -- as the other one had no room
	end)
end)

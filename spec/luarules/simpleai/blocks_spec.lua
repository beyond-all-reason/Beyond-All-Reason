-- luarules/simpleai/blocks.lua, and what places.lua does for it: buildings of one type side by side. fixed_types_spec.lua
-- tells which types have blocks.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR, TANK = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK
local WIND, SOLAR, CONVERTER = SimpleAISupport.WIND, SimpleAISupport.SOLAR, SimpleAISupport.CONVERTER
local NANO_TURRET, RADAR, FACTORY = SimpleAISupport.NANO_TURRET, SimpleAISupport.RADAR, SimpleAISupport.FACTORY
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
local EAST, WEST = 1, 3 -- facings

-- WIND, CONVERTER and NANO_TURRET cover 48 x 48 elmos, FACTORY 96 x 96, SOLAR and RADAR 32 x 32.
local DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
for _, unitDefID in ipairs({ WIND, CONVERTER, NANO_TURRET }) do
	DEFS[unitDefID] = table.merge(DEFS[unitDefID], { xsize = 6, zsize = 6 })
end
DEFS[FACTORY] = table.merge(DEFS[FACTORY], { xsize = 12, zsize = 12 })

---@class SimpleAIBlockGame : SimpleAISpecGame
---@field ai SimpleAIContext
---@field tests { [1]: number, [2]: number }[] x and z of the places that the engine was asked about

---Two constructors of TEAM, whose turn it is, and what stands there: defID, x, z, facing, team. Their unitIDs count from 11.
---@param setup table?
---@param buildings table[]?
---@return SimpleAIBlockGame game
local function newGame(setup, buildings)
	setup = setup or {}
	local isBlockedAt, tests = setup.isBlockedAt, {}
	local fields = table.merge({
		teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "" },
		allyTeams = { [TEAM] = 0, [ALLY] = 0, [ENEMY] = 1 },
		unitDefs = DEFS,
		metalSpots = {},
		buildingsBlock = true,
		units = {
			[BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000, commands = 1 },
			[OTHER_BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000, commands = 1 },
		},
	}, setup)
	function fields.isBlockedAt(unitDefID, x, z)
		tests[#tests + 1] = { x, z }
		return isBlockedAt ~= nil and isBlockedAt(unitDefID, x, z)
	end
	local game = SimpleAISupport.load(fields) --[[@as SimpleAIBlockGame]]
	game.tests = tests
	game.gadget:Initialize()
	game.ai.EnemySide = function()
		local side = setup.side or { 0, 0, 1 }
		return side[1], side[2], side[3]
	end
	game.ai.slotTeamID = TEAM
	for i, building in ipairs(buildings or { { RADAR, 4000, 4000 } }) do
		local defID, x, z, facing, team = unpack(building, 1, 5)
		game.add(10 + i, { defID = defID, team = team or TEAM, x = x, z = z, facing = facing or 0 })
	end
	return game
end

---The place that a builder plans for the building from x, z, after so many visits at most; nil for none.
---@return any place x, z
---@return integer visits
local function plan(game, building, x, z, builderID, home)
	builderID = builderID or BUILDER
	local unit = game.units[builderID]
	unit.x, unit.z = x or unit.x, z or unit.z
	game.ai.DropPlan(builderID)
	for visit = 1, 40 do
		game.ai.queriesLeft = 100
		local _, isPlaced, placeX, placeZ, facing = game.ai.SimpleBuildOrder(builderID, building, home)
		if isPlaced then
			assert.are.same({ placeX, 50, placeZ, facing }, game.orders[#game.orders].params)
			game.ai.SetPlan(builderID, unit.team, "energy", 20, building, nil, placeX, placeZ, facing)
			return { placeX, placeZ }, visit
		elseif not game.ai.searchRing[builderID] then
			return nil, visit
		end
	end
	error("the search does not end")
end

local nextID = 100

---Plans it and builds it at once.
---@return any place x, z, and its unitID
local function build(game, building, x, z, builderID)
	local place = assert(plan(game, building, x, z, builderID))
	nextID = nextID + 1
	game.add(nextID, { defID = building, team = TEAM, x = place[1], z = place[2] }, builderID or BUILDER)
	place[3] = nextID
	return place
end

---@param half number of the size of a building
---@return number width of what the buildings cover together
---@return number depth
local function spread(places, half)
	local left, right, top, bottom = math.huge, -math.huge, math.huge, -math.huge
	for _, place in ipairs(places) do
		left, right = math.min(left, place[1] - half), math.max(right, place[1] + half)
		top, bottom = math.min(top, place[2] - half), math.max(bottom, place[2] + half)
	end
	return right - left, bottom - top
end

---From edge to edge between a place and the only block of the team.
local function gapToBlock(game, place, half)
	local block = game.ai.teams[TEAM].blocks[1]
	return math.max(math.abs(place[1] - block.x) - block.halfX, math.abs(place[2] - block.z) - block.halfZ) - half
end

---@return integer count of tests of a place that is in the list
local function testsOf(game, places)
	local count = 0
	for _, test in ipairs(game.tests) do
		for _, place in ipairs(places) do
			count = count + (test[1] == place[1] and test[2] == place[2] and 1 or 0)
		end
	end
	return count
end

describe("A block of SimpleAI", function()
	it("is one rectangle of 3 x 2 wind generators from two builders, without a gap or an overlap", function()
		for facing, expected in pairs({ [0] = { 144, 96 }, [EAST] = { 96, 144 } }) do -- it turns with the buildings
			local game, places, isTaken = newGame({ side = { facing, facing, 1 - facing } }), {}, {}
			for i = 1, 6 do
				places[i] = build(game, WIND, 4000 + 40 * i, 4300, i % 2 == 0 and OTHER_BUILDER or BUILDER)
				local name = places[i][1] .. ", " .. places[i][2]
				assert.is_nil(isTaken[name])
				isTaken[name] = true
			end
			assert.are.same(expected, { spread(places, 24) })
			assert.are.equal(1, #game.ai.teams[TEAM].blocks)
		end
	end)

	it("is one of 2 x 2 solar collectors, converters or turrets for construction", function()
		for building, half in pairs({ [SOLAR] = 16, [CONVERTER] = 24, [NANO_TURRET] = 24 }) do
			local game, places = newGame(), {}
			for i = 1, 4 do
				places[i] = build(game, building)
			end
			assert.are.same({ 4 * half, 4 * half }, { spread(places, half) })
		end
	end)

	it("gives two builders in the same turn two places", function()
		local game = newGame()
		local first, second = plan(game, WIND), plan(game, WIND, nil, nil, OTHER_BUILDER)
		assert.are.same({ 0, 48 }, { math.abs(first[2] - second[2]), math.abs(first[1] - second[1]) })
	end)

	it("gives a builder the free place nearest to it", function()
		local game = newGame()
		build(game, WIND, 4000, 4300)
		local block = assert(game.ai.teams[TEAM].blocks[1])
		for dirX = -1, 1, 2 do
			local x = plan(game, WIND, block.x + dirX * 300, block.z + 300)[1]
			assert.are.equal(block.x + dirX * 48, x)
		end
	end)

	it("begins again with the seventh wind generator", function()
		local game, places = newGame(), {}
		for i = 1, 7 do
			places[i] = build(game, WIND, 4000, 4300)
		end
		assert.are.equal(2, #game.ai.teams[TEAM].blocks)
		assert.is_true(gapToBlock(game, places[7], 24) >= 64)
	end)

	it("has 64 around it and nothing else in it, of the team or of an ally", function()
		for _, team in ipairs({ TEAM, ALLY }) do
			local game = newGame()
			local first = build(game, WIND, 4000, 4300)
			local builder = game.units[OTHER_BUILDER]
			builder.team, game.ai.slotTeamID = team, team
			game.ai.commanderStart[ALLY] = { x = 4000, z = 4000 }
			-- Beside the only generator, where the block has its free places.
			for _, building in ipairs({ RADAR, SOLAR, NANO_TURRET }) do
				local place = plan(game, building, first[1] + 60, first[2] + 10, OTHER_BUILDER)
				if place then
					assert.is_true(gapToBlock(game, place, building == NANO_TURRET and 24 or 16) >= 64)
				end
			end
			assert.are.equal(1, #game.ai.teams[TEAM].blocks - (team == TEAM and 2 or 0))
		end
	end)

	it("of converters has 96 around it", function()
		local game = newGame()
		local first = build(game, CONVERTER, 4000, 4300)
		-- West of the first one, whose other neighbours belong into the block.
		assert.are.equal(96, gapToBlock(game, plan(game, RADAR, first[1] - 200, first[2]), 16))
		-- Another block, planned with its first place, which is the one in the west.
		assert.are.equal(96, gapToBlock(game, plan(game, WIND, first[1] - 250, first[2]), 24 + 2 * 48))
	end)

	it("gets a lost building again, but not on its wreck", function()
		local game, places = newGame(), {}
		for i = 1, 6 do
			places[i] = build(game, WIND, 4000, 4300)
		end
		local lost = places[3] --[[@as table]]
		game.remove(lost[3], ENEMY)
		game.features[1] = { defID = SimpleAISupport.WRECK, x = lost[1], z = lost[2] }
		assert.is_true(gapToBlock(game, plan(game, WIND, lost[1], lost[2]), 24) >= 64)
		game.features[1] = nil -- somebody reclaimed it
		assert.are.same({ lost[1], lost[2] }, plan(game, WIND, lost[1], lost[2]))
	end)

	it("leaves out bad ground, which it tests once", function()
		local bad = {}
		local game = newGame({
			isBlockedAt = function(_, x, z)
				return bad[1] ~= nil and x == bad[1] and z == bad[2]
			end,
		})
		local places = { build(game, WIND, 4000, 4300) }
		bad[1], bad[2] = places[1][1] + 48, places[1][2]
		for i = 2, 5 do
			places[i] = build(game, WIND, bad[1], bad[2])
			assert.are_not.same(bad, { places[i][1], places[i][2] })
		end
		assert.are.same({ 144, 96 }, { spread(places, 24) })
		assert.are.equal(1, testsOf(game, { bad }))
		assert.is_true(gapToBlock(game, plan(game, WIND, 4000, 4300), 24) >= 64)
	end)

	it("without a free place that can be built on keeps nothing free any more", function()
		local ground = { isBad = false }
		local game = newGame({
			isBlockedAt = function(unitDefID)
				return ground.isBad and unitDefID == WIND
			end,
		})
		local first = build(game, WIND, 4000, 4300)
		ground.isBad = true
		plan(game, WIND)
		plan(game, WIND)
		-- 64 from the generator itself, where the block had places.
		assert.is_true(gapToBlock(game, plan(game, RADAR, first[1] + 200, first[2]), 16) < 64)
	end)

	it("keeps its ground free for 9000 frames after the last builder that was sent to it", function()
		local game = newGame()
		local first = build(game, WIND, 4000, 4300)
		game.ai.slotFrame = 5000
		build(game, WIND, 4000, 4300)
		for frame, isFree in pairs({ [13999] = true, [14000] = false }) do
			game.ai.slotFrame = frame
			local place = plan(game, RADAR, first[1] + 200, first[2])
			assert.are.equal(isFree, gapToBlock(game, place, 16) >= 64)
		end
	end)

	it("uses no place then that has lost its gap to what was built beside it, not even after its next use", function()
		for frame, isUsed in pairs({ [8999] = true, [9000] = false }) do
			local game = newGame()
			local first = build(game, WIND, 4000, 4300)
			local block = game.ai.teams[TEAM].blocks[1] --[[@as SimpleAIBlock]]
			game.ai.slotFrame = frame
			-- One column of the block has 40 instead of 64 to this one, on the side away from the first building.
			local isLeft = first[1] < block.x
			local x = block.x + (isLeft and 1 or -1) * (block.halfX + 40 + 16)
			game.add(90, { defID = RADAR, team = TEAM, x = x, z = block.z })
			for _ = 1, 3 do
				build(game, WIND, x, block.z)
			end
			local wasUsed = false
			for unitID, unit in pairs(game.units) do
				local isNear = math.abs(unit.x - x) < 40 + 16 + 48
				wasUsed = wasUsed or (unit.defID == WIND and isNear and unitID ~= first[3])
			end
			assert.are.equal(isUsed, wasUsed)
		end
	end)

	it("knows nothing of an enemy's building in it, also when SimpleAI plays both sides", function()
		local game = newGame({ teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "SimpleAI" } })
		local first = build(game, WIND, 4000, 4300)
		local x, z = first[1] + 48, first[2]
		game.add(90, { defID = WIND, team = ENEMY, x = x, z = z })
		plan(game, WIND, x, z)
		assert.are.equal(1, testsOf(game, { { x, z } })) -- the engine refuses it, as it does everywhere
	end)

	it("keeps its places out of the lane of a factory that came later, and near the home of a commander", function()
		local game = newGame()
		local first = build(game, WIND, 4000, 4300)
		local block = game.ai.teams[TEAM].blocks[1] --[[@as SimpleAIBlock]]
		game.add(90, { defID = FACTORY, team = ALLY, x = first[1] + 48, z = block.z - 400, facing = 0 })
		for _ = 1, 2 do -- the columns beside the first one are in its lane, which is 96 wide
			local place = plan(game, WIND, first[1] + 48, first[2])
			assert.is_true(place[1] == first[1] or gapToBlock(game, place, 24) >= 64)
		end

		game = newGame()
		first = build(game, WIND, 4000, 4300)
		local home = { x = first[1] - 1490, z = first[2] } -- the range of a home is 1500
		assert.are.equal(first[1], plan(game, WIND, first[1] + 200, first[2], BUILDER, home)[1])
	end)

	it("keeps its places on the side of the shore on which the builder is", function()
		local shore = { x = math.huge }
		local game = newGame({
			groundHeight = function(x)
				return x > shore.x and -100 or 50
			end,
		})
		DEFS[WIND].maxWaterDepth = 200
		build(game, WIND, 4000, 4300)
		local block = game.ai.teams[TEAM].blocks[1] --[[@as SimpleAIBlock]]
		shore.x = block.x + 300 -- the builder has water around it, and none within its reach of the block
		game.units[BUILDER].x, game.units[BUILDER].z = block.x + 500, block.z
		game.ai.queriesLeft = 100
		local _, isPlaced, x = game.ai.SimpleBuildOrder(BUILDER, WIND)
		assert.is_true(not isPlaced or math.abs(x --[[@as number]] - block.x) > block.halfX)
	end)

	it("is for builders within 1000 of it", function()
		for distance, blocks in pairs({ [990] = 1, [1010] = 2 }) do
			local game = newGame()
			build(game, WIND, 4000, 4300)
			local block = game.ai.teams[TEAM].blocks[1] --[[@as SimpleAIBlock]]
			assert(plan(game, WIND, block.x + distance, block.z))
			assert.are.equal(blocks, #game.ai.teams[TEAM].blocks)
		end
	end)

	it("of a builder far from the base is its own, beside what the team has there", function()
		local game = newGame(nil, { { FACTORY, 4000, 4000, WEST }, { RADAR, 7000, 4000 } })
		build(game, WIND, 4000, 4300)
		local first, second = build(game, WIND, 7000, 4100), build(game, WIND, 7000, 4100)
		assert.are.same({ 0, 48 }, { math.abs(first[2] - second[2]), math.abs(first[1] - second[1]) })
		assert.is_true(math.abs(first[1] - 7000) < 200 and #game.ai.teams[TEAM].blocks == 2)
	end)

	it("of turrets for construction stands at the main factory, wherever their builder comes from", function()
		local game = newGame(nil, { { FACTORY, 4000, 4000, WEST }, { RADAR, 7000, 4000 } })
		local places = {}
		for i = 1, 4 do
			places[i] = build(game, NANO_TURRET, 7000, 4100)
			assert.is_true(math.abs(places[i][1] - 4000) <= 300 and math.abs(places[i][2] - 4000) <= 300)
		end
		assert.are.same({ 96, 96 }, { spread(places, 24) })
	end)

	-- They reach 400, so they stand up to 370 from the middle of their factory.
	it("of turrets for construction is not begun out of their reach of the main factory, nor one alone", function()
		for limit, isPlaced in pairs({ [300] = true, [500] = false }) do
			local game = newGame({
				isBlockedAt = function(_, x, z)
					return math.max(math.abs(x - 4000), math.abs(z - 4000)) < limit
				end,
			}, { { FACTORY, 4000, 4000, WEST }, { RADAR, 4000, 4250 }, { RADAR, 4000, 4700 } })
			local place = plan(game, NANO_TURRET, 4000, 4800)
			assert.are.equal(isPlaced, place ~= nil)
			if place then
				assert.is_true((place[1] - 4000) ^ 2 + (place[2] - 4000) ^ 2 <= 370 ^ 2)
			else
				assert.are.equal(0, #game.ai.teams[TEAM].blocks)
			end
		end
	end)

	it("is left where such a building or its builder failed, and where the builder cannot stand", function()
		for i, fail in ipairs({
			function() end,
			function(ai, x, z)
				ai.LogFailure(TEAM, WIND, x, z, "room")
			end,
			function(ai, x, z)
				ai.LogFailure(TEAM, CONSTRUCTOR, x, z, "reach")
			end,
			function(ai, x, z)
				function ai.CanStandNear(_, placeX, placeZ)
					return math.max(math.abs(placeX - x), math.abs(placeZ - z)) > 300
				end
			end,
		}) do
			local game = newGame(nil, { { RADAR, 4000, 4000 }, { RADAR, 4800, 4300 } })
			local first = build(game, WIND, 4000, 4300)
			for column = -1, 1 do
				for row = -1, 1 do
					fail(game.ai, first[1] + 256 * column, first[2] + 256 * row)
				end
			end
			fail(game.ai, first[1], first[2])
			local place = assert(plan(game, WIND, first[1] + 60, first[2]))
			local isBeside = math.max(math.abs(place[1] - first[1]), math.abs(place[2] - first[2])) < 256
			assert.are.equal(i == 1, isBeside)
		end
	end)

	it("of turrets for construction is left where it gets out of reach of their factory", function()
		local game = newGame({
			isBlockedAt = function(_, x)
				return x < 4200
			end,
		}, { { FACTORY, 4000, 4000, WEST }, { RADAR, 4150, 4000 } })
		for i = 1, 20 do
			local place = plan(game, NANO_TURRET, 4324, 4100)
			if not place then
				assert.is_true(i > 2)
				return
			end
			assert.is_true((place[1] - 4000) ^ 2 + (place[2] - 4000) ^ 2 <= 370 ^ 2)
			game.add(100 + i, { defID = NANO_TURRET, team = TEAM, x = place[1], z = place[2] })
		end
	end)

	it("can begin where a single building found no room", function()
		local game = newGame()
		local site, taken = game.ai.sites[11], {} ---@type any, any
		for facing = 0, 3 do
			taken[4 * WIND + facing] = 900
		end
		site.taken = taken
		plan(game, WIND, 4000, 4300)
		local block = game.ai.teams[TEAM].blocks[1] --[[@as SimpleAIBlock]]
		assert.are.equal(64, block.z - block.halfZ - 4016) -- beside the radar
	end)

	it("follows its unit types, not units that move, which the engine moves away", function()
		local game = newGame()
		local first = build(game, WIND, 4000, 4300)
		game.add(90, { defID = TANK, team = TEAM, x = first[1] + 48, z = first[2] })
		assert.are.same({ first[1] + 48, first[2] }, plan(game, WIND, first[1] + 60, first[2]))
	end)
end)

describe("A block of SimpleAI without room", function()
	it("lets the building stand alone, and is not looked for again for 900 frames", function()
		-- Between these radars is room for one wind generator with its gap, but not for two.
		local buildings = { { FACTORY, 4000, 4000, WEST } } ---@type table[]
		for column = -3, 3 do
			for row = -3, 3 do
				if column ~= 0 or row ~= 0 then
					buildings[#buildings + 1] = { RADAR, 4000 + 224 * column, 4000 + 224 * row }
				end
			end
		end
		local game = newGame({
			isBlockedAt = function(_, x, z)
				return math.max(math.abs(x - 4000), math.abs(z - 4000)) > 650
			end,
		}, buildings)
		local place, visits = plan(game, WIND, 4000, 4300)
		assert.are.equal(0, #game.ai.teams[TEAM].blocks)
		assert.is_true(place ~= nil and visits > 1)

		local _, laterVisits = plan(game, WIND, 4000, 4300)
		assert.is_true(laterVisits < visits)
		game.ai.slotFrame = 900
		_, laterVisits = plan(game, WIND, 4000, 4300)
		assert.are.equal(visits, laterVisits)
	end)

	it("changes nothing for the search of a single building", function()
		local game = newGame({
			isBlockedAt = function()
				return true
			end,
		})
		local team = game.ai.teams[TEAM]
		team.lastRing[WIND] = 1
		game.ai.queriesLeft = 100
		game.ai.SimpleBuildOrder(BUILDER, WIND)
		assert.are.equal(1, team.lastRing[WIND])
		assert.is_nil(assert(game.ai.sites[11]).taken)
	end)

	it("looks for it up to 1500 from the base only", function()
		local game = newGame({
			units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000, commands = 1 } },
			isBlockedAt = function(_, x)
				return x < 5700
			end,
		}, { { FACTORY, 4000, 4000, WEST }, { RADAR, 5300, 4000 }, { RADAR, 5900, 4000 } })
		assert.is_true(assert(plan(game, WIND, 4000, 4300))[1] >= 5700)
		assert.are.equal(0, #game.ai.teams[TEAM].blocks)
	end)
end)

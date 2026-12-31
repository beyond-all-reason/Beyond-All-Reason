-- luarules/simpleai/places.lua: where the buildings of a base go: their gaps, the lanes in front of factories, and which
-- way those face. places_spec.lua tests what the search costs.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR, TANK = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK
local SOLAR, MEX, FACTORY = SimpleAISupport.SOLAR, SimpleAISupport.MEX, SimpleAISupport.FACTORY
local SECOND_FACTORY, NANO_TURRET = SimpleAISupport.SECOND_FACTORY, SimpleAISupport.NANO_TURRET
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
local EAST, NORTH, WEST = 1, 2, 3 -- facings, 0 is south, towards +z

-- SOLAR and NANO_TURRET cover 32 x 32 elmos, and cost so much here that they stand alone. blocks_spec.lua tests the types
-- that do not. STORE wants a gap of 160, LONG covers 96 x 32, PLANT 96 x 64, T2_PLANT 144 x 144.
local STORE, LONG, PLANT, AIR_PLANT, AIR_CONSTRUCTOR, T2_PLANT = 50, 51, 52, 53, 54, 55
local DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
DEFS[SOLAR] = table.merge(DEFS[SOLAR], { metalCost = 1000 })
DEFS[NANO_TURRET] = table.merge(DEFS[NANO_TURRET], { metalCost = 1000 })
DEFS[STORE] = SimpleAISupport.unitDef("store", { isBuilding = true, deathExplosion = "blast" })
DEFS[LONG] = SimpleAISupport.unitDef("long", { isBuilding = true, xsize = 12 })
DEFS[PLANT] = SimpleAISupport.unitDef("plant", {
	isBuilding = true,
	isFactory = true,
	xsize = 12,
	zsize = 8,
	buildOptions = { CONSTRUCTOR, TANK },
})
DEFS[AIR_CONSTRUCTOR] = SimpleAISupport.unitDef("air_constructor", {
	speed = 200,
	canFly = true,
	isBuilder = true,
	buildOptions = { FACTORY, SECOND_FACTORY },
})
DEFS[AIR_PLANT] = table.merge(DEFS[PLANT], { name = "air_plant", buildOptions = { AIR_CONSTRUCTOR } })
DEFS[T2_PLANT] =
	table.merge(DEFS[PLANT], { name = "t2_plant", xsize = 18, zsize = 18, customParams = { techlevel = "2" } })
local BLASTS = { blast = { damages = { [0] = 300 }, damageAreaOfEffect = 352, customParams = {} } }

---@class SimpleAIBaseGame : SimpleAISpecGame
---@field ai SimpleAIContext
---@field side { [1]: integer, [2]: number, [3]: number } what EnemySide answers

---A constructor of TEAM, whose turn it is. The enemy is in the south.
---@param setup table?
---@return SimpleAIBaseGame game
local function newGame(setup)
	local fields = {
		teams = { [TEAM] = "SimpleAI", [ALLY] = "", [ENEMY] = "" },
		allyTeams = { [TEAM] = 0, [ALLY] = 0, [ENEMY] = 1 },
		unitDefs = DEFS,
		weaponDefNames = BLASTS,
		metalSpots = {},
		units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000 } },
	}
	for name, value in pairs(setup or {}) do
		fields[name] = value
	end
	local game = SimpleAISupport.load(fields) --[[@as SimpleAIBaseGame]]
	game.gadget:Initialize()
	game.side = { 0, 0, 1 }
	game.ai.EnemySide = function()
		return unpack(game.side)
	end
	game.ai.slotTeamID = TEAM
	return game
end

---Buildings: defID, x, z, facing, team. Their unitIDs count from 11.
local function stand(game, buildings)
	for i, building in ipairs(buildings) do
		local defID, x, z, facing, team = unpack(building, 1, 5)
		game.add(10 + i, { defID = defID, team = team or TEAM, x = x, z = z, facing = facing or 0 })
	end
end

---Where the builder places it from x, z, after so many visits at most.
---@return any place x, z, facing, nil for none
---@return integer visits
local function place(game, building, x, z, near, home, at)
	local unit = game.units[BUILDER]
	unit.x, unit.z = x or unit.x, z or unit.z
	for visit = 1, 40 do
		game.ai.queriesLeft = 100
		local isOrdered, isPlaced, placeX, placeZ, facing = game.ai.SimpleBuildOrder(BUILDER, building, home, near, at)
		if isPlaced then
			local order = game.orders[#game.orders]
			assert.are.same({ -building, placeX, placeZ, facing }, {
				order.cmdID,
				order.params[1],
				order.params[3],
				order.params[4],
			})
			return { placeX, placeZ, facing }, visit
		elseif not game.ai.searchRing[BUILDER] then
			assert.is_false(isOrdered)
			return nil, visit
		end
	end
	error("the search does not end")
end

describe("SimpleAI's gap between two buildings", function()
	-- To the east of the one that stands at 4000, 4000.
	for name, case in pairs({
		["is 48 from edge to edge"] = { SOLAR, SOLAR, x = 4080 },
		["is that of what stands when it is larger"] = { STORE, SOLAR, x = 4192 },
		["is that of the new one when it is larger"] = { SOLAR, STORE, x = 4192 },
		["counts from the long side"] = { LONG, SOLAR, x = 4112 },
		["counts from the short side of one that is turned"] = { LONG, SOLAR, facing = EAST, x = 4080 },
		["counts to the long side of the new one"] = { SOLAR, LONG, x = 4112 },
		["counts to the short side of a new one that is turned"] = { SOLAR, LONG, side = { EAST, 1, 0 }, x = 4080 },
	}) do
		it(name, function()
			local game = newGame()
			game.side = case.side or game.side
			stand(game, { { case[1], 4000, 4000, case.facing } })
			assert.are.same({ case.x, 4000, game.side[1] }, place(game, case[2], 4400, 4000))
		end)
	end

	it("holds to all others, also to those of an ally and to turrets for construction", function()
		for _, other in ipairs({ { SOLAR }, { SOLAR, ALLY }, { NANO_TURRET } }) do
			for x, expected in pairs({ [4144] = false, [4160] = true }) do -- a gap of 32 or of 48 to the next one
				local game = newGame()
				stand(game, { { SOLAR, 4000, 4000 }, { other[1], x, 4000, 0, other[2] } })
				local found = place(game, SOLAR, 4080, 3990)
				assert.are.equal(expected, found[1] == 4080 and found[2] == 4000)
			end
		end
	end)

	it("of the new building holds to those that want a smaller one", function()
		for x, expected in pairs({ [4368] = false, [4384] = true }) do -- a gap of 144 or of 160 to the next one
			local game = newGame()
			stand(game, { { SOLAR, 4000, 4000 }, { SOLAR, x, 4000 } })
			local found = place(game, STORE, 4192, 3990)
			assert.are.equal(expected, found[1] == 4192 and found[2] == 4000)
		end
	end)

	it("needs nothing of an enemy that the side does not see, also when SimpleAI plays both", function()
		for _, luaAI in ipairs({ "", "SimpleAI" }) do
			local game = newGame({ teams = { [TEAM] = "SimpleAI", [ALLY] = "", [ENEMY] = luaAI } })
			stand(game, { { SOLAR, 4000, 4000 }, { SOLAR, 4144, 4000, 0, ENEMY } })
			assert.are.same({ 4080, 4000, 0 }, place(game, SOLAR, 4080, 3990), luaAI)
		end
	end)

	it("is not kept to units, which the engine moves away", function()
		local game = newGame()
		stand(game, { { SOLAR, 4000, 4000 }, { TANK, 4080, 4010 }, { TANK, 4090, 3990, 0, ALLY } })
		assert.are.same({ 4080, 4000, 0 }, place(game, SOLAR, 4080, 3990))
	end)

	it("follows what comes and goes, also with the same unitID", function()
		local game = newGame()
		stand(game, { { SOLAR, 4000, 4000 }, { SOLAR, 4144, 4000 } })
		assert.are_not.equal(4080, place(game, SOLAR, 4080, 3990)[1])
		game.remove(12, ENEMY)
		game.add(12, { defID = TANK, team = TEAM, x = 4144, z = 4000 })
		assert.are_not.equal(4080, place(game, SOLAR, 4080, 3990)[1]) -- it counts as taken for 900 frames
		game.ai.slotFrame = 900
		assert.are.same({ 4080, 4000, 0 }, place(game, SOLAR, 4080, 3990))
	end)

	it("counts what allies built before the team joined, but not what is gone since a time without a team", function()
		local game = newGame({ teams = { [TEAM] = false, [ALLY] = "", [ENEMY] = "" } })
		local ai = game.ai
		game.units[11] = { defID = SOLAR, team = TEAM, x = 4000, z = 4000 }
		game.units[12] = { defID = SOLAR, team = ALLY, x = 4144, z = 4000 }
		ai.AdoptTeam(TEAM)
		game.run(1, 1)
		assert.are_not.equal(4080, place(game, SOLAR, 4080, 3990)[1])
		ai.ReleaseTeam(TEAM)
		game.units[12] = { defID = TANK, team = ENEMY, x = 4144, z = 4000 } -- without an event
		ai.AdoptTeam(TEAM)
		game.run(16, 16)
		assert.are.same({ 4080, 4000, 0 }, place(game, SOLAR, 4080, 3990))
	end)
end)

describe("SimpleAI's search for a place", function()
	it("takes the place nearest to the builder, beside any building in the circle", function()
		local game = newGame()
		stand(game, { { SOLAR, 3900, 4000 }, { SOLAR, 4096, 4000 }, { SOLAR, 4000, 3808 } })
		assert.are.same({ 4096, 4080, 0 }, place(game, SOLAR, 4090, 4100))
		assert.are.same({ 4000, 3728, 0 }, place(game, SOLAR, 4000, 3700))
	end)

	it("stays around the base for a builder that is up to 1500 away, and around the builder beyond that", function()
		for x, expected in pairs({ [5500] = 4096, [5501] = 5520 }) do
			local game = newGame()
			-- The main factory, and a building far from it next to the builder.
			stand(game, { { FACTORY, 4000, 4000, WEST }, { SOLAR, 5600, 4000 } })
			assert.are.equal(FACTORY, game.units[game.ai.mainFactory[TEAM]].defID)
			assert.are.equal(expected == 4096 and 4080 or 5520, place(game, SOLAR, x, 4000)[1])
		end
	end)

	it("begins around the start of the commander, also on open ground", function()
		local game = newGame({ units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000 } } })
		local found = place(game, SOLAR, 4900, 4000)
		assert.is_true((found[1] - 4000) ^ 2 + (found[2] - 4000) ^ 2 <= 600 ^ 2)
		assert.is_true(found[1] > 4500)
	end)

	it("begins up to 600 from the start while there is no factory, next to the last extractor", function()
		for factoryDefID, isThere in pairs({ [FACTORY] = false, [SOLAR] = true }) do
			local game = newGame({ units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000 } } })
			stand(game, { { MEX, 4000, 4096 }, { MEX, 4500, 4000 }, { factoryDefID, 4000, 3900, WEST } })
			assert.are.equal(isThere, assert(place(game, SOLAR, 4560, 4000))[1] >= 4400)
		end
	end)

	it("takes open ground beside a builder that is alone, for a commander in the first circle", function()
		for defID, expected in pairs({ [CONSTRUCTOR] = 4, [COMMANDER] = 1 }) do -- visits of 5 circles
			local game = newGame({ units = { [BUILDER] = { defID = defID, team = TEAM, x = 1000, z = 1000 } } })
			local found, visits = place(game, SOLAR, 5000, 5000)
			assert.are.equal(expected, visits)
			assert.is_true(math.abs(found[1] - 5000) < 100 and math.abs(found[2] - 5000) < 100)
		end
	end)

	it("goes to a building of the team, however close the constructor is to another place", function()
		local game = newGame({ units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 } } })
		stand(game, { { SOLAR, 1000, 3000 } })
		local found, visits = place(game, SOLAR)
		assert.is_true(visits < 4 and found[2] > 2800)
	end)

	it("tests no open ground around a base with more buildings", function()
		local tests = 0
		local game = newGame({
			isBlockedAt = function(_, x)
				tests = tests + 1
				return x < 5000 -- all but the last one
			end,
		})
		local buildings = { { FACTORY, 4000, 4000, WEST } } ---@type table[]
		for i = 1, 8 do
			buildings[i + 1] = { SOLAR, 4000 + 80 * (i % 2), 3760 + 60 * i }
		end
		buildings[10] = { SOLAR, 5440, 4000 }
		stand(game, buildings)
		assert.are.same({ 5360, 4000, 0 }, place(game, SOLAR, 5000, 4000))
		assert.is_true(tests <= 4 * #buildings) -- the sides of the buildings
	end)

	it("skips a place with a wreck under it, but not one with a tree", function()
		for defID, isTaken in pairs({ [SimpleAISupport.WRECK] = false, [SimpleAISupport.TREE] = true }) do
			local game = newGame({ features = { [1] = { defID = defID, x = 4080, z = 4010 } } })
			stand(game, { { SOLAR, 4000, 4000 } })
			local found = place(game, SOLAR, 4080, 4000)
			assert.are.equal(isTaken, found[1] == 4080 and found[2] == 4000)
		end
	end)

	it("begins one circle inside the one of the last success with this type, and moves in again when it can", function()
		local game = newGame()
		stand(game, {
			{ FACTORY, 4000, 4000, WEST },
			{ SOLAR, 4000, 4400 },
			{ SOLAR, 4000, 4704 },
			{ SOLAR, 4000, 5104 },
		})
		local lastRing = game.ai.teams[TEAM].lastRing
		lastRing[SOLAR] = 4
		for _, expected in ipairs({ 3, 2, 1, 1 }) do
			local found = assert(place(game, SOLAR, 4000, 5000))
			assert.are.equal(expected, lastRing[SOLAR])
			assert.is_true(found[2] - 4000 <= expected * 300 + 80)
		end
		lastRing[SOLAR] = 4
		assert.is_true(place(game, STORE, 4000, 5000)[2] < 4400) -- another type begins in the first one
	end)

	it("comes back to the inner circles when it finds nothing outside of them", function()
		local game = newGame()
		stand(game, { { FACTORY, 4000, 4000, WEST } })
		game.ai.teams[TEAM].lastRing[SOLAR] = 18
		local found, visits = place(game, SOLAR, 4000, 5000)
		assert.are.same({ 4000, 4080, 0 }, found)
		assert.are.equal(2, visits) -- 17 to 20, then from 1 on
		assert.are.equal(1, game.ai.teams[TEAM].lastRing[SOLAR])
	end)

	it("ends after all circles", function()
		-- 5 circles per visit, and one visit more as the open ground around the main factory takes more than 200 queries.
		for _, lastRing in ipairs({ 1, 12 }) do
			local game = newGame({
				isBlockedAt = function()
					return true
				end,
			})
			stand(game, { { FACTORY, 4000, 4000, WEST } })
			game.ai.teams[TEAM].lastRing[SOLAR] = lastRing
			local found, visits = place(game, SOLAR, 4000, 4400)
			assert.is_nil(found)
			assert.are.equal(5, visits)
		end
	end)

	it("places a turret for construction beside the main factory, but not in front of it", function()
		local game = newGame()
		stand(game, { { PLANT, 4000, 4000, 0 }, { SOLAR, 4000, 4900 } })
		-- The builder stands in front.
		local found = place(game, NANO_TURRET, 4000, 4300, { 11 })
		assert.are.equal(4000, found[2])
		assert.are.equal(112, math.abs(found[1] - 4000))
	end)

	it("comes back to the base from anywhere for a turret for construction, also when none fits beside it", function()
		for building, isAtBase in pairs({ [NANO_TURRET] = true, [SOLAR] = false }) do
			local game = newGame({
				isBlockedAt = function(_, x, z)
					return math.max(math.abs(x - 4000), math.abs(z - 4000)) <= 112
				end,
			})
			stand(game, { { PLANT, 4000, 4000, 0 }, { SOLAR, 3800, 4000 }, { SOLAR, 7100, 4000 } })
			local found = place(game, building, 7000, 4000, building == NANO_TURRET and { 11 } or nil)
			assert.are.equal(isAtBase, math.abs(assert(found)[1] - 4000) <= 300)
			if isAtBase then -- after the loss of the factory there is nothing to come back to
				game.remove(11, ENEMY)
				game.ai.commanderStart[TEAM] = { x = 4000, z = 4000 }
				assert.is_true(assert(place(game, building, 7000, 4000))[1] > 6900)
			end
		end
	end)
end)

describe("The lane in front of a factory of SimpleAI", function()
	-- PLANT at 4000, 4000 with its front to the east: 640 long from 4032 on, 96 wide. The place next to the solar collector
	-- that is nearest to the builder lies at 4032 along z.
	local function placeBeside(game, x)
		game.add(20, { defID = SOLAR, team = TEAM, x = x, z = 4112 })
		game.ai.mainFactory[TEAM] = 20 -- so that the search begins there
		local found = place(game, SOLAR, x, 4000)
		return found[1] == x and found[2] == 4032
	end

	for name, case in pairs({
		["is free of buildings"] = { { PLANT, 4000, 4000, EAST } },
		["is free of buildings, also that of an ally"] = { { PLANT, 4000, 4000, EAST, ALLY } },
		["is 640 long"] = { { PLANT, 4000, 4000, EAST }, x = 4688, isFree = true },
		["reaches to its end"] = { { PLANT, 4000, 4000, EAST }, x = 4672 },
		["lies on the side of its front only"] = { { PLANT, 4000, 4000, WEST }, isFree = true },
		["does not exist for aircraft"] = { { AIR_PLANT, 4000, 4000, EAST }, isFree = true },
		["is not that of an enemy"] = { { PLANT, 4000, 4000, EAST, ENEMY }, isFree = true },
	}) do
		it(name, function()
			local game = newGame()
			stand(game, { case[1] })
			assert.are.equal(case.isFree or false, placeBeside(game, case.x or 4304))
		end)
	end

	it("is kept from the plan on, of a builder of the team or of an ally, and freed with it", function()
		for _, team in ipairs({ TEAM, ALLY }) do
			local game = newGame({ teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "" } })
			game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = team, x = 4000, z = 4200, commands = 1 })
			game.ai.SetPlan(OTHER_BUILDER, team, "factory", 1, PLANT, nil, 4000, 4000, EAST)
			assert.is_false(placeBeside(game, 4304))
			game.ai.DropPlan(OTHER_BUILDER)
			game.ai.slotFrame = 900
			assert.is_true(placeBeside(game, 4304))
		end
	end)

	it("is free again once the factory is gone, also without an event for the team", function()
		for _, team in ipairs({ TEAM, ALLY }) do
			local game = newGame()
			stand(game, { { PLANT, 4000, 4000, EAST, team } })
			assert.is_false(placeBeside(game, 4304))
			game.units[11] = nil
			game.ai.slotFrame = 900
			assert.is_true(placeBeside(game, 4304))
		end
	end)

	it("goes over to the enemy with the factory", function()
		local game = newGame()
		stand(game, { { PLANT, 4000, 4000, EAST } })
		game.gadget:MetaUnitRemoved(11, PLANT, TEAM)
		game.units[11].team = ENEMY
		game.gadget:MetaUnitAdded(11, PLANT, ENEMY)
		assert.is_true(placeBeside(game, 4304))
	end)
end)

describe("A new factory of SimpleAI", function()
	-- Around the start of a commander that stands at 4000, 4000.
	local function newBase(setup)
		setup = setup or {}
		setup.units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000 } }
		return newGame(setup)
	end

	it("faces the side of the enemy", function()
		for facing, direction in pairs({ [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } }) do
			local game = newBase()
			game.side = { facing, direction[1], direction[2] }
			assert.are.equal(facing, place(game, PLANT)[3])
			assert.are.equal(facing, place(game, SOLAR)[3]) -- like all other buildings
		end
	end)

	it("faces the enemy's start box, or the other side of the map without boxes", function()
		for facing, case in pairs({
			[EAST] = { x = 1500, z = 3000 },
			[WEST] = { x = 6500, z = 3000 },
			[NORTH] = { x = 1500, z = 3000, box = { x = 2000, z = 500 } },
		}) do
			local game = SimpleAISupport.load({
				teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
				allyTeams = { [TEAM] = 0, [ENEMY] = 1 },
				unitDefs = DEFS,
				weaponDefNames = BLASTS,
				metalSpots = {},
				startBoxes = case.box and { [1] = case.box },
				units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = case.x, z = case.z } },
			}) --[[@as SimpleAIBaseGame]]
			game.gadget:Initialize()
			game.ai.slotTeamID = TEAM
			assert.are.equal(facing, assert(place(game, PLANT))[3])
		end
	end)

	-- From a start on the diagonal of the map the enemy is in the east for places with x up to z, else in the south.
	it("faces the enemy from its own place, not from that of the builder", function()
		for offset = -160, 160, 32 do
			for _, isOneSided in ipairs({ false, true }) do -- free only where the enemy is in the east
				local game = SimpleAISupport.load({
					teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
					allyTeams = { [TEAM] = 0, [ENEMY] = 1 },
					unitDefs = DEFS,
					weaponDefNames = BLASTS,
					metalSpots = {},
					units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 2000, z = 2000 } },
					isBlockedAt = isOneSided and function(_, x, z)
						return x > z
					end or nil,
				}) --[[@as SimpleAIBaseGame]]
				game.gadget:Initialize()
				game.ai.slotTeamID = TEAM
				local found = assert(place(game, PLANT, 2000 + offset, 2010))
				assert.are.equal(found[1] <= found[2] and EAST or 0, found[3])
			end
		end
	end)

	-- Where its constructor cannot stand. New bases have places up to 600 from the start.
	local function beyond(x, z)
		return function(unitDefID, atX, atZ)
			assert.are.equal(CONSTRUCTOR, unitDefID)
			return atX > (x or math.huge) or atZ > (z or math.huge)
		end
	end
	for name, case in pairs({
		["along the other axis, to the side of the enemy"] = {
			side = { EAST, 0.8, 0.6 },
			ground = beyond(3500),
			facing = 0,
		},
		["along the other axis, to that side in the north, too"] = {
			side = { EAST, 0.8, -0.6 },
			ground = beyond(3500),
			facing = NORTH,
		},
		["the other way along that axis when both are closed"] = {
			side = { EAST, 0.8, 0.6 },
			ground = beyond(3500, 3600),
			facing = NORTH,
		},
		["away from the enemy when nothing else is left"] = {
			side = { EAST, 0.8, 0.6 },
			ground = function(_, x, z)
				return x > 3500 or z ~= 4000
			end,
			facing = WEST,
		},
	}) do
		it("turns when units cannot leave it: " .. name, function()
			local game = newBase({ isImpassableAt = case.ground })
			game.side = case.side
			assert.are.equal(case.facing, assert(place(game, PLANT))[3])
		end)
	end

	-- At the only place there is. Its front lies at 4032.
	it("turns when its units cannot stand 160 or 320 in front of it", function()
		for closedFrom, expected in pairs({ [130] = 0, [200] = EAST, [290] = 0, [360] = EAST }) do
			local game = newBase({
				isBlockedAt = function(_, x, z)
					return x ~= 4000 or z ~= 4000
				end,
				isImpassableAt = function(_, x)
					return x >= 4032 + closedFrom and x <= 4032 + closedFrom + 60
				end,
			})
			game.side = { EAST, 0.8, 0.6 }
			assert.are.same({ 4000, 4000, expected }, place(game, PLANT))
		end
	end)

	-- Around the start no constructor can stand in the east of a factory, but at a building 1500 further south it can.
	it("goes further away before it turns from the enemy", function()
		local game = newBase({
			isImpassableAt = function(_, x, z)
				return x > 3500 and z < 4900
			end,
		})
		game.side = { EAST, 1, 0 }
		stand(game, { { SOLAR, 4000, 5500 } })
		local found = assert(place(game, PLANT))
		assert.are.equal(EAST, found[3])
		assert.is_true(found[2] > 5300)
	end)

	it("has 320 in front of it without buildings and lanes, and prefers another place to another facing", function()
		for _, other in ipairs({
			{ SOLAR, 4128, 4400 }, -- in front of the place that it would take
			{ PLANT, 3500, 4400, EAST }, -- its lane crosses there
			{ PLANT, 3500, 4400, EAST, ALLY },
		}) do
			local free = place(newBase(), PLANT, 4120, 4090)
			assert.are.same({ 4128, 4000 + 128, 0 }, free)
			local game = newBase()
			stand(game, { other })
			game.ai.mainFactory[TEAM] = nil
			local found = place(game, PLANT, 4120, 4090)
			assert.are.equal(0, found[3])
			assert.are_not.same(free, found)
			local left, right, front = found[1] - 48, found[1] + 48, found[2] + 32
			if other[1] == SOLAR then
				assert.is_true(left >= 4144 or right <= 4112 or front >= 4416 or front + 320 <= 4384)
			else
				assert.is_true(front >= 4448 or front + 320 <= 4352 or left >= 3532 + 640)
			end
		end
	end)

	it("keeps its whole lane clear of what others are about to build", function()
		local game = newBase()
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 5000, commands = 1 })
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "energy", 20, SOLAR, nil, 4128, 4700, 0) -- 540 in front
		local found = place(game, PLANT, 4120, 4090)
		assert.is_true(math.abs(found[1] - 4128) >= 64 or found[2] + 32 + 640 <= 4684)
	end)

	it("does not mind a wreck in front, and an aircraft plant minds nothing there", function()
		local game = newBase({ features = { [1] = { defID = SimpleAISupport.WRECK, x = 4128, z = 4320 } } })
		assert.are.same({ 4128, 4128, 0 }, place(game, PLANT, 4120, 4090))
		game = newBase({
			isImpassableAt = function()
				return true
			end,
		})
		assert.are.same({ 4128, 4128, 0 }, place(game, AIR_PLANT, 4120, 4090))
	end)

	-- Without a factory a team is lost, so the limit of 10 visits is not for the first one.
	it("is looked for until all circles are done when the team has none", function()
		local game = newGame({
			isBlockedAt = function(_, x, z)
				return math.max(math.abs(x - 4000), math.abs(z - 4000)) < 1100
			end,
		})
		game.ai.commanderStart[TEAM] = { x = 4000, z = 4000 }
		local crowd = {} -- 121 buildings with room for others between them, but not for a factory
		for column = -5, 5 do
			for row = -5, 5 do
				crowd[#crowd + 1] = { SOLAR, 4000 + 224 * column, 4000 + 224 * row }
			end
		end
		stand(game, crowd)
		local found, visits = place(game, PLANT)
		assert.is_true(found ~= nil and visits > 10)
	end)
end)

describe("A factory of tech level 2 of SimpleAI", function()
	local BASE = { { PLANT, 4000, 4000, 0 }, { SOLAR, 7000, 4000 } }

	local function distanceToBase(found)
		return math.sqrt((found[1] - 4000) ^ 2 + (found[2] - 4000) ^ 2)
	end

	it("stands within 600 of the main factory, though its builder is 3000 away", function()
		for building, isAtBase in pairs({ [T2_PLANT] = true, [PLANT] = false }) do
			local game = newGame()
			stand(game, BASE)
			assert.are.equal(isAtBase, distanceToBase(place(game, building, 7000, 4100)) <= 600)
		end
	end)

	it("takes the place nearest to the main factory, not to its builder", function()
		local game = newGame()
		stand(game, { { PLANT, 4000, 4000, NORTH }, { SOLAR, 4250, 4000 } })
		assert.are.same({ 4008, 4152 }, { unpack(place(game, T2_PLANT, 7000, 4000), 1, 2) })
	end)

	it("turns from the enemy there before it goes further away", function()
		for building, isTurned in pairs({ [T2_PLANT] = true, [PLANT] = false }) do
			-- Near the main factory is only one place, which units can leave to the south. The enemy is in the east.
			local game = newGame({
				isBlockedAt = function(_, x, z)
					return x < 4800 and (math.abs(x - 4000) > 8 or math.abs(z - 4256) > 8)
				end,
				isImpassableAt = function(_, x, z)
					return x < 4900 and z < 4300
				end,
			})
			game.side = { EAST, 1, 0 }
			stand(game, { { PLANT, 4000, 4000, WEST }, { SOLAR, 5000, 4000 } })
			local found = place(game, building, 4000, 4300)
			assert.are.equal(isTurned, found[3] ~= EAST)
			assert.are.equal(isTurned, distanceToBase(found) <= 600)
		end
	end)

	it("goes further away when there is no room, and faces the enemy there", function()
		local game = newGame({
			isBlockedAt = function(_, x, z)
				return math.max(math.abs(x - 4000), math.abs(z - 4000)) <= 900
			end,
		})
		stand(game, { { PLANT, 4000, 4000, WEST }, { SOLAR, 4000, 5000 }, { SOLAR, 7000, 4000 } })
		local found = assert(place(game, T2_PLANT, 7000, 4100))
		assert.are.equal(0, found[3])
		assert.is_true(distanceToBase(found) < 1500)
	end)
end)

describe("SimpleAI's search for a place at a given one", function()
	local AT = { x = 6000, z = 4000 }

	it("takes the free one nearest to that, on open ground too, and not to the builder", function()
		local game = newGame()
		stand(game, { { PLANT, 4000, 4000, WEST } })
		local found = place(game, SOLAR, 4500, 4000, nil, nil, AT)
		assert.are.same({ 6000, 4000, 0 }, found)
		stand(game, { { PLANT, 4000, 4000, WEST }, { SOLAR, 6000, 4000 }, { SOLAR, 5700, 4000 } })
		found = place(game, SOLAR, 4500, 4000, nil, nil, AT)
		assert.are.equal(80, math.max(math.abs(found[1] - 6000), math.abs(found[2] - 4000)))
	end)

	it("keeps lanes free, and leaves the circle of the other searches as it is", function()
		local game = newGame()
		stand(game, { { PLANT, 5700, 4000, EAST } }) -- its lane goes over the place
		game.ai.teams[TEAM].lastRing[SOLAR] = 7
		local found = place(game, SOLAR, 4500, 4000, nil, nil, AT)
		assert.is_true(math.abs(found[2] - 4000) >= 48 + 16)
		assert.are.equal(7, game.ai.teams[TEAM].lastRing[SOLAR])
	end)

	it("ends after two circles", function()
		local game = newGame({
			isBlockedAt = function(_, x, z)
				return math.max(math.abs(x - 6000), math.abs(z - 4000)) <= 700
			end,
		})
		stand(game, { { PLANT, 4000, 4000, WEST }, { SOLAR, 6000, 4000 }, { SOLAR, 6000, 4900 } })
		assert.is_nil(place(game, SOLAR, 4500, 4000, nil, nil, AT))
		assert.is_not_nil(place(game, SOLAR, 6000, 4900)) -- beside the building in the third one
	end)
end)

describe("SimpleAI's posts for gun turrets", function()
	local GUN, FACTORY_AT = SimpleAISupport.TURRET, { PLANT, 4000, 4000, WEST }

	---@param buildings table[] after the main factory at 4000, 4000
	---@param setup table?
	local function newBase(buildings, setup)
		local game = newGame(table.merge({ dials = { baseTurrets = 5 } }, setup or {}))
		stand(game, { FACTORY_AT, unpack(buildings) })
		return game
	end

	local function gunsAt(count, x, z)
		local guns = {}
		for i = 1, count do
			guns[i] = { GUN, x + 50 * i, z }
		end
		return guns
	end

	---@param alarm table?
	---@return any post kind, x, z, nil for none
	local function post(game, alarm)
		game.ai.GetAlarm = function()
			return alarm
		end
		local kind, x, z = game.ai.GunPost(TEAM, BUILDER)
		return kind and { kind, x, z }
	end

	it("are none for a team without a base", function()
		assert.is_nil(post(newGame()))
	end)

	it("are 700 in front of the main factory, for as many as the income allows", function()
		for income, most in pairs({ [0] = 2, [15] = 3, [30] = 4, [45] = 5, [200] = 5 }) do
			for guns, expected in pairs({ [most - 1] = { "front", 4000, 4700 }, [most] = false }) do
				local game = newBase(gunsAt(guns, 3700, 3500))
				game.ai.teams[TEAM].metalIncome = income
				assert.are.same(expected or nil, post(game))
			end
		end
	end)

	it("in front do not count what is further than 1000 from the main factory, except near the post", function()
		assert.is_not_nil(post(newBase(gunsAt(2, 4000, 2900))))
		assert.is_nil(post(newBase(gunsAt(2, 4000, 5100))))
	end)

	it("have no limit when the dial has none, and none in front when it is 0", function()
		local guns = gunsAt(20, 3000, 4000)
		assert.are.equal("front", post(newBase(guns, { dials = { baseTurrets = math.huge } }))[1])
		assert.is_nil(post(newBase({}, { dials = { baseTurrets = 0 } })))
	end)

	it("count a gun turret that another builder is on the way to, not that of an ally", function()
		local game = newBase(gunsAt(1, 3700, 3500))
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4200, commands = 1 })
		game.add(50, { defID = GUN, team = ALLY, x = 4000, z = 4500 })
		assert.is_not_nil(post(game))
		game.ai.SetPlan(OTHER_BUILDER, TEAM, "turret", 100, GUN, nil, 4000, 4600, 0)
		assert.is_nil(post(game))

		game = newBase(gunsAt(1, 3700, 3500), { teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "" } })
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = ALLY, x = 4000, z = 4200, commands = 1 })
		game.ai.SetPlan(OTHER_BUILDER, ALLY, "turret", 100, GUN, nil, 4000, 4600, 0)
		assert.is_not_nil(post(game))
	end)

	it("are beside the building near an alarm that is nearest to the builder, before the one in front", function()
		local game = newBase({ { SOLAR, 4900, 4000 }, { SOLAR, 5200, 4000 } })
		game.units[BUILDER].x = 5300
		assert.are.same({ "alarm", 5200, 4000 }, post(game, { x = 5400, z = 4000 }))
		game.units[BUILDER].x = 4500
		assert.are.same({ "alarm", 4900, 4000 }, post(game, { x = 5400, z = 4000 }))
		assert.are.equal("front", post(game, { x = 5400, z = 4700 })[1]) -- no building there
	end)

	it("at an alarm are for three guns, only near the base and only while it has few in all", function()
		local alarm, solar = { x = 5400, z = 4000 }, { SOLAR, 5200, 4000 }
		for guns, expected in pairs({ [2] = "alarm", [3] = false }) do
			local game = newBase({ solar, unpack(gunsAt(guns, 5300, 4100)) })
			local found = post(game, alarm)
			assert.are.equal(expected, found and found[1] == "alarm" and "alarm" or false)
		end
		for guns, expected in pairs({ [7] = "alarm", [8] = false }) do -- 5 and 3 more
			local game = newBase({ solar, unpack(gunsAt(guns, 3000, 3500)) })
			local found = post(game, alarm)
			assert.are.equal(expected, found and found[1] or false)
		end
		for x, expected in pairs({ [5500] = "alarm", [5510] = "front" }) do
			assert.are.equal(expected, post(newBase({ solar }), { x = x, z = 4000 })[1])
		end
	end)

	describe("at an outer extractor", function()
		-- Two guns in front, so that no other post is open.
		local function newOutpost(buildings, setup)
			local game = newBase({ { GUN, 4000, 4700 }, { GUN, 4100, 4700 }, unpack(buildings) }, setup)
			game.units[BUILDER].x = 5600
			return game
		end

		it("are beside the one nearest to the builder that has no gun within 500", function()
			local far, near = { MEX, 6400, 4000 }, { MEX, 5200, 4000 }
			assert.are.same({ "outpost", 5200, 4000 }, post(newOutpost({ far, near })))
			assert.are.same({ "outpost", 6400, 4000 }, post(newOutpost({ far, near, { GUN, 5200, 4490 } })))
			assert.are.same({ "outpost", 5200, 4000 }, post(newOutpost({ far, near, { GUN, 5200, 4510 } })))
			assert.is_nil(post(newOutpost({ far, near, { GUN, 5200, 4100 }, { GUN, 6400, 4100 } })))
		end)

		it("are only for one more than 1000 from the main factory and within 1500 of the builder", function()
			assert.is_nil(post(newOutpost({ { MEX, 4990, 4000 } })))
			assert.is_nil(post(newOutpost({ { MEX, 7110, 4000 } })))
			assert.is_not_nil(post(newOutpost({ { MEX, 7090, 4000 } })))
			assert.is_nil(post(newOutpost({ { SOLAR, 5200, 4000 } })))
		end)

		it("are not for a commander, and not where it is not safe", function()
			local commander = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = 4000, z = 4000 } }
			assert.is_nil(post(newOutpost({ { MEX, 5200, 4000 } }, { units = commander })))
			local game = newOutpost({ { MEX, 5200, 4000 }, { MEX, 6400, 4000 } })
			game.ai.danger[0][1] = { x = 5200, z = 4100, ends = 100 }
			assert.are.same({ "outpost", 6400, 4000 }, post(game))
		end)
	end)

	it("without room are left out for 900 frames", function()
		local game = newBase({}, {
			isBlockedAt = function(_, _, z)
				return z > 4050
			end,
		})
		local front = assert(post(game))
		assert.is_nil(place(game, GUN, nil, nil, nil, nil, { x = front[2], z = front[3] }))
		assert.is_nil(post(game))
		game.ai.slotFrame = 900
		assert.are.same(front, post(game))
	end)

	it("without room are left out at an alarm, too, where the next building takes their place", function()
		local alarm = { x = 5400, z = 4000 }
		local game = newBase({ { SOLAR, 5200, 4000 }, { SOLAR, 5200, 4500 } }, {
			isBlockedAt = function(_, x)
				return x > 4500
			end,
		})
		game.units[BUILDER].x = 5300
		assert.are.same({ "alarm", 5200, 4000 }, post(game, alarm))
		assert.is_nil(place(game, GUN, nil, nil, nil, nil, { x = 5200, z = 4000 }))
		assert.are.same({ "alarm", 5200, 4500 }, post(game, alarm))
		assert.is_nil(place(game, GUN, nil, nil, nil, nil, { x = 5200, z = 4500 }))
		assert.are.equal("front", post(game, alarm)[1])
	end)

	it("without room are left out beside an extractor, too", function()
		local game = newBase({ { GUN, 4000, 4700 }, { GUN, 4100, 4700 }, { MEX, 5200, 4000 }, { MEX, 6400, 4000 } }, {
			isBlockedAt = function(_, x)
				return x > 4500 and x < 5900
			end,
		})
		game.units[BUILDER].x = 5600
		assert.are.same({ "outpost", 5200, 4000 }, post(game))
		assert.is_nil(place(game, GUN, nil, nil, nil, nil, { x = 5200, z = 4000 }))
		assert.are.same({ "outpost", 6400, 4000 }, post(game))
	end)

	it("without room for a builder that has to stay near its home are there for the others", function()
		local game = newBase({})
		local front = assert(post(game))
		assert.is_nil(place(game, GUN, 4000, 2000, nil, { x = 4000, z = 2000 }, { x = front[2], z = front[3] }))
		assert.are.same(front, post(game))
	end)

	it("across the shore are left out after one walk there, as a ship never arrives", function()
		local game = newBase({}, {
			groundHeight = function(_, z)
				return z < 3800 and -100 or 50
			end,
		})
		game.units[BUILDER].z = 2000
		local front = assert(post(game)) -- on land
		for _ = 1, 40 do
			game.ai.queriesLeft = 100
			game.ai.SimpleBuildOrder(BUILDER, GUN, nil, nil, { x = front[2], z = front[3] })
			if not game.ai.searchRing[BUILDER] then
				break
			end
		end
		assert.are.equal(10, game.orders[#game.orders].cmdID) -- a move
		assert.is_nil(post(game))
	end)
end)

describe("SimpleAI's bases", function()
	it("get two places with a gap from two builders in the same turn", function()
		for _, team in ipairs({ TEAM, ALLY }) do
			local game = newGame({ teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "" } })
			game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = team, x = 4000, z = 4000 })
			stand(game, { { SOLAR, 4000, 4100, 0, TEAM }, { SOLAR, 4000, 4096, 0, team } })
			game.run(0, 59) -- the ally finds no room for a block in its first turn
			local places = {}
			for _, order in ipairs(game.orders) do
				if order.cmdID and order.cmdID < 0 then
					places[#places + 1] = order.params
				end
			end
			assert.are.equal(2, #places)
			local dx, dz = math.abs(places[1][1] - places[2][1]), math.abs(places[1][3] - places[2][3])
			assert.is_true(dx >= 80 or dz >= 80)
		end
	end)

	-- Four teams on two sides whose builders walk to their places and build. The search trusts its arithmetic alone, as the
	-- TestBuildOrder of this world knows no buildings.
	it("keep every gap and every lane in a whole game, and form blocks without gaps", function()
		local seed = 1
		local function random(low, high)
			seed = (seed * 137 + 41) % 65536
			return low + seed % (high - low + 1)
		end
		local STARTS = { [0] = { 1504, 1504 }, { 2304, 1312 }, { 6592, 6704 }, { 5808, 6896 } } ---@type table<integer, any>
		local units, spots, teams = {}, {}, {}
		for team = 0, 3 do
			teams[team] = "SimpleAI"
			units[team + 1] = { defID = COMMANDER, team = team, x = STARTS[team][1], z = STARTS[team][2] }
			for i = 1, 6 do
				local reach = i <= 3 and 20 or 60
				local x, z = STARTS[team][1] + 16 * random(-reach, reach), STARTS[team][2] + 16 * random(-reach, reach)
				spots[#spots + 1] = { x = x, y = 50, z = z }
			end
		end
		local defs = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
		for defID, size in pairs({ [FACTORY] = { 12, 12 }, [SECOND_FACTORY] = { 14, 10 }, [SOLAR] = { 10, 10 } }) do
			defs[defID] = table.merge(defs[defID], { xsize = size[1], zsize = size[2], deathExplosion = "blast" })
		end
		defs[SOLAR].deathExplosion = "noweapon"
		local game = SimpleAISupport.load({
			teams = teams,
			allyTeams = { [0] = 0, 0, 1, 1 },
			unitDefs = defs,
			weaponDefNames = BLASTS,
			metalSpots = spots,
			units = units,
			random = random,
			income = 15,
			isBlockedAt = function(_, x, z)
				return (math.floor(x / 200) * 5 + math.floor(z / 200) * 3) % 7 == 0
			end,
		})
		game.gadget:Initialize()

		local built, jobs, read, nextID = {}, {}, 0, 100
		for frame = 0, 5999 do
			for team = 0, 3 do
				local resources = game.resources[team]
				resources.energy.income, resources.metal.stock = 60 + frame / 60, 600
			end
			game.run(frame, frame)
			for i = read + 1, #game.orders do
				local order = game.orders[i]
				local unit = units[order.unitID]
				local isJob = order.cmdID ~= 0 and not SimpleAISupport.isState(order.cmdID)
				if isJob and defs[unit.defID].isFactory then
					unit.queue = 2
				elseif isJob then
					unit.job, unit.doneAt = order, frame + 200
					jobs[order.unitID] = true
				end
			end
			read = #game.orders
			for unitID in pairs(jobs) do
				local unit = units[unitID]
				if unit.job and unit.doneAt <= frame then
					local order, params = unit.job, unit.job.params
					unit.job, unit.commands = nil, 0
					if order.cmdID < 0 then
						nextID = nextID + 1
						local x, z = params[1], params[3]
						unit.x, unit.z = x, z
						local building = { defID = -order.cmdID, team = unit.team, x = x, z = z, facing = params[4] }
						built[#built + 1] = building
						game.add(nextID, building, unitID)
						if defs[building.defID].isFactory then
							for i = 1, 3 do
								local new = { defID = CONSTRUCTOR, team = unit.team, x = x, z = z, commands = 0 }
								game.add(nextID + i, new)
							end
							nextID = nextID + 3
						end
					end
				end
			end
		end

		local ai, lanes, gaps, factories, neighbours = assert(game.ai), 0, 0, 0, 0
		local function isInOneBlock(new, old)
			for _, block in ipairs(new.team == old.team and new.defID == old.defID and ai.teams[new.team].blocks or {}) do
				local distance = math.max(math.abs(new.x - block.x), math.abs(old.x - block.x)) - block.halfX
				if block.defID == new.defID and distance < 0 then
					distance = math.max(math.abs(new.z - block.z), math.abs(old.z - block.z)) - block.halfZ
					if distance < 0 then
						return true
					end
				end
			end
			return false
		end
		for i, new in ipairs(built) do
			local site = ai.NewSite(new.defID, new.x, new.z, new.facing)
			factories = factories + (defs[new.defID].isFactory and 1 or 0)
			for j = 1, new.defID == MEX and 0 or i - 1 do -- an extractor stands where its spot is
				local old = built[j] --[[@as table]]
				if old.defID ~= MEX and ai.allyTeamOf[old.team] == ai.allyTeamOf[new.team] then
					local other = ai.NewSite(old.defID, old.x, old.z, old.facing)
					local gap = math.max(
						math.abs(site.x - other.x) - site.halfX - other.halfX,
						math.abs(site.z - other.z) - site.halfZ - other.halfZ
					)
					local isNeighbour = isInOneBlock(new, old)
					gaps, neighbours = gaps + 1, neighbours + (isNeighbour and 1 or 0)
					local wanted = isNeighbour and 0 or math.max(site.gap, other.gap)
					assert.is_true(gap >= wanted, ("%d at %d, %d"):format(gap, new.x, new.z))
					local lane = other.lane
					if lane then
						lanes = lanes + 1
						assert.is_true(
							math.abs(site.x - lane.x) >= site.halfX + lane.halfX
								or math.abs(site.z - lane.z) >= site.halfZ + lane.halfZ,
							("in a lane at %d, %d"):format(new.x, new.z)
						)
					end
				end
			end
		end
		assert.is_true(#built > 100 and factories >= 4 and gaps > 1000 and lanes > 100, #built .. " buildings")
		assert.is_true(neighbours > 50, neighbours .. " pairs in one block")
	end)
end)

-- luarules/simpleai/builders.lua: which metal spots the builders of a team may take, and what they do about enemies

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local MEX, ADVANCED_MEX, SOLAR = SimpleAISupport.MEX, SimpleAISupport.ADVANCED_MEX, SimpleAISupport.SOLAR
local TANK, TURRET, PLANE, MEDIC =
	SimpleAISupport.TANK, SimpleAISupport.TURRET, SimpleAISupport.PLANE, SimpleAISupport.MEDIC
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
local CMD_MOVE, CMD_RECLAIM = 10, 90
local DANGER_FRAMES = 4500

local ADVANCED_CONSTRUCTOR = 50
local DEFS = table.shallowCopy(SimpleAISupport.BUILDER_DEFS)
DEFS[ADVANCED_CONSTRUCTOR] = table.shallowCopy(DEFS[CONSTRUCTOR])
DEFS[ADVANCED_CONSTRUCTOR].buildOptions = { MEX, ADVANCED_MEX }

local near, far = { x = 1200, y = 50, z = 1000 }, { x = 3000, y = 50, z = 1000 }

---@class SimpleAISpotsGame : SimpleAISpecGame
---@field ai SimpleAIContext

---A constructor of TEAM at 1000, 1000, whose turn it is.
---@param setup table?
---@return SimpleAISpotsGame game
---@return fun(builderID: integer?): table?, table?, integer? open what OpenSpot answers for the builder
local function newGame(setup)
	local fields = {
		teams = { [TEAM] = "SimpleAI", [ALLY] = "", [ENEMY] = "" },
		allyTeams = { [TEAM] = 0, [ALLY] = 0, [ENEMY] = 1 },
		teamKeys = { [TEAM] = { simpleai_level = "hard" } },
		unitDefs = DEFS,
		metalSpots = { far, near },
		units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 } },
	}
	for name, value in pairs(setup or {}) do
		fields[name] = value
	end
	local game = SimpleAISupport.load(fields) --[[@as SimpleAISpotsGame]]
	game.gadget:Initialize()
	game.ai.slotTeamID, game.ai.slotUnits, game.ai.queriesLeft = TEAM, { BUILDER }, 100
	return game, function(builderID)
		return game.ai.OpenSpot(TEAM, builderID or BUILDER)
	end
end

local function spotsInARow(count, distance)
	local metalSpots = {}
	for i = 1, count do
		metalSpots[i] = { x = 1000 + i * (distance or 300), y = 50, z = 1000 }
	end
	return metalSpots
end

describe("SimpleAI's metal spots", function()
	it("are for one builder each, also of an ally, but not of an enemy", function()
		local teams = { [TEAM] = "SimpleAI", [ALLY] = "SimpleAI", [ENEMY] = "SimpleAI" }
		for team, expected in pairs({ [TEAM] = far, [ALLY] = far, [ENEMY] = near }) do
			local game, open = newGame({ teams = teams })
			assert.are.equal(near, select(2, open()))
			game.ai.SetPlan(OTHER_BUILDER, team, "extractor", 1, MEX, near)
			assert.are.equal(expected, select(2, open()))
		end
	end)

	it("lead two idle builders of a turn to different places", function()
		local game = newGame()
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 1100, z = 1000 })
		game.resources[TEAM].energy.income = 1000
		game.ai.teams[TEAM].energyStorages = 1 -- or the first builder goes for that
		game.add(3, { defID = SimpleAISupport.FACTORY, team = TEAM, x = 500, z = 500 })
		game.run(0, 14)
		local places = {}
		for _, order in ipairs(game.orders) do
			if order.cmdID == -MEX then
				places[#places + 1] = order.params[1]
			end
		end
		table.sort(places)
		assert.are.same({ near.x, far.x }, places)
	end)

	for name, stop in pairs({
		["is idle"] = function(game)
			game.units[OTHER_BUILDER].commands = 0
			game.ai.nextProject[OTHER_BUILDER] = math.huge -- it does not plan on another one at once
			game.ai.levelOf[TEAM] = game.ai.LEVELS.normal
			game.run(15, 29)
		end,
		["dies"] = function(game)
			game.remove(OTHER_BUILDER)
		end,
		["is given away"] = function(game)
			game.gadget:MetaUnitRemoved(OTHER_BUILDER, CONSTRUCTOR, TEAM)
			game.units[OTHER_BUILDER].team = ALLY
		end,
		["walks away from an enemy"] = function(game)
			game.units[9] = { defID = TANK, team = ENEMY, x = 5100, z = 5000, seenBy = { [0] = "los" } }
			game.ai.DefendConstructor(OTHER_BUILDER)
		end,
		["turns to an enemy that it can reclaim"] = function(game)
			game.units[9] = { defID = MEDIC, team = ENEMY, x = 5100, z = 5000, seenBy = { [0] = "los" } }
			game.ai.DefendConstructor(OTHER_BUILDER)
		end,
	}) do
		it("are free again when the builder that planned on them " .. name, function()
			local game, open = newGame()
			game.units[BUILDER].commands = 1
			game.add(3, { defID = SimpleAISupport.FACTORY, team = TEAM, x = 500, z = 500, queue = 2 })
			game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 5000, z = 5000, commands = 1 })
			game.ai.SetPlan(OTHER_BUILDER, TEAM, "extractor", 1, MEX, near)
			game.ai.slotFrame = 15
			assert.are.equal(far, select(2, open()))
			stop(game)
			assert.are.equal(near, select(2, open()))
			assert.are.equal(0, game.ai.teams[TEAM].planned.extractor)
		end)
	end

	it("are free again 300 frames after the builder that planned on them came to a stop on its way", function()
		local game, open = newGame({ metalSpots = { near } })
		game.add(3, { defID = SimpleAISupport.FACTORY, team = TEAM, x = 500, z = 500, queue = 2 })
		game.resources[TEAM].energy.income = 1000
		game.ai.teams[TEAM].energyStorages = 1
		game.run(0, 14)
		assert.are.equal(-MEX, game.orders[#game.orders].cmdID)
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 5000, z = 5000, commands = 1 })
		game.run(15, 314)
		assert.is_nil(open(OTHER_BUILDER))
		game.run(315, 329)
		assert.are.equal(near, select(2, open(OTHER_BUILDER)))
		assert.is_nil(open()) -- the one that got stuck does not try again
	end)

	it("get the extractor with the best yield that fits the depth, and the cheapest one of several", function()
		local height = 50
		local defs = table.shallowCopy(DEFS)
		local FLOATING, WEAK_FLOATING, STEEP = 51, 52, 53
		local floats = { isBuilding = true, metalCost = 700, extractsMetal = 0.004, minWaterDepth = 15 }
		floats.maxWaterDepth = 1000
		defs[FLOATING] = SimpleAISupport.unitDef("floating", floats)
		defs[STEEP] = SimpleAISupport.unitDef("steep", { isBuilding = true, metalCost = 2400, extractsMetal = 0.004 })
		defs[WEAK_FLOATING] =
			SimpleAISupport.unitDef("weak", { isBuilding = true, extractsMetal = 0.001, maxWaterDepth = 1000 })
		defs[ADVANCED_CONSTRUCTOR] = table.shallowCopy(defs[CONSTRUCTOR])
		defs[ADVANCED_CONSTRUCTOR].buildOptions = { WEAK_FLOATING, STEEP, ADVANCED_MEX, FLOATING }
		local game, open = newGame({
			unitDefs = defs,
			groundHeight = function()
				return height
			end,
			spring = {
				GetGroundExtremes = function()
					return -200, 100, -200, 100
				end,
			},
		})
		assert.are.equal(MEX, select(3, open())) -- it could build the armed one, too
		game.units[BUILDER].defID = ADVANCED_CONSTRUCTOR
		assert.are.equal(ADVANCED_MEX, select(3, open()))
		game.blockedDefs[ADVANCED_MEX] = true
		assert.are.equal(STEEP, select(3, open()))
		height = -100
		assert.are.equal(FLOATING, select(3, open()))
		game.blockedDefs[FLOATING] = true
		assert.are.equal(WEAK_FLOATING, select(3, open()))
		game.blockedDefs[WEAK_FLOATING] = true
		assert.is_nil(open())
	end)

	it("stop the search of the whole team for 300 frames once a constructor finds none", function()
		local game, open = newGame({ metalSpots = {} })
		game.ai.slotFrame = 15
		game.add(OTHER_BUILDER, { defID = COMMANDER, team = TEAM, x = 1000, z = 1000 })
		assert.is_nil(open(OTHER_BUILDER)) -- it looks at those near its home only
		assert.are.equal(0, game.ai.teams[TEAM].noSpotUntil)
		assert.is_nil(open())
		assert.are.equal(315, game.ai.teams[TEAM].noSpotUntil)

		game, open = newGame()
		open()
		assert.are.equal(0, game.ai.teams[TEAM].noSpotUntil)
	end)

	it("are no matter for a builder without extractors", function()
		local game, open = newGame()
		game.ai.BuildOptions[CONSTRUCTOR].extractors = {}
		assert.is_nil(open())
		assert.are.equal(0, game.ai.teams[TEAM].noSpotUntil)
	end)
end)

describe("SimpleAI's share of the metal spots", function()
	-- 3 teams share the spots.
	for name, case in pairs({
		["a third of 30 at 100%"] = { level = "hard", extractors = 1, share = 10 },
		["a third of 30 on normal"] = { level = "normal", share = 10 },
		["25% of half of 30, rounded up"] = { level = "easy", isAllyDead = true, share = 4 },
		["half of 30 once one of the teams is dead"] = { level = "hard", extractors = 1, isAllyDead = true, share = 15 },
		["three of 6, however low the share"] = { level = "easy", spots = 6, share = 3 },
		["40 on a metal map"] = { level = "normal", spots = false, share = 40 },
	}) do
		it("is " .. name, function()
			local game, open = newGame({
				metalSpots = case.spots ~= false and spotsInARow(case.spots or 30, 200) or false,
			})
			game.deadTeams[ALLY] = case.isAllyDead
			local level = table.shallowCopy(game.ai.LEVELS[case.level]) ---@type table
			level.extractors = case.extractors or level.extractors
			game.ai.levelOf[TEAM] = level
			game.ai.teams[TEAM].extractors = case.share - 1 --[[@as integer]]
			assert.is_truthy(open())
			game.ai.teams[TEAM].planned.extractor = 1 -- another builder is on its way
			assert.is_nil(open())
			assert.are.equal(300, game.ai.teams[TEAM].noSpotUntil)
		end)
	end

	for name, metalSpots in pairs({ ["many spots"] = spotsInARow(30, 200), ["a metal map"] = false }) do
		it("has no limit on hard with " .. name, function()
			local game, open = newGame({ metalSpots = metalSpots })
			game.ai.teams[TEAM].extractors = 1000
			assert.is_truthy(open())
		end)
	end

	it("does not break on a map without metal", function()
		local _, open = newGame({ metalSpots = {} })
		assert.is_nil(open())
	end)

	it("still allows better extractors in place of the own ones", function()
		local game, open = newGame()
		game.add(5, { defID = MEX, team = TEAM, x = far.x + 8, z = far.z })
		game.units[BUILDER].defID = ADVANCED_CONSTRUCTOR
		assert.are.equal(near, select(2, open()))
		game.ai.levelOf[TEAM], game.ai.teams[TEAM].extractors = game.ai.LEVELS.easy, 3
		assert.are.same({ { x = far.x + 8, y = 0, z = far.z }, far, ADVANCED_MEX }, { open() })
		game.units[BUILDER].defID = CONSTRUCTOR
		assert.is_nil(open())
	end)
end)

describe("SimpleAI's knowledge of dangerous metal spots", function()
	it("keeps the builders of a side away from where an enemy killed one, for 150 seconds", function()
		for _, defID in ipairs({ CONSTRUCTOR, COMMANDER }) do
			local game, open = newGame()
			game.add(OTHER_BUILDER, { defID = defID, team = TEAM, x = near.x + 700, z = 1000 })
			game.ai.slotFrame = 30
			game.remove(OTHER_BUILDER, ENEMY)
			assert.are.equal(far, select(2, open()))
			game.ai.slotFrame = 30 + DANGER_FRAMES - 1
			assert.are.equal(far, select(2, open()))
			game.ai.slotFrame = 30 + DANGER_FRAMES
			assert.are.equal(near, select(2, open()))
		end
	end)

	for name, case in pairs({
		["a builder that no enemy killed"] = { defID = CONSTRUCTOR },
		["a builder that an ally killed"] = { defID = CONSTRUCTOR, attacker = ALLY },
		["a builder that died 800 elmos away"] = { defID = CONSTRUCTOR, attacker = ENEMY, x = near.x - 800 },
		["an army unit"] = { defID = TANK, attacker = ENEMY },
		["a building"] = { defID = SOLAR, attacker = ENEMY },
	}) do
		it("does not come from the loss of " .. name, function()
			local game, open = newGame()
			game.add(OTHER_BUILDER, { defID = case.defID, team = TEAM, x = case.x or near.x, z = 1000 })
			game.remove(OTHER_BUILDER, case.attacker)
			assert.are.equal(near, select(2, open()))
		end)
	end

	it("holds the last eight places", function()
		local game, open = newGame()
		for i = 0, 8 do
			game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = i == 0 and near.x or 7000, z = 1000 })
			game.remove(OTHER_BUILDER, ENEMY)
			assert.are.equal(i < 8 and far or near, select(2, open()))
		end
	end)

	-- With the scan that a game has run since.
	for name, case in pairs({
		["an armed enemy in sight"] = { defID = TANK, seenBy = "los", expected = far },
		["one further away"] = { defID = TANK, seenBy = "los", z = 2100, expected = near },
		["one on radar that nobody knows"] = { defID = TANK, seenBy = "dot", expected = far },
		["a turret that nobody has seen"] = { defID = TURRET, expected = near },
		["one that nobody has seen, for a team that sees all"] = { defID = TURRET, seesAll = true, expected = far },
		["an unarmed building next to it"] = { defID = SOLAR, seenBy = "los", z = 900, expected = far },
		["an aircraft"] = { defID = PLANE, seenBy = "los", expected = near },
		["an armed ally"] = { defID = TANK, team = ALLY, seenBy = "los", expected = near },
	}) do
		it("leads to the " .. (case.expected == near and "nearest" or "next") .. " spot with " .. name, function()
			local game, open = newGame({ modOptions = { simpleai_fullsight = case.seesAll } })
			local seenBy = { [0] = case.seenBy }
			game.units[9] = {
				defID = case.defID,
				team = case.team or ENEMY,
				x = near.x,
				z = case.z or 1300,
				seenBy = seenBy,
			}
			for frame = 1, 10 do
				game.frame = frame
				game.ai.StepScan(frame)
			end
			assert.are.equal(case.expected, select(2, open()))
		end)
	end

	it("counts on a metal map as well", function()
		local game, open = newGame({ metalSpots = false })
		local place = open() --[[@as table]]
		assert.is_true(math.abs(place.x - 1000) < 512 and math.abs(place.z - 1000) < 512)
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 })
		game.remove(OTHER_BUILDER, ENEMY)
		for _ = 1, 20 do
			place = open() --[[@as table]]
			assert.is_true((place.x - 1000) ^ 2 + (place.z - 1000) ^ 2 >= 800 ^ 2)
		end
	end)

	it("is also what an alarm tells, within 800 elmos of it and once the team reacts to it", function()
		for name, case in pairs({
			["799 elmos away"] = { x = near.x - 799, answerAt = 45, expected = far },
			["800 elmos away"] = { x = near.x - 800, answerAt = 45, expected = near },
			["no reaction yet"] = { x = near.x, answerAt = 46, expected = near },
		}) do
			local game, open = newGame()
			game.ai.slotFrame = 45
			local alarm = { x = case.x, z = 1000, strength = 100, answerAt = case.answerAt, last = 0 }
			game.ai.armies[TEAM] = { alarm = alarm } --[[@as SimpleAIArmy]]
			assert.are.equal(case.expected, select(2, open()), name)
		end
	end)
end)

-- The stub world stops with an error when such a team reads an enemy that it does not see.
describe("SimpleAI's metal spots, for a team that does not see all,", function()
	local function extractorAt(spot, seenBy)
		return { defID = MEX, team = ENEMY, x = spot.x + 8, z = spot.z, seenBy = { [0] = seenBy } }
	end

	it("are free under an enemy extractor that it has not seen, and taken once it has", function()
		local game, open = newGame()
		local extractor = extractorAt(near)
		game.add(5, extractor)
		assert.are.equal(near, select(2, open()))
		extractor.seenBy[0] = "dot"
		assert.are.equal(near, select(2, open()))
		extractor.seenBy[0] = "los"
		assert.are.equal(far, select(2, open()))
		extractor.seenBy[0] = nil
		assert.are.equal(far, select(2, open())) -- it does not forget
	end)

	it("are not free under it with the mod option for full sight", function()
		local game, open = newGame({ modOptions = { simpleai_fullsight = true } })
		game.add(5, extractorAt(near))
		assert.are.equal(far, select(2, open()))
	end)

	it("are free although the enemy team knows of its own extractor there", function()
		local teams = { [TEAM] = "SimpleAI", [ALLY] = "", [ENEMY] = "SimpleAI" }
		local game, open = newGame({ teams = teams })
		game.add(5, extractorAt(near))
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = ENEMY, x = 1000, z = 1100 })
		assert.are.equal(far, select(2, game.ai.OpenSpot(ENEMY, OTHER_BUILDER)))
		assert.are.equal(near, select(2, open()))
	end)

	it("are tested with what the team sees", function()
		local game, open ---@type SimpleAISpotsGame, fun(): table?, table?
		game, open = newGame({
			isBlockedAt = function()
				return game.readTeam ~= TEAM -- as by a building out of its sight
			end,
		})
		assert.are.equal(near, select(2, open()))
	end)

	-- near is in the third column of cells and in the second row, far in the sixth column.
	for name, case in pairs({
		["a building without weapons in its cell"] = { fact = "worth", x = 1100, expected = far },
		["one in the next cell"] = { fact = "worth", x = 900, expected = near },
		["a turret in the next cell"] = { fact = "fixed", x = 900, expected = far },
		["armed units in the next cell"] = { fact = "mobile", x = 1700, expected = far },
		["armed units two cells away"] = { fact = "mobile", x = 400, expected = near },
	}) do
		it("lead to the " .. (case.expected == near and "nearest" or "next") .. " one with " .. name, function()
			local game, open = newGame()
			game.ai.viewOf[TEAM][case.fact][game.ai.CellAt(case.x, 1000)] = 100
			assert.are.equal(case.expected, select(2, open()))
		end)
	end

	it("are no other ones because of enemies that nobody sees", function()
		for _, defID in ipairs({ TANK, TURRET, PLANE, MEX, SOLAR }) do
			local game, open = newGame()
			game.add(9, { defID = defID, team = ENEMY, x = near.x + 100, z = 1000 })
			assert.are.equal(near, select(2, open()))
		end
	end)

	it("are places outside of the cells with known enemies on a metal map", function()
		local game, open = newGame({ metalSpots = false })
		game.add(9, { defID = TURRET, team = ENEMY, x = 1300, z = 1300 })
		local place = open() --[[@as table]]
		assert.is_true(math.abs(place.x - 1000) < 512 and math.abs(place.z - 1000) < 512)
		game.ai.viewOf[TEAM].worth[game.ai.CellAt(1000, 1000)] = 100
		for _ = 1, 20 do
			place = open() --[[@as table]]
			assert.are_not.equal(game.ai.CellAt(1000, 1000), game.ai.CellAt(place.x, place.z))
		end
	end)
end)

describe("SimpleAI's commander", function()
	local home = { x = 1000, z = 1000 }

	---@return SimpleAISpotsGame game
	---@return fun(): table?, table?, integer? open
	local function newCommander(x, spots)
		return newGame({
			metalSpots = spots,
			units = { [BUILDER] = { defID = COMMANDER, team = TEAM, x = x, z = 1000 } },
		})
	end

	it("takes every spot within 1500 of its home, also from far away, and none beyond", function()
		local inside, outside = { x = 2500, y = 50, z = 1000 }, { x = 2501, y = 50, z = 1000 }
		local game, open = newCommander(1000, { outside, inside })
		game.ai.teams[TEAM].extractors = 20
		assert.are.equal(inside, select(2, open()))
		game.units[BUILDER].x = 4000
		assert.are.equal(inside, select(2, open()))
		game.ai.commanderHome[TEAM] = { x = 6000, z = 1000 }
		assert.is_nil(open())
	end)

	it("stays near its home on a metal map, too", function()
		local game, open = newCommander(1000, false)
		game.units[BUILDER].x = 3000
		for _ = 1, 20 do
			local place = open() --[[@as table]]
			assert.is_true((place.x - home.x) ^ 2 + (place.z - home.z) ^ 2 <= 1500 ^ 2)
		end
	end)

	it("takes no spot while it retreats", function()
		local game, open = newCommander(1000, { near })
		assert.is_truthy(open())
		game.ai.commanderRetreats[BUILDER] = true
		assert.is_nil(open())
	end)
end)

describe("SimpleAI's place for a building", function()
	-- How many visits a constructor at 1000, 1000 needs, and how far from it the building is along the further axis.
	local function placeOf(units)
		local game = newGame()
		for unitID, unit in pairs(units) do
			game.add(unitID, unit)
		end
		for visits = 1, 4 do
			if game.ai.SimpleBuildOrder(BUILDER, SOLAR) then
				local params = game.orders[#game.orders].params --[[@as { [1]: number, [3]: number }]]
				return visits, math.max(math.abs(params[1] - 1000), math.abs(params[3] - 1000))
			end
		end
	end

	it("is next to a constructor without any building, after a search for one", function()
		local visits, distance = placeOf({})
		assert.are.equal(4, visits)
		assert.is_true(distance >= 80 and distance <= 144)
	end)

	it("is next to a building of the team, however close the constructor is to another place", function()
		local visits, distance = placeOf({ [5] = { defID = SOLAR, team = TEAM, x = 1000, z = 3000 } })
		assert.is_true(visits < 4 and distance > 1800)
	end)
end)

describe("SimpleAI's constructor", function()
	---@return SimpleAISpotsGame game
	---@return fun(): table[] visit the orders that it gives because of enemies
	local function newMeeting(enemies, seesAll)
		local units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000 } }
		for i, enemy in ipairs(enemies) do
			enemy.team, enemy.seenBy = ENEMY, enemy.seenBy or { [0] = "los" }
			units[10 + i] = enemy
		end
		local game = newGame({ units = units, metalSpots = {}, seesAll = { [TEAM] = seesAll } })
		return game,
			function()
				local before, orders = #game.orders, {}
				game.ai.DefendConstructor(BUILDER)
				for i = before + 1, #game.orders do
					orders[#orders + 1] = { game.orders[i].cmdID, unpack(game.orders[i].params) }
				end
				return orders
			end
	end

	it("walks straight away from an armed enemy, and only once", function()
		local game, visit = newMeeting({ { defID = TANK, x = 4300, z = 4400 } })
		assert.are.same({ { CMD_MOVE, 3700, 50, 3600 } }, visit())
		assert.are.same({}, visit())
		game.units[BUILDER].commands = 0
		assert.are.equal(1, #visit())
	end)

	it("stays on the map", function()
		local game, visit = newMeeting({ { defID = TANK, x = 4100, z = 4000 } })
		game.units[BUILDER].x, game.units[11].x = 200, 300
		assert.are.same({ { CMD_MOVE, 0, 50, 4000 } }, visit())
		game.units[BUILDER].commands, game.units[BUILDER].x, game.units[11].x = 0, 8000, 7900
		assert.are.same({ { CMD_MOVE, 8191, 50, 4000 } }, visit())

		game, visit = newMeeting({ { defID = TANK, x = 4000, z = 8000 } })
		game.units[BUILDER].z = 8100
		assert.are.same({ { CMD_MOVE, 4000, 50, 8191 } }, visit())
	end)

	it("reclaims an unarmed enemy, and tells itself only once unless another one is closer", function()
		local game, visit = newMeeting({ { defID = MEDIC, x = 4100, z = 4000 }, { defID = SOLAR, x = 4000, z = 4050 } })
		game.units[12].seenBy = {}
		assert.are.same({ { CMD_RECLAIM, 11 } }, visit())
		assert.are.same({}, visit())
		game.units[12].seenBy = { [0] = "los" }
		assert.are.same({ { CMD_RECLAIM, 12 } }, visit())
	end)

	it("does not reclaim a building next to a turret, but walks away from the turret", function()
		local game, visit =
			newMeeting({ { defID = SOLAR, x = 4100, z = 4000 }, { defID = TURRET, x = 4000, z = 4400 } })
		assert.are.same({ { CMD_MOVE, 4000, 50, 3500 } }, visit())
		assert.near(100 - 1 - 3 / 10, game.ai.queriesLeft, 1e-3) -- a look at three units
	end)

	-- An enemy at 4300, 4400 makes it walk to 3700, 3600.
	for name, case in pairs({
		["walks away from a radar dot of unknown type"] = { { { defID = MEDIC, seenBy = "dot" } }, CMD_MOVE },
		["reclaims an unarmed enemy of known type on radar"] = { { { defID = MEDIC, seenBy = "radar" } }, CMD_RECLAIM },
		["walks away from an armed enemy behind an unarmed one"] = {
			{ { defID = TANK, seenBy = "los" }, { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
		},
		["walks away from one that was seen before and is on radar"] = {
			{ { defID = TANK, seenBy = "radar" }, { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
		},
		["reclaims an unarmed enemy next to an armed one that nobody sees"] = {
			{ { defID = MEDIC, seenBy = "los" }, { defID = TANK, x = 4100, z = 4000 } },
			CMD_RECLAIM,
		},
		["walks away from an armed enemy that only full sight shows, behind an unarmed one"] = {
			{ { defID = TANK }, { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
			seesAll = true,
		},
		["reclaims an unarmed enemy in front of a dot"] = {
			{ { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 }, { defID = TANK, seenBy = "dot" } },
			CMD_RECLAIM,
		},
		["reclaims an unarmed enemy below an armed aircraft"] = {
			{ { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 }, { defID = PLANE, seenBy = "los" } },
			CMD_RECLAIM,
		},
		["reclaims an unarmed enemy that has an armed one more than 500 elmos away from the builder"] = {
			{
				{ defID = MEDIC, seenBy = "los", x = 4100, z = 4000 },
				{ defID = TANK, seenBy = "los", x = 4501, z = 4000 },
			},
			CMD_RECLAIM,
		},
		["goes on with its work next to an enemy that nobody sees"] = { { { defID = TANK } } },
	}) do
		it(name, function()
			local enemies = {}
			for i, enemy in ipairs(case[1]) do
				local x, z = enemy.x or 4300, enemy.z or 4400
				enemies[i] = { defID = enemy.defID, x = x, z = z, seenBy = { [0] = enemy.seenBy } }
			end
			local _, visit = newMeeting(enemies, case.seesAll)
			local answers = { [CMD_MOVE] = { CMD_MOVE, 3700, 50, 3600 }, [CMD_RECLAIM] = { CMD_RECLAIM, 11 } }
			assert.are.same({ answers[case[2]] }, visit())
		end)
	end

	it("goes on with what it was told about an enemy when the time of its guard is over", function()
		for _, defID in ipairs({ TANK, MEDIC }) do
			local game = newMeeting({ { defID = defID, x = 4100, z = 4000 } })
			game.add(5, { defID = SOLAR, team = TEAM, x = 3900, z = 3800 }) -- next to which it could build
			game.units[BUILDER].commands = 1
			game.ai.areaWorkEnds[BUILDER] = 15
			game.run(0, 14)
			assert.are.equal(1, #game.orders)
			game.run(15, 29)
			assert.are.equal(1, #game.orders)
		end
	end)

	it("goes on with its work below an aircraft, and next to nobody it knows of", function()
		for _, enemy in ipairs({
			{ defID = PLANE, x = 4100, z = 4000 },
			{ defID = TANK, x = 4100, z = 4000, seenBy = {} },
			{ defID = TANK, x = 4501, z = 4000 },
		}) do
			local _, visit = newMeeting({ enemy })
			assert.are.same({}, visit())
		end
	end)
end)

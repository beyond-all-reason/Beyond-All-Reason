-- luarules/simpleai/spots.lua: which metal spots the builders of a team may take, and which are too dangerous for them.
-- spots_budget_spec.lua tests what the search costs, builders_spec.lua what the builders do about enemies.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local MEX, ADVANCED_MEX, SOLAR = SimpleAISupport.MEX, SimpleAISupport.ADVANCED_MEX, SimpleAISupport.SOLAR
local TANK, TURRET, PLANE = SimpleAISupport.TANK, SimpleAISupport.TURRET, SimpleAISupport.PLANE
local TEAM, ALLY, ENEMY = 0, 1, 2
local BUILDER, OTHER_BUILDER = 1, 2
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
			game.units[9] = { defID = SOLAR, team = ENEMY, x = 5100, z = 5000, seenBy = { [0] = "los" } }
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

	it("are left out for 60 seconds after the builder that planned on them came to a stop on its way", function()
		local game, open = newGame({ metalSpots = { near } })
		game.add(3, { defID = SimpleAISupport.FACTORY, team = TEAM, x = 500, z = 500, queue = 2 })
		game.resources[TEAM].energy.income = 1000
		game.ai.teams[TEAM].energyStorages = 1
		game.run(0, 14)
		assert.are.equal(-MEX, game.orders[#game.orders].cmdID)
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 5000, z = 5000, commands = 1 })
		game.run(15, 314)
		assert.is_not_nil(game.ai.claims[TEAM][near])
		game.run(315, 329)
		assert.is_nil(game.ai.claims[TEAM][near])
		assert.is_nil(open(OTHER_BUILDER))
		game.ai.slotFrame = 315 + 1800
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
		defs[ADVANCED_CONSTRUCTOR].moveDef = { depth = 1000 }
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

	it("stop the search of a constructor that finds none for 300 frames, and no other one's", function()
		local game, open = newGame({ metalSpots = {} })
		game.ai.slotFrame = 15
		game.add(OTHER_BUILDER, { defID = COMMANDER, team = TEAM, x = 1000, z = 1000 })
		assert.is_nil(open(OTHER_BUILDER)) -- it looks at those near its home only
		assert.are.same({}, game.ai.noSpotUntil)
		assert.is_nil(open())
		assert.are.same({ [BUILDER] = 315 }, game.ai.noSpotUntil)
		assert.are.equal(0, game.ai.teams[TEAM].noSpotUntil)

		game, open = newGame()
		open()
		assert.are.same({}, game.ai.noSpotUntil)
	end)

	it("are no matter for a builder without extractors", function()
		local game, open = newGame()
		game.ai.BuildOptions[CONSTRUCTOR].extractors = {}
		assert.is_nil(open())
		assert.are.same({}, game.ai.noSpotUntil)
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

describe("SimpleAI's metal spots under water", function()
	-- The island of seaSetup: 2 spots on land, 1 on the shore, and the nearest of 4 under deep water 1200 from its middle.
	local SHORE, DEEP = { x = 2800, y = -10, z = 4000 }, { x = 3200, y = -60, z = 4000 }
	local HOVER = SimpleAISupport.HOVER_CONSTRUCTOR

	local function newSea(setup)
		local sea = SimpleAISupport.seaSetup() ---@type any
		sea.unitDefs, sea.metalSpots = table.shallowCopy(sea.unitDefs), { DEEP, SHORE }
		sea.unitDefs[MEX] = table.merge(sea.unitDefs[MEX], { maxWaterDepth = 10e6 }) -- as the real ones
		sea.units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 2850, z = 4000 } }
		for name, value in pairs(setup or {}) do
			sea[name] = value
		end
		return newGame(sea)
	end

	it("are for builders that can stand near them", function()
		local game, open = newSea()
		assert.are.equal(SHORE, select(2, open()))
		game.ai.claims[0][SHORE] = OTHER_BUILDER
		assert.is_nil(open()) -- nor the next deep spot, for no builder of its kind
		game.add(OTHER_BUILDER, { defID = HOVER, team = TEAM, x = 2850, z = 4000 })
		assert.are.equal(DEEP, select(2, open(OTHER_BUILDER)))
		assert.are.same({ [BUILDER] = 300 }, game.ai.noSpotUntil) -- the hover goes on
	end)

	it("are like steep ground where there is metal everywhere", function()
		for _, cliffs in ipairs({ {}, { { 0, 0, 2000, 2000 } } }) do
			local _, open = newGame({ metalSpots = false, cliffs = cliffs })
			assert.are.equal(cliffs[1] == nil, open() ~= nil)
		end
	end)

	it("are also closed by failures there", function()
		local game, open = newGame({ metalSpots = false })
		for x = 128, game.env.Game.mapSizeX, 256 do
			for z = 128, game.env.Game.mapSizeZ, 256 do
				game.ai.LogFailure(TEAM, CONSTRUCTOR, x, z, "reach")
			end
		end
		assert.is_nil(open())
	end)

	it("are left out on the land behind the water", function()
		local behind = { x = 6000, y = 50, z = 4000 }
		local _, open = newSea({
			metalSpots = { behind },
			groundHeight = function(x)
				return x > 3500 and x < 5000 and -60 or 50
			end,
		})
		assert.is_nil(open())
	end)
end)

describe("SimpleAI's failures at metal spots", function()
	it("close them for builders of the same kind, and for an extractor without room there", function()
		local game, open = newGame()
		game.add(OTHER_BUILDER, { defID = CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 })
		game.ai.LogFailure(TEAM, CONSTRUCTOR, near.x, near.z, "reach")
		assert.are.equal(far, select(2, open(OTHER_BUILDER)))
		game, open = newGame()
		game.ai.LogFailure(TEAM, SOLAR, near.x, near.z, "room")
		assert.are.equal(near, select(2, open()))
		game.ai.LogFailure(TEAM, MEX, near.x, near.z, "room")
		assert.are.equal(far, select(2, open()))
	end)
end)

describe("SimpleAI's choice between metal spots", function()
	---Loses an extractor of the team on the spot to an enemy, unless nobody is named.
	local function lose(game, spot, attacker)
		game.add(7, { defID = MEX, team = TEAM, x = spot.x + 8, z = spot.z })
		game.remove(7, attacker)
	end

	it("takes one that the side lost at 60% of its distance", function()
		for x, expected in pairs({ [2000] = 1, [2030] = 2 }) do -- 600 against 600 or 618
			local lost, other = { x = x, y = 50, z = 1000 }, { x = 1000, y = 50, z = 1610 }
			local game, open = newGame({
				metalSpots = { lost, other },
				allyTeams = { [TEAM] = 1, [ALLY] = 1, [ENEMY] = 0 },
			})
			assert.are.equal(other, select(2, open()))
			lose(game, lost)
			assert.are.equal(other, select(2, open())) -- replaced, or reclaimed by its team
			lose(game, lost, ENEMY)
			assert.are.equal(({ lost, other })[expected], select(2, open()))
		end
	end)

	it("keeps away from that one while it is not safe", function()
		local game, open = newGame()
		lose(game, near, ENEMY)
		game.ai.danger[0][1] = { x = near.x, z = 1000, ends = 100 }
		assert.are.equal(far, select(2, open()))
		game.ai.slotFrame = 100
		assert.are.equal(near, select(2, open()))
	end)

	it("remembers where that was, for all of its side", function()
		local game = newGame({ metalSpots = false })
		lose(game, near, ENEMY)
		for x, expected in pairs({ [near.x + 130] = true, [near.x + 140] = false }) do
			assert.are.equal(expected, game.ai.WasLost(TEAM, x, 1000))
			assert.are.equal(expected, game.ai.WasLost(ALLY, x, 1000))
		end
		assert.is_false(game.ai.WasLost(ENEMY, near.x, 1000))
	end)

	it("remembers the last hundred", function()
		local game = newGame({ metalSpots = false })
		for i = 0, 100 do
			lose(game, { x = 300 + 300 * (i % 20), z = 2000 + 300 * math.floor(i / 20) }, ENEMY)
		end
		assert.is_false(game.ai.WasLost(TEAM, 300, 2000))
		assert.is_true(game.ai.WasLost(TEAM, 600, 2000))
	end)

	local FACTORIES = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 1000, z = 1000 } } -- and a factory
	FACTORIES[3] = { defID = SimpleAISupport.FACTORY, team = TEAM, x = 500, z = 500 }

	it("prefers one with others around it that are free, 10% for each of up to three", function()
		-- The other way the spots stand alone: 1000 to the lone one and 1000 / 0.9 or 1000 / 0.7 to the group.
		for name, case in pairs({
			["one neighbour"] = { 1, 1100, true },
			["one neighbour, too far"] = { 1, 1125, false },
			["three neighbours"] = { 3, 1420, true },
			["three neighbours, too far"] = { 3, 1435, false },
			["five neighbours count as three"] = { 5, 1435, false },
		}) do
			local lone, first = { x = 1000, y = 50, z = 2000 }, { x = 1000 + case[2], y = 50, z = 1000 }
			local metalSpots = { lone, first }
			for i = 1, case[1] do
				metalSpots[#metalSpots + 1] = { x = first.x + 680, y = 50, z = 1000 + 10 * i }
			end
			local game, open = newGame({ metalSpots = metalSpots })
			assert.are.equal(lone, select(2, open()), name) -- not before its first factory
			game, open = newGame({ metalSpots = metalSpots, units = FACTORIES })
			assert.are.equal(case[3] and first or lone, select(2, open()), name)
			if case[3] then
				for i = 3, #metalSpots do
					game.ai.claims[0][metalSpots[i]] = OTHER_BUILDER
				end
				assert.are.equal(lone, select(2, open()), name)
			end
		end
	end)

	it("counts only those within 700", function()
		for distance, isFirst in pairs({ [690] = true, [710] = false }) do
			local lone, first = { x = 1000, y = 50, z = 2000 }, { x = 2100, y = 50, z = 1000 }
			local metalSpots = { lone, first, { x = 2100 + distance, y = 50, z = 1000 } }
			local _, open = newGame({ metalSpots = metalSpots, units = FACTORIES })
			assert.are.equal(isFirst and first or lone, select(2, open()))
		end
	end)
end)

describe("SimpleAI's count of free metal spots", function()
	it("has those that a builder from the base could take now, and is renewed every 450 frames", function()
		local game = newGame({ metalSpots = spotsInARow(8, 600), startPositions = { [TEAM] = { x = 1000, z = 1000 } } })
		local ai, spots = game.ai, game.env.GG.resource_spot_finder.metalSpotsList
		local function count(unitDefID)
			ai.slotFrame, ai.queriesLeft = ai.slotFrame + 450, 100
			return ai.OpenSpotCount(TEAM, unitDefID or CONSTRUCTOR)
		end
		assert.are.equal(8, count())
		game.add(7, { defID = MEX, team = TEAM, x = spots[1].x, z = 1000 })
		assert.are.equal(8, ai.OpenSpotCount(TEAM, CONSTRUCTOR))
		assert.are.equal(7, count())
		ai.claims[0][spots[2]] = BUILDER
		assert.are.equal(6, count())
		ai.LogFailure(TEAM, CONSTRUCTOR, spots[3].x, 1000, "reach")
		assert.are.equal(5, count())
		ai.danger[0][1] = { x = spots[8].x, z = 1700, ends = 99999 }
		assert.are.equal(4, count())
		ai.BuildOptions[CONSTRUCTOR].extractors = {}
		assert.are.equal(0, count())
	end)

	it("ends at 40, and after 100 queries", function()
		for taken, expected in pairs({ [0] = 40, [90] = 10, [120] = 0 }) do
			local metalSpots = {} ---@type table<string, number>[]
			for i = 0, 149 do
				metalSpots[i + 1] = { x = 300 + 300 * (i % 20), y = 50, z = 300 + 300 * math.floor(i / 20) }
			end
			local game = newGame({ metalSpots = metalSpots })
			for i = 1, taken do
				local spot = assert(metalSpots[i])
				game.add(100 + i, { defID = MEX, team = TEAM, x = spot.x, z = spot.z })
			end
			assert.are.equal(expected, game.ai.OpenSpotCount(TEAM, CONSTRUCTOR))
		end
	end)

	it("leaves out what the type cannot get to, and is 0 on a metal map", function()
		local sea = SimpleAISupport.seaSetup() ---@type any
		sea.unitDefs = table.shallowCopy(sea.unitDefs)
		sea.unitDefs[MEX] = table.merge(sea.unitDefs[MEX], { maxWaterDepth = 10e6 })
		local game = newGame(sea)
		assert.are.equal(3, game.ai.OpenSpotCount(TEAM, CONSTRUCTOR))
		assert.are.equal(7, game.ai.OpenSpotCount(TEAM, SimpleAISupport.HOVER_CONSTRUCTOR))
		assert.are.equal(0, newGame({ metalSpots = false }).ai.OpenSpotCount(TEAM, CONSTRUCTOR))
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
			SimpleAISupport.know(game.ai, game.ai.CellAt(case.x, 1000), { [case.fact] = 100 }, TEAM)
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
		SimpleAISupport.know(game.ai, game.ai.CellAt(1000, 1000), { worth = 100 }, TEAM)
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

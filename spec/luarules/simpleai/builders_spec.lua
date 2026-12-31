-- luarules/simpleai/builders.lua: what the builders of a team do about enemies near them. spots_spec.lua tests which metal
-- spots are too dangerous for them.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, SOLAR = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.SOLAR
local TANK, TURRET, PLANE, MEDIC =
	SimpleAISupport.TANK, SimpleAISupport.TURRET, SimpleAISupport.PLANE, SimpleAISupport.MEDIC
local TEAM, ENEMY = 0, 1
local BUILDER = 1
local CMD_MOVE, CMD_RECLAIM, CMD_FIGHT, OPT_SHIFT = 10, 90, 16, 32

---@class SimpleAIBuildersGame : SimpleAISpecGame
---@field ai SimpleAIContext

---A constructor of TEAM at 4000, 4000, whose turn it is, and enemies with unitIDs from 11 on. Its base is there too, or at
---the place given.
---@return SimpleAIBuildersGame game
---@return fun(): table[] visit the orders that it gives because of enemies
local function newMeeting(enemies, seesAll, base)
	local units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = 4000, z = 4000 } }
	for i, enemy in ipairs(enemies) do
		enemy.team, enemy.seenBy = ENEMY, enemy.seenBy or { [0] = "los" }
		units[10 + i] = enemy
	end
	local game = SimpleAISupport.load({
		teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
		teamKeys = { [TEAM] = { simpleai_level = "hard" } },
		unitDefs = SimpleAISupport.BUILDER_DEFS,
		units = units,
		metalSpots = {},
		startPositions = { [TEAM] = base or { x = 4000, z = 4000 } },
		seesAll = { [TEAM] = seesAll },
	}) --[[@as SimpleAIBuildersGame]]
	game.gadget:Initialize()
	game.ai.slotTeamID, game.ai.slotUnits, game.ai.queriesLeft = TEAM, { BUILDER }, 100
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

describe("SimpleAI's constructor", function()
	it("walks straight away from an armed enemy, and only once", function()
		local game, visit = newMeeting({ { defID = TANK, x = 4300, z = 4400 } })
		assert.are.same({ { CMD_MOVE, 3700, 50, 3600 } }, visit())
		assert.are.same({}, visit())
		game.units[BUILDER].commands = 0
		assert.are.equal(1, #visit())
	end)

	it("shares its way out with other units, which leave out the rest", function()
		local game = newMeeting({ { defID = SOLAR, x = 4100, z = 4000 }, { defID = TANK, x = 4000, z = 4400 } })
		local ai = game.ai
		game.units[5] = { defID = MEDIC, team = TEAM, x = 4000, z = 4000 }
		assert.are.same({ 12, 11, SOLAR }, { ai.ThreatNear(5, TEAM) })
		assert.are.same({}, game.orders)
		assert.are.same({ 4000, 3500 }, { ai.FleeFrom(5, TEAM, 12) })
		local order = assert(game.orders[1])
		assert.are.same({ 5, CMD_MOVE, { 4000, 50, 3500 } }, { order.unitID, order.cmdID, order.params })
		game.units[12] = nil
		assert.are.same({ nil, 11, SOLAR }, { ai.ThreatNear(5, TEAM) })
		game.units[11].defID = PLANE
		assert.are.same({}, { ai.ThreatNear(5, TEAM) })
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

	-- The enemy is at 4400, 4000. "towards" and "away" are the x to which the builder walks from 4000.
	for name, case in pairs({
		["1,000 towards the base when the enemy is further from it"] = { 2000, 3000 },
		["also when the base is just over 1,000 away"] = { 2999, 3000 },
		["500 straight away with the base 1,000 away"] = { 3000, 3500 },
		["500 straight away when the enemy is nearer to the base"] = { 7000, 3500 },
	}) do
		it("walks " .. name, function()
			local _, visit = newMeeting({ { defID = TANK, x = 4400, z = 4000 } }, nil, { x = case[1], z = 4000 })
			assert.are.same({ { CMD_MOVE, case[2], 50, 4000 } }, visit())
		end)
	end

	it("walks towards the base also when the enemy beside it is only just further away", function()
		-- 2,000 from the builder, 2,040 from the enemy
		local _, visit = newMeeting({ { defID = TANK, x = 4000, z = 4400 } }, nil, { x = 2000, z = 4000 })
		assert.are.same({ { CMD_MOVE, 3000, 50, 4000 } }, visit())
	end)

	it("goes on with its work beside unarmed enemy units, and keeps its order", function()
		for _, defID in ipairs({ MEDIC, CONSTRUCTOR }) do
			for _, seenBy in ipairs({ "los", "radar" }) do
				local game, visit = newMeeting({ { defID = defID, x = 4100, z = 4000, seenBy = { [0] = seenBy } } })
				game.ai.SetPlan(BUILDER, TEAM, "energy", 20, SOLAR)
				game.ai.areaWorkEnds[BUILDER] = 900
				assert.are.same({}, visit())
				assert.are.equal("energy", assert(game.ai.plans[BUILDER]).need)
				assert.are.equal(900, game.ai.areaWorkEnds[BUILDER])
			end
		end
	end)

	it("reclaims an unarmed building, and tells itself only once unless another one is closer", function()
		local game, visit = newMeeting({ { defID = SOLAR, x = 4100, z = 4000 }, { defID = SOLAR, x = 4000, z = 4050 } })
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
		["reclaims an unarmed building on radar"] = { { { defID = SOLAR, seenBy = "radar" } }, CMD_RECLAIM },
		["walks away from an armed enemy behind an unarmed unit"] = {
			{ { defID = TANK, seenBy = "los" }, { defID = MEDIC, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
		},
		["walks away from one that was seen before and is on radar"] = {
			{ { defID = TANK, seenBy = "radar" }, { defID = SOLAR, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
		},
		["reclaims an unarmed building next to an armed enemy that nobody sees"] = {
			{ { defID = SOLAR, seenBy = "los" }, { defID = TANK, x = 4100, z = 4000 } },
			CMD_RECLAIM,
		},
		["walks away from an armed enemy that only full sight shows, behind an unarmed building"] = {
			{ { defID = TANK }, { defID = SOLAR, seenBy = "los", x = 4100, z = 4000 } },
			CMD_MOVE,
			seesAll = true,
		},
		["reclaims an unarmed building in front of a dot"] = {
			{ { defID = SOLAR, seenBy = "los", x = 4100, z = 4000 }, { defID = TANK, seenBy = "dot" } },
			CMD_RECLAIM,
		},
		["reclaims an unarmed building below an armed aircraft"] = {
			{ { defID = SOLAR, seenBy = "los", x = 4100, z = 4000 }, { defID = PLANE, seenBy = "los" } },
			CMD_RECLAIM,
		},
		["reclaims an unarmed building that has an armed enemy more than 500 elmos away from the builder"] = {
			{
				{ defID = SOLAR, seenBy = "los", x = 4100, z = 4000 },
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
		for _, defID in ipairs({ TANK, SOLAR }) do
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

describe("A place where SimpleAI lost a unit to an enemy", function()
	it("is marked for 4,500 frames after a builder or a resurrection bot, and not after others", function()
		local RESURRECTOR = SimpleAISupport.RESURRECTOR
		for defID, isMarked in pairs({ [CONSTRUCTOR] = true, [RESURRECTOR] = true, [TANK] = false, [MEDIC] = false }) do
			local game = SimpleAISupport.load({
				teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
				unitDefs = SimpleAISupport.ADVANCED_DEFS,
				units = { [5] = { defID = defID, team = TEAM, x = 4000, z = 4000 } },
			}) --[[@as SimpleAIBuildersGame]]
			local ai = game.ai
			ai.RememberLoss(5, defID, TEAM)
			assert.are.equal(isMarked, ai.IsMarked(4700, 4000, TEAM))
			assert.is_false(ai.IsMarked(4800, 4000, TEAM))
			ai.slotFrame = 4500
			assert.is_false(ai.IsMarked(4700, 4000, TEAM))
		end
	end)
end)

describe("SimpleAI's construction turret", function()
	it("works in its reach for good, at once or after the orders that it has", function()
		local game = newMeeting({})
		game.add(5, { defID = SimpleAISupport.NANO_TURRET, team = TEAM, x = 3900, z = 3800 })
		for _, options in ipairs({ 0, OPT_SHIFT }) do
			game.ai.StartNanoTurret(5, options)
			local order = game.orders[#game.orders]
			assert.are.same({ 5, CMD_FIGHT, options }, { order.unitID, order.cmdID, order.options })
			assert.is_true(order.params[1] > 3900 and order.params[3] == 3800)
			assert.are.equal(options == 0 and 1 or 2, game.units[5].commands)
		end
	end)
end)

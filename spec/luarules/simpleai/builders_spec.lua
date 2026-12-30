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

---A constructor of TEAM at 4000, 4000, whose turn it is, and enemies with unitIDs from 11 on.
---@return SimpleAIBuildersGame game
---@return fun(): table[] visit the orders that it gives because of enemies
local function newMeeting(enemies, seesAll)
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

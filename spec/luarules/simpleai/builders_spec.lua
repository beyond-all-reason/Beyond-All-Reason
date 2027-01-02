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

describe("SimpleAI's builder on its way", function()
	local STOP, REPAIR, RECLAIM, GUARD, MEX = 0, 40, 90, 25, SimpleAISupport.MEX
	local COMMANDER, NANO_TURRET = SimpleAISupport.COMMANDER, SimpleAISupport.NANO_TURRET
	local X, Z = 4000, 4000 -- where it starts, with 40 per second
	local game, ai, builder ---@type SimpleAIBuildersGame, SimpleAIContext, SimpleAISpecWorldUnit

	local function load(isBlocked)
		game = SimpleAISupport.load({
			teams = { [TEAM] = "SimpleAI", [ENEMY] = "" },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			units = { [BUILDER] = { defID = CONSTRUCTOR, team = TEAM, x = X, z = Z } },
			metalSpots = {},
			isBlockedAt = function()
				return isBlocked or false
			end,
		}) --[[@as SimpleAIBuildersGame]]
		game.gadget:Initialize()
		ai, builder = game.ai, game.units[BUILDER]
		ai.slotTeamID = TEAM
	end

	before_each(function()
		load()
	end)

	local function sendTo(x, z)
		ai.GiveOrderAt(BUILDER, -MEX, x, 50, z, 0, 0)
		ai.SetPlan(BUILDER, TEAM, "extractor", 1, MEX, nil, x, z, 0)
	end

	---Visits it every 15 frames and moves it in between.
	---@param move fun(unit: table, frame: integer)?
	---@param most integer? frames
	---@return integer? frame in which it was stopped
	local function visit(move, most)
		local first = ai.slotFrame
		for frame = first, first + (most or 6000) do
			if move then
				move(builder, frame)
			end
			if frame % 15 == 0 then
				ai.slotFrame = frame
				ai.ReleaseStuckBuilder(BUILDER)
				local last = game.orders[#game.orders]
				if last and last.cmdID == STOP then
					game.orders = {}
					return frame
				end
			end
		end
	end

	local function isClosed(x, z)
		return ai.IsClosed(TEAM, CONSTRUCTOR, x, z)
	end

	it("is stopped after 300 frames without a step, and all of its side leave the place alone", function()
		sendTo(5000, 4000)
		assert.are.equal(300, visit())
		assert.is_nil(ai.plans[BUILDER])
		assert.are.equal(0, builder.commands)
		assert.is_true(isClosed(5000, 4000))
		assert.is_false(ai.IsClosed(TEAM, MEX, 5000, 4000, "room"))
	end)

	it("is stopped when it only goes to and fro, after 450 frames without getting nearer", function()
		sendTo(5000, 4000)
		local stop = assert(visit(SimpleAISupport.wiggle(X, Z, 100, 300))) -- in the first half of it gets nearer
		assert.is_true(stop >= 450 and stop <= 600)
		assert.is_true(isClosed(5000, 4000))
	end)

	it("is stopped after twice as long when the goal is more than 1500 away", function()
		sendTo(5600, 4000)
		local stop = assert(visit(SimpleAISupport.wiggle(X, Z, 90, 300)))
		assert.is_true(stop >= 900 and stop <= 1050)
	end)

	it("goes on along a way that first leads away from its goal", function()
		sendTo(5000, 4000)
		local way = { { x = 2500, z = 4000 }, { x = 2500, z = 6000 }, { x = 5000, z = 6000 }, { x = 5000, z = 4100 } }
		local goAlong = SimpleAISupport.along(way, 120)
		assert.is_nil(visit(goAlong, 1950)) -- 7900 at 120 per second take 1975 frames
		assert.is_false(isClosed(5000, 4000))
	end)

	it("is stopped after three times what the straight way takes, and 450 frames more", function()
		sendTo(4800, 4000)
		local function goRound(unit, frame)
			unit.x, unit.z = X + 400 * math.sin(frame / 100), Z + 400 * math.cos(frame / 100)
		end
		assert.are.equal(2475, visit(goRound)) -- it starts 894 away, which takes 671 frames
	end)

	it("goes on as long as it gets 48 nearer in that time", function()
		for speed, expected in pairs({ [0.15] = 2700, [0.05] = 450 }) do -- 2700 is the end for a way of 750 frames
			load()
			ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 4000, nil, 0)
			assert.are.equal(
				expected,
				visit(function(unit, frame)
					unit.x = X + speed * frame
				end)
			)
		end
	end)

	it("has as much time again after another order", function()
		ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 4000, nil, 0)
		assert.is_nil(visit(nil, 300))
		ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 5000, nil, 0)
		assert.are.equal(750, visit())
	end)

	it("is not stopped while it works or is stunned", function()
		sendTo(4100, 4000)
		builder.isWorking = true
		assert.is_nil(visit(nil, 1200))
		builder.isWorking, builder.isParalysed = nil, true
		assert.is_nil(visit(nil, 1200))
		builder.isParalysed = nil
		local now = ai.slotFrame
		assert.are.equal(now + 300, visit())
	end)

	it("tells that a building has no room where it stands beside the place without beginning it", function()
		sendTo(4140, 4000)
		assert.are.equal(300, visit())
		assert.is_true(ai.IsClosed(TEAM, MEX, 4140, 4000, "room"))
		assert.is_false(isClosed(4140, 4000))
	end)

	it("is also watched on a walk and on the way to something to repair", function()
		ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 4000, nil, 0)
		ai.areaWorkEnds[BUILDER] = 99999
		assert.are.equal(450, visit())
		assert.is_nil(ai.areaWorkEnds[BUILDER])
		assert.is_true(isClosed(5000, 4000))

		load()
		game.add(5, { defID = NANO_TURRET, team = TEAM, x = 5000, z = 4000, health = 50 })
		game.env.Spring.GiveOrderToUnit(BUILDER, REPAIR, 5, 0)
		assert.are.equal(450, visit())
		assert.is_true(isClosed(5000, 4000))

		load() -- a unit that moves tells nothing of the place
		game.add(5, { defID = TANK, team = TEAM, x = 5000, z = 4000, health = 50 })
		game.env.Spring.GiveOrderToUnit(BUILDER, REPAIR, 5, 0)
		assert.are.equal(450, visit())
		assert.is_false(isClosed(5000, 4000))
	end)

	it("is left alone while it repairs around a place, guards a factory or retreats", function()
		ai.GiveOrderAt(BUILDER, REPAIR, 5000, 50, 4000, 500, 128)
		assert.is_nil(visit(nil, 1200))
		game.add(5, { defID = SimpleAISupport.FACTORY, team = TEAM, x = 5000, z = 4000 })
		game.env.Spring.GiveOrderToUnit(BUILDER, GUARD, 5, 0)
		assert.is_nil(visit(nil, 1200))
		builder.repairs = 5 -- the engine puts that before the guard
		assert.is_nil(visit(nil, 1200))
		builder.repairs, builder.defID, ai.commanderRetreats[BUILDER] = nil, COMMANDER, true
		ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 4000, nil, 0)
		assert.is_nil(visit(nil, 1200))
	end)

	it("may take its time inside of a field of wrecks, as long as it does not stand still", function()
		ai.GiveOrderAt(BUILDER, RECLAIM, 4200, 50, 4000, 400, 64)
		assert.is_nil(visit(SimpleAISupport.wiggle(X, Z, 90, 300), 1800))
		game.units[BUILDER].x = 3000
		ai.GiveOrderAt(BUILDER, RECLAIM, 5000, 50, 4000, 400, 64)
		assert.is_not_nil(visit(SimpleAISupport.wiggle(3000, Z, 90, 300)))
		assert.is_true(isClosed(5000, 4000))
	end)

	it("does not tell of the place to which it fled, nor where a commander walks", function()
		game.units[11] = { defID = TANK, team = ENEMY, x = 4300, z = 4000, seenBy = { [0] = "los" } }
		ai.DefendConstructor(BUILDER)
		game.units[11] = nil
		local flight = assert(game.orders[1])
		assert.are.equal(CMD_MOVE, flight.cmdID)
		assert.are.equal(450, visit())
		assert.is_false(isClosed(flight.params[1], flight.params[3]))

		builder.defID = COMMANDER
		ai.GiveOrderAt(BUILDER, CMD_MOVE, 5000, 50, 4000, nil, 0)
		assert.is_not_nil(visit())
		assert.is_false(isClosed(5000, 4000))
	end)

	it("closes only the first place when it is shut in, and others again once it came out", function()
		for i, x in ipairs({ 5000, 6000, 7000 }) do
			sendTo(x, 4000)
			visit()
			assert.are.equal(i == 1, isClosed(x, 4000))
		end
		builder.x = X + 400
		sendTo(6000, 4000)
		visit()
		assert.is_true(isClosed(6000, 4000))
	end)

	it("is not shut in when it failed there more than 3,600 frames ago", function()
		for frames, expected in pairs({ [3600] = false, [3615] = true }) do
			load()
			sendTo(5000, 4000)
			local first = assert(visit())
			ai.slotFrame = first + frames - 300
			sendTo(6000, 4000)
			assert.are.equal(first + frames, visit())
			assert.are.equal(expected, isClosed(6000, 4000))
		end
	end)

	it("leaves the need out for 900 frames when it fails again where it did before", function()
		for i, leftOutUntil in ipairs({ false, 1500 }) do
			ai.GiveOrderAt(BUILDER, -SimpleAISupport.SOLAR, 4000 + 1000 * i, 50, 4000, 0, 0)
			ai.SetPlan(BUILDER, TEAM, "energy", 20, SimpleAISupport.SOLAR, nil, 4000 + 1000 * i, 4000, 0)
			assert.are.equal(300 * i, visit())
			assert.are.equal(leftOutUntil, ai.leftOutNeeds[BUILDER] and ai.leftOutNeeds[BUILDER].energy or false)
		end
		sendTo(7000, 4000)
		assert(ai.plans[BUILDER]).spot = { x = 7000, z = 4000 } -- an extractor can stand on other ones
		visit()
		assert.is_nil(assert(ai.leftOutNeeds[BUILDER]).extractor)
	end)

	describe("whose order the engine ended", function()
		-- Without a building, as when it finds no way.
		local function endOrder()
			builder.commands = 0
			ai.ReleaseStuckBuilder(BUILDER)
			assert.are.same({}, ai.plans)
			return { isClosed(5000, 4000), ai.IsClosed(TEAM, MEX, 5000, 4000, "room") }
		end

		it("did not get to the place, or found no room there", function()
			sendTo(5000, 4000)
			assert.are.same({ true, false }, endOrder())

			load(true)
			sendTo(5000, 4000)
			assert.are.same({ false, true }, endOrder())

			load()
			sendTo(5000, 4000)
			builder.x = 4900
			assert.are.same({ false, true }, endOrder())
		end)

		it("has not failed when the building was begun, nor as a commander", function()
			sendTo(5000, 4000)
			ai.StartPlan(BUILDER, MEX)
			assert.are.same({ false, false }, endOrder())
			builder.defID = COMMANDER
			sendTo(5000, 4000)
			builder.commands = 0
			ai.ReleaseStuckBuilder(BUILDER)
			assert.is_not_nil(ai.plans[BUILDER]) -- which ends as before
			assert.is_false(isClosed(5000, 4000))
		end)

		it("has not failed with work without a building", function()
			ai.GiveOrderAt(BUILDER, RECLAIM, 5000, 50, 4000, 400, 64)
			ai.SetPlan(BUILDER, TEAM, "wreck", 1)
			builder.commands = 0
			ai.ReleaseStuckBuilder(BUILDER)
			assert.is_false(isClosed(5000, 4000))
		end)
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

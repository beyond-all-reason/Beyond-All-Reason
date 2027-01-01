-- luarules/simpleai/army.lua and waves.lua: how the members of a wave stay together, march in lines at one pace, attack from
-- the weaker side and join each other, and what stays behind them. army_spec.lua has the rest. Each rule is off unless a case
-- has its dial.
-- targets.lua knows one target. Units go nowhere by themselves.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, ROCKET, ARTILLERY = SimpleAISupport.TANK, SimpleAISupport.ROCKET_TANK, SimpleAISupport.ARTILLERY
local AA, RADAR_CAR, JAMMER = SimpleAISupport.AA_TANK, SimpleAISupport.RADAR_CAR, SimpleAISupport.JAMMER_CAR
local PLANE, NANO_TURRET = SimpleAISupport.PLANE, SimpleAISupport.NANO_TURRET
local MOVE, FIGHT = 10, 16
local TURN = 15
local BASE, RALLY, GATHER, TARGET = 1000, 1600, 5800, 7000 -- x of these places, all at a z of 4000
local Z = 4000
local FOUR = { TANK, TANK, TANK, TANK }

-- All that fight on the ground are as strong as a TANK, so that no fifth of four stays at home.
local UNIT_DEFS = table.shallowCopy(SimpleAISupport.SQUAD_DEFS)
for _, unitDefID in ipairs({ ROCKET, ARTILLERY }) do
	UNIT_DEFS[unitDefID] = table.merge(UNIT_DEFS[unitDefID], { metalCost = 200, health = UNIT_DEFS[TANK].health })
end

describe("SimpleAI's squads", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext
	local units ---@type table<integer, SimpleAISpecWorldUnit>
	local target ---@type { x: number, z: number, kind: string? }?
	local frame ---@type integer

	local OFF = {
		firstWave = 0,
		waveSeconds = 0,
		waveMetal = 500,
		marginMobile = 0,
		marginFixed = 0,
		memory = 0,
		contact = 0,
		leave = 0,
		route = 0,
		fallback = 0,
		guard = 0,
		retreat = 0,
		scout = math.huge,
		escorts = 0,
		mend = 0,
		gather = 0.6,
		regather = math.huge,
		lines = 0,
		pace = 0,
		moveState = 2,
		flank = 0,
		regroup = 0,
	}

	local function add(unitID, defID, x)
		units[unitID] = { defID = defID, team = 0, x = x or RALLY, z = Z }
	end

	-- One turn after the other. Returns the orders of the last one: unitID -> x, order.
	local function turns(count)
		for _ = 1, count or 1 do
			game.orders = {}
			game.run(frame, frame + TURN - 1)
			frame = frame + TURN
		end
		local goals, orders = {}, {}
		for _, order in ipairs(game.orders) do
			if not SimpleAISupport.isState(order.cmdID) then
				assert.is_nil(goals[order.unitID], "two orders")
				goals[order.unitID], orders[order.unitID] = order.params[1], order.cmdID
			end
		end
		return goals, orders
	end

	---@param setup table?
	local function load(types, dials, setup)
		units, frame, target = {}, 0, { x = TARGET, z = Z }
		for unitID, defID in ipairs(types) do
			add(unitID, defID)
		end
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = UNIT_DEFS,
			units = units,
			metalSpots = {},
			dials = table.merge(table.merge(SimpleAISupport.ROUND_6_OFF, OFF), dials or {}),
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
				["targets.lua"] = function(context)
					context.BestTarget = function(teamID, kind)
						local cell = target and context.CellAt(target.x, target.z)
						local isLeftOut = (context.armies[teamID].skip[cell] or 0) > context.slotFrame
						if target and not isLeftOut and (target.kind or kind) == kind or (target and kind == "air") then
							return target.x, target.z, cell
						end
					end
					context.NextPlace = function() end
				end,
			},
		}
		for key, value in pairs(setup or {}) do
			world[key] = value
		end
		game = SimpleAISupport.load(world)
		ai = assert(game.ai)
		game.gadget:Initialize()
		ai.commanderHome[0] = { x = BASE, z = Z }
	end

	---@return any a SimpleAIGroup, nil when so many are not out
	local function wave(i)
		return ai.armies[0].waves[i or 1]
	end

	-- What the unit has to do at the moment.
	local function orderOf(unitID)
		local order = assert(units[unitID].orders)[1] ---@type any
		return { order.cmdID, order.params[1] }
	end

	-- Something is known at the target, so that nobody finds it empty.
	local function know(x, z, strength)
		SimpleAISupport.know(ai, ai.CellAt(x, z), { fixed = strength })
	end

	-- A wave with its orders, and nobody at home when a fifth of it is less than its smallest unit.
	local function launch(types, dials, setup)
		load(types, dials, setup)
		know(TARGET, Z, 1)
		turns()
		return turns()
	end

	local function put(x, ...)
		for _, unitID in ipairs({ ... }) do
			units[unitID].x = x
		end
	end

	-- What was at its target is gone, and there is something at another place.
	local function moveTarget(nextX)
		local cell = wave().cell ---@type integer
		know(wave().target.x, Z, 0)
		ai.viewOf[0].lookedAt[cell] = math.huge
		target = { x = nextX, z = Z }
		know(nextX, Z, 1)
	end

	-- All four are at their gathering place and then on their way to the target.
	local function attack(dials, setup)
		launch(FOUR, dials, setup)
		put(GATHER, 1, 2, 3, 4)
		turns()
		local goals, orders = turns()
		assert.are.equal("attack", wave().state)
		return goals, orders
	end

	local function lose(unitID)
		game.gadget:MetaUnitRemoved(unitID, units[unitID].defID, 0)
		units[unitID] = nil
	end

	local function isIn(unitID, group)
		return ai.groupOf[unitID] == group
	end

	describe("keep units without a use at the front", function()
		local ESCORTED = { TANK, TANK, TANK, TANK, AA, RADAR_CAR, JAMMER }

		it("500 behind their centre on the side of home, on an order to move, renewed after 300", function()
			launch(ESCORTED)
			local goals, orders = turns()
			assert.are.same({ [5] = 1100, [6] = 1100, [7] = 1100 }, goals)
			put(3000, 1, 2, 3, 4)
			assert.are.same({}, (turns())) -- they are seen there at the end of this turn
			goals, orders = turns()
			assert.are.same({ [5] = 2500, [6] = 2500, [7] = 2500 }, goals)
			assert.are.same({ [5] = MOVE, [6] = MOVE, [7] = MOVE }, orders)
			put(3300, 1, 2, 3, 4)
			assert.are.same({}, (turns(2)))
			put(3301, 1, 2, 3, 4)
			assert.are.equal(2801, turns(2)[5])
		end)

		it("at the centre when nobody can stand behind it", function()
			launch(ESCORTED, {}, {
				groundHeight = function(x)
					return x > 2400 and x < 2600 and -50 or 50
				end,
			})
			put(3000, 1, 2, 3, 4)
			assert.are.equal(3000, turns(2)[5])
		end)

		it("without waiting for them or following how far they are", function()
			launch(ESCORTED, { gather = 1 })
			assert.are.equal(800, wave().threat)
			put(5000, 5, 6, 7)
			turns()
			assert.are.equal(RALLY, wave().place.x)
			put(GATHER, 1, 2, 3, 4)
			assert.are.equal(TARGET, turns(2)[1])
		end)

		it("only as long as somebody else is left", function()
			launch(ESCORTED)
			put(3000, 1, 2, 3, 4, 5, 6, 7)
			turns(2)
			lose(1)
			lose(2)
			lose(3)
			turns()
			assert.is_truthy(wave())
			lose(4)
			local goals, orders = turns()
			assert.is_nil(wave())
			assert.are.same({ [5] = RALLY, [6] = RALLY, [7] = RALLY }, goals)
			assert.are.equal(MOVE, orders[5])
		end)

		it("and at the rally point during an alarm at home", function()
			load({ TANK, AA, RADAR_CAR })
			turns()
			put(3000, 1, 2, 3)
			ai.armies[0].alarm = { x = 2000, z = Z, strength = 100, answerAt = 0, last = 14 }
			local goals, orders = turns()
			assert.are.same({ 2000, RALLY, RALLY }, goals)
			assert.are.same({ FIGHT, MOVE, MOVE }, orders)
		end)

		it("and let them walk from an armed enemy that they see, once, and then come back", function()
			for name, isSeen in pairs({ ["in sight"] = true, ["unseen"] = false }) do
				launch(ESCORTED)
				turns()
				put(1900, 5) -- on the way to 1100
				units[9] = { defID = TANK, team = 1, x = 2300, z = Z, seenBy = { [0] = isSeen and "los" or nil } }
				local goals, orders = turns()
				assert.are.equal(isSeen and 1400 or nil, goals[5], name)
				assert.are.equal(isSeen and MOVE or nil, orders[5], name)
				assert.is_nil(goals[1])
				assert.are.same({}, (turns(3))) -- it goes on
				put(1800, 5)
				units[5].commands = 0
				assert.are.equal(isSeen and 1300 or nil, turns()[5], name) -- the enemy is still there
				units[9], units[5].commands = nil, 0
				assert.are.equal(isSeen and 1100 or nil, turns()[5], name)
			end
		end)
	end)

	describe("stay together", function()
		it("until the share of their dial has arrived", function()
			for gather, state in pairs({ [0.75] = "attack", [0.8] = "march" }) do
				launch(FOUR, { gather = gather })
				put(GATHER, 1, 2, 3)
				turns(2)
				assert.are.equal(state, wave().state)
			end
		end)

		it("without counting those that arrived and died", function()
			launch(FOUR, { gather = 0.7 })
			put(GATHER, 1, 2)
			turns(2)
			assert.are.same({ 400, 800 }, { wave().arrived, wave().expected })
			lose(1)
			lose(2)
			put(GATHER, 3)
			turns(2)
			assert.are.same({ "march", 200, 400 }, { wave().state, wave().arrived, wave().expected })
			put(GATHER, 4)
			turns(2)
			assert.are.equal("attack", wave().state)
		end)

		it("again before a next target that is further than their dial says", function()
			for name, case in pairs({
				["2,200 away"] = { nextX = 4800, state = "attack", goal = 4800 },
				["further"] = { nextX = 4799, state = "march", goal = 5999 }, -- 1,200 before it
				["further, without the dial"] = { nextX = 4799, state = "attack", goal = 4799, regather = math.huge },
			}) do
				attack({ regather = case.regather or 2200 })
				moveTarget(case.nextX)
				local goals, orders = turns()
				assert.are.same({ case.state, case.goal, FIGHT }, { wave().state, goals[1], orders[1] }, name)
			end
		end)

		it("for 90 seconds after the first one arrived at most", function()
			for name, case in pairs({
				["with the dial"] = { regather = 1800, last = "march", state = "attack" },
				["without it they are stuck after 60"] = { regather = math.huge, last = "none", state = "none" },
			}) do
				launch(FOUR, { regather = case.regather })
				put(GATHER, 1)
				put(3000, 2, 3, 4)
				turns()
				turns(2700 / TURN)
				assert.are.equal(case.last, wave() and wave().state or "none", name)
				turns()
				assert.are.equal(case.state, wave() and wave().state or "none", name)
			end
		end)

		it("without waiting for a unit that comes back from its repair", function()
			launch(FOUR, { gather = 1 })
			local group = wave()
			ai.LeaveGroup(4)
			assert.are.equal(600, group.threat)
			assert.is_true(ai.RejoinGroup(4, TANK, group, false))
			assert.are.same({ 800, 800 }, { group.threat, group.launched })
			put(GATHER, 1, 2, 3)
			assert.are.equal(GATHER, turns()[4])
			turns()
			assert.are.equal("attack", group.state)
			assert.are.equal(4, group.count)
		end)
	end)

	it("take a repaired unit back only as long as they are out and it is not lost on the way from home", function()
		for name, case in pairs({
			["near them"] = { x = 3000, isBack = true },
			["3,000 from them"] = { x = 2000, isBack = true },
			["further"] = { x = 1999, isBack = false },
			["further, without the dial"] = { x = 1999, isBack = true, regroup = 0 },
			["further, but with the base further still"] = { x = 8100, isBack = true },
			["further, from a forward point"] = { x = 1999, wasAhead = true, isBack = true },
			["after their end"] = { x = 5000, wasAhead = true, isBack = false, isOver = true },
		}) do
			launch(FOUR, { regroup = case.regroup or 1, regather = 1800 })
			local group = wave()
			put(5000, 1, 2, 3, 4)
			turns(2)
			ai.LeaveGroup(4)
			units[4].x = case.x
			if case.isOver then
				lose(1)
				lose(2)
				lose(3)
				turns()
			end
			assert.are.equal(case.isBack, ai.RejoinGroup(4, TANK, group, case.wasAhead or false), name)
			assert.are.equal(case.isBack, isIn(4, group), name)
			if case.isBack and case.wasAhead then -- it stays theirs on the way, but only until it was near them once
				turns(3)
				assert.is_true(isIn(4, group), name)
				assert.are.same({ MOVE, 5000 }, orderOf(4), name)
				units[4].x = 5000
				turns(2)
				units[4].x = case.x
				turns(3)
				assert.is_false(isIn(4, group), name)
			end
		end
		load({ TANK })
		turns()
		local home = ai.armies[0].home
		ai.LeaveGroup(1)
		assert.is_false(ai.RejoinGroup(1, TANK, home, false))
	end)

	it("count a unit that comes back only once it is within 600 of them", function()
		launch(FOUR, { regroup = 1 })
		put(5000, 1, 2, 3, 4)
		turns(2)
		local group = wave()
		ai.LeaveGroup(4)
		units[4].x = 4000
		assert.is_true(ai.RejoinGroup(4, TANK, group, false))
		turns(2)
		assert.are.equal(600, group.present)
		assert.are.same({ MOVE, 5000 }, orderOf(4))
		units[4].x = 4400
		turns(2)
		assert.are.equal(800, group.present)
	end)

	describe("stand in lines", function()
		-- With a range of 300, 300, 500 and 1,000.
		local MIXED = { TANK, TANK, ROCKET, ARTILLERY }
		local LINES = { lines = 1 }

		it("by their range, on the march and at the attack", function()
			assert.are.same({ GATHER, GATHER, 5650, 5400 }, (launch(MIXED, LINES)))
			put(5400, 1, 2, 3, 4)
			turns()
			assert.are.same({ TARGET, TARGET, 6850, 6600 }, (turns()))
			assert.are.same({ GATHER, GATHER, GATHER, GATHER }, (launch(MIXED)))
		end)

		it("and arrive in their own line", function()
			for x, arrived in pairs({ [4900] = 200, [4899] = 0 }) do
				launch(MIXED, { lines = 1, gather = 1 })
				put(x, 4)
				turns(2)
				assert.are.equal(arrived, wave().arrived)
			end
		end)

		it("unless there is no ground for the line", function()
			local goals = launch(MIXED, LINES, {
				groundHeight = function(x, z)
					return x > 5300 and x < 5500 and math.abs(z - Z) < 300 and -50 or 50 -- a lake on the way
				end,
			})
			assert.are.same({ GATHER, GATHER, 5650, GATHER }, goals)
		end)
	end)

	describe("march at one pace", function()
		local FAST = { TANK, TANK, ROCKET, AA }
		local PACE = { pace = 1 }

		local function limits()
			local found = {}
			for unitID, unit in pairs(units) do
				found[unitID] = unit.speedLimit
			end
			return found
		end

		it("that of the slowest, but not under 45, and without a limit at the attack", function()
			launch(FAST, PACE)
			turns() -- in which the anti-air unit gets its first goal, behind the others and without a limit
			assert.are.same({ 50, 50 }, limits())
			put(GATHER, 1, 2, 3)
			turns(2)
			assert.are.equal("attack", wave().state)
			assert.are.same({}, limits())

			launch({ TANK, TANK, ROCKET, ARTILLERY }, PACE)
			assert.are.same({ 45, 45, 45 }, limits())
			launch(FAST)
			assert.are.same({}, limits())
		end)

		it("with one order each, counted with those of the army", function()
			local many = {}
			for unitID = 1, 60 do
				many[unitID] = unitID == 60 and ARTILLERY or TANK
			end
			launch(many, PACE)
			turns(2)
			local perFrame = {}
			for unitID = 1, 60 do
				assert.are.equal(isIn(unitID, wave()) and unitID < 60 and 45 or nil, units[unitID].speedLimit)
			end
			assert.are.same({}, game.orders)
			for unitID = 61, 200 do -- more than eight in each frame
				many[unitID] = TANK
			end
			load(many, PACE)
			know(TARGET, Z, 1)
			for _ = 1, 8 do
				turns()
				for _, order in ipairs(game.orders) do
					perFrame[order.frame] = (perFrame[order.frame] or 0) + 1
				end
			end
			assert.are.equal(45, units[199].speedLimit)
			for _, count in pairs(perFrame) do
				assert.is_true(count <= 8)
			end
		end)

		it("but not a unit that goes away for its repair, home or towards them", function()
			launch(FAST, { pace = 1, mend = 0.5 })
			assert.are.equal(50, units[1].speedLimit)
			units[1].health = 40
			turns()
			assert.is_truthy(ai.inRepair[1])
			assert.is_nil(units[1].speedLimit)

			units[2].health = 100
			ai.armies[0].alarm = { x = RALLY, z = Z, strength = 9999, answerAt = 0, last = frame }
			assert.are.equal(50, units[2].speedLimit)
			turns()
			assert.is_nil(wave())
			assert.is_nil(units[2].speedLimit)

			launch(FAST, { pace = 1, regroup = 1 })
			put(5000, 1, 3, 4)
			put(3000, 2)
			turns(3)
			assert.are.same({ 50 }, limits()) -- the second one stayed behind
			assert.are.same({ MOVE, 5000 }, orderOf(2))
		end)

		it("but not a guard, which is taken from those of a wave that just ended", function()
			launch({ TANK, TANK, TANK, TANK, TANK, ROCKET }, { pace = 1, escorts = 1 })
			put(1200, 1) -- it was left at home, and the guard is the one nearest to the builder
			know(TARGET, Z, 0)
			ai.viewOf[0].lookedAt[wave().cell], target = math.huge, nil
			ai.PlanArmy(0)
			assert.is_nil(wave())
			add(9, SimpleAISupport.CONSTRUCTOR)
			units[9].commands = 1 -- a builder without work needs no guard
			ai.AskEscort(9, 0, 7000, Z)
			local guardID = assert(ai.guardOf[9])
			assert.are.equal(50, units[guardID].speedLimit)
			turns()
			assert.is_true(isIn(guardID, ai.armies[0].guards))
			assert.is_nil(units[guardID].speedLimit)
		end)

		it("never for a team that the game refuses it to", function()
			launch(FAST, PACE)
			ai.isAdopted[0] = true
			target = { x = TARGET, z = Z }
			for unitID = 11, 14 do
				add(unitID, TANK)
			end
			turns(2)
			assert.are.equal(4, wave(2).count)
			assert.is_nil(wave(2).pace)
		end)
	end)

	describe("come to their target", function()
		local function gatherAt(flank, strong)
			load(FOUR, { flank = flank })
			for _, place in ipairs(strong) do
				know(place[1], place[2], 100)
			end
			turns(2)
			local goal = wave().goal
			return { math.floor(goal.x + 0.5), math.floor(goal.z + 0.5) }
		end

		it("from the side where the fewest enemies are known, straight on in a tie", function()
			-- The sides in the order in which they are compared, and an enemy beside each one that no other side is near to.
			local SIDES = { { 5800, 4000 }, { 6152, 3152 }, { 6152, 4848 }, { 7000, 2800 }, { 7000, 5200 } }
			local ENEMIES = { { 5400, 4000 }, { 5700, 3000 }, { 5700, 5200 }, { 7000, 2300 }, { 7000, 5700 } }
			-- On the way to the fourth side two enemies are close together, so that one is never taken.
			for count, side in pairs({ [0] = 1, 2, 3, 5, 5, 1 }) do
				local strong = { unpack(ENEMIES, 1, count) }
				assert.are.same(SIDES[side], gatherAt(1, strong))
				assert.are.same(SIDES[1], gatherAt(0, strong))
			end
		end)
	end)

	describe("leave out a member that is away", function()
		local REGROUP = { regroup = 1 }

		it("over 1,200 from their centre, and send it there until it is within 600", function()
			-- The centre is at 3000 and, as long as it counts, a quarter of the way to the fourth.
			for name, case in pairs({
				["1,200 away"] = { x = 4600, present = 800 },
				["further"] = { x = 4601, present = 600 },
				["further back"] = { x = 1399, present = 600 },
				["without the dial"] = { x = 4601, present = 800, regroup = 0 },
			}) do
				launch(FOUR, { regroup = case.regroup or 1 })
				put(3000, 1, 2, 3, 4)
				turns(2)
				units[4].x = case.x
				turns(3)
				local isAway = case.present == 600
				assert.are.equal(case.present, wave().present, name)
				local expected = isAway and { MOVE, 3000 } or { FIGHT, GATHER }
				assert.are.same(expected, orderOf(4), name)
				assert.are.equal(4, wave().count)
				if isAway then
					units[4].x = 3601
					turns(2)
					assert.are.equal(600, wave().present, name)
					units[4].x = 3600
					turns()
					assert.are.equal(GATHER, turns()[4], name) -- it goes on with them
					assert.are.equal(800, wave().present, name)
				end
			end
		end)

		it("from what has to gather, from the odds and from the test whether they are beaten", function()
			launch(FOUR, { regroup = 1, gather = 1 })
			put(GATHER, 1, 2)
			put(3000, 3, 4)
			-- The middle is 1,400 from each half, so the first member counts as the centre.
			turns(2)
			assert.are.same({ 400, "attack" }, { wave().present, wave().state })

			for retreat, isOut in pairs({ [0.75] = true, [0.76] = false }) do
				launch(FOUR, { regroup = 1, retreat = retreat })
				put(3000, 1, 2, 3)
				put(5000, 4)
				know(TARGET, Z, 9999)
				turns(2)
				assert.are.equal(isOut, wave() ~= nil)
			end

			for strength, isOut in pairs({ [857] = true, [858] = false }) do -- 0.7 of it is 600
				launch(FOUR, { regroup = 1, marginMobile = 1, marginFixed = 1 })
				put(GATHER, 1, 2, 3)
				put(3000, 4)
				know(TARGET, Z, strength)
				target = nil
				turns(2)
				assert.are.equal(isOut, wave() ~= nil)
			end
		end)

		it("and send it home when it is over 3,000 away and nearer to the base", function()
			for name, case in pairs({
				["near the base"] = { x = 1000, isHome = true },
				["not so far"] = { x = 2600, isHome = false },
				["near the enemy"] = { x = 8100, middle = 4600, isHome = false },
			}) do
				launch(FOUR, REGROUP)
				put(case.middle or 5000, 1, 2, 3, 4)
				turns(2)
				units[4].x = case.x
				turns(3)
				assert.are.equal(case.isHome, isIn(4, ai.armies[0].home), name)
				assert.are.equal(case.isHome and 3 or 4, wave().count, name)
			end
		end)

		it("but no aircraft, which waits at the centre for a second attack", function()
			attack({ regroup = 1, regather = 1800 })
			add(9, PLANE)
			turns() -- it comes to those at home, and with the next attack to the others
			ai.armies[0].nextWaveAt = math.huge
			moveTarget(6600)
			assert.are.equal(6600, turns()[9])
			assert.is_true(isIn(9, wave()))
			turns()
			assert.are.equal(890, wave().present) -- though it is far behind

			moveTarget(3000)
			local goals, orders = turns()
			assert.are.equal("march", wave().state)
			assert.are.same({ GATHER, MOVE }, { goals[9], orders[9] }) -- where the others are
			assert.are.same({ 4200, FIGHT }, { goals[1], orders[1] })
			put(4200, 1, 2, 3, 4)
			turns(2)
			assert.are.equal("attack", wave().state)
		end)
	end)

	describe("take in", function()
		it("a unit without a squad that stands near them and far from home", function()
			for name, case in pairs({
				["near them"] = { x = 4000, joins = true },
				["not so near"] = { x = 3999, joins = false },
				["near them, but close to home"] = { x = 2500, wave = 3000, joins = false },
				["near them, a little further from home"] = { x = 2501, wave = 3000, joins = true },
				["during an alarm at home"] = { x = 4000, joins = false, alarm = true },
				["without the dial"] = { x = 4000, joins = false, regroup = 0 },
				["an anti-air unit"] = { x = 4000, joins = true, defID = AA },
				["an aircraft"] = { x = 4000, joins = false, defID = PLANE },
				["a construction turret"] = { x = 4000, joins = false, defID = NANO_TURRET },
			}) do
				launch(FOUR, { regroup = case.regroup or 1 })
				put(case.wave or 5000, 1, 2, 3, 4)
				turns(2)
				if case.alarm then
					ai.armies[0].alarm = { x = 2000, z = Z, strength = 1, answerAt = 0, last = frame }
				end
				ai.armies[0].nextWaveAt = math.huge
				add(9, case.defID or TANK, case.x)
				local goals = turns()
				assert.are.equal(case.joins, isIn(9, wave()), name)
				if case.joins and not case.defID then
					assert.are.equal(GATHER, goals[9], name)
					turns()
					assert.are.same({ 1000, 800 }, { wave().launched, wave().expected }, name) -- nobody waits for it
				end
			end
		end)

		-- The first wave, of the given number of tanks, is at 3000 and goes for 7000; the second one is new, for 7500.
		local function meet(first, second, x, dials)
			local types = {}
			for unitID = 1, first do
				types[unitID] = TANK
			end
			launch(types, table.merge({ regroup = 1, waveMetal = 200, firstWave = 0 }, dials or {}))
			local one = wave()
			ai.armies[0].nextWaveAt = math.huge
			for unitID = 1, first do
				put(isIn(unitID, one) and 3000 or RALLY, unitID)
			end
			for unitID = 51, 50 + second do
				add(unitID, TANK)
			end
			target = { x = 7500, z = Z }
			know(7500, Z, 1)
			turns()
			ai.armies[0].nextWaveAt = 0
			turns()
			local other = wave(2)
			ai.armies[0].nextWaveAt = math.huge
			for unitID, unit in pairs(units) do
				unit.x = isIn(unitID, other) and x or unit.x
			end
			turns(2)
			return one, other
		end

		it("a small squad near them, for their own target", function()
			local one, other = meet(9, 2, 4000)
			assert.are.same({ one }, ai.armies[0].waves)
			assert.are.equal(TARGET, one.target.x)
			assert.are.same({ 0, "joined" }, { other.count, other.endedBy })
			assert.is_true(isIn(51, one) and isIn(52, one))
			assert.are.equal(one.threat, one.launched)
			assert.are.same({ FIGHT, GATHER }, orderOf(51))

			one, other = meet(2, 9, 4000) -- the new one is larger
			assert.are.same({ other }, ai.armies[0].waves)
			assert.is_true(isIn(1, other) and isIn(2, other))
			assert.are.equal(7500, other.target.x)
		end)

		it("a repaired unit whose squad joined them, or joined one that did", function()
			for _, isTwice in ipairs({ false, true }) do
				local one, other = meet(9, 2, 4001)
				assert.are.equal(3, other.count)
				ai.LeaveGroup(52)
				local away = units[52]
				units[52] = nil -- so that it is not visited
				for unitID, unit in pairs(units) do
					unit.x = isIn(unitID, other) and 4000 or unit.x
				end
				turns(2)
				assert.are.equal(one, wave())
				assert.is_nil(wave(2))
				units[52] = away
				local left = isTwice and { teamID = 0, joined = other } --[[@as SimpleAIGroup]] or other
				assert.is_true(ai.RejoinGroup(52, TANK, left, true))
				assert.is_true(isIn(52, one))
				assert.are.equal(one.threat, one.launched) -- they never launched it
			end
		end)

		it("no squad that is further away or large itself, and none without the dial", function()
			for name, case in pairs({
				-- How many they are, with those that the first one left at home.
				["three beside eight, 1,001 away"] = { 9, 2, 4001, 2 },
				["three beside eight, 1,000 away"] = { 9, 2, 4000, 1 },
				["four beside eight"] = { 9, 3, 4000, 1 }, -- half as strong, but few
				["six beside eight"] = { 9, 6, 4000, 2 },
				["six beside sixteen"] = { 20, 3, 4000, 1 },
				["seven beside sixteen"] = { 20, 4, 4000, 2 },
				["three beside eight, without the dial"] = { 9, 2, 4000, 2, { regroup = 0 } },
			}) do
				meet(case[1], case[2], case[3], case[5])
				assert.are.equal(case[4], #ai.armies[0].waves, name)
			end
		end)
	end)
end)

-- luarules/simpleai/repair.lua: which damaged units leave their group, where they wait, and when they come back.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, SCOUT, PLANE, FACTORY, NANO =
	SimpleAISupport.TANK,
	SimpleAISupport.SCOUT,
	SimpleAISupport.PLANE,
	SimpleAISupport.FACTORY,
	SimpleAISupport.NANO_TURRET
local MOVE, FIGHT, REPAIR, SHIFT = 10, 16, 40, 32
local TURN = 15
local PLANT, TURRET, SECOND_TURRET = 1, 2, 3
local START = 3 * TURN -- frame in which the units are damaged
local QUIET = {
	mend = 0.5,
	scout = math.huge,
	regroup = 0,
	lines = 0,
	pace = 0,
	flank = 0,
	contact = 0,
	leave = 0,
	route = 0,
	fallback = 0,
	guard = 0,
	memory = 0,
}

describe("SimpleAI's damaged units", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext
	local units ---@type table<integer, SimpleAISpecWorldUnit>
	local target ---@type { x: number, z: number }?
	local rejoined ---@type integer[][] unitID, unitDefID and number of the group's goal

	-- The main factory is at 2000, 2000 with its exit towards the south, a turret beside it at 2200, and home gathers in the
	-- east, at 2600. Behind the turret, as seen from the exit, is 2200, 1800.
	---@param setup table?
	local function load(setup)
		setup = setup or {}
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = SimpleAISupport.BUILDER_DEFS,
			metalSpots = {},
			units = units,
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
				["targets.lua"] = function(context)
					context.BestTarget = function(_, _, _, _, force)
						if force == context.levelOf[0].waveMetal then -- where to gather
							return 8000, 2000
						elseif target then
							return target.x, target.z, context.CellAt(target.x, target.z)
						end
					end
					context.NextPlace = function() end
				end,
			},
		}
		for key, value in pairs(setup) do
			world[key] = value
		end
		world.dials = table.merge(table.merge(SimpleAISupport.ROUND_6_OFF, QUIET), setup.dials or {})
		game = SimpleAISupport.load(world)
		ai = assert(game.ai)
		game.gadget:Initialize()
		ai.commanderHome[0] = { x = 2000, z = 2000 }
		rejoined = {}
		ai.RejoinGroup = function(unitID, unitDefID, group)
			rejoined[#rejoined + 1] = { unitID, unitDefID, group.order }
			return false -- as when that group is over
		end
	end

	local function add(unitID, defID, x, z)
		units[unitID] = { defID = defID, team = 0, x = x, z = z or 2000 }
	end

	-- One turn of the team. The factory gets no orders here.
	local function turn(frame)
		game.orders = {}
		units[PLANT].queue = 5
		game.run(frame, frame + TURN - 1)
	end

	-- Of a unit in the last turn.
	local function ordersOf(unitID)
		local found = {} ---@type any[]
		for _, order in ipairs(game.orders) do
			if order.unitID == unitID then
				found[#found + 1] = order
			end
		end
		return found
	end

	-- Whether it got an order in the last turn to walk to that place, give or take the spread of the units.
	local function isSentTo(unitID, x, z)
		local order = ordersOf(unitID)[1]
		return order ~= nil
			and order.cmdID == MOVE
			and math.abs(order.params[1] - x) <= 64
			and math.abs(order.params[3] - z) <= 64
	end

	local function isAway(unitID)
		return ai.inRepair[unitID] ~= nil
	end

	-- Tanks from ID 11 on at the rally point. The first fifth of them stays there, the others are a wave.
	local function loadWave(setup)
		for unitID = 11, 15 do
			add(unitID, TANK, 2600)
		end
		target = { x = 7000, z = 2000 }
		load(setup)
		for frame = 0, 2 * TURN, TURN do
			turn(frame)
		end
		local wave = ai.armies[0].waves[1] --[[@as SimpleAIGroup]]
		assert.are.equal(4, wave.count)
		return wave
	end

	-- Tanks from ID 11 on at home, which have nowhere to go.
	local function loadHome(count, setup)
		for unitID = 11, 10 + count do
			add(unitID, TANK, 2600)
		end
		load(setup)
		for frame = 0, 2 * TURN, TURN do
			turn(frame)
		end
		assert.are.equal(count, ai.armies[0].home.count)
		return ai.armies[0].home
	end

	-- A tank of the wave that has reached the turret in the turn at START + TURN.
	local function loadArrived(health, setup)
		local wave = loadWave(setup)
		units[12].health = health
		turn(START)
		assert.is_true(isAway(12))
		units[12].x, units[12].z, units[12].commands = 2200, 1800, 0
		turn(START + TURN)
		return wave
	end

	local function setAlarm(isFar, strength)
		local alarm = { x = 1000, z = 2000, strength = strength or 1, answerAt = 0, last = game.frame, isFar = isFar }
		ai.armies[0].alarm = alarm
	end

	local function reset()
		units, target = {}, nil
		add(PLANT, FACTORY, 2000)
		add(TURRET, NANO, 2200)
	end
	before_each(reset)

	it("leave a wave below the share of their level and go behind the turret", function()
		for health, isDamaged in pairs({ [49] = true, [50] = false, [51] = false }) do
			local wave = loadWave()
			units[12].health = health
			turn(START)
			assert.are.equal(isDamaged, isAway(12))
			assert.are.equal(isDamaged, isSentTo(12, 2200, 1800))
			assert.are.same({ isDamaged and 600 or 800, 800 }, { wave.threat, wave.launched })
			assert.are.equal(isDamaged, ai.groupOf[12] == nil)
			turn(START + TURN)
			assert.are.same({}, ordersOf(12))
		end
	end)

	it("have a turret that repairs them as long as they are there, and then goes on with its work", function()
		loadArrived(40)
		local first, second = unpack(ordersOf(TURRET))
		assert.are.same({ REPAIR, { 12, 2200, 0, 2000, 300 }, 0 }, { first.cmdID, first.params, first.options })
		assert.are.same({ FIGHT, SHIFT }, { second.cmdID, second.options })
		units[13].health, units[13].x, units[13].z = 40, 2200, 1700
		turn(START + 2 * TURN)
		turn(START + 3 * TURN)
		assert.is_true(isAway(13))
		assert.are.same({}, ordersOf(TURRET)) -- it is busy with the first one
		units[12].health = 95
		turn(START + 4 * TURN)
		turn(START + 5 * TURN)
		assert.are.equal(13, (select(4, game.env.Spring.GetUnitCurrentCommand(TURRET))))
	end)

	it("ask no turret before they are close to it", function()
		loadWave()
		units[12].health = 40
		turn(START)
		units[12].x, units[12].z = 2200, 1699 -- 301 away
		turn(START + TURN)
		assert.are.same({}, ordersOf(TURRET))
		units[12].z = 1700
		turn(START + 2 * TURN)
		assert.are.equal(2, #ordersOf(TURRET))
	end)

	it("go back to the attack group that they left when they are healed, and to no other one", function()
		local wave = loadArrived(40)
		turn(START + 2 * TURN)
		assert.are.same({}, rejoined)
		units[12].health = 95
		turn(START + 3 * TURN)
		assert.are.same({ { 12, TANK, wave.order } }, rejoined)

		loadArrived(40)
		turn(START + TURN + 1800) -- it waited in vain
		assert.are.same({ {}, false }, { rejoined, isAway(12) })

		reset()
		loadHome(5)
		units[12].health = 40
		turn(START)
		units[12].health = 95
		turn(START + TURN)
		assert.are.same({ {}, false }, { rejoined, isAway(12) })
	end)

	it("join those at home when they are healed and that group is over", function()
		for health, isHealed in pairs({ [94] = false, [95] = true }) do
			loadArrived(40)
			units[12].health = health
			turn(START + 2 * TURN)
			assert.are.equal(not isHealed, isAway(12))
			assert.are.equal(isHealed, ai.groupOf[12] == ai.armies[0].home)
			assert.are.equal(isHealed, isSentTo(12, 2600, 2000))
			units[12].health = 40 -- it may go again at once
			turn(START + 3 * TURN)
			assert.is_true(isAway(12))
		end
	end)

	it("wait a minute at the turret for their repair, and do not go again for three", function()
		loadArrived(40)
		local arrival = START + TURN
		turn(arrival + 1800 - TURN)
		assert.is_true(isAway(12))
		turn(arrival + 1800)
		assert.is_false(isAway(12))
		assert.is_true(ai.groupOf[12] == ai.armies[0].home)
		turn(arrival + 1800 + 5400 - TURN)
		assert.is_false(isAway(12))
		turn(arrival + 1800 + 5400)
		assert.is_true(isAway(12))
	end)

	it("may go again at once when they are healed just as their minute ends", function()
		loadArrived(40)
		units[12].health = 95
		turn(START + TURN + 1800)
		assert.is_false(isAway(12))
		units[12].health = 40
		turn(START + 2 * TURN + 1800)
		assert.is_true(isAway(12))
	end)

	-- The game gives every unit a little health per second after a minute without damage.
	it("wait no longer when they only heal by themselves", function()
		loadArrived(40)
		for frame = START + 2 * TURN, START + TURN + 1800, TURN do
			units[12].health = 40 + frame / 150
			turn(frame)
		end
		assert.is_false(isAway(12))
	end)

	it("are sent again 600 frames after their order when they stopped before they were there", function()
		loadWave()
		units[12].health = 40
		turn(START)
		units[12].commands = 0
		turn(START + 600 - TURN)
		assert.are.same({}, ordersOf(12))
		turn(START + 600)
		assert.is_true(isSentTo(12, 2200, 1800))
		units[12].commands = 0
		turn(START + 1200 - TURN)
		assert.are.same({}, ordersOf(12))
		units[12].x, units[12].z = 2200, 1800
		turn(START + 1200)
		assert.are.same({}, ordersOf(12)) -- it is there
	end)

	it("count the minute from their arrival, or from when they get no further", function()
		loadWave()
		units[12].health = 40
		turn(START)
		turn(START + 3000)
		assert.is_true(isAway(12)) -- still on the way
		units[12].commands = 0
		turn(START + 3015)
		assert.are.same({}, ordersOf(TURRET))
		turn(START + 3015 + 1800 - TURN)
		assert.is_true(isAway(12))
		turn(START + 3015 + 1800)
		assert.is_false(isAway(12))
	end)

	it("go to the rally point without a finished turret near the main factory, but not from there", function()
		for name, change in pairs({
			["none"] = function()
				units[TURRET] = nil
			end,
			["unfinished"] = function()
				units[TURRET].isBeingBuilt = true
			end,
			["too far away"] = function()
				units[TURRET].x = 3001
			end,
		}) do
			reset()
			change()
			loadWave()
			units[11].health, units[12].health = 40, 40
			turn(START)
			assert.are.same({ false, true }, { isAway(11), isAway(12) }, name)
			assert.is_true(isSentTo(12, 2600, 2000), name)
			turn(START + TURN)
			assert.are.same({}, ordersOf(TURRET), name)
			turn(START + TURN + 1800)
			assert.is_false(isAway(12), name)
		end
	end)

	it("go from home already below 80%, two for each turret, and all below the share of their level", function()
		for name, case in pairs({
			["just below"] = { health = { 79 }, away = 1 },
			["not at 80%"] = { health = { 80 }, away = 0 },
			["two for one turret"] = { health = { 79, 79, 79 }, away = 2 },
			["four for two"] = { health = { 79, 79, 79, 79, 79 }, turrets = 2, away = 4 },
			["all with heavy damage"] = { health = { 49, 49, 49 }, away = 3 },
			["none during an alarm"] = { health = { 79 }, isAlarm = true, away = 0 },
			["but with heavy damage"] = { health = { 49 }, isAlarm = true, away = 1 },
			["none while they wait for a danger that is too much"] = { health = { 79 }, strength = 5000, away = 0 },
		}) do
			reset()
			if case.turrets then
				add(SECOND_TURRET, NANO, 2300)
			end
			local home = loadHome(5, { dials = { alarmOdds = case.strength and 0.7 or 0 } })
			for i, health in ipairs(case.health) do
				units[10 + i].health = health
			end
			if case.isAlarm or case.strength then
				setAlarm(nil, case.strength)
			end
			for frame = START, START + TURN, TURN do
				turn(frame)
				assert.are.equal(case.strength and true or nil, home.isWaiting, name)
				local away = 0
				for _ in pairs(ai.inRepair) do
					away = away + 1
				end
				assert.are.equal(case.away, away, name)
			end
		end
	end)

	it("do not leave a wave below 80%", function()
		loadWave()
		units[12].health = 79
		turn(START)
		assert.is_false(isAway(12))
	end)

	it("come back for an alarm at the base, except for those that would leave again", function()
		for name, case in pairs({
			["half healed"] = { health = 50 },
			["not healed yet"] = { health = 49, isAway = true },
			["half healed, for a loss far away"] = { health = 50, isFar = true, isAway = true },
		}) do
			loadArrived(40)
			units[12].health = case.health
			setAlarm(case.isFar)
			turn(START + 2 * TURN)
			assert.are.equal(case.isAway or false, isAway(12), name)
			if not case.isAway then
				assert.are.equal(1000, ordersOf(12)[1].params[1], name)
			end
		end
	end)

	it("stay when they fly, scout, are cheap or cannot get to the turret", function()
		for name, case in pairs({
			["a tank"] = { defID = TANK, isAway = true },
			["an aircraft"] = { defID = PLANE },
			["a cheap unit"] = { defID = SCOUT },
			["a tank that scouts"] = { defID = TANK, isScout = true },
			["a tank on the other side of the water"] = { defID = TANK, x = 5000 },
		}) do
			reset()
			loadHome(1, {
				groundHeight = function(x)
					return x > 3500 and x < 4500 and -50 or 50
				end,
			})
			local army = ai.armies[0]
			add(20, case.defID, case.x or 2600)
			turn(START)
			if case.isScout then
				local place = { x = 2600, z = 2000 }
				local scout = { state = "scout", kind = "land", goal = place, waterGoal = place } ---@type any
				army.scout = table.merge(army.home, scout) --[[@as SimpleAIGroup]]
				ai.groupOf[20] = army.scout
			end
			units[20].health = 10
			turn(START + TURN)
			assert.are.equal(case.isAway or false, isAway(20), name)
		end
	end)

	it("change nothing when their level does not repair, and nobody reads their health", function()
		loadWave({
			dials = { mend = 0 },
			spring = {
				GetUnitHealth = function()
					error("reads health")
				end,
			},
		})
		units[12].health = 1
		turn(START)
		assert.is_false(isAway(12))
	end)

	it("wait for an order while a frame has none left", function()
		loadWave()
		units[12].health = 40
		ai.armyOrdersLeft = 0
		assert.is_false(ai.SendToRepair(12, TANK, 0))
		assert.is_truthy(ai.groupOf[12])
		ai.armyOrdersLeft = 1
		assert.is_true(ai.SendToRepair(12, TANK, 0))
		assert.are.equal(0, ai.armyOrdersLeft)
	end)

	it("are forgotten when they die, and go to another place when their turret is gone", function()
		loadArrived(40)
		units[13].health = 40
		turn(START + 2 * TURN)
		game.gadget:MetaUnitRemoved(13, TANK, 0)
		units[13] = nil
		assert.are.same({ true, false }, { isAway(12), isAway(13) })
		game.gadget:MetaUnitRemoved(TURRET, NANO, 0)
		units[TURRET] = nil
		turn(START + 3 * TURN)
		assert.is_true(isSentTo(12, 2600, 2000))
	end)

	it("go on without a turret that dies between the choice of their place and the visit to them", function()
		loadArrived(40)
		units[TURRET].orders, units[TURRET].commands = nil, 0
		local frame = START + 2 * TURN
		game.orders = {}
		game.run(frame, frame)
		assert.are.equal(TURRET, (select(3, ai.RepairPlace(0))))
		game.gadget:MetaUnitRemoved(TURRET, NANO, 0)
		units[TURRET] = nil
		game.run(frame + 1, frame + TURN - 1)
		assert.is_true(isAway(12))
		assert.are.same({}, ordersOf(TURRET))
		turn(frame + TURN)
		assert.is_true(isSentTo(12, 2600, 2000))
	end)

	describe("have a place", function()
		local function placeAfter(setup, change)
			load(setup)
			turn(0)
			if change then
				change(ai)
			end
			ai.slotFrame = TURN
			return { ai.RepairPlace(0) }
		end

		it("behind their turret, else beside it, before it or at the next one", function()
			local function blockedAt(...)
				local places = { ... }
				return {
					isBlockedAt = function(_, x, z)
						for _, place in ipairs(places) do
							if place[1] == x and place[2] == z then
								return true
							end
						end
						return false
					end,
				}
			end
			local BEHIND, EAST, WEST, BEFORE = { 2200, 1800 }, { 2400, 2000 }, { 2000, 2000 }, { 2200, 2200 }
			assert.are.same({ 2200, 1800, TURRET }, placeAfter())
			assert.are.same({ 2400, 2000, TURRET }, placeAfter(blockedAt(BEHIND)))
			assert.are.same({ 2200, 2200, TURRET }, placeAfter(blockedAt(BEHIND, EAST, WEST)))
			assert.are.same({ 2600, 2000 }, placeAfter(blockedAt(BEHIND, EAST, WEST, BEFORE)))
			add(SECOND_TURRET, NANO, 1500)
			assert.are.same({ 2200, 1800, TURRET }, placeAfter()) -- the nearest one
			assert.are.same({ 1500, 1800, 3 }, placeAfter(blockedAt(BEHIND, EAST, WEST, BEFORE)))
			units[SECOND_TURRET].x = 1800 -- as near as the other one
			assert.are.same({ 2200, 1800, TURRET }, placeAfter())
			units[SECOND_TURRET] = nil
			units[PLANT].facing, units[TURRET].z = 1, 2400 -- its exit is in the east
			assert.are.same({ 2000, 2400, TURRET }, placeAfter())
		end)

		it("outside of the lanes of factories and of the blocks of the team", function()
			for halfZ, x in pairs({ [53] = 2400, [52] = 2200 }) do -- 48 from it are enough
				local place = placeAfter(nil, function()
					local block = { x = 2200, z = 1700, halfX = 48, halfZ = halfZ } ---@type any
					ai.teams[0].blocks[1] = block
				end)
				assert.are.equal(x, place[1])
			end
			add(5, FACTORY, 2200, 1500)
			assert.are.same({ 2400, 2000, TURRET }, placeAfter())
		end)

		it("that is chosen once in a turn", function()
			loadHome(8)
			local calls, GetTeamUnitsByDefs = 0, game.env.Spring.GetTeamUnitsByDefs
			game.env.Spring.GetTeamUnitsByDefs = function(...)
				calls = calls + 1
				return GetTeamUnitsByDefs(...)
			end
			for unitID = 11, 18 do
				units[unitID].health = 40
			end
			turn(START)
			assert.are.equal(1, calls)
			turn(START + TURN)
			assert.are.equal(2, calls)
		end)
	end)
end)

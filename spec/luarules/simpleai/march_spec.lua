-- luarules/simpleai/army.lua: what a wave does about the enemies that it meets on its way, when it leaves, and where those
-- that are beaten gather. squads_spec.lua has the rest of its march. Each rule is off unless a case has its dial.
-- targets.lua knows one target. Units go nowhere by themselves, and no scan runs: the cases write what the last one saw.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, AA, PLANE = SimpleAISupport.TANK, SimpleAISupport.AA_TANK, SimpleAISupport.PLANE
local MOVE, FIGHT = 10, 16
local TURN = 15
-- x of these places, all at a z of 4000.
local BASE, RALLY, POINT, GATHER, TARGET = 1000, 1600, 3500, 5800, 7000
local Z = 4000

describe("SimpleAI's marches", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local target ---@type { x: number, z: number }?
	local frame ---@type integer

	local OFF = {
		firstWave = 0,
		waveSeconds = 0,
		waveMetal = 500,
		marginMobile = 0.5, -- what is known near a target never stops these waves, but they weigh their odds
		marginFixed = 0.5,
		memory = 0,
		contact = 0,
		leave = 0,
		route = 0,
		fallback = 0,
		guard = 0,
		holdMend = 0,
		retreat = 0,
		scout = math.huge,
		escorts = 0,
		mend = 0,
		gather = 0.6,
		regather = 1800,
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
				goals[order.unitID], orders[order.unitID] = order.params[1], order.cmdID
			end
		end
		return goals, orders
	end

	---@param setup table?
	local function load(tanks, dials, setup)
		units, frame, target = {}, 0, { x = TARGET, z = Z }
		for unitID = 1, tanks do
			add(unitID, TANK)
		end
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = SimpleAISupport.SQUAD_DEFS,
			units = units,
			metalSpots = {},
			dials = table.merge(OFF, dials or {}),
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
				["targets.lua"] = function(context)
					context.BestTarget = function(teamID)
						local cell = target and context.CellAt(target.x, target.z)
						if target and (context.armies[teamID].skip[cell] or 0) <= context.slotFrame then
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

	local function know(x, z, facts)
		SimpleAISupport.know(ai, ai.CellAt(x, z), facts)
	end

	-- A new scan in this frame, which saw nothing but this.
	local function scanAt(at, x, strength)
		local view = ai.viewOf[0]
		view.scannedAt = at
		if x then
			know(x, Z, { mobile = strength, mobileX = x, mobileZ = Z, mobileAt = at })
		end
	end

	-- Turrets of that strength, which reach 300 far.
	local function build(x, strength)
		know(x, Z, { fixed = strength, worth = 1, x = x, z = Z, turretRange = 300, turretX = x, turretZ = Z })
	end

	local function put(x, first, last)
		for unitID = first, last do
			if units[unitID] then
				units[unitID].x = x
			end
		end
	end

	local function lose(unitID)
		game.gadget:MetaUnitRemoved(unitID, units[unitID].defID, 0)
		units[unitID] = nil
	end

	-- A wave of all the tanks but a fifth, the first ones, that is on its way to GATHER and stands at 3000.
	local function launch(tanks, dials, setup)
		load(tanks, dials, setup)
		know(TARGET, Z, { fixed = 1 })
		turns(2)
		put(3000, math.floor(tanks / 5) + 1, tanks)
		turns(2)
		assert.are.equal("march", wave().state)
	end

	-- The same, after all of them were at the place before the target.
	local function attack(tanks, dials)
		launch(tanks, dials)
		put(GATHER, math.floor(tanks / 5) + 1, tanks)
		turns(2)
		assert.are.equal("attack", wave().state)
	end

	describe("make a detour", function()
		local FIRST_SIDE = { 6152, 3152 } -- 45 degrees off the straight way

		-- The enemies known around the straight place and around the first side, with 200 around each of the others.
		local function gatherAt(flank, atSide, onWay)
			load(4, { flank = flank })
			for _, place in ipairs({
				{ 5800, 4300, 100 }, -- also near the second side
				{ 6700, 3000, atSide },
				{ 7000, 2300, 200 },
				{ 7000, 5700, 200 },
				{ 3800, 3000, onWay or 0 },
			}) do
				know(place[1], place[2], { fixed = place[3] })
			end
			turns(2)
			local goal = wave().goal
			return { math.floor(goal.x + 0.5), math.floor(goal.z + 0.5) }
		end

		it("only to a side with the share of their dial less enemies", function()
			assert.are.same(FIRST_SIDE, gatherAt(0.3, 70))
			assert.are.same({ GATHER, Z }, gatherAt(0.3, 71))
			assert.are.same({ GATHER, Z }, gatherAt(0, 0))
		end)

		it("only on a way with no more enemies than the straight one", function()
			assert.are.same(FIRST_SIDE, gatherAt(0.3, 70, 100))
			assert.are.same({ GATHER, Z }, gatherAt(0.3, 70, 101))
		end)

		it("never without enemies before the target, also when they cannot stand there", function()
			load(4, { flank = 0.3 }, {
				groundHeight = function(x, z)
					return math.abs(x - GATHER) < 200 and math.abs(z - Z) < 200 and -50 or 50
				end,
			})
			turns(2)
			assert.are.same({ x = 5200, z = Z }, wave().goal) -- the next place on the straight way
		end)
	end)

	describe("that meet enemies", function()
		it("become the attack there, without their pace", function()
			for name, case in pairs({
				["800 away"] = { x = 3800, attacks = true },
				["further away"] = { x = 3801 },
				["not seen by the last scan"] = { x = 3400, age = 60 },
				["too few to stop them"] = { x = 3400, strength = 80 },
				["just enough"] = { x = 3400, strength = 81, attacks = true },
				["without the dial"] = { x = 3400, contact = 0 },
			}) do
				launch(4, { contact = case.contact or 1, pace = 1 })
				assert.are.equal(60, wave().pace)
				scanAt(100, case.x, case.strength or 100)
				ai.viewOf[0].scannedAt = 100 + (case.age or 0)
				local goals, orders = turns()
				assert.are.equal(case.attacks and "attack" or "march", wave().state, name)
				if case.attacks then
					assert.are.same({ case.x, FIGHT }, { goals[1], orders[1] }, name)
					assert.are.same({ x = case.x, z = Z }, wave().target, name)
					assert.is_nil(wave().pace, name)
				end
			end
		end)

		it("take a turret for one once it nearly reaches them", function()
			for x, state in pairs({ [3500] = "attack", [3501] = "march" }) do
				launch(4, { contact = 1 })
				build(x, 100)
				scanAt(100)
				turns()
				assert.are.equal(state, wave().state)
			end
		end)

		it("go for the strongest of them", function()
			for x, strength in pairs({ [2500] = 99, [2400] = 101 }) do
				launch(4, { contact = 1 })
				scanAt(100, x, strength)
				scanAt(100, 3700, 100)
				turns()
				assert.are.equal(strength > 100 and x or 3700, wave().target.x)
			end
		end)

		it("go on to their target when these are gone, or follow them", function()
			for nextX, goal in pairs({ [3700] = 3700, [9000] = GATHER }) do
				launch(4, { contact = 1 })
				scanAt(100, 3400, 100)
				turns()
				local cell = wave().cell
				know(3400, Z, { mobile = 0 })
				ai.viewOf[0].lookedAt[cell] = 200
				if nextX < 9000 then
					scanAt(200, nextX, 100)
				else
					scanAt(200)
				end
				assert.are.equal(goal, turns()[1])
			end
		end)

		it("do not turn from an attack on their target", function()
			attack(4, { contact = 1 })
			scanAt(100, 5400, 100)
			turns()
			assert.are.equal(TARGET, wave().target.x)
		end)

		it("do not go for enemies whom they would leave", function()
			launch(4, { contact = 1, leave = 0.7 })
			scanAt(100, 3400, 1143)
			turns()
			assert.are.equal("march", wave().state)
			know(3400, Z, { mobile = 1142 })
			turns()
			assert.are.equal("attack", wave().state)
		end)

		it("go for the strongest of those that they can get to", function()
			for onLand, x in pairs({ [0] = TARGET, [100] = 3700 }) do
				launch(4, { contact = 1 }, {
					groundHeight = function(_, z)
						return z > 4400 and -50 or 50
					end,
				})
				scanAt(100, 3700, onLand)
				know(3400, 4500, { mobile = 500, mobileX = 3400, mobileZ = 4500, mobileAt = 100 }) -- ships
				turns()
				assert.are.equal(x, wave().target.x)
				assert.are.equal(x == TARGET and "march" or "attack", wave().state)
			end
		end)

		it("pass those at whom the last wave stood in vain, but not those that it left", function()
			launch(5, { contact = 1 })
			scanAt(100, 3400, 100)
			turns()
			local first, cell = wave(), wave().cell
			assert.are.equal("attack", first.state)
			turns(1800 / TURN)
			assert.are.equal("stuck", first.endedBy)
			put(RALLY, 1, 5)
			turns(2)
			put(3000, 2, 5)
			scanAt(200, 3400, 100)
			turns(2)
			assert.are.same({ "march", TARGET }, { wave().state, wave().target.x })
			ai.armies[0].unreached = {}
			assert.is_true(ai.armies[0].skip[cell] > frame)
			turns()
			assert.are.same({ "attack", 3400 }, { wave().state, wave().target.x })
		end)
	end)

	describe("weigh their odds", function()
		-- Four tanks are worth 800, which is 0.7 of 1142.9.
		it("in two scans 60 frames apart, on the march and at the attack, and leave whole", function()
			for _, start in ipairs({ launch, attack }) do
				start(5, { leave = 0.7 })
				local group = wave()
				build(units[2].x, 1143)
				scanAt(1000)
				turns(3)
				assert.are.equal(group, wave()) -- the same scan again
				scanAt(1059)
				turns()
				assert.are.equal(group, wave())
				scanAt(1060)
				local goals, orders = turns()
				assert.is_nil(wave())
				for unitID = 2, 5 do
					assert.are.same({ RALLY, MOVE }, { goals[unitID], orders[unitID] })
				end
				assert.are.equal("left", group.endedBy)
				assert.are.equal(frame - TURN + 1800, ai.armies[0].skip[ai.CellAt(TARGET, Z)])
			end
		end)

		it("again from the start once they were even in between", function()
			for between, isOut in pairs({ [799] = true, [801] = false, [1142] = false }) do
				launch(5, { leave = 0.7 })
				for at, strength in ipairs({ 1143, between, 1143 }) do
					build(3000, strength)
					scanAt(1000 * at)
					turns()
				end
				assert.are.equal(isOut, wave() ~= nil, between)
			end
		end)

		it("against units near them, also those that nobody sees any more, and turrets that reach them", function()
			for name, case in pairs({
				["units 800 away"] = { x = 3800, age = 60 },
				["units further away"] = { x = 3801, isOut = true },
				["turrets that nearly reach them"] = { x = 3500, isBuilt = true },
				["turrets that they pass"] = { x = 3501, isBuilt = true, isOut = true },
			}) do
				launch(5, { leave = 0.7 })
				for at = 1000, 2000, 1000 do
					if case.isBuilt then
						build(case.x, 1143)
						scanAt(at)
					else
						scanAt(at - (case.age or 0), case.x, 1143)
						scanAt(at)
					end
					turns()
				end
				assert.are.equal(case.isOut or false, wave() ~= nil, name)
			end
		end)

		it("on the map only, each cell once", function()
			launch(5, { leave = 0.7 })
			put(100, 2, 5)
			for unitID = 2, 5 do
				units[unitID].z = 100
			end
			turns(2)
			local view = ai.viewOf[0]
			for at = 1000, 2000, 1000 do
				know(100, 100, { mobile = 1142, mobileX = 100, mobileZ = 100, mobileAt = at })
				view.scannedAt = at
				turns()
			end
			assert.is_not_nil(wave())
		end)

		it("and stay while they are even, however many they lost", function()
			for leave, isOut in pairs({ [0.7] = true, [0] = false }) do
				launch(10, { leave = leave, retreat = 0.5 })
				for unitID = 3, 7 do
					lose(unitID)
				end
				know(TARGET, Z, { fixed = 700 }) -- stronger than the 600 that are left
				for at = 1000, 3000, 1000 do
					scanAt(at)
					turns()
				end
				assert.are.equal(isOut, wave() ~= nil)
			end
		end)

		it("but only count their losses when they were sent against any enemy", function()
			for lost, isOut in pairs({ [4] = true, [5] = false }) do
				launch(10, { leave = 0.7, retreat = 0.5 })
				local group = wave()
				group.share = 0 -- as one that broke a stalemate
				build(3000, 5000)
				for unitID = 3, 2 + lost do
					lose(unitID)
				end
				for at = 1000, 3000, 1000 do
					scanAt(at)
					turns()
				end
				assert.are.equal(isOut, wave() ~= nil)
				assert.are.equal(not isOut and "beaten" or nil, group.endedBy)
			end
		end)
	end)

	-- They are worth 800, and once out 0.7 of the margins will do.
	it("attack only what they can beat by the margins against units and buildings", function()
		for name, case in pairs({
			["units"] = { mobile = 879, state = "attack" },
			["more units"] = { mobile = 880 },
			["buildings"] = { fixed = 761, state = "attack" },
			["more buildings"] = { fixed = 762 },
		}) do
			launch(5, { marginMobile = 1.3, marginFixed = 1.5 })
			know(TARGET, Z, { mobile = case.mobile or 0, fixed = case.fixed or 0 })
			target = nil
			put(GATHER, 2, 5)
			turns(2)
			assert.are.equal(case.state, wave() and wave().state, name)
		end
	end)

	it("keep their damaged units while they win a fight", function()
		for name, case in pairs({
			["a fight they win"] = { strength = 800, stays = true },
			["a fight they lose"] = { strength = 801 },
			["enemies that are gone"] = { strength = 800, age = 60 },
			["enemies that are too few"] = { strength = 80 },
			["without the dial"] = { strength = 800, holdMend = 0 },
		}) do
			launch(5, { holdMend = case.holdMend or 1, mend = 0.5, contact = 1 })
			units[5].health = 40
			scanAt(100, 3400, case.strength)
			ai.viewOf[0].scannedAt = 100 + (case.age or 0)
			turns()
			assert.are.equal(case.stays or false, ai.inRepair[5] == nil, name)
			if case.stays then
				know(3400, Z, { mobile = 0 })
				turns()
				assert.is_not_nil(ai.inRepair[5]) -- after the fight it goes
			end
		end
	end)

	it("keep them against enemies whom they cannot get to, but not those that are away from the fight", function()
		for name, case in pairs({
			["ships"] = { z = 4500, x = 3000, stays = true },
			["in the fight"] = { x = 3000, stays = true },
			["far away"] = { x = 1000 },
			["far away, without `regroup`"] = { x = 1000, regroup = 0, stays = true },
		}) do
			launch(5, { holdMend = 1, mend = 0.5, regroup = case.regroup or 1 }, {
				groundHeight = function(_, z)
					return z > 4400 and -50 or 50
				end,
			})
			put(case.x, 5, 5)
			turns(2)
			units[5].health = 40
			scanAt(100)
			know(3200, case.z or Z, { mobile = 500, mobileX = 3200, mobileZ = case.z or Z, mobileAt = 100 })
			turns()
			assert.are.equal(case.stays or false, ai.inRepair[5] == nil, name)
		end
	end)

	describe("go around turrets", function()
		-- From the rally point at 1600 to 5800, with a turret in the middle, at 3700.
		local function route(dials, setup)
			load(4, table.merge({ route = 1 }, dials or {}), setup)
			know(TARGET, Z, { fixed = 1 })
			local turret = { fixed = 100, worth = 1, x = 3700, z = Z, turretRange = 400, turretX = 3700, turretZ = Z }
			know(3700, Z, turret)
			return turns(2)
		end

		local function putAt(x, z)
			for unitID = 1, 4 do
				units[unitID].x, units[unitID].z = x, z
			end
			turns(2)
		end

		it("past a place beside them, where they do not gather", function()
			assert.are.equal(3700, route({ pace = 1 })[1])
			assert.are.same({ x = 3700, z = 5260 }, wave().goal) -- 0.3 of 4200 beside the middle
			assert.are.same({ x = GATHER, z = Z }, wave().nextGoal)
			assert.are.equal(60, wave().pace)
			putAt(3099, 5260)
			assert.are.same({ x = 3700, z = 5260 }, wave().goal)
			putAt(3100, 5260)
			assert.are.same({ "march", { x = GATHER, z = Z } }, { wave().state, wave().goal })
			assert.is_nil(wave().nextGoal)
			assert.are.equal(60, wave().pace)
			putAt(GATHER, Z)
			assert.are.equal("attack", wave().state)
		end)

		it("and go on as well when most of them are at that place", function()
			for there, x in pairs({ [2] = 3700, [3] = GATHER }) do -- 60% have to be
				route()
				for unitID = 1, 4 do
					local isThere = unitID <= there
					units[unitID].x, units[unitID].z = isThere and 3700 or RALLY, isThere and 5260 or 0
				end
				turns(2)
				assert.are.equal(x, wave().goal.x)
			end
		end)

		it("only with the dial", function()
			assert.are.equal(GATHER, route({ route = 0 })[1])
		end)

		it("and straight on from there when they do not get to that place", function()
			route()
			turns(1800 / TURN)
			assert.are.same({ x = GATHER, z = Z }, wave().goal)
			assert.is_nil(ai.armies[0].skip[ai.CellAt(TARGET, Z)])
			turns(1800 / TURN)
			assert.is_nil(wave()) -- the same again before the target is their end
			assert.is_not_nil(ai.armies[0].skip[ai.CellAt(TARGET, Z)])
		end)
	end)

	describe("that end", function()
		-- The point halfway, which repair.lua only looks at when units can be repaired.
		local function openPoint(x, isStaffed)
			local point = { teamID = 0, x = x or POINT, z = Z, isStaffed = isStaffed ~= false, neededAt = 0 }
			ai.forwardPoints[0] = point
			return point
		end

		-- The enemies around the wave are too strong for it, or nothing is left at its target.
		local function beat()
			build(units[5].x, 9999)
			for at = 1000, 2000, 1000 do
				scanAt(at)
				turns()
			end
		end

		local function empty()
			ai.viewOf[0].lookedAt[wave().cell], target = math.huge, nil
			know(TARGET, Z, { fixed = 0 })
			turns()
		end

		local FALLBACK = { fallback = 1, leave = 0.7 }

		-- Tanks 2 to 5 wait at the forward point, and have been there, as tank 1 at home. From now on a wave needs the given size.
		local function wait(waveMetal, dials, x)
			attack(5, table.merge(FALLBACK, dials or {}))
			openPoint(x)
			empty()
			assert.is_nil(wave())
			put(x or POINT, 2, 5)
			turns()
			target, ai.armies[0].skip, ai.levelOf[0].waveMetal = { x = TARGET, z = Z }, {}, waveMetal or 9999
			know(TARGET, Z, { fixed = 1, lookedAt = 0 })
			return assert(ai.armies[0].frontGroup)
		end

		it("gather at the staffed forward point that is nearer than home", function()
			for name, case in pairs({
				["beaten"] = { x = POINT, reason = "left" },
				["without a target"] = { ends = empty, x = POINT, reason = "no_target" },
				["without a repairer there"] = { isStaffed = false, x = RALLY, reason = "left" },
				["without a point"] = { pointX = false, x = RALLY, reason = "left" },
				["nearer to home"] = { pointX = 9100, x = RALLY, reason = "left" },
				["without the dial"] = { fallback = 0, x = RALLY, reason = "left" },
			}) do
				attack(5, { fallback = case.fallback or 1, leave = 0.7 })
				local group = wave()
				if case.pointX ~= false then
					openPoint(case.pointX or nil, case.isStaffed)
				end
				if case.pointX == 9100 then
					put(5000, 2, 5)
					turns(2)
				end
				local finish = case.ends or beat
				finish()
				assert.is_nil(wave(), name)
				assert.are.equal(case.reason, group.endedBy, name)
				local isAtPoint = case.x == POINT
				assert.are.equal(isAtPoint, ai.armies[0].frontGroup ~= nil, name)
				for unitID = 2, 5 do
					local order = assert(units[unitID].orders)[1]
					assert.are.same({ MOVE, case.x }, { order.cmdID, order.params[1] }, name)
				end
			end
		end)

		it("at home when they are stuck", function()
			attack(5, FALLBACK)
			local group = wave()
			openPoint()
			turns(1800 / TURN)
			assert.is_nil(wave())
			assert.are.equal("stuck", group.endedBy)
			assert.is_nil(ai.armies[0].frontGroup)
		end)

		it("without their aircraft, which wait at home", function()
			load(5, FALLBACK)
			add(9, PLANE)
			know(TARGET, Z, { fixed = 1 })
			turns(2)
			put(GATHER, 2, 5)
			turns(2)
			assert.is_true(ai.groupOf[9] == wave())
			openPoint()
			empty()
			assert.is_true(ai.groupOf[2] == ai.armies[0].frontGroup)
			turns()
			assert.is_true(ai.groupOf[9] == ai.armies[0].home)
			assert.are.equal(RALLY, units[9].orders[1].params[1])
		end)

		it("follow the point, and go home when it closes", function()
			local front = wait()
			openPoint(4000)
			assert.are.equal(4000, turns()[2])
			assert.are.equal(front, ai.armies[0].frontGroup)
			ai.forwardPoints[0] = nil
			assert.are.same({ RALLY, MOVE }, { turns()[2], units[2].orders[1].cmdID })
			assert.is_nil(ai.armies[0].frontGroup)
		end)

		it("go home for an alarm that is too much for a fifth of those there", function()
			for name, case in pairs({
				["40 against 200"] = { strength = 40, goal = POINT },
				["41 against 200"] = { strength = 41, goal = 2000 },
				["a building lost far away"] = { strength = 41, isFar = true, goal = POINT },
			}) do
				local front = wait()
				ai.armies[0].alarm =
					{ x = 2000, z = Z, strength = case.strength, isFar = case.isFar, answerAt = 0, last = frame }
				turns()
				assert.are.equal(case.goal, units[2].orders[1].params[1], name)
				assert.are.equal(case.goal == POINT and front or nil, ai.armies[0].frontGroup, name)
			end
		end)

		it("go with the next wave, for which the others come to the point, all but a fifth of home", function()
			wait(1700)
			local army = ai.armies[0]
			for unitID = 11, 13 do
				add(unitID, TANK)
			end
			turns(2)
			assert.is_nil(wave()) -- 800 at home and 800 at the point
			assert.are.equal(4, army.home.count)
			add(14, TANK)
			add(15, TANK)
			turns(2)
			local group = wave()
			assert.are.equal(9, group.count)
			assert.are.equal(1, army.home.count) -- 240 of the 1200 at home
			assert.is_nil(army.frontGroup)
			assert.are.same({ "march", { x = POINT, z = Z } }, { group.state, group.goal })
			turns(3)
			assert.are.equal(POINT, group.goal.x) -- four of nine are there
			put(POINT, 1, 15)
			turns(2)
			assert.are.same({ "march", { x = GATHER, z = Z } }, { group.state, group.goal })
		end)

		-- Tanks 2 to 5 at a point so far from home, and those at home but for the first one, all in one wave that began now.
		---@param more integer[]? at home besides tank 1
		local function launchFrom(x, more)
			wait(1700, { regroup = 1 }, x)
			for _, unitID in ipairs(more or { 11, 12, 13, 14, 15 }) do
				add(unitID, TANK)
			end
			turns(2)
			return assert(wave())
		end

		local function lastGoal(unitID)
			local orders = assert(units[unitID].orders)
			return orders[#orders].params[1]
		end

		it("wait for the others of the next wave, who are not lost on their way to the point", function()
			for _, x in ipairs({ 4500, 5200 }) do
				local group = launchFrom(x)
				assert.are.same({ 9, "march", x }, { group.count, group.state, group.goal.x })
				turns(3)
				assert.are.same({ 9, "march", x }, { group.count, group.state, group.goal.x })
				local coming = 0
				for unitID in pairs(units) do
					if ai.groupOf[unitID] == group then
						assert.are.equal(x, lastGoal(unitID))
						coming = coming + (units[unitID].x == RALLY and 1 or 0)
					end
				end
				assert.are.equal(5, coming)
				put(x, 11, 12) -- six of nine
				turns(4)
				assert.are.same({ 9, "march", GATHER }, { group.count, group.state, group.goal.x })
			end
		end)

		it("stay there also when the first one of the wave is far away", function()
			local group = launchFrom(5200, { 0, 11, 12, 13 })
			assert.are.same({ 8, true }, { group.count, ai.groupOf[1] == group })
			turns(4)
			assert.are.same({ x = 5200, z = Z }, group.centre)
			for _, unitID in ipairs({ 1, 2, 3, 4, 5, 11, 12, 13 }) do
				assert.are.equal(5200, lastGoal(unitID))
			end
		end)

		it("do not join a larger wave that passes the point, but one that waits there", function()
			for _, isAtFront in ipairs({ false, true }) do
				local group = launchFrom(5200)
				local army = ai.armies[0]
				for unitID = 21, 32 do -- worth three times what stands at the point
					add(unitID, TANK, 5200)
				end
				turns()
				local large = table.merge(group, { count = 0, threat = 0, state = "attack" })
				army.waves[2] = large
				for unitID = 21, 32 do
					ai.LeaveGroup(unitID)
					assert.is_true(ai.RejoinGroup(unitID, TANK, large, true))
				end
				large.state, large.isAtFront = "march", isAtFront
				turns(2)
				assert.are.equal(isAtFront and 1 or 2, #army.waves)
				assert.are.equal(isAtFront and 21 or 12, math.max(group.count, large.count))
			end
		end)

		it("wait for all of them when fewer are too weak for the target", function()
			local group = launchFrom(5200)
			know(TARGET, Z, { fixed = 3600 }) -- which asks for 1260
			put(5200, 11, 12)
			turns(4)
			assert.are.equal(5200, group.goal.x)
			put(5200, 1, 15)
			turns(4)
			assert.are.same({ wave(), GATHER }, { group, group.goal.x })
		end)

		it("go against any enemy after 7200 frames, as those at home do", function()
			wait(1500) -- they are worth 800
			lose(1)
			assert.are.equal(0, ai.armies[0].home.count)
			turns((7200 - frame) / TURN)
			assert.is_nil(wave())
			turns(2)
			assert.are.equal(4, wave().count)
		end)

		it("count as strength against an alarm that would hold back the next wave", function()
			for _, isWaiting in ipairs({ true, false }) do
				wait(200)
				local army = ai.armies[0]
				for unitID = 2, isWaiting and 1 or 5 do
					lose(unitID)
				end
				-- A fifth of 1000, but not of the 200 at home.
				army.alarm = { x = 200, z = Z, strength = 150, isFar = true, answerAt = math.huge, last = frame }
				turns()
				assert.are.equal(isWaiting, wave() ~= nil)
			end
		end)

		it("take in a healed unit of a wave that is over, or found them there", function()
			for name, case in pairs({
				["at a forward point"] = { wasAhead = true, isTaken = true },
				["at home"] = { wasAhead = false },
				["without the dial"] = { wasAhead = true, fallback = 0 },
			}) do
				for _, isFirst in ipairs({ false, true }) do
					attack(5, { fallback = case.fallback or 1, leave = 0.7 })
					local group = wave()
					ai.LeaveGroup(5)
					local away = units[5]
					units[5] = nil
					if not isFirst then
						openPoint()
					end
					empty()
					assert.is_nil(wave())
					openPoint()
					units[5] = away
					assert.are.equal(case.isTaken or false, ai.RejoinGroup(5, TANK, group, case.wasAhead), name)
					local front = ai.armies[0].frontGroup
					assert.are.equal(case.isTaken or false, front ~= nil and ai.groupOf[5] == front, name)
				end
			end
		end)

		it("take back their own unit, also into the wave that they became", function()
			local front = wait(600)
			ai.LeaveGroup(5)
			assert.is_true(ai.RejoinGroup(5, TANK, front, true))
			assert.is_true(ai.groupOf[5] == front)
			ai.LeaveGroup(5)
			local away = units[5]
			units[5] = nil
			turns()
			assert.is_nil(ai.armies[0].frontGroup)
			units[5] = away
			assert.is_true(ai.RejoinGroup(5, TANK, front, true))
			assert.is_true(ai.groupOf[5] == wave())
		end)

		it("keep their damaged units until they are at the point", function()
			for holdMend, isAway in pairs({ [1] = false, [0] = true }) do
				attack(5, table.merge(FALLBACK, { holdMend = holdMend, mend = 0.5 }))
				-- repair.lua looks after a point itself with this dial, and finds nobody there.
				local point = openPoint()
				point.halfX, point.halfZ, point.neededAt = POINT, Z, 9999
				empty()
				units[5].health = 40
				turns()
				assert.are.equal(isAway, ai.inRepair[5] ~= nil)
				put(POINT, 2, 5)
				turns(2)
				assert.is_not_nil(ai.inRepair[5])
			end
		end)
	end)

	it("tell why they are over", function()
		attack(5, {})
		local group = wave()
		ai.armies[0].alarm = { x = 2000, z = Z, strength = 5000, answerAt = 0, last = frame }
		turns()
		assert.are.equal("alarm", group.endedBy)

		load(5)
		add(9, AA)
		know(TARGET, Z, { fixed = 1 })
		turns(2)
		group = wave()
		for unitID = 2, 5 do
			lose(unitID)
		end
		turns()
		assert.are.equal("beaten", group.endedBy) -- anti-air alone
	end)
end)

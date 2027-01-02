-- luarules/simpleai/waves.lua and army.lua: a wave forms a line out of reach of the enemies before it attacks, and then all
-- go at once. targets.lua knows one target. Units go nowhere by themselves, and no scan runs: the cases write what the last
-- one saw.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, ROCKET, ARTILLERY = SimpleAISupport.TANK, SimpleAISupport.ROCKET_TANK, SimpleAISupport.ARTILLERY
local PLANE, AA = SimpleAISupport.PLANE, SimpleAISupport.AA_TANK
local MOVE, FIGHT = 10, 16
local TURN = 15
local RALLY, GATHER, TARGET = 1600, 5800, 7000 -- x of these places, all at a z of 4000
local Z = 4000
local AT, ENEMY = 3000, 4200 -- where the wave meets enemies, and where these are
local LINE_AT = 3200 -- 1000 before them, as units of an unknown type reach 500

-- All are as strong as a TANK, so that no fifth of five but tank 1 stays at home.
local UNIT_DEFS = table.shallowCopy(SimpleAISupport.SQUAD_DEFS)
for _, unitDefID in ipairs({ ROCKET, ARTILLERY }) do
	UNIT_DEFS[unitDefID] = table.merge(UNIT_DEFS[unitDefID], { metalCost = 200, health = UNIT_DEFS[TANK].health })
end

describe("SimpleAI's waves", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local target ---@type { x: number, z: number }?
	local frame ---@type integer

	local OFF = table.merge(SimpleAISupport.ROUND_6_OFF, {
		firstWave = 0,
		waveSeconds = 0,
		waveMetal = 500,
		marginMobile = 0.5,
		marginFixed = 0.5,
		memory = 0,
		contact = 1,
		leave = 0,
		route = 0,
		fallback = 0,
		guard = 0,
		retreat = 0,
		scout = math.huge,
		escorts = 0,
		mend = 0,
		gather = 0.6,
		regather = 1800,
		lines = 1,
		pace = 1,
		spread = 1,
		lineUp = 1,
		flank = 0,
		regroup = 0,
	})

	local function run(frames)
		game.run(frame, frame + frames - 1)
		frame = frame + frames
	end

	local function know(x, facts)
		SimpleAISupport.know(ai, ai.CellAt(x, Z), facts)
	end

	-- A new scan in this frame, which saw that much at each of these places and nothing else.
	local function scan(seen)
		ai.viewOf[0].scannedAt = frame
		for x, strength in pairs(seen) do
			know(x, { mobile = strength, mobileX = x, mobileZ = Z, mobileAt = frame })
		end
	end

	local function wave()
		return ai.armies[0].waves[1]
	end

	-- Of those in the wave.
	local function put(x)
		for unitID, unit in pairs(units) do
			if ai.groupOf[unitID] == wave() then
				unit.x = x
			end
		end
	end

	-- The first one stays at home, and the wave of the others is on its way to GATHER, at AT.
	local function launch(types, dials)
		units, frame, target = {}, 0, { x = TARGET, z = Z }
		for unitID, defID in ipairs(types) do
			units[unitID] = { defID = defID, team = 0, x = RALLY, z = Z }
		end
		game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = UNIT_DEFS,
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
		})
		ai = assert(game.ai)
		game.gadget:Initialize()
		ai.commanderHome[0] = { x = 1000, z = Z }
		know(TARGET, { fixed = 1, worth = 1, x = TARGET, z = Z })
		run(2 * TURN)
		put(AT)
		run(2 * TURN)
		assert.are.equal("march", wave().state)
		game.orders = {}
	end

	local SIX = { TANK, TANK, TANK, TANK, TANK, TANK } -- a wave of 1000

	-- The same wave, which has seen that much at ENEMY.
	local function meet(strength, types, dials)
		launch(types or SIX, dials)
		scan({ [ENEMY] = strength or 500 })
		run(TURN)
	end

	-- The last order of each unit to go somewhere: unitID -> command, x, z and frame, rounded.
	local function orders()
		local found = {}
		for _, order in ipairs(game.orders) do
			if order.cmdID == MOVE or order.cmdID == FIGHT then
				local x, z = order.params[1], order.params[3] ---@type any, any
				found[order.unitID] = { order.cmdID, math.floor(x + 0.5), math.floor(z + 0.5), order.frame }
			end
		end
		return found
	end

	-- Puts those units at their places in the line.
	local function arrive(first, last)
		for unitID, order in pairs(orders()) do
			if unitID >= first and unitID <= last then
				units[unitID].x, units[unitID].z = order[2], order[3]
			end
		end
	end

	-- Command and x of all in the wave.
	local function goals()
		local found = {}
		for unitID, order in pairs(orders()) do
			if ai.groupOf[unitID] == wave() then
				found[order[1] .. " " .. order[2]] = true
			end
		end
		return found
	end

	describe("form a line", function()
		it("across their way, each one at a place of its own, out of reach of the enemies", function()
			launch(SIX)
			units[2].z, units[3].z, units[5].z, units[6].z = Z + 20, Z + 10, Z - 10, Z - 20
			run(2 * TURN)
			scan({ [ENEMY] = 500 })
			game.orders = {}
			run(TURN)
			assert.is_not_nil(wave().muster)
			local places = {}
			for unitID = 2, 6 do
				local order = orders()[unitID]
				assert.are.same({ MOVE, LINE_AT }, { order[1], order[2] })
				places[unitID] = order[3]
			end
			-- 32 wide and 24 apart, in the order in which they stand
			assert.are.same({ [6] = 3888, [5] = 3944, [4] = 4000, [3] = 4056, [2] = 4112 }, places)
			assert.is_nil(orders()[1])
		end)

		it("in which those of a longer range stand so much further behind", function()
			meet(500, { TANK, TANK, TANK, ROCKET, ARTILLERY, TANK })
			local range = ai.groundRange
			local found = orders()
			local function behind(unitID)
				return LINE_AT - found[unitID][2]
			end
			assert.are.equal(0, behind(2))
			assert.is_near(range[ROCKET] - range[TANK], behind(4), 40)
			assert.are.equal(400, behind(5))
		end)

		it("in two rows when they are many", function()
			local many = {}
			for unitID = 1, 25 do
				many[unitID] = TANK
			end
			meet(2000, many)
			local rows, lowest, highest = {}, math.huge, 0
			local first, last = math.huge, 0
			for unitID, order in pairs(orders()) do
				if ai.groupOf[unitID] == wave() then
					rows[order[2]] = (rows[order[2]] or 0) + 1
					lowest, highest = math.min(lowest, order[3]), math.max(highest, order[3])
					first, last = math.min(first, order[4]), math.max(last, order[4])
				end
			end
			assert.are.same({ [LINE_AT] = 10, [LINE_AT - 80] = 10 }, rows)
			assert.is_true(highest - lowest <= 1000)
			assert.are.equal(2, last - first)
		end)

		it("only for enemies who are enough, and that none of them reaches yet", function()
			for name, case in pairs({
				["a fifth of them"] = { [ENEMY] = 200 },
				["a lone scout in contact"] = { [3700] = 150, attacks = true },
				["enemies that nearly reach them"] = { [3600] = 500, attacks = true },
				["enemies behind them"] = { [1900] = 500 },
				["too many enemies"] = { [ENEMY] = 1100 },
				["without the dial"] = { [ENEMY] = 500, lineUp = 0 },
				["a small wave"] = { [ENEMY] = 300, types = { TANK, TANK, TANK } },
			}) do
				launch(case.types or SIX, { lineUp = case.lineUp, marchOdds = 1 })
				for x, strength in pairs(case) do
					if type(x) == "number" then
						scan({ [x] = strength })
					end
				end
				run(TURN)
				assert.is_nil(wave().muster, name)
				assert.are.equal(case.attacks and "attack" or "march", wave().state, name)
			end
		end)

		it("so far out as their turrets and the units of known types reach", function()
			launch(SIX)
			scan({})
			know(ENEMY, { fixed = 500, turretRange = 600, turretX = ENEMY, turretZ = Z })
			target = { x = ENEMY, z = Z }
			put(AT)
			know(TARGET, { fixed = 0, worth = 0, lookedAt = frame })
			run(TURN)
			assert.are.same({ [MOVE .. " " .. LINE_AT - 100] = true }, goals()) -- 300 more, and 200 of slack

			launch(SIX)
			scan({ [ENEMY] = 500 })
			units[50] = { defID = ROCKET, team = 1, x = ENEMY, z = Z, seenBy = { [0] = "los" } }
			ai.viewOf[0].units = { { unitID = 50, x = ENEMY, z = Z, strength = 500, seenAt = frame } }
			ai.groundRange[ROCKET] = 700
			run(TURN)
			assert.are.same({ [MOVE .. " " .. AT] = true }, goals()) -- exactly between 1000 and 1200
		end)

		it("also before a planned target, from where they gathered", function()
			launch(SIX)
			know(TARGET, { fixed = 500 })
			put(GATHER - 100)
			run(2 * TURN)
			assert.is_not_nil(wave().muster)
			assert.are.same({ [MOVE .. " " .. 6000] = true }, goals())
			assert.are.same({ TARGET, Z }, { wave().target.x, wave().target.z })
		end)

		it("but not when some of them can shoot at a turret there from out of its reach", function()
			for siege, isForming in pairs({ [0] = true, [1] = false }) do
				launch({ TANK, TANK, TANK, TANK, TANK, ARTILLERY }, { siege = siege })
				ai.isSiege[ARTILLERY] = true
				know(TARGET, { fixed = 500, turretRange = 430, turretX = TARGET, turretZ = Z })
				put(GATHER)
				run(2 * TURN)
				assert.are.same({ "attack", isForming }, { wave().state, wave().muster ~= nil })
				assert.are.equal(isForming, wave().siege == nil)
			end
		end)

		it("only once in 30 seconds", function()
			meet()
			arrive(2, 6)
			run(2 * TURN)
			assert.is_nil(wave().muster)
			local again = ENEMY + 1000
			for later, isForming in pairs({ [300] = false, [901] = true }) do
				meet()
				arrive(2, 6)
				run(2 * TURN)
				run(later - 3 * TURN)
				local last = wave().linedAt
				know(ENEMY, { mobile = 0, lookedAt = frame })
				put(again - 1100)
				run(2 * TURN)
				know(ENEMY, { mobile = 0, lookedAt = frame })
				scan({ [again] = 500 })
				ai.viewOf[0].lookedAt[wave().cell] = frame
				run(2 * TURN)
				assert.are.equal(isForming, wave().linedAt > last, later)
			end
		end)
	end)

	describe("go from their line", function()
		it("all within three frames, each to its own place beside the target, at one pace", function()
			local types = { TANK }
			for unitID = 2, 21 do
				types[unitID] = unitID % 2 == 0 and TANK or ROCKET
			end
			meet(2000, types)
			arrive(2, 21)
			game.orders = {}
			run(2 * TURN)
			assert.are.same({ "attack", ENEMY }, { wave().state, wave().target.x })
			assert.is_nil(wave().muster)
			assert.are.equal(50, wave().pace)
			local count, first, last, taken = 0, math.huge, 0, {}
			for unitID, order in pairs(orders()) do
				if ai.groupOf[unitID] == wave() then
					assert.are.equal(FIGHT, order[1])
					count, first, last = count + 1, math.min(first, order[4]), math.max(last, order[4])
					taken[order[2] .. " " .. order[3]] = true
					local reach = 0.7 * ai.groundRange[units[unitID].defID]
					assert.is_true(math.abs(order[3] - Z) <= reach)
				end
			end
			assert.are.equal(wave().count, count)
			assert.are.equal(2, last - first)
			assert.are.equal(count, table.count(taken))
		end)

		it("once 0.8 of them are there, or 10 seconds after they should be", function()
			meet()
			arrive(2, 4)
			run(10 * TURN)
			assert.is_not_nil(wave().muster)
			arrive(5, 5)
			run(TURN)
			assert.is_nil(wave().muster)

			meet()
			local began = frame - TURN -- 200 at 60 per second
			run(began + 400 - frame)
			assert.is_not_nil(wave().muster)
			run(TURN + 1)
			assert.is_nil(wave().muster)
			assert.are.equal("attack", wave().state)
		end)

		it("at once when the enemies come close to reaching them, and at these", function()
			for x, isOver in pairs({ [3601] = false, [3600] = true }) do
				meet()
				know(ENEMY, { mobile = 0 })
				scan({ [x] = 500 })
				run(TURN)
				assert.are.equal(isOver, wave().muster == nil)
				if isOver then
					assert.are.same({ x = x, z = Z }, wave().target)
					assert.are.equal(FIGHT, orders()[2][1])
				end
			end
		end)

		it("but not for a lone scout that comes", function()
			meet()
			scan({ [3400] = 90 })
			run(4 * TURN)
			assert.is_not_nil(wave().muster)
		end)

		it("not while they are too weak by the dial `marchOdds`, and leave whole then", function()
			for _, x in ipairs({ 3950, ENEMY }) do -- around them, and at their target
				meet(500, SIX, { marchOdds = 1, leave = 0.7 })
				local group = wave()
				arrive(2, 6)
				scan({ [x] = 1100 })
				run(4 * TURN)
				assert.is_not_nil(group.muster)
				scan({ [x] = 1100 })
				run(TURN)
				assert.are.equal("left", group.endedBy)
			end
		end)

		it("with the aircraft, which wait at home until then", function()
			meet(500, { TANK, TANK, TANK, TANK, TANK, TANK, PLANE, AA })
			assert.is_true(ai.groupOf[7] == ai.armies[0].home)
			arrive(2, 6)
			run(2 * TURN)
			assert.is_true(ai.groupOf[7] == wave())
		end)

		it("and lift their pace when they meet the enemies", function()
			for x, pace in pairs({ [3501] = 60, [3500] = false }) do
				meet()
				arrive(2, 6)
				run(2 * TURN)
				assert.are.equal(60, wave().pace)
				know(ENEMY, { mobile = 0 })
				scan({ [x] = 500 })
				run(TURN)
				assert.are.equal(pace, wave().pace or false)
			end
		end)
	end)

	it("go off at once also without a line, and leave two orders of a frame for the others", function()
		local many = {}
		for unitID = 1, 50 do
			many[unitID] = TANK
		end
		launch(many)
		scan({ [3600] = 2000 })
		local left = {}
		local VisitArmyUnit = ai.VisitArmyUnit
		ai.VisitArmyUnit = function(...)
			return VisitArmyUnit(...)
		end
		local ReactInContact = ai.ReactInContact
		ai.ReactInContact = function(n)
			ReactInContact(n)
			left[#left + 1] = ai.armyOrdersLeft
		end
		run(TURN)
		local first, last = math.huge, 0
		for _, order in pairs(orders()) do
			first, last = math.min(first, order[4]), math.max(last, order[4])
		end
		assert.are.equal(2, last - first)
		assert.are.equal(2, math.min(unpack(left)))
	end)

	it("close up on their march, with the dial", function()
		for lineUp, pace in pairs({ [0] = false, [1] = 42 }) do
			launch(SIX, { lineUp = lineUp })
			local paces = {}
			units[2].x, units[6].x = AT + 300, AT - 300
			game.orders = {}
			run(2 * TURN)
			for _, order in ipairs(game.orders) do
				paces[order.unitID] = order.cmdID ~= MOVE and order.cmdID ~= FIGHT and order.params[1]
					or paces[order.unitID]
			end
			assert.are.equal(60, wave().pace)
			assert.are.equal(pace, paces[2] or false)
		end
	end)

	it("attack side by side with this dial alone", function()
		launch(SIX, { lines = 0, spread = 0 })
		scan({ [3600] = 500 })
		run(TURN)
		local places = {}
		for unitID = 2, 6 do
			places[orders()[unitID][3]] = true
		end
		assert.are.equal(5, table.count(places))
	end)

	it("attack from where they are with the dial, else from where they gathered", function()
		for lineUp, x in pairs({ [0] = GATHER, [1] = GATHER - 100 }) do
			launch(SIX, { lineUp = lineUp })
			put(GATHER - 100)
			run(2 * TURN)
			assert.are.same({ "attack", x }, { wave().state, wave().from.x })
		end
	end)
end)

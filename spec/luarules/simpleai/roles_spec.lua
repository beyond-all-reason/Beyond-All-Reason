-- luarules/simpleai/army.lua and waves.lua: what the types of a wave do each in their own way. Those of a long range shoot at
-- turrets from where these do not reach, the members of a line stand side by side, and the tough ones stand before them.
-- targets.lua knows one target. Units go nowhere by themselves, and no scan runs.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, ROCKET, ARTILLERY = SimpleAISupport.TANK, SimpleAISupport.ROCKET_TANK, SimpleAISupport.ARTILLERY
local MOVE, FIGHT, ATTACK, SHIFT = 10, 16, 20, 32
local TURN = 15
local BASE, RALLY, GATHER, TARGET = 1000, 1600, 5800, 7000 -- x of these places, all at a z of 4000
local Z = 4000

-- All are as strong as a TANK, so that no fifth of four stays at home.
local UNIT_DEFS = table.shallowCopy(SimpleAISupport.SQUAD_DEFS)
for _, unitDefID in ipairs({ ROCKET, ARTILLERY }) do
	UNIT_DEFS[unitDefID] = table.merge(UNIT_DEFS[unitDefID], { metalCost = 200, health = UNIT_DEFS[TANK].health })
end

describe("SimpleAI's units in a wave", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local frame ---@type integer

	local OFF = table.merge(SimpleAISupport.ROUND_6_OFF, {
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
		flank = 0,
		regroup = 0,
	})

	local function turns(count)
		for _ = 1, count or 1 do
			game.run(frame, frame + TURN - 1)
			frame = frame + TURN
		end
	end

	local function know(x, facts)
		SimpleAISupport.know(ai, ai.CellAt(x, Z), facts)
	end

	---@param setup table?
	local function load(types, dials, setup)
		units, frame = {}, 0
		for unitID, defID in ipairs(types) do
			units[unitID] = { defID = defID, team = 0, x = RALLY, z = Z }
		end
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = UNIT_DEFS,
			units = units,
			metalSpots = {},
			dials = table.merge(OFF, dials),
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["defs.lua"] = function(context)
					context.isSiege[ARTILLERY], context.isFront[ROCKET] = true, true
				end,
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
				["targets.lua"] = function(context)
					context.BestTarget = function()
						return TARGET, Z, context.CellAt(TARGET, Z)
					end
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
		know(TARGET, { fixed = 1, worth = 1, x = TARGET, z = Z })
		turns(2)
	end

	local function wave()
		return ai.armies[0].waves[1]
	end

	-- All of them are where they gather, and then on their way to the target.
	local function attack()
		for _, unit in pairs(units) do
			unit.x = GATHER
		end
		turns(2)
		assert.are.equal("attack", wave().state)
	end

	-- The orders that a unit has: of each one the command and its place, rounded.
	local function ordersOf(unitID)
		local found = {}
		for i, order in ipairs(assert(units[unitID].orders)) do
			found[i] = { order.cmdID, math.floor(order.params[1] + 0.5), math.floor(order.params[3] + 0.5) }
		end
		return found
	end

	local function goalOf(unitID)
		return ordersOf(unitID)[1]
	end

	describe("that reach further than a turret", function()
		local MIXED = { TANK, TANK, TANK, ARTILLERY }

		-- At 7000, with that range.
		local function besiege(dials, reach, types, setup)
			load(types or MIXED, table.merge({ siege = 1 }, dials or {}), setup)
			know(TARGET, { turretRange = reach or 430, turretX = TARGET, turretZ = Z })
			attack()
			turns()
		end

		local WAIT, GO = { FIGHT, 6370, Z }, { FIGHT, TARGET, Z } -- 200 out of its reach
		local SHOOT = { { MOVE, 6100, Z }, { ATTACK, TARGET, Z } } -- at 0.9 of 1000

		it("stop at 0.9 of their range and shoot at it, and the others wait out of its reach", function()
			besiege()
			assert.are.same({ WAIT, SHOOT }, { goalOf(1), ordersOf(4) })
			assert.are.equal(SHIFT, units[4].orders[2].options)
			for name, case in pairs({
				["without the dial"] = { dials = { siege = 0 } },
				["a turret that reaches further"] = { reach = 900 },
				["nobody of a long range"] = { types = { TANK, TANK, TANK, ROCKET } },
			}) do
				besiege(case.dials, case.reach, case.types)
				assert.are.same({ GO, { GO } }, { goalOf(1), ordersOf(4) }, name)
			end
		end)

		it("have the others wait where these are when they cannot get to that place", function()
			besiege(nil, nil, nil, {
				groundHeight = function(x, z)
					return math.abs(x - 6370) < 50 and math.abs(z - Z) < 50 and -50 or 50
				end,
			})
			assert.are.same({ { FIGHT, GATHER, Z }, SHOOT }, { goalOf(1), ordersOf(4) })
		end)

		it("have 15 seconds from when they are there until the others go in, and go on", function()
			besiege()
			turns(600 / TURN) -- on their way
			units[4].x = 5951
			turns(450 / TURN)
			assert.are.same({ WAIT, SHOOT }, { goalOf(1), ordersOf(4) })
			turns()
			assert.are.same({ GO, SHOOT }, { goalOf(1), ordersOf(4) })
		end)

		it("have a minute when they do not get there", function()
			besiege()
			units[4].x = 5949
			turns((1800 - frame) / TURN)
			assert.are.same(WAIT, goalOf(1))
			turns(10)
			assert.are.same(GO, goalOf(1))
			turns(1200 / TURN) -- and then the time of any other attack
			assert.is_not_nil(wave())
		end)

		it("go on with the others when it is gone, or at the next one", function()
			besiege()
			know(TARGET, { turretRange = 0 })
			turns(2)
			assert.are.same({ GO, { GO } }, { goalOf(1), ordersOf(4) })

			besiege()
			know(TARGET, { turretRange = 0 })
			know(TARGET + 300, { turretRange = 430, turretX = TARGET + 300, turretZ = Z })
			turns(2)
			assert.are.same({ { FIGHT, 6670, Z }, { MOVE, 6400, Z } }, { goalOf(1), goalOf(4) })
		end)

		it("stand on an arc around it", function()
			besiege({}, 430, { ARTILLERY, ARTILLERY, ARTILLERY, ARTILLERY })
			local places = {}
			for unitID = 1, 4 do
				local goal = assert(units[unitID].orders[1]).params
				assert.is_near(900, math.sqrt((goal[1] - TARGET) ^ 2 + (goal[3] - Z) ^ 2), 1e-3)
				places[unitID] = math.floor(goal[3] + 0.5)
			end
			table.sort(places)
			assert.are.same({ 3881, 3940, Z, 4060 }, places)
		end)
	end)

	describe("with the dial for it", function()
		local SEVEN = { TANK, TANK, TANK, TANK, TANK, TANK, TANK }

		-- z of their goals.
		local function places()
			local found = {}
			for unitID in ipairs(units) do
				if ai.groupOf[unitID] == wave() then
					found[#found + 1] = goalOf(unitID)[3]
				end
			end
			table.sort(found)
			return found
		end

		it("stand side by side across their way, each one 60 from the next", function()
			local function highest(_, high)
				return high
			end
			load(SEVEN, { spread = 1 }, { random = highest }) -- what scatters the others
			turns()
			assert.are.same({ 3820, 3880, 3940, 4000, 4060, 4120 }, places())
			load(SEVEN, {})
			turns()
			assert.are.same({ Z, Z, Z, Z, Z, Z }, places())
		end)

		it("stay within 0.7 of their range from the target when they attack", function()
			local many = {}
			for unitID = 1, 12 do
				many[unitID] = TANK
			end
			load(many, { spread = 1 })
			attack()
			turns()
			local found = places()
			assert.are.same({ 3820, 4180 }, { found[1], found[#found] })
			assert.are.equal(10, #found)
		end)

		it("go to the middle of their line where they could not stand at its side", function()
			load(SEVEN, { spread = 1 }, { cliffs = { { 5700, 4030, 5900, 4090 } } })
			turns()
			assert.are.same({ 3820, 3880, 3940, 4000, 4000, 4120 }, places())
		end)

		it("have the toughest ones 150 before the others, and those of a long range behind them", function()
			for name, case in pairs({
				["both dials"] = { spread = 1, lines = 1, front = 5950, back = 5400 },
				["without lines by range"] = { spread = 1, lines = 0, front = 5950, back = GATHER },
				["with these alone"] = { spread = 0, lines = 1, front = 5650, back = 5400 },
			}) do
				load({ TANK, TANK, ROCKET, ARTILLERY }, { spread = case.spread, lines = case.lines })
				turns()
				assert.are.same({ GATHER, case.front, case.back }, { goalOf(1)[2], goalOf(3)[2], goalOf(4)[2] }, name)
			end
		end)
	end)
end)

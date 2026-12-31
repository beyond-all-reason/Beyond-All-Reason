-- The files of luarules/simpleai/ together: what one of them asks another for gets there. No function is replaced here.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, TANK, FACTORY = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK, SimpleAISupport.FACTORY
local MEX, NANO_TURRET, BOT = SimpleAISupport.MEX, SimpleAISupport.NANO_TURRET, SimpleAISupport.RESURRECTOR
local GUNS = { [SimpleAISupport.TURRET] = true, [SimpleAISupport.HEAVY_TURRET] = true }
local MOVE, GUARD, REPAIR = 10, 25, 40
local TURN = 15
local PLANT, BUILDER, FIRST_TANK = 1, 2, 11
local BASE = 1500 -- x of the factory. Everything is at a z of 4000, and the enemy should have started at 6692.
local Z = 4000

local UNIT_DEFS = table.shallowCopy(SimpleAISupport.ADVANCED_DEFS)
UNIT_DEFS[NANO_TURRET] = table.merge(UNIT_DEFS[NANO_TURRET], { buildDistance = 400 })

describe("SimpleAI as a whole", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext
	local units ---@type table<integer, SimpleAISpecWorldUnit>

	local function add(unitID, defID, x, fields)
		units[unitID] = table.merge({ defID = defID, team = 0, x = x, z = Z }, fields or {})
	end

	-- A team on the hard level with a busy factory, tanks beside it and energy for everything.
	local function load(tanks, setup)
		setup = setup or {}
		units = {}
		add(PLANT, FACTORY, BASE, { queue = setup.queue or 5 })
		for unitID = FIRST_TANK, FIRST_TANK + tanks - 1 do
			add(unitID, TANK, BASE + 300)
		end
		for unitID, unit in pairs(setup.units or {}) do
			add(unitID, unpack(unit))
		end
		game = SimpleAISupport.load({
			teams = { [0] = "SimpleAIHard", [1] = "" },
			startPositions = { [0] = { x = BASE, z = Z } },
			unitDefs = UNIT_DEFS,
			units = units,
			metalSpots = setup.metalSpots or {},
			features = setup.features,
			isBlockedAt = setup.isBlockedAt,
			dials = table.merge({ scout = math.huge, firstWave = 99999 }, setup.dials or {}),
		})
		ai = assert(game.ai)
		game.gadget:Initialize()
		local energy = game.resources[0].energy
		energy.stock, energy.income = 600, 200
	end

	---@return any[] orders of the unit, those of all its turns
	local function turns(count, unitID)
		local before = #game.orders
		game.run(game.frame, game.frame + count * TURN - 1)
		game.frame = game.frame + 1
		local orders = {}
		for i = before + 1, #game.orders do
			local order = game.orders[i] --[[@as table]]
			if order.unitID == unitID and not SimpleAISupport.isState(order.cmdID) then
				orders[#orders + 1] = order
			end
		end
		return orders
	end

	it("gives a builder a guard for a metal spot far away, and takes it back when the extractor is done", function()
		load(5, {
			units = { [BUILDER] = { CONSTRUCTOR, BASE + 200, { commands = 1 } } },
			metalSpots = { { x = 5000, y = 50, z = Z } },
		})
		turns(1)
		units[BUILDER].commands = 0
		assert.are.equal(-MEX, turns(1, BUILDER)[1].cmdID)
		local guardID = ai.guardOf[BUILDER]
		local orders = {}
		for _, order in ipairs(game.orders) do
			orders[#orders + 1] = order.cmdID == GUARD and { order.unitID, order.params[1] } or nil
		end
		assert.are.same({ { guardID, BUILDER } }, orders)
		assert.are.same({}, turns(2, guardID))

		game.add(100, { defID = MEX, team = 0, x = 5000, z = Z }, BUILDER)
		units[BUILDER].commands = 0
		assert.are.equal(MOVE, turns(2, guardID)[1].cmdID)
		assert.are.same({}, ai.guardOf)
	end)

	-- Whatever the builder gets to build stands at once. Returns the x of the guns.
	local function buildGuns(count)
		local guns = {}
		for _ = 1, count do
			units[BUILDER].commands = 0
			for _, order in ipairs(turns(1, BUILDER)) do
				if order.cmdID < 0 then
					local x, z = order.params[1], order.params[3]
					game.add(1000 + #game.orders, { defID = -order.cmdID, team = 0, x = x, z = z }, BUILDER)
					guns[#guns + 1] = GUNS[-order.cmdID] and x or nil
				end
			end
		end
		return guns
	end

	it("builds two guns before a poor base and one at an extractor far away, whatever its army is worth", function()
		load(0, { units = { [BUILDER] = { CONSTRUCTOR, BASE + 200 }, [3] = { MEX, 5000 } } })
		ai.CountUnits()
		ai.teams[0].armyMetalBuilt = 100000
		local guns = buildGuns(15)
		assert.are.equal(2, #guns)
		for _, x in ipairs(guns) do
			assert.is_true(math.abs(x - (BASE + 700)) <= 300, x)
		end
		units[BUILDER].x = 4500
		guns = buildGuns(15)
		assert.are.equal(1, #guns)
		assert.is_true(math.abs(guns[1] - 5000) <= 300, guns[1])
	end)

	it("goes on to the next post when there is no room before the base", function()
		load(0, {
			units = { [BUILDER] = { CONSTRUCTOR, 4500 }, [3] = { MEX, 5000 } },
			isBlockedAt = function(_, x)
				return x < 4000
			end,
		})
		ai.CountUnits()
		ai.teams[0].armyMetalBuilt = 100000
		assert.are.equal(1, #buildGuns(15))
	end)

	it("lets a builder that does not get to the place for a gun do other things before it tries again", function()
		load(0, { units = { [BUILDER] = { CONSTRUCTOR, BASE + 200 } } }) -- the units of this world never move
		ai.CountUnits()
		ai.teams[0].armyMetalBuilt = 100000
		local needs = {}
		for _, order in ipairs(turns(150, BUILDER)) do
			if order.cmdID < 0 then
				needs[#needs + 1] = GUNS[-order.cmdID] and "gun" or "other"
			end
		end
		assert.are.same({ "gun", "other", "other", "other", "gun" }, { unpack(needs, 1, 5) })
	end)

	it("orders a third resurrection bot for 4,500 metal in the fields that its bots may go to", function()
		for metal, expected in pairs({ [4400] = false, [4500] = true }) do
			load(30, {
				queue = 0,
				units = { [3] = { BOT, BASE + 100 }, [4] = { BOT, BASE + 100 } },
				features = { [1] = { defID = SimpleAISupport.WRECK, x = 3000, z = Z, metal = metal } },
			})
			turns(40)
			local hasBot = false
			for _, order in ipairs(turns(1, PLANT)) do
				hasBot = hasBot or order.cmdID == -BOT
			end
			assert.are.equal(expected, hasBot, metal)
		end
	end)

	it("opens a field far away to its bots while a wave stands there", function()
		local enemy = { MEX, 6900, { team = 1, seenBy = { [0] = "los" } } }
		load(10, { dials = { firstWave = 0, waveSeconds = 0 }, units = { [50] = enemy } })
		turns(4)
		assert.is_false(ai.IsFieldOpen(0, 5000, Z))
		local wave = ai.armies[0].waves[1]
		for unitID = FIRST_TANK, FIRST_TANK + 9 do
			units[unitID].x = ai.groupOf[unitID] == wave and 4800 or units[unitID].x
		end
		turns(1)
		assert.is_true(ai.IsFieldOpen(0, 5000, Z))
	end)

	it("sends damaged units and free bots to the same turret, which repairs the units", function()
		load(5, { units = { [3] = { BOT, BASE }, [4] = { NANO_TURRET, 2300 } } })
		units[FIRST_TANK].health = 40
		turns(2)
		local tank, bot ---@type any, any
		for _, order in ipairs(game.orders) do
			tank = order.unitID == FIRST_TANK and order.cmdID == MOVE and order or tank
			bot = order.unitID == 3 and order.cmdID == REPAIR and order or bot
		end
		local x, _, turretID = ai.RepairPlace(0)
		assert.are.equal(4, turretID)
		assert.is_not_nil(ai.inRepair[FIRST_TANK])
		assert.are.equal(x, bot.params[1])
		assert.is_true(math.abs(tank.params[1] - x) <= bot.params[4])

		units[FIRST_TANK].x, units[FIRST_TANK].z = tank.params[1], tank.params[3]
		local order = turns(1, 4)[1]
		assert.are.same({ REPAIR, FIRST_TANK }, { order.cmdID, order.params[1] })
	end)
end)

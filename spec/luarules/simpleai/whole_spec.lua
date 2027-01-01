-- The files of luarules/simpleai/ together: what one of them asks another for gets there. No function is replaced here.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, TANK, FACTORY = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.TANK, SimpleAISupport.FACTORY
local MEX, NANO_TURRET, BOT = SimpleAISupport.MEX, SimpleAISupport.NANO_TURRET, SimpleAISupport.RESURRECTOR
local COMMANDER, AA, RADAR = SimpleAISupport.COMMANDER, SimpleAISupport.AA_TANK, SimpleAISupport.RADAR
local GUNS = { [SimpleAISupport.TURRET] = true, [SimpleAISupport.HEAVY_TURRET] = true }
local MOVE, FIGHT, GUARD, REPAIR, WANT_CLOAK = 10, 16, 25, 40, 37382
local TURN = 15
local PLANT, BUILDER, FIRST_TANK = 1, 2, 11
local BASE = 1500 -- x of the factory. Everything is at a z of 4000, and the enemy should have started at 6692.
local Z = 4000

local UNIT_DEFS = SimpleAISupport.SQUAD_DEFS
-- Those of a team that can make no resurrection bots.
local DEFS_WITHOUT_BOTS = table.shallowCopy(UNIT_DEFS)
DEFS_WITHOUT_BOTS[FACTORY] = SimpleAISupport.BUILDER_DEFS[FACTORY]

describe("SimpleAI as a whole", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits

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
			unitDefs = setup.unitDefs or UNIT_DEFS,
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

	local function distance(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
	end

	-- Whatever the builder gets to build stands at once. Returns the places of the guns and of the radars.
	local function buildGuns(count)
		local guns, radars = {}, {}
		for _ = 1, count do
			units[BUILDER].commands = 0
			for _, order in ipairs(turns(1, BUILDER)) do
				if order.cmdID < 0 then
					local place = { x = order.params[1], z = order.params[3] }
					local building = { defID = -order.cmdID, team = 0, x = place.x, z = place.z } ---@type any
					game.add(1000 + #game.orders, building, BUILDER)
					guns[#guns + 1] = GUNS[-order.cmdID] and place or nil
					radars[#radars + 1] = order.cmdID == -RADAR and place or nil
				end
			end
		end
		return guns, radars
	end

	it("builds a gun on each side of a poor base, then one and a radar at an extractor far away", function()
		load(0, { units = { [BUILDER] = { CONSTRUCTOR, BASE + 200 }, [3] = { MEX, 5000 } } })
		ai.CountUnits()
		ai.teams[0].armyMetalBuilt = 100000
		local guns, radars = buildGuns(15)
		local sides = {}
		for _, gun in ipairs(guns) do
			local dx, dz = gun.x - BASE, gun.z - Z
			local isAlongX = math.abs(dx) > math.abs(dz)
			sides[isAlongX and (dx > 0 and "front" or "back") or (dz > 0 and "south" or "north")] = true
			for _, other in ipairs(guns) do
				assert.is_true(gun == other or distance(gun, other) >= 320)
			end
		end
		assert.are.equal(4, #guns)
		assert.are.same({ front = true, back = true, north = true, south = true }, sides)
		assert.are.equal(1, #radars)
		assert.is_true(distance(radars[1], units[PLANT]) <= 1250)

		units[BUILDER].x = 4500
		guns, radars = buildGuns(15)
		assert.are.same({ 1, 1 }, { #guns, #radars })
		assert.is_true(distance(guns[1], units[3]) <= 500)
		assert.is_true(distance(radars[1], units[3]) <= 1250)
	end)

	-- The builder is there and the extractor stands, and then the builder has nothing to do.
	local function buildAt(unitID, order)
		local x, z = order.params[1], order.params[3]
		units[BUILDER].x, units[BUILDER].z = x - 60, z
		game.add(unitID, { defID = -order.cmdID, team = 0, x = x, z = z }, BUILDER)
		units[BUILDER].commands = 0
	end

	it("has a gun before every second extractor far away, on the enemy's side of it", function()
		local others = { [BUILDER] = { CONSTRUCTOR, BASE + 200 } }
		for i = 0, 14 do
			others[40 + i] = { MEX, BASE - 250 * math.floor(i / 5), { z = Z + 360 + 120 * (i % 5) } }
		end
		others[8], others[9] = { RADAR, BASE }, { RADAR, 4200, { z = Z + 400 } }
		local metalSpots = { { x = 3800, y = 50, z = Z }, { x = 4600, y = 50, z = Z } }
		load(0, { units = others, metalSpots = metalSpots, dials = { firstGun = math.huge } })
		ai.CountUnits()
		ai.teams[0].nanoTurrets = 4 -- as many as it may have
		local order = turns(1, BUILDER)[1]
		assert.are.same({ -MEX, 3800 }, { order.cmdID, order.params[1] })
		buildAt(100, order)
		local gun = turns(3, BUILDER)[1]
		assert.is_true(GUNS[-gun.cmdID])
		local ahead = gun.params[1] - 3800
		assert.is_true(ahead >= 100 and distance({ x = ahead, z = gun.params[3] }, { x = 0, z = Z }) <= 300)
		assert.are.equal("outpost", ai.plans[BUILDER].need)
		buildAt(101, gun)
		order = turns(3, BUILDER)[1]
		assert.are.same({ -MEX, 4600 }, { order.cmdID, order.params[1] })
		buildAt(102, order)
		for _, later in ipairs(turns(3, BUILDER)) do
			assert.is_nil(GUNS[-later.cmdID])
		end
	end)

	it("has one gun in front of its base once it has four extractors, before any army", function()
		for mexes, expected in pairs({ [3] = 0, [4] = 1 }) do
			local others = { [BUILDER] = { CONSTRUCTOR, BASE + 200 }, [8] = { RADAR, BASE } }
			for i = 1, mexes do
				others[40 + i] = { MEX, BASE, { z = Z + 360 + 120 * i } }
			end
			load(0, { units = others })
			ai.CountUnits()
			local guns = buildGuns(8)
			assert.are.equal(expected, #guns)
			assert.is_true(expected == 0 or guns[1].x - BASE >= 300)
		end
	end)

	it("sends a builder back to the metal spot that it fled from, once its army holds the place", function()
		local spot = { x = 4500, y = 50, z = Z }
		load(10, {
			units = { [BUILDER] = { CONSTRUCTOR, 4200 }, [50] = { TANK, 7800, { team = 1 } } },
			metalSpots = { spot },
		})
		turns(1)
		assert.are.equal(-MEX, units[BUILDER].orders[1].cmdID)
		units[50].x, units[50].seenBy = 4650, { [0] = "los" }
		turns(4)
		assert.are.equal(MOVE, units[BUILDER].orders[1].cmdID)
		assert.are.equal(spot, ai.storedJobs[BUILDER].resumed.spot)
		units[BUILDER].commands = 0 -- it got away
		for _, order in ipairs(turns(8, BUILDER)) do
			assert.are_not.equal(-MEX, order.cmdID)
		end
		for unitID = FIRST_TANK, FIRST_TANK + 9 do
			units[unitID].x = 4500
		end
		turns(8) -- until they are counted there
		units[BUILDER].commands = 0
		local order = turns(1, BUILDER)[1]
		assert.are.same({ -MEX, 4500 }, { order.cmdID, order.params[1] })
		assert.are.same({}, turns(8, BUILDER)) -- though the enemy is still beside it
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
		ai.teams[0].armyMetalBuilt, ai.teams[0].nanoTurrets = 100000, 4 -- as many as it may have
		local needs = {}
		for _, order in ipairs(turns(150, BUILDER)) do
			if order.cmdID < 0 then
				needs[#needs + 1] = GUNS[-order.cmdID] and "gun" or "other"
			end
		end
		assert.are.same({ "gun", "other", "gun", "other" }, { unpack(needs, 1, 4) })
	end)

	it("orders a third resurrection bot for 4,500 metal in the fields that its bots may go to", function()
		for metal, expected in pairs({ [4400] = false, [4500] = true }) do
			load(30, {
				queue = 0,
				dials = { menders = 0 },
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

	describe("with a wave that walks to an extractor of the enemy at 6900", function()
		local HELPER = 3
		local wave ---@type any

		-- One turn after the other, in which units walk and repair as their first order says, until the test is true.
		local function play(most, IsDone)
			for _ = 1, most do
				for unitID, unit in pairs(units) do
					local order = (unit.commands or 0) > 0 and unit.orders and unit.orders[1]
					if order and (order.cmdID == MOVE or order.cmdID == FIGHT) then
						local goal = { x = order.params[1], z = order.params[3] }
						local left = distance(unit, goal)
						local speed = math.min(UNIT_DEFS[unit.defID].speed, unit.speedLimit or math.huge)
						local share = left > 0 and math.min(speed * TURN / 30 / left, 1) or 1
						unit.x, unit.z = unit.x + (goal.x - unit.x) * share, unit.z + (goal.z - unit.z) * share
						if share == 1 then
							table.remove(unit.orders, 1)
							unit.commands = unit.commands - 1
						end
					elseif order and order.cmdID == REPAIR then
						game.work(unitID, TURN)
					end
				end
				turns(1)
				if IsDone() then
					return
				end
			end
			error("not within " .. most .. " turns")
		end

		-- Ten tanks, of which one stays at home, a turret for construction at the base and what a case adds.
		local function start(more, unitDefs, dials)
			local all = {
				[4] = { NANO_TURRET, 1300 },
				[50] = { MEX, 6900, { team = 1, seenBy = { [0] = "los" } } },
			}
			dials = table.merge({ firstWave = 0 }, dials or {})
			load(10, { unitDefs = unitDefs, dials = dials, units = table.merge(all, more) })
			turns(2)
			wave = assert(ai.armies[0].waves[1])
			assert.is_true(ai.groupOf[FIRST_TANK + 9] == wave)
		end

		it("takes a damaged unit to a bot halfway, and back to its wave when it is healed", function()
			start({ [HELPER] = { BOT, BASE } })
			play(200, function()
				local point = ai.forwardPoints[0]
				return point and point.isStaffed
			end)
			local tank = units[FIRST_TANK + 9]
			assert.is_true(tank.x > BASE + 2500)
			tank.health = 40
			play(1, function()
				return ai.inRepair[FIRST_TANK + 9] ~= nil
			end)
			local point = ai.forwardPoints[0]
			assert.is_true(ai.inRepair[FIRST_TANK + 9].point == point)
			play(150, function()
				return ai.inRepair[FIRST_TANK + 9] == nil
			end)
			assert.are.equal(100, tank.health)
			assert.is_true(tank.x > BASE + 800, tank.x) -- not at home
			assert.is_true(ai.groupOf[FIRST_TANK + 9] == wave)
			assert.is_true(wave.present < wave.threat) -- nobody counts on it yet
			play(150, function()
				return wave.present == wave.threat
			end)
			assert.is_true(ai.groupOf[FIRST_TANK + 9] == wave)
		end)

		it("keeps anti-air behind it on the whole way", function()
			local AA_UNIT = 30
			start({ [AA_UNIT] = { AA, BASE + 300 } })
			assert.is_true(ai.groupOf[AA_UNIT] == wave)
			local least, most = math.huge, 0 ---@type number, number
			play(200, function()
				local behind = wave.centre and wave.centre.x > 4000 and wave.centre.x - units[AA_UNIT].x
				least, most = math.min(least, behind or least), math.max(most, behind or most)
				return wave.state == "attack"
			end)
			assert.is_true(least >= 400, least)
			assert.is_true(most >= least and most <= 1000, most)
			assert.are.equal(wave.count - 1, wave.fighters)
		end)

		it("keeps two of four constructors for repair without bots, at the point halfway until that closes", function()
			local builders = {}
			for unitID = 5, 8 do
				builders[unitID] = { CONSTRUCTOR, BASE + 200 }
			end
			start(builders, DEFS_WITHOUT_BOTS)
			play(200, function()
				local point = ai.forwardPoints[0]
				return point and point.isStaffed
			end)
			assert.are.equal(2, ai.teams[0].planned.mend)
			ai.danger[0][1] = { x = ai.forwardPoints[0].x, z = Z, ends = math.huge }
			play(3, function()
				return ai.forwardPoints[0] == nil
			end)
			turns(1)
			local x = ai.RepairPlace(0)
			for unitID in pairs(builders) do
				local plan = ai.plans[unitID]
				local order = plan and plan.need == "mend" and units[unitID].orders[1]
				assert.is_true(not order or order.params[1] == x)
			end
		end)

		local function isStaffed()
			local point = ai.forwardPoints[0]
			return point and point.isStaffed
		end

		-- So many enemies in sight between the wave and its target.
		local function meet(count, x)
			for unitID = 60, 59 + count do
				add(unitID, TANK, x, { team = 1, seenBy = { [0] = "los" } })
			end
		end

		-- They die where the team sees the ground.
		local function killAll(x)
			game.sight[0] = { { x = x, z = Z, radius = 1000 } }
			for unitID = 60, 79 do
				if units[unitID] then
					game.remove(unitID, 0, FIRST_TANK + 9)
				end
			end
		end

		it("attacks whom it meets, leaves a lost fight whole and goes again from the point", function()
			start({ [HELPER] = { BOT, BASE } })
			play(250, function()
				return wave.centre and wave.centre.x > 4300
			end)
			assert.are.equal("march", wave.state)
			local HURT = FIRST_TANK + 9
			meet(3, 5000)
			play(20, function()
				return wave.isInContact
			end)
			assert.are.same({ "attack", 5000 }, { wave.state, wave.target.x })
			killAll(5000)
			play(100, function()
				return wave.target.x == 6900 and wave.centre.x > 5600 and isStaffed()
			end)

			local members, army, x = wave.count, ai.armies[0], wave.centre.x
			meet(20, 6300)
			play(20, function()
				return wave.endedBy
			end)
			units[HURT].health = 40
			assert.are.equal("left", wave.endedBy)
			local front, point = army.frontGroup, ai.forwardPoints[0]
			assert.are.equal(members, front.count)
			assert.is_true(ai.groupOf[HURT] == front)
			assert.is_true(point.x > BASE + 800 and point.x < x - 1000)

			play(5, function()
				return ai.inRepair[HURT]
			end)
			assert.is_true(ai.inRepair[HURT].point == point)
			play(200, function()
				return not ai.inRepair[HURT] and ai.groupOf[HURT] == front
			end)
			assert.are.equal(100, units[HURT].health)
			play(130, function() -- when that target counts again
				return (army.skip[wave.cell] or 0) < ai.slotFrame
			end)
			turns(5) -- the enemies are still there, so nobody goes
			assert.are.same({ {}, members }, { army.waves, front.count })
			killAll(6300)
			play(20, function()
				return army.waves[1]
			end)
			wave = army.waves[1]
			assert.is_nil(army.frontGroup)
			assert.are.equal(10, wave.count) -- those at home come to the point, too
			assert.are.same({ true, front.goal.x }, { wave.isAtFront, wave.goal.x })
			play(150, function()
				return not wave.isAtFront
			end)
			assert.are.equal("march", wave.state)
			assert.is_true(wave.goal.x > point.x and wave.target.x == 6900)
		end)

		it("is repaired where it won a fight by the bot that follows it, and then goes on", function()
			start({ [HELPER] = { BOT, BASE }, [5] = { BOT, BASE } }, nil, { mendInFight = 0.4 })
			play(250, function()
				return wave.centre and wave.centre.x > 4300
			end)
			units[HELPER].x, units[5].x = 3900, 3900 -- as if it had gathered on its way
			meet(3, 5000)
			play(20, function()
				return wave.isInContact
			end)
			for unitID = FIRST_TANK + 5, FIRST_TANK + 9 do
				units[unitID].health = 50 -- enough to go on fighting
			end
			killAll(5000)
			play(5, function()
				return wave.mendsUntil
			end)
			local x, members = wave.centre.x, wave.count
			assert.are.same({ "hold", {} }, { wave.state, ai.inRepair })
			play(40, function()
				return not wave.mendsUntil
			end)
			local health = 0 ---@type number
			for unitID = FIRST_TANK + 5, FIRST_TANK + 9 do
				health = health + units[unitID].health
			end
			assert.is_true(health >= 450, health)
			assert.is_true(math.abs(wave.centre.x - x) <= 200)
			play(100, function()
				return wave.target.x == 6900 and wave.centre.x > 5600
			end)
			assert.are.equal(members, wave.count)
		end)

		it("gets a radar at its forward point, by a constructor from the base", function()
			start({ [HELPER] = { BOT, BASE }, [BUILDER] = { CONSTRUCTOR, BASE + 200, { commands = 1 } } })
			game.add(5, { defID = RADAR, team = 0, x = BASE, z = Z })
			play(250, function()
				return isStaffed() and wave.centre.x > 5700
			end)
			local point = ai.forwardPoints[0]
			assert.is_true(point.x > BASE + 1250)
			local place ---@type table?
			play(40, function()
				local plan = ai.plans[BUILDER]
				place = plan and plan.need == "radar" and plan or nil
				units[BUILDER].commands = place and 1 or 0
				return place
			end)
			place = assert(place)
			assert.is_true(distance(place, point) <= 400)
			game.add(6, { defID = RADAR, team = 0, x = place.x, z = place.z }, BUILDER)
			for _ = 1, 40 do
				units[BUILDER].commands = 0
				turns(1)
				local plan = ai.plans[BUILDER]
				assert.is_false(plan ~= nil and plan.need == "radar")
			end
		end)
	end)

	it("cloaks its commander only while it is in trouble, with one order each", function()
		local enemy = { TANK, 2300, { team = 1, seenBy = { [0] = "los" } } }
		load(0, { units = { [3] = { COMMANDER, BASE }, [50] = enemy } })
		game.resources[0].energy = { stock = 9000, storage = 10000, income = 200, spent = 0 }
		local function cloaks()
			local given = {}
			for _, order in ipairs(game.orders) do
				given[#given + 1] = order.cmdID == WANT_CLOAK and order.params[1] or nil
			end
			return given
		end
		turns(5)
		assert.are.same({}, cloaks())
		units[3].health = 40
		turns(5)
		assert.are.same({ 1 }, cloaks())
		units[3].health = 90
		turns(5)
		assert.are.same({ 1, 0 }, cloaks())
	end)
end)

-- An island around 2000, 4000 with a shore at 2700 and deep water from 2900 on.
describe("SimpleAI on an island", function()
	local HOVER, LAB = SimpleAISupport.HOVER_CONSTRUCTOR, SimpleAISupport.ADVANCED_SHIPYARD
	local BUILDER_SHIP, DEEP_MEX = SimpleAISupport.ADVANCED_SHIP_CONSTRUCTOR, SimpleAISupport.DEEP_MEX
	local PLANT_X, FIRST, SECOND = 2000, 2, 3
	local game ---@type SimpleAISpecGame

	local DEFS = table.shallowCopy(SimpleAISupport.SEA_DEFS)
	DEFS[MEX] = table.merge(DEFS[MEX], { maxWaterDepth = 10e6 }) -- as in the game

	-- At 5 metal per second it wants no turret for construction.
	local function load(units, metalIncome, energyIncome)
		game = SimpleAISupport.load(SimpleAISupport.seaSetup({
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = DEFS,
			units = units,
			buildingsBlock = true,
			dials = { scout = math.huge, firstWave = 1e9, radars = 0 },
		}))
		game.gadget:Initialize()
		local metal, energy = game.resources[0].metal, game.resources[0].energy
		metal.stock, metal.income, energy.income = 0, metalIncome or 5, energyIncome or 200
	end

	-- The first place where the unit should build the type in so many frames. Without `isBusy` it is free all the time.
	local function placeOf(unitID, defID, frames, isBusy)
		for _ = 1, math.ceil(frames / TURN) do
			local unit, before = game.units[unitID], #game.orders ---@type any, integer
			unit.commands = isBusy and unit.commands or 0
			game.run(game.frame, game.frame + TURN - 1)
			game.frame = game.frame + 1
			for i = before + 1, #game.orders do
				local order = game.orders[i] --[[@as table]]
				if order.unitID == unitID and order.cmdID == MOVE then
					unit.x, unit.z = order.params[1], order.params[3] -- first across the shore
				elseif order.unitID == unitID and order.cmdID == -defID then
					return order.params
				end
			end
		end
	end

	local function builder(defID, x, z)
		return { defID = defID, team = 0, x = x, z = z or Z, commands = 1 }
	end

	it("keeps builders on land away from metal under deep water, which a hovercraft takes", function()
		load({
			[PLANT] = { defID = FACTORY, team = 0, x = PLANT_X, z = Z, queue = 5 },
			[FIRST] = builder(CONSTRUCTOR, 2650),
			[SECOND] = builder(HOVER, 2650),
			[4] = { defID = MEX, team = 0, x = 2000, z = 3600 },
			[5] = { defID = MEX, team = 0, x = 1600, z = Z },
		})
		local shore = assert(placeOf(FIRST, MEX, 150))
		assert.are.equal(2800, shore[1])
		game.add(6, { defID = MEX, team = 0, x = 2800, z = Z }, FIRST)
		assert.is_nil(placeOf(FIRST, MEX, 900))
		game.units[FIRST].commands = 1
		assert.are.equal(3200, assert(placeOf(SECOND, MEX, 150))[1])
	end)

	it("sends nobody of the same kind where a builder did not get to, but a hovercraft", function()
		local near, far = { x = 2000, y = 50, z = 3600 }, { x = 2300, y = 50, z = 4200 }
		local farther = { x = 1500, y = 50, z = Z }
		load({
			[PLANT] = { defID = FACTORY, team = 0, x = PLANT_X, z = Z, queue = 5 },
			[FIRST] = builder(CONSTRUCTOR, 2000, 3800),
			[SECOND] = builder(CONSTRUCTOR, 2000, 3800),
			[4] = builder(HOVER, 2000, 3800),
		})
		local spots = game.env.GG.resource_spot_finder.metalSpotsList
		for i = #spots, 1, -1 do
			spots[i] = nil
		end
		table.append(spots, { near, far, farther })
		assert.are.equal(near.z, assert(placeOf(FIRST, MEX, 150))[3])
		assert.are.equal(far.z, assert(placeOf(FIRST, MEX, 600, true))[3]) -- it stood still for 300 frames
		assert.are.equal(farther.x, assert(placeOf(SECOND, MEX, 150))[1])
		assert.are.equal(near.z, assert(placeOf(4, MEX, 150))[3])
	end)

	it("goes to tech level 2 with a hovercraft, a shipyard and its ship, for metal under the sea", function()
		local units = {
			[PLANT] = { defID = SimpleAISupport.HOVER_FACTORY, team = 0, x = PLANT_X, z = Z, queue = 5 },
			[20] = builder(NANO_TURRET, 2100, 4100),
		}
		for i = 1, 4 do
			units[10 + i] = builder(HOVER, 2200, Z + 50 * i)
		end
		load(units, 30, 900)
		for _, resource in pairs(game.resources[0]) do
			resource.stock, resource.storage = 3000, 4000
		end
		local place = assert(placeOf(11, LAB, 1200))
		assert.is_true(game.env.Spring.GetGroundHeight(place[1], place[3]) <= -30)
		game.add(90, { defID = LAB, team = 0, x = place[1], z = place[3], isBeingBuilt = true, queue = 0 }, 11)
		game.finish(90)
		assert.is_not_nil(placeOf(90, BUILDER_SHIP, 150, true))
		game.add(91, { defID = BUILDER_SHIP, team = 0, x = place[1], z = place[3] + 200 })
		local spot = assert(placeOf(91, DEEP_MEX, 300))
		assert.is_true(game.env.Spring.GetGroundHeight(spot[1], spot[3]) <= -30)
	end)
end)

-- Teams 0 and 2 are played, their ally 3 is a human without a factory. Each case goes the whole way to tech level 2.
describe("SimpleAI's side as a whole", function()
	local HUMAN, ENEMY = 3, 1
	local LAB_ID, FIRST = 90, { [0] = 100, [2] = 200 } -- unitIDs: the T2 factory, and the first unit of each team
	local STARTS = { [0] = { x = 1000, z = Z }, [2] = { x = 2000, z = Z }, [HUMAN] = { x = 4000, z = Z } }

	-- What the constructors out of the first land factory of a commander need for tech level 2, by what defs.lua makes of them.
	local function typesOf(setup, commanderDefID)
		local ai = SimpleAISupport.load(table.merge({ teams = { [0] = "SimpleAI" } }, setup)).ai --[[@as any]]
		local types = {}
		for _, factoryDefID in ipairs(ai.BuildOptions[commanderDefID].factories) do
			types.factory = types.factory or (ai.factoryKind[factoryDefID] == "land" and factoryDefID) or nil
		end
		types.constructor = ai.constructorOf[types.factory]
		local options = ai.BuildOptions[types.constructor]
		types.nano, types.extractor = options.nanoTurrets[1], options.extractors[1]
		types.army = ai.BuildOptions[types.factory].army[1]
		types.armyUnits = math.ceil(1000 / ai.threat[types.army]) -- for which a side dares to save
		return types
	end

	local function goesToT2(setup, commanderDefID)
		local types, units, spots = typesOf(setup, commanderDefID), {}, {}
		for teamID, first in pairs(FIRST) do
			local x = STARTS[teamID].x
			units[first] = { defID = types.factory, team = teamID, x = x, z = Z } -- it never has an order for long
			units[first + 1] = { defID = types.nano, team = teamID, x = x + 200, z = Z, commands = 1 }
			for i = 1, 4 do
				local builder = { defID = types.constructor, team = teamID, x = x, z = Z + 200 } ---@type table
				builder.commands, builder.isWorking = 1, true
				units[first + 1 + i] = builder
			end
			for i = 1, 3 do
				units[first + 10 + i] = { defID = types.extractor, team = teamID, x = x, z = Z + 300 + 300 * i }
				spots[#spots + 1] = { x = x, y = 50, z = Z + 300 + 300 * i }
			end
		end
		for unitID = FIRST[2] + 31, FIRST[2] + 30 + types.armyUnits do
			units[unitID] = { defID = types.army, team = 2, x = 2300, z = Z }
		end
		units[50] = { defID = types.army, team = ENEMY, x = 7500, z = Z, seenBy = { [0] = "los", [2] = "los" } }
		local game = SimpleAISupport.load(table.merge({
			teams = { [0] = "SimpleAIHard", [ENEMY] = "", [2] = "SimpleAIHard", [HUMAN] = "" },
			allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0, [HUMAN] = 0 },
			startPositions = STARTS,
			units = units,
			metalSpots = spots,
			income = 40,
			dials = { scout = math.huge, firstWave = 1e9, bots = 0, techRole = 1 }, -- which is off at every level
		}, setup))
		local ai = game.ai --[[@as any]]
		units = game.units -- the merge made a copy
		game.gadget:Initialize()
		for teamID in pairs(FIRST) do
			game.resources[teamID].energy = { stock = 9000, storage = 10000, income = 900, spent = 0 }
		end

		---The orders that a unit gets in the next frames, states left out.
		local function ordersOf(unitID, frames)
			local orders, before = {}, #game.orders
			game.run(game.frame, game.frame + frames - 1)
			game.frame = game.frame + 1
			for i = before + 1, #game.orders do
				local order = game.orders[i] --[[@as table]]
				if order.unitID == unitID and not SimpleAISupport.isState(order.cmdID) then
					orders[#orders + 1] = order
				end
			end
			return orders
		end

		local function orderOf(unitID, frames)
			return ordersOf(unitID, frames)[1] or {}
		end

		local function makesArmy(factoryID)
			for _, order in ipairs(ordersOf(factoryID, 60)) do
				if ai.unitClass[-order.cmdID] == "army" then
					return true
				end
			end
			return false
		end

		orderOf(0, 600)
		assert.are.same({ 0 }, ai.advancedPlans[0].makers)
		local paid = 0
		for _, transfer in ipairs(game.transfers) do
			assert.are.same({ 2, 0, "metal" }, { transfer.from, transfer.to, transfer.resource })
			paid = paid + transfer.amount
		end
		assert.is_true(paid > 50)

		units[102].commands, units[102].isWorking = 0, nil
		local order = orderOf(102, 90)
		local labDefID = -order.cmdID
		assert.is_true(ai.isAdvancedFactory[labDefID] and ai.factoryKind[labDefID] == "land")
		local x, z = order.params[1], order.params[3]
		local lab = { defID = labDefID, team = 0, x = x, z = z, isBeingBuilt = true, progress = 0.1, queue = 0 }
		game.add(LAB_ID, lab, 102)
		assert.are.same({ true, true }, { makesArmy(100), makesArmy(200) })
		units[LAB_ID].progress = 0.7
		orderOf(0, 30)
		-- Two builders and the turret for construction reclaim the T1 factory, the next one helps with the new one.
		for unitID = 103, 105 do
			units[unitID].commands, units[unitID].isWorking = 0, nil
			order = orderOf(unitID, 30)
			local expected = unitID < 105 and { 90, 100 } or { REPAIR, LAB_ID }
			assert.are.same(expected, { order.cmdID, order.params[1] })
		end
		assert.are.same({ 90, 100 }, { units[101].orders[1].cmdID, units[101].orders[1].params[1] })
		assert.are.same({ false, true }, { makesArmy(100), makesArmy(200) })
		game.remove(100)
		game.finish(LAB_ID)

		-- Three constructors walk out of it. The first one stays, the second one is for the ally, the third one for the human.
		local constructorDefID = ai.constructorOf[labDefID]
		for unitID = LAB_ID + 1, LAB_ID + 3 do
			units[LAB_ID].queue = 0
			assert.are.equal(-constructorDefID, orderOf(LAB_ID, 60).cmdID)
			units[LAB_ID].queue = 5
			game.add(unitID, { defID = constructorDefID, team = 0, x = x + 400, z = z })
			orderOf(unitID, 60)
		end
		assert.are.same({ 0, 2 }, { units[LAB_ID + 1].team, units[LAB_ID + 2].team })
		local gift = units[LAB_ID + 3]
		assert.are.same({ 0, MOVE, 4000 }, { gift.team, gift.orders[1].cmdID, gift.orders[1].params[1] })
		gift.x, gift.z = 3700, Z
		orderOf(0, 60)
		assert.are.equal(HUMAN, gift.team)
		assert.are.equal(0, gift.commands)

		-- The ally puts a better extractor in the place of one of its own.
		local upgrade = units[LAB_ID + 2].orders[1]
		assert.is_true(ai.SimpleExtractorDefs[-upgrade.cmdID] > ai.SimpleExtractorDefs[types.extractor])
		assert.are.equal(2000, upgrade.params[1])
		orderOf(0, 330)
		assert.is_nil(ai.advancedPlans[0]) -- it is done
		game.add(LAB_ID + 4, { defID = constructorDefID, team = 0, x = x + 400, z = z, commands = 1, isWorking = true })
		units[LAB_ID].queue = 0
		assert.is_true(makesArmy(LAB_ID))
		assert.are.equal(0, units[LAB_ID + 4].team)
	end

	it("pays for one T2 factory, which gives a constructor to an ally and to a human each", function()
		goesToT2({ unitDefs = SimpleAISupport.ADVANCED_DEFS }, COMMANDER)
	end)

	-- Every faction of the game, Legion too, from its commander on.
	local real = VFS.Include("spec/luarules/simpleai/real_defs.lua").load()
	for _, name in ipairs(real.startUnits) do
		it("does so with the real unit defs of a faction: " .. name, function()
			goesToT2(real.setup, real.ids[name])
		end)
	end
end)

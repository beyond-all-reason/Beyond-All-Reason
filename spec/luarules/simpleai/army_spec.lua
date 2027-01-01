-- luarules/simpleai/army.lua and waves.lua: the groups of a team, its waves, the alarm at home and the scout.
-- targets.lua is replaced: it knows one target of a chosen strength, and one place to look at.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, SCOUT, MEDIC, FACTORY =
	SimpleAISupport.TANK, SimpleAISupport.SCOUT, SimpleAISupport.MEDIC, SimpleAISupport.FACTORY
local CONSTRUCTOR = SimpleAISupport.CONSTRUCTOR
local SHIP, HOVER, PLANE, TURRET =
	SimpleAISupport.SHIP, SimpleAISupport.HOVER, SimpleAISupport.PLANE, SimpleAISupport.TURRET
local MOVE, FIGHT = 10, 16
local TURN = 15
local FIRST_WAVE, PATIENCE = 7200, 7200 -- of the normal level
local ENEMY = 1
local TEAM_SEES_ALL = { seesAll = { [0] = true } }

describe("SimpleAI's army", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type SimpleAIContext
	local units ---@type table<integer, SimpleAISpecWorldUnit>
	local known ---@type { target: table?, best: table?, place: table?, placeKind: string?, isForScout: true?, asked: table[] }

	-- Homes are at 4000, 4000 and the best target seen from there is in the east, so the rally point is at 4600, 4000.
	---@param setup table?
	local function load(setup)
		known = { asked = {}, best = { x = 8000, z = 4000 } }
		local world = {
			teams = { [0] = "SimpleAI", [ENEMY] = "" },
			unitDefs = SimpleAISupport.UNIT_DEFS,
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
					context.BestTarget = function(teamID, kind, x, z, force, share)
						local target = (known --[[@as table]]).target
						local base, odds = context.armies[teamID].base, share * context.levelOf[teamID].marginMobile
						local isAnyAsked = kind == "air" and share == 0
						if isAnyAsked and x == base.x and z == base.z then -- where to gather
							assert.are.equal(context.levelOf[teamID].waveMetal, force)
							return known.best and known.best.x, known.best and known.best.z
						elseif not target or not (isAnyAsked or (target.kind or kind) == kind) then
							return
						end
						table.insert(known.asked, { kind = kind, x = x, z = z, force = force, odds = odds })
						local cell = context.CellAt(target.x, target.z)
						local isLeftOut = (context.armies[teamID].skip[cell] or 0) > context.slotFrame
						if odds * target.strength <= force and not isLeftOut then
							return target.x, target.z, cell
						end
					end
					context.NextPlace = function(_, kind, x, _, maxDistance, isScout)
						local place = known.place
						known.placeKind, known.isForScout = kind, isScout
						if place and math.abs(place.x - x) <= maxDistance then
							return place.x, place.z, context.CellAt(place.x, place.z)
						end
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
		for _, teamID in ipairs(ai.SimpleAITeamIDs) do
			ai.commanderHome[teamID] = { x = 4000, z = 4000 }
		end
	end

	-- Close enough to the rally point to count for a wave.
	local function add(unitID, defID, x, team)
		units[unitID] = { defID = defID, team = team or 0, x = x or 4200, z = 4000 }
	end

	local function addTanks(count, x)
		for unitID = 1, count do
			add(unitID, TANK, x)
		end
	end

	-- One turn of the only played team.
	local function turn(frame)
		game.orders = {}
		game.run(frame, frame + TURN - 1)
	end

	local function lose(unitID)
		game.gadget:MetaUnitRemoved(unitID, units[unitID].defID, 0)
		units[unitID] = nil
	end

	---@return SimpleAIArmy
	local function army(teamID)
		return ai.armies[teamID] --[[@as SimpleAIArmy]]
	end

	-- The first one that is out.
	---@return SimpleAIGroup
	local function wave()
		return army(0).waves[1] --[[@as SimpleAIGroup]]
	end

	---@return SimpleAIAlarm
	local function alarmOf(teamID)
		return army(teamID).alarm --[[@as SimpleAIAlarm]]
	end

	-- Unit IDs of a group.
	local function membersOf(group)
		local unitIDs = {}
		for unitID in pairs(units) do
			if ai.groupOf[unitID] == group then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		table.sort(unitIDs)
		return unitIDs
	end

	-- Where the orders of the turn went, by unit ID.
	local function goals()
		local found = {}
		for _, order in ipairs(game.orders) do
			assert.is_nil(found[order.unitID])
			found[order.unitID] = order.params[1]
		end
		return found
	end

	local function lastAsked()
		return known.asked[#known.asked] --[[@as table]]
	end

	local function firstOrder()
		return (assert(game.orders[1]))
	end

	-- What the last scan saw of armed enemies, in the frame of the turn.
	local function see(x, strength, frame)
		local view = ai.viewOf[0]
		local facts = { mobile = strength, mobileX = x, mobileZ = 4000, mobileAt = frame }
		SimpleAISupport.know(ai, ai.CellAt(x, 4000), facts)
		view.scannedAt = frame
		ai.RaiseAlarms(view)
	end

	local function lookAt(cell, frame)
		ai.viewOf[0].lookedAt[cell] = frame
	end

	-- Frame until which the place is no target.
	local function leftOutUntil(x)
		return army(0).skip[ai.CellAt(x, 4000)]
	end

	local function setThreatAt(x, strength)
		SimpleAISupport.know(ai, ai.CellAt(x, 4000), { fixed = strength })
	end

	-- Sends this many tanks on their way to a target at 7000. For each four, one stays at home, with the lowest unit IDs.
	local function launchTanks(count, setup)
		addTanks(count + math.floor(count / 4))
		load(setup)
		known.target = { x = 7000, z = 4000, strength = 0 }
		setThreatAt(7000, 100)
		turn(0)
		turn(FIRST_WAVE)
		assert.are.equal(count, wave().count)
	end

	-- All of them reach the place before the target, at 5800, and attack from this frame on.
	local ATTACK = FIRST_WAVE + 1200
	local function attackWithTanks(count)
		launchTanks(count)
		for _, unitID in ipairs(membersOf(wave())) do
			units[unitID].x = 5800
		end
		turn(ATTACK - TURN)
		turn(ATTACK)
		assert.are.equal("attack", wave().state)
	end

	before_each(function()
		units = {}
	end)

	describe("at home", function()
		it("sends each new unit to the rally point once, but none that is unfinished or dying", function()
			add(1, TANK)
			add(2, PLANE)
			add(3, TANK)
			add(4, TANK)
			units[3].isBeingBuilt, units[4].dead = true, true
			load()
			turn(0)
			assert.are.same({ 4600, 4600 }, goals())
			assert.are.equal(MOVE, firstOrder().cmdID)
			assert.are.same({ 4600, 50, 4000 }, firstOrder().params)
			assert.are.equal(2, army(0).home.count)

			units[1].commands, units[3].isBeingBuilt = 0, nil
			turn(TURN)
			assert.are.same({ [3] = 4600 }, goals())
		end)

		it("leaves unarmed units with the buildings, whatever the army does", function()
			add(1, FACTORY, 3000)
			add(2, MEDIC)
			load()
			units[1].queue = 5
			turn(0)
			assert.are.same({ [2] = 3000 }, goals())
			assert.is_nil(ai.groupOf[2])
			turn(TURN)
			assert.are.same({}, goals())
		end)

		it("gathers on ground on which the units can stand", function()
			for name, case in pairs({
				["land all around"] = { ground = 50, tank = 4600, ship = 4000 },
				["a river in front"] = { from = 4500, to = 4800, tank = 4300, ship = 4600 }, -- 4900 is on the other side
				["the sea in front"] = { from = 4500, to = 9999, tank = 4300, ship = 4600 },
				["water all around"] = { ground = -50, tank = 4000, ship = 4600 },
			}) do
				units = {}
				add(1, TANK)
				add(2, SHIP)
				load({
					groundHeight = case.ground or function(x)
						return x >= case.from and x <= case.to and -50 or 50
					end,
				})
				turn(0)
				assert.are.same({ case.tank, case.ship }, goals(), name)
			end
		end)

		it("gathers beside the way to the enemy when that is water, and on the map", function()
			for name, case in pairs({
				["north"] = { maxX = 9999, minZ = 4100, maxZ = 9999, 4424, 4424 },
				["south"] = { maxX = 9999, minZ = 0, maxZ = 3900, 4424, 3575 },
				["east"] = { maxX = 4100, minZ = 0, maxZ = 9999, 4000, 4600 },
				["east and south"] = { maxX = 4100, minZ = 0, maxZ = 4100, 4000, 3400 },
			}) do
				units = {}
				add(1, TANK)
				load({
					groundHeight = function(x, z)
						return x <= case.maxX and z >= case.minZ and z <= case.maxZ and 50 or -50
					end,
				})
				turn(0)
				local rallyX, _, rallyZ = unpack(firstOrder().params)
				assert.are.same({ case[1], case[2] }, { math.floor(rallyX or 0), math.floor(rallyZ or 0) }, name)
			end

			units = {}
			add(1, TANK)
			load()
			ai.commanderHome[0] = { x = 7700, z = 4000 }
			turn(0)
			assert.are.same({ 8000 }, goals()) -- 8300 and 8600 are outside

			for baseZ, rallyZ in pairs({ [7700] = 8000, [500] = 200 }) do
				units = {}
				add(1, TANK)
				load()
				ai.commanderHome[0] = { x = 4000, z = baseZ }
				known.best = { x = 4000, z = baseZ < rallyZ and 8192 or 0 }
				turn(0)
				assert.are.equal(rallyZ, firstOrder().params[3])
			end
		end)

		it("moves the rally point only after its home has moved far", function()
			add(1, TANK)
			load()
			turn(0)
			ai.commanderHome[0] = { x = 4600, z = 4000 }
			turn(TURN)
			assert.are.same({}, goals())
			ai.commanderHome[0] = { x = 4601, z = 4000 }
			turn(2 * TURN)
			assert.are.same({ 5201 }, goals())
			known.best = { x = 1000, z = 4000 }
			ai.commanderHome[0] = { x = 4000, z = 4000 }
			turn(3 * TURN)
			assert.are.same({ 3400 }, goals())
		end)

		it("gathers towards the place opposite home while it knows no enemy", function()
			add(1, TANK)
			load()
			known.best = nil
			ai.commanderHome[0] = { x = 1096, z = 4096 }
			turn(0)
			assert.are.same({ 1696, 50, 4096 }, firstOrder().params)
		end)

		it("has its home at a building when it never had a commander", function()
			add(1, TANK, 1000)
			add(2, TURRET, 3000)
			add(3, TANK, 1000)
			load()
			ai.commanderHome[0] = nil
			turn(0)
			assert.are.same({ [1] = 3600, [3] = 3600 }, goals())
		end)

		it("goes back to the start after its last commander died in a refuge", function()
			for name, case in pairs({
				["it was the last one"] = { goal = 4600 },
				["another one lives"] = { goal = 1600, others = 1 },
			}) do
				units = {}
				add(1, TANK)
				add(2, SimpleAISupport.COMMANDER, 4000)
				if case.others then
					add(3, SimpleAISupport.COMMANDER, 4000)
				end
				load()
				turn(0)
				ai.commanderStart[0], ai.commanderHome[0] = { x = 4000, z = 4000 }, { x = 1000, z = 4000 }
				turn(TURN)
				lose(2)
				turn(2 * TURN)
				turn(3 * TURN)
				assert.are.equal(case.goal, army(0).home.goal.x, name)
			end
		end)

		it("orders eight units per frame and leaves none out", function()
			addTanks(200)
			load()
			game.orders = {}
			game.run(0, 2 * TURN - 1)
			local perFrame, perUnit = {}, {}
			for _, order in ipairs(game.orders) do
				perFrame[order.frame] = (perFrame[order.frame] or 0) + 1
				perUnit[order.unitID] = (perUnit[order.unitID] or 0) + 1
			end
			assert.are.equal(8, perFrame[0])
			assert.are.equal(8, math.max(unpack(perFrame)))
			for unitID = 1, 200 do
				assert.are.equal(1, perUnit[unitID])
			end
		end)

		it("repeats the order of a unit that stands idle too far away, after a while", function()
			for name, case in pairs({
				["idle far away"] = { x = 5101, commands = 0, frame = 615, goal = 4600 },
				["not yet"] = { x = 5101, commands = 0, frame = 600 },
				["idle close by"] = { x = 5099, commands = 0, frame = 615 },
				["on its way"] = { x = 5101, commands = 1, frame = 615 },
			}) do
				units = {}
				add(1, TANK, case.x)
				load()
				turn(0)
				units[1].commands = case.commands
				turn(case.frame)
				assert.are.same({ case.goal }, goals(), name)
			end
		end)

		it("keeps a goal on the map with the scatter of the units", function()
			add(1, TANK)
			load({
				random = function(low, high)
					return low == -100 and high or low
				end,
			})
			turn(0)
			army(0).alarm = { x = 8180, z = 8180, strength = 100, answerAt = 0, last = 14 }
			turn(TURN)
			assert.are.same({ 8191, 50, 8191 }, firstOrder().params)
		end)
	end)

	describe("launches a wave", function()
		it("at its first frame, of all but a fifth", function()
			addTanks(10)
			load()
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE - TURN)
			assert.is_nil(wave())
			turn(FIRST_WAVE)
			assert.are.same({ 3, 4, 5, 6, 7, 8, 9, 10 }, membersOf(wave()))
			assert.are.equal(5800, goals()[3]) -- 1200 before the target
			assert.is_nil(goals()[1])
			assert.are.equal(400, army(0).home.threat)
			assert.are.equal(1600, wave().threat)
		end)

		it("whose search for a target leaves less for the builders in that frame", function()
			for tanks, queriesLeft in pairs({ [10] = 90, [2] = 100 }) do -- two are too few to look for a target
				units = {}
				addTanks(tanks)
				load()
				known.target = { x = 7000, z = 4000, strength = 0 }
				turn(0)
				game.run(FIRST_WAVE, FIRST_WAVE)
				assert.are.equal(queriesLeft, ai.queriesLeft)
			end
		end)

		it("of its size: seconds of income, times what the team rolled", function()
			for name, case in pairs({
				["the least size"] = { income = 0, size = 500 },
				["30 seconds"] = { income = 30, size = 900 },
				["a small roll"] = { income = 30, roll = 80, size = 720 },
				["a large roll"] = { income = 0, roll = 120, size = 600 },
			}) do
				local unitDefs = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
				local gun = { { weaponDef = 1 } }
				unitDefs[20] = SimpleAISupport.unitDef("exact", { speed = 60, metalCost = case.size, weapons = gun })
				unitDefs[21] =
					SimpleAISupport.unitDef("short", { speed = 60, metalCost = case.size - 1, weapons = gun })
				for defID, isEnough in pairs({ [20] = true, [21] = false }) do
					units = {}
					add(1, defID)
					load({
						unitDefs = unitDefs,
						random = function(low)
							return low == 80 and (case.roll or 100) or low
						end,
					})
					ai.teams[0].metalIncome = case.income
					known.target = { x = 7000, z = 4000, strength = 0 }
					turn(0)
					turn(FIRST_WAVE)
					assert.are.equal(isEnough, wave() ~= nil, name)
				end
			end
		end)

		it("with the units that were at the rally point, wherever they are by then", function()
			addTanks(4)
			units[4].x = 3900 -- a unit that has not left its factory yet
			load()
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			units[1].x, units[2].x = 3000, 3000
			lose(3)
			add(5, TANK, 3900)
			turn(TURN)
			assert.are.equal(800, army(0).home.threat)
			turn(FIRST_WAVE)
			assert.is_nil(wave())
			units[4].x = 4100
			turn(FIRST_WAVE + TURN)
			turn(FIRST_WAVE + 2 * TURN)
			assert.are.same({ 1, 2, 4 }, membersOf(wave()))
		end)

		it("and leaves no more than a fifth at home, also when its units are large", function()
			local unitDefs = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
			for defID, metalCost in pairs({ [20] = 210, [21] = 110, [22] = 90, [23] = 900, [24] = 100 }) do
				local fields = { speed = 60, metalCost = metalCost, weapons = { { weaponDef = 1 } } }
				if defID == 24 then
					fields.weapons, fields.customParams = SimpleAISupport.WEAPONS.AA_GUN, { unitgroup = "aa" }
				end
				unitDefs[defID] = SimpleAISupport.unitDef("unit" .. defID, fields)
			end
			for name, case in pairs({
				["208 of 1040"] = { types = { 20, 21, 22, 20, 20, 20 }, home = { 2, 3 } },
				["without anti-air units"] = { types = { 24, 20, 20, 20 }, home = {} },
				["one of two"] = { types = { 22, 23 }, home = { 1 } },
			}) do
				units = {}
				for unitID, defID in ipairs(case.types) do
					add(unitID, defID)
				end
				load({ unitDefs = unitDefs })
				known.target = { x = 7000, z = 4000, strength = 0 }
				turn(0)
				turn(FIRST_WAVE)
				assert.is_truthy(wave(), name)
				assert.are.same(case.home, membersOf(army(0).home), name)
			end
		end)

		-- What leaves is tested, 480 of 600.
		it("only against what it can beat, until it has waited too long", function()
			for name, case in pairs({
				["with 0.9 of the enemy"] = { tanks = 3, strength = 533, isOut = true },
				["not with less"] = { tanks = 3, strength = 534, isOut = false },
				["not with less for a while"] = { tanks = 3, strength = 534, waited = PATIENCE - TURN, isOut = false },
				["not with half its size"] = { tanks = 2, strength = 0, waited = PATIENCE - TURN, isOut = false },
				["with half its size against anyone then"] = {
					tanks = 2,
					strength = 99999,
					waited = PATIENCE,
					isOut = true,
				},
				["not with a single tank then"] = { tanks = 1, strength = 0, waited = PATIENCE, isOut = false },
			}) do
				units = {}
				addTanks(case.tanks)
				load()
				known.target = { x = 7000, z = 4000, strength = case.strength }
				turn(0)
				turn(FIRST_WAVE + (case.waited or 0))
				assert.are.equal(case.isOut, wave() ~= nil, name)
			end
		end)

		it("counts its wait from the first unit at home", function()
			load()
			add(9, TURRET)
			turn(0)
			turn(FIRST_WAVE + PATIENCE)
			known.target = { x = 7000, z = 4000, strength = 0 }
			addTanks(2)
			turn(FIRST_WAVE + PATIENCE + TURN)
			turn(FIRST_WAVE + PATIENCE + 2 * TURN)
			assert.is_nil(wave())
			turn(FIRST_WAVE + 2 * PATIENCE + TURN)
			assert.are.equal(2, wave().count + army(0).home.count)
		end)

		it("towards a place to look at while it knows no enemy", function()
			addTanks(5)
			load()
			turn(0)
			turn(FIRST_WAVE)
			assert.is_nil(wave())
			known.place = { x = 7700, z = 4000 } -- further than a wave that is out looks
			turn(FIRST_WAVE + TURN)
			assert.is_truthy(wave())
			assert.is_nil(known.isForScout)
		end)

		it("again after a third of the time to the first one, when that is over", function()
			launchTanks(4)
			for unitID = 2, 5 do
				lose(unitID)
			end
			addTanks(8)
			turn(FIRST_WAVE + TURN)
			assert.is_nil(wave())
			turn(FIRST_WAVE + 2400 - TURN)
			assert.is_nil(wave())
			turn(FIRST_WAVE + 2400)
			assert.is_truthy(wave())
		end)

		it("of those at home while another one is out, which goes on", function()
			attackWithTanks(4)
			local first, due = wave(), FIRST_WAVE + 2400
			for unitID = 6, 10 do
				add(unitID, TANK)
			end
			turn(due - TURN)
			assert.are.equal(1, #army(0).waves)
			turn(due)
			assert.are.equal(2, #army(0).waves)
			assert.are.equal(first, wave())
			assert.are.same({ 2, 3, 4, 5 }, membersOf(first))
			assert.are.same({ 6, 7, 8, 9, 10 }, membersOf(army(0).waves[2]))
			for unitID = 6, 10 do
				lose(unitID)
			end
			turn(due + TURN)
			assert.are.equal(1, #army(0).waves)
			assert.are.equal(first, wave())
		end)

		it("with those of the one before only when they are back", function()
			attackWithTanks(4)
			local due = FIRST_WAVE + 2400
			for unitID = 6, 10 do
				add(unitID, TANK)
			end
			turn(due - 2 * TURN)
			known.target = { x = 7000, z = 4000, strength = 99999 }
			lookAt(wave().cell, math.huge)
			setThreatAt(7000, 0)
			turn(due - TURN)
			assert.is_nil(wave())
			assert.are.equal(10, army(0).home.count)
			known.target, army(0).skip = { x = 7000, z = 4000, strength = 0 }, {}
			units[2].x = 4100
			turn(due) -- the unit is back, but is counted after the launch
			assert.are.same({ 6, 7, 8, 9, 10 }, membersOf(wave()))
		end)

		it("of the kind that most of its units are, to ground on which they can stand", function()
			for name, case in pairs({
				["tanks"] = { { TANK, TANK, TANK, SHIP }, "land", { 1, 2, 3 } },
				["more tanks than ships"] = { { TANK, TANK, TANK, TANK, SHIP, SHIP }, "land", { 1, 2, 3, 4 } },
				["ships"] = { { TANK, SHIP, SHIP, SHIP }, "water", { 2, 3, 4 } },
				["hovercraft with tanks"] = { { TANK, TANK, HOVER, HOVER }, "land", { 1, 2, 3, 4 } },
				["hovercraft with ships"] = { { SHIP, SHIP, HOVER, HOVER, TANK }, "water", { 1, 2, 4 } },
				["aircraft"] = {
					{ PLANE, PLANE, PLANE, PLANE, PLANE, PLANE, PLANE, TANK },
					"air",
					{ 2, 3, 4, 5, 6, 7 },
				},
				["hovercraft where tanks and ships cannot go"] = {
					{ TANK, SHIP, TANK, HOVER, HOVER, HOVER, HOVER },
					"both",
					{ 4, 5, 6, 7 },
				},
			}) do
				units = {}
				for unitID = 1, #case[1] do
					add(unitID, case[1][unitID])
				end
				load(TEAM_SEES_ALL) -- without a scout
				known.target = { x = 7000, z = 4000, strength = 0, kind = case[2] == "both" and "both" or nil }
				turn(0)
				turn(FIRST_WAVE)
				assert.are.equal(case[2], wave().kind, name)
				assert.are.same(case[3], membersOf(wave()), name)
			end
		end)

		it("of ships from their own rally point, and back to it", function()
			for unitID = 1, 3 do
				add(unitID, SHIP, 4850)
			end
			load({
				groundHeight = function(x)
					return x >= 4500 and x <= 4800 and 50 or -50
				end,
			})
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE)
			assert.are.equal(4900, lastAsked().x)
			assert.are.equal(FIGHT, firstOrder().cmdID)
			turn(FIRST_WAVE + 1800) -- it did not come closer
			assert.is_nil(wave())
			assert.are.same({ 4900, 4900, 4900 }, goals())
		end)

		it("nowhere when too few units can get to a known enemy", function()
			addTanks(5)
			add(6, HOVER) -- it could, but is no wave by itself
			load()
			known.target = { x = 7000, z = 4000, strength = 0, kind = "both" }
			known.place = { x = 5000, z = 4000 }
			turn(0)
			for waited = 0, 2 * PATIENCE, PATIENCE do
				turn(FIRST_WAVE + waited)
				assert.is_nil(wave())
			end
			known.target = nil
			turn(FIRST_WAVE + 2 * PATIENCE + TURN)
			assert.are.same({ x = 5000, z = 4000 }, wave().target)
		end)

		it("of its only unit when that is large enough", function()
			local unitDefs = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
			unitDefs[20] =
				SimpleAISupport.unitDef("giant", { speed = 60, metalCost = 900, weapons = { { weaponDef = 1 } } })
			add(1, 20)
			load({ unitDefs = unitDefs })
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE)
			assert.are.equal(1, wave().count)
		end)

		it("small and against any enemy when its dials say so, and never without an army", function()
			addTanks(2)
			add(3, TURRET)
			load({ dials = { waveSeconds = 0, waveMetal = 250, marginMobile = 0, marginFixed = 0 } })
			known.target = { x = 7000, z = 4000, strength = 99999 }
			turn(0)
			turn(FIRST_WAVE - TURN)
			assert.is_nil(wave())
			turn(FIRST_WAVE)
			assert.are.equal(2, wave().count)
			lose(1)
			lose(2)
			turn(FIRST_WAVE + 2400)
			turn(FIRST_WAVE + 2 * PATIENCE)
			assert.is_nil(wave())
		end)
	end)

	describe("leads a wave", function()
		it("to the attack when 60% have arrived", function()
			for arrived, state in pairs({ [5] = "march", [6] = "attack" }) do
				units = {}
				launchTanks(10)
				for unitID = 4, 3 + arrived do
					units[unitID].x = 5301
				end
				turn(FIRST_WAVE + TURN)
				turn(FIRST_WAVE + 2 * TURN)
				assert.are.equal(state, wave().state)
			end
		end)

		it("straight to a close target, or when it cannot gather before a far one", function()
			for name, case in pairs({
				["close"] = { target = 6399 },
				["far"] = { target = 7000, goal = 5800 },
				["behind a lake"] = { target = 7000, lakeFrom = 5800, goal = 5200 },
				["behind a lake on the way"] = { target = 7000, lakeFrom = 5300, lakeTo = 5700, goal = 5200 },
				["behind a sea"] = { target = 7000, lakeFrom = 5200 },
				["behind enemies"] = { target = 7000, strength = 889, goal = 5200 },
				["behind enemies it can beat"] = { target = 7000, strength = 888, goal = 5800 },
			}) do
				units = {}
				addTanks(5)
				load({
					groundHeight = function(placeX)
						return placeX >= (case.lakeFrom or 9999) and placeX < (case.lakeTo or 7000) and -50 or 50
					end,
				})
				known.target = { x = case.target, z = 4000, strength = 0 }
				setThreatAt(6200, case.strength or 0)
				turn(0)
				turn(FIRST_WAVE)
				assert.are.equal(case.goal and "march" or "attack", wave().state, name)
				assert.are.equal(case.goal or case.target, goals()[2], name)
			end
		end)

		it("on when its target is seen to be gone, but not without a look", function()
			attackWithTanks(4)
			setThreatAt(7000, 0)
			turn(ATTACK + TURN)
			assert.are.same({}, goals())
			lookAt(wave().cell, ATTACK + 20)
			known.target = { x = 7600, z = 4000, strength = 0 }
			turn(ATTACK + 2 * TURN)
			assert.are.same({ [2] = 7600, [3] = 7600, [4] = 7600, [5] = 7600 }, goals())
			assert.are.equal(7000, lastAsked().x) -- looked for from there
			assert.is_near(0.63, lastAsked().odds, 0.001)
			assert.are.equal(ATTACK + 2 * TURN + 1800, leftOutUntil(7000))

			units = {}
			launchTanks(4)
			setThreatAt(7000, 0)
			lookAt(wave().cell, FIRST_WAVE + 10)
			known.target = { x = 7600, z = 4000, strength = 0 }
			turn(FIRST_WAVE + TURN)
			assert.are.same({ "attack", 7600 }, { wave().state, goals()[2] })
		end)

		it("on only when neither buildings nor units are left at its target", function()
			for _, name in ipairs({ "mobile", "mobileWorth", "fixed", "worth" }) do
				units = {}
				attackWithTanks(4)
				setThreatAt(7000, 0)
				SimpleAISupport.know(ai, wave().cell --[[@as integer]], { [name] = 50 })
				lookAt(wave().cell, ATTACK + 20)
				turn(ATTACK + 2 * TURN)
				assert.are.equal("attack", wave().state, name)
			end
		end)

		-- The wave is worth 800, so 1269 there is the most.
		it(
			"only to a target that is not much stronger than it, seen from close by, else to the next one or home",
			function()
				for name, case in pairs({
					["as strong as it may be"] = { strength = 1269, state = "attack", goal = 7000 },
					["too strong"] = { strength = 1270, goal = 4600 },
					["too strong, with another one"] = { strength = 1270, other = 6500, state = "attack", goal = 6500 },
					["too strong, with a place to look at"] = { strength = 1270, place = 6500, goal = 4600 },
					["too strong, for the last try"] = {
						strength = 9999,
						isLastTry = true,
						state = "attack",
						goal = 7000,
					},
				}) do
					units = {}
					addTanks(5)
					load()
					local start = FIRST_WAVE + (case.isLastTry and PATIENCE or 0)
					turn(0)
					known.target = { x = 7000, z = 4000, strength = 0 }
					turn(start)
					assert.are.equal("march", wave().state, name)
					setThreatAt(7000, case.strength)
					units[2].x, units[3].x, units[4].x = 5800, 5800, 5800
					known.target = case.other and { x = case.other, z = 4000, strength = 0 } or nil
					known.place = case.place and { x = case.place, z = 4000 } or nil
					turn(start + TURN)
					turn(start + 2 * TURN)
					assert.are.equal(case.state, wave() and wave().state, name)
					assert.are.equal(case.goal, goals()[2], name)
					assert.is_nil(leftOutUntil(7000))
				end
			end
		)

		it("on to a place close by when it knows no target, else home", function()
			for x, case in pairs({ [7900] = { "attack", FIGHT, 7900 }, [3900] = { nil, MOVE, 4600 } }) do
				units = {}
				attackWithTanks(4)
				setThreatAt(7000, 0)
				lookAt(wave().cell, ATTACK)
				known.target, known.place = nil, { x = x, z = 4000 }
				turn(ATTACK + TURN)
				assert.are.equal(case[1], wave() and wave().state)
				assert.are.equal(case[3], goals()[2])
				assert.are.equal(case[2], firstOrder().cmdID)
			end
		end)

		it("home after a minute in which nobody arrived or came closer, and leaves the target out", function()
			for name, case in pairs({
				["on the march"] = { start = FIRST_WAVE, frames = 1800 },
				["at the target"] = { start = ATTACK, frames = 1800 },
				["at the target, after a small step"] = { start = ATTACK, x = 5899, frames = 1800 },
				["at the target, after a larger one"] = { start = ATTACK, x = 5900, frames = 2100 },
				["at the target, after one arrived"] = { start = ATTACK, x = 6500, frames = 2115 }, -- for the others
				["at the target, after all arrived"] = { start = ATTACK, x = 6500, othersX = 6500, frames = 2100 },
			}) do
				units = {}
				if case.start == ATTACK then
					attackWithTanks(4)
				else
					launchTanks(4)
				end
				local group = wave()
				for _, unitID in ipairs(membersOf(group)) do
					units[unitID].x = unitID == 2 and case.x or case.othersX or units[unitID].x
				end
				turn(case.start + 300)
				turn(case.start + 300 + TURN)
				turn(case.start + case.frames - TURN)
				assert.are.equal(group, wave(), name)
				assert.is_nil(leftOutUntil(7000), name)
				known.target = { x = 7600, z = 4000, strength = 0 } -- may be out of reach too
				turn(case.start + case.frames)
				assert.is_nil(wave(), name)
				assert.are.equal(case.start + case.frames + 9000, leftOutUntil(7000), name)
			end
		end)

		it("and counts each unit at each goal once", function()
			addTanks(6)
			load()
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE)
			units[2].x, units[3].x = 5800, 5800
			for frame = TURN, 6 * TURN, TURN do
				turn(FIRST_WAVE + frame)
			end
			assert.are.same({ "march", 400 }, { wave().state, wave().arrived })
			units[4].x, units[5].x = 5800, 5800
			turn(FIRST_WAVE + 7 * TURN)
			turn(FIRST_WAVE + 8 * TURN)
			assert.are.same({ "attack", 0 }, { wave().state, wave().arrived })
		end)

		it("home when too little is left of it against a stronger enemy", function()
			for name, case in pairs({
				["with 7 of 20 left"] = { left = 7, strength = 99999, state = "attack" },
				["with 6 of 20 left"] = { left = 6, strength = 1201 },
				["against a weaker enemy"] = { left = 6, strength = 1200, state = "attack" },
				["with the easy level"] = { left = 1, strength = 99999, state = "attack", ai = "SimpleAIEasy" },
				["on the way"] = { left = 6, strength = 1201, x = 6500 },
				["against a stronger one where it is"] = { left = 6, strength = 1201, at = 5600 },
				["against a weaker one there"] = { left = 6, strength = 1200, at = 5600, state = "attack" },
			}) do
				units = {}
				addTanks(25)
				load({ teams = { [0] = case.ai or "SimpleAI", [ENEMY] = "" } })
				known.target = { x = case.x or 6300, z = 4000, strength = 0 }
				turn(0)
				turn(TURN)
				for unitID = 1, 25 do
					units[unitID].x = case.at or 4200
				end
				turn(17500)
				assert.are.equal(20, wave().count)
				for unitID = 6, 25 - case.left do
					lose(unitID)
				end
				setThreatAt(case.at or case.x or 6300, case.strength)
				turn(17500 + TURN)
				assert.are.equal(case.state, wave() and wave().state, name)
			end
		end)

		it("with the aircraft from home, which follow for the attack alone", function()
			addTanks(6)
			add(7, PLANE)
			local unitDefs = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
			unitDefs[20] = SimpleAISupport.unitDef("radar plane", { speed = 200, canFly = true })
			add(8, 20)
			for unitID = 9, 12 do
				add(unitID, PLANE)
			end
			load({ unitDefs = unitDefs, seesAll = TEAM_SEES_ALL.seesAll }) -- without a scout
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE)
			assert.is_true(ai.groupOf[7] == army(0).home)
			for unitID = 2, 6 do
				units[unitID].x = 5800
			end
			turn(ATTACK)
			turn(ATTACK + TURN)
			assert.are.same({ 1, 8 }, membersOf(army(0).home))
			assert.are.equal(7000, goals()[7])
		end)

		it("of aircraft without those that stay at home", function()
			for unitID = 1, 7 do
				add(unitID, PLANE)
			end
			load()
			known.target = { x = 7000, z = 4000, strength = 0 }
			turn(0)
			turn(FIRST_WAVE)
			for unitID = 2, 7 do
				units[unitID].x = 5800
			end
			turn(ATTACK)
			turn(ATTACK + TURN)
			assert.are.equal("attack", wave().state)
			assert.are.same({ 1 }, membersOf(army(0).home))
		end)

		it("until its last unit is gone, and counts each one once", function()
			launchTanks(4)
			local lost = wave()
			lose(2)
			ai.ForgetUnit(2)
			assert.are.equal(600, lost.threat)
			game.gadget:MetaUnitRemoved(3, TANK, 0) -- given away
			units[3].team = ENEMY
			lose(4)
			lose(5)
			assert.are.same({ 0, 0 }, { lost.count, lost.threat })
			setThreatAt(7000, 0) -- or it would end as a beaten one
			turn(FIRST_WAVE + TURN)
			assert.is_nil(wave())
		end)

		it("without a unit in its death animation, which it has left already", function()
			launchTanks(3)
			game.gadget:MetaUnitRemoved(3, TANK, 0)
			units[3].dead = true
			turn(FIRST_WAVE + TURN)
			assert.are.equal(2, wave().count)
			assert.is_nil(ai.groupOf[3])
		end)
	end)

	describe("answers an alarm", function()
		it("for armed enemies close to home, as long as they are seen and a while after", function()
			for x, isClose in pairs({ [5499] = true, [2501] = true, [5501] = false, [2499] = false }) do
				units = {}
				add(1, TANK)
				load({ dials = { react = 0 } })
				turn(0)
				see(x, 100, 14)
				turn(TURN)
				assert.are.same({ isClose and x or nil }, goals())
				turn(600)
				assert.are.same({}, goals())
				assert.is_nil(ai.teams[0].pastAlarm)
				turn(615)
				assert.are.same({ isClose and 4600 or nil }, goals())
				assert.are.equal(isClose and x or nil, (ai.teams[0].pastAlarm or {}).x) -- for the builders
			end
		end)

		it("only to what the last scan saw", function()
			add(1, TANK)
			load()
			turn(0)
			see(5000, 0, 14)
			assert.is_nil(alarmOf(0))
			see(5000, 100, 14)
			army(0).alarm = nil
			ai.viewOf[0].scannedAt = 74
			ai.RaiseAlarms(ai.viewOf[0])
			assert.is_nil(alarmOf(0))
		end)

		it("after the time it needs to react, and follows the enemies", function()
			add(1, TANK)
			load()
			turn(0)
			see(5000, 100, 10)
			assert.are.equal(10 + 45, alarmOf(0).answerAt)
			turn(45)
			assert.are.same({}, goals())
			see(5000, 100, 59)
			turn(60)
			assert.are.same({ 5000 }, goals())
			SimpleAISupport.know(ai, ai.CellAt(5000, 4000), { mobile = 0 })
			see(5390, 100, 74)
			turn(75)
			assert.are.same({}, goals())
			SimpleAISupport.know(ai, ai.CellAt(5390, 4000), { mobile = 0 })
			see(4590, 100, 89)
			turn(90)
			assert.are.same({ 4590 }, goals())
		end)

		it("where the strongest of several enemies are", function()
			for name, case in pairs({ ["first"] = { 100, 50, 3000 }, ["last"] = { 50, 100, 5000 } }) do
				units = {}
				add(1, TANK)
				load()
				turn(0)
				see(3000, case[1], 14)
				see(5000, case[2], 14)
				assert.are.equal(case[3], alarmOf(0).x, name)
				assert.are.equal(150, alarmOf(0).strength, name)
			end
		end)

		it("without holding back a wave for enemies that a fifth of those at home can beat", function()
			for strength, count in pairs({ [200] = 4, [201] = 0 }) do
				units = {}
				addTanks(5)
				load()
				known.target = { x = 7000, z = 4000, strength = 0 }
				turn(0)
				see(5000, strength, FIRST_WAVE - 1)
				turn(FIRST_WAVE)
				assert.are.equal(count, wave() and wave().count or 0)
			end
		end)

		it("with the wave too when the enemies are stronger than those at home and a fifth of the wave", function()
			for strength, case in pairs({
				[200] = { "march", nil, 4 },
				[201] = { nil, 5000, 4 },
				[120] = { "march", nil, 3 }, -- with nobody at home
				[121] = { nil, 5000, 3 },
			}) do
				units = {}
				launchTanks(case[3])
				see(5000, strength, FIRST_WAVE + 14)
				turn(FIRST_WAVE + TURN)
				assert.are.equal("march", wave().state)
				turn(FIRST_WAVE + 60)
				assert.are.equal(case[1], wave() and wave().state)
				assert.are.equal(case[2], goals()[2])
				if case[2] then
					assert.are.equal(FIGHT, firstOrder().cmdID)
				end
			end
		end)

		-- A tank is worth 200. The turret for construction is at 3700, the enemies at 5000.
		it("with the dial `alarmOdds` only as a match for it, and else waits at the repair place", function()
			for name, case in pairs({
				["a match"] = { strength = 285, goes = true },
				["too much"] = { strength = 286 },
				["without the dial"] = { strength = 2000, odds = 0, goes = true },
				["with those of an ally"] = { strength = 571, ally = 1, goes = true },
				["too much for both"] = { strength = 572, ally = 1 },
				["with an ally that has another alarm"] = { strength = 571, ally = 1, other = 3000 },
				["with an ally that has none"] = { strength = 571, ally = 1, other = false },
				["with units of a human there"] = { strength = 571, human = 5500, goes = true },
				["with units of a human elsewhere"] = { strength = 571, human = 6100 },
				["with a wave there"] = { strength = 571, wave = 6000, goes = true },
				["with a wave elsewhere"] = { strength = 571, wave = 8000 },
				["without a turret for construction"] = { strength = 286, rally = true },
				["with a wave that was called back and is near"] = { strength = 571, recalled = 7000, goes = true },
				["with one that is still far out"] = { strength = 571, recalled = 7001 },
				["with those of an ally at its base"] = { strength = 571, ally = 1, allyX = 2000, goes = true },
				["with those of an ally that are out"] = { strength = 571, ally = 1, allyX = 1999 },
			}) do
				units = {}
				add(1, TANK)
				add(2, case.ally and TANK or MEDIC, case.allyX or 4200, 2)
				if case.recalled then
					add(3, TANK, case.recalled)
				end
				load({
					teams = { [0] = "SimpleAI", [ENEMY] = "", [2] = "SimpleAI" },
					allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
					dials = { react = 0, alarmOdds = case.odds or 0.7 },
				})
				ai.RepairPlace = function()
					return 3700, 4000, not case.rally and 99 or nil
				end
				game.run(0, 2 * TURN - 1)
				see(5000, case.strength, 29)
				if case.other ~= nil then
					local alarm = case.other and table.merge(alarmOf(2), { x = case.other }) or nil ---@type any
					army(2).alarm = alarm
				end
				if case.human then
					ai.viewOf[0].humanCover[ai.CellAt(case.human, 4000)] = 200
				end
				if case.wave then
					table.insert(army(2).waves, { kind = "land", threat = 200, place = { x = case.wave, z = 4000 } })
				end
				game.orders = {}
				game.run(30, 30 + TURN - 1)
				assert.are.equal(case.goes and 5000 or (case.rally and 4600 or 3700), goals()[1], name)
				assert.are.equal(case.goes and FIGHT or MOVE, firstOrder().cmdID, name)
			end
		end)

		it("with that dial after a count of each team's units there, once in each of its turns", function()
			add(1, TANK)
			add(2, TANK, 4200, 2)
			load({
				teams = { [0] = "SimpleAI", [ENEMY] = "", [2] = "SimpleAI" },
				allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
				dials = { react = 0, alarmOdds = 0.7 },
			})
			game.run(0, 2 * TURN - 1)
			see(5000, 571, 29)
			local counted, GetTeamUnits = 0, game.env.Spring.GetTeamUnits
			game.env.Spring.GetTeamUnits = function(teamID)
				counted = counted + 1
				return GetTeamUnits(teamID)
			end
			for i, expected in ipairs({ 2, 3, 4 }) do
				game.run(30 + (i - 1) * TURN, 29 + i * TURN)
				assert.are.equal(expected, counted)
			end
			ai.queriesLeft = 100
			ai.PlanHome(0, army(0), alarmOf(0))
			assert.is_near(100 - 1.1, ai.queriesLeft, 1e-3)
		end)

		it("with that dial until much less is left of them, and goes back to the rally point after it", function()
			add(1, TANK)
			load({ dials = { react = 0, alarmOdds = 1 } })
			ai.RepairPlace = function()
				return 3700, 4000, 99
			end
			turn(0)
			see(5000, 200, 14)
			turn(TURN)
			assert.are.same({ 5000 }, goals())
			see(5000, 285, 29)
			turn(30)
			assert.are.same({}, goals())
			see(5000, 286, 44)
			turn(45)
			assert.are.same({ 3700 }, goals())
			see(5000, 201, 59) -- once it is back the whole share counts
			turn(60)
			assert.are.same({}, goals())
			turn(60 + 600)
			assert.are.same({ 4600 }, goals())
			assert.is_nil(alarmOf(0))
		end)

		it("for a building that an enemy destroyed", function()
			for name, case in pairs({
				["a turret"] = { strength = 100 },
				["a turret where enemies are known"] = { threat = 200, strength = 200 },
				["a turret far away where the enemies are stronger than those at home"] = { threat = 201 },
				["a turret at home where they are stronger"] = { x = 2000, threat = 300, strength = 300 },
				["a turret just outside"] = { x = 2001, threat = 201 },
				["a turret too far away"] = { x = 6501 }, -- from home at 500
				["a turret far away while home is attacked"] = { alarmX = 2000 },
				["a turret far away while an ally is attacked"] = { alarmX = 2001, strength = 100 },
				["a turret at home while it is attacked"] = { x = 2000, alarmX = 1000, strength = 100 },
				["a tank"] = { defID = TANK },
				["an unfinished turret"] = { isBeingBuilt = true },
				["a turret that nobody shot"] = { attackerTeam = false },
				["a turret that an ally shot"] = { attackerTeam = 2 },
			}) do
				units = {}
				add(1, TANK)
				add(2, case.defID or TURRET, case.x or 6500)
				units[2].isBeingBuilt = case.isBeingBuilt
				load({
					teams = { [0] = "SimpleAI", [ENEMY] = "", [2] = "" },
					allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
				})
				ai.commanderHome[0] = { x = 500, z = 4000 }
				turn(0)
				setThreatAt(case.x or 6500, case.threat or 0)
				local before = case.alarmX and { x = case.alarmX, z = 4000, strength = 7, answerAt = 65, last = 14 }
				army(0).alarm = before
				game.frame = 20
				local attackerTeam = case.attackerTeam
				if attackerTeam == nil then
					attackerTeam = ENEMY
				end
				game.gadget:UnitDestroyed(2, units[2].defID, 0, nil, nil, attackerTeam or nil)
				local alarm = { x = case.x or 6500, z = 4000, strength = case.strength, answerAt = 65, last = 20 }
				alarm.isFar = alarm.x > 2000 or nil
				assert.are.same(case.strength and alarm or before, alarmOf(0), name)
			end
		end)

		-- Tank 1 is at home, at 4000, and the other ones are out.
		it("for a building far from home only with those at home, and only when they can win there", function()
			for name, case in pairs({
				["strong enough"] = { x = 1500, known = 200, goal = 1500 },
				["too weak"] = { x = 1500, known = 201 },
				["too weak, but close to home"] = { x = 2600, known = 201, goal = 2600, isCalled = true },
				["with nobody at home"] = { x = 1500, known = 0, left = 1, goal = 1500 },
				["with nobody at home, but close to it"] = {
					x = 2600,
					known = 0,
					left = 1,
					goal = 2600,
					isCalled = true,
				},
			}) do
				units = {}
				launchTanks(4)
				for unitID = 1, case.left and 4 or 0 do -- only one that is out stays alive
					lose(unitID)
				end
				add(9, TURRET, case.x)
				setThreatAt(case.x, case.known)
				game.frame = FIRST_WAVE + 14
				game.gadget:UnitDestroyed(9, TURRET, 0, nil, nil, ENEMY)
				units[9] = nil
				turn(FIRST_WAVE + 60)
				turn(FIRST_WAVE + 75)
				assert.are.equal(case.isCalled and "none" or "march", wave() and wave().state or "none", name)
				assert.are.equal(case.goal and "alarm" or "gather", army(0).home.state, name)
				assert.are.equal(case.goal or 4600, army(0).home.goal.x, name)
			end
		end)

		it("after a time that differs by up to 30%", function()
			for roll, answerAt in pairs({ [70] = 1031.5, [130] = 1058.5 }) do
				units = {}
				add(1, TANK)
				load({
					random = function(low, high)
						return low == 70 and high == 130 and roll or low
					end,
				})
				turn(0)
				see(5000, 100, 1000)
				assert.is_near(answerAt, alarmOf(0).answerAt, 0.01)
			end
		end)

		it("of its own side only", function()
			add(1, TANK)
			add(2, TANK, 4200, ENEMY)
			load({ teams = { [0] = "SimpleAI", [ENEMY] = "SimpleAI" } })
			game.run(0, 2 * TURN - 1)
			see(5000, 100, 29)
			assert.is_truthy(alarmOf(0))
			assert.is_nil(alarmOf(ENEMY))
		end)
	end)

	describe("has a scout", function()
		-- With two constructors, whose own work this world does not play.
		local function wantsScout()
			ai.teams[0].constructors = 2
			return ai.WantsScout(0, FACTORY)
		end

		it("that goes from place to place, while others of its type join the army", function()
			add(1, SCOUT)
			add(2, SCOUT)
			load()
			known.place = { x = 7000, z = 4000 }
			turn(0)
			assert.are.equal(1, #membersOf(army(0).scout))
			local scoutID = assert(membersOf(army(0).scout)[1])
			assert.are.equal(4600, goals()[3 - scoutID])
			turn(TURN)
			assert.are.same({ [scoutID] = 7000 }, goals())
			assert.are.equal(MOVE, firstOrder().cmdID)

			known.place = { x = 1000, z = 4000 }
			lookAt(ai.CellAt(7000, 4000), TURN - 1) -- before it was sent there
			turn(2 * TURN)
			assert.are.same({}, goals())
			lookAt(ai.CellAt(7000, 4000), 35)
			turn(3 * TURN)
			assert.are.same({ [scoutID] = 1000 }, goals())
			assert.is_nil(leftOutUntil(7000))
		end)

		it("that leaves out a place it cannot get to", function()
			add(1, SCOUT)
			load()
			known.place = { x = 7000, z = 4000 }
			turn(0)
			turn(TURN)
			known.place = { x = 1000, z = 4000 }
			turn(1800)
			assert.are.same({}, goals())
			turn(1815)
			assert.are.same({ 1000 }, goals())
			assert.are.equal(1815 + 9000, leftOutUntil(7000))

			turn(3000)
			units[1].x = 3000 -- closer
			turn(3015)
			turn(3030)
			known.place = { x = 7000, z = 4000 }
			turn(3030 + 1800 - TURN)
			assert.are.same({}, goals())
			turn(3030 + 1800)
			assert.are.same({ 7000 }, goals())
		end)

		-- It noted its way at 1200: 2800 at 120 per second.
		it("that goes on while it moves, for three times as long as its way should take", function()
			add(1, SCOUT)
			load()
			known.place = { x = 7000, z = 4000 }
			turn(0)
			turn(TURN)
			known.place = { x = 1000, z = 4000 }
			for i = 1, 2 do
				units[1].x = 4200 - 300 * i
				turn(1200 * i)
				turn(1200 * i + TURN)
				assert.are.same({}, goals())
			end
			turn(1200 + 2100 - TURN)
			assert.are.same({}, goals())
			turn(1200 + 2100)
			assert.are.same({ 1000 }, goals())
		end)

		it("that looks only at places where its type can go", function()
			for defID, kind in pairs({ [SCOUT] = "land", [SHIP] = "water", [PLANE] = "air" }) do
				units = {}
				add(1, defID)
				load()
				ai.isScout[SHIP], ai.isScout[PLANE] = true, true
				turn(0)
				turn(TURN)
				assert.are.equal(kind, known.placeKind)
				assert.is_true(known.isForScout)
			end
		end)

		it("again some time after the last one died", function()
			add(1, SCOUT)
			load()
			turn(0)
			ai.slotFrame = 99999
			assert.is_false(wantsScout())
			ai.slotFrame = 0
			lose(1)
			assert.is_nil(army(0).scout)
			add(4, SCOUT) -- one that the factory builds anyway
			turn(TURN)
			turn(10800 - TURN)
			assert.are.same({ 4 }, membersOf(army(0).home))
			assert.is_false(wantsScout())
			turn(10800)
			assert.is_true(wantsScout())
			add(5, SCOUT)
			turn(10800 + TURN)
			assert.are.same({ 5 }, membersOf(army(0).scout))
		end)

		it("from a factory, after two constructors and once in a while", function()
			for constructors, count in pairs({ [1] = 0, [2] = 1 }) do
				units = {}
				add(1, FACTORY)
				load()
				turn(0)
				ai.teams[0].constructors = constructors
				ai.BuildOptions[FACTORY].army = { TANK } -- without the scout, which can be an army unit too
				local function countOrders(frame)
					ai.slotFrame, game.orders = frame, {}
					for _ = 1, 3 do
						ai.SimpleFactoryProjectSelection(1, FACTORY, 0)
					end
					local found = 0
					for _, order in ipairs(game.orders) do
						found = found + (order.cmdID == -SCOUT and 1 or 0)
					end
					return found
				end
				units[1].queue = 2
				assert.are.equal(0, countOrders(TURN))
				assert.are.same({}, game.orders)
				units[1].queue = 0
				ai.slotFrame, game.orders = TURN, {}
				ai.SimpleFactoryProjectSelection(1, FACTORY, 0)
				assert.are.equal(count == 1, #game.orders == 1) -- a scout and nothing else
				ai.armies[0].scoutOrderFrom = 0
				assert.are.equal(count, countOrders(TURN))
				assert.are.equal(0, countOrders(TURN + 1799))
				assert.are.equal(count, countOrders(TURN + 1800))
				ai.scoutOf[FACTORY] = nil -- a factory without a fast unit
				ai.slotFrame = 99999
				assert.is_false(ai.WantsScout(0, FACTORY))
			end
		end)

		it("only with a level that has one, and not when it sees everything or stays at home", function()
			for name, case in pairs({
				["SimpleAI"] = { true },
				["SimpleAIHard"] = { true },
				["SimpleAIEasy"] = { false },
				["SimpleDefenderAI"] = { false },
				["SimpleConstructorAI"] = { false },
				["SimpleAI that sees all"] = { false, seesAll = true },
			}) do
				units = {}
				add(1, SCOUT)
				load({
					teams = { [0] = name:match("%a+"), [ENEMY] = "" },
					modOptions = { simpleai_fullsight = case.seesAll },
				})
				assert.is_false(wantsScout())
				turn(0)
				assert.are.equal(case[1], army(0).scout ~= nil, name)
				lose(1)
				ai.slotFrame = 99999
				assert.are.equal(case[1], wantsScout(), name)
			end
		end)
	end)

	-- As unit_resurrected.lua does it.
	it("leaves a resurrected unit alone while the game lets it wait for its healing", function()
		add(1, TANK)
		load()
		game.env.Spring.GiveOrderToUnit(1, 5, 0, 0)
		turn(0)
		assert.are.same({}, goals())
		assert.are.equal(0, army(0).home.count)
		game.env.Spring.GiveOrderToUnit(1, 5, 0, 0) -- the second one ends it
		turn(TURN)
		assert.are.same({ 4600 }, goals())
	end)

	it("covers the places near its waves, for its whole side", function()
		launchTanks(4) -- at 4200
		assert.are.equal(800, ai.CoverAt(0, 5200, 4000))
		assert.are.equal(0, ai.CoverAt(0, 5201, 4000))
		local other = { place = { x = 4200, z = 4900 }, threat = 50, kind = "both" } ---@type any
		army(0).waves[2] = other
		assert.are.equal(850, ai.CoverAt(0, 4200, 4000))
		assert.are.equal(50, ai.CoverAt(0, 4200, 5500))
		wave().kind = "air" -- it holds no ground
		assert.are.equal(50, ai.CoverAt(0, 4200, 4000))

		ai.SimpleAITeamIDs[2], ai.armies[ENEMY] = ENEMY, army(0)
		assert.are.equal(50, ai.CoverAt(0, 4200, 4000))
		assert.are.equal(50, ai.CoverAt(ENEMY, 4200, 4000))
		ai.allyTeamOf[ENEMY] = 0
		assert.are.equal(100, ai.CoverAt(0, 4200, 4000))
	end)

	describe("lends a guard", function()
		local BUILDER, GUARD = 50, 25

		-- With tanks 1 to 5 at home, 3 the nearest one to the builder, which has work in the west for the whole time.
		local function loadGuards(tanks, setup)
			units = {}
			addTanks(tanks or 5)
			units[3].x = 4100
			add(BUILDER, CONSTRUCTOR, 3000)
			units[BUILDER].commands = 1
			setup = setup or {}
			setup.dials = setup.dials or { escorts = 1 }
			load(setup)
			turn(0)
			game.orders = {}
		end

		it("to a constructor with a place far away, which gives it back at the end of its work", function()
			loadGuards()
			ai.AskEscort(BUILDER, 0, 2000, 4000)
			ai.AskEscort(BUILDER, 0, 1500, 4000)
			assert.are.same({}, game.orders)
			ai.AskEscort(BUILDER, 0, 1499, 4000)
			assert.are.same({ 3, GUARD, { BUILDER } }, { firstOrder().unitID, firstOrder().cmdID, firstOrder().params })
			assert.are.same({ [BUILDER] = 3 }, ai.guardOf)
			assert.are.same({ 1, 2, 4, 5 }, membersOf(army(0).home))
			turn(TURN)
			assert.are.same({}, game.orders)
			ai.DropEscort(BUILDER)
			ai.DropEscort(BUILDER)
			assert.are.same({}, ai.guardOf)
			turn(2 * TURN)
			assert.are.same({ [3] = 4600 }, goals())
			assert.are.same({ 1000, 0 }, { army(0).home.threat, army(0).guards.count })
		end)

		it("only as many as its level has, from enough units at home and in peace, and not to every builder", function()
			for name, case in pairs({
				["five at home"] = { guards = 1 },
				["four at home"] = { tanks = 4, guards = 0 },
				["none on its level"] = { escorts = 0, guards = 0 },
				["one for two builders"] = { tanks = 6, others = 1, guards = 1 },
				["two for two builders"] = { tanks = 6, others = 1, escorts = 2, guards = 2 },
				["one for a builder that asks twice"] = { tanks = 6, escorts = 2, asks = 2, guards = 1 },
				["a commander"] = { builder = SimpleAISupport.COMMANDER, guards = 0 },
				["a flying constructor"] = { canFly = true, guards = 0 },
				["an alarm"] = { alarmAt = 0, guards = 0 },
				["an alarm that it has not noticed yet"] = { alarmAt = 99, guards = 1 },
			}) do
				loadGuards(case.tanks, { dials = { escorts = case.escorts or 1 } })
				units[BUILDER].defID, ai.canFly[CONSTRUCTOR] = case.builder or CONSTRUCTOR, case.canFly
				if case.alarmAt then
					army(0).alarm = { x = 5000, z = 4000, strength = 100, answerAt = case.alarmAt, last = 0 }
				end
				for _ = 1, case.asks or 1 do
					ai.AskEscort(BUILDER, 0, 1000, 4000)
				end
				if case.others then
					add(51, CONSTRUCTOR, 3000)
					ai.AskEscort(51, 0, 1000, 4000)
				end
				assert.are.equal(case.guards, army(0).guards.count, name)
				assert.are.equal(case.guards, #game.orders, name)
			end
		end)

		it("that is armed and on the ground", function()
			local unitDefs = table.shallowCopy(SimpleAISupport.UNIT_DEFS)
			local AA_GUN = SimpleAISupport.WEAPONS.AA_GUN
			local antiAir = { speed = 60, weapons = AA_GUN, customParams = { unitgroup = "aa" } }
			unitDefs[20] = SimpleAISupport.unitDef("anti-air", antiAir)
			loadGuards(5, { unitDefs = unitDefs })
			add(6, PLANE, 3000)
			add(7, 20, 3000)
			turn(TURN)
			assert.are.equal(7, army(0).home.count)
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			assert.are.same({ [BUILDER] = 3 }, ai.guardOf)
		end)

		it("that can get to the place", function()
			loadGuards(5, {
				groundHeight = function(x)
					return x < 2000 and -50 or 50
				end,
			})
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			assert.are.same({}, ai.guardOf)
			add(8, HOVER)
			army(0).scoutFrom = math.huge
			turn(TURN)
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			assert.are.same({ [BUILDER] = 8 }, ai.guardOf)
		end)

		it("until an alarm, the end of the builder or its own", function()
			loadGuards()
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			see(5000, 100, TURN - 1)
			turn(TURN)
			assert.are.same({ [BUILDER] = 3 }, ai.guardOf) -- it has not reacted yet
			turn(60)
			assert.are.same({}, ai.guardOf)
			assert.are.equal(5000, goals()[3])

			loadGuards()
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			lose(BUILDER)
			assert.are.same({}, ai.guardOf)
			assert.are.equal(5, army(0).home.count)

			loadGuards(6)
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			lose(3)
			assert.are.same({ {}, 0, 0 }, { ai.guardOf, army(0).guards.count, army(0).guards.threat })
			ai.AskEscort(BUILDER, 0, 1000, 4000)
			assert.are.equal(1, army(0).guards.count)

			units[BUILDER].commands = 0 -- it is done
			turn(TURN)
			assert.are.equal(0, army(0).guards.count)
		end)
	end)

	describe("of a SimpleDefenderAI", function()
		-- Team 0 is the Defender, 2 and 3 are players on its side, who started at 2000 and 7000.
		local function loadDefender(teams)
			load({
				teams = teams or { [0] = "SimpleDefenderAI", [ENEMY] = "", [2] = "", [3] = "" },
				allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0, [3] = 0 },
				startPositions = { [2] = { x = 1000, z = 4000 }, [3] = { x = 7000, z = 4000 } },
			})
		end

		it("never launches a wave", function()
			addTanks(50)
			loadDefender()
			known.target, known.place = { x = 7000, z = 4000, strength = 0 }, { x = 7000, z = 4000 }
			for frame = 0, 40000, 1500 do
				turn(frame)
				assert.is_nil(wave())
				for _, goal in pairs(goals()) do
					assert.are.equal(4300, goal)
				end
			end
		end)

		it("answers the alarm of its nearest ally when it has none of its own, and goes back after it", function()
			add(1, TANK)
			loadDefender()
			local view = ai.viewOf[0]
			local function seeAt(x, frame)
				local facts = { mobile = 100, mobileX = x, mobileZ = 4000, mobileAt = frame }
				SimpleAISupport.know(ai, ai.CellAt(x, 4000), facts)
			end
			turn(0)
			seeAt(300, 14)
			see(8000, 100, 14)
			turn(60)
			assert.are.same({ 300 }, goals()) -- 3700 from home, the other 4000
			seeAt(300, 74)
			seeAt(5000, 74)
			view.scannedAt = 74
			ai.RaiseAlarms(view)
			turn(75)
			assert.are.same({ 5000 }, goals())
			turn(690)
			assert.are.same({ 4300 }, goals())
			seeAt(300, 700)
			see(7600, 100, 700) -- 3600 from home
			assert.are.equal(7600, alarmOf(0).x)
			army(0).alarm, view.scannedAt = nil, 710
			ai.armies[2] = table.merge(army(0), { base = { x = 1000, z = 1000 } }) -- a SimpleAI ally that moved its home
			seeAt(300, 710)
			ai.RaiseAlarms(view)
			assert.is_nil(alarmOf(0))
			ai.armies[2] = nil
			game.env.GG.teamStartPoints = { [2] = { 1801, 0, 4000 } } -- where the game put it, 1501 away
			ai.RaiseAlarms(view)
			assert.is_nil(alarmOf(0))
			game.env.GG.teamStartPoints[2][1] = 1800
			ai.RaiseAlarms(view)
			assert.are.equal(300, alarmOf(0).x)
			see(8150, 100, 720) -- further away than another SimpleAI would go
			assert.are.equal(8150, alarmOf(0).x)
		end)
	end)

	it("of a plain SimpleAI answers the enemies near the base of a close ally, but not the ally's losses", function()
		for x, answered in pairs({ [7999] = 7999, [8001] = false }) do
			units = {}
			add(1, TANK)
			load({
				teams = { [0] = "SimpleAI", [ENEMY] = "", [2] = "SimpleAI" },
				allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
			})
			add(2, TURRET, 7000, 2)
			ai.commanderHome[2] = { x = 7000, z = 4000 }
			game.run(0, 2 * TURN - 1)
			game.gadget:UnitDestroyed(2, TURRET, 2, nil, nil, ENEMY)
			assert.is_nil(alarmOf(0))
			assert.are.equal(7000, alarmOf(2).x)
			see(x, 100, 29)
			assert.are.equal(answered, alarmOf(0) and alarmOf(0).x or false)
			assert.are.equal(x, alarmOf(2).x)
		end
	end)

	it("of a new team joins at its visits after the first orders, and nothing stays after a release", function()
		for unitID = 1, 200 do
			add(unitID, TANK, 4200, 2)
		end
		add(201, SCOUT, 4200, 2)
		load({
			teams = { [0] = "SimpleAI", [ENEMY] = "", [2] = false },
			allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
			startPositions = { [2] = { x = 4000, z = 4000 } },
			spring = { GetFactoryCommands = function() end },
		})
		known.target = { x = 7000, z = 4000, strength = 0 }
		game.env.GG.SimpleAI.AdoptTeam(2)
		game.run(3000, 3029)
		assert.are.equal(3015, army(2).nextWaveAt)
		assert.are.equal(0, army(2).home.count)
		-- Its level is hard, which may attack at once, but 200 units take three turns for their first orders.
		game.run(3030, 3089)
		assert.is_nil(army(2).waves[1])
		assert.is_true(army(2).home.count > 0)
		game.run(3090, 3209)
		assert.is_truthy(army(2).waves[1])
		assert.is_truthy(army(2).scout)

		game.env.GG.SimpleAI.ReleaseTeam(2)
		assert.is_nil(ai.armies[2])
		assert.is_nil(ai.viewOf[2])
		for _, name in ipairs({ "groupOf", "orderOf", "orderedAt", "arrivedAt" }) do
			assert.are.same({}, ai[name], name)
		end
		game.orders = {}
		game.run(3210, 3299)
		assert.are.same({}, game.orders)
	end)

	-- With the real scan and choice of targets, played through the gadget alone.
	it("sees an enemy near home, fights it, and then attacks a building it knows", function()
		for name, seesAll in pairs({ honest = false, ["sees all"] = true }) do
			units = {}
			addTanks(3)
			local seenBy = { [0] = not seesAll and "los" or nil } ---@type any
			units[8] = { defID = TANK, team = ENEMY, x = 5000, z = 4000, seenBy = seenBy }
			units[9] = { defID = FACTORY, team = ENEMY, x = 7000, z = 4000, seenBy = seenBy }
			load({ seesAll = { [0] = seesAll }, afterFile = {}, startBoxes = { [ENEMY] = { x = 8000, z = 4000 } } })
			game.run(0, 200)
			assert.are.equal(1800, ai.viewOf[0].worth[ai.CellAt(7000, 4000)], name)
			assert.are.same({ x = 5000, strength = 200 }, { x = alarmOf(0).x, strength = alarmOf(0).strength })
			assert.are.same({ "alarm", 5000 }, { army(0).home.state, game.orders[#game.orders].params[1] }, name)
			units[8] = nil
			game.run(201, 1000)
			assert.is_nil(alarmOf(0))
			game.run(1001, FIRST_WAVE + TURN)
			assert.are.same({ "march", 3 }, { wave().state, wave().count }, name)
			assert.are.same({ x = 7000, z = 4000 }, wave().target, name)
		end
	end)

	describe("of an honest team and one that sees all", function()
		local HONEST, SEES_ALL = false, true

		-- Unit 8 is the enemy, near the building 2.
		local function loadEnemy(defID, sight, seesAll, spring)
			units = {}
			add(1, TANK, 4000)
			add(2, TURRET, 4100)
			units[8] = { defID = defID, team = ENEMY, x = 4300, z = 4000, seenBy = { [0] = sight } }
			load({ seesAll = { [0] = seesAll }, spring = spring })
			ai.slotTeamID = 0
		end

		it("fires a manual weapon at what it knows the place of, but not at aircraft", function()
			for name, case in pairs({
				["a tank in sight"] = { TANK, "los", HONEST, 4300 },
				["an aircraft in sight"] = { PLANE, "los", HONEST },
				["an aircraft on radar"] = { PLANE, "radar", HONEST },
				["an unknown aircraft on radar"] = { PLANE, "dot", HONEST, 4300 },
				["an unknown aircraft on radar, but it sees all"] = { PLANE, "dot", SEES_ALL },
				["a tank that has just left"] = { TANK, nil, HONEST },
				["an unseen tank, but it sees all"] = { TANK, nil, SEES_ALL, 4300 },
			}) do
				loadEnemy(case[1], case[2], case[3], {
					GetUnitNearestEnemy = function()
						return 8
					end,
				})
				assert.are.equal(case[4] ~= nil, ai.FireManualWeapon(1, { 500, 1, false, false, 0 }), name)
				assert.are.same({ case[4] }, goals(), name)
			end
		end)

		it("sends no missile to its own base, whoever else stands there", function()
			loadEnemy(TANK, "dot", HONEST, {
				GetUnitStockpile = function()
					return 1
				end,
			})
			units[9] = { defID = TURRET, team = ENEMY, x = 4300, z = 4000 } -- unseen
			assert.is_false(ai.FireManualWeapon(1, { 500, 1, false, true, 200 }))
			assert.is_true(ai.FireManualWeapon(1, { 500, 1, false, true, 199 }))
			assert.are.same({ { 4300, 50, 4000, 0 } }, { firstOrder().params })
		end)

		it("wants turrets only for aircraft that it sees", function()
			for name, case in pairs({
				["in sight"] = { "los", HONEST, 2, 1 },
				["known, on radar"] = { "radar", HONEST, 0, 1 },
				["a dot"] = { "dot", HONEST, 0, 0 },
				["unseen"] = { nil, HONEST, 0, 0 },
				["unseen, but it sees all"] = { nil, SEES_ALL, 0, 1 },
			}) do
				loadEnemy(PLANE, case[1], case[2])
				ai.NoticeAircraft(0, 8)
				assert.are.equal(case[3], ai.antiAirWanted[0], name)
				ai.antiAirWanted[0] = 0
				game.gadget:UnitDestroyed(1, TANK, 0, 8, PLANE, ENEMY)
				assert.are.equal(case[4], ai.antiAirWanted[0], name)
			end
		end)
	end)

	it("rolls the size of its waves once, within 20%", function()
		for value, factor in pairs({ [80] = 0.8, [120] = 1.2 }) do
			local rolls = 0
			units = {}
			add(1, TANK)
			load({
				random = function(low, high)
					local isRoll = low == 80 and high == 120
					rolls = rolls + (isRoll and 1 or 0)
					return isRoll and value or low
				end,
			})
			turn(0)
			turn(TURN)
			assert.are.equal(1, rolls)
			assert.is_near(factor, army(0).waveFactor, 0.0001)
		end
	end)
end)

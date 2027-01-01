-- luarules/simpleai/cooperation.lua: how the teams of a side get to tech level 2 together

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local FACTORY, SECOND_FACTORY, CONSTRUCTOR =
	SimpleAISupport.FACTORY, SimpleAISupport.SECOND_FACTORY, SimpleAISupport.CONSTRUCTOR
local LAB, ADVANCED_CONSTRUCTOR = SimpleAISupport.ADVANCED_FACTORY, SimpleAISupport.ADVANCED_CONSTRUCTOR
local MEX, ADVANCED_MEX, SOLAR = SimpleAISupport.MEX, SimpleAISupport.ADVANCED_MEX, SimpleAISupport.SOLAR
local TANK, NANO_TURRET = SimpleAISupport.TANK, SimpleAISupport.NANO_TURRET
local MOVE, REPAIR = 10, 40
local ENEMY, Z = 1, 4096 -- all bases are on a line through the middle of the map
local LOOK, MOST, BEGUN, PAUSE, BROKEN = 300, 10800, 3600, 9000, 1800

-- A second kind of factories, for ships: a plain one, its constructor and an advanced one with a constructor of its own.
local SHIPYARD, SHIP_BUILDER, SHIP_LAB, ADVANCED_SHIP_BUILDER = 61, 62, 63, 64
local SHIP_DEFS = table.shallowCopy(SimpleAISupport.ADVANCED_DEFS)
local ADVANCED, FLOATS = { techlevel = "2" }, { minWaterDepth = 10, maxWaterDepth = 10e6, metalCost = 600 }
SHIP_DEFS[SHIPYARD] = SimpleAISupport.unitDef(
	"shipyard",
	table.merge(FLOATS, { isBuilding = true, isFactory = true, buildOptions = { SHIP_BUILDER, TANK } })
)
SHIP_DEFS[SHIP_LAB] = SimpleAISupport.unitDef(
	"ship_lab",
	table.merge(SHIP_DEFS[SHIPYARD], {
		metalCost = 2000,
		customParams = ADVANCED,
		buildOptions = { ADVANCED_SHIP_BUILDER, SimpleAISupport.ADVANCED_TANK },
	})
)
for unitDefID, options in pairs({
	[SHIP_BUILDER] = { SHIPYARD, SHIP_LAB, FACTORY, LAB, MEX },
	[ADVANCED_SHIP_BUILDER] = { SHIPYARD, SHIP_LAB, ADVANCED_MEX },
}) do
	local fields = { speed = 60, isBuilder = true, buildOptions = options }
	fields.customParams = unitDefID == ADVANCED_SHIP_BUILDER and ADVANCED or {}
	SHIP_DEFS[unitDefID] = SimpleAISupport.unitDef("ship" .. unitDefID, table.merge(FLOATS, fields))
end

-- The same for aircraft.
local AIR_PLANT, AIR_BUILDER, AIR_LAB, ADVANCED_AIR_BUILDER = 66, 67, 68, 69
local AIR_DEFS = table.shallowCopy(SimpleAISupport.ADVANCED_DEFS)
for unitDefID, fields in pairs({
	[AIR_PLANT] = { metalCost = 600, buildOptions = { AIR_BUILDER, TANK } },
	[AIR_LAB] = {
		metalCost = 2000,
		customParams = ADVANCED,
		buildOptions = { ADVANCED_AIR_BUILDER, SimpleAISupport.ADVANCED_TANK },
	},
}) do
	local factory = table.merge({ isBuilding = true, isFactory = true }, fields)
	AIR_DEFS[unitDefID] = SimpleAISupport.unitDef("air" .. unitDefID, factory)
end
for unitDefID, options in pairs({
	[AIR_BUILDER] = { AIR_PLANT, AIR_LAB, MEX },
	[ADVANCED_AIR_BUILDER] = { AIR_LAB, ADVANCED_MEX },
}) do
	local fields = { speed = 200, canFly = true, isBuilder = true, buildOptions = options }
	fields.customParams = unitDefID == ADVANCED_AIR_BUILDER and ADVANCED or {}
	AIR_DEFS[unitDefID] = SimpleAISupport.unitDef("air" .. unitDefID, fields)
end

-- An experimental factory, which makes no constructor.
local GANTRY = 65
local GANTRY_DEFS = table.shallowCopy(SimpleAISupport.ADVANCED_DEFS)
GANTRY_DEFS[GANTRY] = SimpleAISupport.unitDef("gantry", {
	isBuilding = true,
	isFactory = true,
	metalCost = 7900,
	customParams = { techlevel = "3" },
	buildOptions = { SimpleAISupport.ADVANCED_TANK },
})

---@class SimpleAICooperationSide
---@field x number? of its base, 1000 by default; the enemy should have started at the same distance from the other edge
---@field z number? of it, Z by default
---@field income number? of metal per second, 30 by default
---@field constructors integer? 4 by default, all busy
---@field nanoTurrets integer? 1 by default
---@field factory integer? unitDefID
---@field extractors integer? near its base, 0 by default
---@field ai string|false|nil "SimpleAIHard" by default, "" for a human

describe("SimpleAI's way to T2", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	-- What the armies are worth, of the side and of each team, and what is known of the enemy: enough for every plan of a side.
	-- Nil = what the world has.
	local armies ---@type any { side: number, team: number, known: number, seenAt: number }?

	before_each(function()
		armies = { side = 1000, team = 0, known = 1000, seenAt = math.huge }
	end)

	---@return table<string, fun(ai: any)> for the field afterFile of a setup
	local function replaceArmies()
		return {
			["sight.lua"] = function(context)
				local KnownMobile = context.KnownMobile
				function context.KnownMobile(teamID)
					if armies then
						return armies.known, armies.seenAt
					end
					return KnownMobile(teamID)
				end
			end,
			["targets.lua"] = function(context)
				local ArmyStrength, SideStrength = context.ArmyStrength, context.SideStrength
				function context.ArmyStrength(teamID)
					return armies and armies.team or ArmyStrength(teamID)
				end
				function context.SideStrength(teamID)
					return armies and armies.side or SideStrength(teamID)
				end
			end,
		}
	end

	-- What a team has: the factory is unit 100 * teamID + 1, the construction turret + 2, constructors + 10, extractors + 50.
	---@param sides table<integer, SimpleAICooperationSide> teamID -> allies of team 0
	---@param setup table<string, any>? more fields for SimpleAISupport.load
	local function load(sides, setup)
		local units, teams, allyTeams, starts = {}, { [ENEMY] = "" }, { [ENEMY] = 1 }, {}
		for teamID, side in pairs(sides) do
			local x, z, first = side.x or 1000, side.z or Z, 100 * teamID
			teams[teamID] = side.ai == nil and "SimpleAIHard" or side.ai
			allyTeams[teamID], starts[teamID] = 0, { x = x, z = z }
			if teams[teamID] ~= "" then
				units[first + 1] = { defID = side.factory or FACTORY, team = teamID, x = x, z = z }
			end
			for i = 1, side.nanoTurrets or 1 do
				units[first + 1 + i] =
					{ defID = NANO_TURRET, team = teamID, x = x + 100 * i, z = z + 100, commands = 1 }
			end
			for i = 0, (side.constructors or 4) - 1 do
				local place = { x = x - 200, z = z + 30 * i }
				units[first + 10 + i] = { defID = CONSTRUCTOR, team = teamID, x = place.x, z = place.z, commands = 1 }
			end
			for i = 0, (side.extractors or 0) - 1 do
				units[first + 50 + i] = { defID = MEX, team = teamID, x = x + 300, z = z + 300 * i }
			end
		end
		game = SimpleAISupport.load(table.merge({
			teams = teams,
			allyTeams = allyTeams,
			startPositions = starts,
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
			units = units,
			metalSpots = {},
			dials = { scout = math.huge, firstWave = 1e9 },
			afterFile = replaceArmies(),
		}, setup or {}))
		ai = assert(game.ai)
		game.gadget:Initialize()
		for teamID, side in pairs(sides) do
			game.resources[teamID].metal.income = side.income or 30
		end
	end

	---Runs so many frames more, at least the turns that begin in them.
	local function run(frames)
		game.run(game.frame, game.frame + frames - 1)
		game.frame = game.frame + 1
	end

	-- As if the team had spent or saved the difference before, so that its income stays.
	local function setStock(teamID, resource, stock)
		local entry = game.resources[teamID][resource]
		entry.stock, entry.spent = stock, entry.spent + entry.stock - stock
	end

	-- Until the first look after the teams know their income.
	local function start()
		run(LOOK + 1)
	end

	local function plan()
		return ai.advancedPlans[0]
	end

	local function makers()
		return plan() and plan().makers
	end

	---@param x number? near its base by default
	local function alarm(teamID, x)
		local base = ai.BaseOf(teamID)
		ai.armies[teamID].alarm = { x = x or base.x, z = base.z, strength = 1, answerAt = 0, last = 1e9 }
	end

	---@return integer[] unitDefIDs ordered in the first factory of the team in its next turns
	local function products(teamID, frames)
		local ordered, before = {}, #game.orders
		run(frames or 60)
		for i = before + 1, #game.orders do
			local order = game.orders[i]
			if order.unitID == 100 * teamID + 1 and order.cmdID < 0 then
				ordered[#ordered + 1] = -order.cmdID
			end
		end
		return ordered
	end

	---The orders that a unit gets in the next frames, states left out.
	local function ordersOf(unitID, frames)
		local orders, before = {}, #game.orders
		run(frames)
		for i = before + 1, #game.orders do
			local order = game.orders[i]
			if order.unitID == unitID and not SimpleAISupport.isState(order.cmdID) then
				orders[#orders + 1] = order
			end
		end
		return orders
	end

	---@return integer[] cmdIDs
	local function cmdIDsOf(...)
		return table.map(ordersOf(...), function(order)
			return order.cmdID, nil
		end)
	end

	-- Of a team, beside its factory and finished unless told otherwise.
	---@param teamID integer
	---@param fields table<string, any>?
	local function addLab(teamID, fields)
		local lab = { defID = LAB, team = teamID, x = game.units[100 * teamID + 1].x, z = Z + 300, queue = 5 } ---@type any
		game.add(100 * teamID + 5, table.merge(lab, fields or {}) --[[@as SimpleAISpecWorldUnit]])
		return 100 * teamID + 5
	end

	describe("chooses the team that builds the factory:", function()
		for name, case in pairs({
			["the one furthest from the enemy"] = {
				{ [0] = { x = 2500, income = 60 }, [2] = { x = 1000 }, [3] = { x = 2000, income = 60 } },
				2,
			},
			["of those as far away the one behind most allies"] = {
				{ [0] = { x = 1900, income = 60 }, [2] = { x = 1100 }, [3] = { x = 1600, income = 60 } },
				2,
			},
			["of those as far away the one with the highest income"] = {
				{ [0] = {}, [2] = { income = 25 }, [3] = { income = 35 } },
				3,
			},
			["the first one of equals"] = { { [2] = {}, [3] = {}, [4] = {} }, 2 },
		}) do
			it(name .. ", in any order of the teams", function()
				for _, order in ipairs({ { 0, 1, 2, 3, 4 }, { 4, 3, 2, 1, 0 }, { 3, 0, 4, 1, 2 } }) do
					local teamOrder = {}
					for _, teamID in ipairs(order) do
						teamOrder[#teamOrder + 1] = (teamID == ENEMY or case[1][teamID]) and teamID or nil
					end
					load(case[1], { teamOrder = teamOrder })
					start()
					assert.are.same({ case[2] }, makers())
				end
			end)
		end

		-- Team 2 is the only one that is ready, and three teams together need 62.4 metal per second.
		for name, case in pairs({
			["with all of that"] = { isChosen = true },
			["without enough income, though the shares of the others would do"] = { income = 0.97 },
			["with three constructors"] = { constructors = 3 },
			["without a construction turret"] = { nanoTurrets = 0 },
			["with enemies at its base"] = { alarmX = 1500 },
			["with enemies near an ally"] = { alarmX = 2600, isChosen = true },
			["that found no place for one lately"] = { noAdvancedUntil = 9999 },
		}) do
			it("one factory, four constructors and a construction turret do, but not a team " .. name, function()
				local income, waiting = 21 * (case.income or 1), { constructors = 3, x = 3000 } -- not as safe
				local ready = { constructors = case.constructors, nanoTurrets = case.nanoTurrets, income = income }
				waiting.income = income
				load({ [0] = waiting, [2] = ready, [3] = waiting })
				run(LOOK)
				ai.teams[2].noAdvancedUntil = case.noAdvancedUntil or 0
				if case.alarmX then
					alarm(2, case.alarmX)
				end
				run(1)
				assert.are.same(case.isChosen and { 2 } or nil, makers())
			end)
		end

		it("the one in the middle of the line of those as far away", function()
			-- 6008, 5392 and 6008 from the nearest start
			load({ [0] = { z = 2500, income = 60 }, [2] = { x = 1400 }, [3] = { z = 5692, income = 60 } })
			start()
			assert.are.same({ 2 }, makers())
		end)

		-- Team 2 is the safest, by two steps.
		it("a team that is ready only when the safest one is not for 1800 frames", function()
			for name, case in pairs({
				["it gets ready"] = { frames = LOOK, constructors = 4, expected = 2 },
				["it does not"] = { frames = 1800, constructors = 3, expected = 0 },
			}) do
				load({ [0] = { x = 3000 }, [2] = { x = 1000, constructors = 3 } })
				start()
				run(1500 - LOOK)
				assert.is_nil(plan())
				ai.teams[2].constructors = case.constructors
				run(case.frames)
				assert.are.same({ case.expected }, makers(), name)
			end
		end)

		it("waits for the safest team again when the first plan is broken", function()
			load({ [0] = { x = 3000 }, [2] = { x = 1000, constructors = 3 } })
			run(1800 + LOOK + 1)
			assert.are.same({ 0 }, makers())
			local labID = addLab(0, { isBeingBuilt = true })
			run(45)
			game.remove(labID, ENEMY)
			run(BROKEN + LOOK)
			assert.is_nil(plan())
			run(1800)
			assert.are.same({ 0 }, makers())
		end)

		it("does not wait for a safer team that cannot build it now", function()
			for name, Change in pairs({
				["it has enemies at its base"] = function()
					alarm(2)
				end,
				["it found no place"] = function()
					ai.teams[2].noAdvancedUntil = 9999
				end,
			}) do
				load({ [0] = { x = 3000 }, [2] = { x = 1000, constructors = 3 } })
				run(LOOK)
				Change()
				run(1)
				assert.are.same({ 0 }, makers(), name)
			end
		end)

		it("one for four teams, and each of the others pays one of them", function()
			local sides = {}
			for _, teamID in ipairs({ 0, 2, 3, 4, 5, 6, 7 }) do
				sides[teamID] = { x = 1000 + 100 * teamID }
			end
			load(sides)
			start()
			assert.are.same({ 0 }, makers())
			sides[8] = { x = 3000 }
			load(sides)
			start()
			assert.are.same({ 0, 2 }, makers())
			assert.are.same({ [0] = 0, [2] = 2, [3] = 0, [4] = 2, [5] = 0, [6] = 2, [7] = 0, [8] = 2 }, plan().makerOf)
		end)

		it("none for a team without an ally of SimpleAI, for one level, or for teams that have it all", function()
			load({ [0] = {}, [2] = { ai = "" } })
			start()
			assert.is_nil(plan())
			load({ [0] = {}, [2] = { ai = "SimpleAIEasy" } })
			start()
			assert.is_nil(plan())
			load({ [0] = {}, [2] = {} })
			for teamID = 0, 2, 2 do
				game.add(900 + teamID, { defID = ADVANCED_CONSTRUCTOR, team = teamID, x = 900, z = 900, commands = 1 })
			end
			start()
			assert.is_nil(plan())
		end)

		it("none in a game without shared units or without that factory", function()
			load({ [0] = {}, [2] = {} }, { modOptions = { disable_unit_sharing = true } })
			start()
			assert.is_nil(plan())
			load({ [0] = {}, [2] = {} })
			game.blockedDefs[LAB] = true
			start()
			assert.is_nil(plan())
		end)

		it("one for land before one for aircraft, which a side without the other builds", function()
			local aircraft = { x = 500, income = 60, factory = AIR_PLANT }
			load({ [0] = aircraft, [2] = { x = 2000 } }, { unitDefs = AIR_DEFS })
			start()
			assert.are.same({ { 2 }, "land" }, { makers(), plan().kindOf[2] })
			load({ [0] = aircraft, [2] = { x = 2000, factory = AIR_PLANT } }, { unitDefs = AIR_DEFS })
			start()
			assert.are.same({ { 0 }, "air" }, { makers(), plan().kindOf[0] })
		end)

		-- Aircraft get to both metal spots, the other constructor to one.
		it("one on the ground before one for aircraft, which could use more metal spots, and the cheapest", function()
			local OTHER_LAB = 70
			local defs = table.shallowCopy(AIR_DEFS)
			defs[OTHER_LAB] = table.merge(defs[LAB], { metalCost = defs[LAB].metalCost - 1 })
			local options = { AIR_PLANT, AIR_LAB, LAB, OTHER_LAB }
			defs[AIR_BUILDER] = table.merge(defs[AIR_BUILDER], { buildOptions = options })
			local afterFile = replaceArmies()
			afterFile["failures.lua"] = function(context)
				function context.CanStandNear(unitDefID, x)
					return unitDefID == ADVANCED_AIR_BUILDER or x < 1500
				end
			end
			local spots = { { x = 1400, y = 50, z = Z }, { x = 1600, y = 50, z = Z } }
			load({ [0] = { factory = AIR_PLANT } }, { unitDefs = defs, metalSpots = spots, afterFile = afterFile })
			start()
			assert.are.same({ OTHER_LAB, "land" }, { ai.AdvancedFactoryFor(0) })
		end)

		it("no team at sea, which builds its own and pays nobody", function()
			local ships = { x = 500, income = 60, factory = SHIPYARD }
			local setup = { unitDefs = SHIP_DEFS, groundExtremes = { -100, 100 } }
			load({ [0] = ships, [2] = { x = 2000 }, [3] = { x = 3000 } }, setup)
			start()
			run(45) -- to the next turn of each team
			assert.are.same({ [2] = 2, [3] = 2 }, assert(plan()).makerOf)
			assert.are.same({ [0] = 0 }, assert(ai.soloPlans[0]).makerOf)
			assert.are.same({ 0, "water" }, { ai.AdvancedTeamOf(0) })
			assert.is_true(ai.SavesForAdvanced(0))
			-- Nor does it get a constructor, when neither has a plan.
			ai.advancedPlans[0], ai.soloPlans[0] = nil, nil
			addLab(2)
			assert.are.equal(3, (ai.NextReceiver(2)))
			addLab(3)
			assert.is_nil((ai.NextReceiver(2)))
			load({ [0] = ships, [2] = { x = 2000, factory = SHIPYARD } }, setup)
			start()
			run(30)
			assert.is_nil(plan())
			assert.are.same({ [0] = true, [2] = true }, { [0] = ai.SavesForAdvanced(0), [2] = ai.SavesForAdvanced(2) })
		end)

		it("the one that has it already before all others", function()
			load({ [0] = { income = 60 }, [2] = { x = 3000, income = 5, constructors = 0 }, [3] = { income = 60 } })
			run(LOOK) -- the others are ready, too
			addLab(2)
			run(1)
			assert.are.same({ 2 }, makers())
		end)

		it("not one with a factory that makes no T2 constructors", function()
			load({ [0] = {}, [2] = { constructors = 0 }, [3] = { x = 2000 } }, { unitDefs = GANTRY_DEFS })
			run(LOOK)
			addLab(2, { defID = GANTRY })
			run(1)
			assert.are.same({ 0 }, makers())
		end)
	end)

	-- The look is in frame 300.
	describe("begins no plan of a side", function()
		for name, case in pairs({
			["but with an army of 1000 as strong as the known enemy"] = { isPlanned = true },
			["with a smaller army, however weak the enemy is"] = { side = 999, known = 0 },
			["with an army weaker than the known enemy"] = { side = 5000, known = 5001 },
			["before anybody has seen the enemy"] = { known = 0, seenAt = -math.huge },
			["when that was more than 2 minutes ago"] = { seenAt = LOOK - 3601 },
			["but when it was 2 minutes ago"] = { seenAt = LOOK - 3600, isPlanned = true },
		}) do
			it(name, function()
				armies = table.merge({ side = 1000, team = 0, known = 1000, seenAt = math.huge }, case)
				load({ [0] = {}, [2] = {} })
				start()
				assert.are.equal(case.isPlanned or false, plan() ~= nil)
			end)
		end

		it("for what its armies are worth and its teams know of the units of the enemy", function()
			for name, case in pairs({
				["weaker enemy"] = { enemies = 2, isPlanned = true },
				["stronger enemy"] = { enemies = 20 },
				["enemy with many turrets"] = { enemies = 2, turrets = 40, isPlanned = true },
				["unseen enemy"] = { enemies = 2, isHidden = true },
			}) do
				armies = nil
				load({ [0] = {}, [2] = {} })
				for i = 1, 6 do
					game.add(300 + i, { defID = TANK, team = 0, x = 1000 + 50 * i, z = Z + 500 })
					game.add(320 + i, { defID = TANK, team = 2, x = 1000 + 50 * i, z = Z + 500 })
				end
				for i = 1, case.enemies + (case.turrets or 0) do
					local defID = i > case.enemies and SimpleAISupport.TURRET or TANK
					local sight = { [0] = not case.isHidden and "los" or nil } ---@type any
					game.units[400 + i] = { defID = defID, team = ENEMY, x = 7000, z = Z + 10 * i, seenBy = sight }
				end
				start()
				assert.are.equal(case.isPlanned or false, plan() ~= nil, name)
			end
		end)
	end)

	describe("lets a team far ahead save for the factory alone", function()
		local function loadAlone(leadT2, more)
			load({ [0] = more or {} }, { dials = { scout = math.huge, firstWave = 1e9, leadT2 = leadT2 } })
			run(LOOK + 15)
		end

		it("after one T1 factory, when its army is that many times the known enemy", function()
			for name, case in pairs({
				["twice as strong"] = { team = 2000, isPlanned = true },
				["less than that"] = { team = 1999 },
				["with a small army"] = { team = 999, known = 1 },
				["without having seen the enemy"] = { team = 2000, seenAt = -math.huge },
				["on a level that does not"] = { team = 9999, leadT2 = 0 },
				["with too few constructors"] = { team = 2000, more = { constructors = 3 } },
			}) do
				armies = { side = 0, team = case.team, known = case.known or 1000, seenAt = case.seenAt or math.huge }
				loadAlone(case.leadT2 or 2, case.more)
				assert.are.equal(case.isPlanned or false, ai.soloPlans[0] ~= nil, name)
				assert.are.equal(case.isPlanned or false, (ai.SavesForAdvanced(0)), name)
				assert.are.equal(case.isPlanned and "land" or nil, select(2, ai.AdvancedTeamOf(0)), name)
			end
		end)

		it("until its army is weaker than the known enemy, unless it has begun the factory", function()
			for _, isBegun in ipairs({ true, false }) do
				armies = { side = 0, team = 2000, known = 1000, seenAt = math.huge }
				loadAlone(2)
				if isBegun then
					addLab(0, { isBeingBuilt = true })
				end
				armies.known = 2000
				run(LOOK)
				assert.is_not_nil(ai.soloPlans[0])
				armies.known = 2001
				run(LOOK)
				assert.are.equal(isBegun, ai.soloPlans[0] ~= nil)
			end
		end)

		it("but not when it has one or a constructor of it", function()
			for _, defID in ipairs({ LAB, ADVANCED_CONSTRUCTOR }) do
				armies = { side = 0, team = 2000, known = 1000, seenAt = math.huge }
				load({ [0] = {} }, { dials = { scout = math.huge, firstWave = 1e9, leadT2 = 2 } })
				game.add(5, { defID = defID, team = 0, x = 1000, z = Z + 300, queue = 5, commands = 1 })
				run(LOOK + 15)
				assert.is_nil(ai.soloPlans[0])
			end
		end)

		-- As soon as it builds its own.
		it("which takes no part in a later plan of its side, and gets no constructor from it", function()
			for _, isAlone in ipairs({ true, false }) do
				load({ [0] = {}, [2] = {}, [3] = {} })
				if isAlone then
					local own = { makers = { 0 }, makerOf = { [0] = 0 }, kindOf = { [0] = "land" }, hadFactory = {} }
					own.saves, own.unfinished, own.given, own.since = { [0] = true }, {}, {}, 0
					ai.soloPlans[0] = own
				end
				start()
				local makerID = plan().makers[1]
				local expected = { [0] = not isAlone and makerID or nil, [2] = makerID, [3] = makerID }
				assert.are.same(expected, plan().makerOf)
				ai.advancedPlans[0] = nil
				addLab(2)
				addLab(3)
				assert.are.equal(not isAlone and 0 or nil, (ai.NextReceiver(2)))
			end
		end)

		it("but not while its side has a plan", function()
			armies = { side = 9000, team = 9000, known = 1000, seenAt = math.huge }
			load({ [0] = {}, [2] = {} }, { dials = { leadT2 = 2 } })
			run(3 * LOOK)
			assert.is_not_nil(plan())
			assert.are.same({}, ai.soloPlans)
		end)
	end)

	-- Team 0 builds it, and team 2 pays. A turn of both takes a second.
	describe("sends the metal of the others", function()
		local PAIR = { [0] = { x = 1000, income = 40 }, [2] = { x = 2000, income = 40 } }

		---@return number[] of each transfer of that resource in so many turns
		local function sent(turns, resource)
			local before, amounts = #game.transfers, {}
			run(30 * turns)
			for i = before + 1, #game.transfers do
				local transfer = game.transfers[i]
				if transfer.resource == (resource or "metal") then
					assert.are.same({ 2, 0 }, { transfer.from, transfer.to })
					amounts[#amounts + 1] = transfer.amount
				end
			end
			return amounts
		end

		local function loadPair(setup)
			load(PAIR, setup)
			start()
			assert.are.same({ 0 }, makers())
		end

		it("a quarter of their income in each turn", function()
			loadPair()
			local amounts = sent(3)
			assert.are.equal(3, #amounts)
			for _, amount in ipairs(amounts) do
				assert.is_near(10, amount, 0.01)
			end
			assert.is_true(ai.teams[0].receivedIncome > 1) -- told apart from what it makes itself
			ai.levelOf[2] = table.merge(ai.levelOf[2], { fund = 0 })
			assert.are.same({}, sent(3))
		end)

		for name, case in pairs({
			["none from a stock of 50"] = { giver = 50, sent = 0 },
			["what is above 50"] = { giver = 56, sent = 6 },
			["what the storage holds up to its share slider"] = { taker = 986, sent = 4 },
			["none for a full storage"] = { taker = 995, sent = 0 },
			["none with enemies at the base"] = { alarmX = 2500, sent = 0 },
			["all with enemies near an ally"] = { alarmX = 3600, sent = 10 },
			["none without a factory"] = { hasNoFactory = true, sent = 0 },
		}) do
			it("within limits: " .. name, function()
				loadPair()
				setStock(2, "metal", case.giver or 500)
				setStock(0, "metal", case.taker or 500)
				if case.alarmX then
					alarm(2, case.alarmX)
				end
				if case.hasNoFactory then
					game.remove(201)
				end
				assert.is_near(case.sent, sent(1)[1] or 0, 0.01)
			end)
		end

		it("more than a third of it while the factory is under construction", function()
			loadPair()
			local labID = addLab(0, { isBeingBuilt = true })
			run(30)
			assert.is_near(14, sent(1)[1] or 0, 0.01)
			game.finish(labID)
			run(30)
			assert.is_near(10, sent(1)[1] or 0, 0.01)
		end)

		it("later when it did not have it, and its factories wait with the army until then", function()
			loadPair()
			setStock(2, "metal", 50)
			assert.are.same({}, sent(5))
			assert.is_true(ai.MayOrderArmy(2)) -- it owes 50
			assert.are.same({}, sent(2))
			assert.is_false(ai.MayOrderArmy(2))
			ai.teams[2].constructors = 0 -- which do not wait
			assert.are.same({ CONSTRUCTOR }, { products(2)[1] })
			ai.teams[2].constructors = 99
			products(2)
			assert.are.same({}, products(2))
			alarm(2)
			assert.is_true(ai.MayOrderArmy(2))
			ai.armies[2].alarm = nil
			setStock(2, "metal", 500)
			assert.is_near(140, sent(1)[1] or 0, 0.01) -- of 14 turns
			assert.is_true(ai.MayOrderArmy(2))
			assert.is_near(10, sent(1)[1] or 0, 0.01)
		end)

		it("later without a pause of their army while the side is weaker than the known enemy", function()
			loadPair()
			setStock(2, "metal", 50)
			run(600)
			assert.is_false(ai.MayOrderArmy(2, FACTORY))
			assert.is_true(ai.MayOrderArmy(2, LAB)) -- a T2 army goes on
			assert(armies).known = 1001
			run(30)
			assert.is_true(ai.MayOrderArmy(2, FACTORY))
			setStock(2, "metal", 500)
			assert.is_true((sent(1)[1] or 0) > 200) -- it owed that all the same
		end)

		it("but never more than 300 later", function()
			loadPair()
			setStock(2, "metal", 0)
			assert.are.same({}, sent(60))
			setStock(2, "metal", 900)
			assert.is_near(310, sent(1)[1] or 0, 0.01)
		end)

		it("and owes nothing for which the other has no room, nor during an alarm or after the plan", function()
			for name, Change in pairs({
				["room"] = function()
					setStock(0, "metal", 999)
				end,
				["alarm"] = function()
					alarm(2)
				end,
				["plan"] = function()
					ai.advancedPlans[0] = nil
				end,
			}) do
				loadPair()
				setStock(2, "metal", 50)
				sent(10)
				assert.is_false(ai.MayOrderArmy(2))
				Change()
				run(60)
				ai.armies[2].alarm = nil
				assert.is_true(ai.MayOrderArmy(2), name)
			end
		end)

		for name, case in pairs({
			["20%"] = { options = { tax_resource_sharing_amount = 0.2 }, sent = 8, paid = 10 },
			["the 30% of easytax"] = { options = { easytax = true }, sent = 7, paid = 10 },
			["none above 30%"] = { options = { tax_resource_sharing_amount = 0.31 }, sent = 0, paid = 0 },
			["20%, for a storage with room for 4"] = {
				options = { tax_resource_sharing_amount = 0.2 },
				taker = 986,
				sent = 4,
				paid = 5,
			},
		}) do
			it("with the tax of the game: " .. name, function()
				loadPair({ modOptions = case.options })
				setStock(0, "metal", case.taker or 500)
				local stock = game.resources[2].metal.stock
				assert.is_near(case.sent, sent(1)[1] or 0, 0.01)
				assert.is_near(case.paid, stock - game.resources[2].metal.stock, 0.01)
			end)
		end

		it("and a fifth of their energy from a storage above 60% into one below 40%", function()
			for _, case in ipairs({ { 700, 300, 20 }, { 590, 300, 0 }, { 700, 410, 0 }, { 605, 300, 5 } }) do
				loadPair()
				game.resources[2].energy.income = 100
				run(3000) -- until the average of the income has followed
				setStock(2, "energy", case[1])
				setStock(0, "energy", case[2])
				assert.is_near(case[3], sent(1, "energy")[1] or 0, 0.1)
			end
		end)

		it("until all have a constructor, and nobody pays for 9000 frames then", function()
			loadPair()
			game.add(5, { defID = LAB, team = 0, x = 1000, z = 1400, queue = 5 })
			for teamID = 0, 2, 2 do
				game.add(900 + teamID, { defID = ADVANCED_CONSTRUCTOR, team = teamID, x = 900, z = 900, commands = 1 })
			end
			run(LOOK)
			assert.is_nil(plan())
			assert.are.same({}, sent(3))
			game.remove(902, ENEMY)
			run(PAUSE - 200)
			assert.is_nil(plan())
			run(LOOK + 200)
			assert.is_not_nil(plan())
		end)

		it("for 10800 frames at most", function()
			loadPair()
			local ends = plan().since + MOST
			run(ends - game.frame - 15)
			assert.is_not_nil(plan())
			run(30)
			assert.is_nil(plan())
			run(PAUSE - 60)
			assert.is_nil(plan())
			run(LOOK)
			assert.is_not_nil(plan())
		end)

		it("for 3600 frames more once the factory has begun", function()
			loadPair()
			run(MOST - 300)
			local labID = addLab(0, { isBeingBuilt = true })
			run(600)
			assert.are.same({ true, labID }, { ai.SavesForAdvanced(0) })
			setStock(0, "metal", 500)
			setStock(2, "metal", 900)
			run(30)
			assert.is_near(14, sent(1)[1] or 0, 0.01)
			run(plan().since + MOST + BEGUN - game.frame + 30)
			assert.is_nil(plan())
		end)

		it("but not what they owe when they are given back", function()
			load({ [0] = PAIR[0], [2] = table.merge(PAIR[2], { ai = false }), [3] = { x = 3000, income = 0 } }, {
				teamDials = { [2] = { fund = 0.25 } },
				spring = {
					GetFactoryCommands = function()
						return {}
					end,
				},
			})
			ai.AdoptTeam(2)
			start()
			setStock(2, "metal", 50)
			run(600)
			assert.is_false(ai.MayOrderArmy(2))
			ai.ReleaseTeam(2)
			ai.AdoptTeam(2)
			assert.is_true(ai.MayOrderArmy(2))
			setStock(2, "metal", 500)
			ai.advancedPlans[0].makerOf[2] = 0
			assert.is_true((sent(2)[1] or 0) <= 15) -- of one turn of three teams at most, and nothing from before
		end)
	end)

	-- Of three teams team 0 comes first, then team 2.
	describe("after a plan without a factory at its end", function()
		local function loadThree(third, second)
			load({ [0] = { x = 1000 }, [2] = second or { x = 2000 }, [3] = third or { x = 3000 } })
			start()
			assert.are.same({ 0 }, makers())
		end

		-- To the end of a plan, and through the pause after it.
		---@param frames integer
		---@param more integer? frames that the plan goes on
		local function assertPause(frames, more)
			run(assert(plan()).since + MOST + (more or 0) - game.frame + 30)
			assert.is_nil(plan())
			run(frames - 60)
			assert.is_nil(plan())
			run(LOOK)
			assert.is_not_nil(plan())
		end

		it("lets another team try it, after a pause that is twice as long each time", function()
			loadThree()
			assertPause(PAUSE)
			assert.are.same({ 2 }, makers())
			assertPause(2 * PAUSE)
			assert.are.same({ 0 }, makers())
			assertPause(4 * PAUSE)
			assert.are.same({ 2 }, makers())
		end)

		it("lets the only team that is ready wait for twice the pause", function()
			loadThree({ x = 3000, constructors = 3 }, { x = 2000, constructors = 3 })
			assertPause(2 * PAUSE)
			assert.are.same({ 0 }, makers())
		end)

		it("goes on with the same team and the first pause once there is a factory", function()
			loadThree()
			assertPause(PAUSE)
			local labID = addLab(2, { isBeingBuilt = true })
			assertPause(PAUSE, BEGUN)
			assert.are.same({ 2 }, makers())
			game.finish(labID)
			run(30)
			game.remove(labID, ENEMY)
			run(BROKEN + LOOK)
			assertPause(PAUSE)
		end)

		it("does not leave out a team whose unfinished factory was destroyed after the plan", function()
			loadThree()
			local labID = addLab(0, { isBeingBuilt = true })
			run(plan().since + MOST + BEGUN - game.frame + 30)
			assert.is_nil(plan())
			game.remove(labID, ENEMY)
			run(PAUSE + LOOK)
			assert.are.same({ 0 }, makers())
		end)
	end)

	describe("gives up a plan", function()
		---@param change fun()
		---@param frames integer until the next one
		local function assertEnds(change, frames)
			start()
			assert.are.same({ 0 }, makers())
			change()
			run(45)
			assert.is_nil(plan())
			assert.is_true(ai.MayOrderArmy(0))
			run(frames - 60)
			assert.is_nil(plan())
			run(75)
		end
		local THREE = { [0] = { x = 1000 }, [2] = { x = 2000 }, [3] = { x = 3000 } }

		it("whose team is dead, and chooses another one after 1800 frames", function()
			load(THREE)
			assertEnds(function()
				game.deadTeams[0] = true
			end, BROKEN)
			assert.are.same({ 2 }, makers())
		end)

		it("whose factory is lost, also one under construction", function()
			load(THREE)
			assertEnds(function()
				local labID = addLab(0, { isBeingBuilt = true })
				run(45)
				assert.is_not_nil(plan())
				game.remove(labID, ENEMY)
			end, BROKEN)
			assert.are.same({ 0 }, makers())
		end)

		it("whose team lost the factory from which its constructors come", function()
			load(THREE)
			assertEnds(function()
				game.remove(1, ENEMY)
			end, BROKEN)
			assert.are.same({ 2 }, makers())
		end)

		it("whose team is given back", function()
			load({ [0] = { ai = false }, [2] = { x = 2000 }, [3] = { x = 3000 } }, {
				teamDials = { [0] = { fund = 0.25 } }, -- which no adopted team has
				spring = {
					GetFactoryCommands = function()
						return {}
					end,
				},
			})
			ai.AdoptTeam(0)
			start()
			assert.are.same({ 0 }, makers())
			ai.ReleaseTeam(0)
			assert.is_nil(plan())
			run(BROKEN + LOOK)
			assert.are.same({ 2 }, makers())
			assert.is_nil(plan().makerOf[0])
		end)

		it("not for a team that only pays and is given back, which has no part in it any more", function()
			load({ [0] = {}, [2] = { ai = false, x = 2000 }, [3] = { x = 3000 } }, {
				teamDials = { [2] = { fund = 0.25 } },
				spring = {
					GetFactoryCommands = function()
						return {}
					end,
				},
			})
			ai.AdoptTeam(2)
			start()
			assert.are.same({ [0] = 0, [2] = 0, [3] = 0 }, plan().makerOf)
			ai.ReleaseTeam(2)
			assert.are.same({ [0] = 0, [3] = 0 }, plan().makerOf)
		end)

		it("for 9000 frames when the factory finds no place", function()
			load(THREE)
			assertEnds(function()
				ai.teams[0].noAdvancedUntil = game.frame + 3600
			end, PAUSE)
			assert.is_not_nil(plan())
		end)

		it("not for enemies near an ally", function()
			load(THREE)
			start()
			alarm(0, 2600)
			run(45)
			assert.is_not_nil(plan())
			assert.is_false(ai.MayOrderArmy(0))
		end)
	end)

	describe("lets the team that builds it", function()
		-- With all the constructors that it wants, in a game with one more team that pays.
		local function loadMaker(setup, side)
			local maker = table.merge({ x = 1000, income = 21, constructors = 8 }, side or {})
			load({ [0] = maker, [2] = { x = 2000, income = 60, constructors = 8, nanoTurrets = 0 } }, setup)
			start()
			assert.are.same({ 0 }, makers())
		end

		it("order no army until it is finished, unless enemies are at its base; the others go on", function()
			loadMaker()
			run(30)
			assert.are.same({}, products(0))
			assert.are_not.same({}, products(2))
			local labID = addLab(0, { isBeingBuilt = true })
			assert.are.same({}, products(0))
			alarm(0)
			assert.are_not.same({}, products(0))
			ai.armies[0].alarm = nil
			assert.are.same({}, products(0))
			game.finish(labID)
			run(30)
			assert.are.same({}, products(0)) -- a team for T2 from now on, see techer_spec.lua
			ai.levelOf[0].techRole, ai.techers[0] = 0, nil
			assert.are_not.same({}, products(0))
		end)

		---What an idle constructor of the team begins: unitDefIDs, or minus the command.
		local function projectOf(unitID)
			game.units[unitID].commands = 0
			return table.map(cmdIDsOf(unitID, 30), function(cmdID)
				return -cmdID, nil
			end)
		end

		-- Until its income is its own, as the other team has nothing to send. It needs no energy.
		local function savePoorly()
			setStock(0, "metal", 0)
			setStock(2, "metal", 0)
			game.resources[0].energy.income = 9000
			run(3000)
		end

		local WITHOUT_ROLE = { scout = math.huge, firstWave = 1e9, techRole = 0 }

		-- The factory costs 2600, and 90 seconds bring 1890.
		it("build it with one T1 factory and no overflow, once 90 seconds pay for the rest", function()
			for stock, isPaid in pairs({ [690] = false, [730] = true }) do
				loadMaker({ dials = WITHOUT_ROLE })
				savePoorly()
				setStock(0, "metal", stock)
				run(60)
				assert.are.equal(isPaid, table.contains(projectOf(10), LAB))
			end
		end)

		it("build it once 180 seconds pay for the rest when it becomes the team for T2", function()
			for income, isPaid in pairs({ [14] = false, [15] = true }) do
				loadMaker()
				savePoorly()
				game.resources[0].metal.income = income
				run(3000)
				assert.are.equal(isPaid, table.contains(projectOf(10), LAB))
			end
		end)

		it("build it also when it has an experimental factory", function()
			loadMaker({ unitDefs = GANTRY_DEFS })
			addLab(0, { defID = GANTRY })
			savePoorly()
			setStock(0, "metal", 730)
			run(60)
			assert.is_true(ai.SavesForAdvanced(0))
			assert.is_true(table.contains(projectOf(10), LAB))
		end)

		it("build no other factory meanwhile, however much metal it has", function()
			for _, isSaving in ipairs({ true, false }) do
				loadMaker({ dials = WITHOUT_ROLE }, { income = 60, nanoTurrets = 9 })
				addLab(0, { isBeingBuilt = true })
				game.resources[0].energy.income = 9000
				setStock(0, "metal", 900)
				setStock(0, "energy", 900)
				run(600) -- the metal overflows
				if not isSaving then
					ai.advancedPlans[0] = nil
				end
				local projects = {}
				for unitID = 10, 13 do -- the first two help with it
					table.append(projects, projectOf(unitID))
				end
				assert.are.equal(not isSaving, table.contains(projects, SECOND_FACTORY))
			end
		end)

		it("build nothing else but extractors and generators", function()
			local spot = { x = 1500, y = 50, z = 1500 }
			for _, isSaving in ipairs({ true, false }) do
				loadMaker({ metalSpots = { spot }, dials = WITHOUT_ROLE })
				savePoorly()
				ai.antiAirWanted[0], ai.teams[0].armyMetalBuilt = 5, 9999
				if not isSaving then
					ai.advancedPlans[0] = nil
				end
				assert.are.same({ isSaving and MEX or SimpleAISupport.AA_TURRET }, projectOf(10))
			end
			loadMaker({ dials = WITHOUT_ROLE })
			savePoorly()
			game.resources[0].energy.income = 10
			run(3000)
			assert.are.same({ SOLAR }, projectOf(10))
		end)

		it("send two more builders near it to help, and no third one", function()
			loadMaker({ dials = WITHOUT_ROLE })
			game.resources[0].energy.income = 9000
			local labID = addLab(0, { isBeingBuilt = true })
			run(300)
			game.units[10].x = 3000 -- over 1500 from it
			local helpers = {}
			for unitID = 10, 13 do
				game.units[unitID].commands = 0
				for _, order in ipairs(ordersOf(unitID, 30)) do
					helpers[#helpers + 1] = order.cmdID == REPAIR and order.params[1] == labID and unitID or nil
				end
			end
			assert.are.same({ 11, 12 }, helpers)
			assert.are.equal(2, ai.teams[0].planned.help)
			game.units[11].commands = 0
			assert.are.same({ REPAIR }, cmdIDsOf(11, 30))
		end)
	end)

	it("leaves T2 to the chosen team as long as there is a plan", function()
		local rich = { x = 2000, income = 60, constructors = 8, nanoTurrets = 9 }
		for _, isPlanned in ipairs({ true, false }) do
			load({ [0] = { x = 500, income = 60 }, [2] = rich }, { dials = { fund = isPlanned and 0.01 or 0 } })
			game.add(260, { defID = SECOND_FACTORY, team = 2, x = 2300, z = Z, queue = 5 })
			start()
			assert.are.same(isPlanned and { 0 } or nil, makers())
			setStock(2, "metal", 900)
			setStock(2, "energy", 900)
			game.resources[2].energy.income = 9000
			run(600) -- the metal overflows
			game.units[210].commands = 0
			assert.are.equal(not isPlanned, table.contains(cmdIDsOf(210, 30), -LAB --[[@as integer]]))
		end
	end)

	-- Team 0 has the factory. Constructors get out of it one after the other, 200 away.
	describe("gives constructors away:", function()
		local nextID ---@type integer

		local function addConstructor(fields)
			nextID = nextID + 1
			local unit = { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 1400, z = Z }
			game.add(nextID, table.merge(unit, fields or {}) --[[@as SimpleAISpecWorldUnit]])
			run(60)
			return nextID
		end

		-- The teamIDs, in the order of the transfers of units.
		---@return integer[]
		local function receivers()
			local teamIDs = {}
			for _, transfer in ipairs(game.transfers) do
				teamIDs[#teamIDs + 1] = transfer.unitID and transfer.to
			end
			return teamIDs
		end

		local function loadWithLab(sides, setup)
			nextID = 900
			sides[0] = table.merge({ x = 1000 }, sides[0] or {})
			load(sides, setup)
			addLab(0)
			run(30)
		end

		it("the first one stays, then one for each ally by its T1 extractors, and the next ones stay", function()
			for _, frames in ipairs({ 15, MOST }) do -- with a plan and after it
				loadWithLab({ [2] = { extractors = 1 }, [3] = { extractors = 3 }, [4] = { extractors = 2 } })
				run(frames)
				assert.are.equal(frames < MOST, plan() ~= nil)
				game.add(250 + 5, { defID = ADVANCED_MEX, team = 2, x = 900, z = 900 })
				game.add(250 + 6, { defID = ADVANCED_MEX, team = 2, x = 800, z = 900 })
				for i, expected in ipairs({ {}, { 3 }, { 3, 4 }, { 3, 4, 2 }, { 3, 4, 2 } }) do
					local unitID = addConstructor()
					assert.are.same(expected, receivers())
					assert.are.equal(i == 1 and 0 or i == 5 and 0 or expected[#expected], game.units[unitID].team)
				end
				assert.are.equal(1, ai.teams[4].advancedConstructors)
			end
		end)

		it("the first of those with as many extractors gets it, in any order of the teams", function()
			for _, order in ipairs({ { 0, 1, 2, 3, 4 }, { 4, 3, 2, 1, 0 }, { 3, 0, 4, 1, 2 } }) do
				loadWithLab({ [2] = {}, [3] = {}, [4] = {} }, { teamOrder = order })
				for _ = 1, 3 do
					addConstructor()
				end
				assert.are.same({ 2, 3 }, receivers())
			end
		end)

		it("also to one with an experimental factory", function()
			loadWithLab({ [2] = {} }, { unitDefs = GANTRY_DEFS })
			addLab(2, { defID = GANTRY })
			addConstructor()
			addConstructor()
			assert.are.same({ 2 }, receivers())
		end)

		it("only to those who take part and have none", function()
			loadWithLab({ [2] = { ai = "SimpleAIEasy" }, [3] = { ai = "SimpleDefenderAI" }, [4] = {} })
			game.add(800, { defID = ADVANCED_CONSTRUCTOR, team = 4, x = 900, z = 900, commands = 1 })
			for _ = 1, 3 do
				addConstructor()
			end
			assert.are.same({}, receivers())
		end)

		it("one that is idle and out of the factory", function()
			loadWithLab({ [2] = {} })
			addConstructor()
			local unitID = addConstructor({ x = 1000, z = Z + 300 })
			assert.are.same({}, receivers())
			game.units[unitID].x, game.units[unitID].commands = 1400, 1
			run(60)
			assert.are.same({}, receivers())
			game.units[unitID].commands = 0
			run(60)
			assert.are.same({ 2 }, receivers())
		end)

		it("as many as the factory makes for them", function()
			loadWithLab({ [2] = {}, [3] = {}, [4] = { ai = "" } })
			game.units[5].queue = 0
			for has, expected in pairs({ [4] = 1, [5] = 0 }) do
				ai.teams[0].advancedConstructors, ai.teams[0].constructors = has, 99
				local count = 0
				for _, cmdID in ipairs(cmdIDsOf(5, 45)) do
					count = count + (cmdID == -ADVANCED_CONSTRUCTOR and 1 or 0)
				end
				assert.are.equal(expected, count)
			end
		end)

		it("not to an ally for whom the game refuses one, the next ally gets it", function()
			loadWithLab({ [2] = { extractors = 3 }, [3] = {} })
			function game.refusesTransfer(_, _, to)
				return to == 2
			end
			addConstructor()
			local unitID = addConstructor()
			assert.are.same({ {}, 0 }, { receivers(), game.units[unitID].team })
			assert.is_true((game.units[unitID].commands or 0) > 0) -- it works for its team
			addConstructor()
			assert.are.same({ 3 }, receivers())
		end)

		it("no one in a game without shared units", function()
			loadWithLab({ [2] = {}, [3] = { ai = "" } }, { modOptions = { disable_unit_sharing = true } })
			assert.are.same({ nil, 0 }, { ai.NextReceiver(0) })
			for _ = 1, 3 do
				addConstructor()
			end
			assert.are.same({ nil, 0 }, { ai.NextReceiver(0) })
			assert.are.same({}, receivers())
			assert.are.same({}, ai.giftWalks)
		end)

		it("with easytax it waits until it can build", function()
			for easytax, waits in pairs({ [true] = true, [false] = false }) do
				loadWithLab({ [2] = {} }, { modOptions = { easytax = easytax } })
				addConstructor()
				local unitID = addConstructor()
				assert.are.same({ 2 }, receivers())
				assert.are.equal(waits, (game.units[unitID].commands or 0) == 0)
				run(900)
				assert.is_true((game.units[unitID].commands or 0) > 0)
			end
		end)

		it("to SimpleAI first, then to a human, then to another AI, and to no raptors or scavengers", function()
			for _, pve in ipairs({ "RaptorsAI", "ScavengersAI" }) do
				loadWithLab({
					[2] = { ai = "BARb", x = 1400, extractors = 3 },
					[3] = { ai = "", x = 1400, extractors = 2 },
					[4] = { extractors = 1 },
					[5] = { ai = pve, x = 1400, extractors = 4 },
				})
				for _ = 1, 5 do
					addConstructor() -- at the bases of all
				end
				assert.are.same({ 4, 3, 2 }, receivers())
			end
		end)

		-- It started at 4000, and its first factory stands at 4300.
		describe("a human ally", function()
			local HUMAN = 2

			local function loadHuman(setup, factory)
				local human = { ai = "", x = 4000, constructors = 0 }
				loadWithLab({ [0] = { ai = setup and setup.ai }, [HUMAN] = human }, setup)
				if factory ~= false then
					game.add(290, { defID = FACTORY, team = HUMAN, x = 6000, z = Z })
					game.add(291, { defID = FACTORY, team = HUMAN, x = 4300, z = Z })
					game.add(292, { defID = FACTORY, team = HUMAN, x = 4100, z = Z, isBeingBuilt = true })
				end
				addConstructor()
			end

			-- The last order that is no state.
			local function lastOrder(unitID)
				local orders = game.units[unitID].orders or {}
				return orders[#orders]
			end

			it("gets one once it has walked to the nearest factory of its base, at every level", function()
				for _, luaAI in ipairs({ "SimpleAIEasy", "SimpleAI", "SimpleAIHard" }) do
					loadHuman({ ai = luaAI })
					local unitID = addConstructor()
					local walk = assert(lastOrder(unitID))
					assert.are.same({ MOVE, 4300, Z }, { walk.cmdID, walk.params[1], walk.params[3] })
					game.units[unitID].x, game.units[unitID].z = 3750, Z
					run(30)
					assert.are.same({}, receivers())
					game.units[unitID].x = 3850
					run(30)
					assert.are.same({ HUMAN }, receivers())
					assert.are.equal(0, game.units[unitID].commands) -- not the order of the walk
					addConstructor()
					game.remove(unitID, ENEMY)
					addConstructor()
					assert.are.same({ HUMAN }, receivers()) -- never a second one
				end
			end)

			it("gets it with orders to replace the four nearest T1 extractors of its base", function()
				for name, case in pairs({
					["five near ones"] = { count = 5, expected = { 0, 300, 600, 900 } },
					["one near one"] = { count = 1, expected = { 0 } },
					["a refused transfer"] = { count = 5, isRefused = true, expected = {} },
				}) do
					loadHuman()
					for i = 0, case.count - 1 do
						game.add(280 + i, { defID = MEX, team = HUMAN, x = 4300, z = Z + 300 * i })
					end
					game.add(288, { defID = MEX, team = HUMAN, x = 4300, z = Z + 2001 })
					game.add(289, { defID = MEX, team = HUMAN, x = 4300, z = Z + 100, isBeingBuilt = true })
					game.add(287, { defID = ADVANCED_MEX, team = HUMAN, x = 4300, z = Z + 200 })
					game.refusesTransfer = case.isRefused
					local unitID = addConstructor()
					game.units[unitID].x, game.units[unitID].z = 4000, Z
					run(15)
					local places = {}
					for i, order in ipairs(game.units[unitID].orders or {}) do
						places[i] = order.cmdID == -ADVANCED_MEX and order.params[3] - Z or order.cmdID
					end
					assert.are.same(case.expected, places, name)
				end
			end)

			it("gets it where it started when it has no factory", function()
				loadHuman(nil, false)
				local walk = assert(lastOrder(addConstructor()))
				assert.are.same({ MOVE, 4000, Z }, { walk.cmdID, walk.params[1], walk.params[3] })
			end)

			for name, case in pairs({
				["one that is more than half built"] = { LAB, 0.6 },
				["one that is half built"] = { LAB, 0.5, isGiven = true },
				["a finished one"] = { LAB },
				["a T2 constructor"] = { ADVANCED_CONSTRUCTOR },
				["an experimental factory"] = { GANTRY },
			}) do
				it("gets none when it has its own T2: " .. name, function()
					loadHuman({ unitDefs = GANTRY_DEFS })
					local fields = { defID = case[1], team = HUMAN, x = 4500, z = Z }
					fields.isBeingBuilt, fields.progress = case[2] and true or nil, case[2]
					game.add(295, fields)
					addConstructor()
					assert.are.equal(case.isGiven or false, next(ai.giftWalks) ~= nil)
				end)
			end

			it("gets none when it built its own meanwhile, or for a dial of 0", function()
				loadHuman()
				local unitID = addConstructor()
				game.add(295, { defID = LAB, team = HUMAN, x = 4500, z = Z })
				game.units[unitID].x, game.units[unitID].z = 4000, Z
				run(60)
				assert.are.same({ {}, {} }, { receivers(), ai.giftWalks })
				loadHuman({ dials = { gift = 0 } })
				addConstructor()
				assert.are.same({}, ai.giftWalks)
			end)

			it("gets it after the constructor fled from an enemy on its way", function()
				loadHuman()
				local unitID = addConstructor()
				local unit = game.units[unitID]
				unit.x, unit.z = 2500, Z
				local seen = { [0] = "los" }
				game.units[990] = { defID = TANK, team = ENEMY, x = 2700, z = Z, seenBy = seen }
				run(30)
				local flight = assert(lastOrder(unitID))
				assert.is_true(flight.cmdID == MOVE and flight.params[1] < 2500)
				game.units[990] = nil
				unit.commands = 0
				run(30)
				assert.are.equal(4300, assert(lastOrder(unitID)).params[1])
			end)

			it("gets none when the walk takes longer than 5400 frames, and no other try follows", function()
				loadHuman()
				local unitID = addConstructor()
				run(5400 - 90)
				assert.is_not_nil(ai.giftWalks[unitID])
				run(120)
				assert.are.same({}, ai.giftWalks)
				game.units[unitID].x, game.units[unitID].z = 4300, Z
				game.units[unitID].commands = 0
				run(60)
				addConstructor()
				assert.are.same({ {}, {} }, { receivers(), ai.giftWalks })
			end)

			it("gets none that cannot get there", function()
				loadHuman({
					groundHeight = function(x)
						return x > 2000 and x < 2600 and -100 or 50
					end,
				})
				addConstructor()
				assert.are.same({}, ai.giftWalks)
			end)

			it("leaves the constructor to its team when the game refuses the transfer", function()
				loadHuman()
				game.refusesTransfer = true
				local unitID = addConstructor()
				game.units[unitID].x, game.units[unitID].z = 4300, Z
				run(30)
				assert.are.same({ {}, {}, 0 }, { receivers(), ai.giftWalks, game.units[unitID].team })
				run(30)
				assert.is_true(game.units[unitID].commands > 0)
			end)

			it("gets none while nobody plays it, but later, and the constructor waits at its base", function()
				loadHuman()
				game.awayTeams[HUMAN] = true
				addConstructor()
				assert.are.same({ {}, {}, nil }, { receivers(), ai.giftWalks, (ai.NextReceiver(0)) })
				game.awayTeams[HUMAN] = nil
				local unitID = addConstructor()
				assert.is_not_nil(ai.giftWalks[unitID])
				game.awayTeams[HUMAN] = true
				game.units[unitID].x, game.units[unitID].z = 4300, Z
				run(60)
				assert.are.same({ {}, 0 }, { receivers(), game.units[unitID].team })
				game.awayTeams[HUMAN] = nil
				run(30)
				assert.are.same({ HUMAN }, receivers())
			end)

			it("counts for the factory while the constructor is on its way", function()
				loadHuman()
				assert.are.same({ HUMAN, 1 }, { ai.NextReceiver(0) })
				local unitID = addConstructor()
				assert.are.same({ nil, 1 }, { ai.NextReceiver(0) })
				game.remove(unitID, ENEMY)
				assert.are.same({ nil, 0 }, { ai.NextReceiver(0) })
				assert.are.same({}, ai.giftWalks)
			end)
		end)
	end)

	-- Team 2 gets a constructor, which goes from one of its extractors to the next.
	describe("lets the factories of a team that got a constructor", function()
		local UPGRADER = 902

		local function loadReceiver()
			local spots = {}
			for i = 0, 4 do
				spots[i + 1] = { x = 2300, y = 50, z = Z + 300 * i }
			end
			load({ [0] = {}, [2] = { x = 2000, extractors = 5, constructors = 8 } }, { metalSpots = spots })
			game.resources[2].energy.income = 9000
			game.resources[2].metal.stock = 100
			addLab(0)
			run(30)
			for unitID = 901, UPGRADER do
				game.add(unitID, { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 1400, z = Z })
				run(60)
			end
			assert.are.equal(2, game.units[UPGRADER].team)
		end

		-- The extractor that it builds is done.
		local function finishUpgrade()
			local order = assert(assert(game.units[UPGRADER].orders)[1])
			assert.are.equal(-ADVANCED_MEX, order.cmdID)
			local x, z = order.params[1], order.params[3]
			for unitID = 250, 254 do
				if game.units[unitID] and game.units[unitID].x == x and game.units[unitID].z == z then
					game.remove(unitID)
				end
			end
			game.add(1000 + z, { defID = ADVANCED_MEX, team = 2, x = x, z = z }, UPGRADER)
			game.units[UPGRADER].commands = 0
			run(60)
		end

		it("order no army while every other upgrade lacks metal", function()
			loadReceiver()
			local isOrdering = {}
			for i = 1, 4 do
				isOrdering[i] = products(2)[1] ~= nil
				finishUpgrade()
			end
			assert.are.same({ false, true, false, true }, isOrdering)
		end)

		it("go on with the metal in stock, with enemies at the base and when it does something else", function()
			loadReceiver()
			game.units[UPGRADER].isWorking = true -- or it would count as stuck
			assert.are.same({}, products(2))
			for stock, isOrdering in pairs({ [700] = true, [100] = false }) do
				setStock(2, "metal", stock)
				run(120) -- until it has read that
				assert.are.equal(isOrdering, products(2)[1] ~= nil)
			end
			setStock(2, "metal", 100)
			run(120)
			alarm(2)
			assert.are_not.same({}, products(2))
			ai.armies[2].alarm = nil
			assert.are.same({}, products(2))
			game.remove(UPGRADER, ENEMY)
			assert.are_not.same({}, products(2))
		end)
	end)

	-- Team 0 has the T2 factory. Teams 2 and 3 have a T2 constructor each and some of the best extractors, and no plan runs.
	describe("lets the others follow with a factory of their own", function()
		---@param setup table<string, any>? more fields for SimpleAISupport.load
		---@param case { extractors: integer?, hasNoConstructor: boolean?, known: number? }? of teams 2 and 3
		local function loadFollowers(setup, case)
			case = case or {}
			local rich = { income = 30, constructors = 5, x = 2000 }
			load({ [0] = { income = 30 }, [2] = rich, [3] = table.merge(rich, { x = 3000 }) }, setup)
			addLab(0)
			for teamID, x in pairs({ [0] = 1000, [2] = 2000, [3] = 3000 }) do
				game.resources[teamID].energy.income = 9000
				if teamID == 0 or not case.hasNoConstructor then
					local builder = { defID = ADVANCED_CONSTRUCTOR, team = teamID, x = x - 300, z = Z, commands = 1 } ---@type any
					builder.isWorking = true
					game.add(900 + teamID, builder)
				end
				for i = 1, teamID == 0 and 0 or case.extractors or 2 do
					local extractor = { defID = ADVANCED_MEX, team = teamID, x = x, z = Z + 300 + 200 * i }
					game.add(100 * teamID + 60 + i, extractor)
				end
			end
			run(LOOK + 46)
			ai.advancedPlans[0] = nil
			if case.hasNoConstructor then
				ai.HasAdvanced = function() -- so that no new plan of the side comes first
					return true
				end
			end
			run(LOOK + 46)
		end

		-- Which teams save for one of their own.
		local function followers()
			local teamIDs = {}
			for teamID = 0, 3 do
				teamIDs[#teamIDs + 1] = ai.soloPlans[teamID] and teamID or nil
			end
			return teamIDs
		end

		it("one after the other, by teamID, and each goes on with its T1 army until that is finished", function()
			loadFollowers()
			assert.are.same({ 2 }, followers())
			assert.is_true(ai.SavesForAdvanced(2))
			assert.is_nil(ai.techers[2])
			assert.is_true(ai.MayOrderArmy(2, FACTORY))
			assert.is_false(ai.IsOldFactory(201, 2))
			local labID = addLab(2, { isBeingBuilt = true })
			run(2 * LOOK)
			assert.are.same({ 2 }, followers())
			assert.is_true(ai.MayOrderArmy(2, FACTORY))
			assert.is_nil(ai.techers[2])
			game.finish(labID)
			run(2 * LOOK)
			assert.are.same({ 3 }, followers())
			assert.is_true(ai.techers[2])
			assert.is_false(ai.MayOrderArmy(2, FACTORY))
			assert.is_true(ai.IsOldFactory(201, 2))
			game.remove(labID, ENEMY)
			run(60)
			assert.is_nil(ai.techers[2])
			assert.is_true(ai.MayOrderArmy(2, FACTORY))
		end)

		it("the same one first when another one has its turn before it", function()
			for _, order in ipairs({ { 0, 1, 2, 3 }, { 3, 2, 1, 0 } }) do
				loadFollowers({ teamOrder = order })
				assert.are.same({ 2 }, followers())
			end
		end)

		for name, case in pairs({
			["one of the best extractors"] = { extractors = 1 },
			["no T2 constructor"] = { hasNoConstructor = true },
			["the dial of 0"] = { setup = { dials = { scout = math.huge, firstWave = 1e9, techRole = 0 } } },
			["an army weaker than the known enemy"] = { known = 1001 },
		}) do
			it("but not with " .. name, function()
				loadFollowers(case.setup, case)
				ai.soloPlans[2], assert(armies).known = nil, case.known or 1000
				run(2 * LOOK)
				assert.are.same({}, followers())
			end)
		end

		it("but not while the side has a plan, and not alone", function()
			loadFollowers()
			local sidePlan = { makers = { 0 }, makerOf = { [0] = 0, [3] = 0 }, kindOf = {}, since = 1e9 } ---@type any
			sidePlan.saves, sidePlan.unfinished, sidePlan.given, sidePlan.hadFactory = {}, {}, {}, {}
			ai.soloPlans[2], ai.advancedPlans[0] = nil, sidePlan
			game.remove(903, ENEMY) -- so that the plan goes on
			run(2 * LOOK)
			assert.are.same({ {}, sidePlan }, { followers(), plan() })
			load({ [0] = { constructors = 5 } })
			game.add(900, { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 700, z = Z, commands = 1 })
			for i = 1, 2 do
				game.add(60 + i, { defID = ADVANCED_MEX, team = 0, x = 1000, z = Z + 300 + 200 * i })
			end
			run(3 * LOOK)
			assert.are.same({}, followers())
		end)
	end)

	it("costs a team without a part in it nothing", function()
		load({ [0] = {}, [2] = {} }, { dials = { fund = 0, gift = 0 } })
		start()
		addLab(0)
		for unitID = 901, 903 do
			game.add(unitID, { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 1400, z = Z })
			run(60)
		end
		assert.are.same({ {}, {}, {} }, { ai.advancedPlans, ai.giftWalks, game.transfers })
		assert.are.same({ true, false }, { ai.MayOrderArmy(0), (ai.SavesForAdvanced(0)) })
		assert.is_nil(ai.AdvancedTeamOf(0))
	end)
end)

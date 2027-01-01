-- luarules/simpleai/techer.lua: which base is the safest, and what the team that goes to tech level 2 for its side does.
-- cooperation_spec.lua tests the plan that chooses it, and what the others pay.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local FACTORY, SECOND_FACTORY = SimpleAISupport.FACTORY, SimpleAISupport.SECOND_FACTORY
local CONSTRUCTOR, COMMANDER = SimpleAISupport.CONSTRUCTOR, SimpleAISupport.COMMANDER
local LAB, ADVANCED_CONSTRUCTOR = SimpleAISupport.ADVANCED_FACTORY, SimpleAISupport.ADVANCED_CONSTRUCTOR
local MEX, ADVANCED_MEX, TANK = SimpleAISupport.MEX, SimpleAISupport.ADVANCED_MEX, SimpleAISupport.TANK
local ADVANCED_TANK, NANO_TURRET = SimpleAISupport.ADVANCED_TANK, SimpleAISupport.NANO_TURRET
local FIGHT, REPAIR, RECLAIM, STOP = 16, 40, 90, 0
local RIGHT, SHIFT, CTRL = 16, 32, 64
local ENEMY, Z = 1, 4096

describe("SimpleAI's safest base", function()
	---@param places table<integer, { x: number, z: number }> teamID -> where it started; the enemies did so on the other side
	---@param dead integer?
	---@return SimpleAIContext
	local function load(places, dead)
		local teams, allyTeams = { [ENEMY] = "" }, { [ENEMY] = 1 }
		for teamID in pairs(places) do
			teams[teamID], allyTeams[teamID] = "SimpleAIHard", 0
		end
		local game = SimpleAISupport.load({ teams = teams, allyTeams = allyTeams, startPositions = places })
		if dead then
			game.deadTeams[dead] = true
		end
		return game.ai --[[@as SimpleAIContext]]
	end

	it("is known by its distance to the nearest start of the enemy", function()
		local ai = load({ [0] = { x = 1000, z = 1000 }, [2] = { x = 2000, z = 1000 } })
		assert.is_near(math.sqrt(5192 ^ 2 + 6192 ^ 2), ai.SafetyOf(0), 1)
		assert.is_near(math.sqrt(4192 ^ 2 + 6192 ^ 2), ai.SafetyOf(2), 1)
	end)

	it("is not at an end of the line of its side", function()
		local ai = load({ [0] = { x = 1000, z = 1000 }, [2] = { x = 1000, z = 4000 }, [3] = { x = 1000, z = 7000 } })
		local atEnd = {}
		for teamID in pairs({ [0] = true, [2] = true, [3] = true }) do
			atEnd[teamID] = select(2, ai.SafetyOf(teamID))
		end
		assert.are.same({ [0] = true, [2] = false, [3] = true }, atEnd)
		-- An ally 499 further out is beside it, not outside.
		ai = load({ [0] = { x = 1000, z = 3597 }, [2] = { x = 1000, z = Z }, [3] = { x = 1000, z = 4595 } })
		assert.is_true((select(2, ai.SafetyOf(2))))
		assert.is_true((select(2, load({ [0] = { x = 1000, z = Z } }).SafetyOf(0))))
	end)

	it("has allies before it, no further to the side than 1500, and alive", function()
		local places = {
			[0] = { x = 1000, z = Z },
			[2] = { x = 3000, z = Z + 1000 },
			[3] = { x = 3000, z = Z - 1000 },
			[4] = { x = 1400, z = Z }, -- too near to be before it
			[5] = { x = 2000, z = Z + 2500 },
			[6] = { x = 2000, z = Z - 2500 },
		}
		assert.are.equal(2, (select(3, load(places).SafetyOf(0))))
		assert.are.equal(1, (select(3, load(places, 2).SafetyOf(0))))
		assert.are.equal(0, (select(3, load(places).SafetyOf(2))))
	end)
end)

-- Team 0 builds the T2 factory of its side, team 2 pays. The units of team 0: its T1 factory 1, a turret for construction 2,
-- constructors 10 to 17, all busy. Those of team 2 have 200 more.
describe("SimpleAI's team for T2", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local LAB_ID, EVERY_LOOK = 5, 300

	local function run(frames)
		game.run(game.frame, game.frame + frames - 1)
		game.frame = game.frame + 1
	end

	---@param setup table<string, any>? more fields for SimpleAISupport.load
	---@param more table<integer, SimpleAISpecWorldUnit>? units
	local function load(setup, more)
		local units = more or {} ---@type table<integer, SimpleAISpecWorldUnit>
		for teamID = 0, 2, 2 do
			local first, x = 100 * teamID, 1000 + 500 * teamID
			units[first + 1] = { defID = FACTORY, team = teamID, x = x, z = Z }
			units[first + 2] = { defID = NANO_TURRET, team = teamID, x = x + 100, z = Z + 100, commands = 1 }
			for i = 0, 7 do
				local place = { x = x - 200, z = Z + 30 * i }
				units[first + 10 + i] =
					{ defID = CONSTRUCTOR, team = teamID, x = place.x, z = place.z, commands = 1, isWorking = true }
			end
		end
		game = SimpleAISupport.load(table.merge({
			teams = { [0] = "SimpleAIHard", [ENEMY] = "", [2] = "SimpleAIHard" },
			allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0 },
			startPositions = { [0] = { x = 1000, z = Z }, [2] = { x = 2000, z = Z } },
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
			units = units,
			metalSpots = {},
			income = 40,
			dials = { scout = math.huge, firstWave = 1e9, techRole = 1 }, -- which is off at every level
			afterFile = {
				["targets.lua"] = function(context)
					function context.SideStrength()
						return 1000
					end
					function context.KnownMobile()
						return 0, math.huge
					end
				end,
			},
		}, setup or {}))
		ai = assert(game.ai)
		game.gadget:Initialize()
		game.resources[0].energy.income, game.resources[2].energy.income = 9000, 9000
		run(EVERY_LOOK + 1)
		assert.are.same({ 0 }, ai.advancedPlans[0].makers)
		run(30)
	end

	---@param isBeingBuilt boolean?
	---@param progress number? from 0.6 on its metal needs that of the T1 factories
	local function addLab(isBeingBuilt, progress)
		local lab = { defID = LAB, team = 0, x = 1300, z = Z + 300, isBeingBuilt = isBeingBuilt, queue = 5 } ---@type any
		lab.progress = progress or 0.6
		game.add(LAB_ID, lab --[[@as SimpleAISpecWorldUnit]])
		run(30)
	end

	-- So its T1 factory stays.
	local function leaveOneConstructor()
		for unitID = 11, 17 do
			game.remove(unitID)
		end
	end

	local function alarm(isOver)
		local base = ai.BaseOf(0)
		ai.armies[0].alarm = not isOver and { x = base.x, z = base.z, strength = 1, answerAt = 0, last = 1e9 } or nil
	end

	local function free(unitID)
		game.units[unitID].commands, game.units[unitID].isWorking = 0, nil
	end

	---The commands that a unit has now, and the first parameter of the first one.
	---@return any[] cmdIDs
	---@return any
	local function queueOf(unitID)
		local queue = game.units[unitID].orders or {} ---@type any[]
		local cmdIDs = {} ---@type any[]
		for i, order in ipairs(queue) do
			cmdIDs[i] = order.cmdID
		end
		return cmdIDs, queue[1] and queue[1].params[1]
	end

	---The orders that a unit gets in the next frames: command, first parameter and options; states left out.
	---@return any[]
	local function ordersOf(unitID, frames)
		local orders, before = {}, #game.orders
		run(frames or 30)
		for i = before + 1, #game.orders do
			local order = game.orders[i]
			if order.unitID == unitID and not SimpleAISupport.isState(order.cmdID) then
				orders[#orders + 1] = { order.cmdID, order.params[1], order.options }
			end
		end
		return orders
	end

	---@return integer[] unitDefIDs that the factory is told to build
	local function products(factoryID, frames)
		local unitDefIDs = {} ---@type integer[]
		for i, order in ipairs(ordersOf(factoryID, frames)) do
			unitDefIDs[i] = -order[1] --[[@as integer]]
		end
		return unitDefIDs
	end

	local function isMakingArmy(factoryID)
		return table.contains(products(factoryID), TANK) or table.contains(products(factoryID), ADVANCED_TANK)
	end

	it("makes T1 army until its T2 factory is finished, and the others go on with it", function()
		load()
		assert.is_true(ai.techers[0])
		assert.are.same({ true, true }, { isMakingArmy(1), isMakingArmy(201) })
		addLab(true, 0.59)
		assert.are.same({ true, LAB_ID }, { ai.SavesForAdvanced(0) })
		assert.are.same({ true, true }, { isMakingArmy(1), isMakingArmy(201) })
		leaveOneConstructor()
		game.units[LAB_ID].progress = 0.9
		assert.are.same({ true, true }, { isMakingArmy(1), isMakingArmy(201) })
		game.finish(LAB_ID)
		run(3000)
		assert.are.same({ false, true }, { isMakingArmy(1), isMakingArmy(201) })
		alarm()
		assert.is_true(isMakingArmy(1))
	end)

	it("sends no scout out of a T1 factory once its T2 factory is finished", function()
		for role, isSent in pairs({ [0] = true, [1] = false }) do
			local defs = SimpleAISupport.ADVANCED_DEFS
			load({ unitDefs = defs, dials = { techRole = role, scout = 1, firstWave = 1e9 } })
			leaveOneConstructor()
			ai.WantsScout = function()
				return true
			end
			ai.scoutOf[FACTORY] = SimpleAISupport.SCOUT
			assert.is_true(table.contains(products(1), SimpleAISupport.SCOUT))
			addLab()
			assert.are.equal(isSent, table.contains(products(1), SimpleAISupport.SCOUT))
		end
	end)

	it("takes the army out of the queue of its T1 factory when its T2 factory is finished", function()
		for role, count in pairs({ [0] = 0, [1] = 1 }) do
			local queue = { TANK, CONSTRUCTOR, TANK }
			local factory = { defID = SECOND_FACTORY, team = 0, x = 1300, z = Z, queue = 3, buildQueue = queue }
			load({ dials = { techRole = role, scout = math.huge, firstWave = 1e9 } }, { [3] = factory })
			leaveOneConstructor()
			local function taken()
				return table.map(
					table.filterArray(game.orders, function(order)
						return order.unitID == 3 and order.options == RIGHT + SHIFT + CTRL
					end),
					function(order)
						return order.cmdID, nil
					end
				)
			end
			addLab(true, 0.9)
			assert.are.same({}, taken())
			game.finish(LAB_ID)
			run(60)
			assert.are.same(count == 1 and { -TANK } or {}, taken())
		end
	end)

	describe("reclaims its T1 factory", function()
		it("once 0.6 of the T2 factory is built: two builders, and a turret that goes on with its work then", function()
			load()
			free(10)
			run(60)
			addLab(true, 0.59)
			for _, order in ipairs(game.orders) do
				assert.are_not.equal(RECLAIM, order.cmdID)
			end
			game.units[LAB_ID].progress = 0.6
			run(30)
			assert.are.same({ { RECLAIM, FIGHT }, 1 }, { queueOf(2) })
			local sent = {}
			for unitID = 10, 13 do
				free(unitID)
				sent[unitID] = ordersOf(unitID)[1]
			end
			assert.are.same({ RECLAIM, 1, 0 }, sent[10])
			assert.are.same({ RECLAIM, 1, 0 }, sent[11])
			assert.are.same({ { REPAIR, LAB_ID, 0 }, { REPAIR, LAB_ID, 0 } }, { sent[12], sent[13] })
			assert.are.same({ {}, {} }, { ordersOf(2, 60), ordersOf(10, 60) }) -- each order once
		end)

		it("but makes nothing in it meanwhile, and empties its queue", function()
			load()
			game.units[1].buildQueue = { CONSTRUCTOR }
			ai.teams[0].constructors = 2 -- it wants more of them
			local before = #game.orders
			addLab(true)
			local taken = 0
			for i = before + 1, #game.orders do
				local order = game.orders[i]
				local isTaken = order.cmdID == -CONSTRUCTOR and order.options == RIGHT + SHIFT + CTRL
				taken = taken + (isTaken and order.unitID == 1 and 1 or 0)
			end
			assert.are.equal(1, taken)
			assert.are.same({}, products(1, 60))
		end)

		it("not with the dial of 0", function()
			load({ dials = { techRole = 0, scout = math.huge, firstWave = 1e9 } })
			addLab()
			free(10)
			for _, order in ipairs(ordersOf(10)) do
				assert.are_not.equal(RECLAIM, order[1])
			end
			assert.is_nil(ai.techers[0])
			assert.is_true(isMakingArmy(1))
		end)

		it("not with a builder far away, nor with a turret out of reach or a T2 constructor", function()
			load()
			game.units[10].x = 2600 -- 1600 from it
			game.units[2].x = 1500
			addLab(true)
			game.add(20, { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 1000, z = Z + 200 })
			free(10)
			run(60)
			for _, order in ipairs(game.orders) do
				assert.are_not.equal(RECLAIM, order.cmdID)
			end
		end)

		it("with the commander too, but not far from the home that it has to stay near", function()
			for x, isSent in pairs({ [2400] = true, [2600] = false }) do -- 1400 and 1600 from it
				local commander = { defID = COMMANDER, team = 0, x = 1000, z = Z + 300, commands = 1, isWorking = true }
				load(nil, { [90] = commander })
				ai.commanderHome[0] = { x = x, z = Z + 300 } -- not where it started, so it stays near it
				ai.commanderStart[0] = { x = x + 1, z = Z + 300 }
				game.units[90].x = 2000
				addLab(true)
				free(90)
				local first = ordersOf(90)[1]
				assert.are.equal(isSent, first ~= nil and first[1] == RECLAIM)
			end
		end)

		it("only while two finished constructors can build it again", function()
			for left, isReclaimed in pairs({ [1] = false, [2] = true }) do
				load()
				for unitID = 10 + left, 17 do
					game.remove(unitID)
				end
				game.add(30, { defID = CONSTRUCTOR, team = 0, x = 900, z = Z, isBeingBuilt = true })
				addLab(true)
				assert.are.equal(isReclaimed, ai.IsOldFactory(1, 0))
				assert.are.equal(isReclaimed, queueOf(2)[1] == RECLAIM)
				assert.are.equal(not isReclaimed, table.contains(products(1, 60), CONSTRUCTOR))
			end
		end)

		it("not with enemies at its base, which also stop the work that has begun", function()
			load()
			addLab(true)
			free(10)
			assert.are.same({ { RECLAIM, 1, 0 } }, ordersOf(10))
			alarm()
			local before = #game.orders
			run(30)
			local stopped = {}
			for i = before + 1, #game.orders do
				local order = game.orders[i]
				stopped[order.unitID] = stopped[order.unitID] or order.cmdID
			end
			assert.are.same({ STOP, FIGHT }, { stopped[10], stopped[2] })
			assert.are.equal(0, ai.teams[0].planned.recycle)
			assert.is_true(isMakingArmy(1))
			alarm(true)
			run(60)
			assert.are.equal(RECLAIM, queueOf(2)[1])
		end)

		it("not any more when the T2 factory is lost, and all who did it go on with other work", function()
			load()
			addLab(true)
			free(10)
			assert.are.same({ { RECLAIM, 1, 0 } }, ordersOf(10))
			assert.are.equal(RECLAIM, queueOf(2)[1])
			game.remove(LAB_ID, ENEMY)
			run(60)
			assert.is_nil(ai.techers[0])
			assert.are_not.equal(RECLAIM, queueOf(10)[1])
			assert.are.same({ FIGHT }, (queueOf(2)))
			assert.are.equal(0, ai.teams[0].planned.recycle)
		end)

		it("not for 900 frames after a builder did not get there, while another one tries it", function()
			load()
			addLab(true)
			free(10)
			assert.are.same({ { RECLAIM, 1, 0 } }, ordersOf(10))
			free(10) -- the engine has ended the order
			for _, order in ipairs(ordersOf(10, 870)) do
				assert.are_not.equal(RECLAIM, order[1])
			end
			free(11)
			assert.are.same({ { RECLAIM, 1, 0 } }, ordersOf(11))
			free(10)
			run(60)
			assert.are.equal(RECLAIM, queueOf(10)[1])
		end)

		it("not with a builder that has no way to it, nor one that is under construction", function()
			load()
			ai.IsReachable = function()
				return false
			end
			game.add(3, { defID = SECOND_FACTORY, team = 0, x = 1100, z = Z + 200, isBeingBuilt = true })
			addLab(true)
			assert.is_false(ai.IsOldFactory(3, 0))
			free(10)
			for _, order in ipairs(ordersOf(10)) do
				assert.are_not.equal(RECLAIM, order[1])
			end
			assert.are.same({ { RECLAIM, FIGHT }, 1 }, { queueOf(2) }) -- turrets need none
		end)

		it("the nearest of two, then the other one", function()
			load(nil, { [3] = { defID = SECOND_FACTORY, team = 0, x = 1300, z = Z } })
			addLab(true)
			free(10)
			assert.are.same({ { RECLAIM, 1, 0 } }, ordersOf(10))
			game.remove(1)
			free(10)
			assert.are.same({ { RECLAIM, 3, 0 } }, ordersOf(10))
			game.remove(3)
			assert.is_false(ai.ReclaimOldFactory(10, CONSTRUCTOR, 0)) -- in the same turn
		end)
	end)

	-- Team 2 stands at 2000, team 3 at 3000 or where the setup says. The army of each, from 1000 * teamID on, is at home.
	describe("is protected", function()
		---@param tanks integer of each ally
		---@param setup table<string, any>?
		---@param x3 number?
		local function loadArmies(tanks, setup, x3)
			local more = { [301] = { defID = FACTORY, team = 3, x = x3 or 3000, z = Z } } ---@type table<integer, any>
			for teamID, x in pairs({ [2] = 2000, [3] = x3 or 3000 }) do
				for i = 1, tanks do
					more[1000 * teamID + i] = { defID = TANK, team = teamID, x = x + 10 * i, z = Z }
				end
			end
			load(
				table.merge({
					teams = { [0] = "SimpleAIHard", [ENEMY] = "", [2] = "SimpleAIHard", [3] = "SimpleAIHard" },
					allyTeams = { [0] = 0, [ENEMY] = 1, [2] = 0, [3] = 0 },
					startPositions = {
						[0] = { x = 1000, z = Z },
						[2] = { x = 2000, z = Z },
						[3] = { x = x3 or 3000, z = Z },
					},
				}, setup or {}),
				more
			)
		end

		---How many of each ally watch over it, and how many are at home.
		local function counts()
			local found = {}
			for _, teamID in ipairs({ 2, 3 }) do
				local army = ai.armies[teamID]
				found[#found + 1], found[#found + 2] = army.watch and army.watch.count or 0, army.home.count
			end
			return found
		end

		it("by a watch of the nearest ally, from when its T1 factory goes until it has a T2 army unit", function()
			loadArmies(16)
			addLab(true, 0.59)
			run(60)
			assert.are.same({ 0, 16, 0, 16 }, counts())
			local strength = ai.ArmyStrength(2)
			game.units[LAB_ID].progress = 0.6
			run(90)
			assert.are.same({ 4, 12, 0, 16 }, counts())
			assert.are.equal(strength, ai.ArmyStrength(2))
			local cmdIDs, x = queueOf(2001) -- those that are nearest to the other base, on its side to the enemy
			assert.are.same({ FIGHT }, cmdIDs)
			assert.is_near(1600, x, 100)
			assert.is_nil(ai.orderOf[2016] and ai.groupOf[2016] == ai.armies[2].watch or nil)
			game.remove(1)
			game.finish(LAB_ID)
			game.add(40, { defID = TANK, team = 0, x = 1000, z = Z + 100 })
			game.add(41, { defID = ADVANCED_TANK, team = 0, x = 1000, z = Z + 200, isBeingBuilt = true })
			run(600)
			assert.are.same({ 4, 12, 0, 16 }, counts())
			game.finish(41)
			run(90)
			assert.are.same({ 0, 16, 0, 16 }, counts())
			game.remove(41)
			run(90)
			assert.are.same({ 0, 16, 0, 16 }, counts()) -- once only
		end)

		it("by a quarter of those at home there, at least three, but never by all", function()
			for tanks, expected in pairs({ [1] = 0, [3] = 2, [4] = 3, [12] = 3, [13] = 4 }) do
				loadArmies(tanks)
				addLab(true)
				run(90)
				assert.are.same({ expected, tanks - expected }, { unpack(counts(), 1, 2) })
			end
		end)

		it("by the one with the lowest teamID of two as near, but by no adopted or dead team", function()
			for name, case in pairs({
				["both"] = { expected = { 4, 0 } },
				["adopted"] = { expected = { 0, 4 } },
				["dead"] = { expected = { 0, 4 } },
			}) do
				loadArmies(16, nil, 2000)
				if name == "dead" then
					game.deadTeams[2] = true
				elseif name == "adopted" then
					ai.isAdopted[2] = true
				end
				addLab(true)
				run(90)
				local found = counts()
				assert.are.same(case.expected, { found[1], found[3] }, name)
			end
		end)

		it("not while the base of the ally itself is attacked, but after that", function()
			loadArmies(16)
			addLab(true)
			run(90)
			assert.are.same({ 4, 12, 0, 16 }, counts())
			ai.armies[2].alarm = { x = 2500, z = Z, strength = 1, answerAt = 0, last = 1e9 }
			run(60)
			assert.are.same({ 0, 16, 0, 16 }, counts())
			ai.armies[2].alarm = nil
			run(60)
			assert.are.same({ 4, 12, 0, 16 }, counts())
		end)

		it("not any more when its T2 factory is lost", function()
			loadArmies(16)
			addLab(true)
			run(90)
			game.remove(LAB_ID, ENEMY)
			run(90)
			assert.are.same({ 0, 16, 0, 16 }, counts())
		end)

		it("by all allies in an alarm, whatever the odds and however far away they are", function()
			for progress, state in pairs({ [0.59] = "gather", [0.6] = "alarm" }) do
				local dials = { scout = math.huge, firstWave = 1e9, alarmOdds = 100, react = 0 }
				loadArmies(16, { dials = dials, mapSize = 16384, mapSizeZ = 8192 }, 6000)
				addLab(true, progress)
				run(60)
				local seenBy = { [0] = "los", [2] = "los", [3] = "los" }
				game.add(60, { defID = TANK, team = ENEMY, x = 1300, z = Z, seenBy = seenBy })
				run(300)
				assert.are.equal(progress == 0.6 or nil, ai.isProtected[0])
				assert.are.same({ state, state }, { ai.armies[2].home.state, ai.armies[3].home.state })
				assert.are.equal(progress == 0.6 and "alarm" or nil, ai.armies[2].watch and ai.armies[2].watch.state)
				assert.is_nil(ai.armies[0].alarm.isAtProtected) -- its own units wait for the others
			end
		end)
	end)

	it("sends up to four builders to help with the T2 factory, two while energy is low", function()
		for name, case in pairs({
			["as before"] = { role = 0, energy = 500, most = 2 },
			["with the role"] = { role = 1, energy = 500, most = 4 },
			["without energy"] = { role = 1, energy = 100, most = 2 },
		}) do
			load({ dials = { techRole = case.role, scout = math.huge, firstWave = 1e9 } })
			game.resources[0].energy.stock = case.energy
			addLab(true)
			game.remove(1)
			for unitID = 10, 15 do
				free(unitID)
				run(30)
			end
			assert.are.equal(case.most, ai.teams[0].planned.help, name)
		end
	end)

	it("builds no T1 factory any more, however much metal it has", function()
		for role, isBuilt in pairs({ [0] = true, [1] = false }) do
			load({ dials = { techRole = role, scout = math.huge, firstWave = 1e9 } })
			addLab()
			game.remove(1)
			game.units[LAB_ID].queue = 0 -- a factory with orders does not look at the resources
			ai.advancedPlans[0] = nil
			local metal, energy = game.resources[0].metal, game.resources[0].energy
			metal.stock, energy.stock = 900, 900
			run(600) -- the metal overflows
			local hasBuilt = false
			for unitID = 10, 13 do
				free(unitID)
				local first = ordersOf(unitID)[1]
				hasBuilt = hasBuilt or first ~= nil and (first[1] == -FACTORY or first[1] == -SECOND_FACTORY)
			end
			assert.are.equal(isBuilt, hasBuilt)
		end
	end)

	it("is a team like the others again when it loses the T2 factory, and builds a T1 factory", function()
		load()
		addLab(true)
		game.remove(1)
		game.remove(LAB_ID, ENEMY)
		local before, isBuilt = #game.orders, false
		for unitID = 10, 12 do
			free(unitID)
			run(90)
		end
		for i = before + 1, #game.orders do
			isBuilt = isBuilt or game.orders[i].cmdID == -FACTORY or game.orders[i].cmdID == -SECOND_FACTORY
		end
		assert.is_true(isBuilt)
		assert.is_nil(ai.techers[0])
		game.add(1, { defID = FACTORY, team = 0, x = 1000, z = Z })
		assert.is_true(isMakingArmy(1))
	end)

	it("stays one after the plan, until its T2 factory is lost", function()
		load()
		addLab()
		ai.advancedPlans[0] = nil
		run(60)
		assert.is_true(ai.techers[0])
		game.remove(LAB_ID, ENEMY)
		run(60)
		assert.is_nil(ai.techers[0])
		assert.is_true(isMakingArmy(1))
	end)

	it("is none when its plan ends without that factory", function()
		load()
		run(10800)
		assert.is_nil(ai.techers[0])
		assert.is_true(isMakingArmy(1))
	end)

	it("lets two of three upgrades go before its T2 army", function()
		local spots, units = {}, {} ---@type table[], table<integer, SimpleAISpecWorldUnit>
		for i = 0, 5 do
			spots[i + 1] = { x = 1300, y = 50, z = Z + 300 * i }
			units[50 + i] = { defID = MEX, team = 0, x = 1300, z = Z + 300 * i }
		end
		load({ metalSpots = spots }, units)
		local UPGRADER = 901
		game.add(LAB_ID, { defID = LAB, team = 0, x = 700, z = Z + 300, queue = 5 })
		for unitID, teamID in pairs({ [UPGRADER] = 0, [UPGRADER + 1] = 0, [950] = 2 }) do
			game.add(unitID, { defID = ADVANCED_CONSTRUCTOR, team = teamID, x = 1400, z = Z, commands = 1 })
			game.units[unitID].isWorking = true
		end
		ai.advancedPlans[0] = nil
		game.remove(1)
		game.resources[0].metal.stock = 100
		free(UPGRADER)
		run(60)
		local isOrdering = {}
		for i = 1, 6 do
			game.units[LAB_ID].queue = 0
			isOrdering[i] = products(LAB_ID, 60)[1] ~= nil
			game.units[LAB_ID].queue = 5
			local order = assert(assert(game.units[UPGRADER].orders)[1])
			assert.are.equal(-ADVANCED_MEX, order.cmdID)
			local x, z = order.params[1], order.params[3]
			game.remove(math.floor(50 + (z - Z) / 300))
			game.add(1000 + z, { defID = ADVANCED_MEX, team = 0, x = x, z = z }, UPGRADER)
			free(UPGRADER)
			run(60)
		end
		assert.are.same({ false, false, true, false, false, true }, isOrdering)
	end)

	it("has no army that waits for upgrades any more when its role ends", function()
		load()
		addLab()
		local UPGRADER = 901
		game.add(UPGRADER, { defID = ADVANCED_CONSTRUCTOR, team = 0, x = 1400, z = Z, commands = 1, isWorking = true })
		game.units[UPGRADER].orders = { { cmdID = -ADVANCED_MEX, params = { 1300, 50, Z } } }
		ai.NoticeUpgrade(0, UPGRADER, ADVANCED_MEX)
		game.resources[0].metal.stock, ai.teams[0].metalStock = 10, 10
		assert.is_false(ai.MayOrderArmy(0, LAB))
		game.remove(LAB_ID, ENEMY)
		run(15)
		assert.is_nil(ai.techers[0])
		assert.is_true(ai.MayOrderArmy(0, LAB))
	end)

	it("is none when it is given back, and takes nobody else's factory", function()
		load()
		addLab(true)
		ai.LeaveCooperation(0)
		assert.is_nil(ai.techers[0])
		assert.is_false(ai.IsOldFactory(1, 0))
		assert.is_false(ai.ReclaimOldFactory(210, CONSTRUCTOR, 2))
	end)
end)

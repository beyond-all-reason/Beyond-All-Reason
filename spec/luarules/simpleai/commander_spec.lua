-- luarules/simpleai/commander.lua: what a commander knows of its enemies, and how long it takes to answer them.
-- spec/luarules/gadgets/ai_simpleai_spec.lua tests what it does without a delay in whole turns.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local COMMANDER, TANK, PLANE = SimpleAISupport.COMMANDER, SimpleAISupport.TANK, SimpleAISupport.PLANE
local TURRET, MEX = SimpleAISupport.TURRET, SimpleAISupport.MEX
local STOP, INSERT, MOVE, DGUN, OPT_ALT, OPT_SHIFT = 0, 1, 10, 105, 128, 32
local COM, ENEMY = 1, 9 -- unitIDs
local REACT = { easy = 90, normal = 45, hard = 15 }

describe("SimpleAI's commander", function()
	local game ---@type SimpleAISpecGame
	local units ---@type table<integer, table>
	local ai ---@type SimpleAIContext
	local com ---@type table
	local enemy ---@type table
	local doing ---@type number[][] orders in the commander's queue
	local delayRoll ---@type integer percent of react
	local delayRolls ---@type integer number of these draws
	local energy, energyStorage ---@type number, number

	-- The commander is at its home at 4000, 4000, with two buildings west of it. The enemy is east of it.
	---@param level string? without one it answers at once, which no level does
	---@param setup table?
	local function load(level, setup)
		com = { defID = COMMANDER, team = 0, x = 4000, z = 4000, health = 100 }
		enemy = { defID = TANK, team = 1, x = 4200, z = 4000, seenBy = { [0] = "los" } }
		units = { [COM] = com, [ENEMY] = enemy }
		units[3] = { defID = MEX, team = 0, x = 3950, z = 4000 }
		units[4] = { defID = MEX, team = 0, x = 3850, z = 4000 }
		doing, delayRoll, delayRolls, energy, energyStorage = {}, 100, 0, 2000, 3000
		local pick = 0 ---@type number
		local world = {
			teams = { [0] = "SimpleAI", [1] = "" },
			teamKeys = { [0] = { simpleai_level = level } },
			dials = not level and { react = 0 } or nil,
			unitDefs = SimpleAISupport.UNIT_DEFS,
			metalSpots = {},
			units = units,
			random = function(low, high)
				if low == 70 and high == 130 then
					delayRolls = delayRolls + 1
					return delayRoll
				elseif low == 1 and high > 2 then -- picks from a list go through it in order
					pick = pick % high + 1
					return pick
				end
				return low -- each hit is answered with a step aside
			end,
			spring = {
				GetTeamResources = function()
					return energy, energyStorage, 0, 0, 0
				end,
				GetUnitCurrentCommand = function(_, index)
					local order = doing[index or 1]
					return order and order[1], 0, 1, unpack(order or {}, 2)
				end,
			},
		}
		for name, value in pairs(setup or {}) do
			world[name] = value
		end
		game = SimpleAISupport.load(world)
		ai = game.ai --[[@as SimpleAIContext]]
		game.gadget:Initialize()
	end

	-- A hit by a tank that does not reach further than the d-gun is no reason to leave.
	local function shortenTankRange()
		ai.maxWeaponRange[TANK] = 200
	end

	-- One look of the commander around itself.
	---@return { [1]: integer, [2]: number[], [3]: any }[] orders
	local function pass(frame)
		game.orders, game.frame, ai.slotFrame = {}, frame, frame
		ai.CareForCommander(COM, 0)
		local orders = {}
		for i, order in ipairs(game.orders) do
			orders[i] = { order.cmdID, order.params, order.options }
		end
		return orders
	end

	-- Looks in every frame, which the game does in every 15th, and gives the frames in which the order came.
	local function framesOf(cmdID, first, last)
		local frames = {}
		for frame = first, last do
			for _, order in ipairs(pass(frame)) do
				if order[1] == cmdID and order[3] ~= OPT_SHIFT then
					frames[#frames + 1] = frame
				end
			end
		end
		return frames
	end

	local function hit(health)
		com.health, com.attacker = health, ENEMY
	end

	local function shotAndBack(target)
		return { { DGUN, { target }, 0 }, { MOVE, { com.x, 0, com.z }, OPT_SHIFT } }
	end

	local function moveTo(x)
		return { { MOVE, { x, 50, 4000 }, 0 } }
	end

	-- Of armed units in the cell of the place.
	local function know(x, z, threat)
		SimpleAISupport.know(ai, ai.CellAt(x, z), { mobile = threat })
	end

	local STEP = { { INSERT, { 0, MOVE, 0, 4000, 50, 4120 }, OPT_ALT } }
	local SEES_ALL = { seesAll = { [0] = true } }

	describe("cloaks", function()
		-- Whether it is cloaked after a look, and how many orders that took. Its d-gun needs 600 energy.
		local function look()
			game.orders = {}
			ai.CloakCommander(COM, 0)
			local rulesParams = com.rulesParams or {}
			return rulesParams.wantcloak == 1, #game.orders
		end

		local function loadRetreat(stock)
			load()
			ai.DgunEnergy = function(teamID)
				return teamID == 0 and 600 or 0
			end
			enemy.x, ai.commanderRetreats[COM], energy = 4900, true, stock
		end

		it("while it retreats and an enemy is near, not a healthy one beside an enemy", function()
			loadRetreat(9000)
			ai.commanderRetreats[COM] = nil
			assert.are.same({ false, 0 }, { look() })
			ai.commanderRetreats[COM] = true
			assert.are.same({ true, 1 }, { look() })
			assert.are.same({ true, 0 }, { look() }) -- the same order again changes nothing
			ai.commanderRetreats[COM] = nil
			assert.are.same({ false, 1 }, { look() })
			assert.are.same({ false, 0 }, { look() })
		end)

		it("within 1000 of an enemy", function()
			for x, isCloaked in pairs({ [5000] = true, [5001] = false }) do
				loadRetreat(9000)
				enemy.x = x
				assert.are.equal(isCloaked, (look()))
			end
		end)

		it("with 1000 energy besides that for its d-gun, or 5000 while it walks", function()
			for _, case in ipairs({
				{ 1599, {}, false },
				{ 1600, {}, true },
				{ 5599, { { MOVE, 3000, 0, 4000 } }, false },
				{ 5600, { { MOVE, 3000, 0, 4000 } }, true },
			}) do
				loadRetreat(case[1])
				doing = case[2]
				assert.are.equal(case[3], (look()))
			end
		end)

		it("until half of that is used up", function()
			loadRetreat(1600)
			look()
			energy = 1100
			assert.are.same({ true, 0 }, { look() })
			energy = 1099
			assert.are.same({ false, 1 }, { look() })
			energy = 1599
			assert.are.same({ false, 0 }, { look() })
		end)

		it("no longer when it was cloaked before SimpleAI played it", function()
			load()
			com.rulesParams = { wantcloak = 1 }
			assert.are.same({ false, 1 }, { look() })
		end)
	end)

	describe("that does not see all", function()
		-- By how its side sees the enemy.
		for sight, case in pairs({
			los = { shot = true, answer = STEP, refuge = 3950, cloak = 1 },
			radar = { shot = true, answer = STEP, refuge = 3950, cloak = 1 },
			dot = { shot = false, answer = moveTo(3850), refuge = 3850, cloak = 1 }, -- its range counts as 400
			unseen = { shot = false, answer = {}, cloak = 0 },
		}) do
			local seenBy = { [0] = sight ~= "unseen" and sight or nil }

			it("shoots only what it knows as a target: " .. sight, function()
				load()
				enemy.seenBy = seenBy
				assert.are.same(case.shot and shotAndBack(ENEMY) or {}, pass(0))
			end)

			it("steps aside only for an attacker of a type that it knows: " .. sight, function()
				load()
				shortenTankRange()
				enemy.seenBy, enemy.x = seenBy, 4500
				pass(0)
				hit(90)
				assert.are.same(case.answer, pass(15))
			end)

			for reason, attack in pairs({ ["its attacker"] = true, ["the nearest enemy"] = false }) do
				it("retreats only from " .. reason .. " that it knows of: " .. sight, function()
					load()
					enemy.seenBy, enemy.x = seenBy, 4500
					if attack then
						pass(0)
						hit(49)
					end
					com.health = 49
					assert.are.same(case.refuge and moveTo(case.refuge) or {}, pass(15))
				end)
			end

			it("cloaks only near an enemy that it knows of: " .. sight, function()
				load()
				enemy.seenBy, enemy.x, energy, ai.commanderRetreats[COM] = seenBy, 4900, 9000, true
				ai.CloakCommander(COM, 0)
				assert.are.equal(case.cloak, #game.orders)
			end)

			it("ends the pursuit of a target that it does not know any more: " .. sight, function()
				load()
				doing = { { -MEX, 4100, 0, 4000, 1 } }
				assert.are.equal(DGUN, assert(pass(0)[1])[1])
				doing = { { DGUN, ENEMY } }
				enemy.seenBy, enemy.x = seenBy, 4280
				local build = { -MEX, { 4100, 0, 4000, 1 }, OPT_SHIFT }
				assert.are.same(case.shot and {} or { { STOP, { 0 }, 0 }, build }, pass(15))
			end)
		end

		it("leaves an aircraft that is only a dot, and asks for anti-air when it knows the type", function()
			load()
			enemy.defID, enemy.x = PLANE, 4600
			for turn, case in ipairs({ { "dot", moveTo(3950), 0 }, { nil, {}, 0 }, { "los", {}, 1 } }) do
				ai.ForgetUnit(COM, 0)
				com.health, enemy.seenBy = 100, { [0] = case[1] }
				ai.antiAirWanted[0] = 0
				pass(1000 * turn)
				ai.antiAirWanted[0] = 0
				hit(90)
				assert.are.same(case[2], pass(1000 * turn + 15))
				assert.are.equal(case[3], ai.antiAirWanted[0])
			end
		end)

		it("orders one shot at a time, however many targets there are and however much energy", function()
			load()
			for unitID = 21, 23 do
				units[unitID] = { defID = TANK, team = 1, x = 4230, z = 4000, seenBy = { [0] = "los" } }
			end
			assert.are.same(shotAndBack(ENEMY), pass(0))
		end)

		for name, case in pairs({
			["back from a turret that hit it and is out of sight"] = { defID = TURRET, attacks = true, returns = true },
			["not back from a turret that hit it"] = { defID = TURRET, attacks = true, sight = "radar" },
			["back while an armed enemy near the start is out of sight"] = { x = 4500, returns = true },
			["back while a dot is near the start"] = { x = 4500, sight = "dot", returns = true },
			["not back while an armed enemy is in sight near the start"] = { x = 4500, sight = "los" },
		}) do
			it("moves its home " .. name, function()
				load()
				ai.commanderHome[0] = { x = 2000, z = 4000 }
				enemy.defID, enemy.x, enemy.seenBy = case.defID or TANK, case.x or 6000, { [0] = case.sight }
				com.attacker = case.attacks and ENEMY or nil
				pass(0)
				assert.are.equal(case.returns or false, ai.commanderHome[0] == ai.commanderStart[0])
			end)
		end

		it("orders and draws the same with an enemy that nobody sees as without one", function()
			local results = {}
			for i, isThere in ipairs({ true, false }) do
				load("normal")
				enemy.seenBy, com.attacker = nil, ENEMY
				units[ENEMY] = isThere and enemy or nil
				results[i] = {}
				for frame = 0, 600, 15 do
					com.health = 100 - frame / 10
					table.insert(results[i], pass(frame))
				end
				table.insert(results[i], delayRolls)
			end
			assert.are.same(results[2], results[1])
		end)

		it("goes on when its target is gone, in each way a target can go", function()
			for _, go in ipairs({
				function()
					enemy.seenBy = nil
				end,
				function()
					units[ENEMY] = nil
				end,
			}) do
				load("normal")
				framesOf(DGUN, 0, 30)
				doing = { { DGUN, ENEMY } }
				go()
				assert.are.same({ { STOP, { 0 }, 0 } }, pass(31))
				doing = {}
				assert.are.same({}, pass(32))
			end
		end)
	end)

	describe("that sees all", function()
		it("knows of the unseen enemies too, and answers them as it answers seen ones", function()
			load(nil, SEES_ALL)
			enemy.seenBy, enemy.x = nil, 4500
			energy, ai.commanderRetreats[COM] = 9000, true
			ai.CloakCommander(COM, 0)
			assert.are.equal(1, assert(game.orders[1]).params[1])
			energy, ai.commanderRetreats[COM] = 2000, nil
			pass(0)
			hit(90)
			assert.are.same(moveTo(3950), pass(15)) -- away from an attacker that reaches further
			ai.ForgetUnit(COM, 0)
			shortenTankRange()
			com.health = 100
			pass(1000)
			hit(90)
			assert.are.same(STEP, pass(1015))
		end)

		it("ends the order for a shot at a dead target like any other team", function()
			load(nil, SEES_ALL)
			doing, units[ENEMY] = { { DGUN, ENEMY } }, nil
			assert.are.same({ { STOP, { 0 }, 0 } }, pass(0))
		end)
	end)

	describe("takes its time", function()
		for level, react in pairs(REACT) do
			for _, roll in ipairs({ 70, 130 }) do
				local delay = math.ceil(react * roll / 100)
				local name = (" after %d frames, on level %s"):format(delay, level)

				it("to shoot a target in its range" .. name, function()
					load(level)
					delayRoll, enemy.x = roll, 4251
					assert.are.same({}, framesOf(DGUN, 0, 300)) -- in sight all the time
					enemy.x = 4250
					assert.are.equal(301 + delay, framesOf(DGUN, 301, 700)[1])
				end)

				it("to step aside after a hit" .. name, function()
					load(level)
					shortenTankRange()
					delayRoll, enemy.x = roll, 4500
					pass(0)
					for frame = 1, delay do
						hit(100 - frame / 10) -- later hits do not put it off
						assert.are.same({}, pass(frame))
					end
					assert.are.same(STEP, pass(1 + delay))
				end)

				it("to retreat after a hit" .. name, function()
					load(level)
					delayRoll, enemy.x = roll, 4500
					pass(0)
					hit(90)
					pass(1)
					hit(49) -- while the answer to the first one is due
					assert.are.same({ 2 + delay }, framesOf(MOVE, 2, 2 + 2 * delay))
				end)
			end

			it("between two shots, on level " .. level, function()
				load(level)
				assert.are.same({ react, 3 * react, 5 * react }, framesOf(DGUN, 0, 7 * react - 1))
			end)
		end

		it("for each target on its own, from when it came into range", function()
			load("normal")
			local second = { defID = TANK, team = 1, x = 4300, z = 4000, seenBy = { [0] = "los" } }
			units[10] = second
			assert.are.same({}, framesOf(DGUN, 0, 19))
			second.x = 4100 -- the nearest one from now on
			assert.are.same({ 65 }, framesOf(DGUN, 20, 100))
			assert.are.equal(2, delayRolls) -- none for the own buildings next to it
		end)

		it("from when a target came into range, also behind a nearer one", function()
			load("normal")
			units[10] = { defID = TANK, team = 1, x = 4100, z = 4000, seenBy = { [0] = "los" } }
			framesOf(DGUN, 0, 40)
			units[10] = nil
			assert.are.same({ 45 }, framesOf(DGUN, 41, 100))
		end)

		it("again for a target that left the range", function()
			load("normal")
			framesOf(DGUN, 0, 40)
			enemy.x = 4260
			pass(41)
			enemy.x = 4200
			assert.are.same({ 87 }, framesOf(DGUN, 42, 120))
		end)

		it("and lets a shot come before anything else until the next one", function()
			load("normal")
			com.attacker = ENEMY
			assert.are.same({ 45 }, framesOf(DGUN, 0, 45))
			doing = { { DGUN, ENEMY } }
			for frame = 46, 134 do
				com.health = 100 - frame / 2
				assert.are.same({}, pass(frame))
			end
			assert.are.same({ DGUN, { ENEMY }, 0 }, pass(135)[1])
		end)

		for name, target in pairs({
			["out of sight"] = { x = 4200 },
			["out of its reach"] = { x = 4301, sight = "los" },
		}) do
			it("but not over a target that is " .. name .. " while the next one waits", function()
				load("normal")
				framesOf(DGUN, 0, 45)
				doing = { { DGUN, ENEMY } }
				enemy.x, enemy.seenBy = target.x, { [0] = target.sight }
				units[10] = { defID = TANK, team = 1, x = 4100, z = 4000, seenBy = { [0] = "los" } }
				assert.are.same({ { STOP, { 0 }, 0 } }, pass(46))
			end)
		end

		describe("with a d-gun of a range of its own", function()
			local function loadDgun(range, enemyX)
				load("normal")
				ai.SimpleManualFireDefs[COMMANDER] = { range, 1, true, false, 50, 500 }
				enemy.x = enemyX
			end

			it("shoots at what that reaches, at 250 without one", function()
				for _, case in ipairs({
					{ 262, 4261, { 45 } },
					{ 262, 4263, {} },
					{ 300, 4299, { 45 } },
					{ 200, 4201, {} },
				}) do
					loadDgun(case[1], case[2])
					assert.are.same(case[3], framesOf(DGUN, 0, 60), case[1] .. " " .. case[2])
				end
				for x, frames in pairs({ [4249] = { 45 }, [4251] = {} }) do
					load("normal")
					enemy.x = x
					assert.are.same(frames, framesOf(DGUN, 0, 60))
				end
			end)

			it("ends a shot at what is 50 beyond that", function()
				for x, orders in pairs({ [4311] = {}, [4313] = { { STOP, { 0 }, 0 } } }) do
					loadDgun(262, x)
					doing = { { DGUN, ENEMY } }
					assert.are.same(orders, pass(0))
				end
			end)

			it("leaves only an attacker that shoots further", function()
				for range, cmdID in pairs({ [250] = MOVE, [262] = INSERT }) do
					loadDgun(range, 4280)
					ai.maxWeaponRange[TANK] = 260
					pass(0)
					hit(90)
					assert.are.equal(1, #framesOf(cmdID, 1, 60), range)
				end
			end)
		end)

		for name, case in pairs({
			["does not step aside while it can pay"] = { health = 90, cmdID = INSERT, energy = 500 },
			["does not retreat while it can pay"] = { health = 49, cmdID = MOVE, energy = 500 },
			["leaves at once when it cannot"] = { health = 90, cmdID = MOVE, energy = 499, frame = 46 },
		}) do
			it("and " .. name .. " during a shot", function()
				load("normal")
				ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 50, 500 }
				framesOf(DGUN, 0, 45)
				doing, energy = { { DGUN, ENEMY } }, case.energy
				hit(case.health)
				assert.are.equal(case.frame, framesOf(case.cmdID, 46, 134)[1])
			end)
		end

		it("and answers an attacker that it still knows of then", function()
			load("normal")
			enemy.x = 4500
			pass(0)
			hit(90)
			pass(1)
			enemy.seenBy = nil
			assert.are.same({}, framesOf(INSERT, 2, 200))
		end)

		it("to retreat after a hit also when the loss of an ally makes it careful since", function()
			load("normal", { modOptions = { deathmode = "com" } })
			shortenTankRange()
			enemy.x, ai.allyCommanders[0] = 4500, 2
			pass(0)
			hit(70)
			pass(1)
			ai.allyCommanders[0] = 1
			assert.are.same({ 46 }, framesOf(MOVE, 2, 60))
		end)

		it("but not to come back from a pursuit in a retreat", function()
			load("normal")
			enemy.x, com.health = 4500, 49
			assert.are.same(moveTo(3950), pass(0))
			enemy.x, doing = 4280, { { DGUN, ENEMY } }
			hit(48)
			assert.are.same(moveTo(3950), pass(15))
		end)

		it("like a hard team when it joined during the game", function()
			load("easy", { teams = { [0] = false, [1] = "" } })
			ai.AdoptTeam(0)
			ai.CountUnits()
			assert.are.same({ 15, 45 }, framesOf(DGUN, 0, 60))
		end)

		it("from the start when another commander gets its ID", function()
			load("normal")
			shortenTankRange()
			framesOf(DGUN, 0, 50) -- the first shot was at 45
			hit(90)
			pass(51)
			ai.ForgetUnit(COM, 0)
			for _, state in ipairs({ ai.dgunFrom, ai.nextShot, ai.hitUntil }) do
				assert.is_nil(state[COM])
			end
			assert.are.same({ 105 }, framesOf(DGUN, 60, 140))
			enemy.x = 4500
			assert.are.same({}, framesOf(INSERT, 141, 300))
		end)
	end)

	-- Its shot costs 500 of energy.
	describe("without the energy for its shot", function()
		local function loadPoor(level, setup)
			load(level, setup)
			ai.SimpleManualFireDefs[COMMANDER] = { 250, 1, true, false, 50, 500 }
			energy = 499
		end

		it("walks away from an armed enemy in its range, after its delay, and comes back to its home", function()
			loadPoor("normal")
			for frame = 0, 44 do
				assert.are.same({}, pass(frame))
			end
			assert.are.same(moveTo(3500), pass(45))
			assert.are.equal(ai.commanderStart[0], ai.commanderHome[0])
			doing = { { MOVE, 3500, 50, 4000 } }
			assert.are.same({}, pass(46)) -- it is on its way
			doing, com.x, enemy.x = {}, 3500, 3700
			assert.are.same(moveTo(3000), pass(47)) -- the enemy came after it
		end)

		it("does so instead of an order for a shot that it could pay before", function()
			loadPoor()
			doing = { { DGUN, ENEMY } }
			assert.are.same(moveTo(3500), pass(0))
		end)

		it("does so when it is hurt, and stays there", function()
			loadPoor()
			com.health = 49
			pass(0)
			doing = { { -MEX, 4100, 0, 4000, 1 } }
			assert.are.same(moveTo(3500), pass(15)) -- without another hit
			assert.are.equal(3500, ai.commanderHome[0].x)
		end)

		it("walks away from the armed one behind an unarmed one, from the nearest of several", function()
			loadPoor()
			enemy.defID, enemy.x = MEX, 4050
			assert.are.same({}, pass(0))
			units[10] = { defID = TANK, team = 1, x = 4000, z = 4200, seenBy = { [0] = "los" } }
			assert.are.same({ { MOVE, { 4000, 50, 3500 }, 0 } }, pass(15))
			enemy.defID = TANK
			assert.are.same(moveTo(3500), pass(30))
		end)

		for name, case in pairs({
			["an aircraft"] = { defID = PLANE, sight = "los" },
			["a dot"] = { defID = TANK, sight = "dot" },
			["an enemy that it does not see"] = { defID = TANK },
		}) do
			it("stays next to " .. name, function()
				loadPoor()
				enemy.defID, enemy.seenBy = case.defID, { [0] = case.sight }
				assert.are.same({}, pass(0))
			end)
		end

		it("shoots neither when its team sees all, and gets no energy for it", function()
			loadPoor(nil, SEES_ALL)
			assert.are.same(moveTo(3500), pass(0))
		end)
	end)

	-- A base is lost when the known enemies are 1000 stronger than the army at home, here from 1501 on.
	describe("in a lost base", function()
		-- An extractor stands far away at 1000, 4000. The base of an ally is at 4000, 7000.
		local function loadLost(threat, level, setup)
			local world = {
				teams = { [0] = "SimpleAI", [1] = "", [2] = "" },
				allyTeams = { [2] = 0 },
				startPositions = { [2] = { x = 4000, z = 7000 } },
			}
			load(level, table.merge(world, setup or {}))
			units[ENEMY] = nil
			units[5] = { defID = MEX, team = 0, x = 1000, z = 4000 }
			local army = { home = { threat = 500 } } ---@type any
			ai.armies[0] = army
			know(4000, 4000, threat)
		end
		local GO_TO_EXTRACTOR, GO_TO_ALLY = moveTo(1000), { { MOVE, { 4000, 50, 7000 }, 0 } }

		it("leaves for the nearest place without enemies, which is its new home, before anything hits it", function()
			loadLost(1501)
			assert.are.same(GO_TO_EXTRACTOR, pass(0)) -- as far away as the ally, but the first one
			assert.are.equal(1000, ai.commanderHome[0].x)
			assert.are.same({}, pass(149)) -- it decides again every five seconds
			assert.are.same(GO_TO_EXTRACTOR, pass(150))
			com.x = 1000
			assert.are.same({}, pass(300))
			assert.are.equal(1000, ai.commanderHome[0].x)
			know(4000, 4000, 0)
			pass(315)
			assert.are.equal(ai.commanderStart[0], ai.commanderHome[0])
		end)

		it("stays while the enemies are no stronger than that", function()
			loadLost(1500)
			assert.are.same({}, pass(0))
		end)

		it("takes its time", function()
			loadLost(1501, "normal")
			local frames = framesOf(MOVE, 0, 60)
			assert.are.same({ 45 }, frames)
		end)

		for name, case in pairs({
			["to an ally when enemies are at its own buildings"] = { order = GO_TO_ALLY },
			["nowhere when the ally is dead"] = {
				order = {},
				change = function()
					game.deadTeams[2] = true
				end,
			},
			["nowhere when more than half as many enemies are at the ally"] = {
				order = {},
				change = function()
					know(4000, 7000, 751)
				end,
			},
			["to an ally with fewer enemies"] = {
				order = GO_TO_ALLY,
				change = function()
					know(4000, 7000, 750)
				end,
			},
			["nowhere across the water"] = {
				order = {},
				setup = {
					groundHeight = function(_, z)
						return z > 5000 and z < 6000 and -100 or 50
					end,
				},
			},
			["not past a known enemy"] = {
				order = {},
				change = function()
					units[ENEMY] = { defID = TANK, team = 1, x = 4000, z = 4450, seenBy = { [0] = "los" } }
				end,
			},
		}) do
			it("goes " .. name, function()
				loadLost(1501, nil, case.setup)
				know(1000, 4000, 2000)
				if case.change then
					case.change()
				end
				assert.are.same(case.order, pass(0))
			end)
		end
	end)

	describe("that is hit from where it cannot reach", function()
		local GO_TO_ARMY = moveTo(3000)

		-- The army gathers at 3000, 4000. The tank is at 4500 with a range of 300.
		local function loadHit(health, change, setup)
			load(nil, setup)
			enemy.x = 4500
			local army = { home = { threat = 500 }, rally = { x = 3000, z = 4000 } } ---@type any
			ai.armies[0] = army
			if change then
				change(army)
			end
			pass(0)
			hit(health)
		end

		for name, case in pairs({
			["to its army"] = { order = GO_TO_ARMY },
			["to its army when hurt"] = { health = 49, order = GO_TO_ARMY },
			["to its army, away from an attacker that nobody sees"] = { unseen = true, order = GO_TO_ARMY },
			["nowhere without an army, for an attacker that nobody sees"] = {
				unseen = true,
				order = {},
				change = function()
					ai.armies[0], com.x = nil, 6000 -- not even home
				end,
			},
			["to a refuge without an army"] = {
				order = moveTo(3950),
				change = function()
					ai.armies[0] = nil
				end,
			},
			["to a refuge when nobody is with the army"] = {
				order = moveTo(3950),
				change = function(army)
					army.home.threat = 0
				end,
			},
			["to a refuge when the enemies known at the army are as strong"] = {
				order = moveTo(3950),
				change = function()
					know(3000, 4000, 500)
				end,
			},
			["to a refuge when the army is behind the attacker"] = {
				order = moveTo(3950),
				change = function(army)
					army.rally.x = 5500
				end,
			},
			["to a refuge when the attacker reaches the army"] = {
				order = moveTo(3500), -- a step, as it reaches the buildings too
				change = function(army)
					army.rally.x, ai.maxWeaponRange[TANK] = 3400, 900
				end,
			},
			["to a refuge when it is with the army"] = {
				order = moveTo(3950),
				change = function(army)
					army.rally.x = 3500
				end,
			},
			["aside when it reaches further than its attacker"] = { order = STEP, change = shortenTankRange },
			["aside when its attacker is in its range, but no target"] = {
				order = STEP,
				change = function()
					ai.dgunImmune[TANK], enemy.x = true, 4250
				end,
			},
		}) do
			it("goes " .. name, function()
				loadHit(case.health or 90, case.change)
				enemy.seenBy = not case.unseen and enemy.seenBy or nil
				local home = ai.commanderHome[0]
				assert.are.same(case.order, pass(15))
				assert.are.equal(home, ai.commanderHome[0])
			end)
		end

		it("goes on with its work when an unseen enemy hits it at its army", function()
			loadHit(90, function(army)
				army.rally.x = 3500
			end)
			enemy.seenBy = nil
			assert.are.same({}, pass(15))
		end)

		it("goes home without a direction when it is hurt, far from there and without an army", function()
			loadHit(49, function()
				ai.armies[0], com.x = nil, 6000
			end)
			enemy.seenBy = nil
			assert.are.same(moveTo(4000), pass(15))
		end)

		it("does not decide again within five seconds", function()
			loadHit(90)
			assert.are.same(GO_TO_ARMY, pass(15))
			for frame = 30, 150, 15 do
				hit(90 - frame / 15)
				assert.are.same({}, pass(frame))
			end
			hit(70)
			assert.are.same(GO_TO_ARMY, pass(165))
		end)

		it("goes to the refuge where the fewest enemies are known, however many are near the others", function()
			loadHit(90, function()
				ai.armies[0] = nil
				units[5] = { defID = MEX, team = 0, x = 2600, z = 4000 }
				know(4300, 4000, 100)
			end)
			assert.are.same(moveTo(2600), pass(15))
		end)

		it("goes to a refuge from an attacker that only a team with full sight knows", function()
			loadHit(90, function()
				ai.armies[0] = nil
			end, SEES_ALL)
			enemy.seenBy = nil
			assert.are.same(moveTo(3950), pass(15))
		end)
	end)
end)

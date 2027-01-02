-- luarules/simpleai/repair.lua, waves.lua and wrecks.lua: damaged units in a fight, the wave that waits for its repair where it
-- won, and the resurrection bot that goes with it.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, FACTORY, NANO = SimpleAISupport.TANK, SimpleAISupport.FACTORY, SimpleAISupport.NANO_TURRET
local BOT, WRECK = SimpleAISupport.RESURRECTOR, SimpleAISupport.WRECK
local MOVE, REPAIR, RECLAIM = 10, 40, 90
local TURN = 15
-- x of the base and of the wave, all at a z of 2000. Halfway is 3900, and 500 behind the wave 5300.
local BASE, WAVE, POINT, REAR, TARGET, Z = 2000, 5800, 3900, 5300, 7000, 2000
local PLANT, TURRET, FIRST, SECOND = 1, 2, 3, 4

describe("SimpleAI's units that are hurt in a fight", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local group ---@type any the wave
	local targetX ---@type number of the best target

	local DIALS = table.merge(SimpleAISupport.ROUND_6_OFF, {
		mend = 0.5,
		contact = 1,
		leave = 0.1,
		fieldMend = 0.8,
		menders = 2,
		botRange = 0,
		scout = math.huge,
		regroup = 0,
		lines = 0,
		pace = 0,
		flank = 0,
		route = 0,
		fallback = 0,
		guard = 0,
		memory = 0,
		front = 1,
	})

	local function turns(count)
		game.run(game.frame, game.frame + (count or 1) * TURN - 1)
		game.frame = game.frame + 1
	end

	local function put(x)
		for unitID = 12, 15 do
			units[unitID].x = x
		end
	end

	local function hurt(health)
		for unitID = 12, 15 do
			units[unitID].health = health
		end
	end

	-- What the last scan saw beside the wave.
	local function meet(strength)
		local facts = { mobile = strength, mobileX = WAVE, mobileZ = Z + 400, mobileAt = game.frame }
		SimpleAISupport.know(ai, ai.CellAt(WAVE, Z + 400), facts)
		ai.viewOf[0].scannedAt = game.frame
	end

	-- Four tanks at the attack, and two bots that only repair.
	---@param setup table?
	local function load(dials, setup, bots)
		targetX = TARGET
		units = {
			[PLANT] = { defID = FACTORY, team = 0, x = BASE, z = Z, queue = 5 },
			[TURRET] = { defID = NANO, team = 0, x = BASE + 200, z = Z },
		}
		for unitID = FIRST, FIRST + (bots or 2) - 1 do
			units[unitID] = { defID = BOT, team = 0, x = BASE + 200, z = Z - 200 }
		end
		for unitID = 11, 15 do
			units[unitID] = { defID = TANK, team = 0, x = BASE + 600, z = Z }
		end
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = SimpleAISupport.ADVANCED_DEFS,
			metalSpots = {},
			units = units,
			dials = table.merge(DIALS, dials or {}),
			random = function(low, high)
				return math.floor((low + high) / 2)
			end,
			afterFile = {
				["sight.lua"] = function(context)
					context.StepScan = function() end
				end,
				["targets.lua"] = function(context)
					context.BestTarget = function()
						return targetX, Z, context.CellAt(targetX, Z)
					end
				end,
				["economy.lua"] = function(context)
					context.MendersWanted = function()
						return math.max(bots or 2, 2)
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
		ai.commanderStart[0] = ai.commanderHome[0]
		SimpleAISupport.know(ai, ai.CellAt(TARGET, Z), { fixed = 1, worth = 1, x = TARGET, z = Z })
		game.frame = 0
		turns(3)
		put(WAVE)
		turns(3)
		group = ai.armies[0].waves[1]
		assert.are.equal("attack", group.state)
	end

	-- Where the last order to walk leads the unit.
	local function walkOf(unitID)
		local orders = assert(units[unitID].orders)
		return orders[1] and orders[1].cmdID == MOVE and math.floor(orders[1].params[1] + 0.5) or nil
	end

	-- Which one of the bots goes with the wave, and the other one, once both have arrived.
	local function sendBots()
		turns(25)
		local follower = ai.armies[0].follower
		local other = FIRST + SECOND - follower
		assert.are.same({ REAR, POINT }, { walkOf(follower), walkOf(other) })
		for unitID, x in pairs({ [follower] = REAR, [other] = POINT }) do
			units[unitID].x, units[unitID].z = x, Z
			units[unitID].commands = units[unitID].commands - 1
		end
		turns(2)
		return follower, other
	end

	it("leave it only below the dial for that, and below the usual one once it is over", function()
		for name, case in pairs({
			["40% in contact"] = { health = 40, mobile = 200 },
			["39% in contact"] = { health = 39, mobile = 200, isAway = true },
			["40% with nobody near"] = { health = 40, mobile = 0, isAway = true },
			["69% in contact, without the dial"] = { health = 69, mobile = 200, mendInFight = 1, isAway = true },
			["of a higher dial than the usual one"] = { health = 75, mobile = 200, mendInFight = 0.9 },
		}) do
			load({ mend = 0.7, fieldMend = 0, mendInFight = case.mendInFight or 0.4 })
			meet(case.mobile)
			turns()
			assert.are.equal(case.mobile > 0, group.isInContact)
			units[12].health = case.health
			turns()
			assert.are.equal(case.isAway or false, ai.inRepair[12] ~= nil, name)
		end
	end)

	it("have a bot behind them, while the other one stays at the forward point", function()
		load()
		local follower, other = sendBots()
		assert.is_true(ai.forwardPoints[0].isStaffed)
		put(WAVE + 600)
		turns(8) -- its look takes up to six
		assert.are.same({ REAR + 600, nil }, { walkOf(follower), walkOf(other) })
		ai.danger[0][1] = { x = REAR + 1300, z = Z, ends = math.huge } -- 700 from there
		turns(8)
		assert.are.equal(POINT, walkOf(follower))
		ai.levelOf[0].cover = 1
		ai.viewOf[0].cover[ai.CellAt(REAR + 600, Z)] = 300 -- the group itself
		units[follower].x, units[follower].z, units[follower].commands = POINT, Z, 1
		turns(40)
		assert.are.equal(REAR + 600, walkOf(follower))

		for name, case in pairs({ ["without the dial"] = { dials = { fieldMend = 0 } }, ["one bot"] = { bots = 1 } }) do
			load(case.dials, nil, case.bots)
			turns(25)
			assert.is_nil(ai.armies[0].follower, name)
			assert.are.equal(POINT, walkOf(FIRST), name)
		end
	end)

	it("have both at the forward point while no bot gets to the place behind them", function()
		load()
		ai.LogFailure(0, BOT, REAR, Z, "reach")
		turns(25)
		assert.is_not_nil(ai.armies[0].follower)
		assert.are.same({ POINT, POINT }, { walkOf(FIRST), walkOf(SECOND) })
	end)

	it("have only one of three bots behind them", function()
		load({ menders = 3 }, nil, 3)
		turns(25)
		assert.are.same({ POINT, REAR, POINT }, { walkOf(FIRST), walkOf(SECOND), walkOf(SECOND + 1) })
	end)

	it("have a bot at the forward point when the other one is lost", function()
		load()
		local follower, other = sendBots() ---@type any, any
		ai.ForgetUnit(other, 0)
		units[other] = nil
		turns(8)
		assert.are.equal(POINT, walkOf(follower))
	end)

	describe("and won it", function()
		-- They meet somebody, who is gone one turn later.
		local function win(health)
			meet(200)
			turns()
			hurt(health)
			meet(0)
			turns()
		end

		it("wait for the bot, all of them, until they are healed, and go on", function()
			load()
			local follower, other = sendBots()
			win(30)
			assert.are.same({ "hold", WAVE }, { group.state, group.goal.x })
			assert.is_true(ai.WaitingGroup(0) == group)
			turns(8)
			for unitID, x in pairs({ [follower] = WAVE, [other] = POINT }) do
				local order = units[unitID].orders[1] -- the wave is 500 away
				assert.are.same({ REPAIR, x }, { order.cmdID, order.params[1] })
			end
			assert.are.same({}, ai.inRepair)
			hurt(94)
			turns()
			assert.are.equal("hold", group.state)
			hurt(95)
			targetX = 3000 -- they keep the one that they had
			turns()
			assert.are.same({ "attack", TARGET }, { group.state, group.goal.x })
			assert.is_nil(ai.WaitingGroup(0))
		end)

		it("wait for 20 seconds at most, and not while somebody comes", function()
			load()
			sendBots()
			win(60)
			turns(600 / TURN - 1)
			assert.are.equal("hold", group.state)
			turns()
			assert.are.equal("attack", group.state)

			load()
			sendBots()
			win(60)
			meet(200)
			turns()
			assert.are.same({ "attack", Z + 400 }, { group.state, group.target.z })
		end)

		it("do not wait when they are well, when no bot is near or without the dial", function()
			for name, case in pairs({
				["hurt"] = { health = 79, waits = true },
				["well"] = { health = 80 },
				["a bot 1,400 away"] = { health = 60, x = WAVE - 1400, waits = true },
				["a bot further away"] = { health = 60, x = WAVE - 1401 },
				["without the dial"] = { health = 60, fieldMend = 0 },
			}) do
				load()
				local follower = sendBots()
				units[follower].x = case.x or units[follower].x
				ai.levelOf[0].fieldMend = case.fieldMend or 0.8
				win(case.health)
				assert.are.equal(case.waits and "hold" or "attack", group.state, name)
			end
		end)

		-- The other one is stronger and a little further back, so the bot is behind that.
		it("wait for a bot behind another wave, unless that waits for it too or there is no way", function()
			for name, case in pairs({
				["behind another one"] = { waits = true },
				["for another one that waits"] = { mendsUntil = math.huge },
				["cut off"] = { isCutOff = true },
			}) do
				load()
				local follower = sendBots()
				local other = table.merge(group, { threat = 1e6, unitIDs = {}, state = "march" }) ---@type any
				other.centre = { x = WAVE - 800, z = Z }
				other.rear = { x = REAR - 800, z = Z }
				table.insert(ai.armies[0].waves, 1, other)
				ai.SendRepairer(follower, BOT, 0)
				assert.are.equal(REAR - 800, units[follower].orders[1].params[1])
				table.remove(ai.armies[0].waves, 1)
				function ai.WaitingGroup()
					return case.mendsUntil and other or nil
				end
				if case.isCutOff then
					function ai.IsReachable()
						return false
					end
				end
				win(60)
				assert.are.equal(case.waits and "hold" or "attack", group.state, name)
			end
		end)

		it("leave the bot the wrecks there", function()
			for name, case in pairs({
				["near"] = { x = WAVE + 600, isTaken = true },
				["further away"] = { x = WAVE + 701 },
				["a minute later"] = { x = WAVE + 600, isLate = true },
			}) do
				load({ botRange = 6000 }, { features = { [1] = { defID = WRECK, x = case.x, z = Z, metal = 500 } } })
				for _ = 1, 256 do
					ai.StepWrecks()
				end
				game.resources[0].metal.stock = 0
				local follower = sendBots()
				win(60)
				turns(7)
				assert.are_not.equal(RECLAIM, units[follower].orders[1].cmdID)
				hurt(100)
				turns()
				assert.is_near(game.frame + 1800, ai.armies[0].wonAt.ends, TURN + 1)
				ai.armies[0].wonAt.ends = case.isLate and game.frame or math.huge
				turns(7)
				assert.are.equal(case.isTaken or false, units[follower].orders[1].cmdID == RECLAIM, name)
			end
		end)
	end)
end)

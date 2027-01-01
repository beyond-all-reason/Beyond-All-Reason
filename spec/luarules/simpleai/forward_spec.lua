-- luarules/simpleai/repair.lua: the forward repair point, who repairs there, who goes there, and help with gun turrets.

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local TANK, FACTORY, NANO = SimpleAISupport.TANK, SimpleAISupport.FACTORY, SimpleAISupport.NANO_TURRET
local COMMANDER, CONSTRUCTOR = SimpleAISupport.COMMANDER, SimpleAISupport.CONSTRUCTOR
local BOT, GUN = SimpleAISupport.RESURRECTOR, SimpleAISupport.TURRET
local MOVE, REPAIR, SHIFT, ALT = 10, 40, 32, 128
local TURN = 15
local PLANT, TURRET, REPAIRER, OTHER, FIRST_GUN, SECOND_GUN, HURT = 1, 2, 3, 4, 5, 6, 12
local QUIET = {
	mend = 0.5,
	scout = math.huge,
	botRange = 0,
	menders = 0,
	regroup = 0,
	lines = 0,
	pace = 0,
	flank = 0,
	contact = 0,
	leave = 0,
	route = 0,
	fallback = 0,
	guard = 0,
	memory = 0,
}

local UNIT_DEFS = table.shallowCopy(SimpleAISupport.ADVANCED_DEFS)
UNIT_DEFS[BOT] = table.merge(UNIT_DEFS[BOT], { canAssist = false })

describe("SimpleAI's forward repair point", function()
	local game ---@type SimpleAISpecGame
	local ai ---@type any the SimpleAIContext
	local units ---@type table<integer, any> SimpleAISpecWorldUnits
	local groupX ---@type number x of the attack group, all is at a z of 2000

	-- The base is at 2000 and its repair place at 2200, 1800. Tanks 12 to 15 are an attack group.
	---@param setup table?
	local function load(setup)
		units[PLANT] = { defID = FACTORY, team = 0, x = 2000, z = 2000 }
		units[TURRET] = { defID = NANO, team = 0, x = 2200, z = 2000 }
		for unitID = 11, 15 do
			units[unitID] = { defID = TANK, team = 0, x = 2600, z = 2000 }
		end
		setup = setup or {}
		local world = {
			teams = { [0] = "SimpleAIHard", [1] = "" },
			unitDefs = UNIT_DEFS,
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
					context.BestTarget = function()
						return 7900, 2000, context.CellAt(7900, 2000)
					end
				end,
			},
		}
		for key, value in pairs(setup) do
			world[key] = value
		end
		world.dials = table.merge(table.merge(SimpleAISupport.ROUND_6_OFF, QUIET), setup.dials or {})
		game = SimpleAISupport.load(world)
		ai = assert(game.ai)
		game.gadget:Initialize()
		ai.commanderHome[0] = { x = 2000, z = 2000 }
		ai.commanderStart[0] = ai.commanderHome[0]
		units[PLANT].queue = 5
		game.run(0, 3 * TURN - 1)
		local wave = ai.armies[0].waves[1] --[[@as SimpleAIGroup]]
		assert.is_true(ai.groupOf[HURT] == wave)
		-- From now on the group is where the case wants it, and does not end.
		ai.PlanArmy = function(teamID)
			if teamID == 0 then
				wave.centre = { x = groupX, z = 2000 }
			end
		end
		game.frame = 3 * TURN
	end

	---@return any[] orders of the turns, those of the unit
	local function turns(count, unitID)
		game.orders = {}
		game.run(game.frame, game.frame + count * TURN - 1)
		game.frame = game.frame + 1
		local orders = {}
		for _, order in ipairs(game.orders) do
			if order.unitID == unitID then
				orders[#orders + 1] = { order.cmdID, order.params[1], order.params[3], order.options }
			end
		end
		return orders
	end

	-- As if the unit had walked to where its order in front sends it.
	local function arrive(unitID)
		local unit = units[unitID]
		local order = assert(unit.orders)[1]
		assert.are.equal(MOVE, order.cmdID)
		unit.x, unit.z, unit.commands = order.params[1], order.params[3], unit.commands - 1
	end

	-- x of where the unit was sent in the last turns, without the spread of the units.
	local function sentTo(unitID)
		for _, order in ipairs(game.orders) do
			if order.unitID == unitID and order.cmdID == MOVE then
				return assert(order.params[1]) - (unitID % 5 - 2) * 32
			end
		end
	end

	-- Of the point, after the look at it that comes with each visit to an army unit. The tank is healthy.
	local function pointX()
		ai.SendToRepair(11, TANK, 0)
		local point = ai.forwardPoints[0]
		return point and point.x
	end

	-- A builder died there, so it is not safe within 800.
	local function markAt(x)
		ai.danger[0][1] = { x = x, z = 2000, ends = math.huge }
	end

	local function setAlarm()
		ai.armies[0].alarm = { x = 200, z = 7000, strength = 1, answerAt = 0, last = game.frame }
	end

	-- The ground, of that height between the point and the attack group from one edge of the map to the other.
	local function riverOf(height)
		return function(x)
			return x > 4000 and x < 4300 and height or 50
		end
	end

	-- With a bot that has arrived at the point, 3500.
	local function loadStaffed(setup)
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load(setup)
		turns(20)
		arrive(REPAIRER)
		turns(1)
	end

	before_each(function()
		units, groupX = {}, 5000
	end)

	it("is halfway to an attack group that is more than 2500 from the base", function()
		for x, place in pairs({ [4500] = false, [4502] = 3251 }) do
			units, groupX = {}, x
			load()
			turns(1)
			assert.are.equal(place or nil, pointX())
		end
	end)

	it("is nowhere without repairs", function()
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load({ dials = { mend = 0 } })
		turns(20)
		assert.are.equal(2200, units[REPAIRER].orders[1].params[1])
		assert.is_nil(pointX())
	end)

	it("is nearer to the base where halfway is not safe or no ground, or nowhere", function()
		for mark, place in pairs({ [4400] = 3500, [4200] = 3200, [3900] = 2900, [3600] = false }) do
			units = {}
			load()
			markAt(mark)
			turns(1)
			assert.are.equal(place or nil, pointX(), mark)
		end
		units = {}
		load({
			groundHeight = function(x, z)
				return math.abs(x - 3500) < 200 and math.abs(z - 2000) < 200 and -50 or 50
			end,
		})
		turns(1)
		assert.are.equal(3200, pointX())
	end)

	it("stays until half of the way has moved by more than 800", function()
		load()
		for _, case in ipairs({ { 5000, 3500 }, { 6600, 3500 }, { 6602, 4301 } }) do
			groupX = case[1]
			turns(1)
			assert.are.equal(case[2], pointX())
		end
	end)

	it("closes 1200 frames after the last group was far out", function()
		load()
		turns(1)
		groupX = 4000
		turns(79)
		assert.are.equal(3500, pointX())
		turns(1)
		assert.is_nil(pointX())
	end)

	it("stays open for units that wait there for the next attack, while a repairer is there", function()
		for _, isStaffed in ipairs({ true, false }) do
			units, groupX = {}, 5000
			local start = isStaffed and loadStaffed or load
			start()
			turns(1)
			assert.are.equal(3500, pointX())
			groupX, ai.armies[0].frontGroup = 4000, {}
			turns(100)
			assert.are.equal(isStaffed and 3500 or nil, pointX())
			ai.armies[0].frontGroup = nil
			turns(81)
			assert.is_nil(pointX())
		end
	end)

	it("sends a healed unit of those that wait there back to them", function()
		loadStaffed()
		local front = { teamID = 0, count = 1, threat = 200, order = 1 }
		ai.armies[0].frontGroup, ai.groupOf[13] = front, front
		units[13].x, units[13].health = 3500, 40
		turns(1)
		assert.is_true(ai.inRepair[13].group == front)
	end)

	it("gets a free bot, whose order never ends and heals the units there one after the other", function()
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load()
		assert.are.same({ { MOVE, 3500, 2000, 0 }, { REPAIR, 3500, 2000, ALT + SHIFT } }, turns(20, REPAIRER))
		arrive(REPAIRER)
		for unitID = 13, 14 do
			units[unitID].x, units[unitID].health = 3400, 40
			game.work(REPAIRER, 100)
			assert.are.equal(100, units[unitID].health)
		end
		assert.are.same({}, turns(40, REPAIRER)) -- it goes on, without another order
		assert.are.equal(1, units[REPAIRER].commands)
		assert.is_true(ai.areaWorkEnds[REPAIRER] > ai.slotFrame)
	end)

	it("gets a bot that walks from an armed enemy on its way, once at a time", function()
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load()
		assert.are.equal(2, #turns(20, REPAIRER))
		units[REPAIRER].x, units[REPAIRER].z = 2800, 2000
		units[7] = { defID = TANK, team = 1, x = 3000, z = 2000, seenBy = { [0] = "los" } }
		assert.are.same({ { MOVE, 2300, 2000, 0 } }, turns(1, REPAIRER))
		assert.are.same({}, turns(3, REPAIRER))
		arrive(REPAIRER)
		units[7] = nil
		assert.are.same({ { MOVE, 3500, 2000, 0 }, { REPAIR, 3500, 2000, ALT + SHIFT } }, turns(1, REPAIRER))
	end)

	it("heals the units of a human ally too", function()
		units[OTHER] = { defID = TANK, team = 2, x = 3600, z = 2000, health = 40 }
		loadStaffed({ teams = { [0] = "SimpleAIHard", [1] = "", [2] = "" }, allyTeams = { [2] = 0 } })
		game.work(REPAIRER, 100)
		assert.are.equal(100, units[OTHER].health)
	end)

	it("takes damaged units only once a repairer is there", function()
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load()
		units[HURT].x, units[HURT].health = 5000, 40
		turns(20)
		assert.are.equal(2200, sentTo(HURT))
		arrive(REPAIRER)
		turns(2)
		assert.are.equal(3500, sentTo(HURT)) -- it is still on its way home
		units[13].x, units[13].health = 5000, 40
		turns(1)
		assert.are.equal(3500, sentTo(13))
	end)

	it("takes no units that are nearer to their home", function()
		for x, place in pairs({ [2700] = 2200, [2900] = 3500 }) do
			units = {}
			loadStaffed()
			units[HURT].x, units[HURT].health = x, 40
			turns(1)
			assert.are.equal(place, sentTo(HURT))
		end
	end)

	it("takes no units that cannot get there", function()
		for ground, place in pairs({ [50] = 3500, [-50] = false }) do
			units = {}
			loadStaffed({ groundHeight = riverOf(ground) })
			units[HURT].x, units[HURT].health = 5000, 40
			turns(1)
			assert.are.equal(place or nil, (sentTo(HURT)))
		end
	end)

	it("sends a healed unit back to its wave, however far that has gone", function()
		loadStaffed()
		units[HURT].x, units[HURT].health = 5000, 40
		turns(1)
		arrive(HURT)
		units[HURT].health = 100
		local back = {}
		ai.RejoinGroup = function(unitID, _, group, wasAhead)
			back = { unitID, group == ai.armies[0].waves[1], wasAhead }
			return true
		end
		turns(1)
		assert.are.same({ HURT, true, true }, back)
	end)

	it("sends its units and repairers home when it closes", function()
		loadStaffed()
		units[HURT].x, units[HURT].health = 5000, 40
		turns(1)
		arrive(HURT)
		turns(110)
		assert.are.equal(3500, assert(ai.inRepair[HURT]).x)
		markAt(3600)
		turns(2)
		assert.is_nil(pointX())
		assert.are.same({ 2200, 2200 }, { sentTo(HURT), units[REPAIRER].orders[1].params[1] })
		turns(20)
		assert.is_not_nil(ai.inRepair[HURT]) -- its minute starts again at home
	end)

	it("keeps its half healed units during an alarm at home, and leaves the places at home to others", function()
		loadStaffed()
		for unitID = 12, 13 do
			units[unitID].x, units[unitID].health = 5000, 40
		end
		turns(1)
		units[HURT].health = 80
		units[11].health = 79 -- at home, where two may go for one turret
		turns(1)
		assert.are.equal(2200, sentTo(11))
		setAlarm()
		turns(2)
		assert.are.equal(3500, assert(ai.inRepair[HURT]).x)
	end)

	it("takes its units and repairers along when it moves", function()
		loadStaffed()
		units[HURT].x, units[HURT].health = 5000, 40
		turns(1)
		arrive(HURT)
		turns(1)
		groupX = 6602
		ai.forwardPoints[0].isUnreached = true -- by another bot, which says nothing about the new place
		turns(2)
		assert.is_nil(ai.forwardPoints[0].isUnreached)
		assert.are.same({ 4301, 4301 }, { sentTo(HURT), units[REPAIRER].orders[1].params[1] })
		turns(5)
		assert.are.equal(4301, assert(ai.inRepair[HURT]).x) -- not home while the bot is on its way too
	end)

	it("is open to the teams of its side", function()
		for allyTeamID, place in pairs({ [0] = 3500, [1] = 2200 }) do
			units, groupX = {}, 2600
			load({
				teams = { [0] = "SimpleAIHard", [1] = "", [2] = "SimpleAIHard" },
				allyTeams = { [2] = allyTeamID },
			})
			-- Without an army of its own the other team never looks at it again.
			ai.forwardPoints[2] =
				{ teamID = 2, x = 3500, z = 2000, halfX = 3500, halfZ = 2000, neededAt = 0, isStaffed = true }
			units[HURT].x, units[HURT].health = 4500, 40
			turns(2)
			assert.are.equal(place, sentTo(HURT))
		end
	end)

	-- builders.lua stops one that gets no further for 450 frames. 1315 elmos take the bot 563 frames.
	it("closes for 3600 frames when its repairer does not get there, stopped on its way or too late", function()
		for _, isStopped in ipairs({ true, false }) do
			units = {}
			units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
			load()
			assert.are.equal(3500, assert(turns(20, REPAIRER)[1])[2])
			local sentAt = ai.areaWorkEnds[REPAIRER] - 300
			local closesAt = sentAt + (isStopped and 450 or 2 * 563 + 600)
			while ai.slotFrame < closesAt - TURN do
				if not isStopped then -- to and fro
					units[REPAIRER].z = units[REPAIRER].z == 1800 and 1400 or 1800
				end
				turns(1)
				assert.are.equal(3500, pointX())
			end
			turns(3)
			assert.is_nil(pointX())
		end
		local closedAt = ai.slotFrame - 2 * TURN
		assert.is_nil(pointX())
		while ai.slotFrame < closedAt + 3600 - TURN do
			turns(1)
			assert.is_nil(pointX())
		end
		turns(1)
		assert.are.equal(3500, pointX())
	end)

	describe("gets", function()
		-- The answer of SendRepairer, the orders and the frames until the builder is free again.
		local function send(defID)
			game.orders = {}
			local isSent = ai.SendRepairer(REPAIRER, defID, 0)
			local orders = {}
			for i, order in ipairs(game.orders) do
				orders[i] = { order.cmdID, order.params[1] }
			end
			local ends = ai.areaWorkEnds[REPAIRER]
			return isSent, orders, ends and ends - ai.slotFrame
		end

		-- The builder has other orders until it is sent. The commander is 1000 from the point.
		local function loadBuilder(defID, setup)
			units[REPAIRER] = { defID = defID, team = 0, x = 2500, z = 2000, commands = 1 }
			load(setup)
			turns(1)
			assert.are.equal(3500, pointX())
		end

		it("constructors for as long as their walk and 900 frames, else they go home", function()
			loadBuilder(CONSTRUCTOR)
			local isSent, orders, frames = send(CONSTRUCTOR)
			assert.are.same({ true, 750 + 900 }, { isSent, frames })
			assert.are.same({ { MOVE, 3500 }, { REPAIR, 3500 } }, orders)
			assert.are.same({}, (select(2, send(CONSTRUCTOR)))) -- it is on its way
			markAt(3600)
			ai.slotFrame = ai.slotFrame + TURN
			assert.is_nil(pointX())
			assert.are.equal(ai.slotFrame, ai.areaWorkEnds[REPAIRER]) -- free at once
			assert.are.same({ { REPAIR, 2200 } }, (select(2, send(CONSTRUCTOR)))) -- home is within 500
		end)

		it("a commander when nobody else repairs, near it and while there is no danger", function()
			for name, case in pairs({
				["the commander"] = { isSent = true },
				["1500 away"] = { x = 2000, isSent = true },
				["further away"] = { x = 1999 },
				["retreating"] = {
					change = function()
						ai.commanderRetreats[REPAIRER] = true
					end,
				},
				["with an alarm"] = { change = setAlarm },
				["not away from a new home"] = {
					change = function()
						ai.commanderHome[0] = { x = 1999, z = 2000 }
					end,
				},
				["away from home when it is the last one"] = { groupX = 5002, isCareful = true },
				["near home when it is the last one"] = { isCareful = true, isSent = true },
				["beside a bot"] = {
					change = function()
						units[OTHER] = { defID = BOT, team = 0, x = 2500, z = 2000 }
						assert.is_true(ai.SendRepairer(OTHER, BOT, 0))
					end,
				},
			}) do
				units, groupX = {}, 5000
				loadBuilder(COMMANDER, { modOptions = { deathmode = case.isCareful and "own_com" or nil } })
				units[REPAIRER].x, groupX = case.x or 2500, case.groupX or 5000
				if case.groupX then
					ai.forwardPoints[0].x = 3501
				elseif case.change then
					case.change()
				end
				assert.are.equal(case.isSent or false, (send(COMMANDER)), name)
			end
		end)

		it("no builder that cannot get there: a constructor goes home, a commander does other things", function()
			for _, defID in ipairs({ CONSTRUCTOR, COMMANDER }) do
				for ground, place in pairs({ [50] = 3500, [-50] = defID == CONSTRUCTOR and 2200 }) do
					units = {}
					loadBuilder(defID, { groundHeight = riverOf(ground) })
					units[REPAIRER].x = 4600
					local isSent, orders = send(defID)
					assert.are.equal(place ~= false, isSent)
					assert.are.same(place and { MOVE, place } or nil, orders[1])
				end
			end
		end)

		it("no commander any more when it retreats or an alarm comes", function()
			for _, change in ipairs({
				setAlarm,
				function()
					ai.commanderRetreats[REPAIRER] = true
				end,
			}) do
				units = {}
				loadBuilder(COMMANDER)
				assert.is_true((send(COMMANDER)))
				arrive(REPAIRER)
				ai.slotFrame = ai.slotFrame + TURN
				pointX()
				assert.is_true(ai.forwardPoints[0].isStaffed)
				change()
				ai.slotFrame = ai.slotFrame + TURN
				pointX()
				assert.is_false(ai.forwardPoints[0].isStaffed)
				assert.are.equal(ai.slotFrame, ai.areaWorkEnds[REPAIRER])
			end
		end)
	end)

	it("gets no bot while its kind of unit does not get there", function()
		units[REPAIRER] = { defID = BOT, team = 0, x = 2200, z = 1800 }
		load()
		ai.LogFailure(0, BOT, 3500, 2000, "reach")
		turns(20, REPAIRER)
		assert.are.equal(3500, pointX())
		assert.is_nil(sentTo(REPAIRER))
	end)

	describe("lets a free builder help with a gun turret", function()
		local ALLIES = { teams = { [0] = "SimpleAIHard", [1] = "", [2] = "" }, allyTeams = { [2] = 0 } }

		local function addGun(unitID, x, fields)
			local gun = { defID = GUN, team = 0, x = x, z = 2000, isBeingBuilt = true }
			units[unitID] = table.merge(gun, fields or {})
		end

		-- The gun that the constructor at 4000 is sent to, away from what it does.
		local function help(defID)
			game.orders, units[REPAIRER].orders, units[REPAIRER].commands = {}, nil, 1
			local isSent = ai.HelpWithGun(REPAIRER, defID or CONSTRUCTOR, 0)
			local order = game.orders[1]
			assert.are.equal(isSent, order ~= nil)
			return order and order.cmdID == REPAIR and #order.params == 1 and order.params[1] or nil
		end

		before_each(function()
			units[REPAIRER] = { defID = CONSTRUCTOR, team = 0, x = 4000, z = 2000, commands = 1 }
		end)

		it("that is unfinished, stands beyond the base and near it, where it is safe", function()
			for name, case in pairs({
				["an own one"] = { x = 4500, isHelped = true },
				["one of an ally"] = { x = 4500, team = 2, isHelped = true },
				["none that is finished"] = { x = 4500, isFinished = true },
				["1500 away"] = { x = 5500, isHelped = true },
				["none further away"] = { x = 5501 },
				["none at the base"] = { x = 3000 },
				["beyond the base"] = { x = 3001, isHelped = true },
				["none in danger"] = { x = 4500, mark = 5200 },
			}) do
				units[FIRST_GUN] = nil
				addGun(FIRST_GUN, case.x, { team = case.team or 0, isBeingBuilt = not case.isFinished })
				load(ALLIES)
				if case.mark then
					markAt(case.mark)
				end
				assert.are.equal(case.isHelped and FIRST_GUN or nil, help(), name)
			end
		end)

		it("none of an ally when the game forbids that", function()
			for team, gunID in pairs({ [0] = FIRST_GUN, [2] = false }) do
				addGun(FIRST_GUN, 4500, { team = team })
				load(table.merge(ALLIES, { modOptions = { disable_assist_ally_construction = true } }))
				assert.are.equal(gunID or nil, help())
			end
		end)

		it("the nearest one, and the one with the lower ID in a tie", function()
			for x, gunID in pairs({ [3601] = FIRST_GUN, [3600] = FIRST_GUN, [3599] = SECOND_GUN }) do
				addGun(FIRST_GUN, x)
				addGun(SECOND_GUN, 4400)
				load()
				assert.are.equal(gunID, help())
			end
		end)

		it("but none that its kind of unit does not get to", function()
			addGun(FIRST_GUN, 4400)
			load()
			ai.LogFailure(0, CONSTRUCTOR, 4400, 2000, "reach")
			assert.is_nil(help())
		end)

		it("until it is finished, without another order, and never a bot", function()
			addGun(FIRST_GUN, 4400)
			load()
			assert.is_nil(help(BOT))
			assert.are.equal(FIRST_GUN, help())
			assert.are.equal(300 + 900, ai.areaWorkEnds[REPAIRER] - ai.slotFrame)
			game.orders, units[REPAIRER].task, units[REPAIRER].taskTarget = {}, REPAIR, FIRST_GUN
			assert.is_true(ai.HelpWithGun(REPAIRER, CONSTRUCTOR, 0))
			assert.are.same({}, game.orders)
			game.work(REPAIRER, 100)
			assert.is_nil(help())
			assert.are.same({}, ai.gunSites)
		end)

		-- One on a cliff, to which its order does not end.
		it("but not again with one that it did not get to by the end of its time", function()
			for name, case in pairs({
				["on a cliff"] = {},
				["at work there"] = { task = REPAIR, gunID = FIRST_GUN },
				["it had to flee"] = { hasFled = true, gunID = FIRST_GUN },
			}) do
				units[FIRST_GUN] = nil
				addGun(FIRST_GUN, 4400)
				load()
				turns(1)
				assert.are.equal(FIRST_GUN, help(), name)
				ai.slotFrame = ai.areaWorkEnds[REPAIRER]
				ai.areaWorkEnds[REPAIRER] = not case.hasFled and ai.slotFrame or nil
				units[REPAIRER].task = case.task
				assert.is_true(ai.SendRepairer(REPAIRER, CONSTRUCTOR, 0))
				local order = assert(units[REPAIRER].orders)[1]
				assert.are.same({ REPAIR, case.gunID or 3500 }, { order.cmdID, order.params[1] }, name) -- or at the point
				units[OTHER] = { defID = CONSTRUCTOR, team = 0, x = 4000, z = 2000 }
				assert.are.equal(case.gunID ~= nil, ai.HelpWithGun(OTHER, CONSTRUCTOR, 0), name)
				units[OTHER] = nil
			end
		end)

		it("before it goes to a repair place, but not in the middle of a repair", function()
			addGun(FIRST_GUN, 4400)
			load()
			game.orders = {}
			assert.is_true(ai.SendRepairer(REPAIRER, CONSTRUCTOR, 0))
			assert.are.same({ FIRST_GUN }, assert(game.orders[1]).params)
			units[FIRST_GUN] = nil
			assert.is_true(ai.SendRepairer(REPAIRER, CONSTRUCTOR, 0))
			units[REPAIRER].task = REPAIR
			game.add(SECOND_GUN, { defID = GUN, team = 0, x = 4400, z = 2000, isBeingBuilt = true })
			game.orders = {}
			assert.is_true(ai.SendRepairer(REPAIRER, CONSTRUCTOR, 0))
			assert.are.same({}, game.orders)
			units[REPAIRER].task = nil
			assert.is_true(ai.SendRepairer(REPAIRER, CONSTRUCTOR, 0))
			assert.are.same({ SECOND_GUN }, assert(game.orders[1]).params)
		end)
	end)
end)

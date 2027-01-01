local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_builder_controller.lua"

local SCAV_TEAM = 1
local PLAYER_TEAM = 0

local TURRET_A, TURRET_B, TANK, BUILDER_OPTION, LAB_A, LAB_B = 1, 2, 3, 4, 5, 6
local MOBILE_DEF_ID, FACTORY_DEF_ID, ONE_OPTION_DEF_ID, OPTED_OUT_DEF_ID, TURRET_AND_LAB_DEF_ID = 10, 11, 12, 13, 14

local MOBILE = 100
local FACTORY = 101

local REPAIR = 40
local ROLLS = 2000

-- Five standard deviations of a count with this chance over this many rolls.
local function tolerance(rolls, chance)
	return 5 * math.sqrt(rolls * chance * (1 - chance))
end

describe("pve_builder_controller", function()
	local units ---@type table<integer, table>
	local queries, queriedRange, commandReads ---@type integer, number, integer
	local enemyNear ---@type boolean
	local orders ---@type table[]
	local fixedRoll, fixedLabRoll ---@type integer?, integer?
	local labRolls ---@type integer
	local lastFrame ---@type integer
	local gadget ---@type table

	local function load(scavTeamID)
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			BAR = {
				Utilities = {
					Gametype = {
						IsRaptors = function()
							return scavTeamID == nil
						end,
						IsScavengers = function()
							return scavTeamID ~= nil
						end,
					},
					GetScavTeamID = function()
						return scavTeamID
					end,
				},
			},
			CMD = { REPAIR = REPAIR },
			math = {
				random = function(low, high)
					if fixedRoll and low == 0 and high == 15 then
						return fixedRoll
					end
					if low == 1 and high == 20 then
						labRolls = labRolls + 1
						return fixedLabRoll or math.random(low, high)
					end
					return math.random(low, high)
				end,
			},
			UnitDefs = {
				[TURRET_A] = { customParams = {}, buildOptions = {} },
				[TURRET_B] = { customParams = {}, buildOptions = {} },
				[TANK] = { customParams = {}, buildOptions = {} },
				[BUILDER_OPTION] = { customParams = {}, buildOptions = {}, canAssist = true },
				[LAB_A] = { customParams = {}, buildOptions = {}, isFactory = true },
				[LAB_B] = { customParams = {}, buildOptions = {}, isFactory = true },
				[MOBILE_DEF_ID] = {
					customParams = {},
					canAssist = true,
					buildOptions = { TURRET_A, LAB_A, BUILDER_OPTION, LAB_B, TURRET_B },
				},
				[TURRET_AND_LAB_DEF_ID] = {
					customParams = {},
					canAssist = true,
					buildOptions = { LAB_A, TURRET_A, BUILDER_OPTION },
				},
				[FACTORY_DEF_ID] = {
					customParams = {},
					isFactory = true,
					buildOptions = { TANK, BUILDER_OPTION, TURRET_A },
				},
				[ONE_OPTION_DEF_ID] = { customParams = {}, isFactory = true, buildOptions = { TANK, BUILDER_OPTION } },
				[OPTED_OUT_DEF_ID] = {
					customParams = { nopvebuilder = "1" },
					isFactory = true,
					buildOptions = { TANK, TURRET_A },
				},
			},
			Spring = {
				GetAllUnits = function()
					local unitIDs = {}
					for unitID in pairs(units) do
						unitIDs[#unitIDs + 1] = unitID
					end
					return unitIDs
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].defID
				end,
				-- as the engine: a unit in its death animation is listed and valid, it only reports dead
				GetUnitIsDead = function(unitID)
					return units[unitID] and units[unitID].isDead or false
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetUnitPosition = function()
					return 5000, 50, 6000
				end,
				GetUnitNearestEnemy = function(_, range, useLOS)
					assert.is_true(useLOS)
					queries, queriedRange = queries + 1, range
					return enemyNear and 7 or nil
				end,
				GetUnitCommands = function(unitID, count)
					assert.equal(1, count)
					commandReads = commandReads + 1
					return { units[unitID].command }
				end,
				GetFullBuildQueue = function(unitID)
					if not units[unitID] then
						return
					end
					local queue = {}
					for i = 1, units[unitID].queued or 0 do
						queue[i] = { [TANK] = 1 }
					end
					return queue, #queue
				end,
				GiveOrderToUnit = function(unitID, cmdID, params)
					orders[#orders + 1] = { unitID = unitID, cmdID = cmdID, params = params }
				end,
			},
		})
		local result = SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		return result
	end

	local function create(unitID, defID, team)
		units[unitID] = { defID = defID, team = team or SCAV_TEAM }
		gadget:UnitCreated(unitID, defID, team or SCAV_TEAM)
	end

	-- One visit each, far enough apart that the pause after an order has passed.
	local function visits(count)
		for _ = 1, count do
			lastFrame = lastFrame + 180
			gadget:GameFrame(lastFrame)
		end
	end

	local function countOrders()
		local counts = {}
		for _, order in ipairs(orders) do
			counts[-order.cmdID] = (counts[-order.cmdID] or 0) + 1
		end
		return counts
	end

	-- Within 256 of the builder on both axes, and more than half of that to each side.
	local function assertSpread(placed)
		local low, high = { math.huge, math.huge }, { -math.huge, -math.huge }
		for _, order in ipairs(placed) do
			local x, y, z = unpack(order.params)
			assert.equal(50, y)
			for axis, offset in ipairs({ x - 5000, z - 6000 }) do
				low[axis], high[axis] = math.min(low[axis], offset), math.max(high[axis], offset)
			end
		end
		for axis = 1, 2 do
			assert.is_true(low[axis] >= -256 and low[axis] < -128, "lowest offset " .. low[axis])
			assert.is_true(high[axis] <= 256 and high[axis] > 128, "highest offset " .. high[axis])
		end
	end

	before_each(function()
		units, orders = {}, {}
		queries, commandReads, labRolls, lastFrame = 0, 0, 0, 9
		enemyNear, fixedRoll, fixedLabRoll = true, nil, nil
		load(SCAV_TEAM)
	end)

	it("does not load without a scavenger team", function()
		assert.is_false(load(nil))
	end)

	it("asks for the nearest enemy only after a successful roll", function()
		create(MOBILE, MOBILE_DEF_ID)

		fixedRoll = 1
		visits(100)
		assert.equal(0, queries)
		assert.equal(0, commandReads)

		fixedRoll = 0
		visits(100)
		assert.equal(100, queries)
		assert.equal(1280, queriedRange)
		assert.equal(100, #orders)
	end)

	it("gives a mobile builder no order without an enemy", function()
		create(MOBILE, MOBILE_DEF_ID)
		enemyNear, fixedRoll = false, 0

		visits(100)

		assert.equal(0, #orders)
	end)

	it("gives a mobile builder an order in one of 16 visits, spread evenly over its turrets", function()
		create(MOBILE, MOBILE_DEF_ID)

		visits(ROLLS)
		assert.is_near(ROLLS / 16, #orders, tolerance(ROLLS, 1 / 16))
		assert.equal(#orders, queries)

		orders, fixedRoll = {}, 0
		visits(ROLLS)
		local counts = countOrders()
		assert.equal(ROLLS, #orders)
		assert.is_nil(counts[BUILDER_OPTION])
		-- a lab joins the two turrets on 1 roll of 20 and is then picked 1 time in 3, or in 4 with the other lab
		local labChance = 1 / 20 * (19 / 20 / 3 + 1 / 20 / 4)
		assert.is_near(ROLLS * labChance, counts[LAB_A] or 0, tolerance(ROLLS, labChance))
		assert.is_near(ROLLS * labChance, counts[LAB_B] or 0, tolerance(ROLLS, labChance))
		local turretChance = (1 - 2 * labChance) / 2
		assert.is_near(ROLLS * turretChance, counts[TURRET_A], tolerance(ROLLS, turretChance))
		assert.is_near(ROLLS * turretChance, counts[TURRET_B], tolerance(ROLLS, turretChance))
	end)

	it("adds a lab to the candidates only on a roll of 1 in 20, one roll per lab", function()
		create(MOBILE, MOBILE_DEF_ID)
		fixedRoll = 0

		for labRoll = 2, 20 do
			fixedLabRoll = labRoll
			visits(50)
		end
		local counts = countOrders()
		assert.equal(19 * 50, counts[TURRET_A] + counts[TURRET_B])
		assert.equal(19 * 50, #orders)
		assert.equal(2 * 19 * 50, labRolls)

		orders, fixedLabRoll = {}, 1
		visits(ROLLS)
		counts = countOrders()
		assert.equal(ROLLS, #orders)
		for _, option in ipairs({ TURRET_A, TURRET_B, LAB_A, LAB_B }) do
			assert.is_near(ROLLS / 4, counts[option] or 0, tolerance(ROLLS, 1 / 4))
		end
	end)

	it("counts a rolled lab towards the two candidates an order needs", function()
		create(MOBILE, TURRET_AND_LAB_DEF_ID)
		fixedRoll = 0

		fixedLabRoll = 2
		visits(100)
		assert.equal(0, #orders)

		fixedLabRoll = 1
		visits(ROLLS)
		local counts = countOrders()
		assert.equal(ROLLS, #orders)
		assert.is_near(ROLLS / 2, counts[TURRET_A] or 0, tolerance(ROLLS, 1 / 2))
		assert.is_near(ROLLS / 2, counts[LAB_A] or 0, tolerance(ROLLS, 1 / 2))

		orders, fixedLabRoll = {}, nil
		visits(ROLLS)
		assert.is_near(ROLLS / 20, #orders, tolerance(ROLLS, 1 / 20))
	end)

	it("spreads the orders over the range around the builder", function()
		create(MOBILE, MOBILE_DEF_ID)
		fixedRoll = 0

		visits(200)

		assert.equal(200, #orders)
		assertSpread(orders)
	end)

	it("spreads the first and the follow-up orders of a factory over its range", function()
		create(FACTORY, FACTORY_DEF_ID)

		local first, followUps = {}, {}
		for _ = 1, 200 do
			orders = {}
			visits(1)
			for i, order in ipairs(orders) do
				local list = i == 1 and first or followUps
				list[#list + 1] = order
			end
		end

		assert.equal(200, #first)
		assertSpread(first)
		assertSpread(followUps)
	end)

	it("interrupts a mobile builder unless it repairs or builds", function()
		create(MOBILE, MOBILE_DEF_ID)
		fixedRoll = 0

		for _, case in ipairs({ { -TURRET_A, 0 }, { REPAIR, 0 }, { 0, 0 }, { 10, 1 } }) do
			units[MOBILE].command = { id = case[1] }
			orders = {}
			visits(1)
			assert.equal(case[2], #orders, "command " .. case[1])
		end
	end)

	it("gives one order to one of the mobile builders, then waits 150 frames", function()
		create(MOBILE, MOBILE_DEF_ID)
		create(MOBILE + 10, MOBILE_DEF_ID)
		fixedRoll = 0

		visits(1)
		for frame = lastFrame + 1, lastFrame + 179 do
			gadget:GameFrame(frame)
		end
		assert.equal(1, #orders)
		visits(1)
		assert.equal(2, #orders)
	end)

	it("fills a factory queue with 2 to 6 of one unit at every visit, without an enemy query", function()
		create(FACTORY, FACTORY_DEF_ID)
		enemyNear = false

		local batches, tanks = {}, 0
		for _ = 1, ROLLS do
			orders = {}
			visits(1)
			for _, order in ipairs(orders) do
				assert.equal(orders[1].cmdID, order.cmdID)
			end
			batches[#orders] = (batches[#orders] or 0) + 1
			tanks = tanks + (orders[1].cmdID == -TANK and 1 or 0)
		end

		assert.equal(0, queries)
		assert.is_near(ROLLS / 2, tanks, tolerance(ROLLS, 1 / 2))
		local visited = 0
		for size = 2, 6 do
			assert.is_near(ROLLS / 5, batches[size], tolerance(ROLLS, 1 / 5))
			visited = visited + batches[size]
		end
		assert.equal(ROLLS, visited)
	end)

	it("leaves a factory with 5 queued batches alone", function()
		create(FACTORY, FACTORY_DEF_ID)

		units[FACTORY].queued = 5
		visits(10)
		assert.equal(0, #orders)

		units[FACTORY].queued = 4
		visits(1)
		assert.is_true(#orders >= 2)
	end)

	it("gives no order to a builder with a single candidate, an opted out one or one of another team", function()
		create(FACTORY, ONE_OPTION_DEF_ID)
		create(FACTORY + 1, OPTED_OUT_DEF_ID)
		create(FACTORY + 2, FACTORY_DEF_ID, PLAYER_TEAM)
		create(FACTORY + 3, FACTORY_DEF_ID)
		create(FACTORY + 4, FACTORY_DEF_ID)
		gadget:UnitGiven(FACTORY + 3, FACTORY_DEF_ID, PLAYER_TEAM, SCAV_TEAM)
		gadget:UnitDestroyed(FACTORY + 4, FACTORY_DEF_ID, SCAV_TEAM)

		visits(50)
		assert.equal(0, #orders)

		gadget:UnitGiven(FACTORY + 2, FACTORY_DEF_ID, SCAV_TEAM, PLAYER_TEAM)
		visits(1)
		assert.equal(FACTORY + 2, orders[1].unitID)
	end)

	it("picks up the builders that live through a reload", function()
		units[FACTORY] = { defID = FACTORY_DEF_ID, team = SCAV_TEAM }
		units[FACTORY + 1] = { defID = FACTORY_DEF_ID, team = PLAYER_TEAM }

		gadget:Initialize()
		visits(5)

		assert.is_true(#orders >= 10)
		for _, order in ipairs(orders) do
			assert.equal(FACTORY, order.unitID)
		end
	end)

	it("ignores a builder that is dying at a reload", function()
		units[FACTORY] = { defID = FACTORY_DEF_ID, team = SCAV_TEAM, isDead = true }

		gadget:Initialize()
		visits(5)
		units[FACTORY] = nil -- the animation has ended
		visits(5)

		assert.equal(0, #orders)
	end)
end)

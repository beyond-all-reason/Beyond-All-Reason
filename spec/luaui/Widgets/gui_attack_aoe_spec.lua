---@diagnostic disable: undefined-field, redundant-parameter
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CMD_ATTACK = 20

describe("ground attack order rings", function()
	local queues = {} ---@type table<integer, table[]>
	local commandReads = 0
	local freedTargets = {} ---@type table[]
	local weapon = {} ---@type table
	local env = {} ---@type table
	local scan = function() end
	local updateUnits = function() end

	local function selectUnits(unitIDs)
		env.State.attackAimUnits = {}
		for i, unitID in ipairs(unitIDs) do
			env.State.attackAimUnits[i] = { unitID = unitID, weaponInfos = weapon }
		end
		updateUnits()
	end

	before_each(function()
		-- Load the production scan without requiring an OpenGL context.
		local source = assert(VFS.LoadFile("luaui/Widgets/gui_attack_aoe.lua"))
		---@cast source string
		local first = assert(source:find("local function GetOrderTargetHeight", 1, true))
		---@cast first integer
		local last = assert(source:find("local function UnitSetTargetListChanged", first, true))
		---@cast last integer
		local chunk = assert(loadstring(source:sub(first, last - 1) .. "\nreturn ScanOrderTargets, UpdateOrderUnits"))

		queues, commandReads, freedTargets = {}, 0, {}
		weapon = { primary = { type = "ballistic", aoe = 32, ee = 0.15 } }
		env = SpecEnv.new({
			floor = math.floor,
			min = math.min,
			CMD_ATTACK = CMD_ATTACK,
			CMD_MANUALFIRE = 105,
			Config = {
				Order = { enabled = true, queueDepth = 12, readsPerRefresh = 256, maxIndicators = 64, minAoe = 8 },
				Colors = { aoe = { 1, 0, 0 } },
			},
			State = {
				orderTargets = {},
				orderTargetsByClass = {},
				orderClasses = {},
				orderClassCount = 0,
				orderUnits = {},
				orderScanIndex = 1,
				orderScanCycle = 1,
				attackAimUnits = {},
				manualAimUnits = {},
				markerAimUnits = {},
				setTargetPositions = {},
				setTargetActiveIndices = {},
			},
			FreeOrderCircleLists = function(entry)
				freedTargets[#freedTargets + 1] = entry
			end,
			spGetGroundHeight = function()
				return 678
			end,
			spGetUnitCommandCount = function(unitID)
				return #queues[unitID]
			end,
			spGetUnitCurrentCommand = function(unitID, index)
				commandReads = commandReads + 1
				return unpack(queues[unitID][index])
			end,
		})
		setfenv(chunk, env)
		scan, updateUnits = chunk()
	end)

	it("accepts mouse clicks with zero radius and excludes area and unit attacks", function()
		local queue = {
			{ CMD_ATTACK, 0, 1, 1200, 678, 3107, 0 },
			{ CMD_ATTACK, 0, 2, 1400, 678, 3107 },
			{ CMD_ATTACK, 0, 3, 1600, 678, 3107, 100 },
			{ CMD_ATTACK, 0, 4, 999 },
		}
		queues[1], queues[2] = queue, queue
		selectUnits({ 1, 2 })
		scan()

		local targets = env.State.orderTargets
		assert.equals(2, #targets)
		assert.same({ 1200, 678, 3107, true }, { targets[1].x, targets[1].y, targets[1].z, targets[1].active })
		assert.same({ 1400, false }, { targets[2].x, targets[2].active })
	end)

	it("picks the footprint by weapon type and shares one marker per position", function()
		local laser = { primary = { type = "direct", aoe = 4, ee = 0 } }
		local flamer = { primary = { type = "noexplode", aoe = 60, ee = 0 } }
		local sector = { primary = { type = "sector", aoe = 210, ee = 0.5 } }
		local order = { { CMD_ATTACK, 0, 1, 1200, 678, 3107 } }
		queues[1], queues[2], queues[3], queues[4] = order, order, order, order
		env.State.attackAimUnits = {
			{ unitID = 1, weaponInfos = weapon },
			{ unitID = 2, weaponInfos = laser },
			{ unitID = 3, weaponInfos = flamer },
			{ unitID = 4, weaponInfos = sector },
		}
		updateUnits()
		scan()

		local footprints = {}
		for i, target in ipairs(env.State.orderTargets) do
			footprints[i] = target.weaponInfo.orderFootprint
		end
		assert.same({ "aoe", "marker", "sector" }, footprints)
		assert.equals(4, env.State.orderTargets[3].unitID, "the sector is drawn from the unit executing the order")
	end)

	it("spreads a selection larger than the read budget over several scans", function()
		env.Config.Order.readsPerRefresh = 6
		local unitIDs = {}
		for unitID = 1, 10 do
			unitIDs[unitID] = unitID
			queues[unitID] = {
				{ CMD_ATTACK, 0, 1, 1000 + unitID * 100, 678, 3107 },
				{ CMD_ATTACK, 0, 2, 1000 + unitID * 100, 678, 4000 },
			}
		end
		selectUnits(unitIDs)

		-- A unit costs one read for its command count and one per command.
		scan()
		assert.equals(4, commandReads, "two units fit the budget of six reads")
		assert.equals(4, #env.State.orderTargets)

		for _ = 1, 4 do
			scan()
		end
		assert.equals(20, commandReads)
		assert.equals(20, #env.State.orderTargets)
		assert.equals(0, #freedTargets, "targets found early survive the end of the pass")
	end)

	it("keeps a target across scans and drops it once its order is gone", function()
		queues[1] = {
			{ CMD_ATTACK, 0, 1, 1200, 678, 3107 },
			{ CMD_ATTACK, 0, 2, 1400, 678, 3107 },
		}
		selectUnits({ 1 })
		scan()
		local first, second = env.State.orderTargets[1], env.State.orderTargets[2]

		table.remove(queues[1], 1)
		scan()

		assert.same({ second }, env.State.orderTargets)
		assert.is_true(second.active, "the remaining order moved to the front of the queue")
		assert.same({ first }, freedTargets)

		queues[1][2] = { CMD_ATTACK, 0, 3, 1200, 678, 3107 }
		scan()
		assert.equals(2, #env.State.orderTargets)
		assert.are_not.equal(first, env.State.orderTargets[2])
	end)

	it("draws at most the configured number of indicators", function()
		env.Config.Order.maxIndicators = 3
		queues[1] = {}
		for index = 1, 5 do
			queues[1][index] = { CMD_ATTACK, 0, index, 1000 + index * 100, 678, 3107 }
		end
		selectUnits({ 1 })
		scan()

		assert.equals(3, #env.State.orderTargets)
	end)
end)

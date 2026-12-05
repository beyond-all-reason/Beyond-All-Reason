local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local CMD = { INSERT = 34, MOVE = 10, RECLAIM = 90, ANY = "a", BUILD = "b" }
local env = MissionSpecEnv.new({ CMD = CMD })

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armpw" },
	[2] = { name = "corfast" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local unitOrdered = MissionSpecEnv.include(env, "luarules/mission_api/conditions/unit_ordered.lua")
local onUnitCommand = unitOrdered.callins.UnitCommand

describe("mission_api.conditions.unit_ordered", function()
	local function buildCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local function order(c, context, cmdID, cmdParams, opts)
		opts = opts or {}
		GG["MissionAPI"].issuingOrders = opts.issuingOrders
		onUnitCommand(
			c,
			context,
			opts.unitID or 100,
			opts.unitDefID or 1,
			opts.unitTeam or 0,
			cmdID,
			cmdParams,
			{},
			0,
			opts.fromInsert
		)
		GG["MissionAPI"].issuingOrders = nil
	end

	it("declares its type and parameters", function()
		assert.are.equal("UnitOrdered", unitOrdered.type)
		local names, required = {}, {}
		for _, parameter in ipairs(unitOrdered.parameters) do
			names[parameter.name] = true
			if parameter.required then
				required[parameter.name] = true
			end
		end
		assert.is_true(names.command)
		assert.is_true(names.includeUnit)
		assert.is_true(names.excludeUnit)
		assert.is_true(names.ignoreMissionActions)
		assert.are.same({ command = true, includeUnit = true }, required)
		assert.is_nil(unitOrdered.parameters.requiresOneOf)
	end)

	it("filters by command", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.RECLAIM,
			{ 1, 2, 3, 4 }
		)
		assert.are.equal(0, fired())
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitName = "scouts" } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [2] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		) -- unitDefID 1 = armpw
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true }, teamName = 9 } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		) -- unitTeam 0
		assert.are.equal(0, fired())
	end)

	it("fires when a matching unit receives the command", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(1, fired())
	end)

	it("fires on a command inserted into the queue", function()
		-- The gadget handler unpacks inserts: the inner command arrives with the insert's options as fromInsert.
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 },
			{ fromInsert = { alt = true } }
		)
		assert.are.equal(1, fired())
	end)

	it("filters by command through a queue insertion", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.RECLAIM,
			{ 1, 2, 3, 4 },
			{ fromInsert = { alt = true } }
		)
		assert.are.equal(0, fired())
	end)

	it("matches a build order by its command id", function()
		-- A build order for corfast (unitDefID 2) is command -2 after processing.
		local context, fired = newContext()
		order(
			buildCondition({ command = -2, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			-2,
			{ 100, 0, 200 }
		)
		assert.are.equal(1, fired())
	end)

	it("fires on any command when command is CMD.ANY", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.ANY, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.RECLAIM,
			{ 1, 2, 3, 4 }
		)
		assert.are.equal(1, fired())
	end)

	it("fires on any build order when command is CMD.BUILD", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.BUILD, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			-2,
			{ 100, 0, 200 }
		)
		assert.are.equal(1, fired())
	end)

	it("filters non-build commands when command is CMD.BUILD", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.BUILD, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("fires on a build order inserted into the queue when command is CMD.BUILD", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.BUILD, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			-2,
			{ 100, 0, 200 },
			{ fromInsert = { alt = true } }
		)
		assert.are.equal(1, fired())
	end)

	it("filters mission-issued orders by default", function()
		local context, fired = newContext()
		order(
			buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 },
			{ issuingOrders = true }
		)
		assert.are.equal(0, fired())
	end)

	it("fires on mission-issued orders when ignoreMissionActions is false", function()
		local context, fired = newContext()
		order(
			buildCondition({
				command = CMD.MOVE,
				includeUnit = { unitDefName = { [1] = true } },
				ignoreMissionActions = false,
			}),
			context,
			CMD.MOVE,
			{ 0, 0, 0 },
			{ issuingOrders = true }
		)
		assert.are.equal(1, fired())
	end)

	it("re-fires on every order, with no deduplication", function()
		local context, fired = newContext()
		local condition = buildCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } })
		order(condition, context, CMD.MOVE, { 0, 0, 0 })
		order(condition, context, CMD.MOVE, { 0, 0, 0 })
		order(condition, context, CMD.MOVE, { 0, 0, 0 })
		assert.are.equal(3, fired())
	end)
end)

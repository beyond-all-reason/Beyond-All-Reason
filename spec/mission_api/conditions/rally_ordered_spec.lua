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
	[1] = { name = "armlab", isFactory = true },
	[2] = { name = "corfast" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local rallyOrdered = MissionSpecEnv.include(env, "luarules/mission_api/conditions/rally_ordered.lua")
local onUnitCommand = rallyOrdered.callins.UnitCommand

describe("mission_api.conditions.rally_ordered", function()
	before_each(function()
		-- By default the factory does not queue this command (it consumes it, so it's not a rally order),
		-- unless a test overrides FindUnitCmdDesc/GetUnitCmdDescs.
		env.Spring.FindUnitCmdDesc = function()
			return nil
		end
		env.Spring.GetUnitCmdDescs = function()
			return { { queueing = false } }
		end
	end)

	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local function order(condition, context, cmdID, cmdParams, opts)
		opts = opts or {}
		GG["MissionAPI"].issuingOrders = opts.issuingOrders
		onUnitCommand(
			condition,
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
		assert.are.equal("RallyOrdered", rallyOrdered.type)
		local names, required = {}, {}
		for _, parameter in ipairs(rallyOrdered.parameters) do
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
		assert.is_nil(rallyOrdered.parameters.requiresOneOf)
	end)

	it("does not fire for a non-factory unit", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [2] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 },
			{
				unitDefID = 2,
			}
		)
		assert.are.equal(0, fired())
	end)

	it("filters by command", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.RECLAIM,
			{ 1, 2, 3, 4 }
		)
		assert.are.equal(0, fired())
	end)

	it("does not fire when the factory itself executes the command", function()
		local context, fired = newContext()
		env.Spring.FindUnitCmdDesc = function()
			return 1
		end
		env.Spring.GetUnitCmdDescs = function()
			return { { queueing = false } }
		end
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("fires when the factory relays the command as a rally order", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(1, fired())
	end)

	it("fires on a rally order inserted into the queue", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 },
			{ fromInsert = { alt = true } }
		)
		assert.are.equal(1, fired())
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitName = "factory" } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		-- unitDefID 1 = armlab
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [2] = true } } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true }, teamName = 9 } }),
			context,
			CMD.MOVE,
			{ 0, 0, 0 }
		)
		assert.are.equal(0, fired())
	end)

	it("fires on any relayed command when command is CMD.ANY", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.ANY, includeUnit = { unitDefName = { [1] = true } } }),
			context,
			CMD.RECLAIM,
			{ 1, 2, 3, 4 }
		)
		assert.are.equal(1, fired())
	end)

	it("filters mission-issued orders by default", function()
		local context, fired = newContext()
		order(
			newCondition({ command = CMD.MOVE, includeUnit = { unitDefName = { [1] = true } } }),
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
			newCondition({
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
end)

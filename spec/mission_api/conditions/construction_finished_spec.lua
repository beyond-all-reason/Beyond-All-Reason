local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time (so, here)
-- and UnitDefs inside its handler. The gadget filters spawned units via WasUnderConstruction.
MissionApiBuilder.new():Install()

local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armsolar" },
	[2] = { name = "armwin" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local constructionFinished = MissionSpecEnv.include(env, "luarules/mission_api/conditions/construction_finished.lua")
local onUnitFinished = constructionFinished.callins.UnitFinished

describe("mission_api.conditions.construction_finished", function()
	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local function finished(condition, context, unitDefID, unitTeam)
		onUnitFinished(condition, context, 100, unitDefID, unitTeam)
	end

	it("declares its type and parameters", function()
		assert.are.equal("ConstructionFinished", constructionFinished.type)
		local names = {}
		for _, parameter in ipairs(constructionFinished.parameters) do
			names[parameter.name] = true
		end
		assert.is_true(names.includeUnit)
		assert.is_true(names.excludeUnit)
		assert.is_nil(constructionFinished.parameters.requiresOneOf)
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		finished(newCondition({ includeUnit = { unitName = "powerplant" } }), context, 1, 0)
		assert.are.equal(0, fired())
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 2, 0) -- unitDefID 2 = armwin
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 9)
		assert.are.equal(0, fired())
	end)

	it("fires for a matching completed unit", function()
		local context, fired = newContext()
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0)
		assert.are.equal(1, fired())
	end)

	it("does not fire for a unit that was never under construction (spawned, etc)", function()
		local context, fired = newContext()
		context.WasUnderConstruction = {} -- gives nil
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0)
		assert.are.equal(0, fired())
	end)

	it("does not fire when finished on a team allied with teamName", function()
		local context, fired = newContext()
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 2) -- team 2 allied with 0
		assert.are.equal(0, fired())
	end)

	it("does not fire when finished on a team hostile to teamName", function()
		local context, fired = newContext()
		finished(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 3)
		assert.are.equal(0, fired())
	end)
end)

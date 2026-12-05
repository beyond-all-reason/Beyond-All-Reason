local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time (so, here),
-- Game.envDamageTypes from the harness, and Spring / UnitDefs inside its handlers.
MissionApiBuilder.new():Install()

local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armsolar" },
	[2] = { name = "armwin" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local productionCanceled = MissionSpecEnv.include(env, "luarules/mission_api/conditions/production_canceled.lua")
local onUnitDestroyed = productionCanceled.callins.UnitDestroyed
local onUnitTaken = productionCanceled.callins.UnitTaken

describe("mission_api.conditions.production_canceled", function()
	before_each(function()
		-- Default: the unit was still under construction (a nanoframe).
		env.Spring.GetUnitIsBeingBuilt = function()
			return true
		end
	end)

	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):WithInFactory(true):Build()
		return context, context.timesFired
	end

	local function canceled(condition, context, unitDefID, unitTeam, weaponDefID)
		weaponDefID = weaponDefID or Game.envDamageTypes.FactoryCancel
		onUnitDestroyed(condition, context, 100, unitDefID, unitTeam, nil, nil, nil, weaponDefID)
	end

	local function taken(condition, context, unitDefID, oldTeam, newTeam)
		onUnitTaken(condition, context, 100, unitDefID, oldTeam, newTeam)
	end

	it("declares its type and parameters", function()
		assert.are.equal("ProductionCanceled", productionCanceled.type)
		local names = {}
		for _, parameter in ipairs(productionCanceled.parameters) do
			names[parameter.name] = true
		end
		assert.is_true(names.includeUnit)
		assert.is_true(names.excludeUnit)
		assert.is_true(names.factoryName)
		assert.is_true(names.factoryDefName)
		assert.is_nil(productionCanceled.parameters.requiresOneOf)
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		canceled(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 2, 0) -- unitDefID 2 = armwin
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		canceled(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 9)
		assert.are.equal(0, fired())
	end)

	it("fires when a unit in production is canceled", function()
		local context, fired = newContext()
		canceled(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0)
		assert.are.equal(1, fired())
	end)

	it("does not fire for a nanoframe shot down in the factory", function()
		local context, fired = newContext()
		canceled(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 42) -- a real weaponDefID
		assert.are.equal(0, fired())
	end)

	it("defers factory filtering to context.IsBuildFrameOwner", function()
		local context, fired = newContext()
		context.IsBuildFrameOwner = function()
			return false
		end
		canceled(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, factoryDefName = "armlab" }),
			context,
			1,
			0
		)
		assert.are.equal(0, fired())
	end)

	it("fires for a buildee taken by an enemy team, for the team it was taken from", function()
		local context, fired = newContext()
		taken(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0, 9)
		assert.are.equal(1, fired())
	end)

	it("does not fire for a finished unit that is taken", function()
		env.Spring.GetUnitIsBeingBuilt = function()
			return false
		end
		local context, fired = newContext()
		taken(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 9)
		assert.are.equal(0, fired())
	end)

	it("does not fire for a nanoframe taken outside a factory", function()
		local context, fired = newContext()
		context.InFactory = function()
			return false
		end
		taken(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 9)
		assert.are.equal(0, fired())
	end)
end)

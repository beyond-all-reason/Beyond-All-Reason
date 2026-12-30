local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time, and
-- Spring.GetUnitIsBeingBuilt / Spring.GetUnitDefID / UnitDefs inside its handler.
MissionApiBuilder.new():Install()

-- Builder ids double as their own defIDs below, so UnitDefs is keyed by both. Maybe too confusing.
local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armpw" },
	[2] = { name = "armck" },
	[10] = { name = "armlab", isFactory = true },
	[11] = { name = "armvp", isFactory = true },
	[20] = { name = "armck" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local productionStarted = MissionSpecEnv.include(env, "luarules/mission_api/conditions/production_started.lua")
local onUnitCreated = productionStarted.callins.UnitCreated

describe("mission_api.conditions.production_started", function()
	before_each(function()
		-- Default: a factory just put its buildee on the build pad.
		env.Spring.GetUnitIsBeingBuilt = function()
			return true
		end
		env.Spring.GetUnitDefID = function(unitID)
			return unitID
		end
	end)

	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	-- unitID 100 is the buildee
	-- builderID carries the factory's defID anyway so this is double-used; see GetUnitDefID above.
	local function produced(condition, context, unitDefID, unitTeam, builderID)
		onUnitCreated(condition, context, 100, unitDefID, unitTeam, builderID)
	end

	it("declares its type and parameters", function()
		assert.are.equal("ProductionStarted", productionStarted.type)
		local names = {}
		for _, parameter in ipairs(productionStarted.parameters) do
			names[parameter.name] = parameter.required
		end
		assert.is_true(names.includeUnit)
		assert.is_false(names.excludeUnit)
		assert.is_false(names.factoryName)
		assert.is_false(names.factoryDefName)
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 2, 0, 10) -- unitDefID 2 = armck
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 9, 10)
		assert.are.equal(0, fired())
	end)

	it("filters by factoryDefName", function()
		local context, fired = newContext()
		produced(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, factoryDefName = "armvp" }),
			context,
			1,
			0,
			10
		) -- factory 10 = armlab
		assert.are.equal(0, fired())
		produced(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, factoryDefName = "armlab" }),
			context,
			1,
			0,
			10
		)
		assert.are.equal(1, fired())
	end)

	it("filters by factoryName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		produced(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, factoryName = "botlab" }),
			context,
			1,
			0,
			10
		)
		assert.are.equal(0, fired())
	end)

	it("fires for a matching production", function()
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0, 10)
		assert.are.equal(1, fired())
	end)

	it("fires once per buildee, so a queue of them fires once each", function()
		local context, fired = newContext()
		local watchThePawns = newCondition({ includeUnit = { unitDefName = { [1] = true } } })
		produced(watchThePawns, context, 1, 0, 10)
		produced(watchThePawns, context, 1, 0, 10)
		assert.are.equal(2, fired())
	end)

	it("does not fire for a build frame placed by a constructor", function()
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 20) -- builder 20 = armck
		assert.are.equal(0, fired())
	end)

	it("does not fire for a unit that has no builder", function()
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, nil)
		assert.are.equal(0, fired())
	end)

	it("does not fire for a unit that is not being built", function()
		env.Spring.GetUnitIsBeingBuilt = function()
			return false
		end
		local context, fired = newContext()
		produced(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 10)
		assert.are.equal(0, fired())
	end)
end)

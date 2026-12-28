local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time, and
-- Spring.GetUnitIsBeingBuilt / UnitDefs / Spring.GetUnitDefID inside its handler.
MissionApiBuilder.new():Install()

-- Builder ids double as their own defIDs below, so UnitDefs is keyed by both. Maybe too confusing.
local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armsolar" },
	[2] = { name = "armwin" },
	[10] = { name = "armck" },
	[11] = { name = "corck" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local constructionStarted = MissionSpecEnv.include(env, "luarules/mission_api/conditions/construction_started.lua")
local callins = ConditionContextBuilder.DispatchedCallins(constructionStarted.callins)
local onUnitCreated = callins.UnitCreated
local onBuildAssisted = callins.BuildAssisted -- Custom callin from the trigger gadget.

describe("mission_api.conditions.construction_started", function()
	before_each(function()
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

	-- Each built context has separate construction starts.
	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	-- unitID 100 is the nanoframe
	-- builderID carries the builder's defID anyway so this is double-used; see GetUnitDefID above; maybe too confusing.
	local function created(condition, context, unitDefID, unitTeam, builderID)
		onUnitCreated(condition, context, 100, unitDefID, unitTeam, builderID)
	end

	-- goes through AllowUnitCreation => is rejected but becomes a build-assist.
	local function assisted(condition, context, unitDefID, unitTeam, builderID)
		onBuildAssisted(condition, context, 100, unitDefID, unitTeam, builderID)
	end

	it("declares its type and parameters", function()
		assert.are.equal("ConstructionStarted", constructionStarted.type)
		local names = {}
		for _, parameter in ipairs(constructionStarted.parameters) do
			names[parameter.name] = true
		end
		assert.is_true(names.includeUnit)
		assert.is_true(names.excludeUnit)
		assert.is_true(names.builderName)
		assert.is_true(names.builderDefName)
	end)

	it("declares both a build frame and a build-assist call-in", function()
		assert.is_function(onUnitCreated)
		assert.is_function(onBuildAssisted)
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		created(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 2, 0, 10) -- unitDefID 2 = armwin
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		created(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 9, 10)
		assert.are.equal(0, fired())
	end)

	it("filters by builderDefName", function()
		local context, fired = newContext()
		created(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "corck" }),
			context,
			1,
			0,
			10
		) -- builder 10 = armck
		assert.are.equal(0, fired())
		created(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "armck" }),
			context,
			1,
			0,
			10
		)
		assert.are.equal(1, fired())
	end)

	it("filters by builderName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		created(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderName = "engineer" }),
			context,
			1,
			0,
			10
		)
		assert.are.equal(0, fired())
	end)

	it("does not fire for a unit that is not being built", function()
		env.Spring.GetUnitIsBeingBuilt = function()
			return false
		end
		local context, fired = newContext()
		created(newCondition({ includeUnit = { unitDefName = { [1] = true } } }), context, 1, 0, 10)
		assert.are.equal(0, fired())
	end)

	it("fires for a matching construction", function()
		local context, fired = newContext()
		created(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0, 10)
		assert.are.equal(1, fired())
	end)

	it("does not fire a builder-filtered trigger when there is no builder", function()
		local context, fired = newContext()
		created(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "armck" }),
			context,
			1,
			0,
			nil
		)
		assert.are.equal(0, fired())
	end)

	it("fires for a matching build-assist", function()
		local context, fired = newContext()
		assisted(newCondition({ includeUnit = { unitDefName = { [1] = true }, teamName = 0 } }), context, 1, 0, 10)
		assert.are.equal(1, fired())
	end)

	it("filters a build-assist by its assisting builder", function()
		local context, fired = newContext()
		assisted(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "corck" }),
			context,
			1,
			0,
			10
		) -- builder 10 = armck
		assert.are.equal(0, fired())
		assisted(
			newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "armck" }),
			context,
			1,
			0,
			10
		)
		assert.are.equal(1, fired())
	end)

	it("fires for an assist when the build frame itself did not match", function()
		local context, fired = newContext()
		local watchTheCorck = newCondition({ includeUnit = { unitDefName = { [1] = true } }, builderDefName = "corck" })
		created(watchTheCorck, context, 1, 0, 10) -- placed by armck, so no match
		assert.are.equal(0, fired())
		assisted(watchTheCorck, context, 1, 0, 11) -- joined by corck
		assert.are.equal(1, fired())
	end)

	it("does not fire again for a buildee it already started on", function()
		local context, fired = newContext()
		local watchTheSolar = newCondition({ includeUnit = { unitDefName = { [1] = true } } })
		created(watchTheSolar, context, 1, 0, 10)
		assisted(watchTheSolar, context, 1, 0, 11)
		assert.are.equal(1, fired())
	end)

	it("fires once for a buildee no matter how many builders join it", function()
		local context, fired = newContext()
		local watchTheSolar = newCondition({ includeUnit = { unitDefName = { [1] = true } } })
		assisted(watchTheSolar, context, 1, 0, 10)
		assisted(watchTheSolar, context, 1, 0, 11)
		assert.are.equal(1, fired())
	end)

	it("requests an activation for each builder, since any of them can be refused", function()
		local context = newContext()
		local requestCount = 0
		context.ActivateTriggerOncePerBuildee = function()
			requestCount = requestCount + 1
		end
		local watchTheSolar = newCondition({ includeUnit = { unitDefName = { [1] = true } } })
		created(watchTheSolar, context, 1, 0, 10)
		assisted(watchTheSolar, context, 1, 0, 11)
		assert.are.equal(2, requestCount)
	end)

	it("fires for a later builder when the first activation is refused", function()
		local valid = false
		local context = ConditionContextBuilder.new()
			:WithEnv(env)
			:WithActivationResult(function()
				return valid
			end)
			:Build()
		local watchTheSolar = newCondition({ includeUnit = { unitDefName = { [1] = true } } })

		created(watchTheSolar, context, 1, 0, 10)
		assert.are.equal(0, context.timesFired())

		valid = true
		assisted(watchTheSolar, context, 1, 0, 11)
		assert.are.equal(1, context.timesFired())
	end)
end)

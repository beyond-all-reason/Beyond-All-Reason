local FeatureDefsBuilder = VFS.Include("spec/builders/feature_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time, and FeatureDefs inside its handler.
MissionApiBuilder.new():Install()

local featureDefs = FeatureDefsBuilder.new():WithFeatureDefs({
	[1] = { name = "treetype1" },
	[2] = { name = "rock1" },
})
env.FeatureDefs = featureDefs:GetFeatureDefsByID()

local featureReclaimed = MissionSpecEnv.include(env, "luarules/mission_api/conditions/feature_reclaimed.lua")
local onFeatureDestroyed = featureReclaimed.callins.FeatureDestroyed

describe("mission_api.conditions.feature_reclaimed", function()
	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():Build()
		return context, context.timesFired
	end

	local function destroyed(condition, context, featureDefID, attackerAllyTeamID, reclaimerTeamID, reclaimLeft)
		onFeatureDestroyed(condition, context, 100, featureDefID, attackerAllyTeamID, reclaimerTeamID, reclaimLeft)
	end

	it("declares its type and parameters", function()
		assert.are.equal("FeatureReclaimed", featureReclaimed.type)
		local names = {}
		for _, parameter in ipairs(featureReclaimed.parameters) do
			names[parameter.name] = true
		end
		assert.is_true(names.featureName)
		assert.is_true(names.featureDefName)
		assert.is_true(names.teamName)
		assert.is_true(names.area)
		assert.are.same(
			{ "featureName", "featureDefName", "teamName", "area" },
			featureReclaimed.parameters.requiresOneOf
		)
	end)

	it("does not fire when destroyed outright (no reclaimer)", function()
		local context, fired = newContext()
		destroyed(newCondition({ featureDefName = "treetype1" }), context, 1, 0, nil, nil)
		assert.are.equal(0, fired())
	end)

	it("does not fire when only partially reclaimed", function()
		local context, fired = newContext()
		destroyed(newCondition({ featureDefName = "treetype1" }), context, 1, nil, 2, 5)
		assert.are.equal(0, fired())
	end)

	it("filters by featureName", function()
		local context, fired = newContext()
		context.DoesFeatureHaveName = function()
			return false
		end
		destroyed(newCondition({ featureName = "landmark" }), context, 1, nil, 2, 0)
		assert.are.equal(0, fired())
	end)

	it("filters by featureDefName", function()
		local context, fired = newContext()
		destroyed(newCondition({ featureDefName = "rock1" }), context, 1, nil, 2, 0) -- featureDefID 1 = treetype1
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		destroyed(newCondition({ featureDefName = "treetype1", teamName = 5 }), context, 1, nil, 2, 0)
		assert.are.equal(0, fired())
	end)

	it("filters by area", function()
		local context, fired = newContext()
		context.IsFeatureInArea = function()
			return false
		end
		destroyed(newCondition({ area = { x = 0, z = 0, radius = 10 } }), context, 1, nil, 2, 0)
		assert.are.equal(0, fired())
	end)

	it("fires when the feature is fully reclaimed", function()
		local context, fired = newContext()
		destroyed(newCondition({ featureDefName = "treetype1", teamName = 2 }), context, 1, nil, 2, 0)
		assert.are.equal(1, fired())
	end)
end)

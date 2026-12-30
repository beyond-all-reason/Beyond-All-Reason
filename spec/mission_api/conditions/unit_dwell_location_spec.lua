local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new({
	UnitDefs = { [1] = { name = "armpw" } },
})
env.Spring.GetUnitDefID = function()
	return 1
end

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load, and Spring inside its handlers.
MissionApiBuilder.new():Install()

local unitDwellLocation = MissionSpecEnv.include(env, "luarules/mission_api/conditions/unit_dwell_location.lua")
local callins = ConditionContextBuilder.DispatchedCallins(unitDwellLocation.callins)
local onUnitsEnteredArea = callins.UnitsEnteredArea
local onUnitsLeftArea = callins.UnitsLeftArea
local onGameFramePost = callins.GameFramePost

describe("mission_api.conditions.unit_dwell_location", function()
	before_each(function()
		env.Spring.GetGameFrame = function()
			return 10
		end
		env.Spring.GetUnitIsDead = function()
			return false
		end
	end)

	local function buildCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local area = { x = 0, z = 0, radius = 100 }

	it("declares its type and parameters, requiring an area and duration", function()
		assert.are.equal("UnitDwellLocation", unitDwellLocation.type)
		local names, required = {}, {}
		for _, parameter in ipairs(unitDwellLocation.parameters) do
			names[parameter.name] = true
			if parameter.required then
				required[parameter.name] = true
			end
		end
		assert.are.same({ area = true, duration = true, includeUnit = true }, required)
		assert.is_true(names.includeUnit)
		assert.is_true(names.excludeUnit)
		assert.is_nil(unitDwellLocation.parameters.requiresOneOf)
	end)

	it("does not fire before the unit has dwelt for the full duration", function()
		local condition = buildCondition({ area = area, duration = 3, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 }) -- enters on frame 10
		onGameFramePost(condition, context, 11)
		onGameFramePost(condition, context, 12)
		assert.are.equal(0, fired())
	end)

	it("fires once the unit has dwelt for the full duration", function()
		local condition = buildCondition({ area = area, duration = 2, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 }) -- enters on frame 10
		onGameFramePost(condition, context, 11)
		onGameFramePost(condition, context, 12)
		assert.are.equal(1, fired())
	end)

	it("does not fire again for the same dwell once activated", function()
		local condition = buildCondition({ area = area, duration = 1, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 })
		onGameFramePost(condition, context, 11) -- fires here
		onGameFramePost(condition, context, 12)
		onGameFramePost(condition, context, 13)
		assert.are.equal(1, fired())
	end)

	it("stops requesting activations once its trigger is exhausted", function()
		local condition = TriggerBuilder.new()
			:WithParameters({ area = area, duration = 1, includeUnit = { unitDefName = { [1] = true } } })
			:WithSettings({ repeating = true, maxRepeats = 0 })
			:BuildCondition()
		condition.trigger.triggered = true
		condition.trigger.repeatCount = 1
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 })
		onGameFramePost(condition, context, 11)
		assert.are.equal(0, fired())
	end)

	it("restarts the dwell for a unit that leaves and re-enters", function()
		local condition = buildCondition({ area = area, duration = 2, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 }) -- enters on frame 10
		onGameFramePost(condition, context, 11)
		onUnitsLeftArea(condition, context, { 100 })
		env.Spring.GetGameFrame = function()
			return 12
		end
		onUnitsEnteredArea(condition, context, { 100 }) -- re-enters on frame 12
		onGameFramePost(condition, context, 13)
		assert.are.equal(0, fired())
		onGameFramePost(condition, context, 14)
		assert.are.equal(1, fired())
	end)

	it("does not start a dwell for a unit the filters reject", function()
		local condition = buildCondition({ area = area, duration = 1, includeUnit = { unitName = "scouts" } })
		local context, fired = newContext()
		context.IsUnitIncluded = function()
			return false
		end
		onUnitsEnteredArea(condition, context, { 100 })
		onGameFramePost(condition, context, 11)
		assert.are.equal(0, fired())
	end)

	it("does not fire for a unit that died while dwelling", function()
		local condition = buildCondition({ area = area, duration = 1, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 })
		env.Spring.GetUnitIsDead = function()
			return true
		end
		onGameFramePost(condition, context, 11)
		assert.are.equal(0, fired())
	end)

	it("does not fire for a unit that lost its name while dwelling", function()
		local condition = buildCondition({ area = area, duration = 1, includeUnit = { unitName = "scouts" } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 })
		context.DoesUnitHaveName = function()
			return false
		end
		onGameFramePost(condition, context, 11)
		assert.are.equal(0, fired())
	end)

	it("tracks multiple units independently", function()
		local condition = buildCondition({ area = area, duration = 1, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100, 101 })
		onGameFramePost(condition, context, 11)
		assert.are.equal(2, fired())
	end)

	it("fires a duration of 0 on the frame after entering", function()
		local condition = buildCondition({ area = area, duration = 0, includeUnit = { unitDefName = { [1] = true } } })
		local context, fired = newContext()
		onUnitsEnteredArea(condition, context, { 100 })
		onGameFramePost(condition, context, 10)
		assert.are.equal(0, fired())
		onGameFramePost(condition, context, 11)
		assert.are.equal(1, fired())
	end)
end)

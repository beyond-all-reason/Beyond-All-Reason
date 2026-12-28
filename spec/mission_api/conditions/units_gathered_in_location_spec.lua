local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local unitTeams, beingBuilt = {}, {}
---@type table<integer, boolean?>
local dead = {}
local looks = 0
local frameNumber = 0

-- unit_query captures these at its load.
local env = MissionSpecEnv.new({
	Spring = {
		GetUnitTeam = function(unitID)
			if dead[unitID] then
				return nil
			end
			return unitTeams[unitID] or 0
		end,
		GetUnitIsDead = function(unitID)
			return dead[unitID] == true
		end,
		GetUnitIsBeingBuilt = function(unitID)
			looks = looks + 1
			return beingBuilt[unitID] == true
		end,
		GetUnitDefID = function()
			return 1
		end,
		GetTeamUnits = function()
			return { 100, 101, 102 }
		end,
		GetTeamUnitDefCount = function()
			return 0
		end,
		GetGameFrame = function()
			return frameNumber
		end,
	},
})

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes and .UnitQuery at load.
MissionApiBuilder.new():Install(env)

local unitsGathered = MissionSpecEnv.include(env, "luarules/mission_api/conditions/units_gathered_in_location.lua")
local callins = ConditionContextBuilder.DispatchedCallins(unitsGathered.callins)

describe("mission_api.conditions.units_gathered_in_location", function()
	local tracking = GG["MissionAPI"].Modules.Tracking
	local area = { x = 0, z = 0, radius = 100 }

	before_each(function()
		unitTeams, beingBuilt, looks, frameNumber = {}, {}, 0, 0
		dead = {}
		for _, unitID in ipairs({ 100, 101, 102 }) do
			tracking.TrackUnit("squad", unitID)
		end
	end)

	after_each(function()
		tracking.UntrackUnitName("squad")
	end)

	local function squadCondition()
		return TriggerBuilder.new()
			:WithParameters({ area = area, includeUnit = { unitName = "squad", teamName = 0 } })
			:BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	-- Refuses a trigger that fired and does not repeat, as the gadget's ActivateTrigger does.
	local function gatedContext()
		local context = ConditionContextBuilder.new()
			:WithEnv(env)
			:WithActivationResult(function(condition)
				local trigger = condition.trigger
				if trigger.repeatCount > 0 and not trigger.settings.repeating then
					return false
				end
				trigger.repeatCount = trigger.repeatCount + 1
				return true
			end)
			:Build()
		return context, context.timesFired
	end

	local function frame(condition, context)
		frameNumber = frameNumber + 1
		callins.GameFramePost(condition, context, frameNumber)
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "UnitsGatheredInLocation",
			area = "Area!",
			includeUnit = "UnitFilter!",
			excludeUnit = "UnitFilters",
		}, summarizeSchema(unitsGathered))
	end)

	it("fires once, when the last of them gets inside, and not again while they stay", function()
		local condition = squadCondition()
		condition.trigger.settings.repeating = true
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		assert.are.equal(0, fired())

		callins.UnitsEnteredArea(condition, context, { 102 })
		frame(condition, context)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("fires again for each new gathering when it repeats", function()
		local condition = squadCondition()
		condition.trigger.settings.repeating = true
		local context, fired = gatedContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		for _ = 1, 2 do
			callins.UnitsLeftArea(condition, context, { 102 })
			frame(condition, context)
			callins.UnitsEnteredArea(condition, context, { 102 })
			frame(condition, context)
		end
		assert.are.equal(3, fired())
	end)

	it("fires once when it does not repeat, and stops looking at them", function()
		local condition = squadCondition()
		local context, fired = gatedContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		looks = 0
		callins.UnitsLeftArea(condition, context, { 102 })
		frame(condition, context)
		callins.UnitsEnteredArea(condition, context, { 102 })
		for _ = 1, 30 do
			frame(condition, context)
		end
		assert.are.equal(1, fired())
		assert.are.equal(0, looks)
	end)

	it("does not fire again when one of them dies inside", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		dead[102] = true
		callins.UnitDestroyed(condition, context, 102)
		tracking.UntrackUnitID(102)
		callins.UnitsLeftArea(condition, context, { 102 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not wait for a dead unit that still has its name", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		dead[102] = true
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not fire again when another unit walks out", function()
		local condition = squadCondition()
		local context, fired = newContext()
		context.DoesUnitHaveName = function(unitID)
			return unitID ~= 200
		end
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102, 200 })
		frame(condition, context)
		callins.UnitsLeftArea(condition, context, { 200 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("is not held up by other units in the area", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 200, 101, 102 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not look at them once it fired, while they stay", function()
		local condition = squadCondition()
		local context = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		looks = 0
		callins.UnitsEnteredArea(condition, context, { 200 })
		frame(condition, context)
		assert.are.equal(0, looks)
	end)

	it("does not look at them on a frame after nothing changed", function()
		local condition = squadCondition()
		local context = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		looks = 0
		frame(condition, context)
		context.DoesUnitHaveName = function()
			return false
		end
		callins.UnitDestroyed(condition, context, 300)
		frame(condition, context)
		assert.are.equal(0, looks)
	end)

	it("is not stirred by the end of a sight unit on a team it waits for", function()
		local condition =
			TriggerBuilder.new():WithParameters({ area = area, includeUnit = { teamName = 0 } }):BuildCondition()
		local context = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		looks = 0
		callins.UnitDestroyed(condition, context, 300, MissionSpecEnv.SIGHT_UNIT_DEF_ID, 0)
		frame(condition, context)
		assert.are.equal(0, looks)
	end)

	it("stops waiting for one that died outside", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		callins.UnitDestroyed(condition, context, 102)
		tracking.UntrackUnitID(102)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("stops waiting for one that was captured or given away outside", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		unitTeams[102] = 1
		callins.UnitGiven(condition, context, 102, 1, 1, 0)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not wait for one still being built", function()
		beingBuilt[102] = true
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("counts one built inside the area once it is finished", function()
		beingBuilt = { [100] = true, [101] = true, [102] = true }
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		beingBuilt = {}
		frame(condition, context)
		assert.are.equal(0, fired())

		callins.UnitFinished(condition, context, 102)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not fire once every one of them is gone", function()
		local condition = squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 200 })
		tracking.UntrackUnitName("squad")
		frame(condition, context)
		assert.are.equal(0, fired())
	end)

	it("asks a refused trigger again half a second later while they are all inside", function()
		local condition = squadCondition()
		local valid, asks = false, 0
		local context = ConditionContextBuilder.new()
			:WithEnv(env)
			:WithActivationResult(function()
				asks = asks + 1
				return valid
			end)
			:Build()
		callins.UnitsEnteredArea(condition, context, { 100, 101, 102 })
		frame(condition, context)
		valid = true
		for _ = 1, 14 do
			frame(condition, context)
		end
		assert.are.equal(1, asks)
		assert.are.equal(0, context.timesFired())

		frame(condition, context)
		frame(condition, context)
		assert.are.equal(2, asks)
		assert.are.equal(1, context.timesFired())
	end)

	it("keeps each condition to itself", function()
		local first, second = squadCondition(), squadCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(first, context, { 100, 101, 102 })
		callins.UnitsEnteredArea(second, context, { 100, 101 })
		frame(first, context)
		frame(second, context)
		assert.are.equal(1, fired())
	end)
end)

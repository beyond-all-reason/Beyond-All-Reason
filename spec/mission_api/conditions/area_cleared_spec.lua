local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

---@type table<integer, integer> unitID -> team and ally team, 1 when not listed
local unitTeams, unitAllyTeams = {}, {}
---@type table<integer, true>
local deadUnits = {}
local frameNumber = 0

local env = MissionSpecEnv.new({
	Spring = {
		GetUnitTeam = function(unitID)
			return unitTeams[unitID] or 1
		end,
		GetUnitAllyTeam = function(unitID)
			return unitAllyTeams[unitID] or 1
		end,
		GetUnitIsDead = function(unitID)
			return deadUnits[unitID] == true
		end,
		GetGameFrame = function()
			return frameNumber
		end,
	},
})

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load.
MissionApiBuilder.new():Install(env)

local areaCleared = MissionSpecEnv.include(env, "luarules/mission_api/conditions/area_cleared.lua")
local callins = ConditionContextBuilder.DispatchedCallins(areaCleared.callins)

describe("mission_api.triggers.area_cleared", function()
	local area = { x = 0, z = 0, radius = 100 }

	before_each(function()
		unitTeams, unitAllyTeams, deadUnits, frameNumber = {}, {}, {}, 0
	end)

	local function teamCondition()
		return TriggerBuilder.new():WithParameters({ area = area, includeUnit = { teamName = 1 } }):BuildCondition()
	end

	local function allianceCondition()
		return TriggerBuilder.new():WithParameters({ area = area, includeUnit = { allianceName = 1 } }):BuildCondition()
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

	local function clearOnce(condition, context, unitID)
		callins.UnitsEnteredArea(condition, context, { unitID })
		frame(condition, context)
		callins.UnitsLeftArea(condition, context, { unitID })
		frame(condition, context)
	end

	it("declares its type and parameters", function()
		assert.are.same({
			type = "AreaCleared",
			area = "Area!",
			includeUnit = "UnitFilter!",
			excludeUnit = "UnitFilters",
		}, summarizeSchema(areaCleared))
	end)

	it("fires when the last of them is gone, and not before", function()
		local condition = teamCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100, 101 })
		callins.UnitsLeftArea(condition, context, { 100 })
		frame(condition, context)
		assert.are.equal(0, fired())

		callins.UnitsLeftArea(condition, context, { 101 })
		frame(condition, context)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("never fires for an area nobody of theirs was in", function()
		local condition = teamCondition()
		local context, fired = newContext()
		callins.UnitsLeftArea(condition, context, { 100 })
		frame(condition, context)
		assert.are.equal(0, fired())
	end)

	it("fires once when it does not repeat, and each time when it does", function()
		local once = teamCondition()
		local context, fired = gatedContext()
		clearOnce(once, context, 100)
		clearOnce(once, context, 101)
		assert.are.equal(1, fired())

		local repeating = teamCondition()
		repeating.trigger.settings.repeating = true
		context, fired = gatedContext()
		clearOnce(repeating, context, 100)
		clearOnce(repeating, context, 101)
		assert.are.equal(2, fired())
	end)

	it("asks a refused trigger again half a second later", function()
		local condition = teamCondition()
		local asked, accept = 0, false
		local context = ConditionContextBuilder.new()
			:WithEnv(env)
			:WithActivationResult(function()
				asked = asked + 1
				return accept
			end)
			:Build()
		clearOnce(condition, context, 100)
		frame(condition, context)
		assert.are.equal(1, asked)

		accept = true
		for _ = 1, 0.5 * Game.gameSpeed do
			frame(condition, context)
		end
		assert.are.equal(2, asked)
		frame(condition, context)
		assert.are.equal(2, asked)
	end)

	it("asks a refused trigger again when a unit crosses the empty area before the refusal arrives", function()
		local condition = teamCondition()
		local asked, refuse = 0, nil
		local context = newContext()
		context.ActivateTrigger = function(_, onTryActivate)
			asked = asked + 1
			refuse = function()
				onTryActivate(condition, context, false)
			end
		end
		clearOnce(condition, context, 100)
		callins.UnitsEnteredArea(condition, context, { 101 })
		callins.UnitsLeftArea(condition, context, { 101 })
		refuse()
		assert.are.equal(1, asked)

		frame(condition, context)
		assert.are.equal(2, asked)
	end)

	it("with an alliance alone, counts only that alliance's units", function()
		local condition = allianceCondition()
		local context, fired = newContext()
		unitAllyTeams[200] = 0
		callins.UnitsEnteredArea(condition, context, { 100, 200 })
		frame(condition, context)
		callins.UnitsLeftArea(condition, context, { 100 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("does not count a unit excludeUnit matches", function()
		local condition = TriggerBuilder.new()
			:WithParameters({ area = area, includeUnit = { allianceName = 1 }, excludeUnit = { { teamName = 5 } } })
			:BuildCondition()
		local context, fired = newContext()
		unitTeams[300] = 5
		callins.UnitsEnteredArea(condition, context, { 100, 300 })
		frame(condition, context)
		callins.UnitsLeftArea(condition, context, { 100 })
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("with an alliance alone, a unit inside that changes sides is gone, or holds the area", function()
		local condition = allianceCondition()
		local context, fired = newContext()
		unitAllyTeams[200] = 0
		callins.UnitsEnteredArea(condition, context, { 100, 200 })
		frame(condition, context)

		-- The other side's unit is captured, then theirs dies: still held.
		callins.MetaUnitRemoved(condition, context, 200)
		unitAllyTeams[200] = 1
		callins.MetaUnitAdded(condition, context, 200)
		callins.UnitsLeftArea(condition, context, { 100 })
		frame(condition, context)
		assert.are.equal(0, fired())

		callins.MetaUnitRemoved(condition, context, 200)
		unitAllyTeams[200] = 0
		callins.MetaUnitAdded(condition, context, 200)
		frame(condition, context)
		assert.are.equal(1, fired())
	end)

	it("fires when the last of them dies inside", function()
		local condition = teamCondition()
		local context, fired = newContext()
		callins.UnitsEnteredArea(condition, context, { 100 })
		frame(condition, context)

		callins.MetaUnitRemoved(condition, context, 100)
		deadUnits[100] = true
		frame(condition, context)
		assert.are.equal(1, fired())
		assert.is_nil(context.OccupiedAreas[condition].unitIDs[100])
	end)

	it("ignores a unit outside the area changing team", function()
		local condition = teamCondition()
		local context = newContext()
		callins.UnitsEnteredArea(condition, context, { 100 })
		frame(condition, context)

		callins.MetaUnitRemoved(condition, context, 999)
		assert.is_false(context.OccupiedAreas[condition].dirty)
	end)
end)

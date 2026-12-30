local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time (so here), and
-- UnitDefs / Spring.GetUnitIsBeingBuilt / Spring.GetUnitTeam / Spring.GetUnitDefID in its handlers.
MissionApiBuilder.new():Install()

local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armsolar" },
	[2] = { name = "armwar" },
})
env.UnitDefs = unitDefs:GetUnitDefsByID()

local constructionProgress = MissionSpecEnv.include(env, "luarules/mission_api/conditions/construction_progress.lua")
local onUnitBuildStep = constructionProgress.callins.UnitBuildStepPost
local onMetaUnitRemoved = constructionProgress.callins.MetaUnitRemoved

describe("mission_api.conditions.construction_progress", function()
	---@type table<integer, table>
	local world -- The trigger tracks units so that decay and reclaim do not rearm them.

	before_each(function()
		world = {}

		env.Spring.GetUnitTeam = function(unitID)
			local unit = world[unitID]
			return unit and unit.team
		end

		env.Spring.GetUnitDefID = function(unitID)
			local unit = world[unitID]
			return unit and unit.defID
		end

		env.Spring.GetUnitIsBeingBuilt = function(unitID)
			local unit = world[unitID]
			if not unit then
				return nil, nil
			end
			return unit.beingBuilt, unit.buildProgress
		end
	end)

	local function newCondition(parameters, settings)
		return TriggerBuilder.new():WithParameters(parameters):WithSettings(settings):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	-- The part is the frame's net build step for the unit, and defaults to a small gain.
	local function step(condition, context, unitID, part)
		onUnitBuildStep(condition, context, unitID, part or 0.1)
	end

	local function removed(condition, context, unitID)
		onMetaUnitRemoved(condition, context, unitID)
	end

	-- Puts a unit under construction, on team 0, at the given progress.
	local function building(unitID, buildProgress, teamID, unitDefID)
		world[unitID] = {
			team = teamID or 0,
			defID = unitDefID or 1,
			beingBuilt = true,
			buildProgress = buildProgress,
		}
	end

	-- Puts a finished unit on team 0, as a unit spawned whole or built before the trigger.
	local function finished(unitID, teamID, unitDefID)
		world[unitID] = {
			team = teamID or 0,
			defID = unitDefID or 1,
			beingBuilt = false,
			buildProgress = 1.0,
		}
	end

	it("declares its type and parameters", function()
		assert.are.equal("ConstructionProgress", constructionProgress.type)
		local required = {}
		for _, parameter in ipairs(constructionProgress.parameters) do
			required[parameter.name] = parameter.required
		end
		assert.is_true(required.progress)
		assert.is_true(required.includeUnit)
		assert.is_false(required.excludeUnit)
		assert.is_nil(constructionProgress.parameters.requiresOneOf)
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		building(100, 0.9, 0, 2)
		step(
			newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 }),
			context,
			100
		)
		assert.are.equal(0, fired())
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		building(100, 0.6)
		step(newCondition({ includeUnit = { teamName = 0, unitName = "target" }, progress = 0.5 }), context, 100)
		assert.are.equal(0, fired())
	end)

	it("filters by teamName", function()
		local context, fired = newContext()
		building(100, 0.6, 1)
		step(
			newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 }),
			context,
			100
		)
		assert.are.equal(0, fired())
	end)

	it("watches every team when teamName is omitted", function()
		local context, fired = newContext()
		building(100, 0.6, 1)
		step(newCondition({ progress = 0.5, includeUnit = { unitDefName = { [1] = true } } }), context, 100)
		assert.are.equal(1, fired())
	end)

	it("fires when a unit under construction reaches the threshold", function()
		local context, fired = newContext()
		building(100, 0.6)
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })
		step(condition, context, 100)
		step(condition, context, 100)
		assert.are.equal(1, fired())
	end)

	it("does not fire while a unit is below the threshold", function()
		local context, fired = newContext()
		building(100, 0.4)
		step(
			newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 }),
			context,
			100
		)
		assert.are.equal(0, fired())
	end)

	it("never fires for a unit never seen under construction, as repair steps it", function()
		local context, fired = newContext()
		finished(100)
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })
		step(condition, context, 100)
		step(condition, context, 100)
		assert.are.equal(0, fired())
	end)

	it("fires at full progress as a tracked unit finishes (progress = 1.0)", function()
		local context, fired = newContext()
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 1.0 })
		building(100, 0.9)
		step(condition, context, 100)
		assert.are.equal(0, fired())
		finished(100)
		step(condition, context, 100)
		step(condition, context, 100)
		assert.are.equal(1, fired())
	end)

	it("counts a unit once, even if it dips below the threshold and recrosses", function()
		local context, fired = newContext()
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })
		building(100, 0.6)
		step(condition, context, 100)
		world[100].buildProgress = 0.3
		step(condition, context, 100)
		world[100].buildProgress = 0.6
		step(condition, context, 100)
		assert.are.equal(1, fired())
	end)

	it("latches a unit that crosses unnamed, so that naming it later cannot fire", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		local condition = newCondition({ includeUnit = { teamName = 0, unitName = "target" }, progress = 0.5 })
		building(100, 0.6)
		step(condition, context, 100)
		assert.are.equal(0, fired())

		context.DoesUnitHaveName = function()
			return true
		end
		world[100].buildProgress = 0.8
		step(condition, context, 100)
		assert.are.equal(0, fired())
	end)

	it("counts each distinct unit as it crosses the threshold over time", function()
		local context, fired = newContext()
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })

		building(100, 0.6)
		step(condition, context, 100)
		assert.are.equal(1, fired())

		building(101, 0.6)
		step(condition, context, 101)
		assert.are.equal(2, fired())

		building(102, 0.6)
		step(condition, context, 102)
		assert.are.equal(3, fired())
	end)

	it("fires for each unit that crosses in the same frame", function()
		local context, fired = newContext()
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })
		building(100, 0.6)
		building(101, 0.8)
		step(condition, context, 100)
		step(condition, context, 101)
		assert.are.equal(2, fired())
	end)

	it("ignores a unit that is gone by the end of the frame", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitDefName = { [1] = true } } })
		building(100, 0.6)
		world[100] = nil
		step(condition, context, 100)
		assert.are.equal(0, fired())
	end)

	it("forgets a unit when it is removed, so a reused unit ID arms again", function()
		local context, fired = newContext()
		local condition = newCondition({ includeUnit = { teamName = 0, unitDefName = { [1] = true } }, progress = 0.5 })
		building(100, 0.6)
		step(condition, context, 100)
		assert.are.equal(1, fired())

		removed(condition, context, 100)
		assert.is_nil(context.ConstructionState[condition][100])

		building(100, 0.6)
		step(condition, context, 100)
		assert.are.equal(2, fired())
	end)
end)

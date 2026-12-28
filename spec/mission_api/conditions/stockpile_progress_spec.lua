local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local NUKE = 10
local GUN = 11
local POLL_FRAMES = 15

local unitDefs = UnitDefsBuilder.new():WithUnitDefs({
	[1] = { name = "armsilo", weapons = { { weaponDef = NUKE } } },
	[2] = { name = "corsilo", weapons = { { weaponDef = NUKE } } },
	[3] = { name = "armwar", weapons = { { weaponDef = GUN } } },
})

local env = MissionSpecEnv.new({
	UnitDefs = unitDefs:GetUnitDefsByID(),
	WeaponDefs = {
		[NUKE] = { name = "nuclear_missile", stockpile = true },
		[GUN] = { name = "emg", stockpile = false },
	},
})

MissionApiBuilder.new():Install()

local stockpileProgress = MissionSpecEnv.include(env, "luarules/mission_api/conditions/stockpile_progress.lua")
local callins = stockpileProgress.callins

describe("mission_api.conditions.stockpile_progress", function()
	local progressByUnit ---@type table<integer, number>
	local frame ---@type integer

	before_each(function()
		progressByUnit = {}
		frame = 0
		env.Spring.GetUnitStockpile = function(unitID)
			local progress = progressByUnit[unitID] ---@type number?
			if progress then
				return 0, 1, progress
			end
		end
	end)

	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local function added(condition, context, unitID, unitDefID, progress)
		progressByUnit[unitID] = progress or 0
		callins.MetaUnitAdded(condition, context, unitID, unitDefID)
	end

	local function removed(condition, context, unitID)
		progressByUnit[unitID] = nil
		callins.MetaUnitRemoved(condition, context, unitID)
	end

	local function completed(condition, context, unitID, unitDefID)
		callins.StockpileChanged(condition, context, unitID, unitDefID, 0, 1, 0, 1)
	end

	-- Advances to the next poll with the unit's progress at the given value.
	local function poll(condition, context, unitID, progress)
		progressByUnit[unitID] = progress
		frame = frame + POLL_FRAMES
		callins.GameFramePost(condition, context, frame)
	end

	it("declares its type and parameters", function()
		assert.are.equal("StockpileProgress", stockpileProgress.type)
		local required = {}
		for _, parameter in ipairs(stockpileProgress.parameters) do
			required[parameter.name] = parameter.required
		end
		assert.are.same({ progress = true, includeUnit = true, excludeUnit = false }, required)
	end)

	it("fires when the progress crosses the threshold", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1)
		poll(condition, context, 100, 0.3)
		assert.are.equal(0, fired())
		poll(condition, context, 100, 0.6)
		assert.are.equal(1, fired())
		poll(condition, context, 100, 0.8)
		assert.are.equal(1, fired())
	end)

	it("reads the progress only on poll frames", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1)
		progressByUnit[100] = 0.6
		callins.GameFramePost(condition, context, POLL_FRAMES - 1)
		assert.are.equal(0, fired())
		callins.GameFramePost(condition, context, POLL_FRAMES)
		assert.are.equal(1, fired())
	end)

	it("fires for an item that completed between polls from below the threshold", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1, 0.3)
		completed(condition, context, 100, 1)
		poll(condition, context, 100, 0.1)
		assert.are.equal(1, fired())
	end)

	it("fires twice when the next item also passes the threshold before the poll", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1, 0.3)
		completed(condition, context, 100, 1)
		poll(condition, context, 100, 0.6)
		assert.are.equal(2, fired())
	end)

	it("does not fire again for an item it fired for before it completed", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1, 0.3)
		poll(condition, context, 100, 0.6)
		completed(condition, context, 100, 1)
		poll(condition, context, 100, 0.1)
		assert.are.equal(1, fired())
	end)

	it("tracks only units that can stockpile", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 3)
		poll(condition, context, 100, 0.6)
		assert.are.equal(0, fired())
		assert.is_nil(context.StockpileState[condition])
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitDefName = { [1] = true } } })
		added(condition, context, 100, 2)
		poll(condition, context, 100, 0.6)
		assert.are.equal(0, fired())
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function()
			return false
		end
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1)
		poll(condition, context, 100, 0.6)
		assert.are.equal(0, fired())
	end)

	it("fires for the team that a unit leaves before the poll, and not for the team that it joins", function()
		for _, finishesItem in ipairs({ true, false }) do
			local oldTeamContext, firedForOldTeam = newContext()
			local newTeamContext, firedForNewTeam = newContext()
			local oldTeamCondition = newCondition({ progress = 0.5, includeUnit = { teamName = 1 } })
			local newTeamCondition = newCondition({ progress = 0.5, includeUnit = { teamName = 2 } })
			env.Spring.GetUnitTeam = function()
				return 2
			end
			added(oldTeamCondition, oldTeamContext, 100, 1, 0.3)
			added(newTeamCondition, newTeamContext, 100, 1, 0.3)
			if finishesItem then
				completed(oldTeamCondition, oldTeamContext, 100, 1)
				completed(newTeamCondition, newTeamContext, 100, 1)
			end
			progressByUnit[100] = finishesItem and 0.1 or 0.6

			callins.MetaUnitRemoved(oldTeamCondition, oldTeamContext, 100, 1, 1)
			callins.MetaUnitRemoved(newTeamCondition, newTeamContext, 100, 1, 1)
			added(oldTeamCondition, oldTeamContext, 100, 1, progressByUnit[100])
			added(newTeamCondition, newTeamContext, 100, 1, progressByUnit[100])
			poll(oldTeamCondition, oldTeamContext, 100, progressByUnit[100])
			poll(newTeamCondition, newTeamContext, 100, progressByUnit[100])
			assert.are.same({ 1, 0 }, { firedForOldTeam(), firedForNewTeam() })
		end
	end)

	it("forgets a unit once it is removed", function()
		local context, fired = newContext()
		local condition = newCondition({ progress = 0.5, includeUnit = { unitName = "silo" } })
		added(condition, context, 100, 1)
		removed(condition, context, 100)
		assert.is_nil(context.StockpileState[condition])
		poll(condition, context, 100, 0.6)
		assert.are.equal(0, fired())
	end)
end)

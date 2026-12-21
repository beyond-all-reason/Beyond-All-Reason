local UnitDefsBuilder = VFS.Include("spec/builders/unit_defs_builder.lua")
local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local NUKE = 10
local GUN = 11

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

local stockpileCount = MissionSpecEnv.include(env, "luarules/mission_api/conditions/stockpile_count.lua")
local onStockpileChanged = stockpileCount.callins.StockpileChanged

describe("mission_api.conditions.stockpile_count", function()
	local function newCondition(parameters)
		return TriggerBuilder.new():WithParameters(parameters):BuildCondition()
	end

	local function newContext()
		local context = ConditionContextBuilder.new():WithEnv(env):Build()
		return context, context.timesFired
	end

	local function changed(condition, context, unitID, unitDefID, oldCount, newCount)
		onStockpileChanged(condition, context, unitID, unitDefID, 0, 1, oldCount, newCount)
	end

	it("declares its type and parameters", function()
		assert.are.equal("StockpileCount", stockpileCount.type)
		local required = {}
		for _, parameter in ipairs(stockpileCount.parameters) do
			required[parameter.name] = parameter.required
		end
		assert.are.same({ count = true, includeUnit = true, excludeUnit = false }, required)
	end)

	it("fires when the count rises to the threshold", function()
		local context, fired = newContext()
		local condition = newCondition({ count = 2 })
		changed(condition, context, 100, 1, 0, 1)
		assert.are.equal(0, fired())
		changed(condition, context, 100, 1, 1, 2)
		assert.are.equal(1, fired())
	end)

	it("fires again when a fired item is restocked to the threshold", function()
		local context, fired = newContext()
		local condition = newCondition({ count = 2 })
		changed(condition, context, 100, 1, 1, 2)
		changed(condition, context, 100, 1, 2, 1)
		changed(condition, context, 100, 1, 1, 2)
		assert.are.equal(2, fired())
	end)

	it("does not fire when the count falls to the threshold", function()
		local context, fired = newContext()
		changed(newCondition({ count = 2 }), context, 100, 1, 3, 2)
		assert.are.equal(0, fired())
	end)

	it("does not fire when the count rises above the threshold", function()
		local context, fired = newContext()
		changed(newCondition({ count = 2 }), context, 100, 1, 2, 3)
		assert.are.equal(0, fired())
	end)

	it("filters by unitDefName", function()
		local context, fired = newContext()
		local condition = newCondition({ count = 1, includeUnit = { unitDefName = { [1] = true } } })
		changed(condition, context, 100, 2, 0, 1)
		assert.are.equal(0, fired())
		changed(condition, context, 101, 1, 0, 1)
		assert.are.equal(1, fired())
	end)

	it("filters by unitName", function()
		local context, fired = newContext()
		context.DoesUnitHaveName = function(unitID, name)
			return unitID == 101 and name == "silo"
		end
		local condition = newCondition({ count = 1, includeUnit = { unitName = "silo" } })
		changed(condition, context, 100, 1, 0, 1)
		assert.are.equal(0, fired())
		changed(condition, context, 101, 1, 0, 1)
		assert.are.equal(1, fired())
	end)
end)

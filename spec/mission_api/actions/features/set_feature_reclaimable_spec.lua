local MissionApiBuilder = require("spec/builders/mission_api_builder")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

-- The system under test is the SetFeatureReclaimable action. The engine is a double that stores each feature's
-- flag and each unit's orders, and the Orders module is a double that records the orders it is asked to give.
local MAX_UNITS = 32000

local env = MissionSpecEnv.new({
	Engine = { FeatureSupport = { noOffsetForFeatureID = false } },
	Game = { maxUnits = MAX_UNITS },
})

MissionApiBuilder.new():Install()

local action = MissionSpecEnv.include(env, "luarules/mission_api/actions/features/set_feature_reclaimable.lua")[1]
env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/objectFunctions.lua") }

local CMD = env.CMD ---@type table

describe("mission_api.actions.set_feature_reclaimable", function()
	local WRECK, OTHER_WRECK, ROCK = 10, 11, 20
	local mission ---@type table
	local reclaimableFlags ---@type table<integer, boolean>
	local commandsByUnit ---@type table<integer, table[]>

	before_each(function()
		mission = MissionApiBuilder.new()
			:WithTrackedFeature("wreck", WRECK)
			:WithTrackedFeature("wreck", OTHER_WRECK)
			:WithTrackedFeature("rock", ROCK)
			:Install()
		reclaimableFlags = {}
		commandsByUnit = { [1] = {}, [2] = {} }
		env.Spring.SetFeatureReclaimable = function(featureID, reclaimable)
			reclaimableFlags[featureID] = reclaimable
		end
		env.Spring.GetAllUnits = function()
			return { 1, 2 }
		end
		env.Spring.GetUnitCommandCount = function(unitID)
			return #commandsByUnit[unitID]
		end
		env.Spring.GetUnitCurrentCommand = function(unitID, index)
			local command = commandsByUnit[unitID][index]
			return command.id, 0, command.tag, unpack(command.params)
		end
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "SetFeatureReclaimable",
			featureName = "FeatureName!",
			reclaimable = "Boolean!",
		}, summarizeSchema(action))
	end)

	it("changes every feature with the name, and no other", function()
		action.actionFunction("wreck", false)
		assert.are.same({ [WRECK] = false, [OTHER_WRECK] = false }, reclaimableFlags)

		action.actionFunction("wreck", true)
		assert.are.same({ [WRECK] = true, [OTHER_WRECK] = true }, reclaimableFlags)
	end)

	it("does nothing for a name that no feature has", function()
		action.actionFunction("unknown", false)
		assert.are.same({}, reclaimableFlags)
	end)

	it("removes every unit's orders to reclaim the features, current, queued, or made by an area order", function()
		commandsByUnit[1] = {
			{ id = CMD.RECLAIM, params = { WRECK + MAX_UNITS }, tag = 100 },
			{ id = CMD.MOVE, params = { 50, 0, 50 }, tag = 101 },
			{ id = CMD.RECLAIM, params = { OTHER_WRECK + MAX_UNITS }, tag = 102 },
		}
		commandsByUnit[2] = {
			{ id = CMD.RECLAIM, params = { WRECK + MAX_UNITS, 50, 0, 50, 500 }, tag = 200 },
			{ id = CMD.RECLAIM, params = { 50, 0, 50, 500 }, tag = 201 },
		}
		action.actionFunction("wreck", false)
		assert.are.same({
			{ unitOrders = { [1] = { { CMD.REMOVE, { 100, 102 } } }, [2] = { { CMD.REMOVE, { 200 } } } } },
		}, mission.calls.giveOrders)
	end)

	it("keeps orders to reclaim another feature, a unit with a feature's ID, or an area, and other orders", function()
		commandsByUnit[1] = {
			{ id = CMD.RECLAIM, params = { ROCK + MAX_UNITS }, tag = 100 },
			{ id = CMD.RECLAIM, params = { WRECK }, tag = 101 },
			{ id = CMD.RECLAIM, params = { WRECK + MAX_UNITS, 0, 50, 500 }, tag = 102 },
			{ id = CMD.RESURRECT, params = { WRECK + MAX_UNITS }, tag = 103 },
		}
		action.actionFunction("wreck", false)
		assert.are.same({}, mission.calls.giveOrders)
	end)

	it("keeps every order when the features become reclaimable", function()
		commandsByUnit[1] = { { id = CMD.RECLAIM, params = { WRECK + MAX_UNITS }, tag = 100 } }
		action.actionFunction("wreck", true)
		assert.are.same({}, mission.calls.giveOrders)
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MAX_UNITS = 32000

local unitPositions = { [MAX_UNITS - 1] = { 10, 0, 20 } }
local featurePositions = { [0] = { 30, 0, 60 }, [5] = { 50, 0, 100 } }

local env = SpecEnv.new({
	Game = { maxUnits = MAX_UNITS },
	Engine = { FeatureSupport = {} },
	Spring = {
		GetUnitPosition = function(unitID)
			return unpack(unitPositions[unitID] or {})
		end,
		GetFeaturePosition = function(featureID)
			return unpack(featurePositions[featureID] or {})
		end,
	},
})
local objectFunctions = SpecEnv.include(env, "common/springUtilities/objectFunctions.lua")

describe("common.objectFunctions", function()
	describe("GetObjectPosition", function()
		it("reads the last unit ID as a unit", function()
			assert.are.same({ 10, 0, 20 }, { objectFunctions.GetObjectPosition(MAX_UNITS - 1) })
		end)

		it("reads the IDs from maxUnits on as features", function()
			assert.are.same({ 30, 0, 60 }, { objectFunctions.GetObjectPosition(MAX_UNITS) })
			assert.are.same({ 50, 0, 100 }, { objectFunctions.GetObjectPosition(MAX_UNITS + 5) })
		end)

		it("gives nothing for an object that is gone", function()
			assert.is_nil(objectFunctions.GetObjectPosition(1))
			assert.is_nil(objectFunctions.GetObjectPosition(MAX_UNITS + 1))
		end)
	end)

	it("finds the centroid of units and features", function()
		local x, z = objectFunctions.GetObjectCentroid({ MAX_UNITS - 1, MAX_UNITS }, objectFunctions.GetObjectPosition)

		assert.are.equal(20, x)
		assert.are.equal(40, z)
	end)
end)

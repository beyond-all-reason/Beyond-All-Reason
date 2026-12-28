local SpecEnv = require("spec/support/spec_env")

local function shouldShowWaterUnits(world)
	local env = SpecEnv.new({
		BAR = { Lava = { isLavaMap = world.lava or false, isVoidWater = world.void or false } },
		UnitDefs = {},
		Spring = {
			GetGameFrame = function()
				return world.frame or 0
			end,
			GetGroundExtremes = function()
				return world.minHeight, 500, world.minHeight, 500
			end,
			GetModOptions = function()
				return { debugcommands = world.debugCommands or "", map_waterlevel = world.waterLevel or 0 }
			end,
		},
	})
	return SpecEnv.include(env, "common/configs/unit_restrictions_config.lua").shouldShowWaterUnits()
end

describe("shouldShowWaterUnits", function()
	it("follows the lowest ground", function()
		assert.is_true(shouldShowWaterUnits({ minHeight = -150 }))
		assert.is_false(shouldShowWaterUnits({ minHeight = 100 }))
	end)

	it("counts the water level option before the terrain is shifted", function()
		assert.is_true(shouldShowWaterUnits({ minHeight = 100, waterLevel = 400 }))
		assert.is_false(shouldShowWaterUnits({ minHeight = -50, waterLevel = -100 }))
	end)

	it("reads terrain that is already shifted as it is", function()
		assert.is_true(shouldShowWaterUnits({ frame = 1000, minHeight = -50, waterLevel = -100 }))
		assert.is_false(shouldShowWaterUnits({ frame = 1000, minHeight = 100, waterLevel = 400 }))
	end)

	it("is false over void water and lava", function()
		assert.is_false(shouldShowWaterUnits({ minHeight = -150, void = true }))
		assert.is_false(shouldShowWaterUnits({ minHeight = -150, lava = true }))
	end)

	it("is true when the debug commands change the terrain", function()
		assert.is_true(shouldShowWaterUnits({ minHeight = 100, debugCommands = "100:waterlevel 50" }))
	end)
end)

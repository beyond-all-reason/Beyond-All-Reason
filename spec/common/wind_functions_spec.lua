local SpecEnv = require("spec/support/spec_env")

local env = SpecEnv.new()
local WindFunctions = SpecEnv.include(env, "common/wind_functions.lua")

local function atWind(minWind, maxWind, name)
	env.Game.windMin, env.Game.windMax = minWind, maxWind
	return WindFunctions[name]()
end

describe("wind_functions", function()
	describe("getAverageWind", function()
		it("reads the table", function()
			assert.near(7.5, atWind(0, 10, "getAverageWind"), 1e-3)
		end)

		it("estimates pairs outside the table", function()
			assert.near(3, atWind(3, 3, "getAverageWind"), 1e-3)
			assert.near(30, atWind(3, 40, "getAverageWind"), 1e-3)
		end)
	end)

	describe("getWindRisk", function()
		it("reads the table", function()
			assert.equal("27", atWind(0, 10, "getWindRisk"))
			assert.equal("100", atWind(4, 5, "getWindRisk"))
		end)

		it("is certain outside the table when the wind never reaches 6", function()
			for _, wind in ipairs({ { 0, 0 }, { 3, 3 }, { 5, 5 }, { 1.5, 4 } }) do
				assert.equal("100", atWind(wind[1], wind[2], "getWindRisk"))
			end
		end)

		it("is zero outside the table when the wind reaches 6", function()
			for _, wind in ipairs({ { 6, 6 }, { 10, 10 }, { 3, 35 } }) do
				assert.equal("0", atWind(wind[1], wind[2], "getWindRisk"))
			end
		end)
	end)

	describe("isWindBad", function()
		it("follows the average wind", function()
			for _, wind in ipairs({ { 0, 0 }, { 3, 7 }, { 4, 6 }, { 4, 7 }, { 5, 5 } }) do
				assert.is_true(atWind(wind[1], wind[2], "isWindBad"))
			end
			for _, wind in ipairs({ { 0, 8 }, { 0, 10 }, { 2, 8 }, { 6, 6 } }) do
				assert.is_false(atWind(wind[1], wind[2], "isWindBad"))
			end
		end)

		it("never overlaps with good wind", function()
			for minWind = 0, 30 do
				for maxWind = minWind, 30 do
					assert.is_false(atWind(minWind, maxWind, "isWindBad") and atWind(minWind, maxWind, "isGoodWind"))
				end
			end
		end)
	end)

	it("disables wind by the midpoint, not the average", function()
		assert.is_true(atWind(0, 9, "isWindDisabled"))
		assert.is_false(atWind(0, 10, "isWindDisabled"))
	end)
end)

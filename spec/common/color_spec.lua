local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local configInts = {}

local env = SpecEnv.new({
	Game = { textColorCodes = { Color = "\255", ColorAndOutline = "\254" } },
	Spring = {
		GetConfigInt = function(name, default)
			return configInts[name] or default
		end,
	},
})
local color = SpecEnv.include(env, "common/springUtilities/color.lua")

-- The middle of the byte's range, so rounding cannot move it to a neighbour.
local function channel(byte)
	return (byte + 0.5) / 255
end

local function assertColor(expected, ...)
	local actual = { ... }
	assert.are.equal(3, #actual)
	for index = 1, 3 do
		assert.is_near(expected[index], actual[index], 1e-6)
	end
end

describe("common.color", function()
	describe("ToString", function()
		it("writes the color code and a byte per channel", function()
			assert.are.same({ 255, 1, 77, 255 }, { color.ToString(0, channel(77), 1):byte(1, -1) })
		end)

		it("avoids the bytes that end, split or format a text", function()
			for byte, safeByte in pairs({ [0] = 1, [10] = 11, [37] = 38 }) do
				local value = channel(byte)
				assert.are.same(
					{ 255, safeByte, safeByte, safeByte },
					{ color.ToString(value, value, value):byte(1, -1) }
				)
			end
		end)

		it("keeps every other byte", function()
			for _, byte in ipairs({ 1, 9, 11, 13, 36, 38, 200 }) do
				assert.are.equal(byte, color.ToString(channel(byte), 0, 0):byte(2))
			end
		end)
	end)

	it("raises the low channels of a converted color", function()
		assert.are.same({ 255, 11, 38, 200 }, { color.ConvertColor(0, channel(37), channel(200)):byte(1, -1) })
	end)

	it("judges darkness by luminance", function()
		assert.is_true(color.ColorIsDark(0, 0, 0))
		assert.is_true(color.ColorIsDark(0.5, 0, 0.5))
		assert.is_false(color.ColorIsDark(0, 0, 1))
		assert.is_false(color.ColorIsDark(0, 0.45, 0))
		assert.is_false(color.ColorIsDark(1, 1, 1))
	end)

	describe("GetAnonymousTeamColor", function()
		it("is red until the player picks a color", function()
			assertColor({ 1, 0, 0 }, color.GetAnonymousTeamColor())
		end)

		it("reads the color at every call", function()
			configInts = { anonymousColorR = 51, anonymousColorG = 102, anonymousColorB = 255 }
			finally(function()
				configInts = {}
			end)

			assertColor({ 0.2, 0.4, 1 }, color.GetAnonymousTeamColor())
		end)
	end)

	describe("HsvToRgb", function()
		it("walks the color wheel", function()
			assertColor({ 1, 0, 0 }, color.HsvToRgb(0, 1, 1))
			assertColor({ 1, 1, 0 }, color.HsvToRgb(1 / 6, 1, 1))
			assertColor({ 0, 1, 0 }, color.HsvToRgb(2 / 6, 1, 1))
			assertColor({ 0, 1, 1 }, color.HsvToRgb(3 / 6, 1, 1))
			assertColor({ 0, 0, 1 }, color.HsvToRgb(4 / 6, 1, 1))
			assertColor({ 1, 0, 1 }, color.HsvToRgb(5 / 6, 1, 1))
		end)

		it("wraps the hue around", function()
			assertColor({ 1, 0, 0 }, color.HsvToRgb(1, 1, 1))
			assertColor({ 1, 0, 1 }, color.HsvToRgb(-1 / 6, 1, 1))
		end)

		it("gives gray without saturation and black without value", function()
			assertColor({ 0.4, 0.4, 0.4 }, color.HsvToRgb(0.3, 0, 0.4))
			assertColor({ 0, 0, 0 }, color.HsvToRgb(0.3, 1, 0))
		end)

		it("lets a value above 1 through", function()
			assertColor({ 2, 1, 1 }, color.HsvToRgb(0, 0.5, 2))
		end)
	end)
end)

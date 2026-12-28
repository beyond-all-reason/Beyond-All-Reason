local SpecEnv = require("spec/support/spec_env")

local COBSCALE = 65536

local function releaseWindow(customParams)
	local env = SpecEnv.new({
		COBSCALE = COBSCALE,
		UnitDefs = { { scriptName = "scripts/unit.cob", customParams = {}, weapons = { { weaponDef = 1 } } } },
		WeaponDefs = { { customParams = customParams } },
		math = {
			round = function(value, decimals)
				assert(decimals == 0)
				return math.floor(value + 0.5)
			end,
		},
	})
	return SpecEnv.include(env, "common/unit_script_attributes.lua").Get(1).SetReleaseWindowWeapon1
end

local function cobAngle(degrees)
	return degrees * COBSCALE / 360
end

local function assertWindow(expected, actual)
	assert.equal(#expected, #actual)
	for i = 1, #expected do
		assert.near(expected[i], actual[i], 0.01)
	end
end

describe("unit_script_attributes release window", function()
	it("uses release_tolerance for both angles", function()
		assertWindow({ 0, cobAngle(10), cobAngle(10) }, releaseWindow({ release_tolerance = "10" }))
	end)

	it("prefers the pitch and heading tolerances", function()
		assertWindow(
			{ 0, cobAngle(0.5), cobAngle(18) },
			releaseWindow({
				release_pitch_tolerance = "0.5",
				release_heading_tolerance = "18",
				release_tolerance = "10",
			})
		)
	end)

	it("has no holes when an angle is missing", function()
		assertWindow({ math.floor(0.2 * COBSCALE + 0.5), 0, 0 }, releaseWindow({ release_gravity = "0.2" }))
	end)
end)

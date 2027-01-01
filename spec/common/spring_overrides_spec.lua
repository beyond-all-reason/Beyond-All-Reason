local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MOD_OPTIONS = {
	{ key = "options_main", type = "section" },
	{ key = "startmetal", type = "number", def = 1000 },
	{ key = "startenergy", type = "number", def = 1000 },
	{ key = "scoremode", type = "list", def = "disabled" },
	{ key = "map_waterislava", type = "bool", def = false },
	{ key = "ruins", type = "bool", def = true },
	{ key = "coop", type = "bool", def = true },
}

local function loadOverrides(modOptions)
	local env = SpecEnv.new({
		BAR = {},
		includes = { ["modoptions.lua"] = MOD_OPTIONS },
		Spring = {
			GetModOptions = function()
				return modOptions
			end,
		},
	})
	SpecEnv.include(env, "common/springOverrides.lua")
	return env
end

describe("common.springOverrides", function()
	describe("GetModOptions", function()
		it("fills in the defaults", function()
			local modOptions = loadOverrides({}).Spring.GetModOptions()

			assert.are.equal(1000, modOptions.startmetal)
			assert.are.equal("disabled", modOptions.scoremode)
			assert.is_false(modOptions.map_waterislava)
			assert.is_true(modOptions.ruins)
			assert.is_nil(modOptions.options_main)
		end)

		it("turns the start script's texts into numbers and booleans", function()
			local modOptions =
				loadOverrides({ startmetal = "250", map_waterislava = "1", ruins = "0" }).Spring.GetModOptions()

			assert.are.equal(250, modOptions.startmetal)
			assert.is_true(modOptions.map_waterislava)
			assert.is_false(modOptions.ruins)
		end)

		it("refuses a write", function()
			local modOptions = loadOverrides({}).Spring.GetModOptions()

			assert.has_error(function()
				modOptions.startmetal = 1
			end, "attempt to update a read-only Spring.GetModOptions table")
			assert.are.equal(1000, modOptions.startmetal)
		end)
	end)

	it("hands out a copy that can be changed and iterated", function()
		local env = loadOverrides({ startmetal = "250" })
		local copy = env.BAR.GetModOptionsCopy()

		assert.are.same({
			startmetal = 250,
			startenergy = 1000,
			scoremode = "disabled",
			map_waterislava = false,
			ruins = true,
			coop = true,
		}, copy)

		copy.startmetal = 1
		assert.are.equal(250, env.Spring.GetModOptions().startmetal)
	end)
end)

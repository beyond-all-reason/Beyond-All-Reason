local SpecEnv = require("spec/support/spec_env")

local MAP_CONFIG = "mapconfig/lava.lua"

local function loadLava(options)
	options = options or {}
	local env = SpecEnv.new({
		Game = { mapName = "Spec Map 1.0", waterDamage = options.waterDamage or 0 },
		Spring = {
			GetModOptions = function()
				return options.modOptions or {}
			end,
		},
		includes = {
			["mapinfo.lua"] = options.mapinfo or function()
				return {}
			end,
			[MAP_CONFIG] = options.config,
		},
	})
	return SpecEnv.include(env, "modules/lava.lua"), env
end

describe("Lava", function()
	describe("isVoidWater", function()
		it("reads voidwater in any case", function()
			assert.is_true(loadLava({ mapinfo = { voidwater = true } }).isVoidWater)
			assert.is_true(loadLava({ mapinfo = { voidWater = true } }).isVoidWater)
			assert.is_false(loadLava({ mapinfo = {} }).isVoidWater)
		end)

		it("is false when mapinfo.lua returns nothing or raises", function()
			assert.is_false(loadLava({ mapinfo = function() end }).isVoidWater)
			assert.is_false(loadLava({
				mapinfo = function()
					error("broken mapinfo")
				end,
			}).isVoidWater)
		end)

		it("keeps a void map from being a lava map", function()
			assert.is_false(loadLava({ mapinfo = { voidWater = true }, waterDamage = 100 }).isLavaMap)
			assert.is_false(loadLava({ mapinfo = { voidWater = true }, config = { level = 220 } }).isLavaMap)
		end)
	end)

	describe("parallax", function()
		local function parallax(options)
			local lava = loadLava(options)
			return { lava.parallaxDepth, lava.parallaxOffset }
		end

		it("has a default", function()
			assert.are.same({ 16, 0.5 }, parallax({ config = { level = 5 } }))
		end)

		it("takes the config's values, also under the older key names", function()
			assert.are.same({ 8, 0.2 }, parallax({ config = { parallaxDepth = 8, parallaxOffset = 0.2 } }))
			assert.are.same({ 8, 0.2 }, parallax({ config = { lavaParallaxDepth = 8, lavaParallaxOffset = 0.2 } }))
		end)

		it("differs on a water damage map", function()
			assert.are.same({ 24, 0.15 }, parallax({ waterDamage = 100 }))
		end)
	end)

	describe("tideRhythm", function()
		it("holds the configured level when the config has none", function()
			local lava = loadLava({ config = { level = 220 } })

			assert.are.equal(220, lava.level)
			assert.are.same({ { 219, 1.5, 30000 } }, lava.tideRhythm)
		end)

		it("holds the configured level when the tides are disabled", function()
			local lava = loadLava({
				config = { level = 220 },
				modOptions = { map_waterislava = true, map_lavatiderhythm = "disabled" },
			})

			assert.are.same({ { 219, 1.5, 30000 } }, lava.tideRhythm)
		end)

		it("keeps the config's own", function()
			local tides = { { 4, 1.5, 60 }, { 90, 5, 30 } }

			assert.are.same(tides, loadLava({ config = { level = 5, tideRhythm = tides } }).tideRhythm)
		end)
	end)

	it("writes no globals", function()
		local modOptions = {
			map_waterislava = true,
			map_lavatiderhythm = "enabled",
			map_tweaklava = "{4, 7.5, 300}, {99, 4.5, 60}",
		}
		for _, options in ipairs({ { waterDamage = 100 }, { modOptions = modOptions } }) do
			local _, env = loadLava(options)
			local before = SpecEnv.new({})
			for name in pairs(env) do
				assert.is_not_nil(rawget(before, name), name)
			end
		end
	end)
end)

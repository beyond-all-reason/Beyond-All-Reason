local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Resource Spot Builder", function()
	it("forgets both build options when a constructor ID is reused by a combat unit", function()
		local builder, mex, geo, bot = 1, 2, 3, 4
		local widget = {}
		local env = SpecEnv.new({
			widget = widget,
			WG = {},
			UnitDefs = {
				[builder] = { extractsMetal = 0, buildOptions = { mex, geo } },
				[mex] = { extractsMetal = 1 },
				[geo] = { extractsMetal = 0, customParams = { geothermal = true }, energyMake = 300 },
				[bot] = { extractsMetal = 0 },
			},
			Spring = {
				GetSelectedUnits = function()
					return {}
				end,
				GetTeamUnits = function()
					return { 42 }
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetUnitDefID = function()
					return builder
				end,
				GetGameFrame = function()
					return 100
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/api_resource_spot_builder.lua")
		widget:Initialize()
		local api = env.WG.resource_spot_builder
		local function checkOptions(expectedMex, expectedGeo)
			assert.equal(
				expectedMex,
				api.GetBestExtractorFromBuilders({ 42 }, api.GetMexConstructors(), api.GetMexBuildings())
			)
			assert.equal(
				expectedGeo,
				api.GetBestExtractorFromBuilders({ 42 }, api.GetGeoConstructors(), api.GetGeoBuildings())
			)
		end

		checkOptions(mex, geo)
		if widget.MetaUnitRemoved then
			widget:MetaUnitRemoved(42, builder, 0)
		end
		checkOptions(nil, nil)
		widget:MetaUnitAdded(42, builder, 0)
		checkOptions(mex, geo)
		widget:MetaUnitAdded(42, bot, 0)
		checkOptions(nil, nil)
	end)
end)

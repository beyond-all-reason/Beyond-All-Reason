local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Geothermal placement", function()
	it("keeps placements on the chosen vent at each facing", function()
		local finder = {}
		local env = SpecEnv.new({
			widget = finder,
			math = {
				round = function(n)
					return math.floor(n + 0.5)
				end,
			},
			WG = {},
			Game = {
				mapName = "Oort_Cloud_V2",
				mapSizeX = 512,
				mapSizeZ = 512,
				extractorRadius = 64,
				squareSize = 8,
				metalMapSquareSize = 16,
				footprintScale = 2,
			},
			UnitDefs = { { xsize = 10, zsize = 6 } },
			FeatureDefs = { { geoThermal = true } },
			Spring = {
				GetAllFeatures = function()
					return { 1, 2 }
				end,
				GetFeatureDefID = function()
					return 1
				end,
				GetFeaturePosition = function(id)
					return id == 1 and 132 or 388, 0, 128
				end,
				GetGroundHeight = function()
					return 0
				end,
				TestBuildOrder = function()
					return 2
				end,
			},
		})
		SpecEnv.include(env, "common/upgets/api_resource_spot_finder.lua")
		finder:Initialize()
		local api = env.WG.resource_spot_finder
		local spot = api.GetClosestGeoSpot(132, 128)
		for facing = 0, 1 do
			local positions = api.GetBuildingPositions(spot, 1, facing, true)
			local near = assert(math.getClosestPosition(388, 128, positions))
			assert.equal(facing == 0 and 152 or 136, near.x)
		end
	end)
end)

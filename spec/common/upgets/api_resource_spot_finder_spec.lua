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

local function newFinder(grid, overrides)
	local columns = #grid.rows[1]
	local env = {
		WG = {},
		math = {
			round = function(n)
				return math.floor(n + 0.5)
			end,
		},
		Game = {
			mapName = "Test",
			mapSizeX = (columns + 2) * 16,
			mapSizeZ = (#grid.rows + 2) * 16,
			extractorRadius = 64,
			squareSize = 8,
			metalMapSquareSize = 16,
			footprintScale = 2,
		},
		UnitDefs = {},
		FeatureDefs = { { geoThermal = true } },
		Spring = {
			GetAllFeatures = function()
				return {}
			end,
			GetFeatureDefID = function()
				return 1
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetMetalAmount = function(x, z)
				return grid.rows[z]:sub(x, x) == "#" and 1 or 0
			end,
			SetGameRulesParam = function() end,
		},
	}
	for name, value in pairs(overrides) do
		env[name] = value
	end
	env = SpecEnv.new(env)
	SpecEnv.include(env, "common/upgets/api_resource_spot_finder.lua")
	return env
end

local function metalFinder(grid)
	local finder = {}
	local env = newFinder(grid, { widget = finder })
	finder:Initialize()
	return env.WG.resource_spot_finder
end

local function squares(spot)
	return {
		worth = spot.worth,
		minX = math.floor(spot.minX / 16),
		maxX = math.floor(spot.maxX / 16),
		minZ = math.floor(spot.minZ / 16),
		maxZ = math.floor(spot.maxZ / 16),
	}
end

local ROUND = { ".###.", "#####", "#####", "#####", ".###." }

describe("Metal spots", function()
	it("finds a round spot", function()
		local spots = metalFinder({ rows = ROUND }).metalSpotsList
		assert.equal(1, #spots)
		assert.same({ worth = 21, minX = 1, maxX = 5, minZ = 1, maxZ = 5 }, squares(spots[1]))
		assert.equal(56, spots[1].x)
		assert.equal(56, spots[1].z)
	end)

	it("keeps separate spots apart", function()
		local spots = metalFinder({ rows = { "##..#", "##..#" } }).metalSpotsList
		assert.equal(2, #spots)
		assert.same({ worth = 4, minX = 1, maxX = 2, minZ = 1, maxZ = 2 }, squares(spots[1]))
		assert.same({ worth = 2, minX = 5, maxX = 5, minZ = 1, maxZ = 2 }, squares(spots[2]))
	end)

	it("keeps all metal of a spot whose arms join", function()
		local spots = metalFinder({ rows = { "#..#####", "####..##", "####..##", "####..##" } }).metalSpotsList
		assert.equal(1, #spots)
		assert.same({ worth = 24, minX = 1, maxX = 8, minZ = 1, maxZ = 4 }, squares(spots[1]))
	end)

	it("counts an arm once when the spot meets it again", function()
		local rows = { "#...#####.", "#...#####.", "######.##.", "######.##.", "......##.." }
		local spots = metalFinder({ rows = rows }).metalSpotsList
		assert.equal(1, #spots)
		assert.same({ worth = 30, minX = 1, maxX = 9, minZ = 1, maxZ = 5 }, squares(spots[1]))
	end)

	it("keeps the outer edges of rows that several arms share", function()
		local spots = metalFinder({ rows = { "######", "#....#", "#.#.#.", "...###" } }).metalSpotsList
		assert.equal(1, #spots)
		assert.same({ [24] = 24, [40] = 24, [56] = 24, [72] = 72 }, spots[1].left)
		assert.same({ [24] = 104, [40] = 104, [56] = 88, [72] = 104 }, spots[1].right)

		spots = metalFinder({ rows = { "######", "#...#.", "#.#..#", "####.." } }).metalSpotsList
		assert.equal(1, #spots)
		assert.same({ [24] = 24, [40] = 24, [56] = 24, [72] = 24 }, spots[1].left)
		assert.same({ [24] = 104, [40] = 88, [56] = 104, [72] = 72 }, spots[1].right)
	end)

	it("takes a map with an oversized spot for a metal map", function()
		local api = metalFinder({ rows = { ("#"):rep(26) } })
		assert.is_true(api.isMetalMap)
		assert.is_false(api.metalSpotsList)
	end)

	it("filters the offered list only", function()
		local api = metalFinder({ rows = { "##..#" } })
		local offered = api.metalSpotsList
		api.ApplyFilter(function(spot)
			return spot.worth == 2
		end)
		assert.equal(1, #offered)
		assert.equal(1, offered[1].worth)
		assert.equal(2, #api.allMetalSpots)
		api.ApplyFilter(nil)
		assert.equal(2, #offered)
		assert.equal(offered, api.metalSpotsList)
	end)

	it("refreshes in place and keeps the filter", function()
		local grid = { rows = { "##....." } }
		local api = metalFinder(grid)
		local offered = api.metalSpotsList
		api.ApplyFilter(function(spot)
			return spot.worth == 2
		end)
		grid.rows = { "##.#.##" }
		assert.equal(offered, api.Refresh())
		assert.equal(1, #offered)
		assert.equal(1, offered[1].worth)
		assert.equal(3, #api.allMetalSpots)
	end)

	it("accepts an extractor on the spot and not far from it", function()
		local api = metalFinder({ rows = ROUND })
		local spot = api.metalSpotsList[1]
		assert.is_true(api.IsMexPositionValid(spot, spot.x, spot.z))
		assert.is_false(api.IsMexPositionValid(spot, spot.x + 200, spot.z))
	end)
end)

describe("Synced geothermal spots", function()
	local function syncedFinder(vents)
		local finder, removed = {}, {}
		local env = newFinder({ rows = { "." } }, {
			gadget = finder,
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				RemoveCallIn = function(_, name)
					removed[#removed + 1] = name
				end,
			},
		})
		env.Spring.GetAllFeatures = function()
			return vents.ids
		end
		env.Spring.GetFeaturePosition = function(id)
			return id * 160, 0, 160
		end
		finder:Initialize()
		return finder, env.GG.resource_spot_finder, removed
	end

	it("include vents made after Initialize", function()
		local vents = { ids = {} }
		local finder, api, removed = syncedFinder(vents)
		local offered, all = api.geoSpotsList, api.allGeoSpots
		assert.equal(0, #offered)
		vents.ids = { 1, 2 }
		finder:GameFrame(1)
		assert.equal(2, #offered)
		assert.equal(2, #all)
		assert.equal(320, offered[2].ventX)
		assert.same({ "GameFrame" }, removed)
	end)

	it("stay the same when the vents were there from the start", function()
		local finder, api = syncedFinder({ ids = { 1, 2 } })
		local before = { api.geoSpotsList[1], api.geoSpotsList[2] }
		finder:GameFrame(1)
		assert.same(before, api.geoSpotsList)
	end)
end)

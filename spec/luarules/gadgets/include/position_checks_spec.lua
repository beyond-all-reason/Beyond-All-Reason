local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local LIBRARY_PATH = "luarules/gadgets/include/position_checks.lua"
local MAP_SIZE = 4096
local PLAYERS, ENEMIES, BOXLESS, GAIA_ALLY = 0, 1, 2, 3
local GAIA_TEAM = 9

local BOXES = {
	[PLAYERS] = { 0, 0, 1000, 1000 },
	[ENEMIES] = { 3000, 3000, 4096, 4096 },
	[BOXLESS] = { 0, 0, MAP_SIZE, MAP_SIZE },
	[GAIA_ALLY] = { 0, 0, MAP_SIZE, MAP_SIZE },
}

local world ---@type table
local library ---@type table

local function loadLibrary()
	local function sensedBy(sensor)
		return function(x, y, z, allyTeamID)
			world.sensorReads = world.sensorReads + 1
			local seen = world[sensor][allyTeamID]
			return seen ~= nil and seen(x, z)
		end
	end

	local env = SpecEnv.new({
		BAR = {
			Utilities = {
				Gametype = {
					IsFFA = function()
						return world.ffa
					end,
				},
			},
		},
		GG = { resource_spot_finder = world.spots, IsInsideStartbox = world.isInsideStartbox },
		Game = { mapSizeX = MAP_SIZE, mapSizeZ = MAP_SIZE, waterDamage = world.waterDamage },
		Spring = {
			GetModOptions = function()
				return { disable_fogofwar = world.noFogOfWar }
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM
			end,
			GetTeamInfo = function()
				return GAIA_TEAM, 0, false, false, "", GAIA_ALLY
			end,
			GetAllyTeamList = function()
				return { PLAYERS, ENEMIES, BOXLESS, GAIA_ALLY }
			end,
			GetAllyTeamStartBox = function(allyTeamID)
				return unpack(world.boxes[allyTeamID])
			end,
			GetGroundHeight = function(x, z)
				world.heightReads = world.heightReads + 1
				return world.height(x, z)
			end,
			GetGameRulesParam = function(name)
				return name == "lavaLevel" and world.lavaLevel or nil
			end,
			GetUnitsInRectangle = function(xMin, zMin, xMax, zMax)
				world.unitQueries = world.unitQueries + 1
				local found = {}
				for unitID, unit in ipairs(world.units) do
					if unit.x >= xMin and unit.x <= xMax and unit.z >= zMin and unit.z <= zMax then
						found[#found + 1] = unitID
					end
				end
				return found
			end,
			IsPosInLos = sensedBy("los"),
			IsPosInRadar = sensedBy("radar"),
			IsPosInAirLos = sensedBy("airLos"),
		},
	})
	library = SpecEnv.include(env, LIBRARY_PATH)
end

local function everywhere()
	return true
end

-- raises one of the nine points of a square with radius 100 around 2000, 2000
local function onlyAt(offsetX, offsetZ, special, rest)
	return function(x, z)
		return x == 2000 + offsetX and z == 2000 + offsetZ and special or rest
	end
end

local RING = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }

describe("position_checks", function()
	before_each(function()
		world = {
			boxes = BOXES,
			height = function()
				return 50
			end,
			waterDamage = 0,
			units = {},
			spots = { metalSpotsList = {}, geoSpotsList = {} },
			los = {},
			radar = {},
			airLos = {},
			heightReads = 0,
			unitQueries = 0,
			sensorReads = 0,
		}
		loadLibrary()
	end)

	describe("FlatAreaCheck", function()
		it("accepts heights up to the tolerance and rejects any point beyond it", function()
			for _, point in ipairs(RING) do
				local dx, dz = point[1] * 100, point[2] * 100
				for _, sign in ipairs({ 1, -1 }) do
					world.height = onlyAt(dx, dz, 50 + sign * 30, 50)
					assert.is_true(library.FlatAreaCheck(2000, 50, 2000, 100))
					world.height = onlyAt(dx, dz, 50 + sign * 31, 50)
					assert.is_false(library.FlatAreaCheck(2000, 50, 2000, 100))
					assert.is_true(library.FlatAreaCheck(2000, 50, 2000, 100, 31))
				end
			end
		end)

		it("skips the sea floor unless asked to check it", function()
			world.height = onlyAt(100, 100, -500, -10)
			assert.is_true(library.FlatAreaCheck(2000, -10, 2000, 100, 30))
			assert.is_false(library.FlatAreaCheck(2000, -10, 2000, 100, 30, true))
		end)

		it("rejects damaging water and lava", function()
			world.waterDamage = 10
			loadLibrary()
			assert.is_false(library.FlatAreaCheck(2000, 0, 2000, 100, 30, true))
			assert.is_true(library.FlatAreaCheck(2000, 50, 2000, 100))
			world.lavaLevel = 50
			assert.is_false(library.FlatAreaCheck(2000, 50, 2000, 100))
			world.lavaLevel = 49
			assert.is_true(library.FlatAreaCheck(2000, 50, 2000, 100))
		end)

		it("reads no more heights than it needs", function()
			world.lavaLevel = 60
			library.FlatAreaCheck(2000, 50, 2000, 100)
			assert.equal(0, world.heightReads)
			world.lavaLevel = nil
			world.height = onlyAt(100, 100, 500, 50)
			library.FlatAreaCheck(2000, 50, 2000, 100)
			assert.equal(1, world.heightReads)
		end)
	end)

	describe("SurfaceCheck", function()
		it("wants every point above water for land and none above it for sea", function()
			local points = { { 0, 0 }, unpack(RING) }
			for _, point in ipairs(points) do
				local dx, dz = point[1] * 100, point[2] * 100
				world.height = onlyAt(dx, dz, 0, 1)
				assert.is_false(library.SurfaceCheck(2000, 50, 2000, 100))
				world.height = onlyAt(dx, dz, 1, 0)
				assert.is_false(library.SurfaceCheck(2000, 50, 2000, 100, true))
			end
			world.height = onlyAt(0, 0, 1, 1)
			assert.is_true(library.SurfaceCheck(2000, 50, 2000, 100))
			world.height = onlyAt(0, 0, 0, 0)
			assert.is_true(library.SurfaceCheck(2000, 50, 2000, 100, true))
		end)

		it("rejects lava and damaging water", function()
			world.lavaLevel = 50
			assert.is_false(library.SurfaceCheck(2000, 50, 2000, 100))
			world.lavaLevel = nil
			world.waterDamage = 10
			loadLibrary()
			world.height = onlyAt(0, 0, -5, -5)
			assert.is_false(library.SurfaceCheck(2000, -5, 2000, 100, true))
		end)
	end)

	it("LandOrSeaCheck names what surrounds the position", function()
		local function surface()
			return library.LandOrSeaCheck(2000, 50, 2000, 100)
		end
		assert.equal("land", surface())
		world.height = onlyAt(100, 0, 0, 50)
		assert.equal("mixed", surface())
		world.lavaLevel = 0
		assert.equal("death", surface())
		world.lavaLevel = nil
		world.height = onlyAt(0, 0, 0, 0)
		assert.equal("sea", surface())
		world.waterDamage = 10
		loadLibrary()
		assert.equal("death", surface())
	end)

	it("OccupancyCheck is false with a unit in the square", function()
		world.units = { { x = 2100, z = 1900 } }
		assert.is_false(library.OccupancyCheck(2000, 50, 2000, 100))
		assert.is_true(library.OccupancyCheck(2000, 50, 2000, 99))
	end)

	it("ResourceCheck is false near a metal or geo spot and works without the lists", function()
		assert.is_true(library.ResourceCheck(2000, 2000, 96))
		world.spots.metalSpotsList = { { x = 0, z = 0 }, { x = 2095, z = 2000 } }
		assert.is_false(library.ResourceCheck(2000, 2000, 96))
		assert.is_true(library.ResourceCheck(2000, 2000, 95))
		world.spots.metalSpotsList = false
		world.spots.geoSpotsList = { { x = 2000, z = 1905 } }
		assert.is_false(library.ResourceCheck(2000, 2000, 96))
		world.spots.geoSpotsList = nil
		assert.is_true(library.ResourceCheck(2000, 2000, 96))
	end)

	it("MapEdgeCheck wants the whole square inside the map", function()
		assert.is_true(library.MapEdgeCheck(101, 50, 2000, 100))
		assert.is_false(library.MapEdgeCheck(100, 50, 2000, 100))
		assert.is_false(library.MapEdgeCheck(2000, 50, 100, 100))
		assert.is_false(library.MapEdgeCheck(MAP_SIZE - 100, 50, 2000, 100))
		assert.is_false(library.MapEdgeCheck(2000, 50, MAP_SIZE - 100, 100))
		assert.is_true(library.MapEdgeCheck(2000, 50, MAP_SIZE - 101, 100))
	end)

	describe("visibility", function()
		local ARGUMENTS =
			{ los = { true, false, false }, airLos = { false, true, false }, radar = { false, false, true } }

		it("tests the centre and the corners with the requested sensors only", function()
			local corners = { { 0, 0 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }
			for sensor, requested in pairs(ARGUMENTS) do
				for _, corner in ipairs(corners) do
					world.los, world.airLos, world.radar = {}, {}, {}
					world[sensor][ENEMIES] = onlyAt(corner[1] * 100, corner[2] * 100, true, false)
					local los, airLos, radar = unpack(requested)
					assert.is_false(library.VisibilityCheck(2000, 50, 2000, 100, ENEMIES, los, airLos, radar))
					assert.is_true(
						library.VisibilityCheck(2000, 50, 2000, 100, ENEMIES, not los, not airLos, not radar)
					)
					assert.is_true(library.VisibilityCheck(2000, 50, 2000, 100, PLAYERS, true, true, true))
				end
			end
		end)

		it("ignores the own ally team and Gaia when it checks the enemies", function()
			world.los = { [PLAYERS] = everywhere, [GAIA_ALLY] = everywhere }
			assert.is_true(library.VisibilityCheckEnemy(2000, 50, 2000, 100, PLAYERS, true, true, true))
			assert.is_false(library.VisibilityCheckEnemy(2000, 50, 2000, 100, ENEMIES, true, true, true))
		end)

		it("keeps clear of units instead when there is no fog of war", function()
			world.noFogOfWar = true
			loadLibrary()
			world.los[ENEMIES] = everywhere
			assert.is_true(library.VisibilityCheckEnemy(2000, 50, 2000, 100, PLAYERS, true, true, true))
			assert.equal(1, world.unitQueries)
			world.units = { { x = 2400, z = 2000 } }
			assert.is_false(library.VisibilityCheckEnemy(2000, 50, 2000, 100, PLAYERS, true, true, true))
			assert.is_false(library.VisibilityCheck(2000, 50, 2000, 100, PLAYERS, true, true, true))
			assert.equal(0, world.sensorReads)
		end)
	end)

	describe("StartboxCheck", function()
		it("tells whether a position is in the box, everywhere being in for a team without one", function()
			assert.is_true(library.StartboxCheck(1000, 50, 1000, PLAYERS))
			assert.is_false(library.StartboxCheck(1001, 50, 1000, PLAYERS))
			assert.is_true(library.StartboxCheck(4000, 50, 4000, BOXLESS))
			assert.is_true(library.StartboxCheck(4000, 50, 4000, GAIA_ALLY))
			assert.is_false(library.StartboxCheck(1000, 50, 1000, PLAYERS, true))
			assert.is_true(library.StartboxCheck(1001, 50, 1000, PLAYERS, true))
		end)

		it("follows the polygon where there is one", function()
			world.isInsideStartbox = function(x, z, allyTeamID)
				if allyTeamID == PLAYERS then
					return x > 2000
				end
			end
			loadLibrary()
			assert.is_true(library.StartboxCheck(2001, 50, 0, PLAYERS))
			assert.is_false(library.StartboxCheck(500, 50, 500, PLAYERS))
			assert.is_true(library.StartboxCheck(3500, 50, 3500, ENEMIES))
		end)

		it("reads the boxes on first use in FFA, after they were shuffled", function()
			world.ffa = true
			loadLibrary()
			world.boxes = { [0] = BOXES[ENEMIES], BOXES[PLAYERS], BOXES[BOXLESS], BOXES[GAIA_ALLY] }
			assert.is_true(library.StartboxCheck(3500, 50, 3500, PLAYERS))
			assert.is_false(library.StartboxCheck(500, 50, 500, PLAYERS))
			world.boxes = BOXES
			assert.is_true(library.StartboxCheck(3500, 50, 3500, PLAYERS))
		end)
	end)

	describe("continueSearch", function()
		local function newSearch(goodTry, maxTries)
			local search = { tries = 0, maxTries = maxTries, picked = {} }
			search.pick = function(try)
				search.picked[#search.picked + 1] = try
				return try * 10, try * 20
			end
			search.isGood = function(x)
				return x == goodTry * 10
			end
			return search
		end

		it("returns the first good position with its ground height", function()
			world.height = function(x, z)
				return x + z
			end
			local search = newSearch(3, 100)
			assert.same({ 30, 90, 60 }, { library.continueSearch(search, 50) })
			assert.same({ 1, 2, 3 }, search.picked)
			assert.equal(3, search.tries)
		end)

		it("goes on where the last call stopped", function()
			local search = newSearch(5, 100)
			assert.is_nil(library.continueSearch(search, 2))
			assert.is_nil(library.continueSearch(search, 2))
			assert.equal(4, search.tries)
			assert.equal(50, (library.continueSearch(search, 2)))
			assert.same({ 1, 2, 3, 4, 5 }, search.picked)
		end)

		it("stops at maxTries", function()
			local search = newSearch(8, 7)
			assert.is_nil(library.continueSearch(search, 5))
			assert.is_true(search.tries < search.maxTries)
			assert.is_nil(library.continueSearch(search, 5))
			assert.equal(7, search.tries)
			assert.is_nil(library.continueSearch(search, 5))
			assert.equal(7, #search.picked)
		end)

		it("still finds a position on the last try", function()
			assert.equal(70, (library.continueSearch(newSearch(7, 7), 100)))
		end)

		it("fails at once when pick has nothing left", function()
			local search = newSearch(50, 100)
			local pick = search.pick
			search.pick = function(try)
				if try < 3 then
					return pick(try)
				end
			end
			assert.is_nil(library.continueSearch(search, 10))
			assert.equal(100, search.tries)
			assert.same({ 1, 2 }, search.picked)
		end)
	end)
end)

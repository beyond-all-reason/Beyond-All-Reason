local SpecEnv = require("spec/support/spec_env")

local SQUARE, SIZE = 8, 4 -- a map of 4x4 squares, 5x5 vertices

-- The engine's lookup: clamped to mapSize - 1, then interpolated over two triangles.
local function engineLookup(grid)
	return function(x, z)
		x, z = math.min(x, SIZE * SQUARE - 1) / SQUARE, math.min(z, SIZE * SQUARE - 1) / SQUARE
		local ix, iz = math.floor(x), math.floor(z)
		local dx, dz = x - ix, z - iz
		local right, below = grid[iz][ix + 1], grid[iz + 1][ix]
		if dx + dz < 1 then
			return grid[iz][ix] + dx * (right - grid[iz][ix]) + dz * (below - grid[iz][ix])
		end
		local corner = grid[iz + 1][ix + 1]
		return corner + (1 - dx) * (below - corner) + (1 - dz) * (right - corner)
	end
end

-- Neighbours alternate between 40 and -40, so the blend read at an edge (30 or -30) misses a limit of 35 or -35.
local function newGrid()
	local grid = {}
	for iz = 0, SIZE do
		grid[iz] = {}
		for ix = 0, SIZE do
			grid[iz][ix] = (ix + iz) % 2 == 0 and -40 or 40
		end
	end
	return grid
end

local function clamped(command, limit)
	local live, original = newGrid(), newGrid()
	local function writer(grid)
		return function(x, z, height)
			grid[z / SQUARE][x / SQUARE] = height
		end
	end
	local function run(func)
		func()
	end
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		permissions = { waterlevel = {} },
		BAR = { Utilities = { GetAccountID = function() end } },
		Game = { squareSize = SQUARE, mapSizeX = SIZE * SQUARE, mapSizeZ = SIZE * SQUARE },
		Spring = {
			GetModOptions = function()
				return { map_waterlevel = 0 }
			end,
			IsCheatingEnabled = function()
				return true
			end,
			GetAllFeatures = function()
				return {}
			end,
			GetGroundHeight = engineLookup(live),
			GetGroundOrigHeight = engineLookup(original),
			SetHeightMap = writer(live),
			SetOriginalHeightMap = writer(original),
			SetHeightMapFunc = run,
			SetOriginalHeightMapFunc = run,
			RebuildSmoothMesh = function() end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/map_waterlevel.lua")
	env.gadget:RecvLuaMsg("$wl$:" .. command .. ":" .. limit, 0)
	return live, original
end

describe("map height clamp", function()
	local function assertClamped(command, limit, pick)
		local before = newGrid()
		local live, original = clamped(command, limit)
		for iz = 0, SIZE do
			for ix = 0, SIZE do
				local expected = pick(before[iz][ix], limit)
				assert.is_near(expected, live[iz][ix], 1e-3)
				assert.is_near(expected, original[iz][ix], 1e-3)
			end
		end
	end

	it("raises only the vertices below the minimum, the far edges included", function()
		assertClamped("clampminheight", -35, math.max)
	end)

	it("lowers only the vertices above the maximum, the far edges included", function()
		assertClamped("clampmaxheight", 35, math.min)
	end)
end)

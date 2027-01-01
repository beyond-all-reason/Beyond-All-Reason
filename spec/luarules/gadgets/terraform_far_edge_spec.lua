local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SQ, MX, MZ = 8, 6, 5

-- The engine's ground lookup: clamped to mapSize - 1, two triangles per square (rts/Map/Ground.cpp).
local function lookup(grid)
	return function(x, z)
		x = math.max(0, math.min(x, MX * SQ - 1)) / SQ
		z = math.max(0, math.min(z, MZ * SQ - 1)) / SQ
		local ix, iz = math.floor(x), math.floor(z)
		local dx, dz = x - ix, z - iz
		local h10, h01 = grid[iz][ix + 1], grid[iz + 1][ix]
		if dx + dz < 1 then
			local h00 = grid[iz][ix]
			return h00 + dx * (h10 - h00) + dz * (h01 - h00)
		end
		local h11 = grid[iz + 1][ix + 1]
		return h11 + (1 - dx) * (h01 - h11) + (1 - dz) * (h10 - h11)
	end
end

local function newGrid(height)
	local grid = {}
	for iz = 0, MZ do
		grid[iz] = {}
		for ix = 0, MX do
			grid[iz][ix] = height(ix, iz)
		end
	end
	return grid
end

local function slope(ix, iz)
	return 100 + ix * ix * 5 + iz * iz * 3
end

local function raised(ix, iz)
	return 300 + ix * iz * 7
end

local function assertGrid(expected, grid)
	for iz = 0, MZ do
		for ix = 0, MX do
			assert.near(expected(ix, iz), grid[iz][ix], 0.01, ix .. "," .. iz)
		end
	end
end

local function loadGadget(path, grid)
	local function setHeight(x, z, h)
		grid[z / SQ][x / SQ] = h
	end
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		SendToUnsynced = function() end,
		Game = { squareSize = SQ, mapSizeX = MX * SQ, mapSizeZ = MZ * SQ },
		Spring = {
			GetModOptions = function()
				return {}
			end,
			IsCheatingEnabled = function()
				return true
			end,
			GetGaiaTeamID = function()
				return 0
			end,
			GetGroundHeight = lookup(grid),
			GetGroundOrigHeight = lookup(newGrid(slope)),
			SetHeightMap = setHeight,
			SetHeightMapFunc = function(fn)
				fn()
				return 1
			end,
		},
	})
	SpecEnv.include(env, path)

	return env.gadget
end

describe("terraform at the far map edge", function()
	it("restores the original height of every vertex", function()
		local grid = newGrid(raised)
		local gadget = loadGadget("luarules/gadgets/cmd_terraform_brush.lua", grid)
		gadget:RecvLuaMsg("$terraform_full_restore$")
		assertGrid(slope, grid)
		gadget:RecvLuaMsg("$terraform_undo$")
		assertGrid(raised, grid)
	end)

	it("brings the far corner back with the restore brush", function()
		local grid = newGrid(raised)
		local gadget = loadGadget("luarules/gadgets/cmd_terraform_brush.lua", grid)
		gadget:RecvLuaMsg(("$terraform_restore$%d %d 500 square 0 1 100 1 1"):format(MX * SQ, MZ * SQ))
		assertGrid(slope, grid)
	end)

	it("keeps the edge through undo and redo of a paste", function()
		local grid = newGrid(slope)
		local gadget = loadGadget("luarules/gadgets/cmd_clone_tool.lua", grid)
		local cols, rows = 3, 2
		local x, z = (MX - cols + 1) * SQ, (MZ - rows + 1) * SQ
		gadget:RecvLuaMsg(("$clone_tbegin$%d %d 8 8 %d %d"):format(x, z, cols, rows))
		gadget:RecvLuaMsg("$clone_tgrid$0 2 10 20 30 40 50 60")
		gadget:RecvLuaMsg("$clone_tend$")
		assert.equal(60, grid[MZ][MX])

		for _ = 1, 3 do
			gadget:RecvLuaMsg("$clone_undo$")
			assertGrid(slope, grid)
			gadget:RecvLuaMsg("$clone_redo$")
			assert.near(60, grid[MZ][MX], 0.01)
			assert.near(30, grid[MZ - 1][MX], 0.01)
		end
	end)
end)

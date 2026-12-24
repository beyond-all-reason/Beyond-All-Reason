local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local QuickStart = require("common/quick_start_shared")

local RESOLUTION = QuickStart.TRAVERSABILITY_GRID_RESOLUTION
local MULTIPLIER = QuickStart.GRID_CHECK_RESOLUTION_MULTIPLIER

---@param slopeAt fun(x: number, z: number): number
local function loadGrid(slopeAt)
	local env = SpecEnv.new({
		Spring = {
			GetGroundNormal = function(x, z)
				return 0, 1, 0, slopeAt(x, z)
			end,
		},
	})
	return SpecEnv.include(env, "common/traversability_grid.lua")
end

local function flat()
	return 0
end

describe("traversability_grid", function()
	it("reaches flat ground from beside a cliff to the west or north", function()
		local function cliff(x, z)
			return (x < 1000 or z < 1000) and 0.5 or 0
		end
		for _, origin in ipairs({ { 1020, 1040 }, { 1040, 1020 }, { 1020, 1020 }, { 1040, 1040 } }) do
			local grid = loadGrid(cliff)
			grid.generateTraversableGrid(origin[1], origin[2], 480, RESOLUTION, "key")
			assert.is_true(grid.canMoveToPosition("key", 1200, 1200, MULTIPLIER))
			assert.is_false(grid.canMoveToPosition("key", 900, 1200, MULTIPLIER))
		end
	end)

	it("starts from the snapped corner alone when that is flat", function()
		local grid = loadGrid(function(x, z)
			return (x < 1000) == (z < 1000) and 0 or 0.5
		end)
		grid.generateTraversableGrid(1020, 1020, 480, RESOLUTION, "key")
		assert.is_true(grid.canMoveToPosition("key", 900, 900, MULTIPLIER))
		assert.is_false(grid.canMoveToPosition("key", 1200, 1200, MULTIPLIER))
	end)

	it("reaches nothing on steep ground", function()
		local grid = loadGrid(function()
			return 0.5
		end)
		grid.generateTraversableGrid(1020, 1020, 480, RESOLUTION, "key")
		assert.is_false(grid.canMoveToPosition("key", 1020, 1020, MULTIPLIER))
	end)

	it("does not reach past a wall", function()
		local grid = loadGrid(function(x)
			return x >= 1100 and x < 1200 and 0.5 or 0
		end)
		grid.generateTraversableGrid(1020, 1020, 480, RESOLUTION, "key")
		assert.is_true(grid.canMoveToPosition("key", 900, 1020, MULTIPLIER))
		assert.is_false(grid.canMoveToPosition("key", 1300, 1020, MULTIPLIER))
	end)

	it("holds the snapped origin and nothing beyond the range", function()
		local cells = loadGrid(flat).generateTraversableGrid(1020, 1020, 100, RESOLUTION, "key")
		assert.is_true(cells[992][992])
		for x, column in pairs(cells) do
			for z in pairs(column) do
				assert.is_true(math.distance2dSquared(x, z, 992, 992) <= 100 * 100)
			end
		end
	end)

	it("covers the whole build range of every quick start amount", function()
		local grid = loadGrid(flat)
		for amount, config in pairs(QuickStart.config.amountConfig) do
			for _, offset in ipairs({ 0, 17, 31 }) do
				local origin = 2016 + offset
				grid.generateTraversableGrid(origin, origin, config.traversabilityGridRange, RESOLUTION, amount)
				local rejected = 0
				for dx = -config.range, config.range, 8 do
					for dz = -config.range, config.range, 8 do
						if
							dx * dx + dz * dz <= config.range * config.range
							and not grid.canMoveToPosition(amount, origin + dx, origin + dz, MULTIPLIER)
						then
							rejected = rejected + 1
						end
					end
				end
				assert.equal(0, rejected, amount)
			end
		end
	end)
end)

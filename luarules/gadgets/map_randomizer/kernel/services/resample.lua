-- services/resample.lua (module Resample): resampling of regular grids through a Transform. Pure Lua, no engine calls;
-- uses only the Transform object's queries (map, taps, preimages, isClean, jacobian) and plain data.
--
-- Grids are flat arrays, index = cellZ * cellsX + cellX + 1.
--   centered = false: sample (cellX, cellZ) sits at (cellX * cellSize, cellZ * cellSize)    (heightmap corners)
--   centered = true : sample (cellX, cellZ) sits at ((cellX + 0.5) * cellSize, ...)         (metal map cells)
--
-- Naming used throughout: "out" = a position / grid of the transformed (output) map, "src" = a position / grid of
-- the untransformed source map. `offset` is the 0 / 0.5 cell shift that goes with `centered`.
--
-- The metal-specific functions (scaleToTotal, findSpots, imagesOf, cleanliness, remapSpots) live in services/spots.lua.

local floor = math.floor

local Resample = {}


--------------------------------------------------------------------------------------------------------------------
-- Sampling
--------------------------------------------------------------------------------------------------------------------

-- Clamps a 0-based grid index into the valid range [0, count - 1].
local function clampIndex(index, count)
	if index < 0 then
		return 0
	elseif index > count - 1 then
		return count - 1
	end
	return index
end


-- Bilinear interpolation of a grid at a world position (continuous data); positions outside are clamped to the edge.
--   data: flat grid; cellsX, cellsZ: grid size; cellSize: world size of a cell; offset: 0 (corners) or 0.5 (centres)
--   sampleX, sampleZ: world position to sample at
-- Returns the interpolated value.
local function bilinear(data, cellsX, cellsZ, cellSize, offset, sampleX, sampleZ)
	local gridX = sampleX / cellSize - offset
	local gridZ = sampleZ / cellSize - offset
	local cellX = floor(gridX)
	local cellZ = floor(gridZ)
	local fracX = gridX - cellX
	local fracZ = gridZ - cellZ
	local leftX = clampIndex(cellX, cellsX)
	local rightX = clampIndex(cellX + 1, cellsX)
	local upperZ = clampIndex(cellZ, cellsZ)
	local lowerZ = clampIndex(cellZ + 1, cellsZ)
	local upperRow = upperZ * cellsX
	local lowerRow = lowerZ * cellsX
	local top = data[upperRow + leftX + 1] * (1 - fracX) + data[upperRow + rightX + 1] * fracX
	local bottom = data[lowerRow + leftX + 1] * (1 - fracX) + data[lowerRow + rightX + 1] * fracX
	return top * (1 - fracZ) + bottom * fracZ
end


-- Nearest-neighbour lookup of a grid at a world position (never mixes values: peaks and ids stay intact).
-- Same parameters as bilinear. Returns the value of the closest cell.
local function nearest(data, cellsX, cellsZ, cellSize, offset, sampleX, sampleZ)
	local cellX = clampIndex(floor(sampleX / cellSize - offset + 0.5), cellsX)
	local cellZ = clampIndex(floor(sampleZ / cellSize - offset + 0.5), cellsZ)
	return data[cellZ * cellsX + cellX + 1]
end

Resample.bilinear = bilinear
Resample.nearest = nearest


--------------------------------------------------------------------------------------------------------------------
-- Mirror cells of the closing symmetry
--------------------------------------------------------------------------------------------------------------------

-- The chain always starts with an exact symmetry S (descs[1].closing), so out(p) == out(S(p)): only half of the
-- cells need the transform, the rest are copied from their mirror cell.
--   transform: the Transform; cellsX, cellsZ, cellSize, centered: the grid layout
-- Returns a function (cellX, cellZ) -> index of the mirror cell (0-based linear), or nil when the grid does not map
-- onto itself exactly (then everything is computed).
local function mirrorOf(transform, cellsX, cellsZ, cellSize, centered)
	local firstDesc = transform.descs and transform.descs[1]
	local closingKind = firstDesc and firstDesc.closing
	if not closingKind then
		return nil
	end
	local mapWidth, mapHeight = transform.W, transform.H
	local gridWidth = (centered and cellsX or cellsX - 1) * cellSize
	local gridHeight = (centered and cellsZ or cellsZ - 1) * cellSize
	if gridWidth ~= mapWidth or gridHeight ~= mapHeight then
		return nil
	end
	if closingKind == "vertical" then
		return function(cellX, cellZ)
			return cellZ * cellsX + (cellsX - 1 - cellX)
		end
	elseif closingKind == "horizontal" then
		return function(cellX, cellZ)
			return (cellsZ - 1 - cellZ) * cellsX + cellX
		end
	elseif closingKind == "central" then
		return function(cellX, cellZ)
			return (cellsZ - 1 - cellZ) * cellsX + (cellsX - 1 - cellX)
		end
	elseif closingKind == "diagonal" and cellsX == cellsZ then
		if firstDesc.angle == math.pi / 4 then
			return function(cellX, cellZ)
				return cellX * cellsX + cellZ
			end
		end
		return function(cellX, cellZ)
			return (cellsX - 1 - cellX) * cellsX + (cellsZ - 1 - cellZ)
		end
	end
	return nil
end


--------------------------------------------------------------------------------------------------------------------
-- Remapping a whole grid
--------------------------------------------------------------------------------------------------------------------

-- Builds the transformed grid: every output cell is a weighted sum of source samples at the positions the transform
-- ("taps") says it shows.
--   transform: the Transform; base: source grid (cellsX x cellsZ, cellSize, centered as described in the header)
--   interp: "bilinear" (continuous data) or "nearest" (keeps peaks sharp)
-- Returns the new grid.
function Resample.remap(transform, base, cellsX, cellsZ, cellSize, centered, interp)
	local offset = centered and 0.5 or 0
	local sample = (interp == "nearest") and nearest or bilinear
	local mirror = mirrorOf(transform, cellsX, cellsZ, cellSize, centered)
	local outGrid = {}
	for cellZ = 0, cellsZ - 1 do
		local outZ = (cellZ + offset) * cellSize
		local rowStart = cellZ * cellsX
		for cellX = 0, cellsX - 1 do
			local mirrorIndex = mirror and mirror(cellX, cellZ)
			if mirrorIndex and mirrorIndex < rowStart + cellX then
				-- the mirror cell comes earlier in iteration order, so it is already computed
				outGrid[rowStart + cellX + 1] = outGrid[mirrorIndex + 1]
			else
				local tapCount, tapsX, tapsZ, tapWeights = transform:taps((cellX + offset) * cellSize, outZ)
				local value
				if tapCount == 1 then
					value = sample(base, cellsX, cellsZ, cellSize, offset, tapsX[1], tapsZ[1])
				else
					value = 0
					for tap = 1, tapCount do
						value = value
							+ tapWeights[tap] * sample(base, cellsX, cellsZ, cellSize, offset, tapsX[tap], tapsZ[tap])
					end
				end
				outGrid[rowStart + cellX + 1] = value
			end
		end
	end
	return outGrid
end


-- Discrete data (type maps, ids): follows the dominant branch only, never mixes values.
-- Same parameters as Resample.remap without `interp`. Returns the new grid.
function Resample.remapHard(transform, base, cellsX, cellsZ, cellSize, centered)
	local offset = centered and 0.5 or 0
	local mirror = mirrorOf(transform, cellsX, cellsZ, cellSize, centered)
	local outGrid = {}
	for cellZ = 0, cellsZ - 1 do
		local outZ = (cellZ + offset) * cellSize
		local rowStart = cellZ * cellsX
		for cellX = 0, cellsX - 1 do
			local mirrorIndex = mirror and mirror(cellX, cellZ)
			if mirrorIndex and mirrorIndex < rowStart + cellX then
				outGrid[rowStart + cellX + 1] = outGrid[mirrorIndex + 1]
			else
				local srcX, srcZ = transform:map((cellX + offset) * cellSize, outZ)
				outGrid[rowStart + cellX + 1] = nearest(base, cellsX, cellsZ, cellSize, offset, srcX, srcZ)
			end
		end
	end
	return outGrid
end


-- Copies one half of a grid onto the other along the chain's closing symmetry (exact symmetry after local edits).
-- Edits `grid` in place; does nothing when the grid has no exact mirror.
function Resample.symmetrize(transform, grid, cellsX, cellsZ, cellSize, centered)
	local mirror = mirrorOf(transform, cellsX, cellsZ, cellSize, centered)
	if not mirror then
		return
	end
	for cellZ = 0, cellsZ - 1 do
		for cellX = 0, cellsX - 1 do
			local cellIndex = cellZ * cellsX + cellX
			local mirrorIndex = mirror(cellX, cellZ)
			if mirrorIndex < cellIndex then
				grid[cellIndex + 1] = grid[mirrorIndex + 1]
			end
		end
	end
end

return Resample

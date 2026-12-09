-- services/spots.lua (module Spots): metal totals and metal spots (clusters of metal cells) under a Transform. Pure
-- Lua, no engine calls; uses only the Transform object's queries (map, taps, preimages, isClean, jacobian) and plain
-- data. The grid resampling it relies on lives in services/resample.lua.
--
-- Grids are flat arrays, index = cellZ * cellsX + cellX + 1 (see services/resample.lua for the layout).

local Resample = include("services/resample.lua")

local floor = math.floor
local abs = math.abs

local Spots = {}


--------------------------------------------------------------------------------------------------------------------
-- Metal total
--------------------------------------------------------------------------------------------------------------------

-- Scales every cell by one common factor so that the grid sums to `target`, rounding each cell to a multiple of
-- `step` and capping it at maxValue. The engine stores a metal cell as one byte (0..255) times the map's maxMetal, so a
-- cell is a multiple of step = maxMetal and cannot exceed maxValue = 255 * maxMetal (Spring.SetMetalAmount, see the
-- gadget's metal step probe). The cap makes the total a non-linear function of the factor, so the factor is searched
-- (bisection on the sparse list of non-zero cells) instead of computed.
--   grid: flat metal grid; target: wanted sum; maxValue: per-cell cap (default 255); step: the quantum of a cell
--   (default 1: integer cells, a map whose maxMetal is 1)
-- Returns the new grid, the factor, the achieved total and how many cells sit at the cap; the target is missed only
-- when too many cells saturate.
function Spots.scaleToTotal(grid, target, maxValue, step)
	maxValue = maxValue or 255
	step = (step and step > 0) and step or 1
	local nonZero = {}
	for i = 1, #grid do
		if grid[i] > 0 then
			nonZero[#nonZero + 1] = grid[i]
		end
	end

	-- total of the rounded, capped cells for a given scale factor
	local function totalFor(factor)
		local total = 0
		for i = 1, #nonZero do
			local value = floor(nonZero[i] * factor / step + 0.5) * step
			total = total + (value > maxValue and maxValue or value)
		end
		return total
	end

	local scale = 1
	if #nonZero > 0 and target > 0 then
		-- never boost beyond the point where the strongest cell reaches the cap: more would flatten every spot to 255
		local peak = 0
		for i = 1, #nonZero do
			if nonZero[i] > peak then
				peak = nonZero[i]
			end
		end
		local maxScale = maxValue / peak
		if maxScale < 1 then
			maxScale = 1
		end
		if totalFor(maxScale) < target then
			scale = maxScale -- cannot reach the target without distorting the spots; the shortfall is reported
		else
			local lo, hi = 0, maxScale
			for _ = 1, 50 do
				local mid = (lo + hi) / 2
				if totalFor(mid) < target then
					lo = mid
				else
					hi = mid
				end
			end
			-- hi is the smallest factor reaching the target; lo may be closer when rounding overshoots
			scale = (abs(totalFor(lo) - target) < abs(totalFor(hi) - target)) and lo or hi
		end
	end

	local scaled, saturated, sum = {}, 0, 0
	for i = 1, #grid do
		local value = grid[i] > 0 and floor(grid[i] * scale / step + 0.5) * step or 0
		if value >= maxValue - step * 0.5 then
			value = maxValue
			saturated = saturated + 1
		end
		scaled[i] = value
		sum = sum + value
	end
	return scaled, scale, sum, saturated
end


--------------------------------------------------------------------------------------------------------------------
-- Metal spots
--------------------------------------------------------------------------------------------------------------------

-- Metal spots are small clusters of metal cells. Resampling them through a warp smears or drops cells, so each
-- cluster is lifted out of the grid and stamped, unchanged (same cells, same values), at every place the transform
-- shows it. Anything bigger than a spot (metal fields, gradients) stays in the grid and goes through the normal remap.

-- Finds the spot-sized clusters of a metal grid (8-connected cells > 0).
--   base: flat metal grid (cellsX x cellsZ)
--   opts.maxCells / opts.maxSpan: largest cluster (in cells / per side) still treated as a spot
-- Returns the spots ({ cells = { {cellX, cellZ, value}, ... }, mx, mz = value-weighted centre in cell units }) and a
-- copy of the grid with the spots cleared.
function Spots.findSpots(base, cellsX, cellsZ, opts)
	opts = opts or {}
	local maxCells = opts.maxCells or 80
	local maxSpan = opts.maxSpan or 12
	local visited, spots = {}, {}
	local clearedGrid = {}
	for i = 1, cellsX * cellsZ do
		clearedGrid[i] = base[i]
	end

	for startIndex = 1, cellsX * cellsZ do
		if base[startIndex] > 0 and not visited[startIndex] then
			-- flood fill (depth first, explicit stack) over the 8-neighbourhood
			local stack, cells = { startIndex }, {}
			visited[startIndex] = true
			local minX, maxX = cellsX, -1
			local minZ, maxZ = cellsZ, -1
			while #stack > 0 do
				local index = stack[#stack]
				stack[#stack] = nil
				local cellX = (index - 1) % cellsX
				local cellZ = floor((index - 1) / cellsX)
				cells[#cells + 1] = { cellX, cellZ, base[index] }
				minX = math.min(minX, cellX)
				maxX = math.max(maxX, cellX)
				minZ = math.min(minZ, cellZ)
				maxZ = math.max(maxZ, cellZ)
				for deltaZ = -1, 1 do
					for deltaX = -1, 1 do
						local neighborX = cellX + deltaX
						local neighborZ = cellZ + deltaZ
						if neighborX >= 0 and neighborX < cellsX and neighborZ >= 0 and neighborZ < cellsZ then
							local neighborIndex = neighborZ * cellsX + neighborX + 1
							if base[neighborIndex] > 0 and not visited[neighborIndex] then
								visited[neighborIndex] = true
								stack[#stack + 1] = neighborIndex
							end
						end
					end
				end
			end

			if #cells <= maxCells and maxX - minX < maxSpan and maxZ - minZ < maxSpan then
				-- value-weighted centre of the cluster
				local sumX, sumZ, sumWeight = 0, 0, 0
				for _, cell in ipairs(cells) do
					sumX = sumX + cell[1] * cell[3]
					sumZ = sumZ + cell[2] * cell[3]
					sumWeight = sumWeight + cell[3]
				end
				spots[#spots + 1] = { cells = cells, mx = sumX / sumWeight, mz = sumZ / sumWeight }
				for _, cell in ipairs(cells) do
					clearedGrid[cell[2] * cellsX + cell[1] + 1] = 0
				end
			end
		end
	end
	return spots, clearedGrid
end


-- Every place (world position) where the transform shows each point of `points` ({ x, z, ... } list).
-- Returns a list parallel to `points`; entry i is the list of positions { x, z } of point i.
function Spots.imagesOf(transform, points)
	local images = {}
	for i, point in ipairs(points) do
		images[i] = transform:preimages(point[1], point[2])
	end
	return images
end


-- How faithfully the transform copies a set of protected points (metal spots, geo vents): every copy must sit in a
-- clean neighbourhood (see Transform:isClean), otherwise a seam / blend band would cut it in half.
--   points[i] = { x, z, radius }; images: from Spots.imagesOf
-- Returns total copies, dirty copies, points without any copy.
function Spots.cleanliness(transform, points, images)
	local total, dirty, lost = 0, 0, 0
	for i, point in ipairs(points) do
		local copies = images[i]
		if #copies == 0 then
			lost = lost + 1
		end
		for _, copy in ipairs(copies) do
			total = total + 1
			if not transform:isClean(copy[1], copy[2], point[3]) then
				dirty = dirty + 1
			end
		end
	end
	return total, dirty, lost
end


-- Remaps a metal grid spot by spot: the spots are stamped unchanged at every image, the rest follows
-- Resample.remapHard.
--   base: flat metal grid (centered cells, cellsX x cellsZ, cellSize)
--   opts.spots / opts.field / opts.images: results of findSpots / imagesOf when the caller already has them
--   (opts.field is the grid with the spots cleared); opts.maxCells / opts.maxSpan are passed on to findSpots
-- Returns the new grid, the number of spots found and the number of copies placed.
function Spots.remapSpots(transform, base, cellsX, cellsZ, cellSize, opts)
	opts = opts or {}
	local spots, field = opts.spots, opts.field
	if not spots then
		spots, field = Spots.findSpots(base, cellsX, cellsZ, opts)
	end
	local images = opts.images
	if not images then
		local points = {}
		for i, spot in ipairs(spots) do
			points[i] = { (spot.mx + 0.5) * cellSize, (spot.mz + 0.5) * cellSize }
		end
		images = Spots.imagesOf(transform, points)
	end

	-- the remaining metal follows the dominant branch only: metal is never cross-faded, a cell is always a source value
	local outGrid = Resample.remapHard(transform, field, cellsX, cellsZ, cellSize, true)
	local placed = 0
	for i, spot in ipairs(spots) do
		-- anchor cell of the cluster: the cell the images are positioned by
		local anchorX = floor(spot.mx + 0.5)
		local anchorZ = floor(spot.mz + 0.5)
		for _, image in ipairs(images[i]) do
			local targetX = floor(image[1] / cellSize)
			local targetZ = floor(image[2] / cellSize)
			placed = placed + 1
			for _, cell in ipairs(spot.cells) do
				local stampX = cell[1] - anchorX + targetX
				local stampZ = cell[2] - anchorZ + targetZ
				if stampX >= 0 and stampX < cellsX and stampZ >= 0 and stampZ < cellsZ then
					outGrid[stampZ * cellsX + stampX + 1] = cell[3]
				end
			end
		end
	end

	-- the closing symmetry is exact on the grid: copy one half onto the other
	Resample.symmetrize(transform, outGrid, cellsX, cellsZ, cellSize, true)
	return outGrid, #spots, placed
end

return Spots

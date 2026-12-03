-- services/crease.lua (module Crease). Rounds the creases a transform leaves in the heightmap. Pure Lua, no engine
-- calls; uses only the Transform object's `map` query and plain data.
--
-- Mirroring terrain turns a hillside into a V: heights stay continuous across the fold but the slope flips sign, and
-- the heightmap shows a razor-sharp valley or ridge line (the closing symmetry axis, a map-edge fold, a mirrored
-- tile edge ...). The seam relaxation (services/relax.lua) only treats height STEPS, not these kinks. This module
--
--   * finds the fold lines from the transform alone: on a coarse detection grid it maps every node back to the
--     original map and flags the nodes where that mapping bends (an affine piece maps three collinear nodes to three
--     collinear places; a fold, a seam or a tile edge does not);
--   * measures the distance of every node to the nearest flagged node and turns it into a smoothing weight: 1 at the
--     fold, falling off smoothly to 0 at `width` elmos;
--   * replaces every fine height by  height + weight * (boxBlur(height) - height)  inside that zone, the blur
--     radius being half the width, so the fold is rounded and the terrain farther away is not touched at all;
--   * keeps protected discs (metal spots, geo vents) as they are: their weight is 0 inside the disc plus a margin.
--
-- Every step is symmetric (a symmetric grid blurred with a symmetric kernel stays symmetric; the caller symmetrizes
-- again afterwards to remove rounding noise and the truncated windows at the grid border).

local floor, abs, max, min, sqrt = math.floor, math.abs, math.max, math.min, math.sqrt

local Crease = {}

Crease.DETECT_STRIDE = 4 -- detection grid spacing, in fine cells (32 elmos on an 8 elmo heightmap)
Crease.TOLERANCE = 0.125 -- a node is on a fold when the mapping bends by more than this share of the grid spacing
Crease.DISC_MARGIN = 1.0 -- protected discs keep their shape up to radius + this many detection cells


-- Smoothstep of t clamped to 0..1.
local function smooth(t)
	if t <= 0 then
		return 0
	elseif t >= 1 then
		return 1
	end
	return t * t * (3 - 2 * t)
end


-- Largest detection stride <= DETECT_STRIDE that divides both grid extents (same idea as Relax.step).
-- Returns the stride in fine cells, or nil when there is none >= 2.
function Crease.stride(cellsX, cellsZ)
	local stride = Crease.DETECT_STRIDE
	while stride > 1 and ((cellsX - 1) % stride ~= 0 or (cellsZ - 1) % stride ~= 0) do
		stride = stride - 1
	end
	if stride < 2 then
		return nil
	end
	return stride
end


-- Flags the detection nodes where the transform's hard mapping bends.
--   transform: the Transform; nodesX / nodesZ: detection grid size; step: its spacing in elmos
-- Returns flagged (sparse boolean array, index = nodeZ * nodesX + nodeX + 1) and the number of flagged nodes.
function Crease.foldNodes(transform, nodesX, nodesZ, step)
	local srcX, srcZ = {}, {}
	for nodeZ = 0, nodesZ - 1 do
		for nodeX = 0, nodesX - 1 do
			local node = nodeZ * nodesX + nodeX + 1
			srcX[node], srcZ[node] = transform:map(nodeX * step, nodeZ * step)
		end
	end
	local tolerance = Crease.TOLERANCE * step
	local flagged, count = {}, 0
	for nodeZ = 1, nodesZ - 2 do
		for nodeX = 1, nodesX - 2 do
			local node = nodeZ * nodesX + nodeX + 1
			-- second difference of the source position along x and along z (zero for an affine piece)
			local bendX = abs(srcX[node - 1] + srcX[node + 1] - 2 * srcX[node])
				+ abs(srcZ[node - 1] + srcZ[node + 1] - 2 * srcZ[node])
			local bendZ = abs(srcX[node - nodesX] + srcX[node + nodesX] - 2 * srcX[node])
				+ abs(srcZ[node - nodesX] + srcZ[node + nodesX] - 2 * srcZ[node])
			if bendX > tolerance or bendZ > tolerance then
				flagged[node] = true
				count = count + 1
			end
		end
	end
	return flagged, count
end


-- Distance (in nodes, chamfer 1 / 1.414) of every node to the nearest flagged node.
local function distanceToFlagged(flagged, nodesX, nodesZ)
	local far = 1e9
	local distance = {}
	for node = 1, nodesX * nodesZ do
		distance[node] = flagged[node] and 0 or far
	end
	local diagonal = 1.4142
	for nodeZ = 0, nodesZ - 1 do
		for nodeX = 0, nodesX - 1 do
			local node = nodeZ * nodesX + nodeX + 1
			local value = distance[node]
			if nodeX > 0 then
				value = min(value, distance[node - 1] + 1)
			end
			if nodeZ > 0 then
				value = min(value, distance[node - nodesX] + 1)
				if nodeX > 0 then
					value = min(value, distance[node - nodesX - 1] + diagonal)
				end
				if nodeX < nodesX - 1 then
					value = min(value, distance[node - nodesX + 1] + diagonal)
				end
			end
			distance[node] = value
		end
	end
	for nodeZ = nodesZ - 1, 0, -1 do
		for nodeX = nodesX - 1, 0, -1 do
			local node = nodeZ * nodesX + nodeX + 1
			local value = distance[node]
			if nodeX < nodesX - 1 then
				value = min(value, distance[node + 1] + 1)
			end
			if nodeZ < nodesZ - 1 then
				value = min(value, distance[node + nodesX] + 1)
				if nodeX < nodesX - 1 then
					value = min(value, distance[node + nodesX + 1] + diagonal)
				end
				if nodeX > 0 then
					value = min(value, distance[node + nodesX - 1] + diagonal)
				end
			end
			distance[node] = value
		end
	end
	return distance
end


-- Smoothing weight of every detection node: 1 within one cell of a fold, falling (smoothstep) to 0 at `width` elmos,
-- and 0 inside protected discs (+ margin).
--   discs: { { x, z, radius }, ... } in world elmos
local function nodeWeights(flagged, nodesX, nodesZ, step, width, discs)
	local distance = distanceToFlagged(flagged, nodesX, nodesZ)
	local fall = max(width - step, step)
	local weights = {}
	for node = 1, nodesX * nodesZ do
		weights[node] = 1 - smooth((distance[node] * step - step) / fall)
	end
	for _, disc in ipairs(discs or {}) do
		local reach = disc[3] + Crease.DISC_MARGIN * step
		local reachSquared = reach * reach
		local firstX = max(0, floor((disc[1] - reach) / step))
		local lastX = min(nodesX - 1, floor((disc[1] + reach) / step) + 1)
		local firstZ = max(0, floor((disc[2] - reach) / step))
		local lastZ = min(nodesZ - 1, floor((disc[2] + reach) / step) + 1)
		for nodeZ = firstZ, lastZ do
			local deltaZ = nodeZ * step - disc[2]
			for nodeX = firstX, lastX do
				local deltaX = nodeX * step - disc[1]
				if deltaX * deltaX + deltaZ * deltaZ <= reachSquared then
					weights[nodeZ * nodesX + nodeX + 1] = 0
				end
			end
		end
	end
	return weights
end


-- Whole pass on a fine grid: rounds the folds of `transform` in `grid` (corner-aligned, cellsX x cellsZ nodes,
-- cellSize elmos apart), in place.
--   discs: protected discs { x, z, radius } at the places they are shown (kept untouched)
--   width: elmos from a fold at which the smoothing has faded out (0 or less = off); the blur radius is half of it
-- Returns stats { skipped, folds (flagged detection nodes), cells (fine cells touched), maxChange (elmos) }.
function Crease.run(transform, grid, cellsX, cellsZ, cellSize, discs, width)
	if not width or width <= 0 then
		return { skipped = true, folds = 0, cells = 0, maxChange = 0 }
	end
	local stride = Crease.stride(cellsX, cellsZ)
	if not stride then
		return { skipped = true, folds = 0, cells = 0, maxChange = 0 }
	end
	local step = stride * cellSize
	local nodesX, nodesZ = (cellsX - 1) / stride + 1, (cellsZ - 1) / stride + 1
	local flagged, folds = Crease.foldNodes(transform, nodesX, nodesZ, step)
	if folds == 0 then
		return { folds = 0, cells = 0, maxChange = 0 }
	end
	local weights = nodeWeights(flagged, nodesX, nodesZ, step, width, discs)

	local radius = max(1, floor(width / 2 / cellSize + 0.5)) -- blur half-width in fine cells
	local rowBlur = {} -- memo of the horizontal box blur, index = cellZ * cellsX + cellX + 1
	local function blurredRow(cellX, cellZ)
		local key = cellZ * cellsX + cellX + 1
		local cached = rowBlur[key]
		if cached then
			return cached
		end
		local rowStart = cellZ * cellsX
		local first, last = max(0, cellX - radius), min(cellsX - 1, cellX + radius)
		local sum = 0
		for sampleX = first, last do
			sum = sum + grid[rowStart + sampleX + 1]
		end
		cached = sum / (last - first + 1)
		rowBlur[key] = cached
		return cached
	end

	local newValues, touched, maxChange = {}, 0, 0
	for nodeZ = 0, nodesZ - 2 do
		for nodeX = 0, nodesX - 2 do
			local corner = nodeZ * nodesX + nodeX + 1
			local w00, w10 = weights[corner], weights[corner + 1]
			local w01, w11 = weights[corner + nodesX], weights[corner + nodesX + 1]
			if w00 > 0 or w10 > 0 or w01 > 0 or w11 > 0 then
				for localZ = 0, stride - 1 do
					local cellZ = nodeZ * stride + localZ
					local fractionZ = localZ / stride
					for localX = 0, stride - 1 do
						local cellX = nodeX * stride + localX
						local fractionX = localX / stride
						local weight = (w00 * (1 - fractionX) + w10 * fractionX) * (1 - fractionZ)
							+ (w01 * (1 - fractionX) + w11 * fractionX) * fractionZ
						if weight > 0.001 then
							local firstZ, lastZ = max(0, cellZ - radius), min(cellsZ - 1, cellZ + radius)
							local sum = 0
							for sampleZ = firstZ, lastZ do
								sum = sum + blurredRow(cellX, sampleZ)
							end
							local key = cellZ * cellsX + cellX + 1
							local old = grid[key]
							local new = old + weight * (sum / (lastZ - firstZ + 1) - old)
							newValues[key] = new
							touched = touched + 1
							maxChange = max(maxChange, abs(new - old))
						end
					end
				end
			end
		end
	end
	for key, value in pairs(newValues) do
		grid[key] = value
	end
	return { folds = folds, cells = touched, maxChange = maxChange }
end

return Crease

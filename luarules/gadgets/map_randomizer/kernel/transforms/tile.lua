-- tile: grid of cells (repeat / mirror / brick offset / shuffled / flipped cells, optional seam blend).
--   srcX, srcZ  a position in the ORIGINAL map that an output position reads from
--   outX, outZ  a position in the transformed (output) map
--   x, z        a position with no particular source/output meaning (e.g. between two chain steps)
local Mathx = include("common/mathx.lua")
local Draw = include("common/draw.lua")

local floor, ceil, sin, cos, abs, pi = math.floor, math.ceil, math.sin, math.cos, math.abs, math.pi
local min, max = math.min, math.max

local smooth = Mathx.smooth
local push = Mathx.push

-- upper bound on the number of candidate pre-images collected while inverting a chain
local MAX_CANDIDATES = 4096

--------------------------------------------------------------------------------
-- tile
--------------------------------------------------------------------------------

-- Cells of cellWidth x cellHeight in a frame rotated by `angle` with origin (originX, originZ).
-- Frame coordinates are called (u, v). Cell (i, j) shows source cell (srcCellI, srcCellJ) of the same grid,
-- optionally flipped / turned, so a plain tile is "every cell shows cell (0, 0)".
--   mode      "repeat" (copies) or "mirror" (alternating flips: continuous seams)
--   brick     0..0.5: every second row is shifted by brick * w
--   shuffle   each cell shows a hash-picked cell of the map-sized grid instead of cell (0, 0)
--   flip      each cell is randomly flipped in u and v, and (square cells) turned by 90 degrees
--   seed      0..1020, varies the hash
--   band      cross-fade width at cell borders (neighbouring cells are sampled with the same position)
-- The cell hash only uses exact small-integer arithmetic so the GLSL port gives the same answers.
-- d: descriptor (ox, oz, angle, w, h, mode, brick, shuffle, flip, seed, band)
local function build(d, ctx)
	local originX = d.ox
	local originZ = d.oz
	local cosAngle = cos(d.angle or 0)
	local sinAngle = sin(d.angle or 0)
	local cellWidth = d.w
	local cellHeight = d.h or d.w
	local mirror = d.mode == "mirror"
	local brick = d.brick or 0
	local shuffle = d.shuffle and true or false
	local flip = d.flip and true or false
	local seed = d.seed or 0
	local bandWidth = d.band or 0
	local square = abs(cellWidth - cellHeight) < 1e-6
	-- number of cells needed to cover the map (at least 2 so shuffling has something to choose from)
	local cellsX = max(2, ceil(ctx.W / cellWidth))
	local cellsZ = max(2, ceil(ctx.H / cellHeight))

	-- World position -> frame coordinates (u, v).
	local function toLocal(x, z)
		local relX = x - originX
		local relZ = z - originZ
		return relX * cosAngle + relZ * sinAngle, -relX * sinAngle + relZ * cosAngle
	end

	-- Frame coordinates (u, v) -> world position.
	local function toWorld(u, v)
		return originX + u * cosAngle - v * sinAngle, originZ + u * sinAngle + v * cosAngle
	end

	-- Pseudo-random value in [0, 1) for cell (i, j); `salt` gives independent values per purpose.
	local function cellHash(i, j, salt)
		local hash = (i * 37 + j * 101 + salt * 211 + seed * 53 + 17) % 1021
		hash = (hash * hash + 3 * hash + 5) % 1021
		hash = (hash * hash + 7 * hash + 13 + i * 3) % 1021
		hash = (hash * hash + 11 * hash + 29 + j * 5) % 1021
		return hash / 1021
	end

	-- Horizontal offset of row j (brick pattern).
	local function shift(j)
		return brick * cellWidth * (j % 2)
	end

	-- Flips, turn and source cell of cell (i, j).
	local function cellInfo(i, j)
		local flipU = (mirror and i % 2 == 1) and -1 or 1
		local flipV = (mirror and j % 2 == 1) and -1 or 1
		local swap = false
		if flip then
			if cellHash(i, j, 1) < 0.5 then
				flipU = -flipU
			end
			if cellHash(i, j, 2) < 0.5 then
				flipV = -flipV
			end
			swap = square and cellHash(i, j, 3) < 0.5
		end
		local srcCellI = 0
		local srcCellJ = 0
		if shuffle then
			srcCellI = floor(cellHash(i, j, 4) * cellsX)
			srcCellJ = floor(cellHash(i, j, 5) * cellsZ)
		end
		return flipU, flipV, swap, srcCellI, srcCellJ
	end

	-- Position (frame coordinates) that cell (i, j) shows at frame position (u, v).
	local function sourceFrame(u, v, i, j)
		local flipU, flipV, swap, srcCellI, srcCellJ = cellInfo(i, j)
		-- position inside the cell, then flipped / turned
		local cellU = u - shift(j) - i * cellWidth
		local cellV = v - j * cellHeight
		if swap then
			cellU, cellV = cellV, cellU
		end
		if flipU < 0 then
			cellU = cellWidth - cellU
		end
		if flipV < 0 then
			cellV = cellHeight - cellV
		end
		return srcCellI * cellWidth + cellU, srcCellJ * cellHeight + cellV
	end

	-- Intermediate positions of a chain can lie well outside the map (rotations, zooms, other tiles):
	-- bound the frame region that has to be searched for candidate cells.
	local pad = max(ctx.W, ctx.H)
	local minU = math.huge
	local maxU = -math.huge
	local minV = math.huge
	local maxV = -math.huge
	local paddedCorners = {
		{ -pad, -pad },
		{ ctx.W + pad, -pad },
		{ -pad, ctx.H + pad },
		{ ctx.W + pad, ctx.H + pad },
	}
	for _, corner in ipairs(paddedCorners) do
		local u, v = toLocal(corner[1], corner[2])
		minU = min(minU, u)
		maxU = max(maxU, u)
		minV = min(minV, v)
		maxV = max(maxV, v)
	end

	local item = {}

	-- Gather step: find the cell containing (x, z) and return the position that cell shows there.
	item.f = function(x, z)
		local u, v = toLocal(x, z)
		local j = floor(v / cellHeight)
		local i = floor((u - shift(j)) / cellWidth)
		local srcU, srcV = sourceFrame(u, v, i, j)
		local srcX, srcZ = toWorld(srcU, srcV)
		return srcX, srcZ, 1
	end

	if bandWidth > 0 then
		-- Distance from `coord` (position inside a cell of length `size`) to the nearest border,
		-- and the direction (-1 / +1) of the neighbour cell across that border.
		local function nearest(coord, size)
			if coord < size - coord then
				return coord, -1
			end
			return size - coord, 1
		end

		-- Blend weight of the neighbour cell at the given distance from the border (0 outside the band).
		local function neighbourWeight(borderDist)
			if borderDist >= bandWidth then
				return 0
			end
			return smooth((bandWidth - borderDist) / (2 * bandWidth))
		end

		-- Up to four taps: own cell and the nearest neighbours across the u and v borders.
		-- Returns a list of { x, z, weight }.
		item.multi = function(x, z)
			local u, v = toLocal(x, z)
			local j = floor(v / cellHeight)
			local i = floor((u - shift(j)) / cellWidth)
			local distU, dirU = nearest(u - shift(j) - i * cellWidth, cellWidth)
			local distV, dirV = nearest(v - j * cellHeight, cellHeight)
			local weightU = neighbourWeight(distU)
			local weightV = neighbourWeight(distV)
			local tapList = {}
			local function addTap(cellI, cellJ, tapWeight)
				if tapWeight > 1e-9 then
					local srcU, srcV = sourceFrame(u, v, cellI, cellJ)
					local tapX, tapZ = toWorld(srcU, srcV)
					tapList[#tapList + 1] = { tapX, tapZ, tapWeight }
				end
			end
			addTap(i, j, (1 - weightU) * (1 - weightV))
			addTap(i + dirU, j, weightU * (1 - weightV))
			if weightV > 0 then
				-- the neighbouring row may be brick-shifted, so its column is recomputed
				local neighbourJ = j + dirV
				local neighbourI = floor((u - shift(neighbourJ)) / cellWidth)
				local distU2, dirU2 = nearest(u - shift(neighbourJ) - neighbourI * cellWidth, cellWidth)
				local weightU2 = neighbourWeight(distU2)
				addTap(neighbourI, neighbourJ, weightV * (1 - weightU2))
				addTap(neighbourI + dirU2, neighbourJ, weightV * weightU2)
			end
			return tapList
		end
	end

	-- Every cell whose source cell contains the query point shows it somewhere: invert that cell's flips and turn.
	item.cand = function(x, z, candidates)
		local queryU, queryV = toLocal(x, z)
		for j = floor(minV / cellHeight) - 1, ceil(maxV / cellHeight) + 1 do
			local rowShift = shift(j)
			for i = floor((minU - rowShift) / cellWidth) - 1, ceil((maxU - rowShift) / cellWidth) + 1 do
				local flipU, flipV, swap, srcCellI, srcCellJ = cellInfo(i, j)
				local cellU = queryU - srcCellI * cellWidth
				local cellV = queryV - srcCellJ * cellHeight
				if cellU >= -1e-6 and cellU <= cellWidth + 1e-6 and cellV >= -1e-6 and cellV <= cellHeight + 1e-6 then
					if flipU < 0 then
						cellU = cellWidth - cellU
					end
					if flipV < 0 then
						cellV = cellHeight - cellV
					end
					if swap then
						cellU, cellV = cellV, cellU
					end
					local candX, candZ = toWorld(i * cellWidth + rowShift + cellU, j * cellHeight + cellV)
					push(candidates, candX, candZ)
					if #candidates >= MAX_CANDIDATES then
						return
					end
				end
			end
		end
	end

	return item
end

-- Shader program slots 2..3 (slots 4 and 5 are unused by tile).
local function pack(desc, node, slot)
	if desc.brick or desc.shuffle or desc.flip then
		error("map randomizer transform: tile brick/shuffle/flip have no shader port")
	end
	local angle = desc.angle or 0
	slot[2] = { desc.ox, desc.oz, cos(angle), sin(angle) }
	slot[3] = { desc.w, desc.h or desc.w, desc.mode == "mirror" and 1 or 0, desc.band or 0 }
end

local function describe(desc)
	return string.format(
		"tile(%s %.0fx%.0f%s%s%s%s)",
		desc.mode,
		desc.w,
		desc.h or desc.w,
		desc.brick and string.format(",brick=%.2f", desc.brick) or "",
		desc.shuffle and ",shuffle" or "",
		desc.flip and ",flip" or "",
		desc.band and string.format(",band=%.0f", desc.band) or ""
	)
end

-- Tiling of the map with (mirrored or repeated) rectangular cells, possibly rotated and cross-faded.
-- Draws (9): width, mode, height, rotated chance, angle, offset x, offset z, band chance, band width.
local function make(take, mapWidth, mapHeight)
	local widthDraw, modeDraw, heightDraw = take(), take(), take()
	local rotateChance, angleDraw, offsetXDraw, offsetZDraw = take(), take(), take(), take()
	local bandChance, bandDraw = take(), take()
	local tileWidth = Draw.range(widthDraw, 0.25, 0.6) * mapWidth
	local desc = {
		kind = "tile",
		mode = Draw.pick(modeDraw, { "mirror", "repeat" }),
		w = tileWidth,
		h = tileWidth * Draw.range(heightDraw, 0.7, 1.3), -- height: 70% to 130% of the width
		angle = Draw.chance(rotateChance, 0.7) and 0 or Draw.range(angleDraw, 0, pi),
		ox = Draw.range(offsetXDraw, -0.2, 0.2) * mapWidth,
		oz = Draw.range(offsetZDraw, -0.2, 0.2) * mapHeight,
	}
	if Draw.chance(bandChance, 0.5) then
		desc.band = Draw.range(bandDraw, 150, 400) -- cross-fade across cell borders
	end
	return desc
end

local glslHelpers = [==[
// Blend weight (0..1) of a neighbouring tile cell, from the distance to the shared border; 0 outside the band.
float neighbourWeight(float borderDist, float bandWidth) {
	if (borderDist >= bandWidth) {
		return 0.0;
	}
	return smooth01((bandWidth - borderDist) / (2.0 * bandWidth));
}

// Tile cell (cellI, cellJ) seen at frame position (frameU, frameV): returns the frame position of the point it shows
// (cellSize = cell width, height), plus the flip signs of the cell (-1 on an axis where a mirrored cell is flipped).
vec2 tileCell(
	float frameU, float frameV, float cellI, float cellJ, vec2 cellSize, float mirrorFlag, out vec2 flipSign
) {
	float cellU = frameU - cellI * cellSize.x;
	float cellV = frameV - cellJ * cellSize.y;
	flipSign = vec2(1.0);
	if (mirrorFlag > 0.5) {
		if (mod(cellI, 2.0) > 0.5) {
			cellU = cellSize.x - cellU;
			flipSign.x = -1.0;
		}
		if (mod(cellJ, 2.0) > 0.5) {
			cellV = cellSize.y - cellV;
			flipSign.y = -1.0;
		}
	}
	return vec2(cellU, cellV);
}
]==]

local glslBranch = [==[
					// tile: repeat a cellWidth x cellHeight cell over the plane (in a frame rotated by the origin
					// angle), optionally mirrored; near cell borders up to three neighbour cells are blended in
					vec2 frameOrigin = vec2(prog[base + 4], prog[base + 5]);
					float frameCos = prog[base + 6];
					float frameSin = prog[base + 7];
					vec2 cellSize = vec2(prog[base + 8], prog[base + 9]);
					float mirrorFlag = prog[base + 10];
					float seamBand = prog[base + 11];
					vec2 relPos = curPos - frameOrigin;
					float frameU = relPos.x * frameCos + relPos.y * frameSin;
					float frameV = -relPos.x * frameSin + relPos.y * frameCos;
					mat2 frameRot = matFromRows(frameCos, -frameSin, frameSin, frameCos);
					mat2 frameRotInv = matFromRows(frameCos, frameSin, -frameSin, frameCos);
					float cellI = floor(frameU / cellSize.x);
					float cellJ = floor(frameV / cellSize.y);
					vec2 flipSign;
					vec2 cellPos = tileCell(frameU, frameV, cellI, cellJ, cellSize, mirrorFlag, flipSign);
					posA = frameOrigin + vec2(cellPos.x * frameCos - cellPos.y * frameSin,
						cellPos.x * frameSin + cellPos.y * frameCos);
					jacA = frameRot * matFromRows(flipSign.x, 0.0, 0.0, flipSign.y) * frameRotInv;
					blendA = 1.0;
					if (seamBand > 0.0) {
						// up to three more taps from the neighbouring cells, blended near the borders
						float inCellU = frameU - cellI * cellSize.x;
						float inCellV = frameV - cellJ * cellSize.y;
						float neighbourStepU = inCellU < cellSize.x - inCellU ? -1.0 : 1.0;
						float neighbourStepV = inCellV < cellSize.y - inCellV ? -1.0 : 1.0;
						float weightU = neighbourWeight(min(inCellU, cellSize.x - inCellU), seamBand);
						float weightV = neighbourWeight(min(inCellV, cellSize.y - inCellV), seamBand);
						// neighbourIdx 1 = across the U border, 2 = across the V border, 3 = diagonal
						for (int neighbourIdx = 1; neighbourIdx < 4; neighbourIdx++) {
							float neighbourI = cellI + (neighbourIdx == 1 || neighbourIdx == 3 ? neighbourStepU : 0.0);
							float neighbourJ = cellJ + (neighbourIdx >= 2 ? neighbourStepV : 0.0);
							float neighbourBlend = (neighbourIdx == 1) ? weightU * (1.0 - weightV)
								: ((neighbourIdx == 2) ? weightV * (1.0 - weightU) : weightU * weightV);
							if (neighbourBlend > 1e-9 && stackTop < 15) {
								vec2 neighbourFlip;
								vec2 neighbourCell = tileCell(frameU, frameV, neighbourI, neighbourJ, cellSize,
									mirrorFlag, neighbourFlip);
								vec2 neighbourPos = frameOrigin + vec2(
									neighbourCell.x * frameCos - neighbourCell.y * frameSin,
									neighbourCell.x * frameSin + neighbourCell.y * frameCos);
								mat2 neighbourJac = frameRot * matFromRows(neighbourFlip.x, 0.0, 0.0, neighbourFlip.y)
									* frameRotInv;
								// this tap is parked here, not through blendA: it gets the step's out-of-bounds rule too
								edgeFold(neighbourPos, neighbourJac, edgeX, edgeZ);
								stackPos[stackTop] = neighbourPos;
								stackJac[stackTop] = neighbourJac * curJac;
								stackWeight[stackTop] = curWeight * neighbourBlend;
								stackNode[stackTop] = nextNode;
								stackTop++;
							}
						}
						curWeight *= (1.0 - weightU) * (1.0 - weightV);
					}
]==]

return {
	name = "tile",
	kindId = 3,
	draws = 9,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = { helpers = glslHelpers, branch = glslBranch },
}

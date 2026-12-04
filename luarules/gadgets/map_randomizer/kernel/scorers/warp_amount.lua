-- scorers/warp_amount.lua (scorer "warpAmount"): how much "warped" or "torn apart" the transform is. Pure function of
-- ctx.transform, ctx.mapWidth and ctx.mapHeight (no heights, no metal). See docs/CONTRACT.md, section "Scorers".
--
-- The OUTPUT map is sampled on a regular grid (spacing sampleStep elmos, cell centres). Every node asks the transform
-- where it reads from, (srcX, srcZ) = transform:map(outX, outZ) (the dominant branch, i.e. before band blending).
-- Two things are measured:
--   1. Tearing. A right or down neighbour pair is TORN when its two source positions are farther apart than
--      jumpFactor * sampleStep elmos (a continuous map moves the source about one step for one step; the same test as
--      seamStep). tearLength = tornPairs * sampleStep (elmos); tearRatio = tearLength / ((mapWidth + mapHeight) / 2),
--      the cut length in map sizes (a straight cut across a map is about 1 to 1.4; the cut line of a central symmetry
--      counts too). tearPenalty = clamp((tearRatio - okTear) / (badTear - okTear), 0, 1).
--   2. Stretching. At every node that is not next to a torn pair, and whose central difference did not straddle a
--      seam, the Jacobian J of the map (srcOffset per outOffset, central differences with step sampleStep / 4) is
--      taken. Its singular values smax >= smin give stretchRatio = smax / smin: 1 = a pure rotation, mirror or uniform
--      scale (nothing warped, however much it is zoomed), larger = shear / anisotropic stretch / squeeze.
--      stretchPenalty = clamp((stretchRatio - okRatio) / (badRatio - okRatio), 0, 1); meanStretchPenalty is its mean
--      over the counted nodes (0 when none is counted). A central difference straddles a seam when a Jacobian entry
--      exceeds 8 (the source moved by more than 8 * 2 * step / 4 over the two samples).
--
-- score = 100 * (1 - (stretchWeight * meanStretchPenalty + (1 - stretchWeight) * tearPenalty)), clamped to 0..100.
-- Units: ratios are dimensionless, lengths are elmos. A pure mirror, rotation or tile scores about 100 on its own,
-- a warp step slightly lower, an nfold with ring / twist / wedge much lower (shear and cuts).
--
-- The node mapping is memoised in ctx.cache.warpNodes (not shared with other scorers).

local abs, sqrt, log, floor, ceil, min, max = math.abs, math.sqrt, math.log, math.floor, math.ceil, math.min, math.max

-- neutral defaults; the real values come from the rules table
local DEFAULTS = {
	sampleStep = 64, jumpFactor = 3, okTear = 1.5, badTear = 6, okRatio = 1.15, badRatio = 2.5, stretchWeight = 0.5,
}

-- Jacobian entries above this mean that a central difference straddled a seam
local SEAM_JACOBIAN = 8

-- stretch ratios are capped so that a single degenerate node cannot dominate the statistics
local MAX_RATIO = 1000

local WarpAmount = { name = "warpAmount" }


-- Clamps a value to 0..1.
local function clamp01(value)
	return value < 0 and 0 or (value > 1 and 1 or value)
end


-- Value at quantile `fraction` (0..1) of an ascending sorted list (nearest rank).
local function quantile(sorted, fraction)
	return sorted[max(1, min(#sorted, ceil(fraction * #sorted)))]
end


-- The hard source position of every node of the sample grid, memoised in ctx.cache.warpNodes.
--   ctx: scoring context; step: sample spacing in elmos
-- Returns { step, nodesX, nodesZ, srcX = {...}, srcZ = {...} } (flat, index = nodeZ * nodesX + nodeX + 1).
local function nodeSources(ctx, step)
	local cached = ctx.cache.warpNodes
	if cached and cached.step == step and cached.mapWidth == ctx.mapWidth and cached.mapHeight == ctx.mapHeight then
		return cached
	end
	local nodesX = max(2, floor(ctx.mapWidth / step))
	local nodesZ = max(2, floor(ctx.mapHeight / step))
	local srcXs, srcZs = {}, {}
	local transform = ctx.transform
	for nodeZ = 0, nodesZ - 1 do
		local rowStart = nodeZ * nodesX
		for nodeX = 0, nodesX - 1 do
			local srcX, srcZ = transform:map((nodeX + 0.5) * step, (nodeZ + 0.5) * step)
			srcXs[rowStart + nodeX + 1] = srcX
			srcZs[rowStart + nodeX + 1] = srcZ
		end
	end
	cached = {
		step = step, mapWidth = ctx.mapWidth, mapHeight = ctx.mapHeight,
		nodesX = nodesX, nodesZ = nodesZ, srcX = srcXs, srcZ = srcZs,
	}
	ctx.cache.warpNodes = cached
	return cached
end


-- Singular values of the 2x2 matrix [ j11 j12 ; j21 j22 ] (closed form from J^T J).
-- Returns smax, smin with smax >= smin >= 0.
local function singularValues(j11, j12, j21, j22)
	local a = j11 * j11 + j21 * j21
	local b = j11 * j12 + j21 * j22
	local c = j12 * j12 + j22 * j22
	local half = (a + c) / 2
	local smax = sqrt(half + sqrt(((a - c) / 2) ^ 2 + b * b))
	-- smax * smin = |det J|: more accurate than the small eigenvalue, which suffers from cancellation
	local smin = smax > 0 and abs(j11 * j22 - j12 * j21) / smax or 0
	return smax, smin
end


-- Scores how warped / torn the transform is.
--   ctx: needs transform, mapWidth, mapHeight
--   limits: { sampleStep, jumpFactor, okTear, badTear, okRatio, badRatio, stretchWeight } (defaults 64, 3, 1.5, 6,
--   1.15, 2.5, 0.5)
-- Returns { score, measure = { nodes, countedNodes, tornPairs, tearLength, tearRatio, tearPenalty, meanStretchRatio,
-- p95StretchRatio, maxStretchRatio, fractionOverBad, meanScaleChange, meanStretchPenalty }, note } or
-- { skipped = true, note }.
function WarpAmount.evaluate(ctx, limits)
	if not (ctx.transform and ctx.mapWidth and ctx.mapHeight and ctx.mapWidth > 0 and ctx.mapHeight > 0) then
		return { skipped = true, note = "needs transform and map size" }
	end
	ctx.cache = ctx.cache or {}
	limits = limits or {}
	local step = limits.sampleStep or DEFAULTS.sampleStep
	local jumpFactor = limits.jumpFactor or DEFAULTS.jumpFactor
	local okTear = limits.okTear or DEFAULTS.okTear
	local badTear = limits.badTear or DEFAULTS.badTear
	local okRatio = limits.okRatio or DEFAULTS.okRatio
	local badRatio = limits.badRatio or DEFAULTS.badRatio
	local stretchWeight = limits.stretchWeight or DEFAULTS.stretchWeight
	if step <= 0 or badTear <= okTear or badRatio <= okRatio then
		return { skipped = true, note = "invalid limits" }
	end

	local nodes = nodeSources(ctx, step)
	local nodesX, nodesZ, srcXs, srcZs = nodes.nodesX, nodes.nodesZ, nodes.srcX, nodes.srcZ
	local jumpLimit = jumpFactor * step

	-- torn pairs: tornRight[i] = pair (i, i + 1), tornDown[i] = pair (i, i + nodesX)
	local tornRight, tornDown, tornPairs = {}, {}, 0
	local function isTorn(indexA, indexB)
		local deltaX, deltaZ = srcXs[indexA] - srcXs[indexB], srcZs[indexA] - srcZs[indexB]
		return sqrt(deltaX * deltaX + deltaZ * deltaZ) > jumpLimit
	end
	for nodeZ = 0, nodesZ - 1 do
		for nodeX = 0, nodesX - 1 do
			local index = nodeZ * nodesX + nodeX + 1
			if nodeX + 1 < nodesX and isTorn(index, index + 1) then
				tornRight[index] = true
				tornPairs = tornPairs + 1
			end
			if nodeZ + 1 < nodesZ and isTorn(index, index + nodesX) then
				tornDown[index] = true
				tornPairs = tornPairs + 1
			end
		end
	end
	local tearLength = tornPairs * step
	local tearRatio = tearLength / ((ctx.mapWidth + ctx.mapHeight) / 2)
	local tearPenalty = clamp01((tearRatio - okTear) / (badTear - okTear))

	-- stretching at the nodes that are clear of tears
	local transform = ctx.transform
	local epsilon = step / 4
	local ratios, penaltySum, scaleSum, over = {}, 0, 0, 0
	for nodeZ = 0, nodesZ - 1 do
		for nodeX = 0, nodesX - 1 do
			local index = nodeZ * nodesX + nodeX + 1
			local nearTear = tornRight[index] or tornDown[index]
				or (nodeX > 0 and tornRight[index - 1]) or (nodeZ > 0 and tornDown[index - nodesX])
			if not nearTear then
				local j11, j12, j21, j22 = transform:jacobian((nodeX + 0.5) * step, (nodeZ + 0.5) * step, epsilon)
				if abs(j11) <= SEAM_JACOBIAN and abs(j12) <= SEAM_JACOBIAN and abs(j21) <= SEAM_JACOBIAN
					and abs(j22) <= SEAM_JACOBIAN then
					local smax, smin = singularValues(j11, j12, j21, j22)
					local ratio = MAX_RATIO
					if smin > 1e-9 then
						ratio = min(MAX_RATIO, smax / smin)
					end
					ratios[#ratios + 1] = ratio
					penaltySum = penaltySum + clamp01((ratio - okRatio) / (badRatio - okRatio))
					scaleSum = scaleSum + abs(0.5 * log(max(smax * smin, 1e-18)))
					if ratio > badRatio then
						over = over + 1
					end
				end
			end
		end
	end

	local counted = #ratios
	local meanStretchPenalty = counted > 0 and penaltySum / counted or 0
	local ratioSum = 0
	for i = 1, counted do
		ratioSum = ratioSum + ratios[i]
	end
	table.sort(ratios)
	local meanRatio = counted > 0 and ratioSum / counted or 1
	local p95Ratio = counted > 0 and quantile(ratios, 0.95) or 1
	local maxRatio = counted > 0 and ratios[counted] or 1
	local fractionOverBad = counted > 0 and over / counted or 0

	local score = 100 * (1 - (stretchWeight * meanStretchPenalty + (1 - stretchWeight) * tearPenalty))
	return {
		score = max(0, min(100, score)),
		measure = {
			nodes = nodesX * nodesZ, countedNodes = counted, tornPairs = tornPairs, tearLength = tearLength,
			tearRatio = tearRatio, tearPenalty = tearPenalty, meanStretchRatio = meanRatio,
			p95StretchRatio = p95Ratio, maxStretchRatio = maxRatio, fractionOverBad = fractionOverBad,
			meanScaleChange = counted > 0 and scaleSum / counted or 0, meanStretchPenalty = meanStretchPenalty,
		},
		note = string.format(
			"stretch mean %.2f (p95 %.2g), %.1f%% of the map badly stretched; cut length %.1f x map size",
			meanRatio, p95Ratio, 100 * fractionOverBad, tearRatio
		),
	}
end

return WarpAmount

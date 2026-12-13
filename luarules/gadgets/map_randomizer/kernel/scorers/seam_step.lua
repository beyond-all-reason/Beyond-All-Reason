-- scorers/seam_step.lua (scorer "seamStep"): how much of the transform's hard seam length has matching heights on both
-- sides. Pure Lua, no engine calls. See docs/CONTRACT.md, section "Scorers".
--
-- The source height field is read through the HARD (dominant branch) mapping of the chain, on the coarse height grid
-- (cellsX x cellsZ nodes, spacing cellSize, corner-aligned). A continuous map moves the source position by about one
-- cell when the output position moves by one cell. A neighbour pair of nodes whose source positions are further apart
-- than jumpFactor * cellSize therefore straddles a hard seam: the two sides read unrelated places of the source map.
-- The seams found this way are those of select masks, tile edges, fold lines and the closing symmetry. Note that a
-- central closing symmetry cuts the map along a line too: there the point p and its mirror 2c - p meet, and the
-- source positions on the two sides of that line are not neighbours, so it counts as a seam like any other (its gap
-- is |h(p) - h(2c - p)|).
--
-- For such a pair the two sides read the heights hA = h(srcA) and hB = h(srcB); the step is |hA - hB|. The pair
-- MATCHES when step <= maxDelta (elmos). Every pair stands for cellSize elmos of seam length, so
--   score = 100 * matched seam length / seam length = 100 * matched pairs / seam pairs   (100 when there is no seam).
-- The cross-fade band (bandWidth) is deliberately NOT part of the score: a band only spreads a gap over a wider strip,
-- it hides nothing, a gap along the whole seam stays a gap. (meanSlope / worstSlope, step / (2 * bandWidth), are
-- reported for information only, and only when ctx.bandWidth is known.)

local Resample = include("services/resample.lua")

local bilinear = Resample.bilinear
local sqrt, ceil, min, max = math.sqrt, math.ceil, math.min, math.max

-- neutral defaults; the real values come from the rules table
local DEFAULTS = { maxDelta = 30, jumpFactor = 3 }

local SeamStep = { name = "seamStep" }


-- The hard source position of every node of the height grid, shared through ctx.cache.nodeSources.
--   ctx: scoring context (ctx.transform, ctx.cache); heights: { cellsX, cellsZ, cellSize }
-- Returns { cellsX, cellsZ, cellSize, srcX = {...}, srcZ = {...} } (flat, index = cellZ * cellsX + cellX + 1).
local function nodeSources(ctx, heights)
	local cache = ctx.cache
	local cached = cache.nodeSources
	local cellsX, cellsZ, cellSize = heights.cellsX, heights.cellsZ, heights.cellSize
	if cached and cached.cellsX == cellsX and cached.cellsZ == cellsZ and cached.cellSize == cellSize then
		return cached
	end
	local srcXs, srcZs = {}, {}
	local transform = ctx.transform
	for cellZ = 0, cellsZ - 1 do
		local rowStart = cellZ * cellsX
		for cellX = 0, cellsX - 1 do
			local srcX, srcZ = transform:map(cellX * cellSize, cellZ * cellSize)
			srcXs[rowStart + cellX + 1] = srcX
			srcZs[rowStart + cellX + 1] = srcZ
		end
	end
	cached = { cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize, srcX = srcXs, srcZ = srcZs }
	cache.nodeSources = cached
	return cached
end


-- Value at quantile `fraction` (0..1) of an ascending sorted list (nearest rank).
local function quantile(sorted, fraction)
	local index = max(1, min(#sorted, ceil(fraction * #sorted)))
	return sorted[index]
end


-- Scores the hard seams of the chain.
--   ctx: needs heights and transform (bandWidth only feeds the informational slope numbers)
--   limits: { maxDelta, jumpFactor } (defaults 30 elmos, 3)
-- Returns { score, measure = { seamEdges, seamLengthElmos, matchedFraction, meanStep, p95Step, maxStep, medianStep,
-- meanSlope, worstSlope }, note } or { skipped = true, note }. meanSlope and worstSlope are informational (0 without
-- ctx.bandWidth) and never enter the score.
function SeamStep.evaluate(ctx, limits)
	local heights = ctx.heights
	if not (heights and heights.grid and ctx.transform) then
		return { skipped = true, note = "needs heights and transform" }
	end
	ctx.cache = ctx.cache or {}
	limits = limits or {}
	local maxDelta = limits.maxDelta or DEFAULTS.maxDelta
	local jumpFactor = limits.jumpFactor or DEFAULTS.jumpFactor

	local cellsX, cellsZ, cellSize, grid = heights.cellsX, heights.cellsZ, heights.cellSize, heights.grid
	local sources = nodeSources(ctx, heights)
	local srcXs, srcZs = sources.srcX, sources.srcZ
	local jumpLimit = jumpFactor * cellSize

	local steps = {}
	local stepSum, matched = 0, 0

	-- one neighbour pair (node indices a and b, 1-based); records the edge when it straddles a hard seam
	local function visitPair(indexA, indexB)
		local srcAX, srcAZ = srcXs[indexA], srcZs[indexA]
		local srcBX, srcBZ = srcXs[indexB], srcZs[indexB]
		local deltaX, deltaZ = srcAX - srcBX, srcAZ - srcBZ
		if sqrt(deltaX * deltaX + deltaZ * deltaZ) > jumpLimit then
			local heightA = bilinear(grid, cellsX, cellsZ, cellSize, 0, srcAX, srcAZ)
			local heightB = bilinear(grid, cellsX, cellsZ, cellSize, 0, srcBX, srcBZ)
			local step = math.abs(heightA - heightB)
			steps[#steps + 1] = step
			stepSum = stepSum + step
			if step <= maxDelta then
				matched = matched + 1
			end
		end
	end

	for cellZ = 0, cellsZ - 1 do
		local rowStart = cellZ * cellsX
		for cellX = 0, cellsX - 1 do
			local index = rowStart + cellX + 1
			if cellX + 1 < cellsX then
				visitPair(index, index + 1)
			end
			if cellZ + 1 < cellsZ then
				visitPair(index, index + cellsX)
			end
		end
	end

	local edgeCount = #steps
	if edgeCount == 0 then
		return {
			score = 100,
			measure = {
				seamEdges = 0, seamLengthElmos = 0, matchedFraction = 1, meanStep = 0, p95Step = 0, maxStep = 0,
				medianStep = 0, meanSlope = 0, worstSlope = 0,
			},
			note = "no hard seam",
		}
	end

	table.sort(steps)
	local meanStep = stepSum / edgeCount
	local maxStep = steps[edgeCount]
	local slopeScale = (ctx.bandWidth and ctx.bandWidth > 0) and 1 / (2 * ctx.bandWidth) or 0
	local matchedFraction = matched / edgeCount
	local measure = {
		seamEdges = edgeCount,
		seamLengthElmos = edgeCount * cellSize,
		matchedFraction = matchedFraction,
		meanStep = meanStep,
		p95Step = quantile(steps, 0.95),
		maxStep = maxStep,
		medianStep = quantile(steps, 0.5),
		meanSlope = meanStep * slopeScale,
		worstSlope = maxStep * slopeScale,
	}
	return {
		score = 100 * matchedFraction,
		measure = measure,
		note = string.format(
			"%d seam edges (%d elmos): %.0f%% of the seam matches within %.0f elmos (mean gap %.0f, max %.0f)",
			edgeCount, edgeCount * cellSize, 100 * matchedFraction, maxDelta, meanStep, maxStep
		),
	}
end

return SeamStep

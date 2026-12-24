-- scorers/source_usage.lua (scorer "sourceUsage"): which share of the ORIGINAL map's area the output map reads.
-- A good chain reuses about half of the vanilla map (a mirror shows one half twice); a chain that reads almost all of
-- it, or only a sliver, hides the vanilla layout less well or throws it away.
--   The output is sampled on a regular grid (limits.sampleStep elmos, at cell centres). Each sample asks the
--   transform where it reads from: srcX, srcZ = transform:map(outX, outZ) (dominant branch). The source map is cut
--   into bins of limits.binSize elmos; a bin is "used" when at least one sample reads inside it.
--   coverage = used bins / total bins            (0..1)
--   score = 100 * (1 - |coverage - target| / target), clamped to 0..100 (100 = exactly the target share)
-- Limits (neutral defaults): target = 0.5, sampleStep = 64 elmos, binSize = 256 elmos.
-- The bin must be several times the sample step: a bin of 256 elmos with 64 elmos samples gets about 16 samples when
-- it is read at full density, so a used region lights up all its bins and only the edge bins of a region (and bins
-- squeezed by a compressing chain) can be missed; with bin ~ step the result would be speckle noise.
-- Needs only ctx.transform (or ctx.usageTransform), ctx.mapWidth, ctx.mapHeight.
-- ctx.usageTransform, when given, is read instead of ctx.transform: the chain search scores a candidate step on the
-- image the earlier steps produced, but the coverage must be that of the ORIGINAL map by the whole chain so far, so
-- it passes the cumulative chain here.

local floor = math.floor

-- Evaluates the scorer.
-- Returns { score, measure = { coverage, target, usedBins, totalBins, samples }, note } or { skipped = true, note }.
local function evaluate(ctx, limits)
	local transform, mapWidth, mapHeight = ctx.usageTransform or ctx.transform, ctx.mapWidth, ctx.mapHeight
	if not transform or not mapWidth or not mapHeight or mapWidth <= 0 or mapHeight <= 0 then
		return { skipped = true, note = "no transform or map size in the context" }
	end
	limits = limits or {}
	local target = limits.target or 0.5
	local sampleStep = limits.sampleStep or 64
	local binSize = limits.binSize or 256
	if target <= 0 or sampleStep <= 0 or binSize <= 0 then
		return { skipped = true, note = "target, sampleStep and binSize must be positive" }
	end

	-- samples per axis; the spacing is mapSize / count, the nearest regular grid to sampleStep
	local samplesX = math.max(1, floor(mapWidth / sampleStep + 0.5))
	local samplesZ = math.max(1, floor(mapHeight / sampleStep + 0.5))
	local spacingX = mapWidth / samplesX
	local spacingZ = mapHeight / samplesZ
	local binsX = math.max(1, math.ceil(mapWidth / binSize))
	local binsZ = math.max(1, math.ceil(mapHeight / binSize))

	local usedFlags = {}
	local usedBins = 0
	for sampleZ = 0, samplesZ - 1 do
		local outZ = (sampleZ + 0.5) * spacingZ
		for sampleX = 0, samplesX - 1 do
			local outX = (sampleX + 0.5) * spacingX
			local srcX, srcZ = transform:map(outX, outZ)
			local binX = math.max(0, math.min(binsX - 1, floor(srcX / binSize)))
			local binZ = math.max(0, math.min(binsZ - 1, floor(srcZ / binSize)))
			local binIndex = binZ * binsX + binX + 1
			if not usedFlags[binIndex] then
				usedFlags[binIndex] = true
				usedBins = usedBins + 1
			end
		end
	end

	local totalBins = binsX * binsZ
	local coverage = usedBins / totalBins
	local score = 100 * (1 - math.abs(coverage - target) / target)
	score = math.max(0, math.min(100, score))
	return {
		score = score,
		measure = {
			coverage = coverage,
			target = target,
			usedBins = usedBins,
			totalBins = totalBins,
			samples = samplesX * samplesZ,
		},
		note = string.format("%.0f%% of the original map is used (goal %.0f%%)", 100 * coverage, 100 * target),
	}
end

return { name = "sourceUsage", evaluate = evaluate }

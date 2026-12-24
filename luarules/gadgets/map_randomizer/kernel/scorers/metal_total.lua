-- scorers/metal_total.lua (scorer "metalTotal"): total metal of the transformed map compared with the vanilla map.
-- Metal income (metal per second) is proportional to the metal map sum: an extractor yields the sum of the metal
-- cells within its radius times a constant. So the sum of the whole metal map stands for the metal/s the map offers.
--   original = ctx.metal.total, the sum of the source grid (metal map units, cell values 0..255)
--   goal     = original * limits.goalMult (default 1; the mr_metal_mult option)
--   current  = the sum of the stamped output grid, BEFORE any normalization (Spots.scaleToTotal)
--   score = 100 * (1 - |goal - current| / goal), clamped to 0..100 (100 = the goal total)
--   measure.ratio = current / original; measure.normalizeFactor = original / current, the factor normalization would
--   have to apply to get back to the vanilla total (nil when the output has no metal).
-- Needs ctx.metal (with .spots and .field), ctx.transform, ctx.protected and ctx.spotCount; skipped otherwise.

local Stamp = include("scorers/stamp.lua")

-- Sum of all cells of a flat grid.
local function gridSum(grid)
	local sum = 0
	for i = 1, #grid do
		sum = sum + grid[i]
	end
	return sum
end

-- Evaluates the scorer; `limits` is unused.
-- Returns { score, measure = { original, current, ratio, normalizeFactor }, note } or { skipped = true, note }.
local function evaluate(ctx, limits)
	if not ctx.metal or not ctx.metal.spots or not ctx.transform then
		return { skipped = true, note = "no metal map with spots in the context" }
	end
	local original = ctx.metal.total
	if not original or original <= 0 then
		return { skipped = true, note = "the vanilla map has no metal" }
	end
	local current = gridSum(Stamp.stampedMetal(ctx).outGrid)

	local goal = original * ((limits and limits.goalMult) or 1)
	local score = 100 * (1 - math.abs(goal - current) / goal)
	score = math.max(0, math.min(100, score))
	local ratio = current / original
	return {
		score = score,
		measure = {
			original = original,
			goal = goal,
			current = current,
			ratio = ratio,
			normalizeFactor = current > 0 and original / current or nil,
		},
		note = string.format("metal map total %.0f vs %.0f in the vanilla map (%.0f%%); metal/s scales with it",
			current, original, 100 * ratio),
	}
end

return { name = "metalTotal", evaluate = evaluate }

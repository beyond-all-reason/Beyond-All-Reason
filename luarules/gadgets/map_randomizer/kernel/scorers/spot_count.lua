-- scorers/spot_count.lua (scorer "spotCount"): how many metal spots the transformed map shows compared with the
-- vanilla map.
--   original = number of spots (small metal clusters) found in the source map
--   goal     = original * limits.goalMult (default 1): the count the map should show (the mr_metal_mult option)
--   current  = number of spot copies stamped into the output map (a chain that folds the map shows some spots twice,
--              one that cuts part of it away shows fewer)
--   unit: spots; score = 100 * (1 - |goal - current| / goal), clamped to 0..100 (100 = the goal count).
-- Needs ctx.metal (with .spots and .field), ctx.transform, ctx.protected and ctx.spotCount; skipped otherwise.

local Stamp = include("scorers/stamp.lua")

-- Evaluates the scorer; limits.goalMult (optional, > 0) scales the goal.
-- Returns { score, measure = { original, goal, current }, note } or { skipped = true, note }.
local function evaluate(ctx, limits)
	if not ctx.metal or not ctx.metal.spots or not ctx.transform then
		return { skipped = true, note = "no metal map with spots in the context" }
	end
	local stamped = Stamp.stampedMetal(ctx)
	local original, current = stamped.found, stamped.placed
	if original <= 0 then
		return { skipped = true, note = "the vanilla map has no metal spots" }
	end
	local goalMult = (limits and limits.goalMult) or 1
	local goal = original * goalMult

	local score = 100 * (1 - math.abs(goal - current) / goal)
	score = math.max(0, math.min(100, score))
	return {
		score = score,
		measure = { original = original, goal = goal, current = current },
		note = goalMult == 1 and string.format("%d spots in the vanilla map, %d shown", original, current)
			or string.format("%d spots in the vanilla map, goal %.0f (x%.2f), %d shown", original, goal, goalMult, current),
	}
end

return { name = "spotCount", evaluate = evaluate }

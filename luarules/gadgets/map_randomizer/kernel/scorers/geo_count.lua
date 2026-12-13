-- scorers/geo_count.lua (scorer "geoCount"): how many geothermal vents the transformed map shows compared with the
-- vanilla map.
--   original = number of geo vents of the source map (the protected points after the metal spots)
--   goal     = original * limits.goalMult (default 1; the mr_geo_mult option)
--   current  = number of places the chain shows those vents (a fold shows a vent twice, a cut that loses it zero times)
--   score    = 100 * (1 - |goal - current| / goal), clamped to 0..100 (100 = the goal count)
-- Nothing is added or removed in the map: the score only steers which chain is picked.
-- Needs ctx.transform, ctx.protected and ctx.spotCount; skipped when the map has no geo vents.

-- Number of images of every geo point under the transform (memoised in ctx.cache.geoCopies).
local function geoCopies(ctx)
	local cache = ctx.cache
	if cache and cache.geoCopies then
		return cache.geoCopies
	end
	local protected = ctx.protected or {}
	local copies = 0
	for index = (ctx.spotCount or 0) + 1, #protected do
		copies = copies + #ctx.transform:preimages(protected[index][1], protected[index][2])
	end
	if cache then
		cache.geoCopies = copies
	end
	return copies
end

-- Evaluates the scorer; limits.goalMult (optional, > 0) scales the goal.
-- Returns { score, measure = { original, goal, current }, note } or { skipped = true, note }.
local function evaluate(ctx, limits)
	if not ctx.transform or not ctx.protected then
		return { skipped = true, note = "no protected points in the context" }
	end
	local original = #ctx.protected - (ctx.spotCount or 0)
	if original <= 0 then
		return { skipped = true, note = "the map has no geo vents" }
	end
	local goalMult = (limits and limits.goalMult) or 1
	local goal = original * goalMult
	if goal <= 0 then
		return { skipped = true, note = "the geo goal is 0" }
	end
	local current = geoCopies(ctx)
	local score = math.max(0, math.min(100, 100 * (1 - math.abs(goal - current) / goal)))
	return {
		score = score,
		measure = { original = original, goal = goal, current = current },
		note = goalMult == 1 and string.format("%d geo vents in the vanilla map, %d shown", original, current)
			or string.format("%d geo vents in the vanilla map, goal %.1f (x%.2f), %d shown", original, goal, goalMult, current),
	}
end

return { name = "geoCount", evaluate = evaluate }

-- scorers/startbox_spots.lua (scorer "startboxSpots"): how many metal spots the start boxes hold in the transformed
-- map compared with the vanilla map.
--   original = number of metal spots inside the start boxes of the source map
--   current  = number of spot copies the new map shows inside the new start boxes. A new start box is the image of
--              an original one (the part of the new map that shows terrain from inside the original box), so a spot
--              that lies in a box counts once for every copy of it the chain stamps (a fold shows it twice, a cut
--              that loses it shows it zero times).
--   delta    = |goal - current|, goal = original * limits.goalMult (default 1; the mr_metal_mult option)
--   score    = 100 * ((goal - delta) / goal)^2, clamped to 0..100. The square makes the score fall faster as the
--              difference grows: 10% off scores 81, 30% off scores 49, 50% off scores 25.
-- The mirror pairing of the start boxes (see services/startbox_geometry.lua) only moves terrain between the two teams'
-- boxes, the union of all boxes stays the same, so the total over all boxes is what is compared.
--
-- Needs ctx.startRegions (list of { id, contains(x, z) } over the ORIGINAL map: Startboxes.rectRegion / ringsRegion
-- records), ctx.metal (with .spots and .field), ctx.transform, ctx.protected and ctx.spotCount.
-- ctx.priorTransform (optional) is the chain that made the source image of this ctx (the chain search scores a step on
-- the image earlier steps made, so the spot positions have to be taken back to the original map before the boxes can
-- be asked); nil = the ctx source is the original map.
-- Skipped when there are no start boxes or no spot inside them.

local Stamp = include("scorers/stamp.lua")

-- True when the original-map position lies inside any start region.
local function insideAnyRegion(regions, x, z)
	for _, region in ipairs(regions) do
		if region.contains(x, z) then
			return true
		end
	end
	return false
end

-- Evaluates the scorer; limits.goalMult (optional, > 0) scales the goal.
local function evaluate(ctx, limits)
	local regions = ctx.startRegions
	if not regions or #regions == 0 then
		return { skipped = true, note = "the map has no start boxes" }
	end
	if not ctx.metal or not ctx.metal.spots or not ctx.transform then
		return { skipped = true, note = "no metal map with spots in the context" }
	end

	-- which source spots lie in a start box (asked in original-map coordinates)
	local protected = ctx.protected or {}
	local inBox = {}
	local original = 0
	for spotIndex = 1, ctx.spotCount or 0 do
		local spot = protected[spotIndex]
		local originalX, originalZ = spot[1], spot[2]
		if ctx.priorTransform then
			originalX, originalZ = ctx.priorTransform:map(originalX, originalZ)
		end
		if insideAnyRegion(regions, originalX, originalZ) then
			inBox[spotIndex] = true
			original = original + 1
		end
	end
	if original <= 0 then
		return { skipped = true, note = "no metal spot lies inside the start boxes of the source map" }
	end

	local images = Stamp.stampedMetal(ctx).images
	local current = 0
	for spotIndex in pairs(inBox) do
		current = current + #(images[spotIndex] or {})
	end

	local goal = original * ((limits and limits.goalMult) or 1)
	local delta = math.abs(goal - current)
	local keptShare = math.max(0, (goal - delta) / goal)
	local score = math.max(0, math.min(100, 100 * keptShare * keptShare))
	return {
		score = score,
		measure = { original = original, goal = goal, current = current, delta = delta },
		note = string.format("%d spots inside the start boxes of the source map, %d shown inside the new ones",
			original, current),
	}
end

return { name = "startboxSpots", evaluate = evaluate }

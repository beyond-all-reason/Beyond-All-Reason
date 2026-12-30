-- scorers/stamp.lua: the metal map exactly as the gadget stamps it (Spots.remapSpots), shared by the metal scorers
-- (spotCount, metalTotal) so the expensive remap runs once per chain. The result is memoised in ctx.cache.stamped.
-- No normalization is applied: this is the map before Spots.scaleToTotal.

local Spots = include("services/spots.lua")

-- Stamps the source metal map through the chain.
--   ctx: scorer context; needs ctx.transform, ctx.metal (grid, cellsX, cellsZ, cellSize, spots, field),
--        ctx.protected (the first ctx.spotCount entries are the metal spots, in source coordinates)
-- Returns { outGrid, found, placed, images }: the stamped grid (flat, index = cellZ * cellsX + cellX + 1), the number
-- of spots found in the source map, the number of copies placed, and the per-spot list of output positions.
local function stampedMetal(ctx)
	local cache = ctx.cache
	if cache and cache.stamped then
		return cache.stamped
	end

	local metal = ctx.metal
	-- the same points the gadget gives imagesOf: the metal spots at the head of the protected list
	local spotPoints = {}
	local protected = ctx.protected or {}
	for i = 1, ctx.spotCount or 0 do
		spotPoints[i] = protected[i]
	end
	local images = Spots.imagesOf(ctx.transform, spotPoints)
	local outGrid, found, placed = Spots.remapSpots(
		ctx.transform, metal.grid, metal.cellsX, metal.cellsZ, metal.cellSize,
		{ spots = metal.spots, field = metal.field, images = images }
	)

	local stamped = { outGrid = outGrid, found = found, placed = placed, images = images }
	if cache then
		cache.stamped = stamped
	end
	return stamped
end

return { stampedMetal = stampedMetal }

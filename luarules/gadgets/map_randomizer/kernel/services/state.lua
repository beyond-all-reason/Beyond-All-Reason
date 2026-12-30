-- services/state.lua (module State): the "state image" of the chain search, i.e. the map as it looks after the steps
-- chosen so far. Pure data in, pure data out; uses only the Transform object (through Resample / Spots).
--
-- state = {
--   mapWidth, mapHeight,                           -- elmos
--   heights   = { grid, cellsX, cellsZ, cellSize } | nil,   -- corner-aligned, index = cellZ * cellsX + cellX + 1
--   metal     = { grid, cellsX, cellsZ, cellSize, spots, field, total } | nil,   -- cell-centred (Spots.findSpots)
--   protected = { { x, z, r, blend } ... },       -- the first spotCount entries are metal spots, the rest geo vents
--   spotCount, spotRadius, spotBlend,
-- }
-- The fields have the same formats as the scorer ctx (see docs/CONTRACT.md, "Scorers" and "Chain search").
-- A state is never modified once built: State.apply returns a new state and leaves its input untouched.

local Transform = include("core/chain.lua")
local Resample = include("services/resample.lua")
local Spots = include("services/spots.lua")

local State = {}

local DEFAULT_SPOT_RADIUS = 106
local DEFAULT_SPOT_BLEND = 96


-- Sum of all cells of a flat grid.
local function gridTotal(grid)
	local total = 0
	for i = 1, #grid do
		total = total + grid[i]
	end
	return total
end


-- Normalises the source data of a map into a state. Copies no grid; only the metal descriptor is rebuilt when it lacks
-- the spot list / field / total, so the caller's tables are never written to.
--   ctxBase = { mapWidth, mapHeight, heights, metal, protected, spotCount, spotRadius?, spotBlend? }
--   spotRadius / spotBlend default to the first spot point's r / blend, else 106 / 96
-- Returns the state.
function State.fromSource(ctxBase)
	local protected = ctxBase.protected or {}
	local spotCount = ctxBase.spotCount or 0

	local metal = ctxBase.metal
	if metal and not (metal.spots and metal.field and metal.total) then
		local spots, field = metal.spots, metal.field
		if not (spots and field) then
			spots, field = Spots.findSpots(metal.grid, metal.cellsX, metal.cellsZ)
		end
		metal = {
			grid = metal.grid, cellsX = metal.cellsX, cellsZ = metal.cellsZ, cellSize = metal.cellSize,
			spots = spots, field = field, total = metal.total or gridTotal(metal.grid),
		}
	end

	local firstSpot = spotCount > 0 and protected[1] or nil
	return {
		mapWidth = ctxBase.mapWidth,
		mapHeight = ctxBase.mapHeight,
		heights = ctxBase.heights,
		metal = metal,
		protected = protected,
		spotCount = spotCount,
		spotRadius = ctxBase.spotRadius or (firstSpot and firstSpot[3]) or DEFAULT_SPOT_RADIUS,
		spotBlend = ctxBase.spotBlend or (firstSpot and firstSpot[4]) or DEFAULT_SPOT_BLEND,
	}
end


-- Applies ONE step descriptor to a state as a gather transform: newImage(p) = image(T(p)), T = Transform.new({ desc }).
--   state: from State.fromSource / State.apply (not modified); desc: a transform descriptor (gather order, one step)
-- Returns the new state:
--   heights  bilinear remap of the old heights (nil stays nil)
--   metal    spots stamped unchanged at every image (Spots.remapSpots), then re-detected on the new grid; the new
--            spots, field and total describe the new grid (nil stays nil, spotCount becomes 0)
--   protected  new metal spots (centre of each new spot, spotRadius / spotBlend), then every image of every old geo
--            point (same r / blend)
function State.apply(state, desc)
	local mapWidth, mapHeight = state.mapWidth, state.mapHeight
	local transform = Transform.new({ desc }, mapWidth, mapHeight)

	local heights
	local srcHeights = state.heights
	if srcHeights then
		heights = {
			grid = Resample.remap(
				transform, srcHeights.grid, srcHeights.cellsX, srcHeights.cellsZ, srcHeights.cellSize, false, "bilinear"
			),
			cellsX = srcHeights.cellsX,
			cellsZ = srcHeights.cellsZ,
			cellSize = srcHeights.cellSize,
		}
	end

	local protected = {}
	local spotCount = 0
	local metal
	local srcMetal = state.metal
	if srcMetal then
		-- the metal spots are the head of the protected list, parallel to srcMetal.spots
		local spotPoints = {}
		for i = 1, state.spotCount do
			spotPoints[i] = state.protected[i]
		end
		local images = Spots.imagesOf(transform, spotPoints)
		local outGrid = Spots.remapSpots(
			transform, srcMetal.grid, srcMetal.cellsX, srcMetal.cellsZ, srcMetal.cellSize,
			{ spots = srcMetal.spots, field = srcMetal.field, images = images }
		)
		local outSpots, outField = Spots.findSpots(outGrid, srcMetal.cellsX, srcMetal.cellsZ)
		metal = {
			grid = outGrid,
			cellsX = srcMetal.cellsX,
			cellsZ = srcMetal.cellsZ,
			cellSize = srcMetal.cellSize,
			spots = outSpots,
			field = outField,
			total = gridTotal(outGrid),
		}
		spotCount = #outSpots
		for i, spot in ipairs(outSpots) do
			protected[i] = {
				(spot.mx + 0.5) * srcMetal.cellSize,
				(spot.mz + 0.5) * srcMetal.cellSize,
				state.spotRadius,
				state.spotBlend,
			}
		end
	end

	-- geo vents follow the transform: one new point per image of an old point
	for i = state.spotCount + 1, #state.protected do
		local geo = state.protected[i]
		for _, image in ipairs(transform:preimages(geo[1], geo[2])) do
			protected[#protected + 1] = { image[1], image[2], geo[3], geo[4] }
		end
	end

	return {
		mapWidth = mapWidth,
		mapHeight = mapHeight,
		heights = heights,
		metal = metal,
		protected = protected,
		spotCount = spotCount,
		spotRadius = state.spotRadius,
		spotBlend = state.spotBlend,
	}
end


-- One line of text describing a state for the log, e.g. "heights 193x193, metal 768x768 total 224185 spots 114 geo 4".
--   state: any state. Returns the text.
function State.summary(state)
	local heights = state.heights
	local text = heights and string.format("heights %dx%d", heights.cellsX, heights.cellsZ) or "heights none"
	local metal = state.metal
	if metal then
		text = text .. string.format(
			", metal %dx%d total %d spots %d", metal.cellsX, metal.cellsZ, metal.total, state.spotCount
		)
	else
		text = text .. ", metal none"
	end
	return text .. string.format(" geo %d", #state.protected - state.spotCount)
end

return State

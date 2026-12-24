-- scorers/protected_placement.lua (scorer "protectedPlacement"): how well every shown copy of a protected point (metal
-- spot, geo vent) sits in the transformed map. Pure Lua, no engine calls. See docs/CONTRACT.md, section "Scorers".
--
-- Two questions per copy (a place where Transform:preimages says the point is shown):
--   * inside the border: the copy's centre must be at least the point's radius (p[3]) away from every map edge,
--     otherwise it counts as outside and scores 0 (it cannot be shown whole).
--   * terraforming: a clean copy (Transform:isClean) is an exact copy of the neighbourhood and needs none. Any other
--     copy is redrawn by the gadget with Patches.build; the redrawn disc is lifted by Patches.liftFor so that its rim
--     meets the surroundings, and that lift is the height the terrain has to be moved by. A copy the builder gave up
--     on ("unpatched") is counted with the worst case lift.
--   rimSlope = |lift| / blend: the slope of the rim (width p[4]) that has to absorb the lift.
--
-- copyScore = 0 outside the border, else clamp((badLift - |lift|) / (badLift - okLift), 0, 1).
-- score = 100 * mean(copyScore over all copies of all protected points).
--
-- Shared through ctx.cache: preimages[i] (copies of protected point i), patches (Patches.build result), outHeights
-- ({ grid, cellsX, cellsZ, cellSize } = the bilinear remap of the source heights, computed only when needed).

local Patches = include("services/patches.lua")
local Resample = include("services/resample.lua")

local abs, sqrt = math.abs, math.sqrt

-- neutral defaults; the real values come from the rules table
local DEFAULTS = { okLift = 15, badLift = 120 }

-- a patch belongs to a copy when its centre is this close (elmos); a patch may be re-pivoted a few elmos
local PATCH_MATCH_DISTANCE = 12

local ProtectedPlacement = { name = "protectedPlacement" }


-- The copies of protected point i, memoised in ctx.cache.preimages.
--   ctx: scoring context; pointIndex: index into ctx.protected
-- Returns the list of { outX, outZ } from Transform:preimages.
local function copiesOf(ctx, pointIndex)
	local cache = ctx.cache
	cache.preimages = cache.preimages or {}
	local images = cache.preimages[pointIndex]
	if not images then
		local point = ctx.protected[pointIndex]
		images = ctx.transform:preimages(point[1], point[2])
		cache.preimages[pointIndex] = images
	end
	return images
end


-- The patch list of the chain, memoised in ctx.cache.patches. Returns the list from Patches.build.
local function patchesOf(ctx)
	local cache = ctx.cache
	if not cache.patches then
		cache.patches = Patches.build(ctx.transform, ctx.protected)
	end
	return cache.patches
end


-- The transformed (remapped, bilinear) coarse height grid, memoised in ctx.cache.outHeights.
-- Returns { grid, cellsX, cellsZ, cellSize }.
local function outHeightsOf(ctx)
	local cache = ctx.cache
	if not cache.outHeights then
		local heights = ctx.heights
		cache.outHeights = {
			grid = Resample.remap(
				ctx.transform, heights.grid, heights.cellsX, heights.cellsZ, heights.cellSize, false, "bilinear"
			),
			cellsX = heights.cellsX,
			cellsZ = heights.cellsZ,
			cellSize = heights.cellSize,
		}
	end
	return cache.outHeights
end


-- The patch that redraws the copy at (outX, outZ) of the source point `point`: the nearest patch centre within
-- PATCH_MATCH_DISTANCE whose original point is the same. Returns the patch or nil.
local function patchFor(patches, outX, outZ, point)
	local best, bestDistance = nil, PATCH_MATCH_DISTANCE
	for _, patch in ipairs(patches) do
		local distance = sqrt((patch.qx - outX) ^ 2 + (patch.qz - outZ) ^ 2)
		if distance <= bestDistance and abs(patch.mx - point[1]) <= PATCH_MATCH_DISTANCE
			and abs(patch.mz - point[2]) <= PATCH_MATCH_DISTANCE then
			best, bestDistance = patch, distance
		end
	end
	return best
end


-- Scores the placement of every copy of every protected point.
--   ctx: needs protected (non-empty), heights, transform, mapWidth, mapHeight; spotCount splits spots from geo vents
--   limits: { okLift, badLift } in elmos (defaults 15, 120)
-- Returns { score, measure = { copies, spotCopies, geoCopies, outsideBorder, patched, unpatched, meanAbsLift,
-- maxAbsLift, worstRimSlope }, note } or { skipped = true, note }. patched and unpatched count copies inside the
-- border that are not clean; the lift statistics cover those copies only (an unpatched one counts badLift).
function ProtectedPlacement.evaluate(ctx, limits)
	local protected = ctx.protected
	if not (protected and #protected > 0 and ctx.heights and ctx.heights.grid and ctx.transform
		and ctx.mapWidth and ctx.mapHeight) then
		return { skipped = true, note = "needs protected points, heights, transform and map size" }
	end
	ctx.cache = ctx.cache or {}
	limits = limits or {}
	local okLift = limits.okLift or DEFAULTS.okLift
	local badLift = limits.badLift or DEFAULTS.badLift

	local transform = ctx.transform
	local spotCount = ctx.spotCount or #protected
	local mapWidth, mapHeight = ctx.mapWidth, ctx.mapHeight
	local heights = ctx.heights

	local copies, spotCopies, geoCopies = 0, 0, 0
	local outsideBorder, patched, unpatched = 0, 0, 0
	local liftSum, maxAbsLift, worstRimSlope, scoreSum = 0, 0, 0, 0
	local patches, outHeights

	for pointIndex, point in ipairs(protected) do
		local radius = point[3]
		for _, image in ipairs(copiesOf(ctx, pointIndex)) do
			local outX, outZ = image[1], image[2]
			copies = copies + 1
			if pointIndex <= spotCount then
				spotCopies = spotCopies + 1
			else
				geoCopies = geoCopies + 1
			end

			local inside = outX >= radius and outX <= mapWidth - radius and outZ >= radius and outZ <= mapHeight - radius
			if not inside then
				outsideBorder = outsideBorder + 1
			elseif not transform:isClean(outX, outZ, radius) then
				patches = patches or patchesOf(ctx)
				local patch = patchFor(patches, outX, outZ, point)
				local absLift
				if patch then
					outHeights = outHeights or outHeightsOf(ctx)
					absLift = abs(Patches.liftFor(
						patch, outHeights.grid, heights.grid, heights.cellsX, heights.cellsZ, heights.cellSize,
						false, Resample.bilinear
					))
					patched = patched + 1
				else
					absLift = badLift
					unpatched = unpatched + 1
				end
				liftSum = liftSum + absLift
				if absLift > maxAbsLift then
					maxAbsLift = absLift
				end
				local blend = point[4]
				if blend and blend > 0 and absLift / blend > worstRimSlope then
					worstRimSlope = absLift / blend
				end
				local copyScore = (badLift - absLift) / (badLift - okLift)
				scoreSum = scoreSum + (copyScore < 0 and 0 or (copyScore > 1 and 1 or copyScore))
			else
				scoreSum = scoreSum + 1
			end
		end
	end

	if copies == 0 then
		return { score = 0, note = "none shown", measure = {
			copies = 0, spotCopies = 0, geoCopies = 0, outsideBorder = 0, patched = 0, unpatched = 0,
			meanAbsLift = 0, maxAbsLift = 0, worstRimSlope = 0,
		} }
	end

	local needTerraform = patched + unpatched
	local meanAbsLift = needTerraform > 0 and liftSum / needTerraform or 0
	return {
		score = 100 * scoreSum / copies,
		measure = {
			copies = copies, spotCopies = spotCopies, geoCopies = geoCopies, outsideBorder = outsideBorder,
			patched = patched, unpatched = unpatched, meanAbsLift = meanAbsLift, maxAbsLift = maxAbsLift,
			worstRimSlope = worstRimSlope,
		},
		note = string.format(
			"%d copies, %d outside the border, %d need terraforming (mean %.0f elmos, max %.0f)%s",
			copies, outsideBorder, needTerraform, meanAbsLift, maxAbsLift,
			unpatched > 0 and string.format(", %d unpatched", unpatched) or ""
		),
	}
end

return ProtectedPlacement

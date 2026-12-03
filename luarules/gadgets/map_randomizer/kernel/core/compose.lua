-- Seed -> transform descriptor list. Pure: same seed, map size and options give the same list everywhere.
--
-- A "descriptor" is a table describing one transform step (reflect, rotate, nfold, tile, wallpaper, warp, zoom or
-- select). The list is evaluated first-to-last on each output position; Transform.new turns it into a sampler.
-- Coordinates are in elmos, with (0, 0) at the map's top-left corner.
-- The makers of the simple kinds live in transforms/<name>.lua (make(take, mapWidth, mapHeight, bandWidth), a pure function
-- of the unit draws it declares in `draws`, see common/draw.lua); this file owns the draws, the select / twin maker, the
-- closing symmetry, the quality gate and the draw order.

local Prng = include("core/prng.lua")
local Draw = include("common/draw.lua")
local Transform = include("core/chain.lua")
local Registry = include("core/registry.lua")
local GeometryMake = include("common/geometry_make.lua")

local pi = math.pi
local min = math.min
local abs = math.abs
local randomLine = GeometryMake.randomLine
local copyLine = GeometryMake.copyLine
local unitVec = GeometryMake.unitVec

local Generate = {}

-- ===========================================================================================================
-- Quality gate
-- ===========================================================================================================

-- Quality gate for a candidate chain, on geometry alone (so synced and unsynced agree and it needs no map data):
--   coverage   share of the base map that the result actually shows; a chain that shows only a sliver of it (a small
--              wallpaper triangle, a narrow wedge) repeats that sliver and often contains no metal at all
--   border     how much more often the outer 7% strip of the base map (water, cliffs) is used than its area warrants
local MIN_COVERAGE, MAX_BORDER = 0.08, 1.7

-- Tests a candidate chain by sampling the output map on a regular grid and looking at where each sample comes from.
-- Params: descriptors (list of step descriptors), mapWidth / mapHeight (elmos).
-- Returns: ok (true if coverage and border usage are acceptable; false if the chain cannot even be built),
--          coverage (share of source-map cells shown, 0 when the chain cannot be built).
local function usable(descriptors, mapWidth, mapHeight)
	local built, transform = pcall(Transform.new, descriptors, mapWidth, mapHeight)
	if not built then
		return false, 0
	end

	local COVERAGE_GRID = 24 -- the source map is divided into 24 x 24 cells; coverage = share of cells shown
	local SAMPLES_PER_SIDE = 40 -- output positions probed: 40 x 40
	local BORDER_FRACTION = 0.07 -- width of the outer strip of the source map, as a share of its size
	local seenCells, cellCount, borderWeight = {}, 0, 0
	for j = 0, SAMPLES_PER_SIDE - 1 do
		for i = 0, SAMPLES_PER_SIDE - 1 do
			-- one output position (cell centre) maps back to tapCount source positions ("taps"), each with a weight
			-- (several taps appear where the chain cross-fades between alternatives)
			local tapCount, srcXs, srcZs, tapWeights =
				transform:taps((i + 0.5) / SAMPLES_PER_SIDE * mapWidth, (j + 0.5) / SAMPLES_PER_SIDE * mapHeight)
			for t = 1, tapCount do
				-- source position as a fraction of the map size, in [0, 1]
				local srcU, srcV = srcXs[t] / mapWidth, srcZs[t] / mapHeight
				-- taps below 0.3 weight are faint blend tails and do not count as "showing" the cell
				if tapWeights[t] > 0.3 then
					local cellKey = math.floor(srcU * COVERAGE_GRID) * COVERAGE_GRID
						+ math.floor(srcV * COVERAGE_GRID)
					if not seenCells[cellKey] then
						seenCells[cellKey] = true
						cellCount = cellCount + 1
					end
				end
				if
					srcU < BORDER_FRACTION
					or srcU > 1 - BORDER_FRACTION
					or srcV < BORDER_FRACTION
					or srcV > 1 - BORDER_FRACTION
				then
					borderWeight = borderWeight + tapWeights[t]
				end
			end
		end
	end

	local coverage = cellCount / (COVERAGE_GRID * COVERAGE_GRID)
	-- average border weight per sample, divided by the strip's share of the area (1 - inner square area):
	-- 1.0 means the border is used exactly as often as its size warrants
	local borderRatio = borderWeight / (SAMPLES_PER_SIDE * SAMPLES_PER_SIDE)
		/ (1 - (1 - 2 * BORDER_FRACTION) ^ 2)
	return coverage >= MIN_COVERAGE and borderRatio <= MAX_BORDER, coverage
end

-- ===========================================================================================================
-- Kinds and descriptor makers
-- ===========================================================================================================

-- { kind, relative weight } pairs; the weight is how likely the kind is to be drawn for a chain step.
-- Every kind has a maker: "select" below, the others are Registry.byName[kind].make.
local kindWeights = {
	{ "reflect", 5 },
	{ "rotate", 3 },
	{ "nfold", 2 },
	{ "tile", 1.5 },
	{ "wallpaper", 1.2 },
	{ "warp", 2 },
	{ "zoom", 1 },
	{ "select", 1.5 },
}

-- Descriptor builders, keyed by kind. Each is called as maker(rng, mapWidth, mapHeight, bandWidth, allowed)
-- and returns one descriptor. The select maker is here (it nests other kinds, so it draws for them); every other kind
-- is made by its transform file, which never sees the PRNG: makeKind draws the `draws` unit numbers it declares.
local makers = {}

-- n unit draws from the PRNG, as a list.
local function drawList(rng, count)
	local list = {}
	for i = 1, count do
		list[i] = rng:next()
	end
	return list
end

-- Every transform step also gets an out-of-bounds rule per axis (what a step reads when its source position falls outside
-- the map): "mirror" (reflection onto the edge) or "repeat" (wrap, same orientation), a fair coin each, no weights: the
-- scorers (seams across a wrap, usage) decide whether the map suits the draw. The two draws follow the transform's own
-- draws, so a reroll of a step redraws them with the rest of its parameters.
local EDGE_DRAWS = 2

-- Wrapping ("repeat") is switched off for now: a repeat makes a hard seam that hurt the maps too much. The two coin draws
-- are still consumed (so the random stream does not change), but every axis then gets "mirror". Api.plan sets this from
-- rules.search.edgeRepeat (host/rules.lua); the machinery for repeat (scoring, pre-images, shader) stays in place.
Generate.allowRepeat = false

-- Makes one descriptor of the given kind.
-- Params: kind (string), rng, mapWidth, mapHeight, bandWidth, allowed (set kind -> true).
-- Returns: the descriptor.
local function makeKind(kind, rng, mapWidth, mapHeight, bandWidth, allowed)
	if makers[kind] then
		return makers[kind](rng, mapWidth, mapHeight, bandWidth, allowed)
	end
	local transform = Registry.byName[kind]
	if not transform or not transform.make then
		error("map randomizer generate: no maker for kind '" .. tostring(kind) .. "'")
	end
	local draws = drawList(rng, transform.draws + EDGE_DRAWS)
	local edgeX, edgeZ = draws[transform.draws + 1], draws[transform.draws + 2]
	draws[transform.draws + 1], draws[transform.draws + 2] = nil, nil
	local desc = transform.make(Draw.reader(draws), mapWidth, mapHeight, bandWidth)
	desc.edgeX = (Generate.allowRepeat and Draw.chance(edgeX, 0.5)) and "repeat" or "mirror"
	desc.edgeZ = (Generate.allowRepeat and Draw.chance(edgeZ, 0.5)) and "repeat" or "mirror"
	return desc
end

-- Draws a non-select step (a "simple" one) among the allowed kinds.
-- Params: rng, mapWidth, mapHeight, bandWidth, allowed (set kind -> true).
-- Returns: a descriptor, or nil when no simple kind is allowed.
local function randomSimple(rng, mapWidth, mapHeight, bandWidth, allowed)
	local kinds = {}
	for _, entry in ipairs(kindWeights) do
		if entry[1] ~= "select" and allowed[entry[1]] then
			kinds[#kinds + 1] = entry
		end
	end
	if #kinds == 0 then
		return nil
	end
	local kind = rng:weighted(kinds)
	return makeKind(kind, rng, mapWidth, mapHeight, bandWidth)
end

-- Unit draws of the select maker itself (the nested steps draw their own): mask type, the mask line (5, or the disc's
-- centre and radius, 3 of them), twin chance, chance of a step on side a, chance of a step on side b.
local SELECT_DRAWS = 1 + GeometryMake.LINE_DRAWS + 3 + 1 + 2

-- A step that applies one chain on one side of a mask and another chain on the other side (cross-faded over the mask's
-- band). The mask is a half-plane bounded by a random line, or a disc.
-- Params: rng, mapWidth, mapHeight, bandWidth, allowed (set kind -> true).
-- Returns: descriptor { kind = "select", mask, a = {steps...}, b = {steps...} }; a or b may be empty (identity).
makers.select = function(rng, mapWidth, mapHeight, bandWidth, allowed)
	local take = Draw.reader(drawList(rng, SELECT_DRAWS))
	local maskDraw = take()
	local lineDraws = {}
	for i = 1, GeometryMake.LINE_DRAWS do
		lineDraws[i] = take()
	end
	local discX, discZ, discRadius = take(), take(), take()
	local twinChance, sideAChance, sideBChance = take(), take(), take()

	local mask
	local isLine = Draw.chance(maskDraw, 0.6)
	local line
	if isLine then
		line = randomLine(Draw.reader(lineDraws), mapWidth, mapHeight, bandWidth * 2)
		mask = copyLine("halfplane", line)
		mask.sign = mask.source
	else
		mask = {
			kind = "disc",
			cx = mapWidth * 0.5 + Draw.range(discX, -0.15, 0.15) * mapWidth,
			cz = mapHeight * 0.5 + Draw.range(discZ, -0.15, 0.15) * mapHeight,
			r = Draw.range(discRadius, 0.2, 0.45) * min(mapWidth, mapHeight), -- disc radius
			band = bandWidth * 2,
		}
	end

	-- twin: a different kaleidoscope on each side of the mask
	if allowed.nfold and Draw.chance(twinChance, 0.3) then
		-- the two folds are drawn in this order (a, then b)
		local stepA = makeKind("nfold", rng, mapWidth, mapHeight, bandWidth)
		local stepB = makeKind("nfold", rng, mapWidth, mapHeight, bandWidth)
		if isLine then
			-- tangent and normal of the mask line
			local tangentX, tangentZ = unitVec(line.angle)
			local normalX, normalZ = -tangentZ, tangentX
			local offset = 0.2 * min(mapWidth, mapHeight) -- how far from the line each centre sits
			-- Puts the fold centre of `desc` at `side` * offset from the line (side is +1 or -1), kept inside the map
			-- (within 10% of the edges).
			local function place(desc, side)
				desc.cx = math.max(0.1 * mapWidth, math.min(0.9 * mapWidth, line.px + side * offset * normalX))
				desc.cz = math.max(0.1 * mapHeight, math.min(0.9 * mapHeight, line.pz + side * offset * normalZ))
			end
			-- b is used where sign * distance < 0
			place(stepA, mask.sign)
			place(stepB, -mask.sign)
		else
			-- both folds share the disc's centre
			stepB.cx = mask.cx
			stepB.cz = mask.cz
		end
		return { kind = "select", mask = mask, a = { stepA }, b = { stepB } }
	end

	local listA, listB = {}, {}
	if Draw.chance(sideAChance, 0.75) then
		listA[1] = randomSimple(rng, mapWidth, mapHeight, bandWidth, allowed)
	end
	-- the second side is always tried when the first is empty, so a select never has two empty sides
	-- (unless no simple kind is allowed at all)
	if #listA == 0 or Draw.chance(sideBChance, 0.75) then
		listB[1] = randomSimple(rng, mapWidth, mapHeight, bandWidth, allowed)
	end
	return { kind = "select", mask = mask, a = listA, b = listB }
end

-- ===========================================================================================================
-- Closing symmetry
-- ===========================================================================================================

-- The chain is evaluated first-to-last on each output position (gather), so the step at index 1 is the
-- one that shapes the final terrain: making it an exact involution of the whole map guarantees
-- out(p) == out(S(p)) no matter what the remaining steps do. S is always centred on the map centre:
--   central   180 degree rotation about the centre, split by any line through it
--   vertical / horizontal   mirror across x = mapWidth/2 or z = mapHeight/2 (valid on any rectangle)
--   diagonal  mirror across a diagonal (square maps only: on a rectangle it does not map the map onto itself)
-- Params: rng, mapWidth, mapHeight, bandWidth (blend width across the seam, elmos).
-- Returns: the closing descriptor (tagged with d.closing = "central" / "vertical" / "horizontal" / "diagonal").
-- The closing variants with their weights; the diagonal is only offered on (nearly) square maps.
-- Params: mapWidth, mapHeight. Returns: list of { variant, weight }.
local function closingOptions(mapWidth, mapHeight)
	local options = { { "central", 4 }, { "vertical", 3 }, { "horizontal", 3 } }
	if abs(mapWidth - mapHeight) < 1 then
		options[#options + 1] = { "diagonal", 2 }
	end
	return options
end

-- Unit draws of a closing symmetry: which side is the source, then the angle (chance of an axis-aligned angle, angle).
local CLOSING_DRAWS = 3

-- Builds the closing descriptor of a given variant (draws CLOSING_DRAWS unit numbers from rng, all of them for every
-- variant).
local function makeClosingOfVariant(rng, closingKind, mapWidth, mapHeight, bandWidth)
	local take = Draw.reader(drawList(rng, CLOSING_DRAWS))
	local sourceDraw, axisChance, angleDraw = take(), take(), take()
	local desc = {
		px = mapWidth * 0.5,
		pz = mapHeight * 0.5,
		source = Draw.chance(sourceDraw, 0.5) and 1 or -1,
		closing = closingKind,
	}
	if closingKind == "central" then
		desc.kind = "rotate"
		desc.rot = pi
		desc.cx = desc.px
		desc.cz = desc.pz
		desc.band = bandWidth
		desc.angle = Draw.chance(axisChance, 0.6) and Draw.pick(angleDraw, { 0, pi / 2 }) or Draw.range(angleDraw, 0, pi)
	else
		desc.kind = "reflect"
		-- A symmetric blend keeps the symmetry exact: out(p) = s * f(S p) + (1 - s) * f(p) with s(-d) = 1 - s(d),
		-- so out(S p) equals out(p). It rounds off the crease where the mirrored halves meet.
		desc.band = bandWidth
		if closingKind == "vertical" then
			desc.angle = pi / 2
		elseif closingKind == "horizontal" then
			desc.angle = 0
		else
			-- the two diagonals: 45 or 135 degrees
			desc.angle = Draw.pick(angleDraw, { pi / 4, 3 * pi / 4 })
		end
	end
	return desc
end

local function makeClosing(rng, mapWidth, mapHeight, bandWidth)
	local closingKind = rng:weighted(closingOptions(mapWidth, mapHeight))
	return makeClosingOfVariant(rng, closingKind, mapWidth, mapHeight, bandWidth)
end

-- ===========================================================================================================
-- Step-by-step drawing (used by the chain search)
-- ===========================================================================================================

-- Whether a step is a wallpaper, or a select that holds one in the first step of a branch.
-- A second wallpaper (or one after a blended tile) makes the pre-image search explode, so a chain allows only one.
-- Params: desc (step descriptor). Returns: boolean.
local function hasWallpaper(desc)
	if desc.kind == "wallpaper" then
		return true
	elseif desc.kind == "select" then
		return (desc.a and desc.a[1] and hasWallpaper(desc.a[1]))
			or (desc.b and desc.b[1] and hasWallpaper(desc.b[1]))
			or false
	end
	return false
end

-- Pools for drawStep: every kind, and every kind but the wallpaper (used once the chain has one).
-- Kinds only the chain search draws: they are not in kindWeights so Generate.descriptors (the legacy seed generator)
-- keeps drawing exactly the same chains.
local searchOnlyKinds = {
	{ "displace", 1.5 },
}
local allKindsAllowed, noWallpaperAllowed = {}, {}
local allKindsPool, noWallpaperPool = {}, {}
local function addToPools(entry)
	allKindsAllowed[entry[1]] = true
	allKindsPool[#allKindsPool + 1] = entry
	if entry[1] ~= "wallpaper" then
		noWallpaperAllowed[entry[1]] = true
		noWallpaperPool[#noWallpaperPool + 1] = entry
	end
end
for _, entry in ipairs(kindWeights) do
	addToPools(entry)
end
for _, entry in ipairs(searchOnlyKinds) do
	addToPools(entry)
end

-- Creates the PRNG a chain is drawn from (the same one Generate.descriptors starts with, attempt 0).
-- Params: seed (integer). Returns: a Prng object.
function Generate.newRng(seed)
	return Prng.new(seed, 0)
end

-- Width of the seam blends for a map: a fixed 192 elmos is a hairline on a huge map, so it scales with the map size.
-- Params: band (elmos, nil = 192), mapWidth / mapHeight (elmos). Returns: band width in elmos.
function Generate.bandWidthFor(band, mapWidth, mapHeight)
	return math.max(band or 192, 0.03 * min(mapWidth, mapHeight))
end

-- Draws ONE non-closing step exactly like a candidate of Generate.descriptors (but without its coverage gate).
-- Params: rng, mapWidth / mapHeight (elmos), bandWidth (elmos),
--   chainSoFar (list of descriptors in any order; when it already holds a wallpaper, directly or inside a select
--   branch, no further wallpaper is drawn).
-- Returns: the step descriptor.
function Generate.drawStep(rng, mapWidth, mapHeight, bandWidth, chainSoFar)
	local seenWallpaper = false
	for _, desc in ipairs(chainSoFar or {}) do
		if hasWallpaper(desc) then
			seenWallpaper = true
			break
		end
	end
	if seenWallpaper then
		return makeKind(rng:weighted(noWallpaperPool), rng, mapWidth, mapHeight, bandWidth, noWallpaperAllowed)
	end
	return makeKind(rng:weighted(allKindsPool), rng, mapWidth, mapHeight, bandWidth, allKindsAllowed)
end

-- Draws a closing symmetry step (the involution that makes the whole map symmetric).
-- Params: rng, mapWidth / mapHeight (elmos), bandWidth (elmos). Returns: the closing descriptor.
function Generate.drawClosing(rng, mapWidth, mapHeight, bandWidth)
	return makeClosing(rng, mapWidth, mapHeight, bandWidth)
end

-- The kind of a step descriptor as the search sees it ("select" is a kind of its own).
-- Params: desc. Returns: string.
function Generate.kindOf(desc)
	return desc.kind
end

-- Allowed set and weighted pool for a chain: without the wallpaper once the chain has one, and without excludeKind.
local function poolFor(chainSoFar, excludeKind)
	local seenWallpaper = false
	for _, desc in ipairs(chainSoFar or {}) do
		if hasWallpaper(desc) then
			seenWallpaper = true
			break
		end
	end
	local source = seenWallpaper and noWallpaperPool or allKindsPool
	local allowed = seenWallpaper and noWallpaperAllowed or allKindsAllowed
	local pool = {}
	for _, entry in ipairs(source) do
		if entry[1] ~= excludeKind then
			pool[#pool + 1] = entry
		end
	end
	return pool, allowed
end

-- Draws ONE non-closing step of a given kind (new random parameters); the select maker respects the one-wallpaper rule.
-- Params: rng, mapWidth / mapHeight, bandWidth, chainSoFar (as drawStep), kind (string). Returns: the descriptor.
function Generate.drawStepOfKind(rng, mapWidth, mapHeight, bandWidth, chainSoFar, kind)
	local _, allowed = poolFor(chainSoFar, nil)
	return makeKind(kind, rng, mapWidth, mapHeight, bandWidth, allowed)
end

-- Draws ONE non-closing step of a random kind other than excludeKind (same weights and wallpaper rule as drawStep).
-- Params: rng, mapWidth / mapHeight, bandWidth, chainSoFar (as drawStep), excludeKind (string).
-- Returns: the descriptor (of excludeKind itself when no other kind is allowed).
function Generate.drawStepOtherKind(rng, mapWidth, mapHeight, bandWidth, chainSoFar, excludeKind)
	local pool, allowed = poolFor(chainSoFar, excludeKind)
	if #pool == 0 then
		return Generate.drawStepOfKind(rng, mapWidth, mapHeight, bandWidth, chainSoFar, excludeKind)
	end
	return makeKind(rng:weighted(pool), rng, mapWidth, mapHeight, bandWidth, allowed)
end

-- The closing variant of a closing descriptor ("central" / "vertical" / "horizontal" / "diagonal").
-- Params: desc. Returns: string or nil.
function Generate.closingVariantOf(desc)
	return desc.closing
end

-- Draws a closing symmetry of a given variant (new random parameters).
-- Params: rng, mapWidth / mapHeight, bandWidth, variant (string). Returns: the closing descriptor.
-- A diagonal on a non-square map is not possible: it is drawn as the central variant then.
function Generate.drawClosingVariant(rng, mapWidth, mapHeight, bandWidth, variant)
	local allowed = false
	for _, option in ipairs(closingOptions(mapWidth, mapHeight)) do
		if option[1] == variant then
			allowed = true
		end
	end
	return makeClosingOfVariant(rng, allowed and variant or "central", mapWidth, mapHeight, bandWidth)
end

-- Draws a closing symmetry of a random variant other than excludeVariant (same weights, diagonal only on square maps).
-- Params: rng, mapWidth / mapHeight, bandWidth, excludeVariant (string). Returns: the closing descriptor.
function Generate.drawClosingOtherVariant(rng, mapWidth, mapHeight, bandWidth, excludeVariant)
	local options = {}
	for _, option in ipairs(closingOptions(mapWidth, mapHeight)) do
		if option[1] ~= excludeVariant then
			options[#options + 1] = option
		end
	end
	return makeClosingOfVariant(rng, rng:weighted(options), mapWidth, mapHeight, bandWidth)
end

-- Draws how many steps a chain has, closing step included (as Generate.descriptors does when layers is not given).
-- Params: rng. Returns: integer in 1..4.
function Generate.layerCount(rng)
	return rng:int(1, 4)
end

-- ===========================================================================================================
-- Public entry point
-- ===========================================================================================================

-- Builds the descriptor list (the transform chain) for a seed.
-- Params: seed (integer), mapWidth / mapHeight (elmos),
--   opts (optional): layers (0 or nil = random 1..4 total steps, closing symmetry included),
--                    band (elmos), allowed (set of kinds for the non-closing steps; nil = all),
--                    attempt (re-roll counter, see below).
-- Returns: list of step descriptors; index 1 is always the closing symmetry.
function Generate.descriptors(seed, mapWidth, mapHeight, opts)
	opts = opts or {}
	-- attempt > 0 re-rolls the chain deterministically (the caller published the attempt that was accepted)
	local rng = Prng.new(seed, opts.attempt)
	-- seam blends scale with the map: a fixed 192 elmos is a hairline on a 12288 map
	local bandWidth = math.max(opts.band or 192, 0.03 * min(mapWidth, mapHeight))
	local allowed = opts.allowed
	if not allowed then
		allowed = {}
		for _, entry in ipairs(kindWeights) do
			allowed[entry[1]] = true
		end
	end

	-- weighted entries of the allowed kinds, in kindWeights order
	local pool = {}
	for _, entry in ipairs(kindWeights) do
		if allowed[entry[1]] then
			pool[#pool + 1] = entry
		end
	end

	local layerCount = (opts.layers and opts.layers > 0) and opts.layers or rng:int(1, 4)
	local descriptors = { makeClosing(rng, mapWidth, mapHeight, bandWidth) }

	-- the same allowed set / pool without wallpaper, used once a wallpaper is already in the chain
	local allowedNoWallpaper = {}
	for kind, isAllowed in pairs(allowed) do
		allowedNoWallpaper[kind] = isAllowed
	end
	allowedNoWallpaper.wallpaper = nil
	local poolNoWallpaper = {}
	for _, entry in ipairs(pool) do
		if entry[1] ~= "wallpaper" then
			poolNoWallpaper[#poolNoWallpaper + 1] = entry
		end
	end

	-- Append steps 2..layerCount. Each step is tried up to 8 times; the first candidate whose chain passes the quality
	-- gate wins, otherwise the candidate with the best coverage does.
	local seenWallpaper = false
	if #pool > 0 then
		for stepIndex = 2, layerCount do
			local bestDesc, bestCoverage
			for _ = 1, 8 do
				local desc
				if seenWallpaper and #poolNoWallpaper > 0 then
					desc = makeKind(
						rng:weighted(poolNoWallpaper), rng, mapWidth, mapHeight, bandWidth, allowedNoWallpaper
					)
				else
					desc = makeKind(rng:weighted(pool), rng, mapWidth, mapHeight, bandWidth, allowed)
				end

				-- the chain as it would be with this candidate as its last step
				local trialChain = {}
				for k = 1, stepIndex - 1 do
					trialChain[k] = descriptors[k]
				end
				trialChain[stepIndex] = desc

				local ok, coverage = usable(trialChain, mapWidth, mapHeight)
				if not bestDesc or coverage > bestCoverage then
					bestDesc, bestCoverage = desc, coverage
				end
				if ok then
					bestDesc = desc
					break
				end
			end
			if hasWallpaper(bestDesc) then
				seenWallpaper = true
			end
			descriptors[stepIndex] = bestDesc
		end
	end

	return descriptors
end

return Generate

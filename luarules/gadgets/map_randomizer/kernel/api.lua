-- The kernel's public interface: the ONLY thing the gadget, the widgets and the GL driver may call.
--
-- Everything here is plain data in, plain data out. The kernel never reads or writes the engine: the host reads the
-- layers into flat arrays, hands them in, gets the transformed arrays back and writes them. Log text is returned as
-- lines (the host prefixes and prints them). Row-major grids everywhere: index = cellZ * cellsX + cellX + 1.
--
--   Api.plan(input)            -> plan                         build the chain (search) for a map     (synced)
--   Api.restore(input)         -> plan | nil, err              rebuild a chain from its recipe text   (unsynced, widgets)
--   Api.protect.collect(input) -> { points, text, spotCount }  metal spots + geo vents that must stay whole
--   Api.protect.parse(text)    -> points
--   Api.metal.findSpots(amounts, cellsX, cellsZ)       -> spots, field
--   Api.metal.stampLayout(input)                       -> total    a map's metal layout file as metal cells
--   Api.startboxes.*                                   start region constructors and polygon helpers
--   Api.gl.vertex, Api.gl.fragment(kind), Api.gl.patchProgram(patch)   shader sources for the texture driver
--
-- A plan (everything a transform decides, keyed on the chain it holds):
--   plan.seed, plan.mapWidth, plan.mapHeight
--   plan.description, plan.signature, plan.recipe (text, nil when it could not be written), plan.recipeError
--   plan.search = { verdict, meanScore, evaluations, rerolls, maxRerolls, trace = { lines }, error }  (synced plans)
--   plan:probe()                       a few mapped points as text, to compare two sides of the game
--   plan:matches(signature, probe)     true when both equal this plan's
--   plan:protect(points)               -> patchCount   remember the protected points, derive the patches a seam cuts
--   plan:patchList()                   the patches (records read by the GL driver: qx, qz, r, blend, mx, mz, a, b, c, d)
--   plan:heights(input)                -> { grid, rockText, lines }
--   plan:metal(input)                  -> { values, lines }
--   plan:remapDiscrete(input)          -> grid                type map, grass density: values are never blended
--   plan:feature(input)                -> { keep, targets = { { x, z, heading } } }
--   plan:startboxes(regions, opts)     -> result of the start box computation (see services/startbox_geometry.lua)
--   plan:report(verbose)               -> lines               scores of every step and of the whole chain
--   plan:program(), plan:taps(x, z)    what the GL driver needs
--
-- Every verb checks its input and raises an error naming the field, so a wrong call fails at the seam.

local Transform = include("core/chain.lua")
local Generate = include("core/compose.lua")
local Recipe = include("core/recipe.lua")
local Shader = include("core/shader_assemble.lua")
local Search = include("core/search.lua")
local Scoring = include("scorers/runner.lua")
local Resample = include("services/resample.lua")
local Spots = include("services/spots.lua")
local Patches = include("services/patches.lua")
local Relax = include("services/relax.lua")
local Crease = include("services/crease.lua")
local Startboxes = include("services/startbox_geometry.lua")

local floor, abs, sin, cos, pi = math.floor, math.abs, math.sin, math.cos, math.pi
local atan2 = math.atan2 or math.atan

local Api = { VERSION = 1 }

--------------------------------------------------------------------------------
-- input checks
--------------------------------------------------------------------------------

local function need(input, field, kind, verb)
	if type(input) ~= "table" then
		error(verb .. ": the input must be a table", 3)
	end
	local value = input[field]
	if type(value) ~= kind then
		error(string.format("%s: '%s' must be a %s, got %s", verb, field, kind, type(value)), 3)
	end
	return value
end

local function optional(input, field, kind, verb)
	local value = input[field]
	if value ~= nil and type(value) ~= kind then
		error(string.format("%s: '%s' must be a %s or nil, got %s", verb, field, kind, type(value)), 3)
	end
	return value
end

local function needGrid(input, verb)
	local grid = need(input, "grid", "table", verb)
	local cellsX = need(input, "cellsX", "number", verb)
	local cellsZ = need(input, "cellsZ", "number", verb)
	need(input, "cellSize", "number", verb)
	if #grid ~= cellsX * cellsZ then
		error(string.format("%s: grid has %d values, cellsX * cellsZ is %d", verb, #grid, cellsX * cellsZ), 3)
	end
end

--------------------------------------------------------------------------------
-- plan
--------------------------------------------------------------------------------

local Plan = {}
Plan.__index = Plan

local function newPlan(descriptors, mapWidth, mapHeight)
	local self = setmetatable({}, Plan)
	self.descriptors = descriptors
	self.mapWidth, self.mapHeight = mapWidth, mapHeight
	self.transform = Transform.new(descriptors, mapWidth, mapHeight)
	self.description = Transform.describe(descriptors)
	self.signature = Transform.signature(descriptors)
	local ok, text = pcall(Recipe.serialize, descriptors)
	if ok then
		self.recipe = text
	else
		self.recipeError = tostring(text)
	end
	self.protected, self.spotCount, self.patches = {}, 0, {}
	return self
end

-- Builds the chain for a map: the search scores every candidate step against the image the earlier steps made.
-- Falls back to the legacy generator (no scoring) when there are no rules or the search fails; plan.search.error says why.
-- input = { seed, mapWidth, mapHeight, layers (0 = drawn), band, rules (host/rules.lua table or nil), rulesError,
--           goals = { metal, geo } (score goal multipliers), source = { heights, metal, protected, spotCount,
--           spotRadius, spotBlend, startRegions } (the layers before any transform, see docs/CONTRACT.md) }
function Api.plan(input)
	local seed = need(input, "seed", "number", "Api.plan")
	local mapWidth = need(input, "mapWidth", "number", "Api.plan")
	local mapHeight = need(input, "mapHeight", "number", "Api.plan")
	local layers = need(input, "layers", "number", "Api.plan")
	local band = need(input, "band", "number", "Api.plan")
	local source = need(input, "source", "table", "Api.plan")
	local rulesFile = optional(input, "rules", "table", "Api.plan")
	local goals = input.goals or {}

	local bandWidth = Generate.bandWidthFor(band, mapWidth, mapHeight)
	source.mapWidth, source.mapHeight, source.bandWidth = mapWidth, mapHeight, bandWidth

	-- the metal / geo goal multipliers move the goal of those scores (the search leans towards them)
	local rules
	if rulesFile and type(rulesFile.rules) == "table" then
		rules = Scoring.withGoalMults(rulesFile.rules, { metal = goals.metal, geo = goals.geo })
	end
	local policy = rulesFile and rulesFile.search or {}
	Generate.allowRepeat = policy.edgeRepeat == true

	local result, searchError
	if rules then
		local ok, found = pcall(function()
			return Search.run({
				seed = seed,
				mapWidth = mapWidth,
				mapHeight = mapHeight,
				bandWidth = bandWidth,
				source = source,
				rules = rules,
				policy = {
					veto = policy.veto,
					accept = policy.accept,
					maxRerolls = policy.maxRerolls,
					rerollsPerType = policy.rerollsPerType,
					maxBranches = policy.maxBranches,
					usageTargetStep = policy.usageTargetStep,
					usageTargetClosing = policy.usageTargetClosing,
					layers = layers,
				},
			})
		end)
		if ok then
			result = found
		else
			searchError = tostring(found)
		end
	else
		searchError = tostring(input.rulesError or "no scoring rules")
	end
	if not result then
		result = {
			descriptors = Generate.descriptors(seed, mapWidth, mapHeight, { layers = layers, band = band }),
			verdict = "legacy",
			meanScore = 0,
			evaluations = 0,
			trace = {},
		}
	end

	local self = newPlan(result.descriptors, mapWidth, mapHeight)
	self.seed = seed
	self.source = source
	self.rules = rules
	self.verboseScores = rulesFile and rulesFile.verbose or false
	self.search = {
		verdict = result.verdict,
		meanScore = tonumber(result.meanScore) or 0,
		evaluations = tonumber(result.evaluations) or 0,
		rerolls = tonumber(result.rerolls) or 0,
		maxRerolls = policy.maxRerolls,
		trace = result.trace or {},
		error = searchError,
	}
	return self
end

-- Rebuilds the plan a recipe text describes (what the unsynced side and the widgets do).
-- input = { recipe (text), mapWidth, mapHeight }. Returns the plan, or nil and the reason.
function Api.restore(input)
	local recipe = need(input, "recipe", "string", "Api.restore")
	local mapWidth = need(input, "mapWidth", "number", "Api.restore")
	local mapHeight = need(input, "mapHeight", "number", "Api.restore")
	if recipe == "" then
		return nil, "no recipe"
	end
	local descriptors, parseError = Recipe.parse(recipe)
	if not descriptors then
		return nil, "unreadable recipe: " .. tostring(parseError)
	end
	return newPlan(descriptors, mapWidth, mapHeight)
end

-- A few fixed points whose hard mapping is compared between synced and unsynced to catch divergence:
-- the mapped source points, rounded to 4-elmo steps, as one "x,z;x,z;..." text.
function Plan:probe()
	local pointStrings = {}
	for i, fraction in ipairs({
		{ 0.13, 0.29 },
		{ 0.41, 0.77 },
		{ 0.62, 0.18 },
		{ 0.87, 0.55 },
		{ 0.5, 0.5 },
		{ 0.23, 0.91 },
	}) do
		local srcX, srcZ = self.transform:map(fraction[1] * self.mapWidth, fraction[2] * self.mapHeight)
		pointStrings[i] = floor(srcX / 4 + 0.5) .. "," .. floor(srcZ / 4 + 0.5)
	end
	return table.concat(pointStrings, ";")
end

function Plan:matches(signature, probe)
	return signature == self.signature and probe == self:probe()
end

-- Remembers the protected points (metal spots first, then geo vents) and builds the patches: the copies of those points
-- that a seam would cut, which get redrawn whole. Returns the patch count.
function Plan:protect(points, spotCount)
	self.protected = points
	self.spotCount = spotCount or 0
	self.patches = Patches.build(self.transform, points)
	return #self.patches
end

function Plan:patchList()
	return self.patches
end

--------------------------------------------------------------------------------
-- layers
--------------------------------------------------------------------------------

-- The heightmap through the transform: redraws cut copies of protected points whole, relaxes the slopes the seams made,
-- rounds the creases (folds) the mirroring left, then scales the result around height 0.
-- input = { grid, cellsX, cellsZ, cellSize (heights at the corners of the squares), creaseWidth (elmos, 0 = off),
--           flatness (1 = unchanged) }
-- Returns { grid (the new heights), rockText (steep coarse nodes, drawn as rock by the texture side), lines }.
function Plan:heights(input)
	needGrid(input, "Plan:heights")
	local baseHeights, cellsX, cellsZ, squareSize = input.grid, input.cellsX, input.cellsZ, input.cellSize
	local creaseWidth = need(input, "creaseWidth", "number", "Plan:heights")
	local flatness = need(input, "flatness", "number", "Plan:heights")
	local transform, patches = self.transform, self.patches
	local lines = {}

	local outHeights = Resample.remap(transform, baseHeights, cellsX, cellsZ, squareSize, false, "bilinear")
	-- copies of protected points that a seam would cut are redrawn whole, lifted to meet their surroundings
	if #patches > 0 then
		Patches.applyToGrid(patches, outHeights, baseHeights, cellsX, cellsZ, squareSize, false, Resample.bilinear, true)
	end
	-- slopes the transform made (a cross-fade between two unrelated heights) are spread over a ramp
	local discs = Relax.discs(transform, self.protected)
	local relaxResult = Relax.run(transform, baseHeights, outHeights, cellsX, cellsZ, squareSize, discs)
	-- folds (a mirrored hillside is a V: heights continuous, slope flipped) are rounded, protected discs kept
	local creaseOk, creaseResult = pcall(Crease.run, transform, outHeights, cellsX, cellsZ, squareSize, discs, creaseWidth)
	if not creaseOk then
		lines[#lines + 1] = "creases: rounding failed (" .. tostring(creaseResult) .. "), skipped"
		creaseResult = { cells = 0 }
	end
	if #patches > 0 or (relaxResult.flagged or 0) > 0 or (creaseResult.cells or 0) > 0 then
		Resample.symmetrize(transform, outHeights, cellsX, cellsZ, squareSize, false)
	end
	if creaseWidth > 0 then
		lines[#lines + 1] = string.format("creases: %d fold nodes, %d cells rounded within %.0f elmos (max change %.1f elmos)",
			creaseResult.folds or 0, creaseResult.cells or 0, creaseWidth, creaseResult.maxChange or 0)
	end
	if relaxResult.skipped then
		lines[#lines + 1] = "seams: grid not suitable for slope relaxation, skipped"
	else
		lines[#lines + 1] = string.format("seams: %d coarse nodes steeper than the source allows (cap %.2f), %.2f%% of the map reshaped (max %.0f elmos), %d edges still too steep",
			relaxResult.flagged, relaxResult.cap, relaxResult.rewritten * 100, relaxResult.maxShift, relaxResult.residual)
	end
	-- heights scale around the water level (height 0), so the water stays where it is
	if flatness ~= 1 then
		for index = 1, #outHeights do
			outHeights[index] = outHeights[index] * flatness
		end
		lines[#lines + 1] = string.format("flatness: final heights x%.2f (around height 0)", flatness)
	end
	return { grid = outHeights, rockText = Relax.serializeRock(relaxResult.rock), lines = lines }
end

-- The metal map through the transform. Modes:
-- "spots": spot-sized clusters are stamped unchanged wherever the transform shows them;
-- "spots_normalize": the same, then every cell is scaled by one factor so the map's total becomes the goal total;
-- "normalize": resampled grid scaled to the goal total; "raw": resampled grid as is.
-- The goal total is the source total times `totalMult` (the metal goal option, default 1).
-- A metal cell is a byte (0..255) times `step` (the map's maxMetal); the result is what to hand to SetMetalAmount.
-- input = { mode, amounts, cellsX, cellsZ, cellSize, total (of the source), totalMult (optional), step, maxAmount (255 * step),
--           spots, field (Api.metal.findSpots of the source, spot modes only) }
-- Returns { values (one per cell, whole bytes written in the middle of the byte), lines }.
function Plan:metal(input)
	local mode = need(input, "mode", "string", "Plan:metal")
	local amounts = need(input, "amounts", "table", "Plan:metal")
	local cellsX = need(input, "cellsX", "number", "Plan:metal")
	local cellsZ = need(input, "cellsZ", "number", "Plan:metal")
	local cellSize = need(input, "cellSize", "number", "Plan:metal")
	if #amounts ~= cellsX * cellsZ then
		error(string.format("Plan:metal: amounts has %d values, cellsX * cellsZ is %d", #amounts, cellsX * cellsZ), 2)
	end
	local baseAmounts = amounts
	local sourceTotal = need(input, "total", "number", "Plan:metal")
	local totalMult = optional(input, "totalMult", "number", "Plan:metal") or 1
	local total = sourceTotal * totalMult
	local metalStep = input.step or 1
	local transform = self.transform
	local lines = {}
	local outAmounts, scale = nil, 1
	if mode == "spots" or mode == "spots_normalize" then
		local spotPoints = {}
		for i = 1, self.spotCount do
			spotPoints[i] = self.protected[i]
		end
		local found, placed
		outAmounts, found, placed = Spots.remapSpots(transform, baseAmounts, cellsX, cellsZ, cellSize, {
			spots = input.spots, field = input.field, images = Spots.imagesOf(transform, spotPoints),
		})
		lines[#lines + 1] = string.format("metal: %d spots in the map, %d shown after the transform (%d redrawn whole where a seam crosses them)", found, placed, #self.patches)
		if mode == "spots_normalize" then
			local before = 0
			for i = 1, cellsX * cellsZ do
				before = before + outAmounts[i]
			end
			local sum, capped
			outAmounts, scale, sum, capped = Spots.scaleToTotal(outAmounts, total, input.maxAmount, input.step)
			local targetText = totalMult == 1 and string.format("original %.1f", sourceTotal)
				or string.format("goal %.1f = original %.1f x %.2f", total, sourceTotal, totalMult)
			lines[#lines + 1] = string.format("metal normalized: total %.1f -> %.1f (%s), factor %.3f, %d cells at the cap (cell step %.4g, top %.4g)%s",
				before, sum, targetText, scale, capped, metalStep, input.maxAmount or 255, sum < total * 0.995 and " | WARNING: target not reachable without flattening the spots" or "")
			-- already applied by scaleToTotal
			scale = 1
		end
	else
		outAmounts = Resample.remap(transform, baseAmounts, cellsX, cellsZ, cellSize, true, "nearest")
		if mode == "normalize" then
			local newTotal = 0
			for i = 1, cellsX * cellsZ do
				newTotal = newTotal + outAmounts[i]
			end
			scale = newTotal > 0 and (total / newTotal) or 1
		end
	end
	local values = {}
	for index = 1, cellsX * cellsZ do
		-- whole bytes, written in the middle of the byte: SetMetalAmount truncates amount / maxMetal
		local bytes = floor(outAmounts[index] * scale / metalStep + 0.5)
		values[index] = (math.max(0, math.min(255, bytes)) + 0.5) * metalStep
	end
	return { values = values, lines = lines }
end

-- A layer of discrete values (type map, grass density) through the transform: every cell takes the value of the
-- dominant source branch, nothing is blended. input = { grid, cellsX, cellsZ, cellSize }. Returns the new grid.
function Plan:remapDiscrete(input)
	needGrid(input, "Plan:remapDiscrete")
	return Resample.remapHard(self.transform, input.grid, input.cellsX, input.cellsZ, input.cellSize, true)
end

-- Converts a direction vector on the map plane into an engine heading (-32768..32767 covers a full turn).
local function headingFromVector(dirX, dirZ)
	local heading = atan2(dirX, dirZ) * (32768 / pi)
	if heading >= 32768 then
		heading = heading - 65536
	elseif heading < -32768 then
		heading = heading + 65536
	end
	return floor(heading + 0.5)
end

-- Where a feature of the source map goes: one copy at every position that maps onto it (none = it disappears); the
-- heading is the source heading pulled back through the local Jacobian, so mirrored / rotated copies face the right way.
-- An original that already sits where the transform wants it (same orientation) is `keep`: it stays and is not in targets.
-- input = { x, z, heading (engine units) }. Returns { keep, targets = { { x, z, heading } } }.
function Plan:feature(input)
	local srcX = need(input, "x", "number", "Plan:feature")
	local srcZ = need(input, "z", "number", "Plan:feature")
	local heading = need(input, "heading", "number", "Plan:feature")
	local transform = self.transform
	local targets = transform:preimages(srcX, srcZ)

	local keep = false
	for i = 1, #targets do
		if abs(targets[i][1] - srcX) < 1 and abs(targets[i][2] - srcZ) < 1 then
			local jacXX, jacXZ, jacZX, jacZZ = transform:jacobian(srcX, srcZ)
			if abs(jacXX - 1) < 0.01 and abs(jacZZ - 1) < 0.01 and abs(jacXZ) < 0.01 and abs(jacZX) < 0.01 then
				keep = true
				table.remove(targets, i)
				break
			end
		end
	end

	local sourceRadians = heading * (pi / 32768)
	local dirX, dirZ = sin(sourceRadians), cos(sourceRadians)
	local out = {}
	for i = 1, #targets do
		local outX, outZ = targets[i][1], targets[i][2]
		-- Jacobian [jacXX jacXZ; jacZX jacZZ] of out -> source at this target
		local jacXX, jacXZ, jacZX, jacZZ = transform:jacobian(outX, outZ)
		local det = jacXX * jacZZ - jacXZ * jacZX
		local pulledDirX, pulledDirZ = dirX, dirZ
		if abs(det) > 1e-6 then
			pulledDirX = (jacZZ * dirX - jacXZ * dirZ) / det
			pulledDirZ = (-jacZX * dirX + jacXX * dirZ) / det
		end
		out[i] = { outX, outZ, headingFromVector(pulledDirX, pulledDirZ) }
	end
	return { keep = keep, targets = out }
end

-- Start regions (records from Api.startboxes.*Region) follow the transform in mirror pairs.
-- opts as startbox_geometry.lua's compute ({ cell, minCells, fallbackRadius }).
function Plan:startboxes(regions, opts)
	need({ regions = regions }, "regions", "table", "Plan:startboxes")
	return Startboxes.compute(self.transform, self.descriptors, self.mapWidth, self.mapHeight, regions, opts)
end

--------------------------------------------------------------------------------
-- scores (informational: nothing here changes the chain or any layer)
--------------------------------------------------------------------------------

-- Measures the final chain and, for every step, the chain without that step (the difference is the effect of that
-- step on every score). Needs the source of the plan (synced plans only); a failure comes back as a line, never raised.
-- Returns the log lines.
function Plan:report(verbose)
	local lines = {}
	if not (self.source and self.rules) then
		lines[1] = "scoring rules not loaded: no scores"
		return lines
	end
	local ok, chainReport = pcall(Scoring.runChain, self.source, self.descriptors, self.rules)
	if not ok then
		lines[1] = "scoring failed: " .. tostring(chainReport)
		return lines
	end
	local logged, logError = pcall(function()
		for _, line in ipairs(Scoring.formatChainReport(chainReport)) do
			lines[#lines + 1] = "score " .. line
		end
		if verbose or self.verboseScores then
			local function detail(label, report)
				for _, entry in ipairs(report.entries) do
					if entry.result and entry.result.measure then
						lines[#lines + 1] = "score detail " .. label .. " " .. entry.name .. ": "
							.. Scoring.measureText(entry.result.measure)
					end
				end
			end
			detail("final", chainReport.final.report)
			for _, step in ipairs(chainReport.steps) do
				detail("step " .. step.index .. " (chain without it)", step.without.report)
			end
		end
	end)
	if not logged then
		lines[#lines + 1] = "scoring failed: " .. tostring(logError)
	end
	return lines
end

--------------------------------------------------------------------------------
-- GL driver
--------------------------------------------------------------------------------

function Plan:program()
	return self.transform:program()
end

function Plan:taps(x, z)
	return self.transform:taps(x, z)
end

Api.gl = {
	vertex = Shader.vertex,
	fragment = Shader.fragment,
	patchProgram = Patches.program,
}

-- The rock mask the terrain pass publishes (Plan:heights rockText): parse -> { ncx, ncz, cs, weights } or nil.
Api.rock = { parse = Relax.parseRock }

-- Cell size of the coarse height grid the scorers read (Source.heights); the host samples the engine on it.
Api.coarseCellSize = Relax.TARGET_STEP

--------------------------------------------------------------------------------
-- protected points
--------------------------------------------------------------------------------

Api.protect = {}

-- Points whose copies must stay whole: metal spots first, then geo vents. Rounded the way they are published, so synced
-- and unsynced compute patches from identical numbers.
-- input = { spots (cell coordinates mx, mz), cellSize, spotRadius, spotBlend, geo = { { x, z } } (every vent the host
--           knows of, live or listed), geoRadius, geoBlend }
-- Returns { points (parsed { x, z, radius, blend }), text (what is published), spotCount }.
function Api.protect.collect(input)
	local spots = need(input, "spots", "table", "Api.protect.collect")
	local cellSize = need(input, "cellSize", "number", "Api.protect.collect")
	local spotRadius = need(input, "spotRadius", "number", "Api.protect.collect")
	local spotBlend = need(input, "spotBlend", "number", "Api.protect.collect")
	local geo = need(input, "geo", "table", "Api.protect.collect")
	local geoRadius = need(input, "geoRadius", "number", "Api.protect.collect")
	local geoBlend = need(input, "geoBlend", "number", "Api.protect.collect")
	local points = {}
	for i, spot in ipairs(spots) do
		points[i] = { (spot.mx + 0.5) * cellSize, (spot.mz + 0.5) * cellSize, spotRadius, spotBlend }
	end
	for _, vent in ipairs(geo) do
		points[#points + 1] = { vent[1], vent[2], geoRadius, geoBlend }
	end
	-- the same vent can come from a live feature and from the feature set (spots are never merged)
	local uniquePoints, seenKeys = {}, {}
	for i, point in ipairs(points) do
		local key = i <= #spots and i or (floor(point[1] / 2) .. ":" .. floor(point[2] / 2))
		if not seenKeys[key] then
			seenKeys[key] = true
			uniquePoints[#uniquePoints + 1] = point
		end
	end
	local text = Patches.serialize(uniquePoints)
	return { points = Patches.parse(text), text = text, spotCount = #spots }
end

function Api.protect.parse(text)
	return Patches.parse(text)
end

--------------------------------------------------------------------------------
-- source metal
--------------------------------------------------------------------------------

Api.metal = {}

function Api.metal.findSpots(amounts, cellsX, cellsZ)
	return Spots.findSpots(amounts, cellsX, cellsZ)
end

-- A map that lists its spots in mapconfig/map_metal_layout.lua gets its metal from a gadget that runs after the
-- randomizer; the same layout is stamped here so those spots are transformed too (and the other gadget then finds a
-- metal map and leaves it alone). Stamps a 5x5 block of cells without its four corners per spot, in whole bytes.
-- input = { amounts (changed in place), cellsX, cellsZ, cellSize, step, spots = layout.spots }. Returns the new total.
function Api.metal.stampLayout(input)
	local amounts = need(input, "amounts", "table", "Api.metal.stampLayout")
	local cellsX = need(input, "cellsX", "number", "Api.metal.stampLayout")
	local cellsZ = need(input, "cellsZ", "number", "Api.metal.stampLayout")
	local cellSize = need(input, "cellSize", "number", "Api.metal.stampLayout")
	local metalStep = need(input, "step", "number", "Api.metal.stampLayout")
	local layoutSpots = need(input, "spots", "table", "Api.metal.stampLayout")
	local factor = 0.43 * 9 / 21
	for _, spot in ipairs(layoutSpots) do
		if spot.x and spot.z and spot.metal then
			local spotCellX, spotCellZ = floor(spot.x / cellSize), floor(spot.z / cellSize)
			if spotCellX >= 0 and spotCellZ >= 0 then
				for offsetX = -2, 2 do
					for offsetZ = -2, 2 do
						local neighborX, neighborZ = spotCellX + offsetX, spotCellZ + offsetZ
						if not (abs(offsetX) == 2 and abs(offsetZ) == 2)
							and neighborX > 0 and neighborX < cellsX
							and neighborZ > 0 and neighborZ < cellsZ then
							-- what SetMetalAmount would store: whole bytes, at most the top byte
							amounts[neighborZ * cellsX + neighborX + 1] =
								math.min(255, floor(spot.metal * factor * 255 / metalStep)) * metalStep
						end
					end
				end
			end
		end
	end
	local total = 0
	for i = 1, cellsX * cellsZ do
		total = total + amounts[i]
	end
	return total
end

--------------------------------------------------------------------------------
-- start boxes
--------------------------------------------------------------------------------

Api.startboxes = {
	ringsRegion = Startboxes.ringsRegion,
	rectRegion = Startboxes.rectRegion,
	discRegion = Startboxes.discRegion,
	insideRings = Startboxes.insideRings,
	applyToConfig = Startboxes.applyToConfig,
	serialize = Startboxes.serialize,
	deserialize = Startboxes.deserialize,
}

return Api

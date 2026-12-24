-- Synced: reads the map's layers from the engine, hands them to the kernel (plan verbs) and writes the result back.
-- Heightmap, metal, type map, grass. The kernel decides what the new values are; this file only moves them.

return function(host)
	local common = host.common
	local echo = common.echo
	local floor, abs = math.floor, math.abs

	local Layers = {}

	----------------------------------------------------------------------------
	-- heightmap
	----------------------------------------------------------------------------

	-- The heights of the whole map at the corners of the squares, as one flat row-major array.
	-- Returns: grid, cellsX, cellsZ, squareSize
	function Layers.readHeights()
		local squareSize = Game.squareSize
		local cellsX, cellsZ = floor(Game.mapSizeX / squareSize) + 1, floor(Game.mapSizeZ / squareSize) + 1
		local grid = {}
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				grid[rowStart + cellX + 1] = Spring.GetGroundHeight(cellX * squareSize, cellZ * squareSize)
			end
		end
		return grid, cellsX, cellsZ, squareSize
	end

	-- A coarse copy of the source heights on a corner-aligned grid for the scorers (nil unless the map sizes are
	-- multiples of the step). Returns { grid, cellsX, cellsZ, cellSize } or nil.
	function Layers.readCoarseHeights(cellSize)
		local mapWidth, mapHeight = Game.mapSizeX, Game.mapSizeZ
		if mapWidth % cellSize ~= 0 or mapHeight % cellSize ~= 0 then
			return nil
		end
		local cellsX, cellsZ = mapWidth / cellSize + 1, mapHeight / cellSize + 1
		local grid = {}
		for cellZ = 0, cellsZ - 1 do
			for cellX = 0, cellsX - 1 do
				grid[cellZ * cellsX + cellX + 1] = Spring.GetGroundHeight(cellX * cellSize, cellZ * cellSize)
			end
		end
		return { grid = grid, cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize }
	end

	-- Transforms the heightmap (the kernel redraws protected copies, relaxes seams, rounds creases, scales), writes the
	-- result into the engine and logs how much of it was really applied.
	-- Params: plan, creaseWidth = elmos around a fold that are rounded (0 = off),
	--         flatness = multiplier of the final heights around height 0 (1 = unchanged).
	function Layers.transformHeights(plan, creaseWidth, flatness)
		local baseHeights, cellsX, cellsZ, squareSize = Layers.readHeights()
		local result = plan:heights({
			grid = baseHeights, cellsX = cellsX, cellsZ = cellsZ, cellSize = squareSize,
			creaseWidth = creaseWidth, flatness = flatness,
		})
		common.echoLines(result.lines)
		local outHeights = result.grid
		Spring.SetGameRulesParam(common.PARAM.ROCK, result.rockText, { public = true })
		Spring.SetHeightMapFunc(function()
			for cellZ = 0, cellsZ - 1 do
				local rowStart = cellZ * cellsX
				for cellX = 0, cellsX - 1 do
					Spring.SetHeightMap(cellX * squareSize, cellZ * squareSize, outHeights[rowStart + cellX + 1])
				end
			end
		end)

		-- read back what the engine now holds, so the log says whether the terrain really changed
		local changed, applied, samples = 0, 0, 0
		for cellZ = 0, cellsZ - 1, 7 do
			for cellX = 0, cellsX - 1, 7 do
				local index = cellZ * cellsX + cellX + 1
				samples = samples + 1
				if abs(outHeights[index] - baseHeights[index]) > 0.5 then
					changed = changed + 1
				end
				if abs(Spring.GetGroundHeight(cellX * squareSize, cellZ * squareSize) - outHeights[index]) < 0.5 then
					applied = applied + 1
				end
			end
		end
		echo(string.format("heightmap: %d of %d samples differ from the original, engine holds the new value at %d of %d", changed, samples, applied, samples))
	end

	----------------------------------------------------------------------------
	-- metal
	----------------------------------------------------------------------------

	-- The engine keeps a metal cell as one byte (0..255) times the map's maxMetal: Spring.GetMetalAmount returns
	-- byte * maxMetal and Spring.SetMetalAmount stores clamp(int(amount / maxMetal), 0, 255), TRUNCATING. Lua cannot read
	-- maxMetal, so it is measured (like BAR's cmd_metal_brush does): overfill one cell, which clamps to the top byte, read
	-- it back, and put the cell back. 1e5, not more: a huge amount overflows the engine's int conversion on a map with
	-- a tiny maxMetal and stores 0.
	-- Returns: step (metal per byte = maxMetal), maxAmount (255 * step, the most a cell can hold); 1, 255 when it could
	-- not be measured (then cells are treated as the integers 0..255, the old behaviour).
	local function probeMetalStep(cellsX, cellsZ)
		if cellsX < 1 or cellsZ < 1 then
			return 1, 255
		end
		local old = Spring.GetMetalAmount(0, 0)
		Spring.SetMetalAmount(0, 0, 1e5)
		local top = Spring.GetMetalAmount(0, 0)
		local step = (top and top > 0) and (top / 255) or nil
		-- put the old value back in the middle of its byte, so the truncation cannot drop it one byte
		Spring.SetMetalAmount(0, 0, step and (old + 0.5 * step) or old)
		if not step then
			return 1, 255
		end
		return step, top
	end

	-- The metal map as the game would start with it. Maps that list their spots in mapconfig/map_metal_layout.lua get
	-- them from a gadget that runs after this one; they are laid out here the same way so they are transformed too.
	-- Returns: { cellsX, cellsZ, cellSize, amounts (flat row-major array, 1-based, in the engine's metal units: every
	--   cell is a multiple of step), total, step (metal per byte), maxAmount (255 * step) }
	function Layers.readMetal()
		local cellsX, cellsZ = Spring.GetMetalMapSize()
		local cellSize = Game.metalMapSquareSize or 16
		local metalStep, maxAmount = probeMetalStep(cellsX, cellsZ)
		local amounts, total = {}, 0
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				local amount = Spring.GetMetalAmount(cellX, cellZ)
				amounts[rowStart + cellX + 1] = amount
				total = total + amount
			end
		end
		local layoutFile = "mapconfig/map_metal_layout.lua"
		if total == 0 and Spring.GetGameFrame() == 0 and VFS.FileExists(layoutFile) then
			local ok, layout = pcall(VFS.Include, layoutFile)
			if ok and type(layout) == "table" and layout.spots then
				total = host.api.metal.stampLayout({
					amounts = amounts, cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize,
					step = metalStep, spots = layout.spots,
				})
			end
		end
		return {
			cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize, amounts = amounts, total = total,
			step = metalStep, maxAmount = maxAmount,
		}
	end

	-- Transforms the metal map and writes it. Params: plan, mode = metal mode, metalGrid = Layers.readMetal's result
	-- plus its spots and field (spot modes), totalMult = the metal goal option (the normalising modes scale the map's
	-- metal to the original total times it).
	function Layers.transformMetal(plan, mode, metalGrid, totalMult)
		local result = plan:metal({
			mode = mode, amounts = metalGrid.amounts, cellsX = metalGrid.cellsX, cellsZ = metalGrid.cellsZ,
			cellSize = metalGrid.cellSize, total = metalGrid.total, totalMult = totalMult, step = metalGrid.step,
			maxAmount = metalGrid.maxAmount, spots = metalGrid.spots, field = metalGrid.field,
		})
		common.echoLines(result.lines)
		local cellsX, cellsZ = metalGrid.cellsX, metalGrid.cellsZ
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				Spring.SetMetalAmount(cellX, cellZ, result.values[rowStart + cellX + 1])
			end
		end
		return result.values
	end

	-- How much of the written metal lies under water (ground below height 0), for a map whose heights were inverted.
	-- Params: metalGrid = Layers.readMetal's result, values = what transformMetal returned.
	-- Returns: cells under water, cells that hold metal.
	function Layers.metalUnderWater(metalGrid, values)
		local cellsX, cellsZ, cellSize = metalGrid.cellsX, metalGrid.cellsZ, metalGrid.cellSize
		local under, total = 0, 0
		for cellZ = 0, cellsZ - 1 do
			for cellX = 0, cellsX - 1 do
				-- a cell holds metal from byte 1 on (written values sit in the middle of their byte)
				if values[cellZ * cellsX + cellX + 1] >= metalGrid.step then
					total = total + 1
					if Spring.GetGroundHeight((cellX + 0.5) * cellSize, (cellZ + 0.5) * cellSize) < 0 then
						under = under + 1
					end
				end
			end
		end
		return under, total
	end

	----------------------------------------------------------------------------
	-- protected points
	----------------------------------------------------------------------------

	-- Every geothermal vent that exists now or is listed in the map's feature set (created later by a feature placer).
	-- Returns: list of { x, z }.
	local function collectGeoVents()
		local vents = {}
		local featureIds = Spring.GetAllFeatures()
		for i = 1, #featureIds do
			local featureDefId = Spring.GetFeatureDefID(featureIds[i])
			local featureDef = featureDefId and FeatureDefs[featureDefId]
			if featureDef and featureDef.geoThermal then
				local x, _, z = Spring.GetFeaturePosition(featureIds[i])
				if x then
					vents[#vents + 1] = { x, z }
				end
			end
		end
		local setPath = "mapconfig/featureplacer/set.lua"
		if VFS.FileExists(setPath) then
			local ok, featureSet = pcall(VFS.Include, setPath)
			if ok and type(featureSet) == "table" then
				for _, placement in pairs(featureSet.objectlist or {}) do
					local featureDef = placement.name and FeatureDefNames and FeatureDefNames[placement.name]
					local x, z = tonumber(placement.x), tonumber(placement.z)
					if featureDef and featureDef.geoThermal and x and z then
						vents[#vents + 1] = { x, z }
					end
				end
			end
		end
		return vents
	end

	-- Points whose copies must stay whole: metal spots (spots mode) and geo vents.
	-- Params: spots = spots found in the metal grid (cell coordinates mx, mz), cellSize = metal cell size in elmos.
	-- Returns: the kernel's { points, text, spotCount }.
	function Layers.collectProtected(spots, cellSize)
		return host.api.protect.collect({
			spots = spots, cellSize = cellSize,
			spotRadius = common.spotRadiusFor(cellSize), spotBlend = common.SPOT_BLEND,
			geo = collectGeoVents(), geoRadius = common.GEO_RADIUS, geoBlend = common.GEO_BLEND,
		})
	end

	----------------------------------------------------------------------------
	-- type map and grass
	----------------------------------------------------------------------------

	-- Type map: one byte per 16x16 elmo cell, discrete, so it follows the dominant branch of the transform.
	-- Returns: number of cells changed, number of cells.
	function Layers.transformTypemap(plan)
		local cellSize = 2 * Game.squareSize
		local cellsX, cellsZ = floor(Game.mapSizeX / cellSize), floor(Game.mapSizeZ / cellSize)
		local baseTypes = {}
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				local _, _, typeIndex = Spring.GetGroundInfo((cellX + 0.5) * cellSize, (cellZ + 0.5) * cellSize)
				baseTypes[rowStart + cellX + 1] = typeIndex
			end
		end
		local outTypes = plan:remapDiscrete({ grid = baseTypes, cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize })
		local changed = 0
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				local index = rowStart + cellX + 1
				if outTypes[index] ~= baseTypes[index] then
					Spring.SetMapSquareTerrainType((cellX + 0.5) * cellSize, (cellZ + 0.5) * cellSize, outTypes[index])
					changed = changed + 1
				end
			end
		end
		return changed, cellsX * cellsZ
	end

	-- Grass: one value per 32x32 elmo cell (4x4 height squares), purely visual but filled by the map's grass bitmap.
	-- GetGrass reports 255 everywhere when the map has no grass map, in which case there is nothing to move.
	-- Returns: number of cells changed, number of cells.
	function Layers.transformGrass(plan)
		if not (Spring.GetGrass and Spring.AddGrass and Spring.RemoveGrass) then
			return 0, 0
		end
		local cellSize = 4 * Game.squareSize
		local cellsX, cellsZ = floor(Game.mapSizeX / cellSize), floor(Game.mapSizeZ / cellSize)
		local baseGrass, first, uniform = {}, nil, true
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				local grass = Spring.GetGrass((cellX + 0.5) * cellSize, (cellZ + 0.5) * cellSize)
				baseGrass[rowStart + cellX + 1] = grass
				first = first or grass
				uniform = uniform and grass == first
			end
		end
		if uniform then
			return 0, cellsX * cellsZ
		end
		local outGrass = plan:remapDiscrete({ grid = baseGrass, cellsX = cellsX, cellsZ = cellsZ, cellSize = cellSize })
		local changed = 0
		for cellZ = 0, cellsZ - 1 do
			local rowStart = cellZ * cellsX
			for cellX = 0, cellsX - 1 do
				local index = rowStart + cellX + 1
				if outGrass[index] ~= baseGrass[index] then
					local centerX, centerZ = (cellX + 0.5) * cellSize, (cellZ + 0.5) * cellSize
					if outGrass[index] > 0 then
						Spring.AddGrass(centerX, centerZ, outGrass[index])
					else
						Spring.RemoveGrass(centerX, centerZ)
					end
					changed = changed + 1
				end
			end
		end
		return changed, cellsX * cellsZ
	end

	return Layers
end

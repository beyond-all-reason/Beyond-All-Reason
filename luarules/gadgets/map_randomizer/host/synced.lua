-- Synced side. Load sequence (everything happens once, in gadget:Initialize, before the first game frame):
--   1. seed           from the mr_seed option, or random when it is 0
--   2. chain          Api.plan builds the chain one transform at a time; every candidate is scored against the image the
--                     earlier steps produced (protected points whole, spots and metal kept, gentle seams, source usage)
--                     with the rules in host/rules.lua. The chain is published as a recipe text (game rules params) so
--                     the unsynced side and the widgets rebuild the very same transform.
--   3. layers         heightmap, metal, type map and grass are remapped through the transform
--   4. features       existing features are moved/copied/removed; features created later by other gadgets are caught
--                     in FeatureCreated, and anything that slipped through is swept up at game start / first frame
--   5. start boxes    start boxes and start positions follow the transform in mirror pairs

return function(host, gadget)
	local api, common = host.api, host.common
	local echo, PARAM = common.echo, common.PARAM

	local layers = host.load("layers")
	local Features = host.load("features")
	local startBoxes = host.load("startboxes")

	local features -- the Features tracker; nil until Initialize has built the plan

	-- Loads the human-owned rules (host/rules.lua): the scorer list, the search numbers and the verbose switch.
	-- Returns: the rules table, or nil and the reason when it is missing or malformed.
	local function loadRules()
		local loaded, rulesFile = pcall(VFS.Include, host.root .. "rules.lua")
		if not loaded then
			return nil, "rules not loaded: " .. tostring(rulesFile)
		end
		if type(rulesFile) ~= "table" or type(rulesFile.rules) ~= "table" then
			return nil, "rules file has no rules list"
		end
		return rulesFile
	end

	-- Publishes exactly what was used, so unsynced never re-derives anything from options.
	-- Strings, not numbers: numeric rules params are 32-bit floats and would round large seeds.
	local function publish(plan, options)
		Spring.SetGameRulesParam(
			PARAM.CFG,
			string.format("%d;%d;%.9g;%d;%d", plan.seed, options.layers, options.band, plan.mapWidth, plan.mapHeight),
			{ public = true }
		)
		if plan.recipe then
			Spring.SetGameRulesParam(PARAM.RECIPE, plan.recipe, { public = true })
		end
		Spring.SetGameRulesParam(PARAM.SIG, plan.signature, { public = true })
		Spring.SetGameRulesParam(PARAM.PROBE, plan:probe(), { public = true })
		Spring.SetGameRulesParam(PARAM.DESC, plan.description, { public = true })
	end

	-- Logs the plan: the chain, how the search went and the recipe.
	local function logPlan(plan)
		local search = plan.search
		if search.error then
			echo("chain search failed: " .. search.error .. ", using the legacy generator")
		end
		echo("seed " .. plan.seed .. ": " .. plan.description .. " [" .. plan.signature .. "]")
		echo(string.format(
			"chain search: verdict %s, mean %.1f, evaluations %d, rerolls %d/%s",
			tostring(search.verdict), search.meanScore, search.evaluations, search.rerolls, tostring(search.maxRerolls or "?")
		))
		for _, line in ipairs(search.trace) do
			echo("search " .. line)
		end
		echo("recipe " .. (plan.recipe or ("unavailable: " .. tostring(plan.recipeError))))
	end

	-- Runs the whole load sequence described at the top of this file.
	-- Removes the gadget (leaving the map untouched) when disabled, when the game already started or when the
	-- terrain cannot be deformed.
	function gadget:Initialize()
		local options = host.readOptions()
		if Spring.GetGameFrame() > 0 or not options.enabled then
			gadgetHandler:RemoveGadget(self)
			return
		end

		-- On a map with terrain deformation disabled (mapinfo notDeformable, or the map-damage lobby option) the engine
		-- silently ignores every heightmap write. Transforming everything else would then leave the terrain and the
		-- textures / metal / features out of step, so the map is left completely untouched.
		if Spring.SetHeightMapFunc(function() end) == nil then
			echo("this map's terrain cannot be modified (notDeformable / map damage disabled): map left untouched")
			gadgetHandler:RemoveGadget(self)
			return
		end

		-- A: seed
		local seed = options.seed
		if seed == 0 then
			-- the engine's Lua numbers are float32: seeds above 2^24 would be rounded, so stay below
			seed = math.random(1, 16000000)
		end

		-- protected points (metal spots, geo vents): the search scores chains by them, and the unsynced side
		-- derives its texture patches from them
		local metalGrid = layers.readMetal()
		local spotsMode = options.metalMode == "spots" or options.metalMode == "spots_normalize"
		if spotsMode then
			metalGrid.spots, metalGrid.field = api.metal.findSpots(metalGrid.amounts, metalGrid.cellsX, metalGrid.cellsZ)
		else
			metalGrid.spots = {}
		end
		local protected = layers.collectProtected(metalGrid.spots, metalGrid.cellSize)

		-- B: chain search, with the rules in host/rules.lua. Protected points, metal and seams are judged by the
		-- scorers, not by a re-roll loop here.
		local rulesFile, rulesError = loadRules()
		if options.metalMult ~= 1 or options.geoMult ~= 1 or options.flatness ~= 1 then
			echo(string.format("options: metal goal x%.2f, geo goal x%.2f, flatness x%.2f", options.metalMult, options.geoMult, options.flatness))
		end

		-- the map's start boxes (original map): the search scores how many metal spots they keep, and they are
		-- transformed after the layers
		local originalBoxes = startBoxes.read()

		-- the source image every scorer and the search work from (source heights and metal, before any transform)
		local plan = api.plan({
			seed = seed,
			mapWidth = Game.mapSizeX,
			mapHeight = Game.mapSizeZ,
			layers = options.layers,
			band = options.band,
			rules = rulesFile,
			rulesError = rulesError,
			goals = { metal = options.metalMult, geo = options.geoMult },
			source = {
				startRegions = originalBoxes.regions,
				heights = layers.readCoarseHeights(api.coarseCellSize),
				metal = spotsMode and {
					grid = metalGrid.amounts, cellsX = metalGrid.cellsX, cellsZ = metalGrid.cellsZ,
					cellSize = metalGrid.cellSize, spots = metalGrid.spots, field = metalGrid.field, total = metalGrid.total,
				} or nil,
				protected = protected.points,
				spotCount = protected.spotCount,
				spotRadius = common.spotRadiusFor(metalGrid.cellSize),
				spotBlend = common.SPOT_BLEND,
			},
		})
		local patchCount = plan:protect(protected.points, protected.spotCount)
		Spring.SetGameRulesParam(PARAM.PROTECT, protected.text, { public = true })
		Spring.SetGameRulesParam(PARAM.PATCHES, tostring(patchCount), { public = true })

		-- C: publish
		publish(plan, options)
		logPlan(plan)
		echo(string.format("protected spots / vents: %d", #protected.points))

		-- Scores of every step and of the accepted chain (informational, see host/rules.lua); the layers still hold
		-- the source data here
		if options.scores then
			common.echoLines(plan:report())
		end

		-- D: layers
		local creaseWidth = rulesFile and rulesFile.terrain and tonumber(rulesFile.terrain.creaseWidth)
		if creaseWidth == nil then
			creaseWidth = common.DEFAULT_CREASE_WIDTH
		end
		creaseWidth = math.max(0, creaseWidth)
		-- the textures pass (unsynced) fades the detail normals within the same distance of a fold
		Spring.SetGameRulesParam(PARAM.CREASE, string.format("%.9g", creaseWidth), { public = true })
		Spring.SetGameRulesParam(PARAM.FLATNESS, string.format("%.9g", options.flatness), { public = true })
		layers.transformHeights(plan, creaseWidth, options.flatness)
		local metalValues = layers.transformMetal(plan, options.metalMode, metalGrid, options.metalMult)
		-- an inverted relief turns land into sea: say how much of the metal ended up under water
		if options.flatness < 0 then
			local under, total = layers.metalUnderWater(metalGrid, metalValues)
			echo(string.format("height multiplier %.2f turns the relief upside down: %d of %d metal cells (%.0f%%) are under water",
				options.flatness, under, total, total > 0 and 100 * under / total or 0))
		end
		local typemapChanged, typemapTotal = layers.transformTypemap(plan)
		echo(string.format("typemap: %d of %d cells changed", typemapChanged, typemapTotal))
		local grassChanged, grassTotal = layers.transformGrass(plan)
		-- the grass widget reads grass either from this engine grass map or from the map's own grass image; the
		-- widget in luaui/Widgets/map_randomizer_grass.lua transforms the image case, so it must know this one was done
		Spring.SetGameRulesParam(PARAM.GRASS, grassChanged > 0 and 1 or 0, { public = true })
		echo(string.format("grass: %d of %d engine grass cells changed (a grass image, if the map has one, is handled by the widget)", grassChanged, grassTotal))
		-- the smooth mesh is derived from the heightmap but normally lags by ~25 s; rebuild it now
		if Spring.RebuildSmoothMesh then
			Spring.RebuildSmoothMesh()
		end
		-- no height changes after this point
		Spring.SetGameRulesParam(PARAM.HEIGHTS, 1, { public = true })

		-- E: features, then start boxes
		features = Features.new(plan)
		features.stats.existing = features:transformExisting()
		echo("heightmap and metal transformed")
		echo("start boxes: " .. startBoxes.transform(plan, originalBoxes))
		features:report("after load")
	end

	-- Features made by other gadgets after this one loaded (e.g. the map's LuaGaia feature placer).
	function gadget:FeatureCreated(featureId)
		if features then
			features:created(featureId)
		end
	end

	function gadget:GamePreload()
		if features then
			features:report("before game start")
		end
	end

	function gadget:GameStart()
		if features then
			features:endSetup("game start")
		end
	end

	function gadget:GameFrame()
		if features then
			features:endSetup("first frame")
		end
	end
end

-- Unsynced side. It never rolls anything itself, it only follows what synced published:
--   1. seed + chain   synced publishes "seed;layers;band;W;H" (PARAM.CFG) and the chain as a recipe text (PARAM.RECIPE)
--                     once its chain is accepted; tryBuild polls for them, then restores the very same plan from the recipe
--   2. cross-check    the transform signature and the probe points must match synced's; otherwise textures are left
--                     untouched and the difference is logged
--   3. layers         only the textures are unsynced: the protected-point patches are re-derived from the published
--                     points, and a shader remaps the ground textures a few squares per frame (DrawGenesis)
--   4. features       originals that synced retired are hidden from drawing until the first simulation frame
--   5. start boxes    applied by the LuaUI widget from PARAM.BOXES, not here

return function(host, gadget)
	local api, common = host.api, host.common
	local echo, PARAM = common.echo, common.PARAM
	local Textures = host.load("gl/textures")

	local plan
	local lastConfigText -- the config string tryBuild last acted on, so it only rebuilds when it changes
	local textureRemap -- the texture shader driver (Textures.new); nil while textures are not remapped

	-- Synced may not have published yet when this Initialize runs, so poll until the config shows up.
	-- Rebuilds the plan from the published recipe, verifies it against synced and starts the texture remap.
	local function tryBuild()
		local configText = Spring.GetGameRulesParam(PARAM.CFG)
		if not configText or configText == lastConfigText then
			return
		end
		lastConfigText = configText
		local seed, layers, band, mapWidth, mapHeight =
			configText:match("^(%-?%d+);(%-?%d+);([^;]+);(%d+);(%d+)")
		if not seed then
			echo("unsynced: unreadable config '" .. tostring(configText) .. "', textures untouched")
			return
		end
		seed, layers, band, mapWidth, mapHeight =
			tonumber(seed), tonumber(layers), tonumber(band), tonumber(mapWidth), tonumber(mapHeight)
		local options = host.readOptions()
		local recipeText = Spring.GetGameRulesParam(PARAM.RECIPE)
		local restored, recipeError
		if type(recipeText) ~= "string" or recipeText == "" then
			recipeError = "no recipe published"
		else
			restored, recipeError = api.restore({ recipe = recipeText, mapWidth = mapWidth, mapHeight = mapHeight })
		end
		if not restored then
			echo("WARNING unsynced cannot rebuild the transform (" .. tostring(recipeError) .. "), textures left untouched!")
			return
		end
		plan = restored

		local mySignature, syncedSignature = plan.signature, Spring.GetGameRulesParam(PARAM.SIG)
		local myProbe, syncedProbe = plan:probe(), Spring.GetGameRulesParam(PARAM.PROBE)
		local sameSize = (mapWidth == Game.mapSizeX and mapHeight == Game.mapSizeZ)
		if plan:matches(syncedSignature, syncedProbe) and sameSize then
			echo("unsynced transform rebuilt, matches synced (seed " .. seed .. ", " .. mySignature .. ")")
		else
			echo("WARNING unsynced transform differs from synced, textures left untouched!")
			Spring.Echo(
				"  synced  : " .. tostring(Spring.GetGameRulesParam(PARAM.DESC)) .. " [" .. tostring(syncedSignature)
					.. "] probe " .. tostring(syncedProbe)
			)
			Spring.Echo("  unsynced: " .. plan.description .. " [" .. mySignature .. "] probe " .. myProbe)
			Spring.Echo("  cfg " .. configText .. ", game map size " .. Game.mapSizeX .. "x" .. Game.mapSizeZ)
			return
		end
		-- textures are rebuilt by a shader, a few squares per frame (see DrawGenesis)
		if options.textures then
			-- the same protected-point patches synced used for the terrain: copies cut by a seam are redrawn whole
			local patchCount = plan:protect(api.protect.parse(Spring.GetGameRulesParam(PARAM.PROTECT)))
			local syncedPatchCount = tostring(Spring.GetGameRulesParam(PARAM.PATCHES))
			if tostring(patchCount) ~= syncedPatchCount then
				echo("WARNING unsynced derived " .. patchCount .. " patches, synced " .. syncedPatchCount)
			else
				echo("textures: " .. patchCount .. " spot / geo copies redrawn whole")
			end
			textureRemap = Textures.new(
				plan, mapWidth, mapHeight, plan:patchList(), options.normals,
				tonumber(Spring.GetGameRulesParam(PARAM.CREASE)) or 0,
				tonumber(Spring.GetGameRulesParam(PARAM.FLATNESS)) or 1
			)
			-- slopes the terrain pass made (published by synced, which knows the source heights) are drawn as rock
			local rock = api.rock.parse(Spring.GetGameRulesParam(PARAM.ROCK))
			if rock then
				textureRemap:setRockMask(rock.ncx, rock.ncz, rock.cs, rock.weights)
			end
		end
	end

	----------------------------------------------------------------------------
	-- Retired features
	----------------------------------------------------------------------------

	-- Retired originals stay in the world until the first simulation frame, so hide them from drawing.
	local hiddenFeatureIds = {}

	-- Stops drawing a feature (once). Params: featureId.
	local function hide(featureId)
		if not hiddenFeatureIds[featureId] then
			hiddenFeatureIds[featureId] = true
			Spring.SetFeatureNoDraw(featureId, true)
		end
	end

	-- Synced announces each retired feature through SendToUnsynced("maprand_retire", featureId).
	function gadget:RecvFromSynced(message, featureId)
		if message == common.MSG_RETIRE and featureId then
			hide(featureId)
		end
	end

	-- Fallback in case a message arrived before this gadget could act on it: rules params are persistent.
	local function sweepRetired()
		local featureIds = Spring.GetAllFeatures()
		for i = 1, #featureIds do
			if not hiddenFeatureIds[featureIds[i]] and Spring.GetFeatureRulesParam(featureIds[i], PARAM.RETIRED) then
				hide(featureIds[i])
			end
		end
	end

	----------------------------------------------------------------------------
	-- Gadget callins
	----------------------------------------------------------------------------

	function gadget:Initialize()
		tryBuild()
	end

	-- Draw callins are the only place GL render-to-texture is allowed.
	function gadget:DrawGenesis()
		if textureRemap then
			textureRemap:step()
		end
	end

	function gadget:Shutdown()
		if textureRemap then
			textureRemap:restore()
		end
	end

	-- Retries tryBuild until synced has published, and keeps hiding retired features during the first frames.
	function gadget:Update()
		if not plan then
			tryBuild()
		end
		if Spring.GetGameFrame() <= 1 then
			sweepRetired()
		end
	end
end

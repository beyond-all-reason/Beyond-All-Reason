local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Tree feller",
		desc = "Destroys features that have 0 m and >0 energy",
		author = "Beherith",
		date = "march 201", --ye olde code
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	local math_sqrt = math.sqrt
	local math_random = math.random
	local math_max = math.max
	local math_min = math.min
	local math_floor = math.floor
	local math_abs = math.abs
	local math_huge = math.huge
	local function isFinite(v)
		return v and v == v and v > -math_huge and v < math_huge
	end

	local spSendToUnsynced = SendToUnsynced

	local TREEFELLER_DEBUG = false
	local function dbg(...)
		if TREEFELLER_DEBUG then
			Spring.Echo("[treefeller]", ...)
		end
	end

	local spSpawnExplosion = Spring.SpawnExplosion
	local spSetFeatureResources = Spring.SetFeatureResources
	local spGetGroundHeight = Spring.GetGroundHeight

	local treefireExplosion = {
		tiny = {
			weaponDef = WeaponDefNames.treefire_tiny.id,
			-- owner = -1,
			hitUnit = 1,
			hitFeature = 1,
			craterAreaOfEffect = 38,
			damageAreaOfEffect = 38,
			edgeEffectiveness = 0.5,
			explosionSpeed = 1,
			impactOnly = false,
			ignoreOwner = false,
			damageGround = true,
		},
		small = {
			weaponDef = WeaponDefNames.treefire_small.id,
			-- owner = -1,
			hitUnit = 1,
			hitFeature = 1,
			craterAreaOfEffect = 44,
			damageAreaOfEffect = 44,
			edgeEffectiveness = 0.5,
			explosionSpeed = 1,
			impactOnly = false,
			ignoreOwner = false,
			damageGround = true,
		},
		medium = {
			weaponDef = WeaponDefNames.treefire_medium.id,
			-- owner = -1,
			hitUnit = 1,
			hitFeature = 1,
			craterAreaOfEffect = 50,
			damageAreaOfEffect = 50,
			edgeEffectiveness = 0.5,
			explosionSpeed = 1,
			impactOnly = false,
			ignoreOwner = false,
			damageGround = true,
		},
		large = {
			weaponDef = WeaponDefNames.treefire_large.id,
			-- owner = -1,
			hitUnit = 1,
			hitFeature = 1,
			craterAreaOfEffect = 58,
			damageAreaOfEffect = 58,
			edgeEffectiveness = 0.5,
			explosionSpeed = 1,
			impactOnly = false,
			ignoreOwner = false,
			damageGround = true,
		},
	}
	local treeWeapons = {}
	treeWeapons[WeaponDefNames.treefire_tiny.id] = true
	treeWeapons[WeaponDefNames.treefire_small.id] = true
	treeWeapons[WeaponDefNames.treefire_medium.id] = true
	treeWeapons[WeaponDefNames.treefire_large.id] = true

	local noFireWeapons = {}
	for id, wDefs in pairs(WeaponDefs) do
		if wDefs.customParams and wDefs.customParams.nofire then
			noFireWeapons[id] = true
		end
	end

	local GetFeaturePosition = Spring.GetFeaturePosition
	local GetFeatureHealth = Spring.GetFeatureHealth
	local GetFeatureDefID = Spring.GetFeatureDefID
	local GetFeatureDirection = Spring.GetFeatureDirection
	local GetFeatureResources = Spring.GetFeatureResources
	local GetAllFeatures = Spring.GetAllFeatures
	local SetFeatureDirection = Spring.SetFeatureDirection
	local SetFeatureBlocking = Spring.SetFeatureBlocking
	local SetFeaturePosition = Spring.SetFeaturePosition
	local SetFeatureHealth = Spring.SetFeatureHealth
	local SetFeatureMaxHealth = Spring.SetFeatureMaxHealth
	local CreateFeature = Spring.CreateFeature
	local DestroyFeature = Spring.DestroyFeature
	local GetGameFrame = Spring.GetGameFrame

	local treesHaveLights = BAR.Utilities.Gametype.GetCurrentHolidays().xmas
	local treesdying = {}
	local postStartNormalized = false
	local falltime = 55.0 -- in frames
	-- Visual topple duration (frames). Kept independent of `strength` so that
	-- fire-killed trees (which take tiny damage and thus have a huge strength /
	-- falltime) still visibly fall over in a consistent ~1.3s instead of creeping
	-- over many seconds.
	local fallVisualFrames = 40.0
	-- Hard cap on the FALLING→FALLEN transition. Fire-killed trees have dmg=2 and
	-- can get strength=150+, making thisfeaturefalltime=8250 frames (275s). Without
	-- this cap the tree never reaches FALLEN state so destroyFrame is never checked.
	local maxFallFrames = 120
	-- Hard cap on total lifetime from death frame to removal. Prevents any tree
	-- (fire or non-fire) from persisting on the ground for an unreasonably long time.
	local maxLifetimeFrames = 500
	-- How long (frames) a burning tree takes to char from intact to (near) full
	-- charcoal black. Drives the per-feature health fraction that the CUS GL4 tree
	-- shader reads to darken the bark and add ember glow.
	local charFrames = 180.0
	local treeFireFadeFrames = 100
	local treeFireExtinguishFrames = 130
	local postFireGroundFrames = 100
	local treeSinkStartFrames = treeFireExtinguishFrames + postFireGroundFrames
	local treeFireLifeMultBase = 2.0
	local treeFireLifeRandFrac = 0.4
	local treeFireLargeLifeBonusMax = 0.4
	local minSinkFramesBeforeDestroy = 90
	local sinkSpeedMultBurning = 2 / 3
	local sinkSpeedMultExtinguished = 2.5

	local function getTreeFireDuration(baseFrames, featureinfo)
		local mult = featureinfo.treeFireLifeMult
		if not mult then
			local jitter = (math_random() * 2 - 1) * treeFireLifeRandFrac
			mult = treeFireLifeMultBase * (1 + jitter)
			if featureinfo.size == "large" then
				mult = mult * (1 + math_random() * treeFireLargeLifeBonusMax)
			end
			if mult < 0.55 then
				mult = 0.55
			end
			featureinfo.treeFireLifeMult = mult
		end
		return math_max(1, math_floor(baseFrames * mult + 0.5))
	end

	local treeMass = {}
	local treeScaleY = {}
	local treeRadius = {}
	-- FeatureDefs that can never be trees, regardless of their resource values.
	-- The runtime tree test is "no metal, some energy" (vegetation), but several
	-- maps ship energy-only crystal defs (e.g. Thermal Shock overrides
	-- pilha_crystal_* with metal = 0), and those must neither topple nor burn.
	-- Feature categories are map-author customParams; these are the
	-- non-vegetation ones seen in the wild.
	local nonTreeCategories = { crystals = true, rocks = true, corpses = true, heaps = true }
	local isTreeDef = {}
	for featureDefID, featureDef in pairs(FeatureDefs) do
		local category = featureDef.customParams and featureDef.customParams.category
		if category then
			category = string.lower(tostring(category))
		end
		isTreeDef[featureDefID] = not featureDef.geoThermal
			and not (category and nonTreeCategories[category])
			and not featureDef.name:find("pilha_crystal", nil, true)

		--if featureDef.name:find('treetype') == nil then
		treeMass[featureDefID] = math_max(1, featureDef.mass)
		if featureDef.collisionVolume then
			treeScaleY[featureDefID] = featureDef.collisionVolume.scaleY
			local sx = featureDef.collisionVolume.scaleX or 0
			local sz = featureDef.collisionVolume.scaleZ or 0
			treeRadius[featureDefID] = math_max(6, math_max(sx, sz) * 0.5)
		end
		--end
	end

	local unitMass = {}
	for unitDefID, unitDef in pairs(UnitDefs) do
		unitMass[unitDefID] = unitDef.mass
	end

	-- Derive a fire profile (height, canopy radius, canopy height fraction) from
	-- the tree's actual model mesh so the flames sit where there's the most
	-- 'fuel'. Recoil exposes per-piece bounding boxes via GetFeaturePieceInfo;
	-- most BAR trees are a single piece, in which case this is just the model
	-- bounding box, but it still gives a far better height/canopy estimate than
	-- the collision volume alone. Falls back to the collision volume / feature
	-- height when no mesh data is available.
	local GetFeaturePieceList = Spring.GetFeaturePieceList
	local GetFeaturePieceInfo = Spring.GetFeaturePieceInfo
	local GetFeatureHeight = Spring.GetFeatureHeight
	local TREE_FIRE_MIN_HEIGHT = 4
	local TREE_FIRE_DEFAULT_HEIGHT = 20
	local TREE_FIRE_MAX_HEIGHT = 220
	local TREE_FIRE_MAX_RADIUS = 80
	local TREE_FIRE_RELATIVE_MAX_MULT = 3.5
	local function getTreeFireProfile(featureID, featureDefID)
		local height = GetFeatureHeight(featureID) or 0
		local radius = treeRadius[featureDefID]
		local canopyFrac = 0.6
		local baseHeight = height
		if not isFinite(baseHeight) or baseHeight <= 0 then
			baseHeight = treeScaleY[featureDefID] or TREE_FIRE_DEFAULT_HEIGHT
		end
		local baseRadius = radius
		if not isFinite(baseRadius) or baseRadius < 2 then
			baseRadius = math_max(6, baseHeight * 0.2)
		end
		local pieces = GetFeaturePieceList(featureID)
		if pieces and #pieces > 0 then
			local minY, maxY = math_huge, -math_huge
			local widestR, widestY = 0, nil
			for i = 1, #pieces do
				local info = GetFeaturePieceInfo(featureID, i)
				if info and info.min and info.max then
					local ox = info.offset and info.offset[1] or 0
					local oy = info.offset and info.offset[2] or 0
					local oz = info.offset and info.offset[3] or 0
					local lo = info.min[2] + oy
					local hi = info.max[2] + oy
					if lo < minY then
						minY = lo
					end
					if hi > maxY then
						maxY = hi
					end
					local rx = math_max(math_abs(info.min[1] + ox), math_abs(info.max[1] + ox))
					local rz = math_max(math_abs(info.min[3] + oz), math_abs(info.max[3] + oz))
					local r = math_max(rx, rz)
					if r > widestR then
						widestR = r
						widestY = (lo + hi) * 0.5
					end
				end
			end
			if maxY > minY then
				local meshHeight = maxY - minY
				if isFinite(meshHeight) and meshHeight > TREE_FIRE_MIN_HEIGHT then
					height = meshHeight
				end
				if isFinite(widestR) and widestR > 1 then
					radius = widestR
				end
				if widestY then
					local denom = height
					if not isFinite(denom) or denom <= TREE_FIRE_MIN_HEIGHT then
						denom = baseHeight
					end
					local cf = (widestY - minY) / denom
					if isFinite(cf) then
						canopyFrac = math_min(0.85, math_max(0.3, cf))
					end
				end
			end
		end
		if not isFinite(height) or height <= 0 then
			height = baseHeight
		end
		if not isFinite(radius) or radius < 2 then
			radius = baseRadius
		end
		local maxHeight =
			math_min(TREE_FIRE_MAX_HEIGHT, math_max(baseHeight * TREE_FIRE_RELATIVE_MAX_MULT, baseHeight + 24))
		local maxRadius =
			math_min(TREE_FIRE_MAX_RADIUS, math_max(baseRadius * TREE_FIRE_RELATIVE_MAX_MULT, baseRadius + 10))
		height = math_max(TREE_FIRE_MIN_HEIGHT, math_min(height, maxHeight))
		radius = math_max(2, math_min(radius, maxRadius))
		if not isFinite(canopyFrac) then
			canopyFrac = 0.6
		end
		canopyFrac = math_min(0.85, math_max(0.3, canopyFrac))
		return height, radius, canopyFrac
	end

	-- The single tree test used throughout this gadget: a def that is not
	-- explicitly non-vegetation (see isTreeDef) and that carries no metal but
	-- some energy. Map-placed vegetation has no reliable tag, so the resource
	-- heuristic stays the positive signal.
	local function IsLikelyTreeFeature(featureID, featureDefID)
		if not isTreeDef[featureDefID] then
			return false
		end
		local _, maxMetal, _, maxEnergy = GetFeatureResources(featureID)
		return maxMetal == 0 and maxEnergy > 0
	end

	local function NormalizeZeroHealthTrees()
		local allFeatures = GetAllFeatures()
		local fixedCount = 0
		for i = 1, #allFeatures do
			local featureID = allFeatures[i]
			local featureDefID = GetFeatureDefID(featureID)
			if featureDefID and IsLikelyTreeFeature(featureID, featureDefID) then
				local health, maxHealth = GetFeatureHealth(featureID)
				if health and maxHealth and maxHealth > 0 and health <= 0 then
					-- Some maps place trees with health=0. Tree shader reads healthFraction
					-- directly for charring, so those trees render fully burnt at game start.
					-- Normalize only pathological zero-health trees back to max health.
					-- This does NOT replace the feature, it only updates health values.
					SetFeatureMaxHealth(featureID, maxHealth)
					SetFeatureHealth(featureID, maxHealth, false)
					fixedCount = fixedCount + 1
				end
			end
		end
		return fixedCount
	end

	-- Map-placed tree features are treated as STATIC geometry by the GL4
	-- renderer: their draw matrix is baked once and never refreshed, so
	-- the per-frame Spring.SetFeatureDirection spin that topples the trunk
	-- stays invisible. Replace the original with a freshly Lua-created
	-- feature, which renders dynamically and visibly falls. (This is the
	-- same reason the crush path in FeaturePreDamaged must recreate.)
	local function replaceStaticTree(featureID, featureDefID, fx, fy, fz)
		local dx, dy, dz, rx, ry, rz = GetFeatureDirection(featureID)
		-- a destroyed feature is still found until the frame ends: without energy no spawn blast fells it again
		spSetFeatureResources(featureID, 0, 0, nil, nil, 0, 0)
		DestroyFeature(featureID)
		featureID = CreateFeature(featureDefID, fx, fy, fz)
		SetFeatureDirection(featureID, dx, dy, dz, rx, ry, rz)
		SetFeatureBlocking(featureID, false, false, false, false, false, false, false)
		return featureID
	end

	---Fells every tree within 125 elmos of a position, as used by the commander spawn blast.
	---@param spawnx number
	---@param spawny number
	---@param spawnz number
	---@return integer? aborted Returns `0` and stops early if a geothermal feature is in range.
	local function ComSpawnDefoliate(spawnx, spawny, spawnz)
		local blasted_trees = Spring.GetFeaturesInCylinder(spawnx, spawnz, 125)

		for i, tree in pairs(blasted_trees) do
			local featureDefID = Spring.GetFeatureDefID(tree)

			local fx, fy, fz = GetFeaturePosition(tree)
			local dx, dy, dz = GetFeatureDirection(tree)
			-- Only topple vegetation; crystals/rocks/wrecks near a spawn stay put.
			if fx ~= nil and not treesdying[tree] and IsLikelyTreeFeature(tree, featureDefID) then
				local dissapearSpeed = 1.7
				local size = "medium"
				if treeScaleY[featureDefID] then
					if treeScaleY[featureDefID] < 40 then
						size = "tiny"
					elseif treeScaleY[featureDefID] < 50 then
						size = "small"
					elseif treeScaleY[featureDefID] > 65 then
						size = "large"
					end
					dissapearSpeed = 0.15 + Spring.GetFeatureHeight(tree) / math_random(3700, 4700)
				end

				local destroyFrame = math_min(
					GetGameFrame() + falltime + 150 + (dissapearSpeed * 4000),
					GetGameFrame() + maxLifetimeFrames
				)

				local dmg = treeMass[featureDefID] * 2
				tree = replaceStaticTree(tree, featureDefID, fx, fy, fz)
				spSetFeatureResources(tree, 0, 0)
				Spring.SetFeatureNoSelect(tree, true)
				Spring.PlaySoundFile("treefall", 2, fx, fy, fz, "sfx")
				treesdying[tree] = {
					frame = GetGameFrame(),
					posx = fx,
					posy = fy,
					posz = fz,
					fDefID = featureDefID,
					dirx = dx,
					diry = dy,
					dirz = dz,
					px = spawnx,
					py = spawny,
					pz = spawnz,
					strength = math_max(1, treeMass[featureDefID] / dmg),
					fire = false,
					size = size,
					treeburnCEG = "treeburn-" .. size,
					dissapearSpeed = dissapearSpeed,
					destroyFrame = destroyFrame,
				}
				if treesHaveLights then
					spSendToUnsynced("tree_felled", tree)
				end
				--Spring.Debug.TableEcho(treesdying[tree])
			end
		end
	end

	GG.ComSpawnDefoliate = ComSpawnDefoliate

	local lastLavaLevel = -99999
	local lavaCheckInterval = 30

	local function checkLavaTreesDestroy()
		if not BAR.Lava.isLavaMap then
			return
		end
		-- the lavaLevel rules param stays at -99999 until map_lava's first GameFrame
		local lavaLevel = BAR.Lava.level
		local allFeatures = Spring.GetAllFeatures()
		for i = 1, #allFeatures do
			local featureID = allFeatures[i]
			local featureDefID = Spring.GetFeatureDefID(featureID)
			if IsLikelyTreeFeature(featureID, featureDefID) then
				local fx, fy, _ = GetFeaturePosition(featureID)
				if fx and fy <= lavaLevel then
					DestroyFeature(featureID)
				end
			end
		end
		lastLavaLevel = lavaLevel
	end

	local function checkLavaTreesFire(gf)
		local lavaLevel = Spring.GetGameRulesParam("lavaLevel")
		if not lavaLevel or lavaLevel <= -99999 or lavaLevel <= lastLavaLevel then
			return
		end
		local allFeatures = Spring.GetAllFeatures()
		for i = 1, #allFeatures do
			local featureID = allFeatures[i]
			if not treesdying[featureID] then
				local featureDefID = Spring.GetFeatureDefID(featureID)
				if IsLikelyTreeFeature(featureID, featureDefID) then
					local fx, fy, fz = GetFeaturePosition(featureID)
					if fx and fy <= lavaLevel then
						local dx, dy, dz = GetFeatureDirection(featureID)
						local dissapearSpeed = 1.7
						local size = "medium"
						if treeScaleY[featureDefID] then
							if treeScaleY[featureDefID] < 40 then
								size = "tiny"
							elseif treeScaleY[featureDefID] < 50 then
								size = "small"
							elseif treeScaleY[featureDefID] > 65 then
								size = "large"
							end
							dissapearSpeed = 0.15 + Spring.GetFeatureHeight(featureID) / math_random(3700, 4700)
						end
						local destroyFrame = gf + falltime + 150 + (dissapearSpeed * 4000)
						SetFeatureBlocking(featureID, false, false, false, false, false, false, false)
						spSetFeatureResources(featureID, 0, 0)
						Spring.SetFeatureNoSelect(featureID, true)
						treesdying[featureID] = {
							frame = gf,
							posx = fx,
							posy = fy,
							posz = fz,
							fDefID = featureDefID,
							dirx = dx,
							diry = dy,
							dirz = dz,
							px = fx + math_random(-10, 10),
							py = fy,
							pz = fz + math_random(-10, 10),
							strength = 1,
							fire = true,
							size = size,
							treeburnCEG = "treeburn-" .. size,
							dissapearSpeed = dissapearSpeed,
							destroyFrame = destroyFrame,
						}
						if treesHaveLights then
							spSendToUnsynced("tree_felled", featureID)
						end
					end
				end
			end
		end
		lastLavaLevel = lavaLevel
	end

	function gadget:Initialize()
		NormalizeZeroHealthTrees()
		if TREEFELLER_DEBUG then
			dbg("startup normalization completed")
		end
	end

	function gadget:GameStart()
		-- not in Initialize: LuaGaia loads after LuaRules, so trees placed by map gadgets do not exist there yet
		checkLavaTreesDestroy()
		local fixedCount = NormalizeZeroHealthTrees()
		postStartNormalized = true
	end

	function gadget:FeatureCreated(featureID, allyTeam, sourceID)
		local featureDefID = GetFeatureDefID(featureID)
		if not featureDefID or not IsLikelyTreeFeature(featureID, featureDefID) then
			return
		end
		local health, maxHealth = GetFeatureHealth(featureID)
		if health and maxHealth and maxHealth > 0 and health <= 0 then
			SetFeatureMaxHealth(featureID, maxHealth)
			SetFeatureHealth(featureID, maxHealth, false)
		end
	end

	function gadget:FeaturePreDamaged(
		featureID,
		featureDefID,
		featureTeam,
		Damage,
		weaponDefID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if not isTreeDef[featureDefID] then
			return Damage, 0
		end
		local dmg = Damage
		local fx, fy, fz = GetFeaturePosition(featureID)

		-- dying trees dont take more damage, and will be removed later
		if treesdying[featureID] then
			if weaponDefID >= 0 and not noFireWeapons[weaponDefID] then
				-- UNITEXPLOSION; a burnt-out (extinguished) tree cannot reignite
				if fy and fy >= 0 and not treesdying[featureID].extinguished then
					treesdying[featureID].fire = true
				end
			end
			return 0, 0
		end

		local ppx, ppy, ppz
		if fx ~= nil then
			local health, _, _ = GetFeatureHealth(featureID)
			if dmg >= health then
				local fire
				local _, maxMetal, _, maxEnergy, _ = GetFeatureResources(featureID)
				local dissapearSpeed = 1.7
				local size = "medium"
				if treeScaleY[featureDefID] then
					if treeScaleY[featureDefID] < 40 then
						size = "tiny"
					elseif treeScaleY[featureDefID] < 50 then
						size = "small"
					elseif treeScaleY[featureDefID] > 65 then
						size = "large"
					end
					dissapearSpeed = 0.15 + Spring.GetFeatureHeight(featureID) / math_random(3700, 4700)
				end
				local destroyFrame = math_min(
					GetGameFrame() + falltime + 150 + (dissapearSpeed * 4000),
					GetGameFrame() + maxLifetimeFrames
				)

				-- DYING TREE
				if health ~= nil and maxMetal == 0 and maxEnergy > 0 and (health <= dmg or weaponDefID == -7) then
					-- weaponDefID == -7 is the weapon that crushes features
					--if crushed, attackerID returns unit, but projectileID is nil, if projectile destroys feature, then attackerID is nil, but projectileID contains the projectile.
					--Echo('tree dying...',featureID)
					local dx, dy, dz, rx, ry, rz = GetFeatureDirection(featureID)
					SetFeatureBlocking(featureID, false, false, false, false, false, false, false) --doesn't block anything
					if weaponDefID == -7 then
						--weapon is crush
						--crushed features cannot be saved by returning 0 damage. Must create new one!
						DestroyFeature(featureID)
						treesdying[featureID] = {
							frame = GetGameFrame(),
							posx = fx,
							posy = fy,
							posz = fz,
							fDefID = featureDefID,
							dirx = dx,
							diry = dy,
							dirz = dz,
							px = ppx,
							py = ppy,
							pz = ppz,
							strength = treeMass[featureDefID] / dmg,
							fire = fire,
							size = size,
							treeburnCEG = "treeburn-" .. size,
							dissapearSpeed = dissapearSpeed,
							destroyFrame = destroyFrame,
						} -- this prevents this tobedestroyed feature to be replaced multiple times
						featureID = CreateFeature(featureDefID, fx, fy, fz)
						SetFeatureDirection(featureID, dx, dy, dz, rx, ry, rz)
						SetFeatureBlocking(featureID, false, false, false, false, false, false, false)
						--Echo('tree created... ',featureID)
					else
						Damage = 0 -- so it doesn't take multiple frames for tree to get killed.
						featureID = replaceStaticTree(featureID, featureDefID, fx, fy, fz)
					end
					-- TREE CAUGHT FIRE FROM OTHER TREE
					if treeWeapons[weaponDefID] then
						ppx, ppy, ppz = GetFeaturePosition(featureID)
						ppx, ppy, ppz =
							ppx + math_random(-10, 10), ppy + math_random(-10, 10), ppz + math_random(-10, 10) -- we don't have an attacker pos/projpos
						dmg = 2
						if fy >= 0 then
							fire = true
						end

					-- PROJECTILE EXPLOSION
					elseif projectileID > 0 and weaponDefID and not noFireWeapons[weaponDefID] then
						ppx, ppy, ppz = Spring.GetProjectilePosition(projectileID)
						local vpx, vpy, vpz = Spring.GetProjectileVelocity(projectileID)
						ppx = ppx - 2 * vpx
						ppy = ppy - 2 * vpy
						ppz = ppz - 2 * vpz
						dmg = math_min(treeMass[featureDefID] * 2, dmg)
						if fy >= 0 then
							fire = true
						end

					-- CRUSH
					elseif attackerID and weaponDefID < 0 then
						ppx, ppy, ppz = Spring.GetUnitPosition(attackerID)
						local vpx, vpy, vpz = Spring.GetUnitVelocity(attackerID)
						ppx = ppx - 2 * vpx
						ppy = ppy - 2 * vpy
						ppz = ppz - 2 * vpz
						dmg = math_min(treeMass[featureDefID] * 2, unitMass[attackerDefID])
						fire = false

					-- UNITEXPLOSION
					elseif attackerID and weaponDefID and not noFireWeapons[weaponDefID] then
						ppx, ppy, ppz = Spring.GetUnitPosition(attackerID)
						dmg = math_min(treeMass[featureDefID] * 2, dmg)
						if fy >= 0 then
							fire = true
						end
					end
					spSetFeatureResources(featureID, 0, 0)
					Spring.SetFeatureNoSelect(featureID, true)
					Spring.PlaySoundFile("treefall", 2, fx, fy, fz, "sfx")
					treesdying[featureID] = {
						frame = GetGameFrame(),
						posx = fx,
						posy = fy,
						posz = fz,
						fDefID = featureDefID,
						dirx = dx,
						diry = dy,
						dirz = dz,
						px = ppx,
						py = ppy,
						pz = ppz,
						strength = math_max(1, treeMass[featureDefID] / dmg),
						fire = fire,
						size = size,
						treeburnCEG = "treeburn-" .. size,
						dissapearSpeed = dissapearSpeed,
						destroyFrame = destroyFrame,
					}
					if treesHaveLights then
						spSendToUnsynced("tree_felled", featureID)
					end
					if TREEFELLER_DEBUG then
						local pdx, pdz = (ppx or fx) - fx, (ppz or fz) - fz
						dbg(
							"ADD fID=" .. tostring(featureID),
							"fire=" .. tostring(fire),
							"strength=" .. string.format("%.2f", math_max(1, treeMass[featureDefID] / dmg)),
							"dir=(" .. string.format("%.2f,%.2f,%.2f", dx or -99, dy or -99, dz or -99) .. ")",
							"px/pz=" .. tostring(ppx) .. "/" .. tostring(ppz),
							"fallDir=(" .. string.format("%.1f,%.1f", pdx, pdz) .. ")",
							"weaponDefID=" .. tostring(weaponDefID)
						)
					end
					--Spring.Echo('Hornet poi treesdying')
					--Spring.Debug.TableEcho(treesdying[featureID])
				end
			end
		end
		return Damage, 0
	end

	function gadget:GameFrame(gf)
		if not postStartNormalized and gf >= 1 then
			NormalizeZeroHealthTrees()
			postStartNormalized = true
		end

		-- Periodically check for lava rise and ignite newly submerged trees
		-- (not in frame 0: trees destroyed in GameStart still exist until it ends)
		if gf > 0 and gf % lavaCheckInterval == 0 then
			checkLavaTreesFire(gf)
		end

		local removeFeatures
		local removeCount = 0
		for featureID, featureinfo in pairs(treesdying) do
			local isResting = featureinfo.sinkStartFrame and gf < featureinfo.sinkStartFrame and not featureinfo.fire
			local fx, fy, fz
			if isResting then
				-- terrain changes stand the tree back upright, see the re-apply below
				SetFeatureDirection(featureID, featureinfo.falldirx, 6.1, featureinfo.falldirz)
			else
				fx, fy, fz = GetFeaturePosition(featureID)
			end
			if not fx and not isResting then
				if featureinfo.fireSent then
					spSendToUnsynced("treefire_stop", featureID)
					featureinfo.fireSent = false
				end
				if not removeFeatures then
					removeFeatures = {}
				end
				removeCount = removeCount + 1
				removeFeatures[removeCount] = featureID
				DestroyFeature(featureID)
			elseif fx then
				-- Resolve a SINGLE, stable fall direction once and cache it. Recomputing
				-- this every frame (and having separate fallbacks in the fire-send vs the
				-- trunk tilt) is what let the trunk and the line of fire point different
				-- ways, and what made some trees "fight" over where to fall. The trunk
				-- leans TOWARD the blast/attacker source (px,pz).
				if not featureinfo.falldirx then
					local ddx = (featureinfo.px or fx) - fx
					local ddz = (featureinfo.pz or fz) - fz
					local d2 = ddx * ddx + ddz * ddz
					if d2 > 0.0001 then
						local inv = 1 / math_sqrt(d2)
						featureinfo.falldirx = ddx * inv
						featureinfo.falldirz = ddz * inv
					else
						-- No meaningful blast direction (e.g. fire that spread between
						-- trees): fall along the tree's own heading, else a fixed default.
						local hx, hz = featureinfo.dirx or 0, featureinfo.dirz or 0
						local h2 = hx * hx + hz * hz
						if h2 > 0.0001 then
							local inv = 1 / math_sqrt(h2)
							featureinfo.falldirx = hx * inv
							featureinfo.falldirz = hz * inv
						else
							featureinfo.falldirx = 1
							featureinfo.falldirz = 0
						end
					end
					dbg(
						"FALLDIR fID=" .. tostring(featureID),
						"dir=(" .. string.format("%.2f,%.2f", featureinfo.falldirx, featureinfo.falldirz) .. ")",
						"fromBlast=" .. tostring(d2 > 0.0001)
					)
				end
				local thisfeaturefalltime = math_min(falltime * featureinfo.strength, maxFallFrames)
				-- Keep per-tree timing cached so post-extinguish phases (like sinking)
				-- still follow each tree's own randomized fire lifetime.
				if featureinfo.fire and not featureinfo.fireTimingResolved then
					featureinfo.fireFadeFrames = getTreeFireDuration(treeFireFadeFrames, featureinfo)
					featureinfo.fireExtinguishFrames = getTreeFireDuration(treeFireExtinguishFrames, featureinfo)
					featureinfo.fireSinkStartFrames = featureinfo.fireExtinguishFrames + postFireGroundFrames
					featureinfo.fireTimingResolved = true
				end
				local fireFadeFrames = featureinfo.fireFadeFrames or treeFireFadeFrames
				local fireExtinguishFrames = featureinfo.fireExtinguishFrames or treeFireExtinguishFrames
				local fireSinkStartFrames = featureinfo.fireSinkStartFrames or treeSinkStartFrames
				-- Hand the burning visual to the GL4 fire gadget: a flame column that
				-- climbs the tree and topples into a line of fire as it falls.
				if featureinfo.fire and not featureinfo.fireSent then
					local height, radius, canopyFrac = getTreeFireProfile(featureID, featureinfo.fDefID)
					local burnFrames = thisfeaturefalltime + fireExtinguishFrames
					-- IMPORTANT: SetFeatureDirection sets the model FRONT, but the engine
					-- derives the trunk (up vector) as leaning along the NEGATIVE of the
					-- front's horizontal component. So the trunk actually topples toward
					-- -falldir. The line of fire must lie down that same way.
					local fdx = -featureinfo.falldirx
					local fdz = -featureinfo.falldirz
					-- A tree can ignite AFTER it started (or finished) falling — e.g. a
					-- commander explosion hitting an already-toppled tree. Send only the
					-- REMAINING visual fall time so the flame column starts at the tree's
					-- actual tilt instead of replaying a full upright-to-prone topple.
					local visualFallRemaining = math_max(2, fallVisualFrames - (gf - featureinfo.frame))
					spSendToUnsynced(
						"treefire_start",
						featureID,
						fx,
						fy,
						fz,
						height,
						radius,
						canopyFrac,
						fdx,
						fdz,
						visualFallRemaining,
						burnFrames
					)
					featureinfo.fireSent = true
					dbg(
						"FIRE_SEND fID=" .. tostring(featureID),
						"h=" .. string.format("%.0f", height or -1),
						"r=" .. string.format("%.0f", radius or -1),
						"canopy=" .. string.format("%.2f", canopyFrac or -1),
						"fireDir=(" .. string.format("%.1f,%.1f", fdx, fdz) .. ")"
					)
				end
				-- While a tree burns, drive its health fraction down so the CUS GL4 tree
				-- shader chars the bark to charcoal (with ember glow). The shader reads
				-- health/maxHealth per-feature; non-burning felled trees keep full health
				-- and are unaffected. alwaysUpdateMat (set by the fire gadget) refreshes
				-- the shader's per-feature uniform each frame. Health is kept >0 and
				-- checkDestruction is false so this never destroys the feature itself.
				if featureinfo.fire and not featureinfo.charred then
					if not featureinfo.maxhealth then
						local _, mh = GetFeatureHealth(featureID)
						featureinfo.maxhealth = (mh and mh > 0) and mh or 1
					end
					local charT = (gf - featureinfo.frame) / charFrames
					if charT < 0 then
						charT = 0
					elseif charT > 1 then
						charT = 1
					end
					SetFeatureHealth(featureID, featureinfo.maxhealth * (1 - 0.97 * charT), false)
					featureinfo.charred = charT == 1
				end
				local fireFrequency = 5
				if featureinfo.fire then
					fireFrequency = math_floor(2 + ((gf - featureinfo.frame) / 70))
				end

				-- FALLING
				if featureinfo.frame + thisfeaturefalltime > gf then
					--Spring.Echo('hornet poi: falling')
					-- Smooth eased topple over a FIXED duration (independent of strength),
					-- so every tree visibly falls promptly. 0 = upright, accelerates like a
					-- real toppling tree and reaches strongly horizontal.
					local vt = (gf - featureinfo.frame) / fallVisualFrames
					if vt < 0 then
						vt = 0
					elseif vt > 1 then
						vt = 1
					end
					local fallY = 0.1 + (vt * vt) * 6.0
					if fy ~= nil then
						if featureinfo.fire then
							if gf % fireFrequency == math_floor(fireFrequency / 3) and math_random(1, 5) == 1 then
								local firex, firey, firez =
									fx + math_random(-3, 3), fy + math_random(-3, 3), fz + math_random(-3, 3)
								local pos = math_random(5, 9)
								firex = firex - (featureinfo.falldirx * pos)
								firez = firez - (featureinfo.falldirz * pos)
								spSpawnExplosion(firex, firey, firez, 0, 0, 0, treefireExplosion[featureinfo.size])
							end
						end
						-- Use the cached, stable fall direction so the trunk lean always
						-- matches the line of fire (no per-frame recompute / fight).
						-- NOTE: SetFeatureDirection only writes the SYNCED transform; the
						-- unsynced/draw matrix of a static feature is not refreshed, so the
						-- rotation is invisible. The unsynced fire gadget enables
						-- Spring.SetFeatureAlwaysUpdateMatrix on this feature (via the
						-- treefire_start message) which forces the draw matrix to track our
						-- per-frame spin. (Do NOT nudge SetFeaturePosition here: its
						-- ForcedMove re-derives orientation from the ground normal.)
						SetFeatureDirection(featureID, featureinfo.falldirx, fallY, featureinfo.falldirz)
						if TREEFELLER_DEBUG and (gf % 5 == 0) then
							local rdx, rdy, rdz, _, _, _, udx, udy, udz = GetFeatureDirection(featureID)
							dbg(
								"FALL fID=" .. tostring(featureID),
								"vt=" .. string.format("%.2f", vt),
								"fallY=" .. string.format("%.2f", fallY),
								"front=(" .. string.format("%.2f,%.2f,%.2f", rdx or -99, rdy or -99, rdz or -99) .. ")",
								"up=(" .. string.format("%.2f,%.2f,%.2f", udx or -99, udy or -99, udz or -99) .. ")"
							)
						end
					end

				-- FALLEN
				elseif featureinfo.frame + thisfeaturefalltime <= gf then
					--Spring.Echo('hornet poi: fallen')
					if fy ~= nil then
						if featureinfo.fire then
							if gf % fireFrequency == math_floor(fireFrequency / 3) and math_random(1, 6) == 1 then
								local firex, firey, firez =
									fx + math_random(-3, 3), fy + math_random(-3, 3), fz + math_random(-3, 3)
								local pos = math_random(5, 9)
								firex = firex - ((featureinfo.falldirx or featureinfo.dirx) * pos)
								firez = firez - ((featureinfo.falldirz or featureinfo.dirz) * pos)
								spSpawnExplosion(firex, firey, firez, 0, 0, 0, treefireExplosion[featureinfo.size])
							end
						end

						local fallenFrame = featureinfo.frame + thisfeaturefalltime
						local fadeFrame = fallenFrame + fireFadeFrames
						local extinguishFrame = fallenFrame + fireExtinguishFrames
						local sinkStartFrame = fallenFrame + fireSinkStartFrames
						featureinfo.sinkStartFrame = sinkStartFrame

						if featureinfo.fire and not featureinfo.fadeSent and gf >= fadeFrame then
							spSendToUnsynced("treefire_fade", featureID)
							featureinfo.fadeSent = true
						end
						if featureinfo.fire and gf >= extinguishFrame then
							featureinfo.fire = false
							featureinfo.extinguished = true
							if featureinfo.fireSent then
								spSendToUnsynced("treefire_stop", featureID)
								featureinfo.fireSent = false
							end
						end

						if gf >= sinkStartFrame then
							if not featureinfo.sinkStartedFrame then
								featureinfo.sinkStartedFrame = gf
							end
							if featureinfo.fire then
								SetFeaturePosition(
									featureID,
									fx,
									fy - featureinfo.dissapearSpeed * sinkSpeedMultBurning,
									fz,
									false
								)
							else
								SetFeaturePosition(
									featureID,
									fx,
									fy - featureinfo.dissapearSpeed * sinkSpeedMultExtinguished,
									fz,
									false
								)
							end
						end

						-- Re-apply the final fallen orientation EVERY frame. The engine
						-- resets a feature's direction to the ground normal (i.e. stands
						-- the tree back upright) whenever the feature is put through
						-- UpdateTransformAndPhysState: terrain deformation near the tree
						-- (FeatureHandler::TerrainChanged re-queues every feature in the
						-- blast area — e.g. a commander explosion cratering the ground),
						-- and our own SetFeaturePosition sink above (its ForcedMove does
						-- the same reset; this is also the "gets reset" twitch noted in
						-- older revisions). The FALLING branch already re-applies per
						-- frame; without this the FALLEN state had no defense and any
						-- nearby crater left the dead tree standing upright for good.
						-- 6.1 = 0.1 + 6.0, the end-of-fall fallY from the FALLING branch.
						SetFeatureDirection(featureID, featureinfo.falldirx, 6.1, featureinfo.falldirz)

						local gh = spGetGroundHeight(fx, fz)
						local sinkStartedFrame = featureinfo.sinkStartedFrame or sinkStartFrame
						local sinkMature = gf >= (sinkStartedFrame + minSinkFramesBeforeDestroy)
						local canDestroyByTime = (featureinfo.destroyFrame <= gf)
							and not featureinfo.fire
							and sinkMature
						local canDestroyByTerrain = (gh > fy + 48) and not featureinfo.fire and sinkMature
						if canDestroyByTime or canDestroyByTerrain then
							if featureinfo.fireSent then
								spSendToUnsynced("treefire_stop", featureID)
								featureinfo.fireSent = false
							end
							if not removeFeatures then
								removeFeatures = {}
							end
							removeCount = removeCount + 1
							removeFeatures[removeCount] = featureID
							DestroyFeature(featureID)
						end
					end
				end
			end
		end
		for i = 1, removeCount do
			treesdying[removeFeatures[i]] = nil
		end
	end
else
	-- the lights widget puts christmas lights on standing trees only
	local function treeFelled(_, featureID)
		if Script.LuaUI("TreeFelled") then
			Script.LuaUI.TreeFelled(featureID)
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("tree_felled", treeFelled)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("tree_felled")
	end
end

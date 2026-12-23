--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "Distortion GL4",
		version = 3,
		desc = "Renders screen-space distortion effects",
		author = "Beherith",
		date = "2022.06.10",
		license = "GNU GPL v2",
		layer = -999999999, -- should be the last call of DrawWorld
		enabled = true,
		depends = { "gl4" },
	}
end

-- Localized functions for performance
local mathMax = math.max
local mathFloor = math.floor
local mathCeil = math.ceil
local mathSqrt = math.sqrt
local stringFormat = string.format
local pairs = pairs
local ipairs = ipairs
local type = type
local pcall = pcall
local select = select

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spEcho = Spring.Echo
local spGetViewGeometry = Spring.GetViewGeometry
local spGetWind = Spring.GetWind
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spIsUnitAllied = Spring.IsUnitAllied
local spGetUnitPieceMap = Spring.GetUnitPieceMap
local spGetUnitHeight = Spring.GetUnitHeight
local spGetUnitRadius = Spring.GetUnitRadius
local spGetUnitLosState = Spring.GetUnitLosState
local spGetFeatureDefID = Spring.GetFeatureDefID
local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetProjectileName = Spring.GetProjectileName
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local spGetConfigString = Spring.GetConfigString
local spGetAllFeatures = Spring.GetAllFeatures
local spGetSpectatingState = Spring.GetSpectatingState
local spGetProjectilesInRectangle = Spring.GetProjectilesInRectangle
local spTraceScreenRay = Spring.TraceScreenRay
local spGetCameraPosition = Spring.GetCameraPosition
local spGetCameraDirection = Spring.GetCameraDirection
local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

-- Localized GL functions
local glClear = gl.Clear
local glCulling = gl.Culling
local glDepthTest = gl.DepthTest
local glDepthMask = gl.DepthMask
local glCopyToTexture = gl.CopyToTexture
local glRenderToTexture = gl.RenderToTexture
local glDeleteTexture = gl.DeleteTexture
local glCreateTexture = gl.CreateTexture
local glGetQuery = gl.GetQuery
local glRunQuery = gl.RunQuery

-------------------------------- Notes, TODO ----------------------------------
do
	--
	-- Rendering passes:
	-- 1. Render all distortion effects to a screen-sized buffer, DistortionTexture
	-- 	1.1 Call widget:DrawDistortion(textureset)
	--
	-- 2. Perform the distortion pass,
	-- inputs are DistortionTexture, Depth Buffers, ScreenCopy
	-- Output is the final screen
	-- Perform a compression pass on distortionParams, culling idents
end

----------------------------- Localize for optimization ------------------------------------
local glBlending = gl.Blending
local glTexture = gl.Texture

-- Strong:
local spGetProjectilePosition = Spring.GetProjectilePosition
local spGetProjectileVelocity = Spring.GetProjectileVelocity
local spGetProjectileType = Spring.GetProjectileType
local spGetPieceProjectileParams = Spring.GetPieceProjectileParams
local spGetProjectileDefID = Spring.GetProjectileDefID
local spGetGroundHeight = Spring.GetGroundHeight
local spIsSphereInView = Spring.IsSphereInView
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitIsDead = Spring.GetUnitIsDead
local spValidUnitID = Spring.ValidUnitID

-- Weak:

local math_max = mathMax
local math_ceil = mathCeil

local unitName = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
end

---------------------------------------------------------------------------------
------------------------------ Debug switches ------------------------------
local autoupdate = false
local debugproj = false
local skipdraw = false

------------------------------ Distortion and Shader configurations ------------------
local unitDefDistortions
local featureDefDistortions
local unitEventDistortions -- Table of distortions per unitDefID
local muzzleFlashDistortions -- one distortion per weaponDefID
local projectileDefDistortions -- one distortion per weaponDefID
local explosionDistortions -- one distortion per weaponDefID
local gibDistortion -- one distortion for all pieceprojectiles

local isSinglePlayer = BAR.Utilities.Gametype.IsSinglePlayer()

-- Render the distortion offsets at 1/N of the screen resolution. The distortion volumes run a
-- heavy per-pixel shader and only produce low-frequency UV offsets, so 2 costs a quarter of the
-- fragment work for the same look; set to 1 for the full-resolution original. The combine pass
-- samples the offsets bilinearly, so edges of the effect bleed by up to N-1 screen pixels.
local distortionResolutionDivider = 2

-- Skip the screen copy and the full-screen combine pass on frames where no distortion volume
-- produced a fragment: an occlusion query over the volume pass, read without waiting once the GPU
-- has caught up with it, three frames later (needs the engine's non-blocking gl.GetQuery, older
-- engines keep the unconditional passes). A newly added distortion forces both passes until its
-- own query is read. A game with one unit that owns a permanent effect otherwise pays both passes
-- every frame. false restores the unconditional passes.
local skipCombineWhenEmpty = true

-- Heat distortion (effect type 0) was tuned while its distance falloff was applied twice.
-- false switches the shader to the single, documented falloff (noticeably weaker heat).
local heatLegacyDoubleFalloff = true

local shaderConfig = {
	VOIDWATER = gl.GetMapRendering("voidWater") and 1 or 0,
	CHROMATIC_ABERRATION = 1.02, -- How much chromatic aberration to apply to the distortion, set to nil to disable
	DEBUGCOMBINER = autoupdate and 1 or 0, -- 1 is debug mode, 0 is normal mode
	UNIFORMSBUFFERCOPY = nil, -- enable this for experimental unit uniforms buffer copy
	HEAT_LEGACY_DOUBLE_FALLOFF = heatLegacyDoubleFalloff and 1 or 0,
	USEQUATERNIONS = Engine.FeatureSupport.transformsInGL4 and "1" or "0",
}

local intensityMultiplier = 1.0

-- the 3d noise texture used for this shader
local noisetex3dcube = "LuaUI/images/noisetextures/noise64_cube_3.dds"

------------------------------ Data structures and management variables ------------

-- These will contain 'global' type distortions, ones that dont get updated every frame
---@type InstanceVBOTable?
local pointDistortionVBO
---@type InstanceVBOTable?
local coneDistortionVBO
---@type InstanceVBOTable?
local beamDistortionVBO
---Table of the above 3, keyed by distortion shape, {point = pointDistortionVBO, ...}
---@type table<lightVBOType, InstanceVBOTable?>
local distortionVBOMap

-- These contain the unitdef defined, cob-instanced and unit event based distortions
---@type InstanceVBOTable?
local unitPointDistortionVBO
---@type InstanceVBOTable?
local unitConeDistortionVBO
---@type InstanceVBOTable?
local unitBeamDistortionVBO
---Table of the above 3, keyed by distortion shape,  {point = unitPointDistortionVBO, ...}
---@type table<lightVBOType, InstanceVBOTable?>
local unitDistortionVBOMap

local unitAttachedDistortions = {} -- this is a table mapping unitID's to all their attached instanceIDs and vbos
--{unitID = { instanceID = targetVBO, ... }}
local visibleUnits = {} -- this is a proxy for the widget callins, used to ensure we dont add unitscriptdistortions to units that are not visible

-- these will be separate, as they need per-frame updates!
---@type InstanceVBOTable?
local projectilePointDistortionVBO -- for plasma balls
---@type InstanceVBOTable?
local projectileBeamDistortionVBO -- for lasers
---@type InstanceVBOTable?
local projectileConeDistortionVBO -- for rockets
---Keyed by distortion shape: `point`, `beam`, `cone`.
---@type table<lightVBOType, InstanceVBOTable?>
local projectileDistortionVBOMap

local distortionRemoveQueue = {} -- stores distortions that have expired life {gameframe = {distortionIDs ... }}

local unitDefPeiceMapCache = {} -- maps unitDefID to piecemap

local distortionParamTableSize = 29
local distortionCacheTable = {} -- this is a reusable table cache for saving memory later on
for i = 1, distortionParamTableSize do
	distortionCacheTable[i] = 0
end
local pieceIndexPos = 25
local spawnFramePos = 17
distortionCacheTable[13] = 1 --modelfactor_specular_scattering_lensflare
distortionCacheTable[14] = 1
distortionCacheTable[15] = 1
distortionCacheTable[16] = 1

local distortionEffectTypes = {
	heatDistortion = 0,
	airShockwave = 1,
	groundShockwave = 2,
	airJet = 3,
	gravityLens = 4,
	fusionSphere = 5,
	cloakDistortion = 6,
	shieldSphere = 7,
	magnifier = 8,
	twirl = 10,
	motionBlur = 11,
	tachyonBeam = 12,
	distortionCircleGround = 13,
}

local distortionParamKeyOrder =
	{ -- This table is a 'quick-ish' way of building the lua array from human-readable distortion parameters
		-- worldposrad:
		posx = 1,
		posy = 2,
		posz = 3,
		radius = 4,

		-- worldposrad2:
		dirx = 5,
		diry = 6,
		dirz = 7,
		theta = 8, -- cones: specify direction and half-angle in radians
		pos2x = 5,
		pos2y = 6,
		pos2z = 7, -- beam distortions only, specifies the endpoint of the beam

		-- baseparams
		yoffset = 9, -- the offset along the y axis for this effect
		effectStrength = 10, -- Default 1, multiply with any effect's final strength
		startRadius = 11, -- Defaults to match radius, multiply with any effect's final radius
		unused = 12,

		-- universalParams
		noiseStrength = 13,
		noiseScaleSpace = 14,
		distanceFalloff = 15,
		onlyModelMap = 16,

		-- lifeParams:
		--spawnFrame = 17, is reserved!
		lifeTime = 18,
		rampUp = 19,
		decay = 20,

		-- effectParams
		effectParam1 = 21,
		riseRate = 21, -- note how riseRate is identical to effectParam1 for clarity
		shockWidth = 21, -- note how width is identical to effectParam1 for clarity
		magnificationRate = 21,

		effectParam2 = 22, --note how refractiveIndex is identical to effectParam2 for clarity
		refractiveIndex = 22,

		windAffected = 23,
		effectType = 24,
		--color2r = 21, color2g = 22, color2b = 23, colortime = 24, -- point distortions only, colortime in seconds for unit-attached
	}

local autoDistortionInstanceID = 128000 -- as MAX_PROJECTILES = 128000, so they get unique ones

local gameFrame = 0

local trackedProjectiles = {} -- used or finding out which projectiles can be culled {projectileID = updateFrame, ...}
local trackedProjectileTypes = {} -- we have to track the types [point, distortion, cone] of projectile distortions for efficient updates
local culledProjectiles = {} -- tracked ones whose distortion was out of view so far, tested again until it is added {projectileID = radius to test, ...}
local lastGameFrame = -2

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

local uploadAllElements = InstanceVBOTable.uploadAllElements
local uploadElementRange = InstanceVBOTable.uploadElementRange
local popElementInstance = InstanceVBOTable.popElementInstance
local pushElementInstance = InstanceVBOTable.pushElementInstance

local deferredDistortionShader = nil

local distortionShaderSourceCache = {
	shaderName = "Deferred Distortions GL4",
	vssrcpath = "LuaUI/Shaders/distortion_gl4.vert.glsl",
	fssrcpath = "LuaUI/Shaders/distortion_gl4.frag.glsl",
	shaderConfig = shaderConfig,
	uniformInt = {
		mapDepths = 0,
		modelDepths = 1,
		noise3DCube = 2,
	},
	uniformFloat = {
		pointbeamcone = 0,
		--fadeDistance = 3000,
		attachedtounitID = 0,
		windXZ = { 0, 0 },
	},
}

local numAddDistortions = 0 -- how many times AddDistortion was called

local spec = spGetSpectatingState()

local vsx, vsy, vpx, vpy
local invVsx, invVsy = 0, 0
local DistortionTexture -- RGBA 8bit
-- A ring of occlusion queries over the volume pass, each read when it is the oldest; see skipCombineWhenEmpty.
-- The GPU typically runs 2-3 frames behind: asking for a newer result costs a driver flush and gets no answer.
local distortionQueryCount = 4
local distortionSampleQueries, distortionQueryFrame = nil, 0
local distortionHadSamples = true
local forceCombineFrames = 0 -- frames the combine runs whatever the queries say, set by new distortions
local ScreenCopy -- RGBA 8bit

local screenDistortionShader = nil
local screenDistortionShaderSourceCache = {
	shaderName = "ScreenDistortionShader GL4",
	vssrcpath = "LuaUI/Shaders/screen_distortion_combine_gl4.vert.glsl",
	fssrcpath = "LuaUI/Shaders/screen_distortion_combine_gl4.frag.glsl",
	shaderConfig = shaderConfig,
	uniformInt = {
		screenCopyTexture = 0,
		distortionTexture = 1,
	},
	uniformFloat = {
		distortionOverallStrength = 1.0,
	},
}

local fullScreenQuadVAO = nil
---------------------- INITIALIZATION FUNCTIONS ----------------------------------

local function goodbye(reason)
	spEcho("Deferred Distortions GL4 exiting:", reason)
	widgetHandler:RemoveWidget()
end

---Builds one distortion instance buffer and attaches its VAO.
---@return InstanceVBOTable? instanceTable `nil` when the buffer could not be created.
local function createDistortionInstanceVBO(
	vboLayout,
	vertexVBO,
	numVertices,
	indexVBO,
	VBOname,
	unitIDattribID,
	initialSize
)
	local targetDistortionVBO =
		InstanceVBOTable.makeInstanceVBOTable(vboLayout, initialSize or 16, VBOname, unitIDattribID)
	if vertexVBO == nil or targetDistortionVBO == nil then
		goodbye("Failed to make " .. VBOname)
	end
	targetDistortionVBO.vertexVBO = vertexVBO
	targetDistortionVBO.numVertices = numVertices
	targetDistortionVBO.indexVBO = indexVBO
	targetDistortionVBO.VAO = InstanceVBOTable.makeVAOandAttach(
		targetDistortionVBO.vertexVBO,
		targetDistortionVBO.instanceVBO,
		targetDistortionVBO.indexVBO
	)
	return targetDistortionVBO
end

function widget:ViewResize()
	vsx, vsy, vpx, vpy = spGetViewGeometry()
	if ScreenCopy then
		glDeleteTexture(ScreenCopy)
	end
	ScreenCopy = glCreateTexture(vsx, vsy, {
		border = false,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP,
		wrap_t = GL.CLAMP,
	})
	local GL_RGBA16F_ARB = 0x881A
	--local GL_DEPTH_COMPONENT32 = 0x81A7
	if DistortionTexture then
		glDeleteTexture(DistortionTexture)
	end
	local distW = math.max(1, math.floor(vsx / distortionResolutionDivider))
	local distH = math.max(1, math.floor(vsy / distortionResolutionDivider))
	DistortionTexture = glCreateTexture(distW, distH, {
		border = false,
		format = GL_RGBA16F_ARB,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP,
		wrap_t = GL.CLAMP,
		fbo = true,
	})
	if not ScreenCopy then
		spEcho("Distortions GL4 Manager failed to create a ScreenCopy")
		return false
	end
	if not DistortionTexture then
		spEcho("ScreenCopy Manager failed to create a DistortionTexture")
		return false
	end
	invVsx = 1 / vsx
	invVsy = 1 / vsy
	return true
end

local function initGL4()
	if not widget:ViewResize() then
		goodbye("Failed to CreateTexture for Distortions GL4")
		return false
	end

	deferredDistortionShader = LuaShader.CheckShaderUpdates(distortionShaderSourceCache, 0)
	if not deferredDistortionShader then
		goodbye("Failed to compile Deferred Distortions GL4 shader")
		return false
	end

	screenDistortionShader = LuaShader.CheckShaderUpdates(screenDistortionShaderSourceCache, 0)
	if not screenDistortionShader then
		goodbye("Failed to compile Screen Distortion GL4 shader")
		return false
	end

	fullScreenQuadVAO = InstanceVBOTable.fillVAOSlots(InstanceVBOTable.MakeTexRectVAO()) --  -1, -1, 1, 0,   0,0,1, 0.5)
	-- init the VBO
	local vboLayout = {
		{ id = 3, name = "worldposrad", size = 4 },
		-- for spot, this is center.xyz and radius
		-- for cone, this is center.xyz and height
		-- for beam this is center.xyz and radiusleft
		{ id = 4, name = "worldposrad2", size = 4 },
		-- for spot, this is direction.xyz for unitattached, or world anim params
		-- for cone, this is direction.xyz and angle in radians
		-- for beam this is end.xyz and radiusright
		{ id = 5, name = "baseparams", size = 4 }, -- yoffset, effectStrength, startRadius,  unused
		{ id = 6, name = "universalParams", size = 4 }, -- noiseStrength, noiseScaleSpace, distanceFalloff, onlyModelMap
		{ id = 7, name = "lifeParams", size = 4 }, -- spawnFrame, lifeTime, rampUp, decay
		{ id = 8, name = "effectParams", size = 4 }, -- effectParam1, effectParam2, windAffectd, effectType
		{ id = 9, name = "pieceIndex", size = 1, type = GL.UNSIGNED_INT },
		{ id = 10, name = "instData", size = 4, type = GL.UNSIGNED_INT },
	}

	local pointVBO, numVerts, pointIndexVBO, numIndices = InstanceVBOTable.makeSphereVBO(8, 4, 1) -- could use an icosahedron (v12/i60/f20) maybe?
	--spEcho('numVerts', numVerts, numIndices) -- (v45, i144, f45) for a sphere
	pointDistortionVBO =
		createDistortionInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Point Distortion VBO", nil, 256)
	unitPointDistortionVBO =
		createDistortionInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Unit Point Distortion VBO", 10)
	projectilePointDistortionVBO =
		createDistortionInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Projectile Point Distortion VBO")

	local coneVBO, numConeVertices = InstanceVBOTable.makeConeVBO(12, 1, 1)
	local beamVBO, numBeamVertices = InstanceVBOTable.makeBoxVBO(-1, -1, -1, 1, 1, 1)
	-- engines without the LuaVAO keep-partial fix rebuild a VAO on every draw unless it also has an index buffer
	local meshIndexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if meshIndexVBO then
		local meshIndices = {}
		for i = 1, mathMax(numConeVertices, numBeamVertices) do
			meshIndices[i] = i - 1
		end
		meshIndexVBO:Define(#meshIndices)
		meshIndexVBO:Upload(meshIndices)
	end

	coneDistortionVBO =
		createDistortionInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Cone Distortion VBO")
	unitConeDistortionVBO =
		createDistortionInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Unit Cone Distortion VBO", 10)
	projectileConeDistortionVBO =
		createDistortionInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Projectile Cone Distortion VBO")

	beamDistortionVBO =
		createDistortionInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Beam Distortion VBO")
	unitBeamDistortionVBO =
		createDistortionInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Unit Beam Distortion VBO", 10)
	projectileBeamDistortionVBO =
		createDistortionInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Projectile Beam Distortion VBO")

	projectileDistortionVBOMap = {
		point = projectilePointDistortionVBO,
		beam = projectileBeamDistortionVBO,
		cone = projectileConeDistortionVBO,
	}
	unitDistortionVBOMap =
		{ point = unitPointDistortionVBO, beam = unitBeamDistortionVBO, cone = unitConeDistortionVBO }
	distortionVBOMap = { point = pointDistortionVBO, beam = beamDistortionVBO, cone = coneDistortionVBO }
	return pointDistortionVBO and unitPointDistortionVBO and coneDistortionVBO and beamDistortionVBO
end

---InitializeDistortion(distortionTable, unitID)
---Takes a distortion definition table, and tries to check whether its already been initialized, if not, it inits it in-place
---@param distortionTable table
---@param unitID UnitID
local function InitializeDistortion(distortionTable, unitID)
	if not distortionTable.initComplete then -- late init
		-- do the table to flattable conversion, if it doesn't exist yet
		if not distortionTable.distortionParamTable then -- perform correct init
			local distortionparams = {}
			for i = 1, distortionParamTableSize do
				distortionparams[i] = 0
			end
			if distortionTable.distortionConfig == nil then
				BAR.Debug.TraceFullEcho()
			end
			for paramname, tablepos in pairs(distortionParamKeyOrder) do
				if paramname == "effectType" and type(distortionTable.distortionConfig[paramname]) == "string" then
					distortionparams[tablepos] = distortionEffectTypes[distortionTable.distortionConfig[paramname]]
						or distortionparams[tablepos]
				else
					distortionparams[tablepos] = distortionTable.distortionConfig[paramname]
						or distortionparams[tablepos]
				end
			end
			--distortionparams[distortionParamKeyOrder.radius] = distortionparams[distortionParamKeyOrder.radius]
			--distortionparams[distortionParamKeyOrder.a] =  distortionparams[distortionParamKeyOrder.a] or 1
			distortionparams[distortionParamKeyOrder.lifeTime] = mathFloor(
				distortionparams[distortionParamKeyOrder.lifeTime]
			) or 0
			distortionparams[distortionParamKeyOrder.noiseStrength] = distortionTable.distortionConfig.noiseStrength
				or 1
			distortionparams[distortionParamKeyOrder.noiseScaleSpace] = distortionTable.distortionConfig.noiseScaleSpace
				or 1
			distortionparams[distortionParamKeyOrder.distanceFalloff] = distortionTable.distortionConfig.distanceFalloff
				or 1
			distortionparams[distortionParamKeyOrder.effectStrength] = distortionTable.distortionConfig.effectStrength
				or 1
			local startRadius = distortionTable.distortionConfig.startRadius
			if startRadius then
				if (startRadius > 0) and (startRadius < 1) then
					startRadius = startRadius * (distortionTable.distortionConfig.radius or 100)
				end
				distortionparams[distortionParamKeyOrder.startRadius] = startRadius
			else
				distortionparams[distortionParamKeyOrder.startRadius] = distortionTable.distortionConfig.radius or 100
			end

			--distortionparams[distortionParamKeyOrder.startRadius] = startRadius

			distortionTable.distortionParamTable = distortionparams
			--distortionTable.distortionConfig = nil -- never used again after initialization
			local cnt = 0
			for k, v in pairs(distortionTable.distortionParamTable) do
				cnt = cnt + 1
			end
			if cnt ~= distortionParamTableSize then
				for k, v in pairs(distortionTable.distortionParamTable) do
					spEcho(k, v)
				end
				spEcho("DistortionTable size mismatch", cnt, distortionParamTableSize)
				spEcho(distortionTable)
			end
		end
		if unitID then
			local unitDefID = spGetUnitDefID(unitID)
			if unitDefID and not unitDefPeiceMapCache[unitDefID] then
				unitDefPeiceMapCache[unitDefID] = spGetUnitPieceMap(unitID)
			end
			local pieceMap = unitDefPeiceMapCache[unitDefID]

			if pieceMap == nil or unitDefID == nil then
				return false
				--Spring.Debug.TraceFullEcho(nil,nil,nil,"InitializeDistortion, pieceMap == nil")
			end

			if pieceMap[distortionTable.pieceName] then -- if its not a real piece, it will default to the model worldpos!
				distortionTable.pieceIndex = pieceMap[distortionTable.pieceName]
				distortionTable.distortionParamTable[pieceIndexPos] = distortionTable.pieceIndex
			end
			--spEcho(distortionname, distortionParams.pieceName, pieceMap[distortionParams.pieceName])
		end

		distortionTable.initComplete = true
	end
	return true
end

--------------------------------------------------------------------------------

---calcDistortionExpiry(targetVBO, distortionParamTable, instanceID)
---Calculates the gameframe that a distortion might expire at, and if it will, then it places it into the removal queue
local function calcDistortionExpiry(targetVBO, distortionParamTable, instanceID)
	if distortionParamTable[18] <= 0 then -- lifeTime less than 0 means never expires
		return nil
	end
	local deathtime = math_ceil(distortionParamTable[17] + distortionParamTable[18])
	if distortionRemoveQueue[deathtime] == nil then
		distortionRemoveQueue[deathtime] = {}
	end
	distortionRemoveQueue[deathtime][instanceID] = targetVBO
	return deathtime
end

---AddDistortion(instanceID, unitID, pieceIndex, targetVBO, distortionparams, noUpload)
---Note that instanceID can be nil if an auto-generated one is OK.
---If the distortion is not attached to a unit, and its lifeTime is > 0, then it will be automatically added to the removal queue
---TODO: is spawnframe even a good idea here, as it might fuck with updates, and is the only thing that doesn't have to be changed
---@param instanceID any usually nil, supply an existing instance ID if you want to update an existing distortion,
---@param unitID nil if worldpos, supply valid unitID if you want to attach it to something
---@param pieceIndex number if worldpos, supply valid piece index  if you want to attach it to something, 0 attaches to world offset
---@param targetVBO table specify which one you want it to
---@param distortionparams table a valid table of distortion parameters
---@param noUpload bool true if it shouldn't be uploaded to gpu yet
---@return instanceID for future reuse
local function AddDistortion(instanceID, unitID, pieceIndex, targetVBO, distortionparams, noUpload)
	if instanceID == nil then
		autoDistortionInstanceID = autoDistortionInstanceID + 1
		instanceID = autoDistortionInstanceID
	end
	distortionparams[spawnFramePos] = gameFrame -- this might be problematic, as we will be modifying a table
	distortionparams[pieceIndexPos] = pieceIndex or 0
	--tracy.ZoneBeginN("pushElementInstance")
	instanceID = pushElementInstance(targetVBO, distortionparams, instanceID, true, noUpload, unitID)
	--tracy.ZoneEnd()
	if distortionparams[18] > 0 then
		calcDistortionExpiry(targetVBO, distortionparams, instanceID) -- This will add distortions that have >0 lifeTime to the removal queue
	end
	if unitID then
		if unitAttachedDistortions[unitID] == nil then
			unitAttachedDistortions[unitID] = { [instanceID] = targetVBO }
		else
			unitAttachedDistortions[unitID][instanceID] = targetVBO
		end
	end
	numAddDistortions = numAddDistortions + 1
	forceCombineFrames = distortionQueryCount
	return instanceID
end

-- Specialized fast path for projectile position updates: no nil-checks, always writes pos+dir
local function updateProjectilePosition(distortionVBO, instanceID, posx, posy, posz, dx, dy, dz)
	local instanceIndex = distortionVBO.instanceIDtoIndex[instanceID]
	if instanceIndex == nil then
		return nil
	end
	instanceIndex = (instanceIndex - 1) * distortionVBO.instanceStep
	local instData = distortionVBO.instanceData
	instData[instanceIndex + 1] = posx
	instData[instanceIndex + 2] = posy
	instData[instanceIndex + 3] = posz
	instData[instanceIndex + 5] = dx
	instData[instanceIndex + 6] = dy
	instData[instanceIndex + 7] = dz
	distortionVBO.dirty = true
	return instanceIndex
end

-- multiple distortions per unitdef/piece are possible, as the distortions are keyed by distortionname

local function AddStaticDistortionsForUnit(unitID, unitDefID, noUpload, reason)
	if unitDefDistortions[unitDefID] then
		if spGetUnitIsBeingBuilt(unitID) then
			return
		end
		local unitDefDistortion = unitDefDistortions[unitDefID]
		if unitDefDistortion.initComplete ~= true then -- late init
			for distortionname, distortionParams in pairs(unitDefDistortion) do
				if not InitializeDistortion(distortionParams, unitID) then
					return
				end
			end
			unitDefDistortion.initComplete = true
		end
		for distortionname, distortionParams in pairs(unitDefDistortion) do
			if
				distortionname ~= "initComplete"
				and (spec or distortionParams.alliedOnly ~= true or spIsUnitAllied(unitID) ~= false)
			then
				local targetVBO = unitDistortionVBOMap[distortionParams.distortionType]

				AddDistortion(
					stringFormat("%d%s", unitID, distortionname),
					unitID,
					distortionParams.pieceIndex,
					targetVBO,
					distortionParams.distortionParamTable,
					noUpload
				)
			end
		end
	end
end

---RemoveUnitAttachedDistortions(unitID, instanceID)
---Removes all or 1 distortion attached to a unit
---@param unitID the unit to remove distortions from
---@param instanceID which distortion to remove, if nil, then all distortions will be removed
---@returns the number of distortions that got removed
local function RemoveUnitAttachedDistortions(unitID, instanceID)
	local numremoved = 0
	if unitAttachedDistortions[unitID] then
		if instanceID and unitAttachedDistortions[unitID][instanceID] then
			popElementInstance(unitAttachedDistortions[unitID][instanceID], instanceID)
			numremoved = numremoved + 1
			unitAttachedDistortions[unitID][instanceID] = nil
		else
			for instanceID, targetVBO in pairs(unitAttachedDistortions[unitID]) do
				if targetVBO.instanceIDtoIndex[instanceID] then
					numremoved = numremoved + 1
					popElementInstance(targetVBO, instanceID)
				else
					--spEcho("Distortion attached to unit no longer is in targetVBO", unitID, instanceID, targetVBO.myName)
				end
			end
			--spEcho("Removed distortions from unitID", unitID, numremoved, successes)
			unitAttachedDistortions[unitID] = nil
		end
	else
		--spEcho("RemoveUnitAttachedDistortions: No distortions attached to", unitID)
	end
	return numremoved
end

---RemoveDistortion(distortionshape, instanceID, unitID)
---Remove a distortion
---@param distortionshape string 'point'|'beam'|'cone'
---@param instanceID any the ID of the distortion to remove
---@param unitID UnitID? make this non-nil to remove it from a unit
---@returns the same instanceID on success, nil if the distortion was not found
local function RemoveDistortion(distortionshape, instanceID, unitID, noUpload)
	if unitID then
		if unitAttachedDistortions[unitID] and unitAttachedDistortions[unitID][instanceID] then
			local targetVBO = unitAttachedDistortions[unitID][instanceID]
			unitAttachedDistortions[unitID][instanceID] = nil
			return popElementInstance(targetVBO, instanceID)
		else
			spEcho(
				"RemoveDistortion tried to remove a non-existing unitdistortion",
				distortionshape,
				instanceID,
				unitID
			)
		end
	elseif distortionshape then
		return popElementInstance(distortionVBOMap[distortionshape], instanceID)
	else
		spEcho("RemoveDistortion tried to remove a non-existing distortion", distortionshape, instanceID, unitID)
	end
	return nil
end

local function LoadDistortionConfig()
	local effectTypes = {}
	local function findeffecttypes(t, res)
		if not autoupdate then
			return
		end
		for k, v in pairs(t) do
			if type(v) == "table" then
				findeffecttypes(v, res)
			elseif k == "effectType" then
				res[v] = (res[v] or 0) + 1
			end
		end
		return res
	end
	local success, result = pcall(VFS.Include, "luaui/configs/DistortionGL4Config.lua")
	--spEcho("Loading GL4 distortion config", success, result)
	if success then
		--spEcho("Loaded GL4 distortion config")
		unitDefDistortions = result.unitDefDistortions
		unitEventDistortions = result.unitEventDistortions
		featureDefDistortions = result.featureDefDistortions
		--projectileDefDistortions = result.projectileDefDistortions
		findeffecttypes(unitDefDistortions, effectTypes)
		findeffecttypes(unitEventDistortions, effectTypes)
		findeffecttypes(featureDefDistortions, effectTypes)
	else
		spEcho("Failed to load GL4 Unit distortion config", success, result)
	end

	local success2, result2 = pcall(VFS.Include, "luaui/configs/DistortionGL4WeaponsConfig.lua")
	--spEcho("Loading GL4 weapon distortion config", success2, result2)
	if success2 then
		gibDistortion = result2.gibDistortion
		InitializeDistortion(gibDistortion)

		muzzleFlashDistortions = result2.muzzleFlashDistortions
		for weaponID, distortionList in pairs(muzzleFlashDistortions) do
			for i, distortionTable in pairs(distortionList) do
				InitializeDistortion(distortionTable)
			end
		end

		explosionDistortions = result2.explosionDistortions
		for weaponID, distortionList in pairs(explosionDistortions) do
			for i, distortionTable in pairs(distortionList) do
				InitializeDistortion(distortionTable)
			end
		end

		projectileDefDistortions = result2.projectileDefDistortions
		for weaponID, distortionTable in pairs(projectileDefDistortions) do
			InitializeDistortion(distortionTable)
		end

		findeffecttypes(gibDistortion, effectTypes)
		findeffecttypes(muzzleFlashDistortions, effectTypes)
		findeffecttypes(explosionDistortions, effectTypes)
		findeffecttypes(projectileDefDistortions, effectTypes)
	else
		spEcho("Failed to load GL4 weapon distortion config", success2, result2)
	end
	if autoupdate and false then
		spEcho("GL4 Distortion effect types found:")
		for k, v in pairs(effectTypes) do
			spEcho(k, v)
		end
	end
	return success and success2
end

local targetable = {}
for wdid, wd in pairs(WeaponDefs) do
	if wd.targetable then
		targetable[wdid] = true
	end
end

-- a sim frame's explosions (px, py, pz, weaponID, ownerID runs), appended and uploaded as one range
function widget:VisibleExplosionBatch(explosions, count)
	local vbo = pointDistortionVBO
	---@cast vbo -?
	local wasDirty, appendStart = vbo.dirty, vbo.usedElements
	for i = 1, count, 5 do
		local px, py, pz, weaponID = explosions[i], explosions[i + 1], explosions[i + 2], explosions[i + 3]
		local distortions = explosionDistortions[weaponID]
		-- dont add distortion to (likely) intercepted explosions (mainly to curb nuke flashes)
		if distortions and not (targetable[weaponID] and py - 7300 > spGetGroundHeight(px, pz)) then
			for _, distortion in pairs(distortions) do
				local distortionParamTable = distortion.distortionParamTable
				if distortion.alwaysVisible or spIsSphereInView(px, py, pz, distortionParamTable[4]) then
					local groundHeight = spGetGroundHeight(px, pz) or 1
					py = math_max(groundHeight + (distortion.yOffset or 0), py)
					distortionParamTable[1] = px
					distortionParamTable[2] = py
					distortionParamTable[3] = pz
					AddDistortion(nil, nil, nil, vbo, distortionParamTable, true)
				end
			end
		end
	end
	if vbo.usedElements > appendStart then
		uploadElementRange(vbo, appendStart, vbo.usedElements)
	end
	vbo.dirty = wasDirty
end

function widget:BarrelfireBatch(barrelfires, count)
	local vbo = pointDistortionVBO
	---@cast vbo -?
	local wasDirty, appendStart = vbo.dirty, vbo.usedElements
	for i = 1, count, 5 do
		local px, py, pz, weaponID = barrelfires[i], barrelfires[i + 1], barrelfires[i + 2], barrelfires[i + 3]
		local distortions = muzzleFlashDistortions[weaponID]
		if distortions then
			for _, distortion in pairs(distortions) do
				local distortionParamTable = distortion.distortionParamTable
				if distortion.alwaysVisible or spIsSphereInView(px, py, pz, distortionParamTable[4]) then
					distortionParamTable[1] = px
					distortionParamTable[2] = py
					distortionParamTable[3] = pz
					AddDistortion(nil, nil, nil, vbo, distortionParamTable, true)
				end
			end
		end
	end
	if vbo.usedElements > appendStart then
		uploadElementRange(vbo, appendStart, vbo.usedElements)
	end
	vbo.dirty = wasDirty
end

-- an effect lasting longer than this is added off screen too, the camera can reach the unit before it ends
local LONG_EFFECT_FRAMES = 60

local function isEventDistortionInView(unitID, distortionTable)
	local px, py, pz = spGetUnitPosition(unitID)
	-- the distortion starts anywhere on the unit, so its reach comes on top of the unit's size
	return px ~= nil
		and spIsSphereInView(px, py, pz, distortionTable.distortionParamTable[4] + (spGetUnitRadius(unitID) or 0))
end

local function UnitScriptDistortion(unitID, unitDefID, distortionIndex, param)
	--spEcho("UnitSCriptDistortion", unitID, unitDefID, distortionIndex, param, visibleUnits[unitID] )
	if
		spValidUnitID(unitID)
		and spGetUnitIsDead(unitID) == false
		and visibleUnits[unitID]
		and unitEventDistortions.UnitScriptDistortions[unitDefID]
		and unitEventDistortions.UnitScriptDistortions[unitDefID][distortionIndex]
	then
		local distortionTable = unitEventDistortions.UnitScriptDistortions[unitDefID][distortionIndex]
		if not InitializeDistortion(distortionTable, unitID) then
			return
		end
		if
			not distortionTable.alwaysVisible
			and distortionTable.distortionParamTable[18] <= LONG_EFFECT_FRAMES
			and not isEventDistortionInView(unitID, distortionTable)
		then
			return
		end
		if (not spec) and distortionTable.alliedOnly == true and spIsUnitAllied(unitID) == false then
			return
		end
		local instanceID =
			stringFormat("%d_%s_UnitScriptDistortion%d_%s", unitID, unitName[unitDefID], distortionIndex, param)
		AddDistortion(
			instanceID,
			unitID,
			distortionTable.pieceIndex,
			unitDistortionVBOMap[distortionTable.distortionType],
			distortionTable.distortionParamTable
		)
	end
end

local function GetDistortionVBO(vboName)
	return nil
end

function widget:VisibleUnitAdded(unitID, unitDefID, unitTeam)
	visibleUnits[unitID] = unitDefID
	AddStaticDistortionsForUnit(unitID, unitDefID, false, "VisibleUnitAdded")
end

function widget:VisibleUnitsChanged(extVisibleUnits, extNumVisibleUnits)
	InstanceVBOTable.clearInstanceTable(unitPointDistortionVBO) -- clear all instances
	InstanceVBOTable.clearInstanceTable(unitBeamDistortionVBO) -- clear all instances
	InstanceVBOTable.clearInstanceTable(unitConeDistortionVBO) -- clear all instances
	visibleUnits = {}

	for unitID, unitDefID in pairs(extVisibleUnits) do
		visibleUnits[unitID] = unitDefID
		AddStaticDistortionsForUnit(unitID, unitDefID, true, "VisibleUnitsChanged") -- add them with noUpload = true
	end
	uploadAllElements(unitPointDistortionVBO) -- upload them all
	uploadAllElements(unitBeamDistortionVBO) -- upload them all
	uploadAllElements(unitConeDistortionVBO) -- upload them all
end

function widget:VisibleUnitRemoved(unitID) -- remove all the distortions for this unit
	--if debugmode then Spring.Debug.TraceEcho("remove",unitID,reason) end
	RemoveUnitAttachedDistortions(unitID)
	visibleUnits[unitID] = nil
end

function widget:Shutdown()
	widgetHandler:RemoveAction("distortionGL4stats", "t")
	widgetHandler:RemoveAction("distortionGL4skipdraw", "t")
	-- TODO: delete the VBOs and shaders like a good boy
	WG.distortionsgl4 = nil
	widgetHandler:DeregisterGlobal("AddDistortion")
	widgetHandler:DeregisterGlobal("RemoveDistortion")

	deferredDistortionShader:Delete()
	if type(screenDistortionShader) == "table" then
		screenDistortionShader:Finalize()
		screenDistortionShader = nil
	end
	local ram = 0
	for distortiontype, vbo in pairs(unitDistortionVBOMap) do
		ram = ram + vbo:Delete()
	end
	for distortiontype, vbo in pairs(projectileDistortionVBOMap) do
		ram = ram + vbo:Delete()
	end
	for distortiontype, vbo in pairs(distortionVBOMap) do
		ram = ram + vbo:Delete()
	end

	--spEcho("distortionGL4 ram usage MB = ", ram / 1000000)
	--spEcho("featureDefDistortions", table.countMem(featureDefDistortions))
	--spEcho("unitEventDistortions", table.countMem(unitEventDistortions))
	--spEcho("unitDefDistortions", table.countMem(unitDefDistortions))
	--spEcho("projectileDefDistortions", table.countMem(projectileDefDistortions))
	--spEcho("explosionDistortions", table.countMem(explosionDistortions))

	-- Note, these must be nil'ed manually, because
	-- tables included from VFS.Include dont get GC'd unless specifically nil'ed
	unitDefDistortions = nil
	featureDefDistortions = nil
	unitEventDistortions = nil
	muzzleFlashDistortions = nil
	projectileDefDistortions = nil
	explosionDistortions = nil
	gibDistortion = nil

	glDeleteTexture(ScreenCopy)
	glDeleteTexture(DistortionTexture)
	ScreenCopy, DistortionTexture = nil, nil
	if distortionSampleQueries then
		for _, query in ipairs(distortionSampleQueries) do
			gl.DeleteQuery(query)
		end
		distortionSampleQueries = nil
	end

	--collectgarbage("collect")
	--collectgarbage("collect")
end

local windX = 0
local windZ = 0

function widget:GameFrame(n)
	gameFrame = n
	local windDirX, _, windDirZ, windStrength = spGetWind()
	--windStrength = math.min(20, mathMax(3, windStrength))
	--spEcho(windDirX,windDirZ,windStrength)
	windX = windX + windDirX * 0.016 -- this is not smooth, should be smoothed on update with timeOffset!
	windZ = windZ + windDirZ * 0.016
	if distortionRemoveQueue[n] then
		for instanceID, targetVBO in pairs(distortionRemoveQueue[n]) do
			if targetVBO.instanceIDtoIndex[instanceID] then
				--spEcho("removing dead distortion", targetVBO.usedElements, 'id:', instanceID)
				popElementInstance(targetVBO, instanceID)
			end
		end
		distortionRemoveQueue[n] = nil
	end
end

-- This should simplify adding all kinds of events
-- You are permitted to define as many distortions as you wish, but its probably stupid to do so.
local function eventDistortionSpawner(eventName, unitID, unitDefID, teamID)
	if spValidUnitID(unitID) and spGetUnitIsDead(unitID) == false and unitEventDistortions[eventName] then
		if unitEventDistortions[eventName] then
			-- get the default event if it is defined
			local distortionList = unitEventDistortions[eventName][unitDefID] or unitEventDistortions[eventName].default
			if distortionList then
				for distortionname, distortionTable in pairs(distortionList) do
					local px, py, pz = spGetUnitPosition(unitID)
					-- bail if unable to initialize distortion
					local visible = InitializeDistortion(distortionTable, unitID)
						and (distortionTable.alwaysVisible or isEventDistortionInView(unitID, distortionTable))

					-- bail if only for allies
					if (not spec) and distortionTable.alliedOnly == true and spIsUnitAllied(unitID) == false then
						visible = false
					end

					-- bail if invalid unitID wants a unit-attached distortion
					if distortionTable.pieceName and (visibleUnits[unitID] == nil) then
						visible = false
					end

					if visible then
						--if distortionTable.aboveUnit then distortionTable.distortionParamTable end
						local distortionParamTable = distortionTable.distortionParamTable
						if distortionTable.pieceName then
							if distortionTable.aboveUnit then -- if its above the unit, then add the aboveunit offset to the units height too!
								-- this is done via a quick copy of the table
								for i = 1, distortionParamTableSize do
									distortionCacheTable[i] = distortionParamTable[i]
								end
								local unitHeight = spGetUnitHeight(unitID)
								if unitHeight == nil then
									local losstate = spGetUnitLosState(unitID)
									spEcho(
										"Unitheight is nil for unitID",
										unitID,
										"unitDefName",
										unitName[unitDefID],
										eventName,
										distortionname,
										"losstate",
										losstate and losstate.los
									)
								end

								distortionCacheTable[2] = distortionCacheTable[2]
									+ distortionTable.aboveUnit
									+ (unitHeight or 0)
								distortionParamTable = distortionCacheTable
							end
							AddDistortion(
								stringFormat("%s%d%s", eventName, unitID, distortionname),
								unitID,
								distortionTable.pieceIndex,
								unitDistortionVBOMap[distortionTable.distortionType],
								distortionParamTable
							)
						else
							for i = 1, distortionParamTableSize do
								distortionCacheTable[i] = distortionParamTable[i]
							end
							distortionCacheTable[1] = distortionCacheTable[1] + px
							distortionCacheTable[2] = distortionParamTable[2]
								+ py
								+ ((distortionTable.aboveUnit and spGetUnitHeight(unitID)) or 0)
							distortionCacheTable[3] = distortionCacheTable[3] + pz
							AddDistortion(
								stringFormat("%s%d%s", eventName, unitID, distortionname),
								nil,
								distortionTable.pieceIndex,
								distortionVBOMap[distortionTable.distortionType],
								distortionCacheTable
							)
						end
					end
				end
			end
		end
	end
end

-- Below are the registered spawners for events
function widget:UnitIdle(unitID, unitDefID, teamID) -- oh man we need a sane way to handle height :D
	eventDistortionSpawner("UnitIdle", unitID, unitDefID, teamID)
end
function widget:UnitFinished(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitFinished", unitID, unitDefID, teamID)
end
function widget:UnitCreated(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitCreated", unitID, unitDefID, teamID)
end
function widget:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	eventDistortionSpawner("UnitFromFactory", unitID, unitDefID, unitTeam) -- i have no idea of the differences here
	eventDistortionSpawner("UnitFromFactoryBuilder", factID, factDefID, unitTeam)
end
function widget:UnitDestroyed(unitID, unitDefID, teamID) -- dont do piece-attached distortions here!
	eventDistortionSpawner("UnitDestroyed", unitID, unitDefID, teamID)
end
function widget:CrashingAircraft(unitID, unitDefID, teamID)
	RemoveUnitAttachedDistortions(unitID)
end

-- THIS ONE DOESN'T WORK, some shit is being pulled and i can't get the unit height of the unit being taken here!
--function widget:UnitTaken(unitID, unitDefID, teamID)
--eventDistortionSpawner("UnitTaken", unitID, unitDefID, teamID)
--end
function widget:UnitGiven(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitGiven", unitID, unitDefID, teamID)
end
function widget:UnitCloaked(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitCloaked", unitID, unitDefID, teamID)
end
function widget:UnitDecloaked(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitDecloaked", unitID, unitDefID, teamID)
end
function widget:UnitMoveFailed(unitID, unitDefID, teamID)
	eventDistortionSpawner("UnitMoveFailed", unitID, unitDefID, teamID)
end

function widget:StockpileChanged(unitID, unitDefID, teamID, weaponNum, oldCount, newCount)
	if newCount > oldCount then
		eventDistortionSpawner("StockpileChanged", unitID, unitDefID, teamID)
	end
end

function widget:FeatureCreated(featureID, allyteam)
	-- TODO: Allow team-colored feature distortions by getting teamcolor and putting it into distortionCacheTable
	local featureDefID = spGetFeatureDefID(featureID)
	if featureDefDistortions[featureDefID] then
		for distortionname, distortionTable in pairs(featureDefDistortions[featureDefID]) do
			if not distortionTable.initComplete then
				InitializeDistortion(distortionTable)
			end
			local px, py, pz = spGetFeaturePosition(featureID)
			if px then
				local distortionParamTable = distortionTable.distortionParamTable
				for i = 1, distortionParamTableSize do
					distortionCacheTable[i] = distortionParamTable[i]
				end
				distortionCacheTable[1] = distortionCacheTable[1] + px
				distortionCacheTable[2] = distortionCacheTable[2] + py
				distortionCacheTable[3] = distortionCacheTable[3] + pz
				AddDistortion(
					stringFormat("%d%s", featureID, distortionname),
					nil,
					nil,
					distortionVBOMap[distortionTable.distortionType],
					distortionCacheTable
				)
			end
		end
	end
end

function widget:FeatureDestroyed(featureID)
	local featureDefID = spGetFeatureDefID(featureID)
	if featureDefDistortions[featureDefID] then
		for distortionname, distortionTable in pairs(featureDefDistortions[featureDefID]) do
			RemoveDistortion(distortionTable.distortionType, stringFormat("%d%s", featureID, distortionname))
		end
	end
end

-- Beam type projectiles are indeed an oddball, as they live for exactly 3 frames, no?

local function PrintProjectileInfo(projectileID)
	local px, py, pz = spGetProjectilePosition(projectileID)
	local weapon, _ = Spring.GetProjectileType(projectileID)
	local weaponDefID = weapon and Spring.GetProjectileDefID(projectileID)
	BAR.Debug.TraceFullEcho()
end

-- Cache for the view ground rectangle, used to limit spGetProjectilesInRectangle
-- to only projectiles whose ground-projected position could plausibly affect the
-- visible frame. Avoids the previous full-map query which iterated every projectile
-- on the entire map regardless of camera view.
local viewRectFrame = -1
local viewRectMinX, viewRectMinZ, viewRectMaxX, viewRectMaxZ = 0, 0, mapSizeX, mapSizeZ
local VIEW_RECT_PAD = 1500 -- padding for projectile arcs / effect radius slop
local viewRectCornersX = { 0, 0, 0, 0 }
local viewRectCornersY = { 0, 0, 0, 0 }
-- Cached camera state so we can skip the TraceScreenRay calls when the camera
-- hasn't moved (e.g. paused with a static view).
local lastCamPx, lastCamPy, lastCamPz = nil, nil, nil
local lastCamDx, lastCamDy, lastCamDz = nil, nil, nil

-- Returns whether the camera moved: the rect is clamped to the map, so it can stay
-- the same while the view changes.
local function updateViewGroundRect()
	local drawFrame = Spring.GetDrawFrame and Spring.GetDrawFrame() or 0
	if drawFrame == viewRectFrame then
		return false
	end
	viewRectFrame = drawFrame

	-- Cheap early-out: if the camera position and forward direction are
	-- byte-identical to the previous frame, the view rect can't have changed.
	local cpx, cpy, cpz = spGetCameraPosition()
	local cdx, cdy, cdz = spGetCameraDirection()
	if
		cpx == lastCamPx
		and cpy == lastCamPy
		and cpz == lastCamPz
		and cdx == lastCamDx
		and cdy == lastCamDy
		and cdz == lastCamDz
	then
		return false
	end
	lastCamPx, lastCamPy, lastCamPz = cpx, cpy, cpz
	lastCamDx, lastCamDy, lastCamDz = cdx, cdy, cdz

	viewRectCornersX[1], viewRectCornersY[1] = 0, 0
	viewRectCornersX[2], viewRectCornersY[2] = vsx, 0
	viewRectCornersX[3], viewRectCornersY[3] = 0, vsy
	viewRectCornersX[4], viewRectCornersY[4] = vsx, vsy
	local minX, maxX = 1e30, -1e30
	local minZ, maxZ = 1e30, -1e30
	local hits = 0
	for i = 1, 4 do
		-- onlyCoords=true, useMinimap=false, includeSky=true to get the
		-- ground/sky-plane intersection at each corner
		local _, pos = spTraceScreenRay(viewRectCornersX[i], viewRectCornersY[i], true, false, true)
		if type(pos) == "table" then
			hits = hits + 1
			local x, z = pos[1], pos[3]
			if x < minX then
				minX = x
			end
			if x > maxX then
				maxX = x
			end
			if z < minZ then
				minZ = z
			end
			if z > maxZ then
				maxZ = z
			end
		end
	end
	if hits < 2 then
		-- Degenerate view (e.g. looking straight at the sky): fall back to whole map.
		viewRectMinX, viewRectMinZ = 0, 0
		viewRectMaxX, viewRectMaxZ = mapSizeX, mapSizeZ
		return true
	end
	-- Also include camera position so projectiles next to/behind the camera
	-- still get picked up if they're within the padded range.
	if cpx then
		if cpx < minX then
			minX = cpx
		end
		if cpx > maxX then
			maxX = cpx
		end
		if cpz < minZ then
			minZ = cpz
		end
		if cpz > maxZ then
			maxZ = cpz
		end
	end
	minX = minX - VIEW_RECT_PAD
	if minX < 0 then
		minX = 0
	end
	minZ = minZ - VIEW_RECT_PAD
	if minZ < 0 then
		minZ = 0
	end
	maxX = maxX + VIEW_RECT_PAD
	if maxX > mapSizeX then
		maxX = mapSizeX
	end
	maxZ = maxZ + VIEW_RECT_PAD
	if maxZ > mapSizeZ then
		maxZ = mapSizeZ
	end
	viewRectMinX, viewRectMinZ, viewRectMaxX, viewRectMaxZ = minX, minZ, maxX, maxZ
	return true
end

local function updateProjectileDistortions(newgameframe)
	-- Use GetProjectilesInRectangle to also capture BeamLaser projectiles
	-- (spGetVisibleProjectiles misses them). Restrict the rectangle to the
	-- camera-visible ground footprint (with padding) instead of the whole map,
	-- so off-screen projectiles don't pay CPU+VBO cost every frame.
	local viewMoved = updateViewGroundRect()

	local gf = spGetGameFrame()
	local newgameframe = (gf ~= lastGameFrame)
	-- Skip entirely if neither the game frame advanced nor the view changed:
	-- projectiles haven't moved, no new ones can spawn, and the visible set
	-- can't have changed. This is the dominant cost while paused.
	if (not newgameframe) and not viewMoved then
		return
	end

	local nowprojectiles =
		spGetProjectilesInRectangle(viewRectMinX, viewRectMinZ, viewRectMaxX, viewRectMaxZ, false, true)
	gameFrame = gf
	lastGameFrame = gf
	-- turn off uploading vbo
	-- one known issue regarding to every gameframe respawning distortions is to actually get them to update existing dead distortion candidates, this is very very hard to do sanely
	-- BUG: having a lifeTime associated with each projectile kind of bugs out updates
	local numadded = 0
	local noUpload = true
	local nowprojectilesLen = #nowprojectiles
	local projectileDistortionVBOMapCache = projectileDistortionVBOMap
	for i = 1, nowprojectilesLen do
		local projectileID = nowprojectiles[i]
		local trackedProjectile = trackedProjectiles[projectileID]
		local culledRadius = trackedProjectile and culledProjectiles[projectileID]
		if trackedProjectile and not culledRadius then
			-- Already tracked: only do per-frame work on real game frames,
			-- and only for movable types (beams have fixed endpoints; 'none'
			-- means the projectile had no distortion to add in the first place).
			if newgameframe then
				local distortionType = trackedProjectileTypes[projectileID]
				if distortionType ~= "beam" and distortionType ~= "none" then
					local px, py, pz = spGetProjectilePosition(projectileID)
					if px then
						local dx, dy, dz = spGetProjectileVelocity(projectileID)
						local instanceIndex = updateProjectilePosition(
							projectileDistortionVBOMapCache[distortionType],
							projectileID,
							px,
							py,
							pz,
							dx,
							dy,
							dz
						)
						if debugproj then
							spEcho("Updated", instanceIndex, projectileID, px, py, pz, dx, dy, dz)
						end
					end
				end
				-- Refresh timestamp so the cleanup loop doesn't drop it.
				trackedProjectiles[projectileID] = gameFrame
			end
			-- When !newgameframe, the cleanup loop doesn't run, so no need
			-- to touch trackedProjectiles[id] at all.
		else
			-- Untracked, or culled so far: need position for the add branch.
			local px, py, pz = spGetProjectilePosition(projectileID)
			if px and culledRadius and not spIsSphereInView(px, py, pz, culledRadius) then
				trackedProjectiles[projectileID] = gameFrame -- still out of view
			elseif px then
				local distortionType = "none" -- 'none' = saw the projectile but added nothing
				local newCulledRadius
				local weapon, piece = spGetProjectileType(projectileID)
				if piece then
					-- Frustum-cull gibs whose effect sphere is outside the
					-- view (rectangle test is XZ-only and can include high
					-- arcs above the camera frustum).
					local gib = gibDistortion.distortionParamTable
					if spIsSphereInView(px, py, pz, gib[4]) then
						local explosionflags = spGetPieceProjectileParams(projectileID)
						gib[1] = px
						gib[2] = py
						gib[3] = pz
						AddDistortion(projectileID, nil, nil, projectilePointDistortionVBO, gib, noUpload)
						distortionType = "point"
					else
						newCulledRadius = gib[4]
					end
				else
					local weaponDefID = spGetProjectileDefID(projectileID)
					local projectileDefDistortion = projectileDefDistortions[weaponDefID]
					if projectileDefDistortion and (projectileID % (projectileDefDistortion.fraction or 1) == 0) then
						local distortionParamTable = projectileDefDistortion.distortionParamTable
						local thisType = projectileDefDistortion.distortionType

						local dx, dy, dz = spGetProjectileVelocity(projectileID)

						-- Frustum cull: skip projectiles whose effect bounds
						-- are entirely outside the view.
						local cullRadius = distortionParamTable[4] or 0
						local inView
						if thisType == "beam" then
							inView = spIsSphereInView(px, py, pz, cullRadius)
								or spIsSphereInView(px + (dx or 0), py + (dy or 0), pz + (dz or 0), cullRadius)
						else
							inView = spIsSphereInView(px, py, pz, cullRadius)
						end
						if inView then
							distortionParamTable[1] = px
							distortionParamTable[2] = py
							distortionParamTable[3] = pz
							if debugproj then
								spEcho(thisType, projectileDefDistortion.distortionClassName)
							end

							if thisType == "beam" then
								distortionParamTable[5] = px + dx
								distortionParamTable[6] = py + dy
								distortionParamTable[7] = pz + dz
							else
								-- for points and cones, velocity gives the pointing dir, and for cones it gives the pos super well.
								distortionParamTable[5] = dx
								distortionParamTable[6] = dy
								distortionParamTable[7] = dz
							end
							if debugproj then
								spEcho(thisType, px, py, pz, dx, dy, dz)
							end

							AddDistortion(
								projectileID,
								nil,
								nil,
								projectileDistortionVBOMapCache[thisType],
								distortionParamTable,
								noUpload
							)
							distortionType = thisType
						elseif thisType == "beam" and dx then
							-- a sphere around the start that reaches past the end of the beam
							newCulledRadius = cullRadius + mathSqrt(dx * dx + dy * dy + dz * dz)
						else
							newCulledRadius = cullRadius
						end
						--AddDistortion(projectileID, nil, nil, projectilePointDistortionVBO, distortionParamTable)
					end
				end
				numadded = numadded + 1
				if debugproj then
					spEcho("Adding projdistortion", projectileID, spGetProjectileName(projectileID))
				end
				trackedProjectileTypes[projectileID] = distortionType
				trackedProjectiles[projectileID] = gameFrame
				culledProjectiles[projectileID] = newCulledRadius
			end
		end
	end
	-- remove the ones that weren't updated
	local numremoved = 0
	if newgameframe then
		-- Any tracked projectile whose timestamp wasn't refreshed this frame is
		-- either dead or has left the view rect. In both cases we drop tracking
		-- and pop its VBO entry. If it's alive and re-enters the view rect later,
		-- the add branch above will re-add it. This avoids per-game-frame
		-- spGetProjectilePosition probes on every off-screen alive projectile,
		-- which was the dominant remaining cost.
		for projectileID, pgf in pairs(trackedProjectiles) do
			if pgf < gf then
				numremoved = numremoved + 1
				trackedProjectiles[projectileID] = nil
				local distortionType = trackedProjectileTypes[projectileID]
				local vbo = projectileDistortionVBOMapCache[distortionType]
				if vbo and vbo.instanceIDtoIndex[projectileID] then -- god the indirections here ...
					local success = popElementInstance(vbo, projectileID, noUpload)
					if success == nil then
						PrintProjectileInfo(projectileID)
					end
				end
				trackedProjectileTypes[projectileID] = nil
				culledProjectiles[projectileID] = nil
			end
		end
	end -- newgameframe guard
	-- upload all changed elements in one go
	if projectilePointDistortionVBO.dirty then
		uploadAllElements(projectilePointDistortionVBO)
	end
	if projectileBeamDistortionVBO.dirty then
		uploadAllElements(projectileBeamDistortionVBO)
	end
	if projectileConeDistortionVBO.dirty then
		uploadAllElements(projectileConeDistortionVBO)
	end
	--if debugproj then
	--	spEcho("#points", projectilePointDistortionVBO.usedElements, '#projs', #nowprojectiles )
	--end
end

local configCache = { lastUpdate = spGetTimer() }
local function checkConfigUpdates()
	if spDiffTimers(spGetTimer(), configCache.lastUpdate) > 0.5 then
		local newconfa = VFS.LoadFile("luaui/configs/DistortionGL4Config.lua")
		local newconfb = VFS.LoadFile("luaui/configs/DistortionGL4WeaponsConfig.lua")
		if newconfa ~= configCache.confa or newconfb ~= configCache.confb then
			LoadDistortionConfig()
			if WG.unittrackerapi and WG.unittrackerapi.visibleUnits then
				widget:VisibleUnitsChanged(WG.unittrackerapi.visibleUnits, nil)
			end
			configCache.confa = newconfa
			configCache.confb = newconfb
			spEcho("DistortionGL4: Config updated")
		end
		configCache.lastUpdate = spGetTimer()
	end
end

function widget:Update(dt)
	if autoupdate then
		checkConfigUpdates()
	end

	updateProjectileDistortions()
end

------------------------------- Drawing all the distortions ---------------------------------

-- draws one shape group, setting its uniforms only when it has instances
local function drawDistortionGroup(attachedToUnit, pointBeamCone, vbo, projectileVBO)
	if vbo.usedElements > 0 or (projectileVBO and projectileVBO.usedElements > 0) then
		deferredDistortionShader:SetUniformFloat("attachedtounitID", attachedToUnit)
		deferredDistortionShader:SetUniformFloat("pointbeamcone", pointBeamCone)
		vbo:draw()
		if projectileVBO then
			projectileVBO:draw()
		end
	end
end

local function DrawDistortionFunction2() -- For render-to-texture
	-- Set is as black with zero alpha
	glClear(GL.COLOR_BUFFER_BIT, 0.0, 0.0, 0.0, 0.0)

	if shaderConfig.UNIFORMSBUFFERCOPY then
		local copyApi = WG.api_unitbufferuniform_copy
		local UniformsBufferCopy = copyApi and copyApi.GetUnitUniformBufferCopy()
		if not UniformsBufferCopy then
			spEcho("DistortionGL4: UniformsBufferCopy not found")
			return
		end

		UniformsBufferCopy:BindBufferRange(4)
	end

	-- only the samplers the distortion shaders read
	glTexture(0, "$map_gbuffer_zvaltex")
	glTexture(1, "$model_gbuffer_zvaltex")
	glTexture(2, noisetex3dcube)

	deferredDistortionShader:Activate()
	deferredDistortionShader:SetUniformFloat("windXZ", windX, windZ)

	-- Fixed worldpos distortions, cursors, projectiles, world distortions
	drawDistortionGroup(0, 0, pointDistortionVBO, projectilePointDistortionVBO)
	drawDistortionGroup(0, 1, beamDistortionVBO, projectileBeamDistortionVBO)
	drawDistortionGroup(0, 2, coneDistortionVBO, projectileConeDistortionVBO)

	-- Unit Attached Distortions
	drawDistortionGroup(1, 0, unitPointDistortionVBO)
	drawDistortionGroup(1, 1, unitBeamDistortionVBO)
	drawDistortionGroup(1, 2, unitConeDistortionVBO)

	deferredDistortionShader:Deactivate()

	glTexture(0, false)
	glTexture(1, false) -- unit 2 holds a 3D texture, which gl.Texture never enables
end

-- local tf = Spring.GetTimerMicros()
function widget:DrawWorld() -- We are drawing in world space, probably a bad idea but hey
	--local t0 = Spring.GetTimerMicros()
	--if true then return end
	if skipdraw then
		return
	end
	if autoupdate then
		deferredDistortionShader = LuaShader.CheckShaderUpdates(distortionShaderSourceCache, 0)
			or deferredDistortionShader
	end

	local hasAtLeastOneDistortion = pointDistortionVBO.usedElements > 0
		or beamDistortionVBO.usedElements > 0
		or coneDistortionVBO.usedElements > 0
		or unitPointDistortionVBO.usedElements > 0
		or unitBeamDistortionVBO.usedElements > 0
		or unitConeDistortionVBO.usedElements > 0
		or projectilePointDistortionVBO.usedElements > 0
		or projectileBeamDistortionVBO.usedElements > 0
		or projectileConeDistortionVBO.usedElements > 0

	if not hasAtLeastOneDistortion then
		return
	end

	if skipCombineWhenEmpty and gl.CreateQuery and gl.QueryCounter then -- gl.QueryCounter marks the engine with non-blocking gl.GetQuery
		if not distortionSampleQueries then
			local queries, created = {}, true
			for i = 1, distortionQueryCount do
				queries[i] = gl.CreateQuery() -- GL_SAMPLES_PASSED, available on every engine
				created = created and queries[i] ~= nil
			end
			distortionSampleQueries = created and queries or false
		end
	end

	-- both passes run without culling, depth test or depth writes
	glCulling(false)
	glDepthTest(false)
	glDepthMask(false)
	-- So we are gonna multiply each effect with its own alpha, and then add them together on the destination
	-- This means we also will be ignoring the destination alpha channel.
	-- The default blending function is GL_FUNC_ADD
	glBlending(GL.SRC_ALPHA, GL.ONE)

	if distortionSampleQueries then
		local queryFrame = distortionQueryFrame
		if queryFrame >= distortionQueryCount - 1 then
			-- the oldest query of the ring, read without waiting; while it is still pending keep the previous decision
			local samples = glGetQuery(distortionSampleQueries[(queryFrame + 1) % distortionQueryCount + 1], false)
			if samples ~= nil then
				distortionHadSamples = samples > 0
			end
		end
		glRunQuery(
			distortionSampleQueries[queryFrame % distortionQueryCount + 1],
			glRenderToTexture,
			DistortionTexture,
			DrawDistortionFunction2
		)
		distortionQueryFrame = queryFrame + 1
	else
		glRenderToTexture(DistortionTexture, DrawDistortionFunction2)
	end

	glBlending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	local forceCombine = forceCombineFrames > 0
	if forceCombine then
		forceCombineFrames = forceCombineFrames - 1
	end
	if not (distortionHadSamples or forceCombine) then
		-- nothing was drawn into the distortion texture last frame: no screen copy, no combine
		glCulling(GL.BACK)
		glDepthTest(true)
		return
	end

	tracy.ZoneBeginN("CopyToTexture")
	-- Blend the distortion:
	glCopyToTexture(ScreenCopy, 0, 0, vpx, vpy, vsx, vsy)
	tracy.ZoneEnd()

	tracy.ZoneBeginN("CombineDistortion")
	-- Combine the distortion with the scene:
	if autoupdate then
		screenDistortionShader = LuaShader.CheckShaderUpdates(screenDistortionShaderSourceCache, 0)
			or screenDistortionShader
	end

	glTexture(0, ScreenCopy)
	glTexture(1, DistortionTexture)
	screenDistortionShader:Activate()
	screenDistortionShader:SetUniformFloat("inverseScreenResolution", invVsx, invVsy)
	screenDistortionShader:SetUniformFloat("distortionOverallStrength", intensityMultiplier)
	fullScreenQuadVAO:DrawArrays(GL.TRIANGLES)
	screenDistortionShader:Deactivate()
	glTexture(0, false)
	glTexture(1, false)
	tracy.ZoneEnd()

	glDepthTest(true)
	--local t1 = 	Spring.GetTimerMicros()
	--if (Spring.GetDrawFrame() % 50 == 0 ) then
	--	local dt =  Spring.DiffTimers(t1,t0)
	--	spEcho("Deltat is ", dt,'us, so total load should be', dt * Spring.GetFPS() / 10 ,'%')
	--	spEcho("epoch is ", Spring.DiffTimers(t1,tf))
	--end
end

if autoupdate then
	function widget:DrawScreen()
		--spEcho("DrawScreen", deferredDistortionShader.DrawPrintf)
		if deferredDistortionShader.DrawPrintf then
			deferredDistortionShader.DrawPrintf(0)
		end
	end
end

local function distortionGL4statsCmd(_, line)
	spEcho(
		stringFormat(
			"distortionGL4Stats Total = %d , (PBC=%d,%d,%d), (unitPBC=%d,%d,%d), (projPBC=%d,%d,%d)",
			numAddDistortions,
			pointDistortionVBO.usedElements,
			beamDistortionVBO.usedElements,
			coneDistortionVBO.usedElements,
			unitPointDistortionVBO.usedElements,
			unitBeamDistortionVBO.usedElements,
			unitConeDistortionVBO.usedElements,
			projectilePointDistortionVBO.usedElements,
			projectileBeamDistortionVBO.usedElements,
			projectileConeDistortionVBO.usedElements
		)
	)
	return true
end

local function distortionGL4skipdrawCmd(_, line)
	skipdraw = not skipdraw
	spEcho("Deferred Rendering GL4 skipdraw set to", skipdraw)
	return true
end

function widget:Initialize()
	widgetHandler:AddAction("distortionGL4stats", distortionGL4statsCmd, nil, "t")
	widgetHandler:AddAction("distortionGL4skipdraw", distortionGL4skipdrawCmd, nil, "t")

	BAR.Debug.TraceEcho("Initialize distortionGL4")
	if
		spGetConfigString("AllowDeferredMapRendering") == "0"
		or spGetConfigString("AllowDeferredModelRendering") == "0"
	then
		spEcho(
			"Distortion GL4  requires  AllowDeferredMapRendering and AllowDeferredModelRendering to be enabled in springsettings.cfg!"
		)
		widgetHandler:RemoveWidget()
		return
	end
	if not LoadDistortionConfig() then
		widgetHandler:RemoveWidget()
		return
	end

	if initGL4() == false then
		return
	end

	local success, mapinfo = pcall(VFS.Include, "mapinfo.lua") -- load mapinfo.lua confs

	if WG.unittrackerapi and WG.unittrackerapi.visibleUnits then
		widget:VisibleUnitsChanged(WG.unittrackerapi.visibleUnits, nil)
	end

	for _, featureID in ipairs(spGetAllFeatures()) do
		widget:FeatureCreated(featureID)
	end

	WG.distortionsgl4 = {}
	WG.distortionsgl4.AddDistortion = AddDistortion
	WG.distortionsgl4.RemoveDistortion = RemoveDistortion
	WG.distortionsgl4.GetDistortionVBO = GetDistortionVBO

	WG.distortionsgl4.IntensityMultiplier = function(value)
		intensityMultiplier = value
	end
	WG.distortionsgl4.RadiusMultiplier = function() end -- never had an effect, kept for user widgets

	widgetHandler:RegisterGlobal("AddDistortion", WG.distortionsgl4.AddDistortion)
	widgetHandler:RegisterGlobal("RemoveDistortion", WG.distortionsgl4.RemoveDistortion)
	widgetHandler:RegisterGlobal("GetDistortionVBO", WG.distortionsgl4.GetDistortionVBO)
end

function widget:UnitScriptDistortion(unitID, unitDefID, distortionIndex, param)
	UnitScriptDistortion(unitID, unitDefID, distortionIndex, param)
end
--------------------------- Ingame Configurables -------------------

function widget:GetConfigData(_) -- Called by RemoveWidget
	local savedTable = {
		intensityMultiplier = intensityMultiplier,
	}
	return savedTable
end

function widget:SetConfigData(data) -- Called on load (and config change), just before Initialize!
	if data.intensityMultiplier ~= nil then
		intensityMultiplier = data.intensityMultiplier
	end
end

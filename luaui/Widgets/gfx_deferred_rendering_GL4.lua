--------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Deferred rendering GL4",
		version = 4,
		desc = "Collects and renders cone, point and beam lights",
		author = "Beherith",
		date = "2022.06.10",
		license = "GNU GPL v2",
		layer = -99999990,
		enabled = true,
		depends = { "gl4" },
	}
end

-- Localized functions for performance
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathRandom = math.random
local mathCeil = math.ceil
local mathSqrt = math.sqrt
local mathPow = math.pow

-- Localized string functions
local stringFind = string.find
local stringFormat = string.format
local stringLower = string.lower

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame
local spEcho = Spring.Echo
local spGetSpectatingState = Spring.GetSpectatingState
local spGetPlayerList = Spring.GetPlayerList
local spGetTeamColor = Spring.GetTeamColor
local spGetPlayerInfo = Spring.GetPlayerInfo
local spIsUnitAllied = Spring.IsUnitAllied
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPieceMap = Spring.GetUnitPieceMap
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetModKeyState = Spring.GetModKeyState
local spGetCameraPosition = Spring.GetCameraPosition
local spGetCameraDirection = Spring.GetCameraDirection
local spGetConfigInt = Spring.GetConfigInt
local spSetSunLighting = Spring.SetSunLighting
local spGetAllFeatures = Spring.GetAllFeatures
local spGetFeatureDefID = Spring.GetFeatureDefID
local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetUnitHeight = Spring.GetUnitHeight
local spGetUnitRadius = Spring.GetUnitRadius
local spGetUnitLosState = Spring.GetUnitLosState
local spDiffTimers = Spring.DiffTimers
local spGetTimer = Spring.GetTimer
local spGetTimerMicros = Spring.GetTimerMicros
local spGetConfigString = Spring.GetConfigString

-------------------------------- Notes, TODO ----------------------------------
do
	-- GL4 notes:
	-- A spot light is a sphere?
	-- A cone light is a cone
	-- A beam light is a box
	-- all prims should be back-face only rendered!

	-- Full documentation:
	-- https://docs.google.com/document/d/16mvYJX8WJ8cNjGe_3zhrymTOzPoSkFprr78i_vpH7yA/edit#

	-- Separate VBO's for spheres, cones, beams
	-- no geometry shader for now, its kinda pointless, might change my mind later

	-- Sources of light
	-- Projectiles
	-- beamlasers
	-- might get away with not updating their pos each frame?
	-- probably not, due to continuous lasers like beamer turret (though that one may be spawned every frame...)
	-- TODO: beamttl needs to be fixes, as we are way over spamming these, with up to 3 lights per beam
	-- lightning
	-- TODO: see if the multi-spawn
	-- plasma balls
	-- these are actually easy to sim, but might not be worth it, not simmed
	-- missiles
	-- unsimable, must be queried
	-- rockets
	-- hard to sim
	-- gibs
	-- hard to sim
	-- Explosions
	-- actually spawn once, reasonably easy (separate vbotable for them?)
	-- always spherical, should be able to override a param with them
	--
	-- mapdefined lights
	-- animating them might be a challenge
	-- headlights
	-- would rock, needs their own vbo for position maybe?
	-- or just extend
	-- piecelights
	-- for thrusters, would be truly epic!
	-- fusion lights

	-- Notes on self-point lights:
	-- these are probably best billboarded, then depth tested!

	-- would be nice to have:
	-- full map-level dense atmosphere
	-- explosions should kick up dust
	-- simulate wind and other movements
	-- at a rez of 32 elmos, dsd would need:
	-- 256*256*16 voxels (1 million?) yeesh

	-- Features are not light-attachable at the moment, and shouldn't be as they are immobile, use global lights

	-- preliminary perf:
	-- yeah raymarch is expensive!

	--TODO:
	-- XX Reload config
	-- XX Fix initialize
	-- XX convert config to dicts
	-- XX load config to tale on init
	-- XX noupload pass
	-- reload shaderconfig
	-- cursorlight
	-- ally and own, click sensitive!
	-- XX light types should know their vbo?
	-- this one is much harder than expected
	-- XX initialize config dicts -- DONE
	-- XX rework dicts -- DONE
	-- XX unitdefidpiecemapcache -- DONE
	-- Draw pre-water?
	-- optimizations:
	-- XX only upload dirty VBOs
	-- Smaller, single channel noise texture
	-- XX Beam lights double length for projectiles!
	-- Some falloff issues result in a bit of overdraw
	-- allow for customizable attenuation
	-- XX list type configs for events
	-- Handle playerchanged -- hasn't crashed yet :P
	-- clear every goddamned unit light and buffer
	-- FIX SSAO widget for day-night cycle changes - done!
end

local cursorLights
local cursorLightHeight = 35
local cursorLightParams = {
	lightType = "point", -- or cone or beam
	pieceName = nil, -- optional
	lightConfig = {
		posx = 0,
		posy = 0,
		posz = 0,
		radius = 350, -- (radius is set elsewhere)
		r = 1,
		g = 1,
		b = 1,
		a = 0.1, -- (alpha is set elsewhere)
		color2r = 0,
		color2g = 0,
		color2b = 0,
		colortime = 0, -- point lights only, colortime in seconds for unit-attache
		modelfactor = 0.3,
		specular = 0.7,
		scattering = 0,
		lensflare = 0,
		lifetime = 0,
		sustain = 0,
		selfshadowing = 0,
	},
}

local cursorLightAlpha = 0.5
local cursorLightRadius = 0.85
local cursorLightSelfShadowing = false

-- This is for the player himself!
local showPlayerCursorLight = false

local playerCursorLightRadius = 1
local playerCursorLightBrightness = 1
local playerCursorLightParams = {
	lightType = "point", -- or cone or beam
	pieceName = nil, -- optional
	lightConfig = {
		posx = 0,
		posy = 0,
		posz = 0,
		radius = 250,
		r = 1,
		g = 0.8,
		b = 0.6,
		a = 0.1, -- (alpha is set elsewhere)
		color2r = 0,
		color2g = 0,
		color2b = 0,
		colortime = 0, -- point lights only, colortime in seconds for unit-attache
		modelfactor = 0.3,
		specular = 0.4,
		scattering = 0,
		lensflare = 0,
		lifetime = 0,
		sustain = 0,
		selfshadowing = 8,
	},
}

local teamColors = {}
local function loadPlayerColor(playerID)
	local _, _, isSpec, teamID = spGetPlayerInfo(playerID, false)
	if isSpec then
		teamColors[playerID] = { 1, 1, 1 }
	else
		local r, g, b = spGetTeamColor(teamID)
		if r then
			teamColors[playerID] = { r, g, b }
		end
	end
end
local function loadTeamColors()
	local playerList = spGetPlayerList()
	for i = 1, #playerList do
		loadPlayerColor(playerList[i])
	end
end
loadTeamColors()

----------------------------- Localize for optimization ------------------------------------

-- Localized GL functions
local glBlending = gl.Blending
local glTexture = gl.Texture
local glCulling = gl.Culling
local glDepthTest = gl.DepthTest
local glDepthMask = gl.DepthMask
local glColor = gl.Color
local glPushMatrix = gl.PushMatrix
local glPopMatrix = gl.PopMatrix
local glTranslate = gl.Translate
local glBillboard = gl.Billboard
local glRect = gl.Rect

-- Localized GL constants
local GL_BACK = GL.BACK
local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_ONE = GL.ONE
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

-- Strong:
local spGetProjectilePosition = Spring.GetProjectilePosition
local spGetProjectileVelocity = Spring.GetProjectileVelocity
local spGetProjectileType = Spring.GetProjectileType
local spGetProjectileDefID = Spring.GetProjectileDefID
local spGetGroundHeight = Spring.GetGroundHeight
local spIsSphereInView = Spring.IsSphereInView
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitIsDead = Spring.GetUnitIsDead
local spValidUnitID = Spring.ValidUnitID

-- Weak:
local spIsGUIHidden = Spring.IsGUIHidden

local math_max = mathMax
local math_ceil = mathCeil

local unitName = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
end

---------------------------------------------------------------------------------
--Light falloff functions: http://gamedev.stackexchange.com/questions/56897/glsl-light-attenuation-color-and-intensity-formula

------------------------------ Light and Shader configurations ------------------

local enableProjectileLightFlares = false -- set to true to show lens flare textures on projectile lights
local largeExplosionLightRadius = 1800
local largeExplosionLightLimit = 10

local unitDefLights
local featureDefLights
local unitEventLights -- Table of lights per unitDefID
local muzzleFlashLights -- one light per weaponDefID
local projectileDefLights -- one light per weaponDefID
local explosionLights -- one light per weaponDefID
local gibLight -- one light for all pieceprojectiles

local isSinglePlayer = BAR.Utilities.Gametype.IsSinglePlayer()

local shaderConfig = {
	MIERAYLEIGHRATIO = 0.1, -- The ratio of Rayleigh scattering to Mie scattering
	RAYMARCHSTEPS = 4, -- must be at least one, this one one of the main quality parameters
	USE3DNOISE = 1, -- dont touch this
	SURFACECOLORMODULATION = 0.05, -- This specifies how much the lit surfaces color affects direct light blending, 0 is does not effect it, 1.0 is full effect
	BLEEDFACTOR = 0.15, -- How much oversaturated color channels will bleed into other color channels.
	VOIDWATER = gl.GetMapRendering("voidWater") and 1 or 0,
	SCREENSPACESHADOWS = 1, -- set to nil to disable completely
	DEPTH_CLIP01 = (Platform.glSupportClipSpaceControl and "1" or "0"),
	USEQUATERNIONS = Engine.FeatureSupport.transformsInGL4 and "1" or "0",
}

local radiusMultiplier = 1.0
local intensityMultiplier = 1.0
local screenSpaceShadows = 2

local gpu = require("luaui/Include/gpu")
local isPotatoGpu = false
local gpuMem = (Platform.gpuMemorySize and Platform.gpuMemorySize or 1000) / 1000
if Platform ~= nil and Platform.gpuVendor == "Intel" then
	isPotatoGpu = true
end
if gpuMem and gpuMem > 0 and gpuMem < 1800 then
	isPotatoGpu = true
end
if isPotatoGpu then
	screenSpaceShadows = 0
elseif gpuMem and gpuMem > 0 and gpuMem < 5000 then
	screenSpaceShadows = 1
end
-- AMD drivers time out on heavy overdraw with MSAA above x2
if gpu.isAMD and Spring.GetConfigInt("MSAALevel", 0) > 2 then
	largeExplosionLightLimit = 4
end

-- the 3d noise texture used for this shader
local noisetex3dcube = "LuaUI/images/noisetextures/noise64_cube_3.dds"
local blueNoise2D = "LuaUI/images/noisetextures/blue_noise_64.tga"

--[[
local examplePointLight = {
	lightType = 'point',
	pieceName = nil,
	alwaysVisible = true,
	posx = 0, posy = 0, posz = 0, radius = 0,
	r = 1, g = 1, b = 1, a = 1,
	color2r = 1, color2g = 1, color2b = 1, colortime = 15, -- point lights only, colortime in seconds for unit-attached
	dirx = 0, diry = 0, dirz = 1, theta = 0.5,  -- cone lights only, specify direction and half-angle in radians
	pos2x = 100, pos2y = 100, pos2z = 100, -- beam lights only, specifies the endpoint of the beam
	modelfactor = 1, specular = 1, scattering = 1, lensflare = 1,
	lifetime = 0, sustain = 1, 	selfshadowing = 0
}
]]
--

------------------------------ Debug switches ------------------------------
local autoupdate = false
local debugproj = false
local addrandomlights = false
local skipdraw = false
------------------------------ Data structures and management variables ------------

-- These will contain 'global' type lights, ones that dont get updated every frame
---@type InstanceVBOTable?
local pointLightVBO
---@type InstanceVBOTable?
local coneLightVBO
---@type InstanceVBOTable?
local beamLightVBO
---Table of the above 3, keyed by light type, {point = pointLightVBO, ...}
---@type table<lightVBOType, InstanceVBOTable?>
local lightVBOMap

-- These contain the unitdef defined, cob-instanced and unit event based lights
---@type InstanceVBOTable?
local unitPointLightVBO
---@type InstanceVBOTable?
local unitConeLightVBO
---@type InstanceVBOTable?
local unitBeamLightVBO
---Table of the above 3, keyed by light type, {point = unitPointLightVBO, ...}
---@type table<lightVBOType, InstanceVBOTable?>
local unitLightVBOMap

local unitAttachedLights = {} -- this is a table mapping unitID's to all their attached instanceIDs and vbos
--{unitID = { instanceID = targetVBO, ... }}
local visibleUnits = {} -- this is a proxy for the widget callins, used to ensure we dont add unitscriptlights to units that are not visible

-- these will be separate, as they need per-frame updates!
---@type InstanceVBOTable?
local projectilePointLightVBO -- for plasma balls
---@type InstanceVBOTable?
local projectileBeamLightVBO -- for lasers
---@type InstanceVBOTable?
local projectileConeLightVBO -- for rockets
---Table of the above three, keyed by light shape.
---@type table<lightVBOType, InstanceVBOTable?>
local projectileLightVBOMap

---@type InstanceVBOTable?
local cursorPointLightVBO -- this will contain ally and player cursor lights
---@type InstanceVBOTable?
local predictivePointLightVBO -- dedicated VBO for gadget-fed predictive nano lights
local engineNano = {
	---@type InstanceVBOTable?
	vbo = nil,
	batchCount = 0,
	spawnCount = 0,
	acceptedSpawnCount = 0,
	sampleRejectedCount = 0,
	frameCapRejectedCount = 0,
	activeCapRejectedCount = 0,
	offscreenCapRejectedCount = 0,
	activePeak = 0,
	expiryCount = 0,
	appendUploadCount = 0,
	correctionUploadCount = 0,
	updateCount = 0,
	removeCount = 0,
	spawnFrame = -1,
	spawnsThisFrame = 0,
	offscreenSpawnsThisFrame = 0,
	offscreenActive = 0,
	offscreenByID = {},
	expiryByFrame = {},
	expiryFrameByID = {},
	eventStride = 13,
	spawnEvent = 1,
	updateEvent = 2,
	removeEvent = 3,
	resetEvent = 4,
	radius = 33,
	alpha = 0.05,
	lifetimeMult = 1,
	minLifetime = 14,
	maxLifetime = 96,
	maxSpawnsPerFrame = 48,
	maxOffscreenSpawnsPerFrame = 12,
	maxActive = 768,
	maxOffscreenActive = 192,
}

local lightRemoveQueue = {} -- stores lights that have expired life {gameframe = {lightIDs ... }}
local largeExplosionLightIDs = {} -- oldest first
local largeExplosionLightFrames = {} -- spawn frames

local unitDefPeiceMapCache = {} -- maps unitDefID to piecemap

local lightParamTableSize = 29
local lightCacheTable = {} -- this is a reusable table cache for saving memory later on
for i = 1, lightParamTableSize do
	lightCacheTable[i] = 0
end
local pieceIndexPos = 25
local spawnFramePos = 17
lightCacheTable[13] = 1 --modelfactor_specular_scattering_lensflare
lightCacheTable[14] = 1
lightCacheTable[15] = 1
lightCacheTable[16] = 1

local lightParamKeyOrder =
	{ -- This table is a 'quick-ish' way of building the lua array from human-readable light parameters
		posx = 1,
		posy = 2,
		posz = 3,
		radius = 4,
		r = 9,
		g = 10,
		b = 11,
		a = 12,
		dirx = 5,
		diry = 6,
		dirz = 7,
		theta = 8, -- specify direction and half-angle in radians
		pos2x = 5,
		pos2y = 6,
		pos2z = 7, -- beam lights only, specifies the endpoint of the beam
		modelfactor = 13,
		specular = 14,
		scattering = 15,
		lensflare = 16,
		lifetime = 18,
		sustain = 19,
		selfshadowing = 20, -- selfshadowing unused

		-- NOTE THERE ARE 4 MORE UNUSED SLOTS HERE RESERVED FOR FUTURE USE! -- Nope, beherith ate these like a greedy boy
		color2r = 21,
		color2g = 22,
		color2b = 23,
		colortime = 24, -- point lights only, colortime in seconds for unit-attached
	}

local autoLightInstanceID = 128000 -- as MAX_PROJECTILES = 128000, so they get unique ones

local gameFrame = 0

local trackedProjectiles = {} -- used for finding out which projectiles can be culled {projectileID = updateFrame, ...}
local trackedProjectileTypes = {} -- we have to track the types [point, light, cone] of projectile lights for efficient updates
local projectileSeen = {} -- projectileID to the projectile check that found it visible and readable
local projectileCheck = 0
local projectileViewChanged = false -- what we may read can change without a sim frame
local lastGameFrame = -2

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

local uploadAllElements = InstanceVBOTable.uploadAllElements
local uploadElementRange = InstanceVBOTable.uploadElementRange
local popElementInstance = InstanceVBOTable.popElementInstance
local pushElementInstance = InstanceVBOTable.pushElementInstance

local deferredLightShader = nil

local shaderSourceCache = {
	shaderName = "Deferred Lights GL4",
	vssrcpath = "LuaUI/Shaders/deferred_lights_gl4.vert.glsl",
	fssrcpath = "LuaUI/Shaders/deferred_lights_gl4.frag.glsl",
	shaderConfig = shaderConfig,
	uniformInt = {
		mapDepths = 0,
		modelDepths = 1,
		mapNormals = 2,
		modelNormals = 3,
		--mapExtra = 4,
		--modelExtra = 5,
		mapDiffuse = 6,
		modelDiffuse = 7,
		noise3DCube = 8,
		blueNoise = 9,
		--heightmapTex = 9,
		--mapnormalsTex = 10,
		screenSpaceShadows = 16,
	},
	uniformFloat = {
		pointbeamcone = 0,
		--fadeDistance = 3000,
		attachedtounitID = 0,
		nightFactor = 1.0,
		windX = 0.0,
		windZ = 0.0,
		radiusMultiplier = 1.0,
		intensityMultiplier = 1.0,
	},
}
local testprojlighttable = {
	0,
	16,
	0,
	200, --pos + radius
	0.25,
	0.25,
	0.125,
	5, -- color2, colortime
	1.0,
	1.0,
	0.5,
	0.5, -- RGBA
	0.1,
	1,
	0.25,
	1, -- modelfactor_specular_scattering_lensflare
	0,
	0,
	200,
	0, -- spawnframe, lifetime (frames), sustain (frames), selfshadowing
	0,
	0,
	0,
	0, -- color2
	0, -- pieceIndex
	0,
	0,
	0,
	0, -- instData always 0!
}
local numAddLights = 0 -- how many times AddLight was called

local spec = spGetSpectatingState()

---------------------- INITIALIZATION FUNCTIONS ----------------------------------

local function goodbye(reason)
	spEcho("Deferred Lights GL4 exiting:", reason)
	widgetHandler:RemoveWidget()
end

---Builds one light instance buffer and attaches its VAO.
---@return InstanceVBOTable? instanceTable `nil` when the buffer could not be created.
local function createLightInstanceVBO(vboLayout, vertexVBO, numVertices, indexVBO, VBOname, unitIDattribID, initialSize)
	local targetLightVBO = InstanceVBOTable.makeInstanceVBOTable(vboLayout, initialSize or 16, VBOname, unitIDattribID)
	if vertexVBO == nil or targetLightVBO == nil then
		goodbye("Failed to make " .. VBOname)
	end
	targetLightVBO.vertexVBO = vertexVBO
	targetLightVBO.numVertices = numVertices
	targetLightVBO.indexVBO = indexVBO
	targetLightVBO.VAO =
		InstanceVBOTable.makeVAOandAttach(targetLightVBO.vertexVBO, targetLightVBO.instanceVBO, targetLightVBO.indexVBO)
	return targetLightVBO
end

local function initGL4()
	deferredLightShader = LuaShader.CheckShaderUpdates(shaderSourceCache, 0)
	if not deferredLightShader then
		goodbye("Failed to compile Deferred Lights GL4 shader")
		return false
	end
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
		{ id = 5, name = "lightcolor", size = 4 },
		-- this is light color rgba for all
		{ id = 6, name = "modelfactor_specular_scattering_lensflare", size = 4 },
		{ id = 7, name = "otherparams", size = 4 },
		-- Otherparams must be spawnframe, dieframe
		{ id = 8, name = "color2", size = 4 },
		{ id = 9, name = "pieceIndex", size = 1, type = GL.UNSIGNED_INT },
		{ id = 10, name = "instData", size = 4, type = GL.UNSIGNED_INT },
	}

	local pointVBO, _, pointIndexVBO, _ = InstanceVBOTable.makeSphereVBO(8, 4, 1)
	pointLightVBO = createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Point Light VBO", nil, 256)
	unitPointLightVBO = createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Unit Point Light VBO", 10)
	cursorPointLightVBO = createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Cursor Point Light VBO")
	predictivePointLightVBO =
		createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Predictive Point Light VBO")
	if Engine.FeatureSupport.nanoParticleUpdateCallin then
		engineNano.vbo = createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Engine Nano Point Light VBO")
	end
	projectilePointLightVBO =
		createLightInstanceVBO(vboLayout, pointVBO, nil, pointIndexVBO, "Projectile Point Light VBO")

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

	coneLightVBO = createLightInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Cone Light VBO")
	unitConeLightVBO =
		createLightInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Unit Cone Light VBO", 10)
	projectileConeLightVBO =
		createLightInstanceVBO(vboLayout, coneVBO, numConeVertices, meshIndexVBO, "Projectile Cone Light VBO")

	beamLightVBO = createLightInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Beam Light VBO")
	unitBeamLightVBO =
		createLightInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Unit Beam Light VBO", 10)
	projectileBeamLightVBO =
		createLightInstanceVBO(vboLayout, beamVBO, numBeamVertices, meshIndexVBO, "Projectile Beam Light VBO")

	projectileLightVBOMap =
		{ point = projectilePointLightVBO, beam = projectileBeamLightVBO, cone = projectileConeLightVBO }
	unitLightVBOMap = { point = unitPointLightVBO, beam = unitBeamLightVBO, cone = unitConeLightVBO }
	lightVBOMap = { point = pointLightVBO, beam = beamLightVBO, cone = coneLightVBO }
	return pointLightVBO and unitPointLightVBO and coneLightVBO and beamLightVBO
end

---InitializeLight(lightTable, unitID)
---Takes a light definition table, and tries to check whether its already been initialized, if not, it inits it in-place
---@param lightTable table
---@param unitID UnitID
local function InitializeLight(lightTable, unitID)
	if not lightTable.initComplete then -- late init
		-- do the table to flattable conversion, if it doesn't exist yet
		if not lightTable.lightParamTable then -- perform correct init
			local lightparams = {}
			for i = 1, lightParamTableSize do
				lightparams[i] = 0
			end
			if lightTable.lightConfig == nil then
				BAR.Debug.TraceFullEcho()
			end
			for paramname, tablepos in pairs(lightParamKeyOrder) do
				lightparams[tablepos] = lightTable.lightConfig[paramname] or lightparams[tablepos]
			end
			lightparams[lightParamKeyOrder.radius] = lightparams[lightParamKeyOrder.radius]
			lightparams[lightParamKeyOrder.a] = lightparams[lightParamKeyOrder.a]
			lightparams[lightParamKeyOrder.lifetime] = mathFloor(lightparams[lightParamKeyOrder.lifetime])
			lightTable.lightParamTable = lightparams
			lightTable.lightConfig = nil -- never used again after initialization
		end

		if unitID then
			local unitDefID = spGetUnitDefID(unitID)
			if unitDefID and not unitDefPeiceMapCache[unitDefID] then
				unitDefPeiceMapCache[unitDefID] = spGetUnitPieceMap(unitID)
			end
			local pieceMap = unitDefPeiceMapCache[unitDefID]

			if pieceMap == nil or unitDefID == nil then
				return false
				--Spring.Debug.TraceFullEcho(nil,nil,nil,"InitializeLight, pieceMap == nil")
			end

			if pieceMap[lightTable.pieceName] then -- if its not a real piece, it will default to the model worldpos!
				lightTable.pieceIndex = pieceMap[lightTable.pieceName]
				lightTable.lightParamTable[pieceIndexPos] = lightTable.pieceIndex
			end
			--spEcho(lightname, lightParams.pieceName, pieceMap[lightParams.pieceName])
		end

		lightTable.initComplete = true
	end
	return true
end
InitializeLight(cursorLightParams)
InitializeLight(playerCursorLightParams)

--------------------------------------------------------------------------------

---calcLightExpiry(targetVBO, lightParamTable, instanceID)
---Calculates the gameframe that a light might expire at, and if it will, then it places it into the removal queue
local function calcLightExpiry(targetVBO, lightParamTable, instanceID)
	if lightParamTable[18] <= 0 then -- LifeTime less than 0 means never expires
		return nil
	end
	local deathtime = math_ceil(lightParamTable[17] + lightParamTable[18])
	if lightRemoveQueue[deathtime] == nil then
		lightRemoveQueue[deathtime] = {}
	end
	lightRemoveQueue[deathtime][instanceID] = targetVBO
	return deathtime
end

---AddLight(instanceID, unitID, pieceIndex, targetVBO, lightparams, noUpload)
---Note that instanceID can be nil if an auto-generated one is OK.
---If the light is not attached to a unit, and its lifetime is > 0, then it will be automatically added to the removal queue
---@param instanceID any usually nil, supply an existing instance ID if you want to update an existing light,
---@param unitID nil if worldpos, supply valid unitID if you want to attach it to something
---@param pieceIndex number if worldpos, supply valid piece index  if you want to attach it to something, 0 attaches to world offset
---@param targetVBO table specify which one you want it to
---@param lightparams table a valid table of light parameters
---@param noUpload bool true if it shouldn't be uploaded to gpu yet
---@return instanceID for future reuse
local function AddLight(instanceID, unitID, pieceIndex, targetVBO, lightparams, noUpload)
	if instanceID == nil then
		autoLightInstanceID = autoLightInstanceID + 1
		instanceID = autoLightInstanceID
	end
	-- Preserve spawnframe on push-updates so time-based animations (lifetime/sustain/colortime)
	-- don't get reset every time a light is updated in-place.
	local existingIndex = targetVBO.instanceIDtoIndex[instanceID]
	if existingIndex then
		lightparams[spawnFramePos] =
			targetVBO.instanceData[(existingIndex - 1) * targetVBO.instanceStep + spawnFramePos]
	else
		lightparams[spawnFramePos] = gameFrame
	end
	lightparams[pieceIndexPos] = pieceIndex or 0
	--tracy.ZoneBeginN("pushElementInstance")
	instanceID = pushElementInstance(targetVBO, lightparams, instanceID, true, noUpload, unitID)
	--tracy.ZoneEnd()
	if lightparams[18] > 0 then
		calcLightExpiry(targetVBO, lightparams, instanceID) -- This will add lights that have >0 lifetime to the removal queue
	end
	if unitID then
		if unitAttachedLights[unitID] == nil then
			unitAttachedLights[unitID] = { [instanceID] = targetVBO }
		else
			unitAttachedLights[unitID][instanceID] = targetVBO
		end
	end
	numAddLights = numAddLights + 1
	return instanceID
end

function engineNano.equalizeColor(r, g, b)
	local luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
	if luma < 0.001 then
		return r, g, b
	end
	r, g, b = r * 0.55 / luma, g * 0.55 / luma, b * 0.55 / luma
	local maxChannel = mathMax(r, mathMax(g, b))
	if maxChannel > 1 then
		r, g, b = r / maxChannel, g / maxChannel, b / maxChannel
	end
	return r, g, b
end

function engineNano.spawn(instanceID, x, y, z, vx, vy, vz, remainingLife, r, g, b, frame, isVisible)
	if remainingLife < 1 then
		return
	end
	r, g, b = engineNano.equalizeColor(r, g, b)
	local lifetime = mathFloor(remainingLife * engineNano.lifetimeMult + 0.5)
	lifetime = mathMin(engineNano.maxLifetime, mathMax(engineNano.minLifetime, lifetime))
	local params = lightCacheTable
	params[1], params[2], params[3], params[4] = x, y, z, engineNano.radius
	params[5], params[6], params[7], params[8] = vx, vy, vz, 1
	params[9], params[10], params[11], params[12] = r, g, b, engineNano.alpha
	params[13], params[14], params[15], params[16] = 0.35, 0.15, 0.20, 0
	params[17], params[18], params[19], params[20] = frame, lifetime, lifetime, 0
	params[21], params[22], params[23], params[24] = r, g, b, 0
	params[25], params[26], params[27], params[28], params[29] = 0, 0, 0, 0, 0
	pushElementInstance(engineNano.vbo, params, instanceID, true, true, nil)
	local expiryFrame = frame + lifetime
	local expiryQueue = engineNano.expiryByFrame[expiryFrame]
	if expiryQueue == nil then
		expiryQueue = {}
		engineNano.expiryByFrame[expiryFrame] = expiryQueue
	end
	expiryQueue[instanceID] = true
	engineNano.expiryFrameByID[instanceID] = expiryFrame
	if not isVisible then
		engineNano.offscreenByID[instanceID] = true
		engineNano.offscreenActive = engineNano.offscreenActive + 1
	end
	numAddLights = numAddLights + 1
end

function engineNano.update(instanceID, x, y, z, vx, vy, vz, remainingLife, r, g, b, frame)
	local instanceIndex = engineNano.vbo.instanceIDtoIndex[instanceID]
	if not instanceIndex then
		return
	end

	local base = (instanceIndex - 1) * engineNano.vbo.instanceStep
	local data = engineNano.vbo.instanceData
	data[base + 1], data[base + 2], data[base + 3] = x, y, z
	data[base + 5], data[base + 6], data[base + 7], data[base + 8] = vx, vy, vz, 1
	data[base + 17] = frame
	uploadElementRange(engineNano.vbo, instanceIndex - 1, instanceIndex)
	engineNano.correctionUploadCount = engineNano.correctionUploadCount + 1
end

if Engine.FeatureSupport.nanoParticleUpdateCallin then
	function widget:NanoParticleUpdate(events, eventCount, eventFrame)
		tracy.ZoneBeginN("W:DeferredNanoLights")
		local nano = engineNano
		if not nano.vbo then
			tracy.ZoneEnd()
			return
		end
		gameFrame = eventFrame
		nano.batchCount = nano.batchCount + 1
		if nano.spawnFrame ~= eventFrame then
			nano.spawnFrame = eventFrame
			nano.spawnsThisFrame = 0
			nano.offscreenSpawnsThisFrame = 0
		end
		eventCount = mathMin(eventCount, mathFloor(#events / nano.eventStride))
		local appendStart = nano.vbo.usedElements
		local offset = 1
		for _ = 1, eventCount do
			local operation = events[offset]
			local instanceID = events[offset + 1]
			if operation == nano.spawnEvent then
				nano.spawnCount = nano.spawnCount + 1
				local isVisible =
					spIsSphereInView(events[offset + 2], events[offset + 3], events[offset + 4], nano.radius)
				if
					not isVisible
					and (
						nano.offscreenSpawnsThisFrame >= nano.maxOffscreenSpawnsPerFrame
						or nano.offscreenActive >= nano.maxOffscreenActive
					)
				then
					nano.offscreenCapRejectedCount = nano.offscreenCapRejectedCount + 1
				elseif nano.spawnsThisFrame >= nano.maxSpawnsPerFrame then
					nano.frameCapRejectedCount = nano.frameCapRejectedCount + 1
				elseif nano.vbo.usedElements >= nano.maxActive then
					nano.activeCapRejectedCount = nano.activeCapRejectedCount + 1
				else
					nano.spawnsThisFrame = nano.spawnsThisFrame + 1
					if not isVisible then
						nano.offscreenSpawnsThisFrame = nano.offscreenSpawnsThisFrame + 1
					end
					nano.acceptedSpawnCount = nano.acceptedSpawnCount + 1
					nano.spawn(
						instanceID,
						events[offset + 2],
						events[offset + 3],
						events[offset + 4],
						events[offset + 5],
						events[offset + 6],
						events[offset + 7],
						events[offset + 8],
						events[offset + 9],
						events[offset + 10],
						events[offset + 11],
						eventFrame,
						isVisible
					)
					if nano.vbo.usedElements > nano.activePeak then
						nano.activePeak = nano.vbo.usedElements
					end
				end
			elseif operation == nano.updateEvent then
				nano.updateCount = nano.updateCount + 1
				nano.update(
					instanceID,
					events[offset + 2],
					events[offset + 3],
					events[offset + 4],
					events[offset + 5],
					events[offset + 6],
					events[offset + 7],
					events[offset + 8],
					events[offset + 9],
					events[offset + 10],
					events[offset + 11],
					eventFrame
				)
			elseif operation == nano.removeEvent then
				nano.removeCount = nano.removeCount + 1
				if nano.vbo.instanceIDtoIndex[instanceID] then
					popElementInstance(nano.vbo, instanceID, false)
					if nano.offscreenByID[instanceID] then
						nano.offscreenByID[instanceID] = nil
						nano.offscreenActive = nano.offscreenActive - 1
					end
					nano.expiryFrameByID[instanceID] = nil
				end
			elseif operation == nano.resetEvent then
				InstanceVBOTable.clearInstanceTable(nano.vbo)
				nano.expiryByFrame = {}
				nano.expiryFrameByID = {}
				nano.offscreenByID = {}
				nano.offscreenActive = 0
				appendStart = nano.vbo.usedElements
			end
			offset = offset + nano.eventStride
		end
		if nano.vbo.usedElements > appendStart then
			tracy.ZoneBeginN("W:DeferredNanoLights:AppendUpload")
			uploadElementRange(nano.vbo, appendStart, nano.vbo.usedElements)
			nano.appendUploadCount = nano.appendUploadCount + 1
			tracy.ZoneEnd()
		end
		tracy.ZoneEnd()
	end
end

---AddPointLight
---DEPRECATED Note that instanceID can be nil if an auto-generated one is OK.
---If the light is not attached to a unit, and its lifetime is > 0, then it will be automatically added to the removal queue
---@param instanceID any usually nil, supply an existing instance ID if you want to update an existing light,
---@param unitID nil if worldpos, supply valid unitID if you want to attach it to something
---@param pieceIndex nil if worldpos, supply valid piece index  if you want to attach it to something, 0 attaches to world offset
---@param targetVBO nil if you want to automatically add it to pointlightvbo/unitPointLightVBO, specify other if you do not
---@param px_or_table float position X or a valid table of parameters
---@param py float Y position of the light
---@param pz float Z position of the light
---@param radius float radius position of the light
---@param r float red color of the light (0-1), but can go higher
---@param g float green color of the light (0-1), but can go higher
---@param b float blue color of the light (0-1), but can go higher
---@param a float global brightness modifier of the light (0-1), but can go higher
---@param r2 float red secondary color of the light (0-1), but can go higher
---@param g2 float green secondary color of the light (0-1), but can go higher
---@param b2 float blue secondary color of the light (0-1), but can go higher
---@param colortime float time in seconds for the light to transition to secondary color. For unitlights, specify in frames the period you want
---@param modelfactor float how much more light gets applied to models vs terrain (default 1)
---@param specular float how strong specular highlights of this light are (default 1)
---@param scattering float how strong the atmospheric scattering effect is (default 1)
---@param lensflare float intensity of the lens flare effect( default 1)
---@param spawnframe float the gameframe the light was spawned in (for anims, in frames, default current game frame)
---@param lifetime float how many frames the light will live, with decreasing brightness
---@param sustain float how much sustain time the light will have at its original brightness (in game frames)
---@param selfshadowing int what further type of animation will be used (0 is default 1 is for screen space shadow)
---@return instanceID for future reuse
local function AddPointLight(
	instanceID,
	unitID,
	pieceIndex,
	targetVBO,
	px_or_table,
	py,
	pz,
	radius,
	r,
	g,
	b,
	a,
	r2,
	g2,
	b2,
	colortime,
	modelfactor,
	specular,
	scattering,
	lensflare,
	spawnframe,
	lifetime,
	sustain,
	selfshadowing
)
	if instanceID == nil then
		autoLightInstanceID = autoLightInstanceID + 1
		instanceID = autoLightInstanceID
	end
	--spEcho("AddPointLight",instanceID)
	local noUpload
	local lightparams
	if type(px_or_table) ~= "table" then
		lightparams = lightCacheTable
		lightparams[1] = px_or_table or 0
		lightparams[2] = py or 0
		lightparams[3] = pz or 0
		lightparams[4] = radius or 100
		lightparams[5] = r2 or 0
		lightparams[6] = g2 or 0
		lightparams[7] = b2 or 0
		lightparams[8] = colortime or 0

		lightparams[9] = r or 1
		lightparams[10] = g or 1
		lightparams[11] = b or 1
		lightparams[12] = a or 1

		lightparams[13] = modelfactor or 1
		lightparams[14] = specular or 1
		lightparams[15] = scattering or 1
		lightparams[16] = lensflare or 1

		lightparams[spawnFramePos] = spawnframe or gameFrame
		lightparams[18] = lifetime or 0
		lightparams[19] = sustain or 1
		lightparams[20] = selfshadowing or 0
		lightparams[21] = r2 or 0
		lightparams[22] = g2 or 0
		lightparams[23] = b2 or 0
		lightparams[24] = colortime or 0
		lightparams[pieceIndexPos] = pieceIndex or 0
	else
		lightparams = px_or_table
		lightparams[spawnFramePos] = gameFrame -- this might be problematic, as we will be modifying a table passed by reference!
		noUpload = py
	end
	if targetVBO == nil then
		targetVBO = pointLightVBO
	end
	if unitID then
		targetVBO = unitPointLightVBO
	end
	instanceID = pushElementInstance(targetVBO, lightparams, instanceID, true, noUpload, unitID)
	calcLightExpiry(targetVBO, lightparams, instanceID) -- This will add lights that have >0 lifetime to the removal queue
	return instanceID
end

local function AddRandomDecayingPointLight()
	AddPointLight(
		nil,
		nil,
		nil,
		nil,
		Game.mapSizeX * 0.5 + mathRandom() * 2000,
		spGetGroundHeight(Game.mapSizeX * 0.5, Game.mapSizeZ * 0.5) + 50,
		Game.mapSizeZ * 0.5,
		250,
		1,
		0,
		0,
		1,
		0,
		1,
		0,
		60,
		1,
		1,
		1,
		1,
		gameFrame,
		100,
		20,
		1
	)
	--spEcho("AddRandomDecayingPointLight", instanceID)

	AddPointLight(
		nil,
		nil,
		nil,
		nil,
		Game.mapSizeX * 0.5 + mathRandom() * 2000,
		spGetGroundHeight(Game.mapSizeX * 0.5, Game.mapSizeZ * 0.5) + 50,
		Game.mapSizeZ * 0.5 + 400,
		250,
		1,
		1,
		1,
		1,
		1,
		0.5,
		0.2,
		5,
		1,
		1,
		1,
		1,
		gameFrame,
		30,
		0.2,
		1
	)
	--spEcho("AddRandomExplosionPointLight", instanceID)

	AddPointLight(
		nil,
		nil,
		nil,
		nil,
		Game.mapSizeX * 0.5 + mathRandom() * 2000,
		spGetGroundHeight(Game.mapSizeX * 0.5, Game.mapSizeZ * 0.5) + 50,
		Game.mapSizeZ * 0.5 + 800,
		250,
		0,
		0,
		0,
		1, -- start from black
		1,
		0.5,
		0.25,
		3, -- go to yellow in 3 frames
		1,
		1,
		1,
		1,
		gameFrame,
		100,
		20,
		1
	) -- Sustain peak brightness for 20 frames, and go down to 0 brightness by 100 frames.
	--spEcho("AddRandomDecayingPointLight", instanceID)
end

---AddBeamLight
---DEPRECATED Note that instanceID can be nil if an auto-generated one is OK.
---If the light is not attached to a unit, and its lifetime is > 0, then it will be automatically added to the removal queue
---@param instanceID any usually nil, supply an existing instance ID if you want to update an existing light,
---@param unitID nil if worldpos, supply valid unitID if you want to attach it to something
---@param pieceIndex nil if worldpos, supply valid piece index  if you want to attach it to something, 0 attaches to world offset
---@param targetVBO nil if you want to automatically add it to pointlightvbo/unitPointLightVBO, specify other if you do not
---@param px_or_table float position X or a valid table of parameters
---@param py float Y position of the light
---@param pz float Z position of the light
---@param radius float radius position of the light
---@param r float red color of the light (0-1), but can go higher
---@param g float green color of the light (0-1), but can go higher
---@param b float blue color of the light (0-1), but can go higher
---@param a float global brightness modifier of the light (0-1), but can go higher
---@param sx float pos of the endpoint of the beam
---@param sy float pos of the endpoint of the beam
---@param sz float pos of the endpoint of the beam
---@param r2 float radius2 is unused at the moment
---@param modelfactor float how much more light gets applied to models vs terrain (default 1)
---@param specular float how strong specular highlights of this light are (default 1)
---@param scattering float how strong the atmospheric scattering effect is (default 1)
---@param lensflare float intensity of the lens flare effect( default 1)
---@param spawnframe float the gameframe the light was spawned in (for anims, in frames, default current game frame)
---@param lifetime float how many frames the light will live, with decreasing brightness
---@param sustain float how much sustain time the light will have at its original brightness (in game frames)
---@param selfshadowing int what further type of animation will be used
---@return instanceID for future reuse
local function AddBeamLight(
	instanceID,
	unitID,
	pieceIndex,
	targetVBO,
	px_or_table,
	py,
	pz,
	radius,
	r,
	g,
	b,
	a,
	sx,
	sy,
	sz,
	r2,
	colortime,
	modelfactor,
	specular,
	scattering,
	lensflare,
	spawnframe,
	lifetime,
	sustain,
	selfshadowing
)
	if instanceID == nil then
		autoLightInstanceID = autoLightInstanceID + 1
		instanceID = autoLightInstanceID
	end

	local noUpload
	local lightparams
	if type(px_or_table) ~= "table" then
		lightparams = lightCacheTable
		lightparams[1] = px_or_table or 0
		lightparams[2] = py or 0
		lightparams[3] = pz or 0
		lightparams[4] = radius or 100
		lightparams[5] = sx or 0
		lightparams[6] = sy or 0
		lightparams[7] = sz or 0
		lightparams[8] = radius or 100

		lightparams[9] = r or 1
		lightparams[10] = g or 1
		lightparams[11] = b or 1
		lightparams[12] = a or 1

		lightparams[13] = modelfactor or 1
		lightparams[14] = specular or 1
		lightparams[15] = scattering or 1
		lightparams[16] = lensflare or 1

		lightparams[spawnFramePos] = spawnframe or gameFrame
		lightparams[18] = lifetime or 0
		lightparams[19] = sustain or 1
		lightparams[20] = selfshadowing or 0
		lightparams[21] = 0 --unused
		lightparams[22] = 0 --unused
		lightparams[23] = 0 --unused
		lightparams[24] = 0 --unused
		lightparams[pieceIndexPos] = pieceIndex or 0
	else
		lightparams = px_or_table
		lightparams[spawnFramePos] = gameFrame
		noUpload = py
	end

	if targetVBO == nil then
		targetVBO = beamLightVBO
	end
	if unitID then
		targetVBO = unitBeamLightVBO
	end
	instanceID = pushElementInstance(targetVBO, lightparams, instanceID, true, noUpload, unitID)
	calcLightExpiry(targetVBO, lightparams, instanceID) -- This will add lights that have >0 lifetime to the removal queue
	return instanceID
end

---AddConeLight
---DEPRECATED! Note that instanceID can be nil if an auto-generated one is OK.
---If the light is not attached to a unit, and its lifetime is > 0, then it will be automatically added to the removal queue
---@param instanceID any usually nil, supply an existing instance ID if you want to update an existing light,
---@param unitID nil if worldpos, supply valid unitID if you want to attach it to something
---@param pieceIndex nil if worldpos, supply valid piece index  if you want to attach it to something, 0 attaches to world offset
---@param targetVBO nil if you want to automatically add it to pointlightvbo/unitPointLightVBO, specify other if you do not
---@param px_or_table float position X or a valid table of parameters
---@param py float Y position of the light
---@param pz float Z position of the light
---@param radius float height of the cone
---@param r float red color of the light (0-1), but can go higher
---@param g float green color of the light (0-1), but can go higher
---@param b float blue color of the light (0-1), but can go higher
---@param a float global brightness modifier of the light (0-1), but can go higher
---@param dx float dirx of the cone
---@param dy float diry of the cone
---@param dz float dirz of the cone
---@param theta float half-angle of the cone in radians
---@param modelfactor float how much more light gets applied to models vs terrain (default 1)
---@param specular float how strong specular highlights of this light are (default 1)
---@param scattering float how strong the atmospheric scattering effect is (default 1)
---@param lensflare float intensity of the lens flare effect( default 1)
---@param spawnframe float the gameframe the light was spawned in (for anims, in frames, default current game frame)
---@param lifetime float how many frames the light will live, with decreasing brightness
---@param sustain float how much sustain time the light will have at its original brightness (in game frames)
---@param selfshadowing int what further type of animation will be used
---@return instanceID for future reuse
local function AddConeLight(
	instanceID,
	unitID,
	pieceIndex,
	targetVBO,
	px_or_table,
	py,
	pz,
	radius,
	r,
	g,
	b,
	a,
	dx,
	dy,
	dz,
	theta,
	colortime,
	modelfactor,
	specular,
	scattering,
	lensflare,
	spawnframe,
	lifetime,
	sustain,
	selfshadowing
)
	if instanceID == nil then
		autoLightInstanceID = autoLightInstanceID + 1
		instanceID = autoLightInstanceID
	end
	local noUpload
	local lightparams
	if type(px_or_table) ~= "table" then
		lightparams = lightCacheTable
		lightparams[1] = px_or_table or 0
		lightparams[2] = py or 0
		lightparams[3] = pz or 0
		lightparams[4] = radius or 100
		lightparams[5] = dx or 0
		lightparams[6] = dy or 0
		lightparams[7] = dz or 0
		lightparams[8] = theta or 0.5

		lightparams[9] = r or 1
		lightparams[10] = g or 1
		lightparams[11] = b or 1
		lightparams[12] = a or 1

		lightparams[13] = modelfactor or 1
		lightparams[14] = specular or 1
		lightparams[15] = scattering or 1
		lightparams[16] = lensflare or 1

		lightparams[spawnFramePos] = spawnframe or gameFrame
		lightparams[18] = lifetime or 0
		lightparams[19] = sustain or 1
		lightparams[20] = selfshadowing or 0
		lightparams[21] = 0 -- RESERVED
		lightparams[22] = 0 --RESERVED
		lightparams[23] = 0 --RESERVED
		lightparams[24] = 0 --RESERVED
		lightparams[pieceIndexPos] = pieceIndex or 0
	else
		lightparams = px_or_table
		lightparams[spawnFramePos] = gameFrame
		noUpload = py
	end

	if targetVBO == nil then
		targetVBO = coneLightVBO
	end
	if unitID then
		targetVBO = unitConeLightVBO
	end
	instanceID = pushElementInstance(targetVBO, lightparams, instanceID, true, noUpload, unitID)
	calcLightExpiry(targetVBO, lightparams, instanceID) -- This will add lights that have >0 lifetime to the removal queue
	return instanceID
end

---updateLightPosition(lightVBO, instanceID, posx, posy, posz, radius, p2x, p2y, p2z, theta)
---This function is for internal use only, to update the position of a light.
---Only use if you know the consequences of updating a VBO in-place!
local function updateLightPosition(lightVBO, instanceID, posx, posy, posz, radius, p2x, p2y, p2z, theta)
	local instanceIndex = lightVBO.instanceIDtoIndex[instanceID]
	if instanceIndex == nil then
		return nil
	end
	instanceIndex = (instanceIndex - 1) * lightVBO.instanceStep
	local instData = lightVBO.instanceData
	if posx then
		instData[instanceIndex + 1] = posx
		instData[instanceIndex + 2] = posy
		instData[instanceIndex + 3] = posz
	end
	if radius then
		instData[instanceIndex + 4] = radius
	end

	if p2x then
		instData[instanceIndex + 5] = p2x
		instData[instanceIndex + 6] = p2y
		instData[instanceIndex + 7] = p2z
	end
	if theta then
		instData[instanceIndex + 8] = theta
	end
	lightVBO.dirty = true
	return instanceIndex
end

-- multiple lights per unitdef/piece are possible, as the lights are keyed by lightname

-- A unit's lights come and go together, so they are pushed or popped without uploads and what changed is
-- uploaded afterwards: a range per light VBO instead of two uploads per light
local batchUsed, batchBuffer, batchDirty = {}, {}, {}

local function AddStaticLightsForUnit(unitID, unitDefID, noUpload, reason)
	if unitDefLights[unitDefID] then
		if spGetUnitIsBeingBuilt(unitID) then
			return
		end
		local unitDefLight = unitDefLights[unitDefID]
		if unitDefLight.initComplete ~= true then -- late init
			for lightname, lightParams in pairs(unitDefLight) do
				if not InitializeLight(lightParams, unitID) then
					return
				end
			end
			unitDefLight.initComplete = true
		end
		-- an invalid unit keeps the per light path, whose pushes skip the upload
		local batch = not noUpload and spValidUnitID(unitID)
		if batch then
			for _, vbo in pairs(unitLightVBOMap) do
				batchUsed[vbo], batchBuffer[vbo], batchDirty[vbo] = vbo.usedElements, vbo.instanceVBO, vbo.dirty
			end
		end
		local unitIDString = tostring(unitID)
		for lightname, lightParams in pairs(unitDefLight) do
			if
				lightname ~= "initComplete"
				and (spec or lightParams.alliedOnly ~= true or spIsUnitAllied(unitID) ~= false)
			then
				local targetVBO = unitLightVBOMap[lightParams.lightType]
				---@cast targetVBO -?

				local instanceID = unitIDString .. lightname
				AddLight(
					instanceID,
					unitID,
					lightParams.pieceIndex,
					targetVBO,
					lightParams.lightParamTable,
					-- a light that is already there is updated in place and uploaded as before
					noUpload or (batch and targetVBO.instanceIDtoIndex[instanceID] == nil)
				)
			end
		end
		if batch then
			for _, vbo in pairs(unitLightVBOMap) do
				if vbo.instanceVBO ~= batchBuffer[vbo] then -- grown meanwhile, which can also move elements
					uploadAllElements(vbo)
				elseif vbo.usedElements > batchUsed[vbo] then
					uploadElementRange(vbo, batchUsed[vbo], vbo.usedElements)
				end
				vbo.dirty = batchDirty[vbo]
			end
		end
	end
end

local refilledSlots = {} -- light VBO to the slots that popped lights left and the last light moved into
local refilledDirty = {} -- light VBO to its dirty flag before those pops

local function uploadRefilledSlots()
	for vbo, wasDirty in pairs(refilledDirty) do
		local slots = refilledSlots[vbo] --[[@as table<integer, integer>]]
		local n = #slots
		if n > 0 then
			table.sort(slots)
			local used, step, unitIDs = vbo.usedElements, vbo.instanceStep, vbo.indextoUnitID
			local i = 1
			while i <= n and slots[i] <= used do
				-- a run of neighbouring slots, a slot can be refilled twice
				local first, last = slots[i], slots[i]
				i = i + 1
				while i <= n and slots[i] <= last + 1 and slots[i] <= used do
					last = slots[i]
					i = i + 1
				end
				local allValid = true
				if unitIDs then
					for s = first, last do
						if not spValidUnitID(unitIDs[s]) then
							allValid = false
						end
					end
				end
				if allValid then
					uploadElementRange(vbo, first - 1, last)
				else -- as the pops would have: data always, the unit binding only for valid units
					for s = first, last do
						vbo.instanceVBO:Upload(vbo.instanceData, nil, s - 1, (s - 1) * step + 1, s * step)
						if spValidUnitID(unitIDs[s]) then
							vbo.instanceVBO:InstanceDataFromUnitIDs(unitIDs[s], vbo.unitIDattribID, s - 1)
						end
					end
				end
			end
			for k = n, 1, -1 do
				slots[k] = nil
			end
		end
		vbo.dirty = wasDirty
		refilledDirty[vbo] = nil
	end
end

---RemoveUnitAttachedLights(unitID, instanceID)
---Removes all or 1 light attached to a unit
---@param unitID the unit to remove lights from
---@param instanceID which light to remove, if nil, then all lights will be removed
---@returns the number of lights that got removed
local function RemoveUnitAttachedLights(unitID, instanceID)
	local numremoved = 0
	if unitAttachedLights[unitID] then
		if instanceID and unitAttachedLights[unitID][instanceID] then
			popElementInstance(unitAttachedLights[unitID][instanceID], instanceID)
			numremoved = numremoved + 1
			unitAttachedLights[unitID][instanceID] = nil
		else
			for instanceID, targetVBO in pairs(unitAttachedLights[unitID]) do
				if targetVBO.instanceIDtoIndex[instanceID] then
					numremoved = numremoved + 1
					local slots = refilledSlots[targetVBO]
					if not slots then
						slots = {}
						refilledSlots[targetVBO] = slots
					end
					if refilledDirty[targetVBO] == nil then
						refilledDirty[targetVBO] = targetVBO.dirty
					end
					local last = targetVBO.usedElements
					local index = popElementInstance(targetVBO, instanceID, true)
					if index and index < last then
						slots[#slots + 1] = index
					end
				else
					--spEcho("Light attached to unit no longer is in targetVBO", unitID, instanceID, targetVBO.myName)
				end
			end
			uploadRefilledSlots()
			--spEcho("Removed lights from unitID", unitID, numremoved, successes)
			unitAttachedLights[unitID] = nil
		end
	else
		--spEcho("RemoveUnitAttachedLights: No lights attached to", unitID)
	end
	return numremoved
end

---RemoveLight(lightshape, instanceID, unitID)
---Remove a light
---@param lightshape string 'point'|'beam'|'cone'
---@param instanceID any the ID of the light to remove
---@param unitID UnitID? make this non-nil to remove it from a unit
---@returns the same instanceID on success, nil if the light was not found
local function RemoveLight(lightshape, instanceID, unitID, noUpload)
	if unitID then
		if unitAttachedLights[unitID] and unitAttachedLights[unitID][instanceID] then
			local targetVBO = unitAttachedLights[unitID][instanceID]
			unitAttachedLights[unitID][instanceID] = nil
			return popElementInstance(targetVBO, instanceID)
		else
			spEcho("RemoveLight tried to remove a non-existing unitlight", lightshape, instanceID, unitID)
		end
	elseif lightshape then
		if lightVBOMap[lightshape].instanceIDtoIndex[instanceID] then
			return popElementInstance(lightVBOMap[lightshape], instanceID)
		else
			if not noUpload then
				if type(instanceID) == "string" and (not string.find(instanceID, "FeatureCreated", nil, true)) then
					spEcho("RemoveLight tried to remove a non-existing light", lightshape, instanceID, unitID)
				end
			end
		end
	else
		spEcho("RemoveLight tried to remove a non-existing light", lightshape, instanceID, unitID)
	end
	return nil
end

function AddRandomLight(which)
	local radius = mathRandom() * 150 + 50
	local posx = Game.mapSizeX * mathRandom() * 1.0
	local posz = Game.mapSizeZ * mathRandom() * 1.0
	local posy = spGetGroundHeight(posx, posz) + mathRandom() * 0.5 * radius
	-- randomize color
	local r = mathRandom() + 0.1 --r
	local g = mathRandom() + 0.1 --g
	local b = mathRandom() + 0.1 --b
	local a = mathRandom() * 1.0 + 0.5 -- intensity or alpha

	lightCacheTable[13] = 1 -- modelfactor
	lightCacheTable[14] = 1 -- specular
	lightCacheTable[15] = 1 -- rayleigh-mie
	lightCacheTable[16] = 1 -- lensflare

	if which < 0.33 then -- point
		AddPointLight(nil, nil, nil, nil, posx, posy, posz, radius, r, g, b, a)
	elseif which < 0.66 then -- beam
		local s = (mathRandom() - 0.5) * 500
		local t = (mathRandom() + 0.5) * 100
		local u = (mathRandom() - 0.5) * 500
		AddBeamLight(nil, nil, nil, nil, posx, posy, posz, radius, r, g, b, a, posx + s, posy + t, posz + u)
	else -- cone
		local s = (mathRandom() - 0.5) * 2
		local t = (mathRandom() + 0.0) * -1
		local u = (mathRandom() - 0.5) * 2
		local lenstu = 1.0 / mathSqrt(s * s + t * t + u * u)
		local theta = mathRandom() * 0.9
		AddConeLight(
			nil,
			nil,
			nil,
			nil,
			posx,
			posy + radius,
			posz,
			3 * radius,
			r,
			g,
			b,
			a,
			s * lenstu,
			t * lenstu,
			u * lenstu,
			theta
		)
	end
end

local function LoadLightConfig()
	local success, result = pcall(VFS.Include, "luaui/configs/DeferredLightsGL4config.lua")
	--spEcho("Loading GL4 light config", success, result)
	if success then
		--spEcho("Loaded GL4 light config")
		unitDefLights = result.unitDefLights
		unitEventLights = result.unitEventLights
		featureDefLights = result.featureDefLights
		--projectileDefLights = result.projectileDefLights
	else
		spEcho("Failed to load GL4 Unit light config", success, result)
	end

	local success2, result2 = pcall(VFS.Include, "luaui/configs/DeferredLightsGL4WeaponsConfig.lua")
	--spEcho("Loading GL4 weapon light config", success2, result2)
	if success2 then
		gibLight = result2.gibLight
		InitializeLight(gibLight)

		muzzleFlashLights = result2.muzzleFlashLights
		for weaponID, lightTable in pairs(muzzleFlashLights) do
			InitializeLight(lightTable)
		end

		explosionLights = result2.explosionLights
		for weaponID, lightTable in pairs(explosionLights) do
			InitializeLight(lightTable)
		end

		projectileDefLights = result2.projectileDefLights
		for weaponID, lightTable in pairs(projectileDefLights) do
			InitializeLight(lightTable)
			if not enableProjectileLightFlares and lightTable.lightParamTable then
				lightTable.lightParamTable[16] = 0 -- lensflare
			end
		end
	else
		spEcho("Failed to load GL4 weapon light config", success2, result2)
	end
	return success and success2
end

local nightFactor = 1 --0.33
local unitNightFactor = 1 -- applied above nightFactor default 1.2
local adjustfornight = {
	"unitAmbientColor",
	"unitDiffuseColor",
	"unitSpecularColor",
	"groundAmbientColor",
	"groundDiffuseColor",
	"groundSpecularColor",
}

local targetable = {}
for wdid, wd in pairs(WeaponDefs) do
	if wd.targetable then
		targetable[wdid] = true
	end
end

---@return boolean, integer?
local function removeLargeExplosionLight(vbo)
	local liveCount = 0
	for i = 1, #largeExplosionLightIDs do
		local instanceID = largeExplosionLightIDs[i]
		if vbo.instanceIDtoIndex[instanceID] then
			liveCount = liveCount + 1
			largeExplosionLightIDs[liveCount] = instanceID
			largeExplosionLightFrames[liveCount] = largeExplosionLightFrames[i]
		end
	end
	for i = #largeExplosionLightIDs, liveCount + 1, -1 do
		largeExplosionLightIDs[i] = nil
		largeExplosionLightFrames[i] = nil
	end
	if liveCount < largeExplosionLightLimit then
		return true
	end
	-- Explosion lights past the limit and later in the frame get denied.
	if largeExplosionLightFrames[1] == gameFrame then
		return false
	end
	-- Lights do not fade in. Older means dimmer. Still, this can cause bad popout:
	local removedIndex = popElementInstance(vbo, largeExplosionLightIDs[1], true)
	table.remove(largeExplosionLightIDs, 1)
	table.remove(largeExplosionLightFrames, 1)
	return true, removedIndex
end

-- a sim frame's explosions (px, py, pz, weaponID, ownerID runs), appended and uploaded as one range
function widget:VisibleExplosionBatch(explosions, count)
	local vbo = pointLightVBO
	---@cast vbo -?
	local wasDirty, appendStart = vbo.dirty, vbo.usedElements
	for i = 1, count, 5 do
		local px, py, pz, weaponID = explosions[i], explosions[i + 1], explosions[i + 2], explosions[i + 3]
		local light = explosionLights[weaponID]
		-- dont add light to (likely) intercepted explosions (mainly to curb nuke flashes)
		if light and not (targetable[weaponID] and py - 300 > spGetGroundHeight(px, pz)) then
			local lightParamTable = light.lightParamTable
			if light.alwaysVisible or spIsSphereInView(px, py, pz, lightParamTable[4]) then
				local isLarge = lightParamTable[4] >= largeExplosionLightRadius
				local allowed, removedIndex = true, nil
				if isLarge then
					allowed, removedIndex = removeLargeExplosionLight(vbo)
					if removedIndex and removedIndex - 1 < appendStart then
						appendStart = removedIndex - 1
					end
				end
				if allowed then
					local groundHeight = spGetGroundHeight(px, pz) or 1
					lightParamTable[1] = px
					lightParamTable[2] = math_max(groundHeight + (light.yOffset or 0), py)
					lightParamTable[3] = pz
					local instanceID = AddLight(nil, nil, nil, vbo, lightParamTable, true)
					if isLarge then
						largeExplosionLightIDs[#largeExplosionLightIDs + 1] = instanceID
						largeExplosionLightFrames[#largeExplosionLightFrames + 1] = gameFrame
					end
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
	local vbo = pointLightVBO
	---@cast vbo -?
	local wasDirty, appendStart = vbo.dirty, vbo.usedElements
	for i = 1, count, 5 do
		local px, py, pz, weaponID = barrelfires[i], barrelfires[i + 1], barrelfires[i + 2], barrelfires[i + 3]
		local light = muzzleFlashLights[weaponID]
		if light then
			local lightParamTable = light.lightParamTable
			if light.alwaysVisible or spIsSphereInView(px, py, pz, lightParamTable[4]) then
				lightParamTable[1] = px
				lightParamTable[2] = py
				lightParamTable[3] = pz
				AddLight(nil, nil, nil, vbo, lightParamTable, true)
			end
		end
	end
	if vbo.usedElements > appendStart then
		uploadElementRange(vbo, appendStart, vbo.usedElements)
	end
	vbo.dirty = wasDirty
end

local function isEventLightInView(unitID, lightTable)
	local px, py, pz = spGetUnitPosition(unitID)
	-- the light starts anywhere on the unit, so its reach comes on top of the unit's size
	return px ~= nil and spIsSphereInView(px, py, pz, lightTable.lightParamTable[4] + (spGetUnitRadius(unitID) or 0))
end

local function UnitScriptLight(unitID, unitDefID, lightIndex, param)
	if
		spValidUnitID(unitID)
		and spGetUnitIsDead(unitID) == false
		and visibleUnits[unitID]
		and unitEventLights.UnitScriptLights[unitDefID]
		and unitEventLights.UnitScriptLights[unitDefID][lightIndex]
	then
		local lightTable = unitEventLights.UnitScriptLights[unitDefID][lightIndex]
		if not InitializeLight(lightTable, unitID) then
			return
		end
		if not lightTable.alwaysVisible and not isEventLightInView(unitID, lightTable) then
			return
		end
		if (not spec) and lightTable.alliedOnly == true and spIsUnitAllied(unitID) == false then
			return
		end
		local instanceID = tostring(unitID)
			.. "_"
			.. tostring(unitName[unitDefID])
			.. "UnitScriptLight"
			.. tostring(lightIndex)
			.. "_"
			.. tostring(param)
		AddLight(
			instanceID,
			unitID,
			lightTable.pieceIndex,
			unitLightVBOMap[lightTable.lightType],
			lightTable.lightParamTable
		)
	end
end

local function GetLightVBO(vboName)
	if vboName == "cursorPointLightVBO" then
		return cursorPointLightVBO
	end
	return nil
end

function widget:PlayerChanged(playerID)
	spec = spGetSpectatingState()
	projectileViewChanged = true

	loadPlayerColor(playerID)
	if cursorLights and cursorLights[playerID] then -- the next Update adds it again in the current color
		popElementInstance(cursorPointLightVBO, cursorLights[playerID])
		cursorLights[playerID] = nil
	end
end

function widget:TeamColorsChanged()
	loadTeamColors()
	if cursorLights then -- the next Update adds them again in their new color
		InstanceVBOTable.clearInstanceTable(cursorPointLightVBO)
		cursorLights = nil
	end
end

function widget:VisibleUnitAdded(unitID, unitDefID, unitTeam)
	visibleUnits[unitID] = unitDefID
	AddStaticLightsForUnit(unitID, unitDefID, false, "VisibleUnitAdded")
end

function widget:VisibleUnitsChanged(extVisibleUnits, extNumVisibleUnits)
	InstanceVBOTable.clearInstanceTable(unitPointLightVBO) -- clear all instances
	InstanceVBOTable.clearInstanceTable(unitBeamLightVBO) -- clear all instances
	InstanceVBOTable.clearInstanceTable(unitConeLightVBO) -- clear all instances
	visibleUnits = {}

	for unitID, unitDefID in pairs(extVisibleUnits) do
		visibleUnits[unitID] = unitDefID
		AddStaticLightsForUnit(unitID, unitDefID, true, "VisibleUnitsChanged") -- add them with noUpload = true
	end
	uploadAllElements(unitPointLightVBO) -- upload them all
	uploadAllElements(unitBeamLightVBO) -- upload them all
	uploadAllElements(unitConeLightVBO) -- upload them all
end

-- The options' headlights and build lights: the light config leaves those out as it loads, so it is
-- loaded again and the units' lights made anew.
function widget:SettingChanged(key)
	if key == "headlights" or key == "buildlights" then
		LoadLightConfig()
		if WG.unittrackerapi and WG.unittrackerapi.visibleUnits then
			widget:VisibleUnitsChanged(WG.unittrackerapi.visibleUnits, nil)
		end
	end
end

function widget:VisibleUnitRemoved(unitID) -- remove all the lights for this unit
	--if debugmode then Spring.Debug.TraceEcho("remove",unitID,reason) end
	RemoveUnitAttachedLights(unitID)
	visibleUnits[unitID] = nil
end

function widget:Shutdown()
	widgetHandler:RemoveAction("dlgl4stats", "t")
	widgetHandler:RemoveAction("dlgl4skipdraw", "t")
	WG.lightsgl4 = nil
	widgetHandler:DeregisterGlobal("AddPointLight")
	widgetHandler:DeregisterGlobal("AddBeamLight")
	widgetHandler:DeregisterGlobal("AddConeLight")
	widgetHandler:DeregisterGlobal("AddLight")
	widgetHandler:DeregisterGlobal("RemoveLight")
	widgetHandler:DeregisterGlobal("GetLightVBO")
	widgetHandler:DeregisterGlobal("TreeFelled")

	widgetHandler:DeregisterGlobal("EnvLightningPointLight")
	widgetHandler:DeregisterGlobal("EnvNanoBallisticLightSpawn")
	widgetHandler:DeregisterGlobal("EnvNanoBallisticLightCorrect")
	widgetHandler:DeregisterGlobal("EnvNanoBallisticLightFade")
	widgetHandler:DeregisterGlobal("EnvNanoBallisticLightRemove")

	deferredLightShader:Delete()
	local ram = 0
	for lighttype, vbo in pairs(unitLightVBOMap) do
		ram = ram + vbo:Delete()
	end
	for lighttype, vbo in pairs(projectileLightVBOMap) do
		ram = ram + vbo:Delete()
	end
	for lighttype, vbo in pairs(lightVBOMap) do
		ram = ram + vbo:Delete()
	end
	ram = ram + cursorPointLightVBO:Delete()
	ram = ram + predictivePointLightVBO:Delete()
	if engineNano.vbo then
		ram = ram + engineNano.vbo:Delete()
	end

	--spEcho("DLGL4 ram usage MB = ", ram / 1000000)
	--spEcho("featureDefLights", table.countMem(featureDefLights))
	--spEcho("unitEventLights", table.countMem(unitEventLights))
	--spEcho("unitDefLights", table.countMem(unitDefLights))
	--spEcho("projectileDefLights", table.countMem(projectileDefLights))
	--spEcho("explosionLights", table.countMem(explosionLights))

	-- Note, these must be nil'ed manually, because
	-- tables included from VFS.Include dont get GC'd unless specifically nil'ed
	unitDefLights = nil
	featureDefLights = nil
	unitEventLights = nil
	muzzleFlashLights = nil
	projectileDefLights = nil
	explosionLights = nil
	gibLight = nil

	--collectgarbage("collect")
	--collectgarbage("collect")
end

function widget:GameFrame(n)
	if addrandomlights and (n % 100 == 0) then
		AddRandomDecayingPointLight()
	end
	gameFrame = n
	local lightQueue = lightRemoveQueue[n]
	if lightQueue then
		for instanceID, targetVBO in pairs(lightQueue) do
			if targetVBO.instanceIDtoIndex[instanceID] then
				--spEcho("removing dead light", targetVBO.usedElements, 'id:', instanceID)
				popElementInstance(targetVBO, instanceID)
			end
		end
		lightRemoveQueue[n] = nil
	end
	local nanoExpiryQueue = engineNano.expiryByFrame[n]
	if nanoExpiryQueue then
		for instanceID in pairs(nanoExpiryQueue) do
			if engineNano.expiryFrameByID[instanceID] == n then
				if engineNano.vbo.instanceIDtoIndex[instanceID] then
					popElementInstance(engineNano.vbo, instanceID, false)
					engineNano.expiryCount = engineNano.expiryCount + 1
				end
				if engineNano.offscreenByID[instanceID] then
					engineNano.offscreenByID[instanceID] = nil
					engineNano.offscreenActive = engineNano.offscreenActive - 1
				end
				engineNano.expiryFrameByID[instanceID] = nil
			end
		end
		engineNano.expiryByFrame[n] = nil
	end
end

-- This should simplify adding all kinds of events
-- You are permitted to define as many lights as you wish, but its probably stupid to do so.
local function eventLightSpawner(eventName, unitID, unitDefID, teamID)
	if spValidUnitID(unitID) and spGetUnitIsDead(unitID) == false and unitEventLights[eventName] then
		if unitEventLights[eventName] then
			-- get the default event if it is defined
			local lightList = unitEventLights[eventName][unitDefID] or unitEventLights[eventName].default
			if lightList then
				for lightname, lightTable in pairs(lightList) do
					-- bail if unable to initialize light or out of view
					local visible = InitializeLight(lightTable, unitID)
						and (lightTable.alwaysVisible or isEventLightInView(unitID, lightTable))

					-- bail if only for allies
					if (not spec) and lightTable.alliedOnly == true and spIsUnitAllied(unitID) == false then
						visible = false
					end

					-- bail if invalid unitID wants a unit-attached light
					if lightTable.pieceName and (visibleUnits[unitID] == nil) then
						visible = false
					end

					if visible then
						--if lightTable.aboveUnit then lightTable.lightParamTable end
						local lightParamTable = lightTable.lightParamTable
						if lightTable.pieceName then
							if lightTable.aboveUnit then -- if its above the unit, then add the aboveunit offset to the units height too!
								-- this is done via a quick copy of the table
								for i = 1, lightParamTableSize do
									lightCacheTable[i] = lightParamTable[i]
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
										lightname,
										"losstate",
										losstate and losstate.los
									)
								end

								lightCacheTable[2] = lightCacheTable[2] + lightTable.aboveUnit + (unitHeight or 0)
								lightParamTable = lightCacheTable
							end
							AddLight(
								eventName .. tostring(unitID) .. lightname,
								unitID,
								lightTable.pieceIndex,
								unitLightVBOMap[lightTable.lightType],
								lightParamTable
							)
						else
							local px, py, pz = spGetUnitPosition(unitID)
							for i = 1, lightParamTableSize do
								lightCacheTable[i] = lightParamTable[i]
							end
							lightCacheTable[1] = lightCacheTable[1] + px
							lightCacheTable[2] = lightParamTable[2]
								+ py
								+ ((lightTable.aboveUnit and spGetUnitHeight(unitID)) or 0)
							lightCacheTable[3] = lightCacheTable[3] + pz
							AddLight(
								eventName .. tostring(unitID) .. lightname,
								nil,
								lightTable.pieceIndex,
								lightVBOMap[lightTable.lightType],
								lightCacheTable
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
	eventLightSpawner("UnitIdle", unitID, unitDefID, teamID)
end
function widget:UnitFinished(unitID, unitDefID, teamID)
	eventLightSpawner("UnitFinished", unitID, unitDefID, teamID)
end
function widget:UnitCreated(unitID, unitDefID, teamID)
	eventLightSpawner("UnitCreated", unitID, unitDefID, teamID)
end
function widget:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	eventLightSpawner("UnitFromFactory", unitID, unitDefID, unitTeam) -- i have no idea of the differences here
	eventLightSpawner("UnitFromFactoryBuilder", factID, factDefID, unitTeam)
end
function widget:UnitDestroyed(unitID, unitDefID, teamID) -- dont do piece-attached lights here!
	eventLightSpawner("UnitDestroyed", unitID, unitDefID, teamID)
end
function widget:CrashingAircraft(unitID, unitDefID, teamID)
	RemoveUnitAttachedLights(unitID)
end

-- THIS ONE DOESN'T WORK, some shit is being pulled and i can't get the unit height of the unit being taken here!
--function widget:UnitTaken(unitID, unitDefID, teamID)
--eventLightSpawner("UnitTaken", unitID, unitDefID, teamID)
--end
function widget:UnitGiven(unitID, unitDefID, teamID)
	eventLightSpawner("UnitGiven", unitID, unitDefID, teamID)
end
function widget:UnitCloaked(unitID, unitDefID, teamID)
	eventLightSpawner("UnitCloaked", unitID, unitDefID, teamID)
end
function widget:UnitDecloaked(unitID, unitDefID, teamID)
	eventLightSpawner("UnitDecloaked", unitID, unitDefID, teamID)
end
function widget:UnitMoveFailed(unitID, unitDefID, teamID)
	eventLightSpawner("UnitMoveFailed", unitID, unitDefID, teamID)
end

function widget:StockpileChanged(unitID, unitDefID, teamID, weaponNum, oldCount, newCount)
	if newCount > oldCount then
		eventLightSpawner("StockpileChanged", unitID, unitDefID, teamID)
	end
end

-- noUpload: the feature was there already, so it gets no lights that fade out after its creation (wreck glow)
function widget:FeatureCreated(featureID, noUpload)
	if type(noUpload) ~= "boolean" then
		noUpload = nil
	end
	-- TODO: Allow team-colored feature lights by getting teamcolor and putting it into lightCacheTable
	local featureDefID = spGetFeatureDefID(featureID)
	if featureDefLights[featureDefID] then
		-- a felled tree has its energy taken away; one felled from now on is reported through TreeFelled
		local _, _, energy, maxEnergy = Spring.GetFeatureResources(featureID)
		local isFelledTree = energy == 0 and maxEnergy > 0
		for lightname, lightTable in pairs(featureDefLights[featureDefID]) do
			if not lightTable.initComplete then
				InitializeLight(lightTable)
			end
			local lightParamTable = lightTable.lightParamTable
			local px, py, pz = spGetFeaturePosition(featureID)
			if
				px
				and featureID % (lightTable.fraction or 1) == 0
				and not (noUpload and lightParamTable[18] > 0)
				and not (isFelledTree and lightTable.standingTreeOnly)
			then
				for i = 1, lightParamTableSize do
					lightCacheTable[i] = lightParamTable[i]
				end
				lightCacheTable[1] = lightParamTable[1] + px
				lightCacheTable[2] = lightParamTable[2] + py
				lightCacheTable[3] = lightParamTable[3] + pz
				AddLight(
					tostring(featureID) .. lightname,
					nil,
					nil,
					lightVBOMap[lightTable.lightType],
					lightCacheTable,
					noUpload
				)
			end
		end
	end
end

function widget:FeatureDestroyed(featureID, noUpload)
	if type(noUpload) ~= "boolean" then
		noUpload = nil
	end
	local featureDefID = spGetFeatureDefID(featureID)
	if featureDefLights[featureDefID] then
		for lightname, lightTable in pairs(featureDefLights[featureDefID]) do
			local instanceID = tostring(featureID) .. lightname
			-- a felled tree has lost its lights already
			if lightVBOMap[lightTable.lightType].instanceIDtoIndex[instanceID] then
				RemoveLight(lightTable.lightType, instanceID, nil, noUpload)
			end
		end
	end
end

-- called by the tree feller gadget when a tree starts to fall or burn
local function TreeFelled(featureID)
	local lights = featureDefLights[spGetFeatureDefID(featureID)]
	if not lights then
		return
	end
	for lightname, lightTable in pairs(lights) do
		local instanceID = tostring(featureID) .. lightname
		if lightTable.standingTreeOnly and lightVBOMap[lightTable.lightType].instanceIDtoIndex[instanceID] then
			RemoveLight(lightTable.lightType, instanceID)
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

local defaultProjectileLightDelayWaterline = 2
local defaultProjectileLightDelayFrames = 0
local delayedProjectileLightFrames = {}
local function ShouldDelayProjectileLight(projectileLight, projectileID, py)
	if not projectileLight or not projectileLight.delayUntilSubmerged then
		return false
	end

	-- Skipped projectiles are intentionally not tracked yet, so this can try again
	-- on later frames after they enter the water.
	if not py or py > (projectileLight.delayWaterline or defaultProjectileLightDelayWaterline) then
		delayedProjectileLightFrames[projectileID] = nil
		return true
	end

	local delayFrames = projectileLight.delayFrames or defaultProjectileLightDelayFrames
	if delayFrames <= 0 then
		return false
	end

	local readyFrame = delayedProjectileLightFrames[projectileID]
	if not readyFrame then
		readyFrame = gameFrame + delayFrames
		delayedProjectileLightFrames[projectileID] = readyFrame
	end
	if gameFrame < readyFrame then
		return true
	end

	delayedProjectileLightFrames[projectileID] = nil
	return false
end

local listVisibleProjectiles
do
	-- Between sim frames only a camera move can bring projectiles without a light into view. At Update the
	-- engine still culls with the previous frame's camera, so a move counts for two frames.
	local spGetCameraRotation, spGetCameraFOV = Spring.GetCameraRotation, Spring.GetCameraFOV
	local camera, movedBefore, none = {}, true, {}

	function listVisibleProjectiles(check)
		local px, py, pz = spGetCameraPosition()
		local rx, ry, rz = spGetCameraRotation()
		local vfov, hfov = spGetCameraFOV()
		local c = camera
		local moved = px ~= c[1] or py ~= c[2] or pz ~= c[3] or rx ~= c[4] or ry ~= c[5] or rz ~= c[6]
		moved = moved or vfov ~= c[7] or hfov ~= c[8]
		if moved then
			c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8] = px, py, pz, rx, ry, rz, vfov, hfov
		end
		local list = check or moved or movedBefore
		movedBefore = moved
		return list and Spring.GetVisibleProjectiles() or none
	end
end

local function updateProjectileLights(newgameframe)
	gameFrame = spGetGameFrame()
	local newgameframe = true
	if gameFrame == lastGameFrame then
		newgameframe = false
	end
	--spEcho(gameFrame, lastGameFrame, newgameframe)
	lastGameFrame = gameFrame
	-- A projectile's position, and whether we may read it, only change with a sim frame or a view change, so in
	-- between only new projectiles need work
	local check = newgameframe or projectileViewChanged
	projectileViewChanged = false
	if check then
		projectileCheck = projectileCheck + 1
	end
	local nowprojectiles = listVisibleProjectiles(check)
	-- turn off uploading vbo
	-- one known issue regarding to every gameframe respawning lights is to actually get them to update existing dead light candidates, this is very very hard to do sanely
	-- BUG: having a lifetime associated with each projectile kind of bugs out updates
	local numadded = 0
	local noUpload = true
	for i = 1, #nowprojectiles do
		local projectileID = nowprojectiles[i]
		if trackedProjectiles[projectileID] then
			if check then
				local px, py, pz = spGetProjectilePosition(projectileID)
				if px then
					if newgameframe then
						--update proj pos
						local lightType = trackedProjectileTypes[projectileID]
						if lightType ~= "beam" then
							local dx, dy, dz = spGetProjectileVelocity(projectileID)
							local instanceIndex = updateLightPosition(
								projectileLightVBOMap[lightType],
								projectileID,
								px,
								py,
								pz,
								nil,
								dx,
								dy,
								dz
							)
							if debugproj then
								spEcho("Updated", instanceIndex, projectileID, px, py, pz, dx, dy, dz)
							end
						end
					end
					projectileSeen[projectileID] = projectileCheck -- handled, the sweep below skips it
				end
			end
		else
			local px, py, pz = spGetProjectilePosition(projectileID)
			local lightType = "point" -- default
			if px then -- we are somehow getting projectiles with no position?
				-- add projectile
				local weapon, piece = spGetProjectileType(projectileID)
				local skipProjectileTracking = false

				if piece then
					local gib = gibLight.lightParamTable
					gib[1] = px
					gib[2] = py
					gib[3] = pz
					AddLight(projectileID, nil, nil, projectilePointLightVBO, gib, noUpload)
				else
					local weaponDefID = spGetProjectileDefID(projectileID)
					local projectileLight = projectileDefLights[weaponDefID]

					if ShouldDelayProjectileLight(projectileLight, projectileID, py) then
						skipProjectileTracking = true
					elseif projectileLight and (projectileID % (projectileLight.fraction or 1) == 0) then
						local lightParamTable = projectileLight.lightParamTable
						lightType = projectileLight.lightType

						lightParamTable[1] = px
						lightParamTable[2] = py
						lightParamTable[3] = pz
						if debugproj then
							spEcho(lightType, projectileLight.lightClassName)
						end

						local dx, dy, dz = spGetProjectileVelocity(projectileID)

						if lightType == "beam" then
							lightParamTable[5] = px + dx
							lightParamTable[6] = py + dy
							lightParamTable[7] = pz + dz
						else
							-- for points and cones, velocity gives the pointing dir, and for cones it gives the pos super well.
							lightParamTable[5] = dx
							lightParamTable[6] = dy
							lightParamTable[7] = dz
						end
						if debugproj then
							spEcho(lightType, px, py, pz, dx, dy, dz)
						end

						AddLight(projectileID, nil, nil, projectileLightVBOMap[lightType], lightParamTable, noUpload)
						--AddLight(projectileID, nil, nil, projectilePointLightVBO, lightParamTable)
					else
						--spEcho("No projectile light defined for", projectileID, weaponDefID, px, pz)
						--testprojlighttable[1] = px
						--testprojlighttable[2] = py
						--testprojlighttable[3] = pz
						--AddPointLight(projectileID, nil, nil, projectilePointLightVBO, testprojlighttable)
					end
				end

				if not skipProjectileTracking then
					numadded = numadded + 1
					--trackedProjectiles[]
					trackedProjectileTypes[projectileID] = lightType
					trackedProjectiles[projectileID] = gameFrame
				end
			end
		end
	end
	if check then
		for projectileID, readyFrame in pairs(delayedProjectileLightFrames) do
			if readyFrame < gameFrame - 300 then
				delayedProjectileLightFrames[projectileID] = nil
			end
		end
		-- remove theones that weren't updated
		local numremoved = 0
		for projectileID, gf in pairs(trackedProjectiles) do
			if gf < gameFrame and projectileSeen[projectileID] ~= projectileCheck then
				-- SO says we can modify or remove elements while iterating, we just can't add
				-- a possible hack to keep projectiles visible, is trying to keep getting their pos
				local px, py, pz = spGetProjectilePosition(projectileID)
				if px then -- this means that this projectile
					local lightType = trackedProjectileTypes[projectileID]
					if newgameframe and lightType ~= "beam" then
						local dx, dy, dz = spGetProjectileVelocity(projectileID)
						updateLightPosition(projectileLightVBOMap[lightType], projectileID, px, py, pz, nil, dx, dy, dz)
					end
				else
					numremoved = numremoved + 1
					trackedProjectiles[projectileID] = nil
					projectileSeen[projectileID] = nil
					local lightType = trackedProjectileTypes[projectileID]
					--RemoveLight('point', projectileID, nil)
					if projectileLightVBOMap[lightType].instanceIDtoIndex[projectileID] then -- god the indirections here ...
						local success = popElementInstance(projectileLightVBOMap[lightType], projectileID, noUpload)
						if success == nil then
							PrintProjectileInfo(projectileID)
						end
					end
					trackedProjectileTypes[projectileID] = nil
				end
			end
		end
	end
	-- upload all changed elements in one go
	for _, targetVBO in pairs(projectileLightVBOMap) do
		if targetVBO.dirty then
			uploadAllElements(targetVBO)
		end
	end
	--if debugproj then
	--	spEcho("#points", projectilePointLightVBO.usedElements, '#projs', #nowprojectiles )
	--end
end

local AUTOUPDATE_CONFIG_POLL_INTERVAL = 1.5
local AUTOUPDATE_SHADER_POLL_INTERVAL = 0.5

local configCache = { lastUpdate = spGetTimer() }
local shaderUpdateCache = { lastUpdate = spGetTimer() }
local function checkConfigUpdates()
	local now = spGetTimer()
	if spDiffTimers(now, configCache.lastUpdate) <= AUTOUPDATE_CONFIG_POLL_INTERVAL then
		return
	end

	local newconfa = VFS.LoadFile("luaui/configs/DeferredLightsGL4config.lua")
	local newconfb = VFS.LoadFile("luaui/configs/DeferredLightsGL4WeaponsConfig.lua")
	if newconfa ~= configCache.confa or newconfb ~= configCache.confb then
		LoadLightConfig()
		if WG.unittrackerapi and WG.unittrackerapi.visibleUnits then
			widget:VisibleUnitsChanged(WG.unittrackerapi.visibleUnits, nil)
		end
		local allFeatures = spGetAllFeatures()
		local allFeaturesLen = #allFeatures
		for i = 1, allFeaturesLen do
			widget:FeatureDestroyed(allFeatures[i], true)
		end
		for i = 1, allFeaturesLen do
			widget:FeatureCreated(allFeatures[i], true)
		end
		if pointLightVBO.dirty then
			uploadAllElements(pointLightVBO)
		end
		configCache.confa = newconfa
		configCache.confb = newconfb
	end
	configCache.lastUpdate = now
end

local expavg = 0
local sec = 1
function widget:Update(dt)
	if autoupdate then
		checkConfigUpdates()
	end
	local tus = spGetTimerMicros()
	if predictivePointLightVBO.dirty then
		uploadAllElements(predictivePointLightVBO)
	end

	-- update/handle Cursor Lights!
	local cursorLightsOn = WG.allycursors and WG.allycursors.getLights()
	if cursorLightsOn and not spIsGUIHidden() then -- not drawn while the interface is hidden
		sec = sec + dt
		if sec >= 0.25 then
			sec = 0
			if
				cursorLightAlpha ~= WG.allycursors.getLightStrength()
				or cursorLightRadius ~= WG.allycursors.getLightRadius()
				or cursorLightSelfShadowing ~= WG.allycursors.getLightSelfShadowing()
			then
				cursorLightAlpha = WG.allycursors.getLightStrength()
				cursorLightRadius = WG.allycursors.getLightRadius()
				cursorLightSelfShadowing = WG.allycursors.getLightSelfShadowing()
				InstanceVBOTable.clearInstanceTable(cursorPointLightVBO)
				cursorLights = nil
			end
		end
		if not cursorLights then
			cursorLights = {}
		end
		local cursors, notIdle, visibleCursors = WG.allycursors.getCursors()
		for playerID, cursor in pairs(cursors) do
			local teamColor = teamColors[playerID]
			local visibleToViewer = (not visibleCursors) or visibleCursors[playerID]
			if teamColor and not cursor[8] and notIdle[playerID] and visibleToViewer then
				if not cursorLights[playerID] and not cursor[8] then
					local params = cursorLightParams.lightParamTable -- see lightParamKeyOrder for which key contains what
					params[1], params[2], params[3] = cursor[1], cursor[2] + cursorLightHeight, cursor[3]
					params[4] = cursorLightRadius * 250
					params[9], params[10], params[11] = teamColor[1], teamColor[2], teamColor[3]
					params[12] = cursorLightAlpha * 0.2
					params[20] = cursorLightSelfShadowing and 8 or 0
					cursorLights[playerID] = AddLight(nil, nil, nil, cursorPointLightVBO, params) --pointLightVBO
				else
					if cursor[8] or cursor[7] < 0.01 then
						popElementInstance(cursorPointLightVBO, cursorLights[playerID])
						cursorLights[playerID] = nil
					else
						-- a resting cursor costs no upload
						local lightID = cursorLights[playerID]
						local index = cursorPointLightVBO.instanceIDtoIndex[lightID]
						local offset = index and (index - 1) * cursorPointLightVBO.instanceStep
						local instData = cursorPointLightVBO.instanceData
						local x, y, z = cursor[1], cursor[2] + cursorLightHeight, cursor[3]
						if
							offset
							and (instData[offset + 1] ~= x or instData[offset + 2] ~= y or instData[offset + 3] ~= z)
						then
							updateLightPosition(cursorPointLightVBO, lightID, x, y, z)
						end
					end
				end
			elseif cursorLights[playerID] then
				popElementInstance(cursorPointLightVBO, cursorLights[playerID])
				cursorLights[playerID] = nil
			end
		end
		-- players who left are no longer among the cursors
		for playerID, lightID in pairs(cursorLights) do
			if not cursors[playerID] then
				popElementInstance(cursorPointLightVBO, lightID)
				cursorLights[playerID] = nil
			end
		end
		if cursorPointLightVBO.dirty then
			uploadAllElements(cursorPointLightVBO)
		end
	elseif not cursorLightsOn then
		if cursorLights then
			InstanceVBOTable.clearInstanceTable(cursorPointLightVBO)
			cursorLights = nil
		end
	end

	-- This is the player cursor!
	if showPlayerCursorLight then
		local mx, my, m1, m2, m3, _, camPanning = spGetMouseState()
		local traceType, tracedScreenRay = spTraceScreenRay(mx, my, true)
		if not camPanning and tracedScreenRay ~= nil then
			local params = playerCursorLightParams.lightParamTable
			params[1], params[2], params[3] =
				tracedScreenRay[1], tracedScreenRay[2] + cursorLightHeight, tracedScreenRay[3]
			params[4] = playerCursorLightRadius * 250
			params[12] = playerCursorLightBrightness * 0.1
			AddLight("PLAYERCURSOR", nil, nil, cursorPointLightVBO, params)
		else
			if cursorPointLightVBO.instanceIDtoIndex.PLAYERCURSOR then
				popElementInstance(cursorPointLightVBO, "PLAYERCURSOR")
			end
		end
	end

	updateProjectileLights()
	expavg = expavg * 0.98 + 0.02 * spDiffTimers(spGetTimerMicros(), tus)
	--if spGetGameFrame() % 120 ==0 then spEcho("Update is on average", expavg,'ms') end
end

------------------------------- Drawing all the lights ---------------------------------

local setLightUniforms, drawLightGroup
do
	-- the shader and the uniforms it last drew with: unchanged values and empty light groups cost no calls
	local drawnShader, drawnAttached, drawnShape, drawnNight, drawnIntensity, drawnRadius, drawnShadows

	function setLightUniforms(shader, night, intensity, radius, shadowSamples)
		if shader ~= drawnShader then
			drawnShader, drawnAttached, drawnShape = shader, nil, nil
			drawnNight, drawnIntensity, drawnRadius, drawnShadows = nil, nil, nil, nil
		end
		if night ~= drawnNight then
			drawnNight = night
			shader:SetUniformFloat("nightFactor", night)
		end
		if intensity ~= drawnIntensity then
			drawnIntensity = intensity
			shader:SetUniformFloat("intensityMultiplier", intensity)
		end
		if radius ~= drawnRadius then
			drawnRadius = radius
			shader:SetUniformFloat("radiusMultiplier", radius)
		end
		if shadowSamples ~= drawnShadows then
			drawnShadows = shadowSamples
			shader:SetUniformInt("screenSpaceShadows", shadowSamples)
		end
	end

	function drawLightGroup(vbo, attachedToUnit, shape)
		if vbo.usedElements > 0 then
			local shader = drawnShader --[[@as LuaShader]]
			if attachedToUnit ~= drawnAttached then
				drawnAttached = attachedToUnit
				shader:SetUniformFloat("attachedtounitID", attachedToUnit)
			end
			if shape ~= drawnShape then
				drawnShape = shape
				shader:SetUniformFloat("pointbeamcone", shape)
			end
			vbo:draw()
		end
	end
end

-- local tf = Spring.GetTimerMicros()
function widget:DrawWorld() -- We are drawing in world space, probably a bad idea but hey
	--local t0 = Spring.GetTimerMicros()
	--if true then return end
	if skipdraw then
		return
	end
	if autoupdate then
		local now = spGetTimer()
		if spDiffTimers(now, shaderUpdateCache.lastUpdate) > AUTOUPDATE_SHADER_POLL_INTERVAL then
			deferredLightShader = LuaShader.CheckShaderUpdates(shaderSourceCache, 0) or deferredLightShader
			shaderUpdateCache.lastUpdate = now
		end
	end

	if
		pointLightVBO.usedElements > 0
		or predictivePointLightVBO.usedElements > 0
		or (engineNano.vbo and engineNano.vbo.usedElements > 0)
		or unitPointLightVBO.usedElements > 0
		or beamLightVBO.usedElements > 0
		or unitConeLightVBO.usedElements > 0
		or coneLightVBO.usedElements > 0
		or cursorPointLightVBO.usedElements > 0
		or projectilePointLightVBO.usedElements > 0
		or projectileBeamLightVBO.usedElements > 0
		or projectileConeLightVBO.usedElements > 0
	then
		local devBlend = false
		if autoupdate and (isSinglePlayer or spec) and spGetConfigInt("DevUI", 0) == 1 then
			local alt, ctrl = spGetModKeyState()
			if alt and ctrl then
				-- draw a full-screen black quad first!
				local camX, camY, camZ = spGetCameraPosition()
				local camDirX, camDirY, camDirZ = spGetCameraDirection()
				glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
				glCulling(GL_BACK)
				glDepthTest(false)
				glDepthMask(false) --"BK OpenGL state resets", default is already false, could remove
				glColor(0, 0, 0, 1)
				glPushMatrix()
				glColor(0, 0, 0, 1.0)
				glTranslate(camX + (camDirX * 360), camY + (camDirY * 360), camZ + (camDirZ * 360))
				glBillboard()
				glRect(-5000, -5000, 5000, 5000)
				glPopMatrix()
			end
			devBlend = ctrl and not alt
		end

		if devBlend then
			glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
		else
			glBlending(GL_SRC_ALPHA, GL_ONE)
		end
		--if autoupdate and alt and (not ctrl) and (isSinglePlayer or spec) and devui then return end

		glCulling(GL_BACK)
		glDepthTest(false)
		glDepthMask(false) --"BK OpenGL state resets", default is already false, could remove
		glTexture(0, "$map_gbuffer_zvaltex")
		glTexture(1, "$model_gbuffer_zvaltex")
		glTexture(2, "$map_gbuffer_normtex")
		glTexture(3, "$model_gbuffer_normtex")
		--glTexture(4, "$map_gbuffer_spectex")
		--glTexture(5, "$model_gbuffer_spectex")
		glTexture(6, "$map_gbuffer_difftex")
		glTexture(7, "$model_gbuffer_difftex")
		glTexture(8, noisetex3dcube)
		glTexture(9, blueNoise2D)

		deferredLightShader:Activate()

		-- As the setting goes from 0 to 4, map to 0,8,16,32,64
		local screenSpaceShadowSampleCount = 0
		if screenSpaceShadows > 0 then
			screenSpaceShadowSampleCount = mathMin(64, mathFloor(mathPow(2, screenSpaceShadows) * 4))
		end
		setLightUniforms(
			deferredLightShader,
			nightFactor,
			intensityMultiplier,
			radiusMultiplier,
			screenSpaceShadowSampleCount
		)

		-- Fixed worldpos lights, cursors, projectiles, world lights
		if not spIsGUIHidden() then
			drawLightGroup(cursorPointLightVBO, 0, 0)
		end

		drawLightGroup(pointLightVBO, 0, 0)
		drawLightGroup(predictivePointLightVBO, 0, 0)
		if engineNano.vbo then
			drawLightGroup(engineNano.vbo, 0, 0)
		end
		drawLightGroup(projectilePointLightVBO, 0, 0)

		drawLightGroup(beamLightVBO, 0, 1)
		drawLightGroup(projectileBeamLightVBO, 0, 1)

		drawLightGroup(coneLightVBO, 0, 2)
		drawLightGroup(projectileConeLightVBO, 0, 2)

		-- Unit Attached Lights
		drawLightGroup(unitPointLightVBO, 1, 0)
		drawLightGroup(unitBeamLightVBO, 1, 1)
		drawLightGroup(unitConeLightVBO, 1, 2)

		deferredLightShader:Deactivate()

		for i = 0, 8 do
			glTexture(i, false)
		end
		glCulling(GL_BACK)
		glDepthTest(true)
		--gl.DepthMask(true) --"BK OpenGL state resets", was true but now commented out (redundant set of false states)
		glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	end
	--local t1 = 	Spring.GetTimerMicros()
	--if (Spring.GetDrawFrame() % 50 == 0 ) then
	--	local dt =  Spring.DiffTimers(t1,t0)
	--	spEcho("Deltat is ", dt,'us, so total load should be', dt * Spring.GetFPS() / 10 ,'%')
	--	spEcho("epoch is ", Spring.DiffTimers(t1,tf))
	--end
end

local function dlgl4statsCmd(_, line)
	local engineNanoLights = engineNano.vbo and engineNano.vbo.usedElements or 0
	local gadgetNanoLights = predictivePointLightVBO.usedElements or 0
	spEcho(
		stringFormat(
			"DLGLStats Total=%d PBC=(%d,%d,%d) unitPBC=(%d,%d,%d) projPBC=(%d,%d,%d) Nano=(%d engine,%d gadget,%d total,%d peak/%d cap,%d offscreen/%d quota) batches=%d events=(%d spawn/%d accepted,%d sampled,%d framecap,%d activecap,%d offscreen-cap,%d update,%d expire,%d remove) uploads=(%d append,%d correction) Cursor=%d",
			numAddLights,
			pointLightVBO.usedElements,
			beamLightVBO.usedElements,
			coneLightVBO.usedElements,
			unitPointLightVBO.usedElements,
			unitBeamLightVBO.usedElements,
			unitConeLightVBO.usedElements,
			projectilePointLightVBO.usedElements,
			projectileBeamLightVBO.usedElements,
			projectileConeLightVBO.usedElements,
			engineNanoLights,
			gadgetNanoLights,
			engineNanoLights + gadgetNanoLights,
			engineNano.activePeak,
			engineNano.maxActive,
			engineNano.offscreenActive,
			engineNano.maxOffscreenActive,
			engineNano.batchCount,
			engineNano.spawnCount,
			engineNano.acceptedSpawnCount,
			engineNano.sampleRejectedCount,
			engineNano.frameCapRejectedCount,
			engineNano.activeCapRejectedCount,
			engineNano.offscreenCapRejectedCount,
			engineNano.updateCount,
			engineNano.expiryCount,
			engineNano.removeCount,
			engineNano.appendUploadCount,
			engineNano.correctionUploadCount,
			cursorPointLightVBO.usedElements
		)
	)
	return true
end

local function dlgl4skipdrawCmd(_, line)
	skipdraw = not skipdraw
	spEcho("Deferred Rendering GL4 skipdraw set to", skipdraw)
	return true
end

function widget:Initialize()
	widgetHandler:AddAction("dlgl4stats", dlgl4statsCmd, nil, "t")
	widgetHandler:AddAction("dlgl4skipdraw", dlgl4skipdrawCmd, nil, "t")

	BAR.Debug.TraceEcho("Initialize DLGL4")
	if
		spGetConfigString("AllowDeferredMapRendering") == "0"
		or spGetConfigString("AllowDeferredModelRendering") == "0"
	then
		spEcho(
			"Deferred Rendering (gfx_deferred_rendering.lua) requires  AllowDeferredMapRendering and AllowDeferredModelRendering to be enabled in springsettings.cfg!"
		)
		widgetHandler:RemoveWidget()
		return
	end
	if not LoadLightConfig() then
		widgetHandler:RemoveWidget()
		return
	end

	if initGL4() == false then
		return
	end
	gameFrame = spGetGameFrame() -- the lights added below start now, also when loaded mid-game

	local success, mapinfo = pcall(VFS.Include, "mapinfo.lua") -- load mapinfo.lua confs

	if nightFactor ~= 1 then
		local nightLightingParams = {}
		for _, v in ipairs(adjustfornight) do
			nightLightingParams[v] = mapinfo.lighting[stringLower(v)]
			if nightLightingParams[v] ~= nil then
				for k2, v2 in pairs(nightLightingParams[v]) do
					if tonumber(v2) then
						if stringFind(v, "unit", nil, true) then
							nightLightingParams[v][k2] = v2 * nightFactor * unitNightFactor
						else
							nightLightingParams[v][k2] = v2 * nightFactor
						end
					end
				end
			else
				spEcho("Deferred Lights GL4: Warning: This map does not specify ", v, "in mapinfo.lua!")
			end
		end
		spSetSunLighting(nightLightingParams)
	end

	if addrandomlights then
		math.randomseed(1)
		for i = 1, 1 do
			AddRandomLight(mathRandom())
		end
	end

	if WG.unittrackerapi and WG.unittrackerapi.visibleUnits then
		widget:VisibleUnitsChanged(WG.unittrackerapi.visibleUnits, nil)
	end

	local allFeatures = spGetAllFeatures()
	local allFeaturesLen = #allFeatures
	for i = 1, allFeaturesLen do
		widget:FeatureCreated(allFeatures[i], true)
	end
	for _, vbo in pairs(lightVBOMap) do
		if vbo.dirty then
			uploadAllElements(vbo)
		end
	end

	WG.lightsgl4 = {}
	WG.lightsgl4.AddPointLight = AddPointLight
	WG.lightsgl4.AddBeamLight = AddBeamLight
	WG.lightsgl4.AddConeLight = AddConeLight
	WG.lightsgl4.AddLight = AddLight
	WG.lightsgl4.RemoveLight = RemoveLight
	WG.lightsgl4.GetLightVBO = GetLightVBO

	WG.lightsgl4.IntensityMultiplier = function(value)
		intensityMultiplier = value
	end
	WG.lightsgl4.RadiusMultiplier = function(value)
		radiusMultiplier = value
	end
	WG.lightsgl4.ScreenSpaceShadows = function(value)
		screenSpaceShadows = value
	end

	WG.lightsgl4.ShowPlayerCursorLight = function(value)
		showPlayerCursorLight = value
		-- Remove the player's cursor light on disabling this feature
		if not showPlayerCursorLight and cursorPointLightVBO.instanceIDtoIndex.PLAYERCURSOR then
			popElementInstance(cursorPointLightVBO, "PLAYERCURSOR")
		end
	end
	WG.lightsgl4.PlayerCursorLightRadius = function(value)
		playerCursorLightRadius = value
	end
	WG.lightsgl4.PlayerCursorLightBrightness = function(value)
		playerCursorLightBrightness = value
	end

	widgetHandler:RegisterGlobal("AddPointLight", WG.lightsgl4.AddPointLight)
	widgetHandler:RegisterGlobal("AddBeamLight", WG.lightsgl4.AddBeamLight)
	widgetHandler:RegisterGlobal("AddConeLight", WG.lightsgl4.AddConeLight)
	widgetHandler:RegisterGlobal("AddLight", WG.lightsgl4.AddLight)
	widgetHandler:RegisterGlobal("RemoveLight", WG.lightsgl4.RemoveLight)
	widgetHandler:RegisterGlobal("GetLightVBO", WG.lightsgl4.GetLightVBO)
	widgetHandler:RegisterGlobal("TreeFelled", TreeFelled)

	-- Gadget bridge: gfx_environmental_lightning_gl4 (a gadget, no WG access) flashes
	-- a short-lived point light at each lightning burst origin via Script.LuaUI.
	-- The gadget owns all tuning (see its lightning configs); this just forwards the
	-- already-resolved values to AddPointLight. r2/g2/b2 = same color so the light
	-- does not animate toward black; sustain holds full brightness before the fade.
	-- Args: x,y,z, radius, r,g,b,a, lifetime, sustain, modelfactor, specular,
	--       scattering, lensflare, spawnframe.
	WG.lightsgl4.EnvLightningPointLight = function(
		x,
		y,
		z,
		radius,
		r,
		g,
		b,
		a,
		lifetime,
		sustain,
		modelfactor,
		specular,
		scattering,
		lensflare,
		spawnframe
	)
		AddPointLight(
			nil,
			nil,
			nil,
			pointLightVBO,
			x,
			y,
			z,
			radius,
			r,
			g,
			b,
			a, -- color + brightness
			r,
			g,
			b,
			0, -- r2,g2,b2 = same color, colortime 0
			modelfactor,
			specular,
			scattering,
			lensflare, -- light surface response
			spawnframe,
			lifetime,
			sustain
		) -- spawnframe, lifetime, sustain (auto-expire)
	end
	widgetHandler:RegisterGlobal("EnvLightningPointLight", WG.lightsgl4.EnvLightningPointLight)

	-- Gadget bridge: predictive nano point lights. Gadget sends one spawn event
	-- per selected particle, plus sparse correction events when trajectory
	-- changes (homing / terrain correction). Widget integrates in-between.
	WG.lightsgl4.EnvNanoBallisticLightSpawn = function(
		instanceID,
		x,
		y,
		z,
		vx,
		vy,
		vz,
		radius,
		r,
		g,
		b,
		a,
		lifetime,
		sustain,
		modelfactor,
		specular,
		scattering,
		lensflare,
		spawnframe,
		updateEvery,
		correctionMinFrames
	)
		if not instanceID or not lifetime or lifetime < 1 then
			return false
		end
		local sf = spawnframe or gameFrame
		local lightparams = {
			x,
			y,
			z,
			radius,
			vx,
			vy,
			vz,
			1.0,
			r,
			g,
			b,
			a,
			modelfactor or 0.35,
			specular or 0.15,
			scattering or 0.25,
			lensflare or 0,
			sf,
			lifetime,
			sustain or lifetime,
			0,
			r,
			g,
			b,
			0,
			0,
			0,
			0,
			0,
			0,
		}
		AddLight(instanceID, nil, nil, predictivePointLightVBO, lightparams)
		return true
	end
	-- Batched form of EnvNanoBallisticLightSpawn: `batch` is a flat array of
	-- `count` records, each carrying the same 19 leading arguments as the
	-- single-light call. One cross-VM call and one contiguous VBO upload per
	-- sim frame instead of one of each per light.
	WG.lightsgl4.EnvNanoBallisticLightSpawnBatch = function(batch, count)
		if type(batch) ~= "table" or not count or count < 1 then
			return false
		end
		local vbo = predictivePointLightVBO
		local wasDirty = vbo.dirty
		local appendStart = vbo.usedElements
		local o = 0
		for _ = 1, count do
			local instanceID = batch[o + 1]
			local lifetime = batch[o + 13]
			if instanceID and lifetime and lifetime >= 1 then
				local r, g, b = batch[o + 9], batch[o + 10], batch[o + 11]
				local lightparams = {
					batch[o + 2],
					batch[o + 3],
					batch[o + 4],
					batch[o + 8],
					batch[o + 5],
					batch[o + 6],
					batch[o + 7],
					1.0,
					r,
					g,
					b,
					batch[o + 12],
					batch[o + 15] or 0.35,
					batch[o + 16] or 0.15,
					batch[o + 17] or 0.25,
					batch[o + 18] or 0,
					batch[o + 19] or gameFrame,
					lifetime,
					batch[o + 14] or lifetime,
					0,
					r,
					g,
					b,
					0,
					0,
					0,
					0,
					0,
					0,
				}
				AddLight(instanceID, nil, nil, vbo, lightparams, true)
			end
			o = o + 19
		end
		if vbo.usedElements > appendStart then
			uploadElementRange(vbo, appendStart, vbo.usedElements)
		end
		-- The noUpload pushes flagged the table dirty; the range upload above
		-- already covered them, so don't trigger a full re-upload in Update.
		vbo.dirty = wasDirty
		return true
	end
	WG.lightsgl4.EnvNanoBallisticLightCorrect = function(instanceID, x, y, z, vx, vy, vz, frame)
		local f = frame or gameFrame
		local elementIndex = predictivePointLightVBO.instanceIDtoIndex[instanceID]
		if not elementIndex then
			return false
		end
		local instanceIndex = (elementIndex - 1) * predictivePointLightVBO.instanceStep
		local instData = predictivePointLightVBO.instanceData
		instData[instanceIndex + 1] = x
		instData[instanceIndex + 2] = y
		instData[instanceIndex + 3] = z
		instData[instanceIndex + 5] = vx
		instData[instanceIndex + 6] = vy
		instData[instanceIndex + 7] = vz
		instData[instanceIndex + 8] = 1.0
		instData[instanceIndex + spawnFramePos] = f
		-- Upload just this light. Flagging the table dirty instead would make
		-- widget:Update re-upload every predictive light for each correction.
		uploadElementRange(predictivePointLightVBO, elementIndex - 1, elementIndex)
		return true
	end
	WG.lightsgl4.EnvNanoBallisticLightFade = function(instanceID, frame, fadeFrames)
		local f = frame or gameFrame
		local elementIndex = predictivePointLightVBO.instanceIDtoIndex[instanceID]
		if not elementIndex then
			return false
		end
		local ff = mathFloor(fadeFrames or 1)
		if ff < 1 then
			ff = 1
		end
		local instanceIndex = (elementIndex - 1) * predictivePointLightVBO.instanceStep
		local instData = predictivePointLightVBO.instanceData
		instData[instanceIndex + spawnFramePos] = f
		instData[instanceIndex + 18] = ff
		instData[instanceIndex + 19] = 0
		local deathtime = math_ceil(f + ff)
		if lightRemoveQueue[deathtime] == nil then
			lightRemoveQueue[deathtime] = {}
		end
		lightRemoveQueue[deathtime][instanceID] = predictivePointLightVBO
		uploadElementRange(predictivePointLightVBO, elementIndex - 1, elementIndex)
		return true
	end
	WG.lightsgl4.EnvNanoBallisticLightRemove = function(instanceID)
		if predictivePointLightVBO.instanceIDtoIndex[instanceID] then
			popElementInstance(predictivePointLightVBO, instanceID)
		end
		return true
	end
	-- Batched forms of Correct and Remove: `batch` carries `count` records of
	-- 8 values (same order as EnvNanoBallisticLightCorrect) or `count` ids.
	WG.lightsgl4.EnvNanoBallisticLightCorrectBatch = function(batch, count)
		if type(batch) ~= "table" or not count or count < 1 then
			return false
		end
		local vbo = predictivePointLightVBO
		local idToIndex = vbo.instanceIDtoIndex
		local instData = vbo.instanceData
		local step = vbo.instanceStep
		local o = 0
		for _ = 1, count do
			local elementIndex = idToIndex[batch[o + 1]]
			if elementIndex then
				local base = (elementIndex - 1) * step
				instData[base + 1] = batch[o + 2]
				instData[base + 2] = batch[o + 3]
				instData[base + 3] = batch[o + 4]
				instData[base + 5] = batch[o + 5]
				instData[base + 6] = batch[o + 6]
				instData[base + 7] = batch[o + 7]
				instData[base + 8] = 1.0
				instData[base + spawnFramePos] = batch[o + 8] or gameFrame
				uploadElementRange(vbo, elementIndex - 1, elementIndex)
			end
			o = o + 8
		end
		return true
	end
	WG.lightsgl4.EnvNanoBallisticLightRemoveBatch = function(ids, count)
		if type(ids) ~= "table" or not count or count < 1 then
			return false
		end
		local vbo = predictivePointLightVBO
		local idToIndex = vbo.instanceIDtoIndex
		for i = 1, count do
			local id = ids[i]
			if idToIndex[id] then
				popElementInstance(vbo, id)
			end
		end
		return true
	end
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightSpawn", WG.lightsgl4.EnvNanoBallisticLightSpawn)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightSpawnBatch", WG.lightsgl4.EnvNanoBallisticLightSpawnBatch)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightCorrectBatch", WG.lightsgl4.EnvNanoBallisticLightCorrectBatch)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightRemoveBatch", WG.lightsgl4.EnvNanoBallisticLightRemoveBatch)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightCorrect", WG.lightsgl4.EnvNanoBallisticLightCorrect)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightFade", WG.lightsgl4.EnvNanoBallisticLightFade)
	widgetHandler:RegisterGlobal("EnvNanoBallisticLightRemove", WG.lightsgl4.EnvNanoBallisticLightRemove)
end

if autoupdate then
	function widget:DrawScreen()
		if deferredLightShader.DrawPrintf then
			deferredLightShader.DrawPrintf()
		end
	end
end

function widget:UnitScriptLight(unitID, unitDefID, lightIndex, param)
	UnitScriptLight(unitID, unitDefID, lightIndex, param)
end
--------------------------- Ingame Configurables -------------------

function widget:GetConfigData(_) -- Called by RemoveWidget
	local savedTable = {
		intensityMultiplier = intensityMultiplier,
		radiusMultiplier = radiusMultiplier,
		screenSpaceShadows = screenSpaceShadows,
		showPlayerCursorLight = showPlayerCursorLight,
		playerCursorLightRadius = playerCursorLightRadius,
		playerCursorLightBrightness = playerCursorLightBrightness,
	}
	return savedTable
end

function widget:SetConfigData(data) -- Called on load (and config change), just before Initialize!
	if data.intensityMultiplier ~= nil then
		intensityMultiplier = data.intensityMultiplier
	end
	if data.radiusMultiplier ~= nil then
		radiusMultiplier = data.radiusMultiplier
	end
	if data.screenSpaceShadows ~= nil then
		screenSpaceShadows = data.screenSpaceShadows
	end
	if data.showPlayerCursorLight ~= nil then
		showPlayerCursorLight = data.showPlayerCursorLight
	end
	if data.playerCursorLightRadius ~= nil then
		playerCursorLightRadius = data.playerCursorLightRadius
	end
	if data.playerCursorLightBrightness ~= nil then
		playerCursorLightBrightness = data.playerCursorLightBrightness
	end
end

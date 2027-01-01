--------------------------------------------------------------------------------
-- Fire GL4
-- GPU-instanced fire / smoke / ember particle system with a reusable API.
--
--  * Provides GG.Fire so other (unsynced) gadgets can spawn fire effects
--    instead of relying on engine CEG effects.
--  * Three particle "types":
--        0 = fire flame   (fire texture atlas, light buoyancy, grows)
--        1 = smoke        (smoke texture atlas, strong buoyancy, long-lived)
--        2 = ember        (procedural glowing dot, rises with strong wobble
--                          and a flickering "flaky" alpha)
--  * Automatic fire-hit damage effect: when a unit is hit by a Flame
--    weapontype weapon it gains a fire+smoke emitter ATTACHED to the
--    unit, so the spawn location follows the unit while it keeps burning.
--    Embers are reserved for tree fires (see treeFire below); generic
--    SpawnFire callers can opt in with opts.embers = true / opts.emberRate.
--    Each fresh hit refreshes the burn timer.
--  * Automatic wreckage effect: when a unit that leaves a corpse dies, a
--    short fire + longer smoke emitter is spawned at the wreckage position.
--
-- Modeled on gfx_flamethrower_gl4.lua (Floris) for the GL4 instancing pipeline,
-- but particles live in a ring buffer (see 'Particle pool' below).
--------------------------------------------------------------------------------

if gadgetHandler:IsSyncedCode() then
	return
end

function gadget:GetInfo()
	return {
		name = "Fire GL4",
		desc = "GL4 instanced fire/smoke/ember particle effects + GG.Fire API",
		author = "Floris",
		date = "May 2026",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Localized engine functions
--------------------------------------------------------------------------------
local spEcho = Spring.Echo
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spGetSpectatingState = Spring.GetSpectatingState
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitLosState = Spring.GetUnitLosState
local spIsPosInAirLos = Spring.IsPosInAirLos
local spIsSphereInView = Spring.IsSphereInView
local spGetWind = Spring.GetWind
local spGetFPS = Spring.GetFPS
-- Unsynced-only: forces a feature's draw matrix to refresh each frame so that
-- synced SetFeatureDirection spins (e.g. falling trees) are actually rendered.
local spSetFeatureAlwaysUpdateMatrix = Spring.SetFeatureAlwaysUpdateMatrix

local glBlending = gl.Blending
local glTexture = gl.Texture
local glDepthTest = gl.DepthTest
local glDepthMask = gl.DepthMask
local glCulling = gl.Culling

local GL_ONE = GL.ONE
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA
local GL_SRC_ALPHA = GL.SRC_ALPHA

local mathRandom = math.random
local mathMin = math.min
local mathMax = math.max
local mathFloor = math.floor
local mathCeil = math.ceil
local mathSqrt = math.sqrt
local mathSin = math.sin
local mathCos = math.cos
local mathPi = math.pi
local mathHuge = math.huge
local TWO_PI = mathPi * 2
---@diagnostic disable-next-line: undefined-global
local ScriptLuaUI = Script.LuaUI

local reclaimedWeaponDefID = Game and Game.envDamageTypes and Game.envDamageTypes.Reclaimed
local selfdWeaponDefID = Game and Game.envDamageTypes and Game.envDamageTypes.SelfD

local LuaShader = gl.LuaShader

local function isFinite(v)
	return v and v == v and v > -mathHuge and v < mathHuge
end

--------------------------------------------------------------------------------
-- CONFIG
--------------------------------------------------------------------------------
local CONFIG = {
	enabled = true --[[@as boolean]],
	maxParticles = 6000, -- VBO capacity / hard cap

	-- Fire (ptype 0)
	fireSizeBase = 8.0,
	fireSizeRand = 6.0,
	fireGrowth = 4,
	fireBuoyancy = 8.5, -- shader rise: FIRE_BUOY * t*t
	fireLifeMin = 8,
	fireLifeSpan = 12, -- life in [min, min+span]
	fireAlpha = 0.95,
	fireBrightness = 1.55,
	fireWobbleMin = 0.5,
	fireWobbleMax = 2.5,

	-- Smoke (ptype 1)
	smokeSizeBase = 3.0,
	smokeSizeRand = 3.3,
	smokeGrowth = 4.0,
	smokeBuoyancy = 0.02, -- shader rise: SMOKE_BUOY * age*age
	smokeLifeMin = 40,
	smokeLifeSpan = 70,
	smokeAlpha = 0.2,
	smokeWobble = 3.5,
	smokeTint = { 0.3, 0.28, 0.26 },
	smokeUpVelMin = 0.20,
	smokeUpVelSpan = 0.30,

	-- Ember (ptype 2) -- upward wobbly flaky glowing flecks
	emberSizeBase = 2.0,
	emberSizeRand = 1.6,
	emberGrowth = 0.0,
	emberBuoyancy = 0.004,
	emberLifeMin = 16,
	emberLifeSpan = 26,
	emberAlpha = 0.9,
	emberBrightness = 1.5,
	emberWobble = 1.6, -- strong constant wobble => flaky drifting
	emberVyMin = 1.8,
	emberVySpan = 3.0,

	-- Wind influence
	windFlameMult = 0.0008,
	windSmokeMult = 0.0030,
	windEmberMult = 0.0016,

	-- Default emitter timings (frames @30Hz)
	unitFireFrames = 40, -- how long after a hit a unit keeps burning
	unitSmokeExtra = 120, -- smoke lingers this much longer than the fire
	wreckFireFrames = 30, -- ~1s strong fire on wreckage
	wreckFireFadeTail = 60, -- ~2s diminishing fire after the strong phase
	wreckSmokeFrames = 320, -- long smoke on wreckage
	wreckBridgeFrames = 22, -- short bridge fire while waiting for corpse spawn
	wreckAwaitFrames = 240, -- max wait for delayed corpse spawn (long death animations)

	unitDeathLifeMult = 1.2, -- global multiplier for how long unit death fire effects last (stacks with ftDurationMult and sdDurationMult)

	-- Bonus multipliers for flamethrower units (stacks on top of other multipliers)
	ftScaleMult = 2.0, -- extra fire duration when a flamethrower unit dies
	ftDurationMult = 1.2, -- extra fire duration when a flamethrower unit dies

	-- Bonus multipliers for self-destructed units (stacks on top of other multipliers)
	sdScaleMult = 1.4, -- extra visual scale when a unit self-destructs
	sdDurationMult = 1.2, -- extra fire duration when a unit self-destructs

	-- Default emitter emission rates (particles per sim frame, fractional ok)
	fireRate = 1.1,
	smokeRate = 0.35,
	-- Generic embers are OFF by default: unit-hit and wreckage fires spawn none.
	-- This rate only applies to SpawnFire callers that pass opts.embers = true
	-- (or an explicit opts.emberRate). Tree fires use treeFire.emberRate.
	emberRate = 0.5,

	-- Tree fire: a column of flame that grows up a burning tree and topples
	-- with it into a line of fire on the ground (driven by gfx_tree_feller).
	treeFire = {
		growFrames = 55, -- fallback climb time if synced sends none
		startHeightFrac = 0.18, -- fire height at ignite (fraction of tree height)
		canopyFrac = 0.60, -- default height fraction of canopy (where fuel is)
		trunkRadiusFrac = 0.18, -- trunk radius vs canopy radius
		radiusMult = 0.72, -- tighten tree fire into a denser core instead of a broad sheet
		fireRate = 1.55,
		smokeRate = 0.5,
		emberRate = 0.42,
		fireSizeMult = 0.4, -- individual flames are small; volume comes from many particles
		smokeAlphaMult = 0.67,
		smokeSizeMult = 1.206,
		smokeTail = 150, -- smoke lingers this long after the fire stops
		light = {
			intervalMin = 4, -- minimum frames between deferred-light pulses
			intervalJitter = 4, -- extra randomized frame spacing (0..n)
			lifeFrames = 12, -- per-pulse light lifetime in frames
			lifeJitter = 5, -- random extra lifetime (0..n)
			sustainFrac = 0.2, -- hold full intensity for this life fraction
			radiusCanopyMult = 2.6,
			radiusHeightMult = 0.35,
			brightnessBase = 0.1,
			secondaryBrightnessMult = 0.6,
			heightOffset = 45,
			modelFactor = 0.45,
			specular = 0.8,
			scattering = 1.0,
			lensflare = 0.0,
		},
	},

	-- Generic fire (unit/wreck/spawned) deferred lighting pulses.
	fireLight = {
		intervalMin = 6,
		intervalJitter = 6,
		lifeFrames = 12,
		lifeJitter = 4,
		sustainFrac = 0.25,
		radiusMult = 1.7,
		radiusScaleMult = 17.0,
		brightnessBase = 0.2,
		secondaryBrightnessMult = 0.55,
		heightOffset = 12,
		modelFactor = 0.45,
		specular = 0.8,
		scattering = 1.0,
		lensflare = 0.0,
	},

	-- Culling
	cullPad = 60,
}

if not CONFIG.enabled then
	function gadget:Initialize()
		gadgetHandler:RemoveGadget()
	end
	return
end

--------------------------------------------------------------------------------
-- Shaders
--------------------------------------------------------------------------------
local vsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 10000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

uniform vec3 windVelocity;

layout (location = 0) in vec4 position_xy_uv;

layout (location = 1) in vec4 worldPos;    // xyz spawn pos, w birthFrame
layout (location = 2) in vec4 velLife;     // xyz initial vel, w lifetime frames
layout (location = 3) in vec4 sizeData;    // x baseSize, y type (0 fire,1 smoke,2 ember), z seed, w rotation
layout (location = 4) in vec4 tintAlpha;   // rgb tint, a alpha multiplier

out DataVS {
	vec2 texCoords;
	vec4 particleColor;
	float animFrame;
	float rowVariant;
	flat float ptype;
};

void main() {
	float currentFrame = timeInfo.x + timeInfo.w;
	float age = currentFrame - worldPos.w;
	float life = velLife.w;
	float t = clamp(age / life, 0.0, 1.0);

	if (t >= 1.0 || age < 0.0) {
		gl_Position = vec4(-9999.0);
		particleColor = vec4(0.0);
		texCoords = vec2(0.0);
		animFrame = 0.0;
		rowVariant = 0.0;
		ptype = 0.0;
		return;
	}

	float type = sizeData.y;
	float seed = sizeData.z;
	float baseSize = sizeData.x;

	// Drag-integrated forward motion
	float drag = exp(age * -0.10);
	float dragFactor = (1.0 - drag) * 10.0; // 1 / 0.10
	vec3 pos = worldPos.xyz + velLife.xyz * dragFactor;

	// Per-type vertical buoyancy
	if (type < 0.5) {
		pos.y += FIRE_BUOY * t * t;
	} else if (type < 1.5) {
		pos.y += SMOKE_BUOY * age * age;
	} else {
		pos.y += EMBER_BUOY * age * age;
	}

	// Wind drift
	float windMult = (type < 0.5) ? WIND_FLAME_MULT
				   : ((type < 1.5) ? WIND_SMOKE_MULT : WIND_EMBER_MULT);
	pos.x += windVelocity.x * age * windMult;
	pos.z += windVelocity.z * age * windMult;

	// Turbulence
	float wobAmp;
	if (type < 0.5) {
		wobAmp = mix(FIRE_WOBBLE_MIN, FIRE_WOBBLE_MAX, t);
	} else if (type < 1.5) {
		wobAmp = SMOKE_WOBBLE * t;
	} else {
		wobAmp = EMBER_WOBBLE;
	}
	float ph = seed * 6.283185;
	float aw = (type > 1.5) ? 0.30 : 0.11; // embers wobble faster (flaky)
	pos.x += sin(age * aw + ph * 2.7) * wobAmp;
	pos.z += cos(age * (aw * 0.85) + ph * 3.8) * wobAmp;
	pos.y += sin(age * (aw * 0.65) + ph * 1.7) * wobAmp * 0.35;

	// Size growth varies by type
	float growth;
	if (type < 0.5) growth = FIRE_GROWTH;
	else if (type < 1.5) growth = SMOKE_GROWTH;
	else growth = EMBER_GROWTH;
	float curve = t * (1.0 + t * 0.6);
	float size = baseSize * (1.0 + curve * growth);
	if (type > 1.5) size = baseSize * (1.0 - t * 0.45); // embers shrink as they cool

	// Billboard (camera-aligned, with rotation)
	vec3 camRight = cameraViewInv[0].xyz;
	vec3 camUp    = cameraViewInv[1].xyz;
	float rotSpeed = (seed - 0.5) * 0.8;
	float rot = sizeData.w + age * rotSpeed * 0.02;
	float cr = cos(rot);
	float sr = sin(rot);
	vec3 rR =  camRight * cr + camUp * sr;
	vec3 rU = -camRight * sr + camUp * cr;
	vec3 off = (rR * position_xy_uv.x + rU * position_xy_uv.y) * size;

	gl_Position = cameraViewProj * vec4(pos + off, 1.0);
	texCoords = position_xy_uv.zw;
	ptype = type;

	vec3 col = tintAlpha.rgb;

	// Alpha curve: ease-in, long mid, soft fade-out.
	float aIn  = clamp(t * 8.0, 0.0, 1.0);
	float aOut = 1.0 - smoothstep(0.6, 1.0, t);
	float a = tintAlpha.a * aIn * aOut;

	// Ember flaky flicker
	if (type > 1.5) {
		float fl = 0.55 + 0.45 * sin(age * 0.9 + ph * 5.0);
		a *= clamp(fl, 0.0, 1.0);
	}

	particleColor = vec4(col, a);

	// Animation atlas frame selection
	if (type < 0.5) {
		// fire atlas (8 cols x 12 rows; 6 variants of 16 frames spanning 2 rows each)
		animFrame = floor(t * 15.0 + 0.5);
		rowVariant = floor(seed * 6.0);
	} else {
		// smoke atlas (8 cols x 8 rows)
		float rawFrame = age * 0.13 + seed * 8.0;
		animFrame = mod(floor(rawFrame), 8.0);
		rowVariant = floor(seed * 8.0);
	}
}
]]

local fsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 20000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

uniform sampler2D fireTex;
uniform sampler2D smokeTex;
uniform vec4 fireRect;
uniform vec4 smokeRect;

in DataVS {
	vec2 texCoords;
	vec4 particleColor;
	float animFrame;
	float rowVariant;
	flat float ptype;
};

out vec4 fragColor;

void main() {
	if (particleColor.a <= 0.001) discard;

	vec3 color;
	float a;

	if (ptype > 1.5) {
		// Ember: procedural glowing radial disc, no texture sample.
		vec2 d = texCoords - vec2(0.5);
		float r2 = dot(d, d) * 4.0;
		float core = exp(-r2 * 4.0);
		float halo = exp(-r2 * 1.6) * 0.4;
		float shape = core + halo;
		color = mix(particleColor.rgb, vec3(1.0, 0.95, 0.7), core * 0.5);
		a = shape * particleColor.a;
	} else if (ptype < 0.5) {
		// fire (8 cols x 12 rows; each 16-frame variant spans 2 consecutive rows)
		float fireFrame = clamp(floor(animFrame + 0.5), 0.0, 15.0);
		float fireCol = mod(fireFrame, 8.0);
		float fireRow = clamp(floor(rowVariant + 0.5), 0.0, 5.0) * 2.0 + floor(fireFrame * 0.125);
		vec2 uv = vec2(
			(fireCol + texCoords.x) * 0.125,
			(fireRow + texCoords.y) * (1.0 / 12.0)
		);
		vec4 texSample = texture(fireTex, fireRect.xy + uv * fireRect.zw);
		color = particleColor.rgb * texSample.rgb;
		float coreBright = texSample.r * texSample.r;
		color += coreBright * particleColor.rgb * 0.6;
		a = texSample.a * particleColor.a;
	} else {
		// smoke
		vec2 uv = vec2(
			(animFrame + texCoords.x) * 0.125,
			(clamp(rowVariant, 0.0, 7.0) + texCoords.y) * 0.125
		);
		vec4 texSample = texture(smokeTex, smokeRect.xy + uv * smokeRect.zw);
		color = particleColor.rgb * texSample.rgb;
		a = texSample.a * particleColor.a;
	}

	// Premultiplied additive-friendly output
	fragColor = vec4(color * a, a);
	if (fragColor.a < 0.004) discard;
}
]]

--------------------------------------------------------------------------------
-- GL state
--------------------------------------------------------------------------------
local fireTexture = "bitmaps/projectiletextures/BARFlame02.tga"
local smokeTexture = "bitmaps/projectiletextures/smoke-beh-anim.tga"

---@type InstanceVBOTable?
local particleVBO = nil
local particleShader = nil
local hasLightBridge = false -- LuaUI point-light bridge present, refreshed each fire frame

local cachedGameFrame = 0
local cachedAllyTeamID = spGetMyAllyTeamID()
local cachedFullView = select(2, spGetSpectatingState()) or false
local windX, windZ = 0.0, 0.0

local MAX_PARTICLES = CONFIG.maxParticles

--------------------------------------------------------------------------------
-- Particle pool
--------------------------------------------------------------------------------
-- The VBO is one ring buffer. Slots are written in ring order and never
-- compacted: the vertex shader hides a particle once its lifetime is over, so a
-- dead slot just waits to be overwritten. Spawns skip slots that are still alive,
-- and a frame's writes reach the GPU as a few range uploads instead of one upload
-- per spawn plus one per expiry.
local PARTICLE_STRIDE = 16
local SPLIT_RUN = 4 -- skipping more live slots than this starts a new upload range

local particleData ---@type number[] particleVBO.instanceData, PARTICLE_STRIDE floats per slot
local slotDeath = {} -- [slot] = frame the particle is gone
local deathTally = {} -- [frame] = number of particles gone that frame
local liveCount = 0
local sweptFrame = 0
local ringPos = 1 -- next slot to try
local ringHigh = 0 -- highest slot written since the pool was last empty
local scanLeft = 0 -- slots the spawn scan may still visit this frame
local ringFull = false
local rangeStart, rangeEnd -- pending upload range in slots

local function initParticlePool()
	particleData = particleVBO.instanceData
	for i = 1, MAX_PARTICLES do
		particleData[(i - 1) * PARTICLE_STRIDE + 4] = -1e6 -- birth frame far in the past: hidden until written
		slotDeath[i] = 0
	end
	particleVBO.instanceVBO:Upload(particleData)
	sweptFrame = Spring.GetGameFrame()
end

local function flushRange()
	if not rangeStart then
		return
	end
	local lo = rangeStart - 1
	particleVBO.instanceVBO:Upload(particleData, nil, lo, lo * PARTICLE_STRIDE + 1, rangeEnd * PARTICLE_STRIDE)
	rangeStart = nil
end

-- Retire particles whose lifetime ended and reset the per-frame scan budget.
local function beginPoolFrame(n)
	local live = liveCount
	for f = sweptFrame + 1, n do
		local d = deathTally[f]
		if d then
			live = live - d
			deathTally[f] = nil
		end
	end
	sweptFrame = n
	liveCount = live
	if live == 0 then
		ringPos = 1
		ringHigh = 0
	end
	ringFull = live >= MAX_PARTICLES
	scanLeft = MAX_PARTICLES
end

-- Finds the next dead slot at or after the ring pointer. Returns the slot and the
-- number of live slots skipped, or nil once the frame's scan budget (one lap) is spent.
local function claimSlot(now)
	local slot = ringPos
	local budget = scanLeft
	local stop = slot + budget - 1
	if stop > MAX_PARTICLES then
		stop = MAX_PARTICLES
	end
	for s = slot, stop do
		if slotDeath[s] <= now then
			scanLeft = budget - (s - slot + 1)
			return s, s - slot
		end
	end
	budget = budget - (stop - slot + 1)
	if stop == MAX_PARTICLES and budget > 0 then
		flushRange()
		local skippedTail = MAX_PARTICLES - slot + 1
		for s = 1, budget do
			if slotDeath[s] <= now then
				scanLeft = budget - s
				return s, skippedTail + s - 1
			end
		end
		ringPos = budget + 1
	else
		ringPos = (stop < MAX_PARTICLES) and (stop + 1) or 1
	end
	scanLeft = 0
	ringFull = true
	return nil
end

-- Returns false once the pool has no free slot left this frame.
local function spawnParticle(px, py, pz, vx, vy, vz, size, ptype, life, r, g, b, alpha)
	if ringFull then
		return false
	end
	local now = cachedGameFrame
	local slot, skipped = claimSlot(now)
	if not slot then
		return false
	end
	if skipped > SPLIT_RUN then
		flushRange()
	end

	local o = (slot - 1) * PARTICLE_STRIDE
	local d = particleData
	d[o + 1] = px
	d[o + 2] = py
	d[o + 3] = pz
	d[o + 4] = now
	d[o + 5] = vx
	d[o + 6] = vy
	d[o + 7] = vz
	d[o + 8] = life
	d[o + 9] = size
	d[o + 10] = ptype
	d[o + 11] = mathRandom()
	d[o + 12] = (mathRandom() * 2 - 1) * mathPi
	d[o + 13] = r
	d[o + 14] = g
	d[o + 15] = b
	d[o + 16] = alpha

	local deathFrame = now + mathCeil(life) + 2
	slotDeath[slot] = deathFrame
	deathTally[deathFrame] = (deathTally[deathFrame] or 0) + 1
	liveCount = liveCount + 1
	if not rangeStart then
		rangeStart = slot
	end
	rangeEnd = slot
	if slot > ringHigh then
		ringHigh = slot
	end
	if slot < MAX_PARTICLES then
		ringPos = slot + 1
	else
		ringPos = 1
		flushRange()
	end
	return true
end

--------------------------------------------------------------------------------
-- Init / cleanup
--------------------------------------------------------------------------------
local function goodbye(reason)
	spEcho("[Fire GL4] removing: " .. reason)
	gadgetHandler:RemoveGadget()
end

local function initGL4()
	local fireRect, smokeRect
	local getExplosionsAtlasTexture = require("luarules/gadgets/include/textures").GetExplosionsAtlasTexture
	fireTexture, fireRect = getExplosionsAtlasTexture(fireTexture)
	smokeTexture, smokeRect = getExplosionsAtlasTexture(smokeTexture)

	-- load the textures now: the first draw's lazy load stalled that frame (BARFlame02.tga ~70 ms)
	gl.DeleteList(gl.CreateList(function()
		glTexture(0, fireTexture)
		glTexture(0, smokeTexture)
		glTexture(0, false)
	end))

	local shaderSource = {
		vsSrc = vsSrc,
		fsSrc = fsSrc,
		shaderName = "FireGL4",
		uniformInt = { fireTex = 0, smokeTex = 1 },
		uniformFloat = { fireRect = fireRect, smokeRect = smokeRect },
		shaderConfig = {
			FIRE_BUOY = CONFIG.fireBuoyancy,
			SMOKE_BUOY = CONFIG.smokeBuoyancy,
			EMBER_BUOY = CONFIG.emberBuoyancy,
			WIND_FLAME_MULT = CONFIG.windFlameMult,
			WIND_SMOKE_MULT = CONFIG.windSmokeMult,
			WIND_EMBER_MULT = CONFIG.windEmberMult,
			FIRE_WOBBLE_MIN = CONFIG.fireWobbleMin,
			FIRE_WOBBLE_MAX = CONFIG.fireWobbleMax,
			SMOKE_WOBBLE = CONFIG.smokeWobble,
			EMBER_WOBBLE = CONFIG.emberWobble,
			FIRE_GROWTH = CONFIG.fireGrowth,
			SMOKE_GROWTH = CONFIG.smokeGrowth,
			EMBER_GROWTH = CONFIG.emberGrowth,
		},
		forceupdate = true,
	}

	particleShader = LuaShader.CheckShaderUpdates(shaderSource)
	if not particleShader then
		goodbye("shader compile failed")
		return false
	end

	local quadVBO, numVertices = gl.InstanceVBOTable.makeRectVBO(-1, -1, 1, 1, 0, 0, 1, 1, "fireQuadVBO")

	local layout = {
		{ id = 1, name = "worldPos", size = 4 },
		{ id = 2, name = "velLife", size = 4 },
		{ id = 3, name = "sizeData", size = 4 },
		{ id = 4, name = "tintAlpha", size = 4 },
	}

	particleVBO = gl.InstanceVBOTable.makeInstanceVBOTable(layout, CONFIG.maxParticles, "fireParticleVBO")
	if not particleVBO then
		goodbye("VBO creation failed")
		return false
	end

	particleVBO.numVertices = numVertices
	particleVBO.vertexVBO = quadVBO
	particleVBO.VAO = particleVBO:makeVAOandAttach(quadVBO, particleVBO.instanceVBO)
	particleVBO.primitiveType = GL.TRIANGLES

	local indexVBO = gl.InstanceVBOTable.makeRectIndexVBO("fireIndexVBO")
	particleVBO.VAO:AttachIndexBuffer(indexVBO)
	particleVBO.indexVBO = indexVBO

	initParticlePool()
	return true
end

local function cleanupGL4()
	if particleVBO then
		particleVBO:Delete()
		particleVBO = nil
	end
end

--------------------------------------------------------------------------------
-- Color helpers (pre-multiplied by brightness)
--------------------------------------------------------------------------------
local FIRE_BRI = CONFIG.fireBrightness
local EMBER_BRI = CONFIG.emberBrightness

local function fireColor(scavenger)
	if scavenger then
		return (0.88 + 0.18 * mathRandom()) * FIRE_BRI,
			(0.22 + 0.20 * mathRandom()) * FIRE_BRI,
			(0.62 + 0.34 * mathRandom()) * FIRE_BRI
	end
	return FIRE_BRI, (0.37 + 0.22 * mathRandom()) * FIRE_BRI, (0.07 + 0.12 * mathRandom()) * FIRE_BRI
end

local function emberColor(scavenger)
	if scavenger then
		return (0.92 + 0.14 * mathRandom()) * EMBER_BRI,
			(0.36 + 0.24 * mathRandom()) * EMBER_BRI,
			(0.68 + 0.28 * mathRandom()) * EMBER_BRI
	end
	return EMBER_BRI, (0.62 + 0.30 * mathRandom()) * EMBER_BRI, (0.14 + 0.24 * mathRandom()) * EMBER_BRI
end

local SMOKE_R = CONFIG.smokeTint[1]
local SMOKE_G = CONFIG.smokeTint[2]
local SMOKE_B = CONFIG.smokeTint[3]

-- Hot-loop CONFIG constants hoisted to upvalues. Particle emit functions spawn
-- hundreds of particles per frame; a direct upvalue read is much cheaper than a
-- per-particle CONFIG table hash lookup.
local FIRE_SIZE_BASE = CONFIG.fireSizeBase
local FIRE_SIZE_RAND = CONFIG.fireSizeRand
local FIRE_LIFE_MIN = CONFIG.fireLifeMin
local FIRE_LIFE_SPAN = CONFIG.fireLifeSpan
local FIRE_ALPHA = CONFIG.fireAlpha
local EMBER_SIZE_BASE = CONFIG.emberSizeBase
local EMBER_SIZE_RAND = CONFIG.emberSizeRand
local EMBER_LIFE_MIN = CONFIG.emberLifeMin
local EMBER_LIFE_SPAN = CONFIG.emberLifeSpan
local EMBER_ALPHA = CONFIG.emberAlpha
local EMBER_VY_MIN = CONFIG.emberVyMin
local EMBER_VY_SPAN = CONFIG.emberVySpan
local SMOKE_SIZE_BASE = CONFIG.smokeSizeBase
local SMOKE_SIZE_RAND = CONFIG.smokeSizeRand
local SMOKE_LIFE_MIN = CONFIG.smokeLifeMin
local SMOKE_LIFE_SPAN = CONFIG.smokeLifeSpan
local SMOKE_UPVEL_MIN = CONFIG.smokeUpVelMin
local SMOKE_UPVEL_SPAN = CONFIG.smokeUpVelSpan
local SMOKE_ALPHA = CONFIG.smokeAlpha
local TREE_SMOKE_ALPHA_MULT = CONFIG.treeFire.smokeAlphaMult or 1.0
local TREE_SMOKE_SIZE_MULT = CONFIG.treeFire.smokeSizeMult or 1.0
local CULL_PAD = CONFIG.cullPad

--------------------------------------------------------------------------------
-- Emitters
--------------------------------------------------------------------------------
-- Each emitter spawns fire / smoke / ember particles at a position each frame
-- until its per-type end frame passes. Emitters can be attached to a unit, in
-- which case the spawn position follows the unit while it burns.
local emitters = {} -- dense array
local emitterCount = 0
local unitFireEmitter = {} -- [unitID] = emitter   (for hit-refresh dedupe)
local treeFireEmitters = {} -- [featureID] = emitter (burning trees)
local pendingWreckFire = {} -- [unitID] = pending transition data

local function rateCount(rate)
	if rate <= 0 then
		return 0
	end
	local n = mathFloor(rate)
	if mathRandom() < (rate - n) then
		n = n + 1
	end
	return n
end

local SMOKE_TR = CONFIG.smokeTint[1]
local SMOKE_TG = CONFIG.smokeTint[2]
local SMOKE_TB = CONFIG.smokeTint[3]

-- Tree fire emission: distributes fire along the tree's vertical axis, which
-- tilts from upright toward the fall direction as the tree topples, so the
-- flames climb the standing tree and then lie down as a line of fire on the
-- ground. Particle density is biased toward the canopy (the most 'fuel').
local function emitTreeFire(e, n)
	local elapsed = n - e.startFrame
	local fallT = elapsed / e.fallFrames
	if fallT < 0 then
		fallT = 0
	elseif fallT > 1 then
		fallT = 1
	end
	local growT = elapsed / e.growFrames
	if growT < 0 then
		growT = 0
	elseif growT > 1 then
		growT = 1
	end
	local sizeLifeMult = 1.0
	if e.fireSizeFadeStart and n > e.fireSizeFadeStart then
		local fadeSpan = e.fireSizeFadeEnd - e.fireSizeFadeStart
		if fadeSpan > 0 then
			sizeLifeMult = 1.0 - mathMin(1.0, (n - e.fireSizeFadeStart) / fadeSpan)
			if sizeLifeMult < 0.0 then
				sizeLifeMult = 0.0
			end
		end
	end
	local emberLifeMult = 0.20 + 0.80 * sizeLifeMult

	-- Fade factor: 1.0 at full burn, ramps down to 0 as the fallen tree sinks.
	local fadeMult = 1.0
	if e.fadeStart then
		fadeMult = 1.0 - mathMin(1.0, (n - e.fadeStart) / (e.fadeDuration or 150))
		if fadeMult < 0.0 then
			fadeMult = 0.0
		end
	end
	local smokeFireDiminishMult = 1.0
	if n <= e.fireEnd then
		smokeFireDiminishMult = 0.35 + 0.65 * sizeLifeMult
		if e.fadeStart then
			smokeFireDiminishMult = smokeFireDiminishMult * (0.35 + 0.65 * fadeMult)
		end
	end

	local sHF = CONFIG.treeFire.startHeightFrac
	local curH = e.height * (sHF + (1.0 - sHF) * growT)
	if curH < 1 then
		curH = 1
	end

	-- Axis interpolates from straight up (fallT 0) to horizontal fall dir (fallT 1).
	local ang = fallT * (mathPi * 0.5)
	local axisUp = mathCos(ang)
	local axisH = mathSin(ang)
	local dirx, dirz = e.dirx, e.dirz

	local cf = e.canopyFrac
	local trunkR = e.trunkR
	local canopyR = e.canopyR
	local scale = e.scale
	local lifeScale = e.lifeScale or scale
	local inten = e.intensity

	-- FIRE -- denser and larger toward the center of the tree's length, tapering at both ends.
	if n <= e.fireEnd and not ringFull then
		local cnt = rateCount(e.fireRate * inten * fadeMult)
		for _ = 1, cnt do
			local hf
			if mathRandom() < 0.75 then
				-- Triangle distribution centered on 0.5 → dense mid-length cluster.
				hf = 0.5 + (mathRandom() - mathRandom()) * 0.38
			else
				hf = mathRandom()
			end
			if hf < 0 then
				hf = 0
			elseif hf > 1 then
				hf = 1
			end
			local rad
			if hf < cf then
				rad = trunkR + (canopyR - trunkR) * (hf / cf)
			else
				rad = canopyR + (canopyR * 0.25 - canopyR) * ((hf - cf) / (1.0 - cf))
			end
			local along = hf * curH
			local cx = e.x + dirx * along * axisH
			local cy = e.y + along * axisUp
			local cz = e.z + dirz * along * axisH
			local a2 = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * rad
			-- Particles near the center of the length are significantly larger.
			local centerProx = 1.0 - 2.0 * mathMin(0.5, math.abs(hf - 0.5)) -- 1 at center, 0 at ends
			local sizeCenterMult = 0.55 + 0.95 * centerProx
			local size = (FIRE_SIZE_BASE + (mathRandom() - 0.5) * FIRE_SIZE_RAND)
				* scale
				* e.fireSizeMult
				* sizeLifeMult
				* (0.35 + 0.65 * fadeMult)
				* sizeCenterMult
			local life = (FIRE_LIFE_MIN + mathRandom() * FIRE_LIFE_SPAN) * lifeScale
			local vy = (0.4 + mathRandom() * 0.8) * scale
			local r, g, b = fireColor()
			local spawned = spawnParticle(
				cx + mathCos(a2) * rr,
				cy + mathRandom() * rad * 0.3,
				cz + mathSin(a2) * rr,
				(mathRandom() - 0.5) * 0.4,
				vy,
				(mathRandom() - 0.5) * 0.4,
				size,
				0,
				life,
				r,
				g,
				b,
				FIRE_ALPHA * (0.82 + 0.18 * mathRandom())
			)
			if not spawned then
				break
			end
		end
	end

	-- EMBERS
	if n <= e.emberEnd and not ringFull then
		local cnt = rateCount(e.emberRate * inten * fadeMult * emberLifeMult)
		for _ = 1, cnt do
			local hf = cf + (mathRandom() - mathRandom()) * 0.5
			if hf < 0 then
				hf = 0
			elseif hf > 1 then
				hf = 1
			end
			local rad = trunkR + (canopyR - trunkR) * mathMin(1.0, hf / cf)
			local along = hf * curH
			local cx = e.x + dirx * along * axisH
			local cy = e.y + along * axisUp
			local cz = e.z + dirz * along * axisH
			local a2 = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * rad * 0.8
			local size = (EMBER_SIZE_BASE + (mathRandom() - 0.5) * EMBER_SIZE_RAND) * scale * emberLifeMult
			local life = (EMBER_LIFE_MIN + mathRandom() * EMBER_LIFE_SPAN) * lifeScale
			local vy = EMBER_VY_MIN + mathRandom() * EMBER_VY_SPAN
			local r, g, b = emberColor()
			local spawned = spawnParticle(
				cx + mathCos(a2) * rr,
				cy,
				cz + mathSin(a2) * rr,
				(mathRandom() - 0.5) * 0.5,
				vy,
				(mathRandom() - 0.5) * 0.5,
				size,
				2,
				life,
				r,
				g,
				b,
				EMBER_ALPHA
			)
			if not spawned then
				break
			end
		end
	end

	-- SMOKE -- rises mainly from the canopy; decays after the fire stops.
	if n <= e.smokeEnd and not ringFull then
		local smokeDecayMult = 1.0
		if e.smokeDecayStart and n > e.smokeDecayStart then
			local span = e.smokeEnd - e.smokeDecayStart
			if span > 0 then
				smokeDecayMult = 1.0 - (n - e.smokeDecayStart) / span * 0.80
				if smokeDecayMult < 0.20 then
					smokeDecayMult = 0.20
				end
			end
		end
		local cnt = rateCount(e.smokeRate * inten * smokeDecayMult * smokeFireDiminishMult)
		for _ = 1, cnt do
			local hf = cf + mathRandom() * (1.0 - cf) * 0.8 + 0.1
			if hf > 1 then
				hf = 1
			end
			local rad = canopyR
			local along = hf * curH
			local cx = e.x + dirx * along * axisH
			local cy = e.y + along * axisUp
			local cz = e.z + dirz * along * axisH
			local a2 = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * rad
			local size = (SMOKE_SIZE_BASE + mathRandom() * SMOKE_SIZE_RAND)
				* scale
				* TREE_SMOKE_SIZE_MULT
				* smokeFireDiminishMult
			local life = (SMOKE_LIFE_MIN + mathRandom() * SMOKE_LIFE_SPAN) * lifeScale
			local svy = SMOKE_UPVEL_MIN + mathRandom() * SMOKE_UPVEL_SPAN
			local sv = 0.25 + mathRandom() * 1.10
			local spawned = spawnParticle(
				cx + mathCos(a2) * rr,
				cy + rad * 0.4,
				cz + mathSin(a2) * rr,
				(mathRandom() - 0.5) * 0.15,
				svy,
				(mathRandom() - 0.5) * 0.15,
				size,
				1,
				life,
				SMOKE_TR * sv,
				SMOKE_TG * sv,
				SMOKE_TB * sv,
				SMOKE_ALPHA * TREE_SMOKE_ALPHA_MULT * smokeDecayMult
			)
			if not spawned then
				break
			end
		end
	end

	-- Deferred light pulses for burning trees (through LuaUI light bridge).
	-- Keep this emitter-level and throttled; never tie this to per-particle work.
	if n <= e.fireEnd and hasLightBridge then
		if not e.nextLightFrame or n >= e.nextLightFrame then
			local lcfg = CONFIG.treeFire.light
			e.nextLightFrame = n + lcfg.intervalMin + mathFloor(mathRandom() * (lcfg.intervalJitter + 1))

			local life = lcfg.lifeFrames + mathFloor(mathRandom() * (lcfg.lifeJitter + 1))
			if life < 1 then
				life = 1
			end
			local sustain = mathMax(1, mathFloor(life * lcfg.sustainFrac))

			local scaleNorm = (e.scale - 0.16) / 0.84
			if scaleNorm < 0 then
				scaleNorm = 0
			elseif scaleNorm > 1 then
				scaleNorm = 1
			end
			local burnLifeMult = smokeFireDiminishMult
			local flicker = 0.72 + mathRandom() * 0.56
			local brightness = lcfg.brightnessBase * e.intensity * burnLifeMult * flicker * (0.7 + 0.5 * scaleNorm)

			local radius = (e.canopyR * lcfg.radiusCanopyMult + curH * lcfg.radiusHeightMult)
				* (0.72 + 0.55 * burnLifeMult)
			radius = radius * (0.9 + 0.3 * mathRandom())

			if brightness > 0.001 and radius > 1 then
				local trunkA = 0.34 + 0.20 * mathRandom()
				local trunkAlong = curH * trunkA
				local lx = e.x + dirx * trunkAlong * axisH
				local ly = e.y + lcfg.heightOffset + trunkAlong * axisUp
				local lz = e.z + dirz * trunkAlong * axisH

				local warm = 0.84 + 0.14 * mathRandom()
				local lg = 0.36 + 0.22 * mathRandom()
				ScriptLuaUI.EnvLightningPointLight(
					lx,
					ly,
					lz,
					radius,
					warm,
					lg,
					0.10,
					brightness,
					life,
					sustain,
					lcfg.modelFactor,
					lcfg.specular,
					lcfg.scattering,
					lcfg.lensflare,
					n
				)

				-- Secondary dimmer pulse near canopy / leading fire front.
				if curH > 10 and burnLifeMult > 0.22 then
					local canopyA = 0.68 + 0.18 * mathRandom()
					local canopyAlong = curH * canopyA
					local cx = e.x + dirx * canopyAlong * axisH
					local cy = e.y + canopyAlong * axisUp
					local cz = e.z + dirz * canopyAlong * axisH
					local cBright = brightness * lcfg.secondaryBrightnessMult * (0.85 + 0.3 * mathRandom())
					local cRadius = radius * (0.74 + 0.22 * mathRandom())
					ScriptLuaUI.EnvLightningPointLight(
						cx,
						cy,
						cz,
						cRadius,
						1.0,
						0.46,
						0.12,
						cBright,
						life,
						sustain,
						lcfg.modelFactor,
						lcfg.specular,
						lcfg.scattering,
						lcfg.lensflare,
						n
					)
				end
			end
		end
	end
end

local function emitFromEmitter(e, n)
	if e.treeFire then
		return emitTreeFire(e, n)
	end
	local x, y, z = e.x, e.y, e.z
	local radius = e.radius
	local scale = e.scale
	local lifeScale = e.lifeScale or scale -- lifetime scales with unit size, NOT with scaleMult boost
	local inten = e.intensity
	local spreadPoints = e.spreadPoints
	local spreadCount = spreadPoints and #spreadPoints or 0
	local spreadSizeMult = e.spreadSizeMult or 1.0
	local scavenger = e.scavenger
	local emitterFadeMult = 1.0
	if e.fadeStart and n > e.fadeStart then
		local fadeSpan = (e.fadeEnd or e.smokeEnd) - e.fadeStart
		if fadeSpan > 0 then
			emitterFadeMult = 1.0 - (n - e.fadeStart) / fadeSpan
			if emitterFadeMult < 0 then
				emitterFadeMult = 0
			end
		end
	end
	local emitterFadeVisual = emitterFadeMult * emitterFadeMult

	-- Fire -- with optional gradual decay for wreckage emitters.
	if n <= e.fireEnd and not ringFull then
		local fireDecayMult = 1.0
		local fireSizeDecayMult = 1.0
		local fireRadiusDecayMult = 1.0
		local fireLifeDecayMult = 1.0
		local fireRateDecayMult = 1.0
		local fireAlphaDecayMult = 1.0
		if e.fireDecayStart then
			local decayEnd = e.fireDecayEnd or e.fireEnd
			local decaySpan = decayEnd - e.fireDecayStart
			if decaySpan > 0 and n > e.fireDecayStart then
				fireDecayMult = 1.0 - (n - e.fireDecayStart) / decaySpan
				if fireDecayMult < 0 then
					fireDecayMult = 0
				end
				if e.fireDecayPower and e.fireDecayPower ~= 1.0 then
					fireDecayMult = fireDecayMult ^ e.fireDecayPower
				end
				fireRateDecayMult = fireDecayMult
				if e.fireRateDecayPower and e.fireRateDecayPower ~= 1.0 then
					fireRateDecayMult = fireRateDecayMult ^ e.fireRateDecayPower
				end
				fireAlphaDecayMult = fireDecayMult
				if e.fireAlphaDecayPower and e.fireAlphaDecayPower ~= 1.0 then
					fireAlphaDecayMult = fireAlphaDecayMult ^ e.fireAlphaDecayPower
				end
				-- Wreck fires should shrink as fuel runs out (treefire-style taper).
				local minSizeMult = e.fireMinSizeMult or 0.25
				fireSizeDecayMult = minSizeMult + (1.0 - minSizeMult) * fireDecayMult
				local minRadiusMult = e.fireMinRadiusMult or 0.30
				fireRadiusDecayMult = minRadiusMult + (1.0 - minRadiusMult) * fireDecayMult
				local minLifeMult = e.fireMinLifeMult or 0.45
				fireLifeDecayMult = minLifeMult + (1.0 - minLifeMult) * fireDecayMult
			end
		end
		local fireSpawnRate = e.fireRate * inten * fireRateDecayMult * emitterFadeVisual
		local cnt = rateCount(fireSpawnRate)
		local fireAlphaMult = e.fireAlphaMult or 1.0
		for _ = 1, cnt do
			local sx, sz = x, z
			if spreadCount > 0 then
				local p = spreadPoints[1 + mathFloor(mathRandom() * spreadCount)]
				sx = sx + p[1]
				sz = sz + p[2]
			end
			local ang = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * radius * fireRadiusDecayMult * emitterFadeVisual
			local ox = mathCos(ang) * rr
			local oz = mathSin(ang) * rr
			local oy = mathRandom() * radius * 0.3 * fireRadiusDecayMult * emitterFadeVisual
			local size = (FIRE_SIZE_BASE + (mathRandom() - 0.5) * FIRE_SIZE_RAND)
				* scale
				* fireSizeDecayMult
				* spreadSizeMult
				* (0.05 + 0.95 * emitterFadeVisual)
			local life = (FIRE_LIFE_MIN + mathRandom() * FIRE_LIFE_SPAN)
				* lifeScale
				* fireLifeDecayMult
				* (0.04 + 0.96 * emitterFadeVisual)
			local vx = (mathRandom() - 0.5) * 0.4
			local vy = (0.4 + mathRandom() * 0.8)
				* scale
				* (0.45 + 0.55 * fireRadiusDecayMult)
				* (0.08 + 0.92 * emitterFadeVisual) -- lower rise as the wreck fire collapses
			local vz = (mathRandom() - 0.5) * 0.4
			local r, g, b = fireColor(scavenger)
			local spawned = spawnParticle(
				sx + ox,
				y + oy,
				sz + oz,
				vx,
				vy,
				vz,
				size,
				0,
				life,
				r,
				g,
				b,
				FIRE_ALPHA * fireAlphaMult * fireAlphaDecayMult * emitterFadeVisual * (0.82 + 0.18 * mathRandom())
			)
			if not spawned then
				break
			end
		end
	end

	-- Embers -- with optional gradual decay for wreckage emitters.
	if n <= e.emberEnd and not ringFull then
		local emberDecayMult = 1.0
		local emberRateDecayMult = 1.0
		local emberAlphaDecayMult = 1.0
		if e.emberDecayStart and n > e.emberDecayStart then
			local decaySpan = e.emberEnd - e.emberDecayStart
			if decaySpan > 0 then
				local emberMinDecay = e.emberMinDecayMult or 0.05
				emberDecayMult = 1.0 - (n - e.emberDecayStart) / decaySpan * 0.85
				if emberDecayMult < emberMinDecay then
					emberDecayMult = emberMinDecay
				end
				emberRateDecayMult = emberDecayMult
				if e.emberRateDecayPower and e.emberRateDecayPower ~= 1.0 then
					emberRateDecayMult = emberRateDecayMult ^ e.emberRateDecayPower
				end
				emberAlphaDecayMult = emberDecayMult
				if e.emberAlphaDecayPower and e.emberAlphaDecayPower ~= 1.0 then
					emberAlphaDecayMult = emberAlphaDecayMult ^ e.emberAlphaDecayPower
				end
			end
		end
		local emberSpawnRate = e.emberRate * inten * emberRateDecayMult * emitterFadeVisual
		local cnt = rateCount(emberSpawnRate)
		local emberAlphaMult = e.emberAlphaMult or 1.0
		for _ = 1, cnt do
			local sx, sz = x, z
			if spreadCount > 0 then
				local p = spreadPoints[1 + mathFloor(mathRandom() * spreadCount)]
				sx = sx + p[1]
				sz = sz + p[2]
			end
			local ang = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * radius * 0.8 * emitterFadeVisual
			local ox = mathCos(ang) * rr
			local oz = mathSin(ang) * rr
			local oy = (radius * 0.2 + mathRandom() * radius * 0.3) * (0.08 + 0.92 * emitterFadeVisual)
			local size = (EMBER_SIZE_BASE + (mathRandom() - 0.5) * EMBER_SIZE_RAND)
				* scale
				* spreadSizeMult
				* (0.04 + 0.96 * emitterFadeVisual)
			local life = (EMBER_LIFE_MIN + mathRandom() * EMBER_LIFE_SPAN)
				* lifeScale
				* (0.03 + 0.97 * emitterFadeVisual)
			local vx = (mathRandom() - 0.5) * 0.5
			local vy = EMBER_VY_MIN + mathRandom() * EMBER_VY_SPAN
			local vz = (mathRandom() - 0.5) * 0.5
			local r, g, b = emberColor(scavenger)
			local spawned = spawnParticle(
				sx + ox,
				y + oy,
				sz + oz,
				vx,
				vy,
				vz,
				size,
				2,
				life,
				r,
				g,
				b,
				EMBER_ALPHA * emberAlphaMult * emberAlphaDecayMult * emitterFadeVisual
			)
			if not spawned then
				break
			end
		end
	end

	-- Smoke -- with optional gradual decay of rate + alpha for wreckage emitters.
	if n <= e.smokeEnd and not ringFull then
		-- Compute a 0..1 decay factor over the smoke-only window (after fire ends).
		local smokeDecayMult = 1.0
		if e.smokeDecayStart and n > e.smokeDecayStart then
			local decaySpan = e.smokeEnd - e.smokeDecayStart
			if decaySpan > 0 then
				local smokeMinDecay = e.smokeMinDecayMult or 0.20
				smokeDecayMult = 1.0 - (n - e.smokeDecayStart) / decaySpan * 0.80
				if smokeDecayMult < smokeMinDecay then
					smokeDecayMult = smokeMinDecay
				end
			end
		end
		local cnt = rateCount(e.smokeRate * inten * smokeDecayMult)
		for _ = 1, cnt do
			local sx, sz = x, z
			if spreadCount > 0 then
				local p = spreadPoints[1 + mathFloor(mathRandom() * spreadCount)]
				sx = sx + p[1]
				sz = sz + p[2]
			end
			local ang = mathRandom() * TWO_PI
			local rr = mathSqrt(mathRandom()) * radius
			local ox = mathCos(ang) * rr
			local oz = mathSin(ang) * rr
			local oy = radius * 0.4 + mathRandom() * radius * 0.6
			local size = (SMOKE_SIZE_BASE + mathRandom() * SMOKE_SIZE_RAND) * scale * spreadSizeMult
			local life = (SMOKE_LIFE_MIN + mathRandom() * SMOKE_LIFE_SPAN) * lifeScale
			local svy = SMOKE_UPVEL_MIN + mathRandom() * SMOKE_UPVEL_SPAN
			-- Per-particle brightness: dark sooty cores (~0.25) to lighter billows (~1.35)
			local sv = 0.25 + mathRandom() * 1.10
			local spawned = spawnParticle(
				sx + ox,
				y + oy,
				sz + oz,
				(mathRandom() - 0.5) * 0.15,
				svy,
				(mathRandom() - 0.5) * 0.15,
				size,
				1,
				life,
				SMOKE_R * sv,
				SMOKE_G * sv,
				SMOKE_B * sv,
				SMOKE_ALPHA * smokeDecayMult
			)
			if not spawned then
				break
			end
		end
	end

	-- Deferred light pulses for non-tree fires. Kept emitter-level and throttled.
	if n <= e.fireEnd and e.fireRate > 0 and not e.disableLight and hasLightBridge then
		if not e.nextLightFrame or n >= e.nextLightFrame then
			local lcfg = CONFIG.fireLight
			e.nextLightFrame = n + lcfg.intervalMin + mathFloor(mathRandom() * (lcfg.intervalJitter + 1))

			local lightLifeMult = emitterFadeVisual
			if e.fireDecayStart and n > e.fireDecayStart then
				local decayEnd = e.fireDecayEnd or e.fireEnd
				local decaySpan = decayEnd - e.fireDecayStart
				if decaySpan > 0 then
					local decayMult = 1.0 - (n - e.fireDecayStart) / decaySpan
					if decayMult < 0 then
						decayMult = 0
					end
					if e.fireDecayPower and e.fireDecayPower ~= 1.0 then
						decayMult = decayMult ^ e.fireDecayPower
					end
					local rateMult = decayMult
					if e.fireRateDecayPower and e.fireRateDecayPower ~= 1.0 then
						rateMult = rateMult ^ e.fireRateDecayPower
					end
					lightLifeMult = lightLifeMult * rateMult
				end
			end

			if lightLifeMult > 0.02 then
				local life = lcfg.lifeFrames + mathFloor(mathRandom() * (lcfg.lifeJitter + 1))
				if life < 1 then
					life = 1
				end
				local sustain = mathMax(1, mathFloor(life * lcfg.sustainFrac))

				local scaleNorm = (e.scale - 0.55) / 1.85
				if scaleNorm < 0 then
					scaleNorm = 0
				elseif scaleNorm > 1 then
					scaleNorm = 1
				end
				local flicker = 0.72 + mathRandom() * 0.56
				local radius = (e.radius * lcfg.radiusMult + e.scale * lcfg.radiusScaleMult)
				radius = radius
					* (e.lightRadiusMult or 1.0)
					* (0.70 + 0.55 * lightLifeMult)
					* (0.88 + 0.26 * mathRandom())
				local brightness = lcfg.brightnessBase
					* (e.lightIntensity or 1.0)
					* e.intensity
					* lightLifeMult
					* flicker
					* (0.75 + 0.50 * scaleNorm)

				if brightness > 0.001 and radius > 2 then
					local lx = x + (mathRandom() - 0.5) * radius * 0.22
					local lz = z + (mathRandom() - 0.5) * radius * 0.22
					local ly = y + lcfg.heightOffset + radius * 0.15
					local lg = 0.35 + 0.20 * mathRandom()
					ScriptLuaUI.EnvLightningPointLight(
						lx,
						ly,
						lz,
						radius,
						1.0,
						lg,
						0.10,
						brightness,
						life,
						sustain,
						lcfg.modelFactor,
						lcfg.specular,
						lcfg.scattering,
						lcfg.lensflare,
						n
					)

					if radius > 12 and lightLifeMult > 0.35 then
						local cBright = brightness * lcfg.secondaryBrightnessMult * (0.85 + 0.30 * mathRandom())
						local cRadius = radius * (0.66 + 0.28 * mathRandom())
						local cx = x + (mathRandom() - 0.5) * cRadius * 0.38
						local cz = z + (mathRandom() - 0.5) * cRadius * 0.38
						ScriptLuaUI.EnvLightningPointLight(
							cx,
							ly,
							cz,
							cRadius,
							1.0,
							0.45,
							0.12,
							cBright,
							life,
							sustain,
							lcfg.modelFactor,
							lcfg.specular,
							lcfg.scattering,
							lcfg.lensflare,
							n
						)
					end
				end
			end
		end
	end
end

local function addEmitter(e)
	emitterCount = emitterCount + 1
	emitters[emitterCount] = e
	return e
end

local function removeEmitterAt(i)
	local e = emitters[i]
	if e.mappedUnit and unitFireEmitter[e.mappedUnit] == e then
		unitFireEmitter[e.mappedUnit] = nil
	end
	if e.featureID and treeFireEmitters[e.featureID] == e then
		treeFireEmitters[e.featureID] = nil
	end
	emitters[i] = emitters[emitterCount]
	emitters[emitterCount] = nil
	emitterCount = emitterCount - 1
end

-- losPassed is decided once, at the unit's death: the dead unit may have been the
-- only one providing LOS there.
local function canShowEmitter(e)
	if cachedFullView then
		return true
	end
	if e.losPassed ~= nil then
		return e.losPassed
	end
	if e.unitID then
		return (spGetUnitLosState(e.unitID, cachedAllyTeamID, true) or 0) % 2 == 1 -- lowest bit = in LOS
	end
	return spIsPosInAirLos(e.x, e.y, e.z, cachedAllyTeamID)
end

local function updateEmitters(n)
	for i = emitterCount, 1, -1 do
		local e = emitters[i]
		if e.unitID then
			local ux, uy, uz = spGetUnitPosition(e.unitID)
			if ux then
				e.x = ux
				e.y = uy + e.yOffset
				e.z = uz
			else
				-- Unit gone (died / out of view): stop following, let it expire.
				-- Wreckage fire (UnitDestroyed) takes over if it left a corpse.
				e.unitID = nil
				if e.mappedUnit and unitFireEmitter[e.mappedUnit] == e then
					unitFireEmitter[e.mappedUnit] = nil
					e.mappedUnit = nil
				end
				if not e.keepAfterUnitGone then
					e.fireEnd = mathMin(e.fireEnd, n)
					e.emberEnd = mathMin(e.emberEnd, n)
					e.smokeEnd = mathMin(e.smokeEnd, n + 10)
				end
			end
		end

		if n > e.fireEnd and n > e.smokeEnd and n > e.emberEnd then
			removeEmitterAt(i)
		elseif spIsSphereInView(e.x, e.y, e.z, e.radius + CULL_PAD) and canShowEmitter(e) then
			emitFromEmitter(e, n)
		end
	end
end

--------------------------------------------------------------------------------
-- Per-unitDef precomputed emit params + wreckage detection
--------------------------------------------------------------------------------
local unitFireParams = {} -- [unitDefID] = { radius, yOffset, scale, wreckScale, wreckLifeScale }
local leavesWreck = {} -- [unitDefID] = true
local corpseFeatureDefID = {} -- [unitDefID] = featureDefID

for udid, ud in pairs(UnitDefs) do
	local r = ud.radius or 32
	local sc = r / 42
	if sc < 0.55 then
		sc = 0.55
	elseif sc > 2.4 then
		sc = 2.4
	end
	-- Wreck fires need a lower floor than hit-fire to avoid tiny units (armflea)
	-- spawning oversized plumes, and should scale lifetime up harder for big wrecks.
	local wrs = r / 42
	if wrs < 0.001 then
		wrs = 0.001
	end
	local wreckScale = wrs ^ 0.90
	if wreckScale < 0.20 then
		wreckScale = 0.20
	elseif wreckScale > 2.8 then
		wreckScale = 2.8
	end
	local wreckLifeScale = wrs ^ 1.20
	if wreckLifeScale < 0.40 then
		wreckLifeScale = 0.40
	elseif wreckLifeScale > 3.8 then
		wreckLifeScale = 3.8
	end
	local footprint = (ud.xsize or 4) * (ud.zsize or 4)
	local wreckSpreadBias = 1.0
	if ud.isBuilding then
		wreckSpreadBias = wreckSpreadBias + mathMin(0.65, footprint / 120)
	end
	local cp = ud.customParams
	local scavenger = cp and cp.isscavenger
	scavenger = (scavenger == true) or (scavenger == 1) or (scavenger == "1") or (scavenger == "true")
	unitFireParams[udid] = {
		radius = mathMax(6, r * 0.34),
		yOffset = (ud.height or r) * 0.4,
		scale = sc,
		wreckScale = wreckScale,
		wreckLifeScale = wreckLifeScale,
		wreckSpreadBias = wreckSpreadBias,
		scavenger = scavenger,
	}
	if ud.corpse and FeatureDefNames and FeatureDefNames[ud.corpse] then
		leavesWreck[udid] = true
		corpseFeatureDefID[udid] = FeatureDefNames[ud.corpse].id
	end
end

-- Flame weapontype weapons trigger the unit fire-hit effect.
local flameWeapons = {}
for wDefID, wd in pairs(WeaponDefs) do
	if wd.type == "Flame" then
		flameWeapons[wDefID] = true
	end
end

-- Units that carry at least one Flame weapon get a bigger wreckage explosion.
local flamethrowerUnit = {}
for udid, ud in pairs(UnitDefs) do
	for _, wp in ipairs(ud.weapons or {}) do
		local wdid = wp.weaponDef
		if wdid and WeaponDefs[wdid] and WeaponDefs[wdid].type == "Flame" then
			flamethrowerUnit[udid] = true
			break
		end
	end
end

--------------------------------------------------------------------------------
-- Public spawn helpers (also drive GG.Fire)
--------------------------------------------------------------------------------

---A live fire emitter. Returned by the spawn functions and accepted by `GG.Fire.StopFire`.
---@class GG.Fire.Handle
---@field unitID UnitID? Unit the emitter was spawned for, if any.
---@field mappedUnit UnitID? Unit the emitter position follows, if any.
---@field keepAfterUnitGone true? Keep burning after the followed unit disappears.
---@field scavenger true? Set when the effect uses the scavenger palette.
---@field x number
---@field y number
---@field z number
---@field yOffset number
---@field radius number
---@field scale number
---@field intensity number
---@field lightIntensity number
---@field lightRadiusMult number
---@field fireRate number Particles per frame; `0` disables flames.
---@field smokeRate number Particles per frame; `0` disables smoke.
---@field emberRate number Particles per frame; `0` disables embers.
---@field fireEnd integer Game frame at which flames stop spawning.
---@field smokeEnd integer Game frame at which smoke stops spawning.
---@field emberEnd integer Game frame at which embers stop spawning.

---Options accepted by `GG.Fire.SpawnFire`.
---@class GG.Fire.SpawnOpts
---@field duration integer? Frames of flame. Defaults to the configured unit fire duration.
---@field smokeDuration integer? Frames of smoke. Defaults to `duration` plus the configured extra.
---@field emberDuration integer? Frames of embers. Defaults to `duration`.
---@field unitID UnitID? Unit to associate the emitter with.
---@field scavenger boolean? Use the scavenger palette.
---@field yOffset number? Defaults to `0`.
---@field radius number? Defaults to `14`.
---@field scale number? Defaults to `1.0`.
---@field intensity number? Defaults to `1.0`.
---@field lightIntensity number? Defaults to `1.0`.
---@field lightRadiusMult number? Defaults to `1.0`.
---@field fire boolean? Set to `false` to suppress flames.
---@field fireRate number? Particles per frame.
---@field smoke boolean? Set to `false` to suppress smoke.
---@field smokeRate number? Particles per frame.
---@field embers boolean? Set to `false` to suppress embers.
---@field emberRate number? Particles per frame.

-- Spawn a free-standing fire effect. Returns an opaque handle usable with
-- StopFire.
---@param x number?
---@param y number?
---@param z number?
---@param opts GG.Fire.SpawnOpts?
---@return GG.Fire.Handle
local function spawnFire(x, y, z, opts)
	opts = opts or {}
	local now = cachedGameFrame
	local fireDur = opts.duration or CONFIG.unitFireFrames
	local smokeDur = opts.smokeDuration or (fireDur + CONFIG.unitSmokeExtra)
	local emberDur = opts.emberDuration or fireDur
	local e = {
		unitID = opts.unitID,
		mappedUnit = nil,
		scavenger = opts.scavenger and true or nil,
		x = x or 0,
		y = y or 0,
		z = z or 0,
		yOffset = opts.yOffset or 0,
		radius = opts.radius or 14,
		scale = opts.scale or 1.0,
		intensity = opts.intensity or 1.0,
		lightIntensity = opts.lightIntensity or 1.0,
		lightRadiusMult = opts.lightRadiusMult or 1.0,
		fireRate = (opts.fire == false) and 0 or (opts.fireRate or CONFIG.fireRate),
		smokeRate = (opts.smoke == false) and 0 or (opts.smokeRate or CONFIG.smokeRate),
		emberRate = (opts.embers == true or opts.emberRate) and (opts.emberRate or CONFIG.emberRate) or 0,
		fireEnd = now + fireDur,
		smokeEnd = now + smokeDur,
		emberEnd = now + emberDur,
	}
	return addEmitter(e)
end

-- Attach (or refresh) a burning effect to a unit -- used by the flamethrower
-- hit handler and exposed via GG.Fire.AddUnitFire.
local function addUnitFire(unitID, unitDefID, durationFrames)
	local now = cachedGameFrame
	local p = unitFireParams[unitDefID]
	local fireDur = durationFrames or CONFIG.unitFireFrames
	local e = unitFireEmitter[unitID]
	if e then
		-- Refresh burn timers (continuous flame keeps it alight).
		e.fireEnd = now + fireDur
		e.emberEnd = now + fireDur
		e.smokeEnd = mathMax(e.smokeEnd, now + fireDur + CONFIG.unitSmokeExtra)
		return e
	end
	local radius = p and p.radius or 14
	local yOffset = p and p.yOffset or 12
	local scale = p and p.scale or 1.0
	local scavenger = p and p.scavenger
	e = {
		unitID = unitID,
		mappedUnit = unitID,
		scavenger = scavenger and true or nil,
		x = 0,
		y = 0,
		z = 0,
		yOffset = yOffset,
		radius = radius,
		scale = scale,
		intensity = 1.0,
		lightIntensity = 1.0,
		lightRadiusMult = 1.0,
		fireRate = CONFIG.fireRate,
		smokeRate = CONFIG.smokeRate,
		emberRate = 0, -- embers are reserved for tree fires
		fireEnd = now + fireDur,
		emberEnd = now + fireDur,
		smokeEnd = now + fireDur + CONFIG.unitSmokeExtra,
	}
	local ux, uy, uz = spGetUnitPosition(unitID)
	if ux then
		e.x = ux
		e.y = uy + yOffset
		e.z = uz
	end
	unitFireEmitter[unitID] = e
	return addEmitter(e)
end

-- Short fire + long smoke at a wreckage position.
-- Smoke gradually decays in spawn rate and alpha after the fire dies out.
-- opts: scaleMult (default 1), durationMult (default 1), lifeScale (default scale)
local function makeWreckSpreadPoints(visualScale, spreadBias)
	local bias = spreadBias or 1.0
	local spreadStrength = ((visualScale * bias) - 1.05) / 1.25
	if spreadStrength < 0 then
		spreadStrength = 0
	elseif spreadStrength > 1 then
		spreadStrength = 1
	end
	if spreadStrength <= 0 then
		return nil, 1.0, 1.0
	end
	local spreadCount = 3 + mathFloor(spreadStrength * 3.99)
	local spreadRad = (5.0 + 9.0 * spreadStrength) * visualScale
	local spreadSizeMult = 1.0 - 0.5 * spreadStrength
	if spreadSizeMult < 0.5 then
		spreadSizeMult = 0.5
	end
	local spreadPoints = {}
	for i = 1, spreadCount do
		local ang = (i - 1) / spreadCount * TWO_PI + (mathRandom() - 0.5) * (TWO_PI / spreadCount)
		local rr = (0.55 + 0.45 * mathRandom()) * spreadRad
		spreadPoints[i] = { mathCos(ang) * rr, mathSin(ang) * rr }
	end
	spreadPoints[spreadCount + 1] = { 0.0, 0.0 }
	return spreadPoints, 0.60, spreadSizeMult
end

local function spawnWreckageFire(x, y, z, scale, opts)
	local now = cachedGameFrame
	scale = scale or 1.0
	local sm = (opts and opts.scaleMult) or 1.0
	local dm = (opts and opts.durationMult) or 1.0
	local lifeScale = (opts and opts.lifeScale) or scale
	local visualScale = scale * sm
	local spreadPoints = opts and opts.spreadPoints
	local coreRadiusMult = opts and opts.coreRadiusMult
	local spreadSizeMult = opts and opts.spreadSizeMult
	local scavenger = opts and opts.scavenger
	if spreadPoints == nil and coreRadiusMult == nil and spreadSizeMult == nil then
		spreadPoints, coreRadiusMult, spreadSizeMult = makeWreckSpreadPoints(visualScale, opts and opts.spreadBias)
	end
	if coreRadiusMult == nil then
		coreRadiusMult = spreadPoints and 0.60 or 1.0
	end
	if spreadSizeMult == nil then
		spreadSizeMult = spreadPoints and 0.7 or 1.0
	end
	local fireCoreDur = CONFIG.wreckFireFrames * dm
	local fireTailDur = CONFIG.wreckFireFadeTail * dm
	-- Smoke tail (after fire) stays the same fixed length regardless of durationMult.
	local smokeDur = fireCoreDur + (CONFIG.wreckSmokeFrames - CONFIG.wreckFireFrames)
	-- Fire profile: short intense phase, then short fade.
	local fireDur = fireCoreDur + fireTailDur
	local fadeStartFrac = spreadPoints and 0.20 or (fireCoreDur / fireDur)
	if fadeStartFrac < 0.05 then
		fadeStartFrac = 0.05
	end
	if fadeStartFrac > 0.95 then
		fadeStartFrac = 0.95
	end
	local fadeStart = now + fireDur * fadeStartFrac
	local fireDecayStart = fadeStart
	return addEmitter({
		unitID = nil,
		mappedUnit = nil,
		losPassed = true,
		x = x,
		y = y,
		z = z,
		yOffset = 0,
		radius = mathMax(3.5, 10 * visualScale * coreRadiusMult),
		scale = visualScale,
		lifeScale = lifeScale, -- lifetime uses unit class, not scaleMult boost
		intensity = 1.0,
		lightIntensity = 1.0,
		lightRadiusMult = 1.0,
		scavenger = scavenger and true or nil,
		fireRate = CONFIG.fireRate * 0.82 * sm,
		smokeRate = CONFIG.smokeRate * 1.3 * sm,
		emberRate = 0, -- embers are reserved for tree fires
		spreadPoints = spreadPoints,
		spreadSizeMult = spreadSizeMult,
		fireEnd = now + fireDur,
		emberEnd = now + fireDur,
		smokeEnd = now + smokeDur,
		fadeStart = fadeStart,
		fadeEnd = now + fireDur,
		fireDecayEnd = now + fireDur,
		fireDecayPower = 1.0,
		fireRateDecayPower = 1.0,
		fireAlphaDecayPower = 1.0,
		fireMinSizeMult = 0.03,
		fireMinRadiusMult = 0.03,
		fireMinLifeMult = 0.10,
		fireAlphaMult = 0.55,
		emberAlphaMult = 0.45,
		emberRateDecayPower = 1.0,
		emberAlphaDecayPower = 1.0,
		emberMinDecayMult = 0.0,
		-- Smoke fades over the same broad 80% window so it doesn't mask fire taper.
		smokeDecayStart = now + smokeDur * 0.20,
		smokeMinDecayMult = 0.03,
		-- Embers follow the same 80% fade window idea as flames.
		emberDecayStart = fireDecayStart,
		-- Fire decays linearly from the start so it dies out completely by fireEnd.
		fireDecayStart = fireDecayStart,
	})
end

local function canShowWreckageFire(x, y, z)
	return cachedFullView or spIsPosInAirLos(x, y, z, cachedAllyTeamID)
end

local function spawnVisibleWreckageFire(x, y, z, scale, opts)
	if not canShowWreckageFire(x, y, z) then
		return
	end
	return spawnWreckageFire(x, y, z, scale, opts)
end

-- Start (or refresh) a growing tree fire keyed by featureID. Driven by the
-- synced gfx_tree_feller gadget via RecvFromSynced. The column climbs the tree
-- and tilts into a ground line as the tree falls. Geometry (height/radius/
-- canopyFrac) is derived from the tree's model mesh on the synced side.
local TREE_FIRE_MIN_HEIGHT = 4
local TREE_FIRE_DEFAULT_HEIGHT = 20
local TREE_FIRE_MAX_HEIGHT = 220
local TREE_FIRE_MAX_RADIUS = 80
local TREE_FIRE_RELATIVE_MAX_MULT = 3.5

local function spawnTreeFire(featureID, x, y, z, height, radius, canopyFrac, dirx, dirz, fallFrames, burnFrames)
	if not x or not featureID then
		return
	end
	if not isFinite(x) or not isFinite(y) or not isFinite(z) then
		return
	end
	local baseHeight = height
	if not isFinite(baseHeight) or baseHeight <= 0 then
		baseHeight = TREE_FIRE_DEFAULT_HEIGHT
	end
	local baseRadius = radius
	if not isFinite(baseRadius) or baseRadius < 2 then
		baseRadius = mathMax(6, baseHeight * 0.2)
	end
	if not isFinite(height) or height <= 0 then
		height = baseHeight
	end
	if not isFinite(radius) or radius < 2 then
		radius = baseRadius
	end
	local maxHeight = mathMin(TREE_FIRE_MAX_HEIGHT, mathMax(baseHeight * TREE_FIRE_RELATIVE_MAX_MULT, baseHeight + 24))
	local maxRadius = mathMin(TREE_FIRE_MAX_RADIUS, mathMax(baseRadius * TREE_FIRE_RELATIVE_MAX_MULT, baseRadius + 10))
	height = mathMax(TREE_FIRE_MIN_HEIGHT, mathMin(height, maxHeight))
	radius = mathMax(2, mathMin(radius, maxRadius))
	if not isFinite(canopyFrac) or canopyFrac <= 0 then
		canopyFrac = CONFIG.treeFire.canopyFrac
	end
	canopyFrac = mathMax(0.3, mathMin(0.85, canopyFrac))
	if not isFinite(dirx) or not isFinite(dirz) then
		dirx, dirz = 1, 0
	end
	-- Force the engine to refresh this feature's UNSYNCED (draw) matrix every
	-- frame. Spring.SetFeatureDirection on the synced side only updates the synced
	-- transform; without this the falling tree's mesh stays visually upright even
	-- though the simulation rotates it. This call is unsynced-only, which is why
	-- the synced tree-feller routes it here.
	if spSetFeatureAlwaysUpdateMatrix then
		spSetFeatureAlwaysUpdateMatrix(featureID, true)
	end
	local now = cachedGameFrame
	if not burnFrames or burnFrames < 1 then
		burnFrames = 210
	end
	local existing = treeFireEmitters[featureID]
	if existing then
		-- Re-ignite / keep burning: extend timers, keep geometry & fall progress.
		existing.fireEnd = now + 1000000
		existing.emberEnd = now + 1000000
		existing.smokeEnd = now + 1000000
		existing.smokeDecayStart = nil
		existing.fireSizeFadeStart = now + burnFrames * 0.5
		existing.fireSizeFadeEnd = now + burnFrames
		return existing
	end
	dirx = dirx or 1
	dirz = dirz or 0
	local dl = mathSqrt(dirx * dirx + dirz * dirz)
	if dl > 0.0001 then
		dirx, dirz = dirx / dl, dirz / dl
	else
		dirx, dirz = 1, 0
	end
	local tf = CONFIG.treeFire
	if not canopyFrac or canopyFrac <= 0 then
		canopyFrac = tf.canopyFrac
	end
	-- Use a simple tree-volume proxy (height * radius^2) so a tree that's only a
	-- small fraction of a large tree's volume does not inherit a near-large fire.
	local heightRatio = mathMax(0.22, mathMin(1.0, height / 60))
	local radiusRatio = mathMax(0.22, mathMin(1.0, radius / 22))
	local treeVolumeNorm = mathMax(0.03, mathMin(1.0, heightRatio * radiusRatio * radiusRatio))
	local treeVisualNorm = treeVolumeNorm ^ 0.3333333
	local treeRadiusMult = tf.radiusMult * (1.0 - 0.18 * treeVisualNorm)
	-- scale drives particle base size and rise velocity; visual size follows the
	-- cube root of volume, which better matches how tree dimensions read on screen.
	local scale = 0.16 + 0.84 * treeVisualNorm -- 0.16 (tiny) .. 1.0 (large)
	-- fireSizeMult: individual flame billboard size tracks visual tree size.
	local fireSizeMult = tf.fireSizeMult * (0.52 + 1.38 * treeVisualNorm)
	-- Particle counts track estimated fuel volume more directly than visual size.
	local fireRate = tf.fireRate * (0.04 + 2.16 * treeVolumeNorm)
	local smokeRate = tf.smokeRate * (0.42 + 0.98 * treeVisualNorm)
	local emberRate = tf.emberRate * (0.03 + 1.37 * treeVolumeNorm)
	-- Hard low-end clamps: tiny trees should look categorically smaller and less
	-- busy, not like scaled-down large-tree fires.
	if treeVolumeNorm < 0.10 then
		treeRadiusMult = treeRadiusMult * 0.72
		scale = scale * 0.48
		fireSizeMult = fireSizeMult * 0.42
		fireRate = fireRate * 0.18
		emberRate = emberRate * 0.14
		smokeRate = smokeRate * 0.72
	elseif treeVolumeNorm < 0.18 then
		treeRadiusMult = treeRadiusMult * 0.82
		scale = scale * 0.62
		fireSizeMult = fireSizeMult * 0.56
		fireRate = fireRate * 0.32
		emberRate = emberRate * 0.28
		smokeRate = smokeRate * 0.82
	elseif treeVolumeNorm < 0.28 then
		treeRadiusMult = treeRadiusMult * 0.90
		scale = scale * 0.78
		fireSizeMult = fireSizeMult * 0.76
		fireRate = fireRate * 0.60
		emberRate = emberRate * 0.55
		smokeRate = smokeRate * 0.92
	end
	local frames = (fallFrames and fallFrames > 1) and fallFrames or tf.growFrames
	local e = {
		treeFire = true,
		featureID = featureID,
		x = x,
		y = y,
		z = z,
		yOffset = 0,
		height = height,
		canopyR = radius * treeRadiusMult,
		trunkR = mathMax(2, radius * tf.trunkRadiusFrac * treeRadiusMult),
		canopyFrac = canopyFrac,
		dirx = dirx,
		dirz = dirz,
		startFrame = now,
		fallFrames = frames,
		growFrames = frames,
		scale = scale,
		lifeScale = scale,
		intensity = 1.0,
		radius = height, -- cull sphere radius around the base
		fireRate = fireRate,
		smokeRate = smokeRate,
		emberRate = emberRate,
		fireSizeMult = fireSizeMult,
		fireSizeFadeStart = now + burnFrames * 0.5,
		fireSizeFadeEnd = now + burnFrames,
		fireEnd = now + 1000000,
		emberEnd = now + 1000000,
		smokeEnd = now + 1000000,
	}
	treeFireEmitters[featureID] = e
	return addEmitter(e)
end

-- Begin a gradual fade of fire size and spawn rate (called when the felled tree starts sinking).
local function fadeTreeFire(featureID)
	local e = treeFireEmitters[featureID]
	if not e or e.fadeStart then
		return
	end
	e.fadeStart = cachedGameFrame
	e.fadeDuration = 150 -- ~5 seconds to fully taper off
end

-- Stop a tree fire: kill flames/embers immediately, let smoke fade out.
local function stopTreeFire(featureID)
	if spSetFeatureAlwaysUpdateMatrix then
		spSetFeatureAlwaysUpdateMatrix(featureID, false)
	end
	local e = treeFireEmitters[featureID]
	if not e then
		return
	end
	local now = cachedGameFrame
	e.fireEnd = now
	e.emberEnd = now
	e.smokeDecayStart = now
	e.smokeEnd = now + CONFIG.treeFire.smokeTail
	treeFireEmitters[featureID] = nil -- detach so a later re-ignite makes a fresh one
end

-- For units with death animations: track the bridge emitter position while the
-- unit model is still playing its death sequence, then stop the bridge once done.
local function updatePendingWreckFire(n)
	for unitID, p in pairs(pendingWreckFire) do
		local bridge = p.bridgeEmitter
		local ux, uy, uz = spGetUnitPosition(unitID)
		local bridgeTimedOut = p.bridgeMaxFrame and n >= p.bridgeMaxFrame
		local unitGone = not (ux and uy)

		-- Start fading when bridgeFadeStartFrame is reached, even while unit still alive.
		if bridge and not bridge.fadeStart and p.bridgeFadeStartFrame and n >= p.bridgeFadeStartFrame then
			local tail = p.fadeTail or CONFIG.wreckFireFadeTail
			bridge.fadeStart = n
			bridge.fadeEnd = n + tail
			bridge.fireEnd = n + tail
			bridge.emberEnd = n + tail
			bridge.smokeEnd = n + tail + 40
			-- Nil unitID so updateEmitters stops refreshing fireEnd and overriding the fade window.
			bridge.unitID = nil
			bridge.keepAfterUnitGone = nil
		end

		if not unitGone and not bridgeTimedOut then
			-- Unit model still visible (death anim): keep bridge fire following it.
			p.lastX, p.lastY, p.lastZ = ux, uy, uz
			if bridge then
				bridge.keepAfterUnitGone = true
				if not bridge.fadeStart then
					local tail = CONFIG.wreckBridgeFrames
					bridge.fireEnd = mathMax(bridge.fireEnd, n + tail)
					bridge.emberEnd = mathMax(bridge.emberEnd, n + tail)
					bridge.smokeEnd = mathMax(bridge.smokeEnd, n + tail + CONFIG.unitSmokeExtra)
				end
			end
		else
			-- Unit model gone or bridge follow cap reached: ensure fade is set then clean up.
			if bridge and not bridge.fadeStart then
				local tail = p.fadeTail or CONFIG.wreckFireFadeTail
				bridge.fadeStart = n
				bridge.fadeEnd = n + tail
				bridge.fireEnd = n + tail
				bridge.emberEnd = n + tail
				bridge.smokeEnd = n + tail + 40
			end
			-- Clear unitID so updateEmitters stops trying to follow a gone unit.
			if bridge then
				bridge.unitID = nil
				bridge.keepAfterUnitGone = nil
			end
			pendingWreckFire[unitID] = nil
		end
		-- Safety expiry so stale entries don't linger forever.
		if pendingWreckFire[unitID] and n >= p.expireFrame then
			if bridge and not bridge.fadeStart then
				local tail = p.fadeTail or CONFIG.wreckFireFadeTail
				bridge.unitID = nil
				bridge.keepAfterUnitGone = nil
				bridge.fadeStart = n
				bridge.fadeEnd = n + tail
				bridge.fireEnd = n + tail
				bridge.emberEnd = n + tail
				bridge.smokeEnd = n + tail + 40
			end
			pendingWreckFire[unitID] = nil
		end
	end
end

--------------------------------------------------------------------------------
-- Draw
--------------------------------------------------------------------------------
local function drawParticles()
	if not particleVBO or not particleShader then
		return
	end
	if liveCount == 0 then
		return
	end
	-- Draw up to the highest written slot; dead slots exit the vertex shader early.
	particleVBO.usedElements = ringHigh

	glDepthTest(true)
	glDepthMask(false)
	glCulling(false)
	glBlending(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)

	glTexture(0, fireTexture)
	glTexture(1, smokeTexture)

	particleShader:Activate()
	particleShader:SetUniformFloat("windVelocity", windX, 0, windZ)
	particleVBO:Draw()
	particleShader:Deactivate()

	glTexture(0, false)
	glTexture(1, false)

	glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	glDepthMask(true)
	glDepthTest(false)
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------
local syncFireSpawn
local syncFireWreck
local syncTreeFireStart
local syncTreeFireStop
local syncTreeFireFade

function gadget:Initialize()
	if not gl.CreateShader then
		goodbye("OpenGL shaders not supported")
		return
	end
	if not initGL4() then
		return
	end
	gadgetHandler:AddSyncAction("fire_spawn", syncFireSpawn)
	gadgetHandler:AddSyncAction("fire_wreck", syncFireWreck)
	gadgetHandler:AddSyncAction("treefire_start", syncTreeFireStart)
	gadgetHandler:AddSyncAction("treefire_stop", syncTreeFireStop)
	gadgetHandler:AddSyncAction("treefire_fade", syncTreeFireFade)

	GG.Fire = {
		---Spawns a fire emitter at a world position.
		---@param x number?
		---@param y number?
		---@param z number?
		---@param opts GG.Fire.SpawnOpts?
		---@return GG.Fire.Handle
		SpawnFire = function(x, y, z, opts)
			return spawnFire(x, y, z, opts)
		end,
		-- StopFire(handle): immediately stop spawning new particles (existing
		-- ones fade out naturally).
		---@param handle GG.Fire.Handle
		StopFire = function(handle)
			if type(handle) == "table" then
				handle.fireEnd = cachedGameFrame
				handle.smokeEnd = cachedGameFrame
				handle.emberEnd = cachedGameFrame
			end
		end,
		-- AddUnitFire(unitID[, durationFrames]): attach a burning effect that
		-- follows the unit. Refreshes the timer if already burning.
		---@param unitID UnitID
		---@param durationFrames integer? Frames of flame. Defaults to the configured unit fire duration.
		---@return GG.Fire.Handle? handle `nil` if the unit no longer exists.
		AddUnitFire = function(unitID, durationFrames)
			local udid = Spring.GetUnitDefID(unitID)
			if udid then
				return addUnitFire(unitID, udid, durationFrames)
			end
		end,
		-- SpawnWreck(x, y, z[, scale]): short fire + long smoke at a position.
		---@param x number
		---@param y number
		---@param z number
		---@param scale number? Defaults to `1.0`.
		---@return GG.Fire.Handle? handle `nil` when the position is not visible to the local player.
		SpawnWreck = function(x, y, z, scale)
			return spawnVisibleWreckageFire(x, y, z, scale)
		end,
		---@return integer count Particles currently alive.
		GetParticleCount = function()
			return liveCount
		end,
		---@return integer count Particle budget for the whole system.
		GetMaxParticles = function()
			return MAX_PARTICLES
		end,
		---@return table<string, any> config The live tuning table, including nested colour tables; treat as read-only.
		GetConfig = function()
			return CONFIG
		end,
	}
end

function gadget:PlayerChanged(playerID)
	if playerID ~= Spring.GetLocalPlayerID() then
		return
	end
	cachedAllyTeamID = spGetMyAllyTeamID()
	cachedFullView = select(2, spGetSpectatingState()) or false
end

function gadget:Shutdown()
	gadgetHandler:RemoveSyncAction("fire_spawn")
	gadgetHandler:RemoveSyncAction("fire_wreck")
	gadgetHandler:RemoveSyncAction("treefire_start")
	gadgetHandler:RemoveSyncAction("treefire_stop")
	gadgetHandler:RemoveSyncAction("treefire_fade")
	cleanupGL4()
	GG.Fire = nil
end

-- A unit hit by a Flame weapon catches fire (effect follows the unit).
function gadget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID)
	if not weaponDefID or not flameWeapons[weaponDefID] then
		return
	end
	if damage and damage < 1 then
		return
	end
	local ux, uy, _ = spGetUnitPosition(unitID)
	if not ux or uy < 0 then
		return
	end -- underwater: no fire
	addUnitFire(unitID, unitDefID)
end

-- A unit that leaves a wreckage spawns short fire + long smoke at its position.
function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	-- Skip effects when the unit was reclaimed. Prefer the engine reclaim damage
	-- type, but keep fallbacks for older/scripted env-death paths.
	local nilAttackerEnvRemoval = attackerID == nil
		and weaponDefID
		and weaponDefID < 0
		and weaponDefID ~= selfdWeaponDefID
	local isReclaimed = weaponDefID == reclaimedWeaponDefID
		or nilAttackerEnvRemoval
		or (attackerID and attackerID ~= unitID and (not weaponDefID or weaponDefID < 0))
	-- Skip effects for unfinished (still-being-built) units.
	local _, _, _, _, buildProgress = Spring.GetUnitHealth(unitID)
	local isUnfinished = buildProgress and buildProgress < 1.0
	local e = unitFireEmitter[unitID]
	if e then
		unitFireEmitter[unitID] = nil
		e.mappedUnit = nil
		e.losPassed = canShowEmitter(e)
	end
	if isReclaimed or isUnfinished then
		pendingWreckFire[unitID] = nil
		if e then
			e.unitID = nil
			e.fireEnd = mathMin(e.fireEnd, cachedGameFrame)
			e.emberEnd = mathMin(e.emberEnd, cachedGameFrame)
		end
		return
	end
	if leavesWreck[unitDefID] then
		local x, y, z = spGetUnitPosition(unitID)
		if (not x) and e then
			x, y, z = e.x, e.y, e.z
		end
		if x and y and y >= -4 then -- no wreck fire underwater
			if not canShowWreckageFire(x, y, z) then
				pendingWreckFire[unitID] = nil
				if e then
					e.unitID = nil
					e.fireEnd = mathMin(e.fireEnd, cachedGameFrame)
					e.emberEnd = mathMin(e.emberEnd, cachedGameFrame)
				end
				return
			end
			local p = unitFireParams[unitDefID]
			local wreckScale = (p and p.wreckScale) or (p and p.scale) or 1.0
			local wreckLifeScale = (p and p.wreckLifeScale) or wreckScale
			local wreckSpreadBias = (p and p.wreckSpreadBias) or 1.0
			local scavenger = p and p.scavenger
			local sm = 1.0
			local dm = 1.0
			-- Smaller units burn for less time: scale duration by unit size,
			-- clamped so the tiniest units (armflea) get ~half duration.
			dm = dm * mathMax(0.5, mathMin(1.0, wreckScale))
			-- Flamethrower units burn hotter when they die.
			if flamethrowerUnit[unitDefID] then
				sm = sm * CONFIG.ftScaleMult
				dm = dm * CONFIG.ftDurationMult
			end
			-- Self-destructed units get an additional bonus on top.
			local selfDestruct = (attackerID == nil or attackerID == unitID)
			if selfDestruct then
				sm = sm * CONFIG.sdScaleMult
				dm = dm * CONFIG.sdDurationMult
			end
			-- Global tuning: make unit death fire linger ~33% longer.
			dm = dm * CONFIG.unitDeathLifeMult
			local spreadPoints, coreRadiusMult, spreadSizeMult = makeWreckSpreadPoints(wreckScale * sm, wreckSpreadBias)

			-- Always spawn wreck fire immediately at death position.
			-- Bridge emitter below provides continuous fire through any death animation.
			spawnWreckageFire(x, y, z, wreckScale, {
				scaleMult = sm,
				durationMult = dm,
				lifeScale = wreckLifeScale,
				scavenger = scavenger,
				spreadPoints = spreadPoints,
				coreRadiusMult = coreRadiusMult,
				spreadSizeMult = spreadSizeMult,
				spreadBias = wreckSpreadBias,
			})

			-- Also set up pending bridge so fire follows the unit during death animation.
			-- bridgeFollowDur: how long to track at full intensity before fading.
			-- Kept short so fade always overlaps with even short death animations.
			local fadeTail = mathFloor(CONFIG.wreckFireFadeTail * mathMax(0.5, mathMin(1.0, wreckScale)))
			local bridgeFollowDur = mathFloor(50 * mathMax(0.2, mathMin(0.8, wreckScale)))
			local bridgeFadeStart = cachedGameFrame + bridgeFollowDur
			local bridgeMax = bridgeFadeStart + fadeTail
			pendingWreckFire[unitID] = {
				unitDefID = unitDefID,
				wreckScale = wreckScale,
				wreckLifeScale = wreckLifeScale,
				scaleMult = sm,
				durationMult = dm,
				bridgeEmitter = e,
				lastX = x,
				lastY = y,
				lastZ = z,
				expireFrame = cachedGameFrame + CONFIG.wreckAwaitFrames,
				fadeTail = fadeTail,
				bridgeMaxFrame = bridgeMax,
				bridgeFadeStartFrame = bridgeFadeStart,
			}

			local deathDuration = CONFIG.wreckBridgeFrames
			local function applyWreckFadeParams(em)
				em.losPassed = true
				em.fireAlphaMult = 0.55
				em.emberAlphaMult = 0.45
				em.fireMinSizeMult = 0.03
				em.fireMinRadiusMult = 0.03
				em.fireMinLifeMult = 0.10
				em.fireDecayPower = 1.0
				em.fireRateDecayPower = 1.0
				em.fireAlphaDecayPower = 1.0
				em.emberRateDecayPower = 1.0
				em.emberAlphaDecayPower = 1.0
				em.emberMinDecayMult = 0.0
				em.scavenger = scavenger and true or nil
				em.spreadPoints = spreadPoints
				em.spreadSizeMult = spreadSizeMult
				if spreadPoints then
					em.radius = em.radius * coreRadiusMult
				else
					em.spreadPoints = nil
					em.spreadSizeMult = nil
				end
			end
			if e then
				e.keepAfterUnitGone = true
				e.fireEnd = mathMax(e.fireEnd, cachedGameFrame + deathDuration)
				e.emberEnd = mathMax(e.emberEnd, cachedGameFrame + deathDuration)
				e.smokeEnd = mathMax(e.smokeEnd, cachedGameFrame + deathDuration + CONFIG.unitSmokeExtra)
				applyWreckFadeParams(e)
				pendingWreckFire[unitID].bridgeEmitter = e
			else
				e = spawnFire(x, y, z, {
					unitID = unitID,
					yOffset = p and p.yOffset or 12,
					radius = mathMax(3.5, 10 * wreckScale * sm),
					scale = wreckScale * sm,
					scavenger = scavenger,
					duration = deathDuration,
					emberDuration = deathDuration,
					smokeDuration = deathDuration + CONFIG.unitSmokeExtra,
				})
				if e then
					e.keepAfterUnitGone = true
					applyWreckFadeParams(e)
					pendingWreckFire[unitID].bridgeEmitter = e
				end
			end
		elseif e then
			e.unitID = nil
			e.fireEnd = mathMin(e.fireEnd, cachedGameFrame)
			e.emberEnd = mathMin(e.emberEnd, cachedGameFrame)
		end
	else
		pendingWreckFire[unitID] = nil
		if e then
			e.unitID = nil
			e.fireEnd = mathMin(e.fireEnd, cachedGameFrame)
			e.emberEnd = mathMin(e.emberEnd, cachedGameFrame)
		end
	end
end

-- Bridge so SYNCED gadgets can request fire effects via SendToUnsynced:
--   SendToUnsynced("fire_spawn", x, y, z, scale, duration)
--   SendToUnsynced("fire_wreck", x, y, z, scale)
--   SendToUnsynced("treefire_start", featureID, x, y, z, height, radius, canopyFrac, dirx, dirz, fallFrames, burnFrames)
--   SendToUnsynced("treefire_stop", featureID)
--   SendToUnsynced("treefire_fade", featureID)
syncFireSpawn = function(_, x, y, z, scale, duration)
	spawnFire(x, y, z, { scale = scale, duration = duration })
end

syncFireWreck = function(_, x, y, z, scale)
	spawnVisibleWreckageFire(x, y, z, scale)
end

syncTreeFireStart = function(_, featureID, x, y, z, height, radius, canopyFrac, dirx, dirz, fallFrames, burnFrames)
	spawnTreeFire(featureID, x, y, z, height, radius, canopyFrac, dirx, dirz, fallFrames, burnFrames)
end

syncTreeFireStop = function(_, featureID)
	stopTreeFire(featureID)
end

syncTreeFireFade = function(_, featureID)
	fadeTreeFire(featureID)
end

local fpsUpdateInterval = 1
local lastFpsCheckFrame = 0
local lastFireUpdateFrame = -1
local nextWindUpdateFrame = 0
local nextEmitterUpdateFrame = 0
-- The fire frame for sim frame N is deferred to a spare draw frame (or run from
-- the next Update when none arrives) so it does not stack on the sim frame's cost.
local fireDrawFrame = 0
local pendingFireFrame = nil
local pendingFireDrawFrame = 0

local function runFireFrame(n)
	cachedGameFrame = n
	hasLightBridge = (ScriptLuaUI and ScriptLuaUI("EnvLightningPointLight")) and true or false
	beginPoolFrame(n)
	updatePendingWreckFire(n)

	if n >= nextEmitterUpdateFrame then
		nextEmitterUpdateFrame = n + fpsUpdateInterval
		updateEmitters(n)
		flushRange()
	end
end

function gadget:Update()
	if not particleVBO then
		return
	end

	local n = mathFloor(Spring.GetGameFrame() or 0)
	if n <= lastFireUpdateFrame then
		return
	end
	lastFireUpdateFrame = n

	cachedGameFrame = n
	cachedAllyTeamID = spGetMyAllyTeamID()
	cachedFullView = select(2, spGetSpectatingState()) or false

	if n >= nextWindUpdateFrame then
		nextWindUpdateFrame = n + 10
		local _, _, _, _, wx, _, wz = spGetWind()
		windX = wx or 0
		windZ = wz or 0
	end

	-- FPS-based throttling for the emit pass (rendering still runs every frame)
	if n - lastFpsCheckFrame >= 15 then
		lastFpsCheckFrame = n
		local fps = spGetFPS()
		if fps > 0 then
			fpsUpdateInterval = mathMax(1, mathCeil(40 / fps))
		end
	end

	if pendingFireFrame and pendingFireFrame < n then
		-- No spare draw frame arrived before the next simframe. Catch up here;
		-- this is the low-FPS/catchup case where deferring is not achievable.
		local frame = pendingFireFrame
		pendingFireFrame = nil
		runFireFrame(frame)
		cachedGameFrame = n
	end
	pendingFireFrame = n
	pendingFireDrawFrame = fireDrawFrame
end

function gadget:DrawWorld()
	fireDrawFrame = fireDrawFrame + 1
	if pendingFireFrame and fireDrawFrame > pendingFireDrawFrame + 1 then
		local frame = pendingFireFrame
		pendingFireFrame = nil
		runFireFrame(frame)
	end
	drawParticles()
end

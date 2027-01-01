--------------------------------------------------------------------------------
-- Environmental Lightning GL4
-- GPU-instanced procedural electric arcs that grow/branch out from an origin
-- over time WITHOUT connecting to an endpoint (unlike the lightning cannon).
-- Intended as a configurable replacement for ambient lightning CEGs such as
-- "scavradiation-lightning".
--
-- Synced API (call from any synced gadget):
--   GG.SpawnEnvironmentalLightning(configName, x, y, z [, sizeScale [, intensityScale [, ownerTeamID]]])
--     configName     : key into the `lightningConfigs` table below (string)
--     x, y, z         : world origin of the burst
--     sizeScale       : optional multiplier on reach + thickness (default 1)
--     intensityScale  : optional multiplier on brightness (default 1)
--     ownerTeamID     : optional team that owns the effect (visible to that allyTeam even out of LOS)
--
-- Per-config visual parameters (see `lightningConfigs`):
--   color (r,g,b + core color), lifetime, intensity, feather, size (width + reach),
--   shape (directional bias + spread), branch count / depth, jitter, glow, etc.
--
-- Based on the rendering approach of gfx_lightning_cannon_gl4.lua (Floris).
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name = "Environmental Lightning GL4",
		desc = "GL4 instanced procedural environmental lightning bursts",
		author = "Floris",
		date = "June 2026",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- SYNCED: expose the spawn API and forward spawn requests to the renderer.
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	local SendToUnsynced = SendToUnsynced
	local spGetTeamInfo = Spring.GetTeamInfo

	function gadget:Initialize()
		---Spawns a configured lightning effect at a world position.
		---@param configName string Key of the lightning config to spawn.
		---@param x number
		---@param y number
		---@param z number
		---@param sizeScale number? Defaults to `1.0`.
		---@param intensityScale number? Defaults to `1.0`.
		---@param ownerTeamID TeamID? Team the strike belongs to, used to derive the
		---owning allyteam for visibility. Defaults to no owner.
		GG.SpawnEnvironmentalLightning = function(configName, x, y, z, sizeScale, intensityScale, ownerTeamID)
			-- This guard is necessary as long as some call sites pass in nil coordinates,
			-- e.g. unsanitized Spring.GetUnitPosition for a dead unit
			---@diagnostic disable-next-line: unnecessary-if
			if not configName or not x or not y or not z then
				return
			end
			local ownerAllyTeamID = ownerTeamID and select(6, spGetTeamInfo(ownerTeamID, false))
			SendToUnsynced(
				"envLightningSpawn",
				tostring(configName),
				x,
				y,
				z,
				sizeScale or 1.0,
				intensityScale or 1.0,
				ownerAllyTeamID or -1
			)
		end
	end

	function gadget:Shutdown()
		GG.SpawnEnvironmentalLightning = nil
	end

	return
end

--------------------------------------------------------------------------------
-- UNSYNCED (rendering)
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Lightning config presets.
-- Each entry is a fully self-contained look. Add new entries here and reference
-- them by name from synced code via GG.SpawnEnvironmentalLightning("name", ...).
--
-- Fields:
--   r,g,b            edge (outer) color
--   coreR,coreG,coreB  hot core color (auto-brightened from edge if omitted)
--   lifeFrames       total lifetime in sim frames (30 = 1s)
--   intensity        overall brightness multiplier
--   feather          0..1 edge softness (0 = crisp, 1 = very soft/diffuse glow)
--   baseWidth        bolt core thickness in elmos
--   reach            full length of the primary arms in elmos
--   branchCount      number of primary arms shooting out of the origin
--   childCount       child forks spawned per branch node (may be fractional; the
--                    .x part is a per-node chance of one more fork)
--   childDecay       0..1 multiplier applied to childCount at each deeper depth, so
--                    forking thins out further from the origin. 1 = no decay
--                    (constant), 0.5 = half the forks each level deeper. Default 1.
--   maxDepth         recursion depth of forking (0 = only primary arms)
--   segments         jagged segments per arm (visual detail)
--   jitterAmp        perpendicular jaggedness amplitude in elmos
--   glowBrightness   additive halo brightness
--   vbias            vertical direction bias of primary arms (-1 down .. 1 up)
--   spread           child fork angular spread in radians
--   growFrac         fraction of life an arm takes to extend to full length
--   flowFrac         0..0.95 how much the arm tail advances toward the tip
--                    during growth (higher = stronger outward propagation)
--   tipTaper         leading-tip (far end) thinning (0.1 = sharp point, 1 = no taper)
--   rootTaper        origin (start) thinning (0.1 = sharp point, 1 = no taper/full width)
--   sizeVarMin/Max   random per-burst size range multiplier (correlates complexity/lifetime)
--   intensityVar     extra random intensity variance around size-correlated base
--   lifeVar          extra random lifetime variance around complexity-correlated base
--   maxIntensityScale optional cap on per-burst intensityScale after variation
--   maxStrikes       max number of discrete "restrikes" over the lifetime. Each
--                    strike shows a fresh branch shape that grows + fades within
--                    its own time window (no per-frame flicker). 1 = single strike
--                    (default). Only longer/richer bursts reach the higher counts.
--   strikeOverlap    0..0.9 fraction by which consecutive strikes overlap in time
--                    (higher = the next strike appears before the previous fully
--                    fades; 0 = clean sequential strikes). Default 0.25.
--   restrikeChance   0..1 probability that an eligible (complex enough) burst is
--                    allowed to restrike at all. 1 = always (default), 0.3 = only
--                    ~30% of eligible bursts get multiple strikes, the rest are one.
--   strikeFullDist   camera distance (elmos) within which full strike count is used.
--   strikeCullDist   camera distance beyond which bursts are forced to a single
--                    strike; between full and cull it ramps down linearly (perf).
--
-- Deferred GL4 point light flashed at each burst origin (needs the GL4 deferred
-- lighting widget). All optional; lightBrightness/lightRadius 0 or absent = no light.
--   lightBrightness  light alpha/brightness multiplier (multiplied by burstIntensity)
--   lightRadius      light radius in elmos (scales with burst size)
--   lightRadiusComplexity  extra radius FRACTION at full burst complexity (0..n).
--                    e.g. 0.5 = up to +50% radius for the biggest/richest bolts.
--                    Complexity aggregates size, child count, lifetime and intensity.
--   lightLifeComplexity    extra lifetime FRACTION at full burst complexity (0..n).
--                    e.g. 0.5 = up to +50% light lifetime for the biggest bolts.
--   lightColor       {r,g,b} light color (default = bolt core color coreR/G/B)
--   lightLifeFrames  light lifetime in sim frames (default = the burst's lifetime)
--   lightSustainFrac 0..1 fraction of lifetime held at full brightness before the
--                    fade-out (default 0.6)
--   lightModelFactor / lightSpecular / lightScattering / lightLensflare
--                    deferred-light surface response factors (defaults 1,1,1,0)
--
-- Optional "scatter" fields (for unit-centered bursts that crackle around an
-- area over time, e.g. the commander-spawn effect). When scatterCount > 0 the
-- API call emits one central burst plus a stream of smaller delayed sub-bursts
-- spread across an area:
--   startDelay        frames to wait before the central burst (and scatter window)
--   centerHeight      vertical offset (elmos) added to the central burst origin
--   centerSizeScale   size multiplier for the central burst
--   centerIntensityScale  intensity multiplier for the central burst
--   scatterCount      number of scattered area sparks
--   scatterFrames     time window (frames) over which sparks appear
--   scatterRadius     horizontal scatter radius (elmos)
--   scatterHeightMin/Max  vertical offset range for sparks (elmos)
--   scatterSizeMin/Max    size scale range for sparks (small -> simpler/shorter)
--   scatterIntensityScale intensity multiplier for sparks
--   scatterWidthScale     width multiplier for sparks (thickness only)
--   alwaysVisible     when true, bypasses local LOS filtering (still per-client)
--
-- Optional ground scorch at the origin, drawn by the Decals GL4 widget so it follows
-- the terrain and stays under the unit platters (a CEG billboard does neither):
--   scorch = { texture = decal atlas path, size = elmos, lifeFrames,
--              alpha = start alpha (above 1 holds full opacity longer), fadeInFrames }
--------------------------------------------------------------------------------
local lightningConfigs = {
	scavradiation = {
		alwaysVisible = true,
		r = 0.50,
		g = 0.4,
		b = 1.00,
		coreR = 0.82,
		coreG = 0.7,
		coreB = 1.00,
		lifeFrames = 9,
		intensity = 0.20,
		feather = 0.4,
		baseWidth = 2.3,
		reach = 425,
		floodCap = 192, -- staggered bosses request many per frame, a lower cap leaves room for other effects
		branchCount = 1,
		childCount = 1.5,
		childDecay = 0.6, -- forks thin out with depth (1.2 -> 0.72 -> 0.43 ...)
		maxDepth = 5,
		segments = 8,
		jitterAmp = 20,
		glowBrightness = 0.4,
		vbias = 0.20,
		spread = 1.57,
		growFrac = 0.15,
		flowFrac = 0.08,
		tipTaper = 0.1,
		rootTaper = 0.1,
		sizeVarMin = 0.72,
		sizeVarMax = 1.14,
		intensityVar = 0.75,
		lifeVar = 0.8,
		maxStrikes = 3,
		strikeOverlap = 0.25,
		restrikeChance = 0.6, -- only ~half of eligible bursts get extra strikes
		strikeFullDist = 2200, -- full strike count within this camera distance
		strikeCullDist = 5000, -- forced to a single strike beyond this distance
		-- deferred GL4 point light flashed at the burst origin (0 brightness = off)
		lightRadius = 450,
		lightBrightness = 0.08,
		lightSustainFrac = 0.6, -- hold full brightness for 60% of life, then fade
		lightColor = { 0.88, 0.5, 1.0 }, -- override; default follows core color
		lightLifeFrames = 6, -- override base; default = burst lifetime
		lightRadiusComplexity = 0.65, -- big/rich bolts: up to +50% radius
		lightLifeComplexity = 0.4, -- big/rich bolts: up to +50% light lifetime
		lightModelFactor = 0.5,
		-- lightSpecular    = 1.0,
		lightScattering = 1.0,
		-- lightLensflare   = 0.0,
	},

	zombiestrike = {
		r = 0.50,
		g = 0.4,
		b = 1.00,
		coreR = 0.88,
		coreG = 0.78,
		coreB = 1.00,
		lifeFrames = 14,
		intensity = 0.4,
		feather = 0.4,
		baseWidth = 3.2,
		reach = 520,
		branchCount = 1,
		childCount = 2,
		childDecay = 0.5,
		maxDepth = 3,
		segments = 10,
		jitterAmp = 14,
		glowBrightness = 0.5,
		vbias = 1.0,
		spread = 0.9,
		growFrac = 0.12,
		flowFrac = 0.05,
		tipTaper = 0.3,
		rootTaper = 0.6,
		sizeVarMin = 0.9,
		sizeVarMax = 1.1,
		intensityVar = 0.2,
		lifeVar = 0.2,
		maxStrikes = 2,
		strikeOverlap = 0.3,
		restrikeChance = 1.0,
		lightRadius = 520,
		lightBrightness = 0.14,
		lightSustainFrac = 0.5,
		lightColor = { 0.88, 0.5, 1.0 },
		lightModelFactor = 0.5,
		lightScattering = 1.0,
	},
	junoareastorm = {
		r = 0.44,
		g = 0.94,
		b = 0.5,
		coreR = 0.66,
		coreG = 1.00,
		coreB = 0.7,
		lifeFrames = 10,
		intensity = 0.66,
		feather = 0.42,
		baseWidth = 1.25,
		reach = 280,
		branchCount = 1,
		childCount = 1.0,
		maxDepth = 2,
		segments = 6,
		jitterAmp = 28,
		glowBrightness = 0.35,
		vbias = 0.18,
		spread = 1.4,
		growFrac = 0.2,
		flowFrac = 0.08,
		tipTaper = 0.1,
		rootTaper = 0.1,
		sizeVarMin = 0.82,
		sizeVarMax = 1.08,
		intensityVar = 0.6,
		lifeVar = 0.4,
		maxStrikes = 1,
		lightRadius = 340,
		lightBrightness = 0.05,
		lightSustainFrac = 0.58,
		lightColor = { 0.55, 1.0, 0.58 },
		lightLifeFrames = 6,
		lightRadiusComplexity = 0.4,
		lightLifeComplexity = 0.25,
		lightModelFactor = 0.45,
		lightScattering = 1.0,
	},

	junodamagezap = {
		r = 0.30,
		g = 0.8,
		b = 0.35,
		coreR = 0.70,
		coreG = 1.00,
		coreB = 0.75,
		lifeFrames = 6,
		intensity = 0.2,
		feather = 0.45,
		baseWidth = 0.9,
		reach = 50,
		branchCount = 2,
		childCount = 0.5,
		maxDepth = 1,
		segments = 3,
		jitterAmp = 12,
		glowBrightness = 0.26,
		vbias = 0.3,
		spread = 1.8,
		growFrac = 0.35,
		flowFrac = 0.14,
		tipTaper = 0.18,
		rootTaper = 0.12,
		sizeVarMin = 0.9,
		sizeVarMax = 1.1,
		intensityVar = 0.2,
		lifeVar = 0.2,
		maxStrikes = 1,
		lightRadius = 120,
		lightBrightness = 0.04,
		lightSustainFrac = 0.45,
		lightColor = { 0.65, 1.0, 0.72 },
		lightLifeFrames = 4,
		lightModelFactor = 0.4,
		lightScattering = 1.0,
	},

	-- Electric burst for paralyzer (EMP) weapon impacts. A single burst is a
	-- compact star of arcs crackling outward from the hit point; the EMP lightning
	-- gadget (gfx_emp_lightning.lua) scales reach/intensity by weapon AoE+damage
	-- and fires several of these around the blast for larger weapons, so the look
	-- here is intentionally one self-contained "zap" rather than an area effect.
	empimpact = {
		r = 0.40,
		g = 0.60,
		b = 1.00,
		coreR = 0.80,
		coreG = 0.90,
		coreB = 1.00,
		lifeFrames = 7,
		intensity = 0.2,
		feather = 0.42,
		baseWidth = 1.5,
		reach = 40, -- reach at sizeScale 1; the gadget scales by AoE
		branchCount = 2,
		childCount = 1,
		childDecay = 0.6,
		maxDepth = 3,
		segments = 6,
		jitterAmp = 16,
		glowBrightness = 0.4,
		vbias = 0.10, -- mostly outward, with a slight upward bias
		spread = 1.7,
		growFrac = 0.18,
		flowFrac = 0.1,
		tipTaper = 0.1,
		rootTaper = 0.1,
		sizeVarMin = 0.4,
		sizeVarMax = 1.3,
		intensityVar = 0.4,
		lifeVar = 0.4,
		maxStrikes = 8,
		strikeOverlap = 0.3,
		restrikeChance = 0.7,
		strikeFullDist = 2600,
		strikeCullDist = 5200,
		-- deferred GL4 point light flashed at the impact
		lightRadius = 70,
		lightBrightness = 0.025,
		lightSustainFrac = 0.5,
		lightColor = { 0.6, 0.78, 1.0 },
		lightLifeFrames = 4,
		lightRadiusComplexity = 0.6,
		lightLifeComplexity = 0.35,
		lightModelFactor = 0.5,
		lightScattering = 1.0,
		scatterCount = 1,
		scatterFrames = 40,
		scatterRadius = 40,
		scatterHeightMin = 10,
		scatterHeightMax = 20,
		scatterSizeMin = 0.4,
		scatterSizeMax = 0.7,
		scatterIntensityScale = 0.4,
		scatterWidthScale = 1.0,
	},

	-- Centered on a freshly spawned unit (commander spawn / warp-in). Unlike the
	-- airborne scavradiation cloud, this fires a strong arc burst at the unit
	-- plus a stream of smaller electric sparks crackling across the surrounding
	-- area over roughly two seconds.
	commanderspawn = {
		r = 0.55,
		g = 0.66,
		b = 1.00,
		coreR = 0.92,
		coreG = 0.96,
		coreB = 1.00,
		lifeFrames = 12,
		intensity = 0.14,
		feather = 0.5,
		baseWidth = 1.4,
		reach = 150,
		branchCount = 3,
		childCount = 2,
		maxDepth = 2,
		segments = 2,
		jitterAmp = 24,
		glowBrightness = 0.35,
		vbias = 0.35,
		spread = 3.5,
		growFrac = 0.45,
		flowFrac = 0.3,
		tipTaper = 0.1,
		rootTaper = 0.1,
		sizeVarMin = 0.85,
		sizeVarMax = 1.5,
		intensityVar = 0.4,
		lifeVar = 0.15,
		maxStrikes = 2,
		strikeOverlap = 0.25,
		restrikeChance = 0.8,
		maxIntensityScale = 1.35,
		startDelay = 18,
		-- scatter / area behaviour
		centerHeight = 20,
		centerSizeScale = 1.25,
		centerIntensityScale = 1.45,
		scatterCount = 12,
		scatterFrames = 105,
		scatterRadius = 30,
		scatterHeightMin = 10,
		scatterHeightMax = 20,
		scatterSizeMin = 0.4,
		scatterSizeMax = 0.7,
		scatterIntensityScale = 1.0,
		scatterWidthScale = 2.0,
		-- full at the spawn explosion (CEG delay 20), fades out over the last ~40% of its life
		scorch = {
			texture = "luaui/images/decals_gl4/groundscars/t_groundcrack_17_a.tga",
			size = 160,
			lifeFrames = 800,
			alpha = 2.5,
			fadeInFrames = 20,
		},
	},
}

--------------------------------------------------------------------------------
-- Localized functions
--------------------------------------------------------------------------------
local spGetGameFrame = Spring.GetGameFrame
local spIsAABBInView = Spring.IsAABBInView
local spGetCameraPosition = Spring.GetCameraPosition
local spIsPosInLos = Spring.IsPosInLos
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spGetSpectatingState = Spring.GetSpectatingState

local glBlending = gl.Blending
local glDepthTest = gl.DepthTest
local glDepthMask = gl.DepthMask
local glCulling = gl.Culling

local GL_ONE = GL.ONE
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA
local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_TRIANGLES = GL.TRIANGLES

local mathMin = math.min
local mathMax = math.max
local mathSqrt = math.sqrt
local mathSin = math.sin
local mathCos = math.cos
local mathPi = math.pi
local mathFloor = math.floor
local mathAbs = math.abs
local mathRandom = math.random

local LuaShader = gl.LuaShader
local uploadAllElements = gl.InstanceVBOTable.uploadAllElements

local function clamp(v, lo, hi)
	return v < lo and lo or (v > hi and hi or v)
end
local function lerp(a, b, t)
	return a + (b - a) * t
end
-- Probabilistic rounding: the fractional part becomes the chance of rounding up.
-- e.g. 1.5 -> 1 or 2 with equal odds, 1.2 -> mostly 1 (20% chance of 2).
local function probRound(v)
	local base = mathFloor(v)
	return (mathRandom() < (v - base)) and (base + 1) or base
end

-- When false, bolt shape/brightness no longer reroll every render frame.
-- Bursts still spawn/grow/fade normally, but each bolt stays temporally stable.
local ENABLE_DYNAMIC_ANIMATION = false

--------------------------------------------------------------------------------
-- Config / tuning constants (global shader behaviour; per-burst overrides come
-- through the instance attributes).
--------------------------------------------------------------------------------
local INITIAL_VBO_SIZE = 512
local IDLE_SKIP_FRAMES = 3
local MAX_ACTIVE = 256 -- hard cap on simultaneous bursts (direct requests refused, delayed ones drop the oldest)
local MAX_BUILDS_PER_FRAME = 24 -- bursts built per frame, the rest wait for the next frames
local MAX_PENDING = 1024 -- delayed requests are refused beyond this many scheduled bursts (a commander spawn has 13)

-- Lifetime envelope (fractions of each burst's lifeFrames)
local FADE_IN_FRAC = 0.04 -- burst fades in over this fraction of life
local FADE_OUT_FRAC = 0.19 -- burst fades out over the final fraction of life
local BRANCH_APPEAR = 0.03 -- per-arm pop-in fade window (life fraction)
-- Per-restrike envelope (fractions of each strike's own time window)
local STRIKE_FADE_IN = 0.06 -- a restrike pops in over this fraction of its window
local STRIKE_FADE_OUT = 0.15 -- a restrike fades out over the final fraction of its window

-- Dynamic animation reroll rate (steps per second) when ENABLE_DYNAMIC_ANIMATION
-- is on. 30 = rerolls 30x/sec (fast tesla buzz); lower = slower, calmer crackle.
local ANIMATE_RATE = 6.0

-- Bolt body look
local FLICKER_AMPLITUDE = 0.25
local THICKNESS_VARIATION = 0.5
local SEGMENT_LENGTH_VAR = 1.75
local JITTER_MAX_BOLT_FRAC = 0.10
local BRUSH_MAX_JITTER_FRAC = 0.5
local CORE_EDGE_START = 0.03
local CORE_EDGE_END = 0.3
local CORE_BRIGHTNESS = 2.3
local BRIGHTNESS_MULT = 2.5
local MIN_PIXEL_WIDTH = 0.0018
local TIP_TAPER_START = 0.6 -- segPos where tip taper begins (taper toward tip)
local ROOT_TAPER_END = 0.6 -- segPos where root taper ends (taper from origin)
local LENGTH_FALLOFF = 0.45 -- constant dimming toward the tip along each arm

-- Glow halo
local GLOW_WIDTH_MULT = 14.0
local GLOW_FALLOFF_POWER = 5.0
local GLOW_MIN_PIXEL_WIDTH = 0.005

local INSTANCE_STRIDE = 24 -- 6 vec4 attributes

-- Per-burst segment count range, as a multiple of cfg.segments (by complexity)
local SEGMENTS_SCALE_MIN = 0.35
local SEGMENTS_SCALE_MAX = 1.35
local SEGMENTS_MAX = 2 -- quads in the segment strip, raised to fit every config below

--------------------------------------------------------------------------------
-- Precompute derived per-config fields (core color fallback, length falloff).
--------------------------------------------------------------------------------
for _, cfg in pairs(lightningConfigs) do
	cfg.coreR = cfg.coreR or mathMin(1, cfg.r + 0.4)
	cfg.coreG = cfg.coreG or mathMin(1, cfg.g + 0.4)
	cfg.coreB = cfg.coreB or mathMin(1, cfg.b + 0.4)
	cfg.feather = cfg.feather or 0.5
	cfg.intensity = cfg.intensity or 1.0
	cfg.childCount = cfg.childCount or 0
	cfg.childDecay = clamp(cfg.childDecay or 1.0, 0.0, 1.0)
	cfg.maxDepth = cfg.maxDepth or 0
	cfg.growFrac = cfg.growFrac or 0.4
	cfg.flowFrac = clamp(cfg.flowFrac or 0.0, 0.0, 0.95)
	cfg.tipTaper = cfg.tipTaper or 0.15
	cfg.rootTaper = cfg.rootTaper or 1.0
	cfg.vbias = cfg.vbias or 0.0
	cfg.spread = cfg.spread or 0.8
	cfg.sizeVarMin = cfg.sizeVarMin or 1.0
	cfg.sizeVarMax = cfg.sizeVarMax or 1.0
	cfg.intensityVar = cfg.intensityVar or 0.0
	cfg.lifeVar = cfg.lifeVar or 0.0
	cfg.maxStrikes = mathMax(1, cfg.maxStrikes or 1)
	cfg.strikeOverlap = clamp(cfg.strikeOverlap or 0.25, 0.0, 0.9)
	cfg.restrikeChance = clamp(cfg.restrikeChance or 1.0, 0.0, 1.0)
	cfg.strikeFullDist = cfg.strikeFullDist or 2200 -- within this dist: full strikes
	cfg.strikeCullDist = cfg.strikeCullDist or 5000 -- beyond this dist: single strike
	SEGMENTS_MAX = mathMax(SEGMENTS_MAX, mathFloor(cfg.segments * SEGMENTS_SCALE_MAX + 0.5))
end

--------------------------------------------------------------------------------
-- Shaders
--------------------------------------------------------------------------------
local boltVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 10000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

// Strip vertex: xy = quad corner (-1..1), z = segment index
layout (location = 0) in vec4 cornerAndSeg;

// Per-instance (one per arm)
layout (location = 1) in vec4 startPosAndWidth;   // xyz = arm start, w = base width
layout (location = 2) in vec4 endPosAndTip;       // xyz = current (grown) tip, w = tip taper
layout (location = 3) in vec4 coreColor;          // rgb = core color, a = alphaMul
layout (location = 4) in vec4 edgeColor;          // rgb = edge color, a = root taper
layout (location = 5) in vec4 boltParams;         // x = seed, y = unused, z = segCount, w = jitterAmp
layout (location = 6) in vec4 extraParams;        // x = widthMul, y = widthScale, z = glowMult, w = feather

out DataVS {
	vec3 vCoreColor;
	vec3 vEdgeColor;
	float alpha;
	float widthPos;
	float coverage;
	float feather;
};

float hash11(float x) { return fract(sin(x * 12.9898) * 43758.5453); }

void cullVertex() { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); }

void main()
{
	float segIndex = cornerAndSeg.z;
	float segCount = boltParams.z;
	if (segIndex >= segCount) { cullVertex(); return; }

	vec3 startPos   = startPosAndWidth.xyz;
	float baseWidth = startPosAndWidth.w * extraParams.y * extraParams.x;
	vec3 endPos     = endPosAndTip.xyz;
	float tipTaper  = endPosAndTip.w;
	float rootTaper = edgeColor.a;

	float seed     = boltParams.x;
	float jitterAmp= boltParams.w;

	vec3 boltDir = endPos - startPos;
	float boltLen = length(boltDir);
	if (boltLen < 0.01 || segCount < 1.0) { cullVertex(); return; }
	vec3 forward = boltDir / boltLen;

	vec3 upRef = abs(forward.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 perpA = normalize(cross(forward, upRef));
	vec3 perpB = normalize(cross(forward, perpA));

	float frameTick = ENV_LIGHTNING_ANIMATE > 0.5 ? floor(timeInfo.z * ANIMATE_RATE) : 0.0;

	// Per-segment t with deterministic per-boundary length jitter (endpoints fixed)
	float yNorm = cornerAndSeg.y * 0.5 + 0.5;
	float invSeg = 1.0 / segCount;
	float lenVarAmp = SEGMENT_LENGTH_VAR * invSeg * 0.5;
	float b0 = segIndex;
	float b1 = segIndex + 1.0;
	float off0 = (b0 > 0.5 && b0 < segCount - 0.5) ? (hash11(seed * 41.0 + b0 * 17.3 + frameTick * 0.29) * 2.0 - 1.0) * lenVarAmp : 0.0;
	float off1 = (b1 > 0.5 && b1 < segCount - 0.5) ? (hash11(seed * 41.0 + b1 * 17.3 + frameTick * 0.29) * 2.0 - 1.0) * lenVarAmp : 0.0;
	float t0 = b0 * invSeg + off0;
	float t1 = b1 * invSeg + off1;
	float tHere = mix(t0, t1, yNorm);
	float tNext = (yNorm < 0.5) ? t1 : t0;

	float keyHere = seed * 13.0 + tHere * 91.0 + frameTick * 0.37;
	float keyNext = seed * 13.0 + tNext * 91.0 + frameTick * 0.37;

	float jitterScale = min(jitterAmp, boltLen * JITTER_MAX_BOLT_FRAC);

	float endFadeHere = sin(tHere * 3.14159);
	float endFadeNext = sin(tNext * 3.14159);
	vec3 jitHere = (perpA * hash11(keyHere) + perpB * hash11(keyHere + 7.7)) * 2.0 - (perpA + perpB);
	vec3 jitNext = (perpA * hash11(keyNext) + perpB * hash11(keyNext + 7.7)) * 2.0 - (perpA + perpB);
	jitHere *= jitterScale * endFadeHere;
	jitNext *= jitterScale * endFadeNext;

	vec3 posHere = mix(startPos, endPos, tHere) + jitHere;
	vec3 posNext = mix(startPos, endPos, tNext) + jitNext;

	vec3 segDir = posNext - posHere;
	float segLen = length(segDir);
	if (segLen < 0.0001) { cullVertex(); return; }
	segDir /= segLen;

	vec3 camPos = cameraViewInv[3].xyz;
	vec3 toCam  = normalize(camPos - posHere);
	vec3 right  = cross(segDir, toCam);
	float rightLen = length(right);
	if (rightLen < 0.3) {
		vec3 fb = normalize(cross(segDir, vec3(0.0, 1.0, 0.0)));
		if (length(fb) < 0.001) fb = normalize(cross(segDir, vec3(1.0, 0.0, 0.0)));
		float bl = clamp(rightLen / 0.3, 0.0, 1.0);
		right = normalize(mix(fb, right / max(rightLen, 0.001), bl));
	} else {
		right = right / rightLen;
	}

	float segWobble = mix(1.0 - THICKNESS_VARIATION, 1.0 + THICKNESS_VARIATION,
		hash11(seed * 3.1 + segIndex * 5.7 + frameTick * 0.21));
	float flicker = 1.0;
	if (ENV_LIGHTNING_ANIMATE > 0.5) {
		float flickerSeed = seed * 0.97 + frameTick * 0.13;
		flicker = 1.0 - FLICKER_AMPLITUDE * 0.5 + FLICKER_AMPLITUDE * hash11(flickerSeed);
	}

	// Leading-tip taper: thin toward the (unconnected) far end.
	float tipW = mix(1.0, tipTaper, smoothstep(TIP_TAPER_START, 1.0, tHere));
	// Root taper: thin toward the origin (1.0 = no taper, full width at start).
	float rootW = mix(1.0, rootTaper, 1.0 - smoothstep(0.0, ROOT_TAPER_END, tHere));

	float width = baseWidth * segWobble * flicker * tipW * rootW;

	float camDist = length(camPos - mix(startPos, endPos, 0.5));
	float minWidth = camDist * MIN_PIXEL_WIDTH;
	minWidth = min(minWidth, jitterScale * BRUSH_MAX_JITTER_FRAC);
	float coverageVal = clamp(width / max(minWidth, 0.001), 0.0, 1.0);
	width = max(width, minWidth);

	vec3 vertexWorld = posHere + right * cornerAndSeg.x * width;
	gl_Position = cameraViewProj * vec4(vertexWorld, 1.0);

	vCoreColor = coreColor.rgb;
	vEdgeColor = edgeColor.rgb;
	widthPos = cornerAndSeg.x;
	coverage = coverageVal;
	feather  = extraParams.w;

	alpha = coreColor.a * coverageVal * flicker * (1.0 - LENGTH_FALLOFF * tHere);
}
]]

local boltFsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 20000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

in DataVS {
	vec3 vCoreColor;
	vec3 vEdgeColor;
	float alpha;
	float widthPos;
	float coverage;
	float feather;
};

out vec4 fragColor;

void main(void)
{
	float edgeDist = abs(widthPos);
	float fw = fwidth(edgeDist);
	float coreEnd = CORE_EDGE_END * mix(1.0, 2.5, feather);
	float aaStart = CORE_EDGE_START - fw * 0.5;
	float aaEnd   = max(coreEnd, CORE_EDGE_START + fw);
	float coreFactor = 1.0 - smoothstep(aaStart, aaEnd, edgeDist);

	float radial = 1.0 - smoothstep(0.0, 1.0, edgeDist);

	vec3 col = mix(vEdgeColor, vCoreColor, coreFactor);
	col *= BRIGHTNESS_MULT;
	col *= (1.0 + coreFactor * CORE_BRIGHTNESS);
	col *= radial * alpha;

	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	if (lum < 0.0005) discard;
	float edgeSoft = smoothstep(0.0005, 0.004, lum);
	col *= edgeSoft;

	fragColor = vec4(col, 0.0);
}
]]

-- Glow: ONE camera-facing quad per arm along the straight start->tip axis.
local glowVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 30000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

layout (location = 0) in vec4 cornerAndSeg;
layout (location = 1) in vec4 startPosAndWidth;
layout (location = 2) in vec4 endPosAndTip;
layout (location = 3) in vec4 coreColor;
layout (location = 4) in vec4 edgeColor;
layout (location = 5) in vec4 boltParams;
layout (location = 6) in vec4 extraParams;

out DataVS {
	float widthPos;
	float lengthT;
	vec3 glowColor;
	float alpha;
	float glowMult;
	float feather;
};

float hash11(float x) { return fract(sin(x * 12.9898) * 43758.5453); }

void main()
{
	vec3 startPos   = startPosAndWidth.xyz;
	float baseWidth = startPosAndWidth.w * extraParams.y * extraParams.x;
	vec3 endPos     = endPosAndTip.xyz;

	float seed     = boltParams.x;
	float segCount = boltParams.z;
	float jitterAmp= boltParams.w;

	vec3 boltDir = endPos - startPos;
	float boltLen = length(boltDir);
	if (boltLen < 0.01 || segCount < 1.0) { gl_Position = vec4(2.0,2.0,2.0,1.0); return; }
	// One glow quad per arm: drawAll only draws the first quad of the strip.
	vec3 forward = boltDir / boltLen;

	float yNorm = cornerAndSeg.y * 0.5 + 0.5;
	float tHere = yNorm;
	vec3 posOnAxis = mix(startPos, endPos, tHere);

	vec3 camPos = cameraViewInv[3].xyz;
	vec3 toCam  = normalize(camPos - posOnAxis);
	vec3 right  = cross(forward, toCam);
	float rightLen = length(right);
	if (rightLen < 0.3) {
		vec3 fb = normalize(cross(forward, vec3(0.0, 1.0, 0.0)));
		if (length(fb) < 0.001) fb = normalize(cross(forward, vec3(1.0, 0.0, 0.0)));
		float bl = clamp(rightLen / 0.3, 0.0, 1.0);
		right = normalize(mix(fb, right / max(rightLen, 0.001), bl));
	} else {
		right = right / rightLen;
	}

	float flicker = 1.0;
	if (ENV_LIGHTNING_ANIMATE > 0.5) {
		float frameTick = floor(timeInfo.z * ANIMATE_RATE);
		flicker = 1.0 - FLICKER_AMPLITUDE * 0.5 + FLICKER_AMPLITUDE * hash11(seed * 0.97 + frameTick * 0.13);
	}
	float jitterScale = min(jitterAmp, boltLen * JITTER_MAX_BOLT_FRAC);
	float jitterRatio = clamp(jitterScale / max(boltLen, 0.001), 0.0, 1.0);
	// Strongly bent/jagged branches can diverge from the straight glow axis;
	// tighten + dim the halo there to reduce off-axis glow bleed.
	float alignment = 1.0 - smoothstep(0.02, 0.10, jitterRatio);
	float glowWidth = baseWidth * GLOW_WIDTH_MULT * flicker * mix(0.58, 1.0, alignment);

	float camDist = length(camPos - posOnAxis);
	float minWidth = camDist * GLOW_MIN_PIXEL_WIDTH;
	float coverageVal = clamp(glowWidth / max(minWidth, 0.001), 0.0, 1.0);
	glowWidth = max(glowWidth, minWidth);

	vec3 vertexWorld = posOnAxis + right * cornerAndSeg.x * glowWidth;
	gl_Position = cameraViewProj * vec4(vertexWorld, 1.0);

	widthPos = cornerAndSeg.x;
	lengthT  = tHere;
	glowColor = edgeColor.rgb;
	alpha = coreColor.a * flicker * coverageVal * (1.0 - LENGTH_FALLOFF * tHere) * mix(0.72, 1.0, alignment);
	glowMult = extraParams.z;
	feather  = extraParams.w;
}
]]

local glowFsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 40000

//__DEFINES__
//__ENGINEUNIFORMBUFFERDEFS__

in DataVS {
	float widthPos;
	float lengthT;
	vec3 glowColor;
	float alpha;
	float glowMult;
	float feather;
};

out vec4 fragColor;

void main(void)
{
	float edgeDist = abs(widthPos);
	if (edgeDist >= 1.0) discard;
	// Softer (lower power) falloff for higher feather -> wider diffuse halo.
	float power = GLOW_FALLOFF_POWER * mix(1.6, 0.5, feather);
	float g = exp(-edgeDist * edgeDist * power);
	float edgeVal = exp(-power);
	float falloff = max(g - edgeVal, 0.0) / max(1.0 - edgeVal, 0.0001);
	// Anchor glow to zero at the origin and the tip.
	float lengthEndFade = sin(clamp(lengthT, 0.0, 1.0) * 3.14159);
	falloff *= lengthEndFade;
	vec3 col = glowColor * (falloff * alpha * glowMult);
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	if (lum < 0.001) discard;
	fragColor = vec4(col, 0.0);
}
]]

--------------------------------------------------------------------------------
-- Shader #define configs
--------------------------------------------------------------------------------
local function ensureFloatDefines(cfg)
	for k, v in pairs(cfg) do
		if type(v) == "number" and v == mathFloor(v) then
			cfg[k] = v + 0.00001
		end
	end
	return cfg
end

local boltShaderConfig = {
	FLICKER_AMPLITUDE = FLICKER_AMPLITUDE,
	THICKNESS_VARIATION = THICKNESS_VARIATION,
	SEGMENT_LENGTH_VAR = SEGMENT_LENGTH_VAR,
	ENV_LIGHTNING_ANIMATE = ENABLE_DYNAMIC_ANIMATION and 1 or 0,
	ANIMATE_RATE = ANIMATE_RATE,
	JITTER_MAX_BOLT_FRAC = JITTER_MAX_BOLT_FRAC,
	BRUSH_MAX_JITTER_FRAC = BRUSH_MAX_JITTER_FRAC,
	CORE_EDGE_START = CORE_EDGE_START,
	CORE_EDGE_END = CORE_EDGE_END,
	CORE_BRIGHTNESS = CORE_BRIGHTNESS,
	BRIGHTNESS_MULT = BRIGHTNESS_MULT,
	MIN_PIXEL_WIDTH = MIN_PIXEL_WIDTH,
	TIP_TAPER_START = TIP_TAPER_START,
	ROOT_TAPER_END = ROOT_TAPER_END,
	LENGTH_FALLOFF = LENGTH_FALLOFF,
}

local glowShaderConfig = {
	FLICKER_AMPLITUDE = FLICKER_AMPLITUDE,
	ENV_LIGHTNING_ANIMATE = ENABLE_DYNAMIC_ANIMATION and 1 or 0,
	ANIMATE_RATE = ANIMATE_RATE,
	GLOW_WIDTH_MULT = GLOW_WIDTH_MULT,
	GLOW_FALLOFF_POWER = GLOW_FALLOFF_POWER,
	GLOW_MIN_PIXEL_WIDTH = GLOW_MIN_PIXEL_WIDTH,
	JITTER_MAX_BOLT_FRAC = JITTER_MAX_BOLT_FRAC,
	LENGTH_FALLOFF = LENGTH_FALLOFF,
}

--------------------------------------------------------------------------------
-- GL4 state
--------------------------------------------------------------------------------

---@type InstanceVBOTable?
local boltVBO
local boltShader
local glowShader

local function goodbye(reason)
	Spring.Echo("[Environmental Lightning GL4] removing self: " .. tostring(reason))
	gadgetHandler:RemoveGadget()
end

-- One quad per segment, 4 vertices of (corner x, corner y, segIndex, 0) each.
local function makeSegmentStrip(numQuads)
	local vertexVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	local indexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if not vertexVBO or not indexVBO then
		return nil
	end
	local corners = { -1, -1, -1, 1, 1, 1, 1, -1 }
	local vertices, indices = {}, {}
	for q = 0, numQuads - 1 do
		for c = 0, 3 do
			local v = (q * 4 + c) * 4
			vertices[v + 1] = corners[c * 2 + 1]
			vertices[v + 2] = corners[c * 2 + 2]
			vertices[v + 3] = q
			vertices[v + 4] = 0
		end
		local b, i = q * 4, q * 6
		indices[i + 1], indices[i + 2], indices[i + 3] = b, b + 1, b + 2
		indices[i + 4], indices[i + 5], indices[i + 6] = b + 2, b + 3, b
	end
	vertexVBO:Define(numQuads * 4, { { id = 0, name = "cornerAndSeg", size = 4 } })
	vertexVBO:Upload(vertices)
	indexVBO:Define(numQuads * 6)
	indexVBO:Upload(indices)
	return vertexVBO, indexVBO
end

local function initGL4()
	ensureFloatDefines(boltShaderConfig)
	ensureFloatDefines(glowShaderConfig)

	boltShader = LuaShader.CheckShaderUpdates({
		vsSrc = boltVsSrc,
		fsSrc = boltFsSrc,
		shaderName = "EnvLightningBoltGL4",
		uniformFloat = {},
		shaderConfig = boltShaderConfig,
		forceupdate = true,
	})
	if not boltShader then
		goodbye("Failed to compile bolt shader")
		return false
	end

	glowShader = LuaShader.CheckShaderUpdates({
		vsSrc = glowVsSrc,
		fsSrc = glowFsSrc,
		shaderName = "EnvLightningGlowGL4",
		uniformFloat = {},
		shaderConfig = glowShaderConfig,
		forceupdate = true,
	})
	if not glowShader then
		goodbye("Failed to compile glow shader")
		return false
	end

	local stripVBO, indexVBO = makeSegmentStrip(SEGMENTS_MAX)
	if not stripVBO then
		goodbye("Failed to create segment strip")
		return false
	end

	local boltLayout = {
		{ id = 1, name = "startPosAndWidth", size = 4 },
		{ id = 2, name = "endPosAndTip", size = 4 },
		{ id = 3, name = "coreColor", size = 4 },
		{ id = 4, name = "edgeColor", size = 4 },
		{ id = 5, name = "boltParams", size = 4 },
		{ id = 6, name = "extraParams", size = 4 },
	}
	boltVBO = gl.InstanceVBOTable.makeInstanceVBOTable(boltLayout, INITIAL_VBO_SIZE, "envLightningVBO")
	if not boltVBO then
		goodbye("Failed to create bolt VBO")
		return false
	end
	boltVBO.VAO = boltVBO:makeVAOandAttach(stripVBO, boltVBO.instanceVBO, indexVBO)
	return true
end

local function resizeBoltVBO(needed)
	local newMax = boltVBO.maxElements
	while newMax < needed do
		newMax = newMax * 2
	end
	boltVBO.maxElements = newMax
	local newInstanceVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	newInstanceVBO:Define(newMax, boltVBO.layout)
	boltVBO.instanceVBO:Delete()
	boltVBO.instanceVBO = newInstanceVBO
	local data = boltVBO.instanceData
	local step = boltVBO.instanceStep
	for i = #data + 1, step * newMax do
		data[i] = 0
	end
	boltVBO.VAO:Delete()
	boltVBO.VAO = boltVBO:makeVAOandAttach(boltVBO.vertexVBO, boltVBO.instanceVBO, boltVBO.indexVBO)
end

local function cleanupGL4()
	if boltVBO then
		boltVBO:Delete()
		boltVBO = nil
	end
end

--------------------------------------------------------------------------------
-- Active bursts
-- Each burst: { cfg, x,y,z, birthFrame, seed, sizeScale, intensityScale,
--               aabbPad, branches = { {sx,sy,sz, dx,dy,dz, len, startFrac,
--               growFrac, seed, widthScale} ... } }
--------------------------------------------------------------------------------
local active = {} -- array of bursts
local nActive = 0
local idleSkipCounter = 0
local lastBuildFrame = -1

local cachedAllyTeamID = -1
local cachedSpecFullView = false

local function updateViewCache()
	cachedAllyTeamID = spGetMyAllyTeamID() or -1
	local _, fullView = spGetSpectatingState()
	cachedSpecFullView = fullView and true or false
end

-- Build an arbitrary perpendicular basis around a unit forward vector.
local function perpBasis(fx, fy, fz)
	local upX, upY, upZ = 0, 1, 0
	if mathAbs(fy) > 0.9 then
		upX, upY, upZ = 1, 0, 0
	end
	local ax = fy * upZ - fz * upY
	local ay = fz * upX - fx * upZ
	local az = fx * upY - fy * upX
	local al = mathSqrt(ax * ax + ay * ay + az * az)
	if al > 0.001 then
		ax, ay, az = ax / al, ay / al, az / al
	end
	local bx = fy * az - fz * ay
	local by = fz * ax - fx * az
	local bz = fx * ay - fy * ax
	return ax, ay, az, bx, by, bz
end

-- Generate the branch tree of a burst (deterministic per-burst via math.random
-- seeded look; values are unsynced/visual only, so plain math.random is fine).
local function buildBranches(cfg, sizeScale, branchCount, childCount, maxDepth, growFrac)
	local branches = {}
	local n = 0
	local reach = cfg.reach * sizeScale
	local spread = cfg.spread
	local vbias = cfg.vbias
	-- Per-depth child decay: each deeper level forks less. 1 = no decay (constant),
	-- 0.5 = half as many children each level deeper. Fractional counts resolve via
	-- probabilistic rounding, so a count of e.g. 0.6 = 60% chance of one more fork.
	local childDecay = cfg.childDecay

	-- recursive generation via explicit stack to avoid deep closures.
	-- childrem is this node's (already decayed) expected child count.
	local function addBranch(sx, sy, sz, dx, dy, dz, len, startFrac, growFrac, depth, widthScale, childrem)
		n = n + 1
		branches[n] = {
			sx = sx,
			sy = sy,
			sz = sz,
			dx = dx,
			dy = dy,
			dz = dz,
			len = len,
			startFrac = startFrac,
			growFrac = growFrac,
			seed = mathRandom() * 1000.0,
			widthScale = widthScale,
		}
		if depth >= maxDepth then
			return
		end
		local kids = probRound(childrem)
		if kids <= 0 then
			return
		end
		local childremNext = childrem * childDecay
		local ax, ay, az, bx, by, bz = perpBasis(dx, dy, dz)
		for _ = 1, kids do
			local anchorFrac = 0.30 + mathRandom() * 0.55
			-- child base position along this (straight) arm
			local cx = sx + dx * len * anchorFrac
			local cy = sy + dy * len * anchorFrac
			local cz = sz + dz * len * anchorFrac
			-- child direction = arm dir rotated by a random angle within spread
			local angle = (mathRandom() * 2.0 - 1.0) * spread
			local roll = mathRandom() * 2.0 * mathPi
			local rc, rs = mathCos(roll), mathSin(roll)
			local pmx = ax * rc + bx * rs
			local pmy = ay * rc + by * rs
			local pmz = az * rc + bz * rs
			local c, s = mathCos(angle), mathSin(angle)
			local ndx = dx * c + pmx * s
			local ndy = dy * c + pmy * s
			local ndz = dz * c + pmz * s
			-- Keep forks from pointing below horizontal too.
			if ndy < 0.0 then
				ndy = 0.0
			end
			local nl = mathSqrt(ndx * ndx + ndy * ndy + ndz * ndz)
			if nl > 0.001 then
				ndx, ndy, ndz = ndx / nl, ndy / nl, ndz / nl
			end
			local childLen = len * (0.45 + mathRandom() * 0.30)
			local childStart = startFrac + growFrac * anchorFrac
			if childStart < 0.98 then
				addBranch(
					cx,
					cy,
					cz,
					ndx,
					ndy,
					ndz,
					childLen,
					childStart,
					growFrac * 0.7,
					depth + 1,
					widthScale * 0.7,
					childremNext
				)
			end
		end
	end

	for _ = 1, branchCount do
		-- primary arm direction: random sphere direction with vertical bias
		local rx = mathRandom() * 2.0 - 1.0
		local ry = mathRandom() * 2.0 - 1.0
		local rz = mathRandom() * 2.0 - 1.0
		local rl = mathSqrt(rx * rx + ry * ry + rz * rz)
		if rl < 0.001 then
			rx, ry, rz, rl = 0, 1, 0, 1
		end
		rx, ry, rz = rx / rl, ry / rl, rz / rl
		-- blend vertical component toward the bias
		ry = ry * (1.0 - mathAbs(vbias)) + vbias
		-- Never point below horizontal: horizontal is the lowest allowed direction.
		if ry < 0.0 then
			ry = 0.0
		end
		local bl = mathSqrt(rx * rx + ry * ry + rz * rz)
		rx, ry, rz = rx / bl, ry / bl, rz / bl
		local armLen = reach * (0.70 + mathRandom() * 0.30)
		-- positions are origin-relative; the burst origin is added at emit time.
		-- Depth 0 nodes start with the full childCount; it decays each level deeper.
		addBranch(0, 0, 0, rx, ry, rz, armLen, 0.0, growFrac, 0, 1.0, childCount)
	end
	return branches, n
end

-- Flash a deferred GL4 point light at the burst origin via the lights widget.
-- The lights live widget-side (WG['lightsgl4']), unreachable from a gadget, so we
-- hand off through Script.LuaUI to a receiver the lights widget registers. A >0
-- lifetime makes the light auto-expire, so no manual cleanup is needed here.
local ScriptLuaUI = Script.LuaUI
local function emitBurstLight(cfg, x, y, z, burstSizeScale, burstIntensity, burstLifeFrames, complexity01)
	local brightness = cfg.lightBrightness
	if not brightness or brightness <= 0 then
		return
	end
	if not ScriptLuaUI("EnvLightningPointLight") then
		return
	end

	-- Bigger/richer/longer/brighter bursts get a larger, longer-lived light.
	-- complexity01 (0..1) already aggregates size, branching, lifetime and intensity.
	-- The *Complexity fields add up to that fraction extra at full complexity.
	local radiusBoost = 1.0 + (cfg.lightRadiusComplexity or 0.0) * complexity01
	local lifeBoost = 1.0 + (cfg.lightLifeComplexity or 0.0) * complexity01

	local radius = (cfg.lightRadius or 200) * burstSizeScale * radiusBoost
	local a = brightness * burstIntensity

	-- Light color: explicit lightColor {r,g,b}, else follow the bolt core color.
	local lc = cfg.lightColor
	local lr, lg, lb
	if lc then
		lr, lg, lb = lc[1], lc[2], lc[3]
	else
		lr, lg, lb = cfg.coreR, cfg.coreG, cfg.coreB
	end

	-- Lifetime: explicit lightLifeFrames, else follow the burst's own lifetime;
	-- then extend by the complexity boost so large bolts linger a bit longer.
	local lifetime = mathFloor((cfg.lightLifeFrames or burstLifeFrames) * lifeBoost + 0.5)
	if lifetime < 1 then
		lifetime = 1
	end
	-- Sustain: fraction of lifetime held at full brightness before fading out.
	local sustain = mathMax(1, mathFloor(lifetime * (cfg.lightSustainFrac or 0.6)))

	ScriptLuaUI.EnvLightningPointLight(
		x,
		y,
		z,
		radius,
		lr,
		lg,
		lb,
		a,
		lifetime,
		sustain,
		cfg.lightModelFactor or 1.0,
		cfg.lightSpecular or 1.0,
		cfg.lightScattering or 1.0,
		cfg.lightLensflare or 0.0,
		spGetGameFrame()
	)
end

local function spawnBurst(configName, x, y, z, sizeScale, intensityScale, widthScale, birthFrame)
	local cfg = lightningConfigs[configName]
	if not cfg then
		return
	end
	sizeScale = (sizeScale and sizeScale > 0) and sizeScale or 1.0
	intensityScale = intensityScale or 1.0
	widthScale = widthScale or 1.0

	-- One master random controls most of the burst profile so visuals feel coherent:
	-- small/light variants are usually simpler and shorter-lived; large ones richer/longer.
	local sizeVarMin = mathMin(cfg.sizeVarMin, cfg.sizeVarMax)
	local sizeVarMax = mathMax(cfg.sizeVarMin, cfg.sizeVarMax)
	local sizeVarRange = mathMax(0.0001, sizeVarMax - sizeVarMin)
	local sizeVar = sizeVarMin + mathRandom() * sizeVarRange
	local complexity01 = clamp((sizeVar - sizeVarMin) / sizeVarRange, 0, 1)

	local burstSizeScale = sizeScale * sizeVar
	-- External requested size must strongly affect complexity so tiny scatter sparks
	-- become simpler (fewer branches/children/segments), not just visually smaller.
	local scaleComplexity01 = clamp((burstSizeScale - 0.25) / 0.9, 0, 1)
	complexity01 = clamp(complexity01 * 0.45 + scaleComplexity01 * 0.55, 0, 1)

	local complexityScale = lerp(0.30, 1.45, complexity01)
	local branchCount = mathMax(1, mathFloor(cfg.branchCount * complexityScale + 0.5))
	-- Keep childCount fractional here: buildBranches resolves it per depth level via
	-- probabilistic rounding (and applies childDecay), so e.g. 1.1 averages ~1.1
	-- forks near the origin and tapers to fewer/none deeper in the tree.
	local childCount = mathMax(0, cfg.childCount * lerp(0.18, 1.4, complexity01))
	local maxDepth = cfg.maxDepth
	if burstSizeScale < 0.65 and maxDepth > 0 then
		maxDepth = maxDepth - 1
	end
	if burstSizeScale < 0.45 and maxDepth > 0 then
		maxDepth = maxDepth - 1
	end
	if complexity01 < 0.25 and maxDepth > 0 then
		maxDepth = maxDepth - 1
	elseif complexity01 > 0.8 and cfg.maxDepth > 0 then
		maxDepth = maxDepth + 1
	end
	maxDepth = clamp(maxDepth, 0, cfg.maxDepth + 1)
	local minSegments = (burstSizeScale < 0.5) and 1 or 2
	local segments =
		mathMax(minSegments, mathFloor(cfg.segments * lerp(SEGMENTS_SCALE_MIN, SEGMENTS_SCALE_MAX, complexity01) + 0.5))
	local growFrac = clamp(cfg.growFrac * lerp(0.85, 1.15, complexity01), 0.18, 0.95)

	local intensityJitter = 1.0 + ((mathRandom() * 2.0 - 1.0) * cfg.intensityVar)
	local burstIntensity = intensityScale * lerp(0.78, 1.25, complexity01) * intensityJitter
	if burstIntensity < 0.05 then
		burstIntensity = 0.05
	end
	if cfg.maxIntensityScale and burstIntensity > cfg.maxIntensityScale then
		burstIntensity = cfg.maxIntensityScale
	end

	local lifeJitter = 1.0 + ((mathRandom() * 2.0 - 1.0) * cfg.lifeVar)
	local burstLifeFrames = mathMax(6, mathFloor(cfg.lifeFrames * lerp(0.55, 1.40, complexity01) * lifeJitter + 0.5))

	-- Number of discrete restrikes over the lifetime. Three gates, cheapest first:
	--   1) complexity: only longer/richer bursts want multiple shapes
	--   2) chance: even eligible bursts only restrike with restrikeChance probability
	--   3) distance: far-away bursts are capped down to a single strike (perf)
	local nStrikes = mathMax(1, mathFloor(lerp(1, cfg.maxStrikes, complexity01) + 0.5))
	if nStrikes > 1 then
		-- chance gate: roll once; on failure this burst stays a single strike
		if cfg.restrikeChance < 1.0 and mathRandom() >= cfg.restrikeChance then
			nStrikes = 1
		else
			-- distance gate: cap allowed strikes by how far the burst is from camera
			local cx, cy, cz = spGetCameraPosition()
			local dx, dy, dz = x - cx, y - cy, z - cz
			local dist = mathSqrt(dx * dx + dy * dy + dz * dz)
			if dist > cfg.strikeFullDist then
				local fade =
					clamp((dist - cfg.strikeFullDist) / mathMax(1, cfg.strikeCullDist - cfg.strikeFullDist), 0.0, 1.0)
				local distMax = mathMax(1, mathFloor(lerp(cfg.maxStrikes, 1, fade) + 0.5))
				if nStrikes > distMax then
					nStrikes = distMax
				end
			end
		end
	end

	-- Build the branch geometry ONCE: all strikes share the same arm directions
	-- and branching tree. A restrike is the SAME bolt re-jittering along the same
	-- line, not a brand-new bolt in a random direction. Each strike only gets its
	-- own seed offset so the zigzag detail (computed in the shader from the seed)
	-- differs between strikes while the underlying line stays put.
	local branches, nBranches = buildBranches(cfg, burstSizeScale, branchCount, childCount, maxDepth, growFrac)

	-- Per-strike normalized life windows, evenly divided across [0,1] and widened
	-- by strikeOverlap so a new strike appears slightly before the previous fades.
	local overlap = cfg.strikeOverlap
	local span = 1.0 / nStrikes
	local strikes = {}
	for i = 1, nStrikes do
		local t0 = (i - 1) * span
		local t1 = t0 + span * (1.0 + overlap)
		if t1 > 1.0 then
			t1 = 1.0
		end
		-- seedJitter shifts the shader's per-arm jitter pattern for this strike
		strikes[i] = { t0 = t0, t1 = t1, seedJitter = (i - 1) * 137.13 }
	end

	-- Padding for view culling: longest reachable extent + glow halo.
	local maxExtent = cfg.reach * burstSizeScale * 1.4
	local aabbPad = maxExtent + cfg.baseWidth * burstSizeScale * GLOW_WIDTH_MULT + cfg.jitterAmp

	local burst = {
		cfg = cfg,
		x = x,
		y = y,
		z = z,
		birthFrame = birthFrame or spGetGameFrame(),
		lifeFrames = burstLifeFrames,
		intensity = cfg.intensity * burstIntensity,
		-- Keep intensity-driven size/glow bounded so one very bright burst does not
		-- over-bloom nearby lightning effects.
		widthMul = clamp(burstIntensity, 0.70, 1.25),
		glowMult = cfg.glowBrightness * clamp(burstIntensity, 0.70, 1.20),
		widthScale = widthScale,
		segments = segments,
		baseWidth = cfg.baseWidth * burstSizeScale,
		jitterAmp = cfg.jitterAmp * burstSizeScale,
		aabbPad = aabbPad,
		branches = branches,
		nBranches = nBranches,
		strikes = strikes,
		nStrikes = nStrikes,
	}

	if nActive >= MAX_ACTIVE then
		-- drop the oldest
		table.remove(active, 1)
		nActive = nActive - 1
	end
	nActive = nActive + 1
	active[nActive] = burst
	idleSkipCounter = 0

	-- The light starts now and not at birthFrame, its widget never removes a light that is already over.
	emitBurstLight(cfg, x, y, z, burstSizeScale, burstIntensity, burstLifeFrames, complexity01)
end

--------------------------------------------------------------------------------
-- Scheduled / scattered spawns
-- Bursts can be delayed and scattered across an area over time (e.g. the
-- commander-spawn crackle), or wait because a frame has more requests than the
-- build budget. Pending entries are kept in a queue and emitted by updateBolts()
-- once their target frame is reached.
--------------------------------------------------------------------------------
local pending = {}
local nPending = 0
local nWaiting = 0 -- pending entries that are due but not built yet
local nextPendingFrame = math.huge

local function schedule(configName, x, y, z, sizeScale, intensityScale, widthScale, atFrame, birthFrame)
	nPending = nPending + 1
	pending[nPending] = {
		configName = configName,
		x = x,
		y = y,
		z = z,
		sizeScale = sizeScale,
		intensityScale = intensityScale,
		widthScale = widthScale,
		frame = atFrame,
		birthFrame = birthFrame,
	}
	if atFrame < nextPendingFrame then
		nextPendingFrame = atFrame
	end
	idleSkipCounter = 0
end

-- Public entry point used by the sync action: dispatches a config's central
-- burst plus any scattered area sparks it defines.
local function requestLightning(configName, x, y, z, sizeScale, intensityScale)
	local cfg = lightningConfigs[configName]
	if not cfg then
		return
	end
	local startDelay = cfg.startDelay or 0
	-- Delayed effects come due over many frames, so they have a cap of their own.
	local isFull
	if startDelay > 0 then
		isFull = nPending >= MAX_PENDING
	else
		isFull = nActive + nWaiting >= (cfg.floodCap or MAX_ACTIVE)
	end
	if isFull then
		return
	end
	sizeScale = (sizeScale and sizeScale > 0) and sizeScale or 1.0
	intensityScale = intensityScale or 1.0

	local frame = spGetGameFrame()

	-- Central burst (at the unit), optionally raised and delayed.
	local cx = x
	local cy = y + (cfg.centerHeight or 0)
	local cz = z
	local cSize = sizeScale * (cfg.centerSizeScale or 1.0)
	local cInt = intensityScale * (cfg.centerIntensityScale or 1.0)
	local cWidth = cfg.centerWidthScale or 1.0
	-- A burst is invisible at age 0, so a direct one starts at its request to show at a draw some frames later.
	local birthFrame = nil
	if startDelay <= 0 then
		birthFrame = frame
		nWaiting = nWaiting + 1
	end
	schedule(configName, cx, cy, cz, cSize, cInt, cWidth, frame + startDelay, birthFrame)

	-- Scattered area sparks crackling around the origin over time.
	local scatterCount = cfg.scatterCount or 0
	if scatterCount > 0 then
		local scatterFrames = cfg.scatterFrames or 60
		local scatterRadius = cfg.scatterRadius or 120
		local hMin = cfg.scatterHeightMin or 20
		local hMax = cfg.scatterHeightMax or 60
		local sMin = cfg.scatterSizeMin or 0.3
		local sMax = cfg.scatterSizeMax or 0.7
		local sInt = cfg.scatterIntensityScale or 1.0
		local sWidth = cfg.scatterWidthScale or 1.0
		for _ = 1, scatterCount do
			local ang = mathRandom() * 2.0 * mathPi
			local rad = mathSqrt(mathRandom()) * scatterRadius -- uniform over disc
			local sx = x + mathCos(ang) * rad
			local sz = z + mathSin(ang) * rad
			local sy = y + hMin + mathRandom() * (hMax - hMin)
			local ss = sizeScale * (sMin + mathRandom() * (sMax - sMin))
			local at = frame + startDelay + mathFloor(mathRandom() * scatterFrames)
			schedule(configName, sx, sy, sz, ss, intensityScale * sInt, sWidth, at)
		end
	end
end

local function processPending(frame)
	if nPending == 0 then
		nextPendingFrame = math.huge
		return
	end
	local w = 0
	local nextFrame = math.huge
	local nBuilt = 0
	nWaiting = 0
	for r = 1, nPending do
		local p = pending[r]
		local isDue = p.frame <= frame
		if isDue and nBuilt < MAX_BUILDS_PER_FRAME then
			nBuilt = nBuilt + 1
			spawnBurst(p.configName, p.x, p.y, p.z, p.sizeScale, p.intensityScale, p.widthScale, p.birthFrame)
		else
			w = w + 1
			pending[w] = p
			if isDue then
				p.birthFrame = nil -- starts when it is built, so the wait does not shorten it
				nWaiting = nWaiting + 1
			end
			if p.frame < nextFrame then
				nextFrame = p.frame
			end
		end
	end
	for i = w + 1, nPending do
		pending[i] = nil
	end
	nPending = w
	nextPendingFrame = nextFrame
end

--------------------------------------------------------------------------------
-- Per-frame VBO build
--------------------------------------------------------------------------------
local function pushArm(beamData, offset, burst, br, life, alphaMul, seedJitter)
	local cfg = burst.cfg

	-- current grown length of this arm
	local local01 = (life - br.startFrac) / br.growFrac
	if local01 <= 0 then
		return offset, 0
	end
	if local01 > 1 then
		local01 = 1
	end
	-- ease-out growth for a snappier "reaching" feel
	local grown = br.len * (1.0 - (1.0 - local01) * (1.0 - local01))
	if grown < 1 then
		return offset, 0
	end

	-- per-arm pop-in alpha
	local appear = (life - br.startFrac) / BRANCH_APPEAR
	if appear > 1 then
		appear = 1
	elseif appear < 0 then
		appear = 0
	end

	local ox, oy, oz = burst.x, burst.y, burst.z
	local baseSx = ox + br.sx
	local baseSy = oy + br.sy
	local baseSz = oz + br.sz
	local sx = baseSx
	local sy = baseSy
	local sz = baseSz
	-- Move the tail forward as the branch grows so lightning visually flows away
	-- from the spawn point instead of remaining fully anchored at origin.
	local flowFrac = cfg.flowFrac
	if flowFrac > 0 then
		local tailAdvance = grown * flowFrac * (local01 * local01)
		sx = sx + br.dx * tailAdvance
		sy = sy + br.dy * tailAdvance
		sz = sz + br.dz * tailAdvance
	end
	local ex = baseSx + br.dx * grown
	local ey = baseSy + br.dy * grown
	local ez = baseSz + br.dz * grown

	beamData[offset + 1] = sx
	beamData[offset + 2] = sy
	beamData[offset + 3] = sz
	beamData[offset + 4] = burst.baseWidth
	beamData[offset + 5] = ex
	beamData[offset + 6] = ey
	beamData[offset + 7] = ez
	beamData[offset + 8] = cfg.tipTaper
	beamData[offset + 9] = cfg.coreR
	beamData[offset + 10] = cfg.coreG
	beamData[offset + 11] = cfg.coreB
	beamData[offset + 12] = alphaMul * appear
	beamData[offset + 13] = cfg.r
	beamData[offset + 14] = cfg.g
	beamData[offset + 15] = cfg.b
	beamData[offset + 16] = cfg.rootTaper
	-- Same arm, different jitter per restrike: offset the shader seed only.
	beamData[offset + 17] = br.seed + (seedJitter or 0.0)
	beamData[offset + 18] = 0.0 -- unused
	beamData[offset + 19] = burst.segments
	beamData[offset + 20] = burst.jitterAmp
	beamData[offset + 21] = burst.widthMul -- brightness/size intensity
	beamData[offset + 22] = br.widthScale * burst.widthScale
	beamData[offset + 23] = burst.glowMult
	beamData[offset + 24] = cfg.feather
	return offset + INSTANCE_STRIDE, 1
end

local function updateBolts()
	local frame = spGetGameFrame()
	if frame >= nextPendingFrame then
		processPending(frame)
	end

	if idleSkipCounter > 0 and nActive == 0 and nPending == 0 then
		idleSkipCounter = idleSkipCounter - 1
		boltVBO.usedElements = 0
		return
	end

	boltVBO.usedElements = 0
	local beamData = boltVBO.instanceData
	local beamCount = 0
	local offset = 0

	-- iterate bursts, compacting out dead ones in-place
	local w = 0
	for r = 1, nActive do
		local burst = active[r]
		local age = frame - burst.birthFrame
		local life = age / burst.lifeFrames
		if life < 1.0 then
			w = w + 1
			active[w] = burst

			-- overall fade envelope (across the whole burst lifetime)
			local envIn = life < FADE_IN_FRAC and (life / FADE_IN_FRAC) or 1.0
			local envOut = (1.0 - life) < FADE_OUT_FRAC and ((1.0 - life) / FADE_OUT_FRAC) or 1.0
			local burstAlpha = envIn * envOut * burst.intensity

			if burstAlpha > 0.001 then
				local pad = burst.aabbPad
				if
					spIsAABBInView(
						burst.x - pad,
						burst.y - pad,
						burst.z - pad,
						burst.x + pad,
						burst.y + pad,
						burst.z + pad
					)
				then
					-- Capacity: at most two strikes overlap at a time, but reserve for
					-- all of them at once to stay safe regardless of overlap setting.
					local need = beamCount + burst.nStrikes * burst.nBranches
					if need > boltVBO.maxElements then
						resizeBoltVBO(need + 128)
						beamData = boltVBO.instanceData
					end

					-- All strikes share the same branch geometry; each only re-jitters
					-- along the same line (via its seed offset) within its own life
					-- window, so the bolt subtly re-forms a few times instead of
					-- jumping to a brand-new random shape.
					local branches = burst.branches
					local nBranches = burst.nBranches
					for si = 1, burst.nStrikes do
						local strike = burst.strikes[si]
						if life >= strike.t0 and life < strike.t1 then
							local span = strike.t1 - strike.t0
							local strikeLife = (life - strike.t0) / span
							-- per-strike fade-in/out so each restrike pops in and dims
							local sIn = strikeLife < STRIKE_FADE_IN and (strikeLife / STRIKE_FADE_IN) or 1.0
							local sOut = (1.0 - strikeLife) < STRIKE_FADE_OUT and ((1.0 - strikeLife) / STRIKE_FADE_OUT)
								or 1.0
							local strikeAlpha = burstAlpha * sIn * sOut
							if strikeAlpha > 0.001 then
								local seedJitter = strike.seedJitter
								for b = 1, nBranches do
									local pushed
									offset, pushed = pushArm(
										beamData,
										offset,
										burst,
										branches[b],
										strikeLife,
										strikeAlpha,
										seedJitter
									)
									beamCount = beamCount + pushed
								end
							end
						end
					end
				end
			end
		else
			active[r] = nil
		end
	end
	-- clear any leftover slots after compaction
	for i = w + 1, nActive do
		active[i] = nil
	end
	nActive = w

	boltVBO.usedElements = beamCount
	if beamCount > 0 then
		idleSkipCounter = 0
		uploadAllElements(boltVBO)
	elseif nActive == 0 and nPending == 0 then
		idleSkipCounter = IDLE_SKIP_FRAMES
	end
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------
local function drawAll()
	if boltVBO.usedElements == 0 then
		return
	end

	glDepthTest(true)
	glDepthMask(false)
	glCulling(false)
	glBlending(GL_ONE, GL_ONE)

	-- One glow quad per arm: the first quad of the strip
	glowShader:Activate()
	boltVBO.VAO:DrawElements(GL_TRIANGLES, 6, 0, boltVBO.usedElements)
	glowShader:Deactivate()

	boltShader:Activate()
	boltVBO:Draw()
	boltShader:Deactivate()

	glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	glDepthMask(true)
	glDepthTest(false)
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------
local function handleSpawn(_, configName, x, y, z, sizeScale, intensityScale, ownerAllyTeamID)
	-- Synced callsites are global; per-client LOS filtering must happen unsynced.
	local cfg = lightningConfigs[configName]
	local ownedByMe = (ownerAllyTeamID and ownerAllyTeamID >= 0 and ownerAllyTeamID == cachedAllyTeamID)
	if
		not (cfg and cfg.alwaysVisible)
		and not cachedSpecFullView
		and not ownedByMe
		and not spIsPosInLos(x, y, z, cachedAllyTeamID)
	then
		return
	end
	requestLightning(configName, x, y, z, sizeScale, intensityScale)

	local scorch = cfg and cfg.scorch
	if scorch and Script.LuaUI("AddDecalGL4") then
		Script.LuaUI.AddDecalGL4(
			scorch.texture,
			x,
			z,
			mathRandom() * 2 * mathPi,
			scorch.size,
			scorch.size,
			0, -- heatstart
			1, -- heatdecay
			scorch.alpha,
			scorch.alpha / scorch.lifeFrames,
			1, -- maxalpha
			0.5, -- bwfactor
			0, -- glowsustain
			0, -- glowadd
			scorch.fadeInFrames * scorch.alpha -- the shader ramps alphastart over this, so this reaches 1 at fadeInFrames
		)
	end
end

function gadget:Initialize()
	if not initGL4() then
		return
	end
	updateViewCache()
	gadgetHandler:AddSyncAction("envLightningSpawn", handleSpawn)
	---Spawns a configured lightning effect for this client only, with no line-of-sight check.
	---@param configName string
	---@param x number
	---@param y number
	---@param z number
	---@param sizeScale number? Defaults to `1.0`.
	---@param intensityScale number? Defaults to `1.0`.
	GG.SpawnEnvironmentalLightning = function(configName, x, y, z, sizeScale, intensityScale)
		if lightningConfigs[configName] then
			requestLightning(configName, x, y, z, sizeScale or 1.0, intensityScale or 1.0)
		end
	end
end

function gadget:PlayerChanged()
	updateViewCache()
end

function gadget:Shutdown()
	gadgetHandler:RemoveSyncAction("envLightningSpawn")
	GG.SpawnEnvironmentalLightning = nil
	cleanupGL4()
end

function gadget:DrawWorld()
	if not boltVBO then
		return
	end
	local simFrame = spGetGameFrame()
	if simFrame ~= lastBuildFrame then
		lastBuildFrame = simFrame
		updateBolts()
	end
	drawAll()
end

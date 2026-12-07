local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Terraform Filters",
		desc = "Whole-map heightmap filters (hydraulic erosion, terraces) computed on the GPU, previewed live and applied as one undo step; erosion also bakes tint masks for the tileset shader",
		author = "IceXuick",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 1000001,
		enabled = false,
	}
end

-- WG.TerraformFilters drives this from the Terraform Brush panel (tf_filters.lua).
-- The filters run on float textures laid out like $heightmap. Erosion gives a height result
-- (one undo step) and masks for the tileset shader's EROSION TINT: r flow, g wear, b sediment.

local SQ = Game.squareSize
local TEX_W, TEX_H = Game.mapSizeX / SQ + 1, Game.mapSizeZ / SQ + 1
local GL_R32F = 0x822E
local GL_RGBA16F = 0x881A
local MAX_MASK_SIZE = 8192
local ITERATIONS_PER_FRAME = 16
local COMPOSE_EVERY_FRAMES = 8 -- live preview refresh while a simulation runs
local READ_COLUMNS_PER_FRAME = 96
local SOURCE_SETTLE_SECONDS = 0.3 -- wait for a brush stroke to pause before re-reading the map
local FLOW_GAIN = 2.0 -- average flow per step that reads as about 0.86 in the mask
local MAX_BLUR_TAPS = 24 -- per side, in heightmap texels
local MASK_DIR = "LuaUI/Config/TerrainErosion/"
local NEEDS_TILESET = "Preview needs the tileset shader (Scene > Tileset > Shader)."

local floor, min, max = math.floor, math.min, math.max
local spGetTimer, spDiffTimers = Spring.GetTimer, Spring.DiffTimers

-- { key, default, min, max, step, group, label }; group nil = shared by every filter, "mask" =
-- the erosion tint masks (re-run the masks, not the simulation)
local SPECS = {
	{ "strength", 1.0, 0, 1, 0.01, nil, "Strength" },
	{ "heightMin", -1000, -1000, 5000, 1, nil, "Min height" },
	{ "heightMax", 5000, -1000, 5000, 1, nil, "Max height" },
	{ "heightFade", 50, 0, 1000, 1, nil, "Height fade" },
	{ "seed", 1, 0, 100, 1, nil, "Seed" },
	{ "iterations", 200, 10, 2000, 10, "erosion", "Iterations" },
	{ "rain", 0.05, 0.005, 0.5, 0.005, "erosion", "Rain" },
	{ "capacity", 2.0, 0.1, 8, 0.1, "erosion", "Capacity" },
	{ "erosion", 0.2, 0, 1, 0.01, "erosion", "Erosion" },
	{ "deposition", 0.2, 0, 1, 0.01, "erosion", "Deposition" },
	{ "evaporation", 0.02, 0.001, 0.2, 0.001, "erosion", "Evaporation" },
	{ "talusAngle", 45, 15, 80, 1, "erosion", "Talus angle" },
	{ "talusRelax", 0.2, 0, 1, 0.01, "erosion", "Talus relax" },
	{ "layerAmount", 0, 0, 1, 0.01, "erosion", "Rock layers" },
	{ "layerThickness", 40, 4, 300, 1, "erosion", "Layer thickness" },
	{ "layerWarp", 20, 0, 200, 1, "erosion", "Layer warp" },
	{ "maskResolution", 4, 1, 8, 1, "mask", "Mask resolution" },
	{ "maskBlur", 0, 0, 64, 1, "mask", "Mask blur" },
	{ "stepHeight", 48, 4, 400, 1, "terraces", "Step height" },
	{ "sharpness", 4, 1, 20, 0.1, "terraces", "Sharpness" },
	{ "variation", 0.3, 0, 1, 0.01, "terraces", "Variation" },
	{ "warp", 30, 0, 200, 1, "terraces", "Warp" },
	{ "warpScale", 600, 50, 4000, 10, "terraces", "Warp scale" },
}
local SPEC_BY_KEY = {}
for _, s in ipairs(SPECS) do
	SPEC_BY_KEY[s[1]] = s
end
-- changing one of these re-runs the simulation; the rest only re-blend the result
local SIM_KEYS = {
	seed = true,
	iterations = true,
	rain = true,
	capacity = true,
	erosion = true,
	deposition = true,
	evaporation = true,
	talusAngle = true,
	talusRelax = true,
	layerAmount = true,
	layerThickness = true,
	layerWarp = true,
}
-- the masks also follow the height range
local MASK_KEYS = { maskResolution = true, maskBlur = true, heightMin = true, heightMax = true, heightFade = true }
local FILTERS = {
	erosion = { label = "Erosion", simulated = true },
	terraces = { label = "Terraces", simulated = false },
}

---@type table<string, number>
local params = {}
local function resetParams(group)
	for _, s in ipairs(SPECS) do
		if not group or group == "all" or s[6] == group or (group == "erosion" and s[6] == "mask") then
			params[s[1]] = s[2]
		end
	end
end
resetParams()

-- runtime state, one table (one upvalue)
---@type table<string, any>
local S = {
	filter = "erosion",
	open = false,
	preview = true,
	previewMode = "tint", -- erosion only: "tint" colours the masks, "shape" swaps the height
	glReady = false,
	glFailed = false,
	srcDirty = true,
	srcChangedAt = nil,
	simDirty = true,
	composeDirty = true,
	maskDirty = true,
	iteration = 0,
	framesSinceCompose = 0,
	previewShown = false,
	previewBlocked = false, -- a preview is wanted but the tileset shader is off
	applyWanted = false,
	bakeWanted = false,
	readColumn = nil, -- next column to read back during an apply
	columns = nil,
	applying = false, -- waiting for the synced apply to land
	applyDoneMark = nil,
	maskW = 0, -- size of tex.mask
	maskH = 0,
	maskCell = SQ,
	maskPushed = nil, -- what this widget handed the tileset shader: tex.mask or the PNG name
	maskLoadTried = false,
	status = "",
}

-- heightmap grid: src, st[1..2], fl[1..2], outH, outN, maskLo[1..2]; fine: mask
---@type table<string, any>
local tex = {}
---@type table<string, any>
local shaders = {} -- name -> { id = shader, loc = { uniform -> location } }

local function maskPath()
	return MASK_DIR .. tostring(Game.mapName or "unknown"):gsub("[^%w%-_]", "_") .. ".png"
end

local VERT = [[
#version 130
void main() {
	gl_Position = vec4(gl_Vertex.xy, 0.0, 1.0);
}
]]

local COMMON = [[
#version 130
uniform ivec2 size;
uniform float seed;
const float CELL = 8.0;
bool outside(ivec2 q) {
	return q.x < 0 || q.y < 0 || q.x >= size.x || q.y >= size.y;
}
float hash1(float n) {
	return fract(sin(n * 127.1 + seed * 311.7) * 43758.5453);
}
float hash2(vec2 q) {
	return fract(sin(dot(q, vec2(127.1, 311.7)) + seed * 17.13) * 43758.5453);
}
float vnoise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), u.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
}
float fbm(vec2 q) {
	float sum = 0.0;
	float amp = 0.5;
	for (int k = 0; k < 4; k++) {
		sum += amp * vnoise(q);
		q = q * 2.03 + vec2(17.0, 31.0);
		amp *= 0.5;
	}
	return sum / 0.9375;
}
float heightMask(float h0, float heightMin, float heightMax, float heightFade) {
	float fade = max(heightFade, 0.001);
	return smoothstep(heightMin - fade, heightMin, h0) * (1.0 - smoothstep(heightMax, heightMax + fade, h0));
}
]]

-- state texture: r = terrain, g = water depth, b = suspended sediment (all elmos), a = summed flow
local FRAG = {
	init = [[
uniform sampler2D src;
void main() {
	float h = texelFetch(src, ivec2(gl_FragCoord.xy), 0).r;
	gl_FragColor = vec4(h, 0.0, 0.0, 0.0);
}
]],
	-- pipe model: outflow to the L, R, T, B neighbours, in elmos of water per step
	flux = [[
uniform sampler2D st;
uniform sampler2D fl;
uniform float pipeK;
uniform float damp;
float surfaceAt(ivec2 q, float selfTerrain) {
	// off the map the water drains onto ground level with our own
	if (outside(q)) return selfTerrain;
	vec4 t = texelFetch(st, q, 0);
	return t.r + t.g;
}
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	vec4 s = texelFetch(st, p, 0);
	float h = s.r + s.g;
	vec4 dh = vec4(
		h - surfaceAt(p + ivec2(-1, 0), s.r),
		h - surfaceAt(p + ivec2(1, 0), s.r),
		h - surfaceAt(p + ivec2(0, -1), s.r),
		h - surfaceAt(p + ivec2(0, 1), s.r));
	vec4 f = max(texelFetch(fl, p, 0) * damp + pipeK * dh, vec4(0.0));
	float total = f.x + f.y + f.z + f.w;
	if (total > s.g) f *= s.g / max(total, 1e-6);
	gl_FragColor = f;
}
]],
	erode = [[
uniform sampler2D st;
uniform sampler2D fl;
uniform float rain;
uniform float capacity;
uniform float erodeK;
uniform float depositK;
uniform float evap;
uniform float layerAmount;
uniform float layerThickness;
uniform float layerWarp;
vec4 fluxAt(ivec2 q) {
	if (outside(q)) return vec4(0.0);
	return texelFetch(fl, q, 0);
}
float terrainAt(ivec2 q) {
	return texelFetch(st, clamp(q, ivec2(0), size - 1), 0).r;
}
// rock layers at fixed elevations: a hard layer resists, so the walls step
float hardness(float b, vec2 wxz) {
	float t = (b + (fbm(wxz / 700.0) - 0.5) * 2.0 * layerWarp) / layerThickness;
	return hash1(floor(t));
}
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	vec4 s = texelFetch(st, p, 0);
	vec4 f = texelFetch(fl, p, 0);
	float inL = fluxAt(p + ivec2(-1, 0)).y;
	float inR = fluxAt(p + ivec2(1, 0)).x;
	float inT = fluxAt(p + ivec2(0, -1)).w;
	float inB = fluxAt(p + ivec2(0, 1)).z;
	float d0 = s.g;
	float d1 = max(d0 + inL + inR + inT + inB - (f.x + f.y + f.z + f.w), 0.0);
	float depthAvg = max(0.5 * (d0 + d1), 0.01);
	vec2 v = vec2(inL - f.x + f.y - inR, inT - f.z + f.w - inB) * 0.5 / depthAvg;
	float speed = min(length(v), 2.0);
	vec2 g = vec2(terrainAt(p + ivec2(1, 0)) - terrainAt(p - ivec2(1, 0)),
		terrainAt(p + ivec2(0, 1)) - terrainAt(p - ivec2(0, 1))) / (2.0 * CELL);
	float tanA = length(g);
	// a floor on the slope term keeps flat riverbeds carrying
	float sinA = max(tanA / sqrt(1.0 + tanA * tanA), 0.05);
	float cap = capacity * sinA * speed * min(d1, 8.0);
	float b = s.r;
	float sed = s.b;
	if (cap > sed) {
		float soft = 1.0 - layerAmount * hardness(b, vec2(p) * CELL);
		float amount = min(erodeK * soft * (cap - sed), 1.0);
		b -= amount;
		sed += amount;
	} else {
		float amount = depositK * (sed - cap);
		b += amount;
		sed -= amount;
	}
	float flow = s.a + speed * min(d1, 4.0);
	d1 = (d1 + rain) * (1.0 - evap);
	gl_FragColor = vec4(b, d1, sed, flow);
}
]],
	-- semi-Lagrangian sediment transport: fetch the sediment from upstream
	advect = [[
uniform sampler2D st;
uniform sampler2D fl;
vec4 fluxAt(ivec2 q) {
	if (outside(q)) return vec4(0.0);
	return texelFetch(fl, q, 0);
}
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	vec4 s = texelFetch(st, p, 0);
	vec4 f = texelFetch(fl, p, 0);
	float inL = fluxAt(p + ivec2(-1, 0)).y;
	float inR = fluxAt(p + ivec2(1, 0)).x;
	float inT = fluxAt(p + ivec2(0, -1)).w;
	float inB = fluxAt(p + ivec2(0, 1)).z;
	vec2 v = vec2(inL - f.x + f.y - inR, inT - f.z + f.w - inB) * 0.5 / max(s.g, 0.01);
	float len = length(v);
	if (len > 1.0) v /= len;
	vec2 uv = (vec2(p) + 0.5 - v) / vec2(size);
	gl_FragColor = vec4(s.r, s.g, texture(st, uv).b, s.a);
}
]],
	-- thermal relaxation: anything steeper than the talus angle slides down, pairwise and mass-conserving
	thermal = [[
uniform sampler2D st;
uniform float talus;
uniform float relax;
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	vec4 s = texelFetch(st, p, 0);
	float delta = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			ivec2 q = p + ivec2(i, j);
			if ((i == 0 && j == 0) || outside(q)) continue;
			float limit = talus * ((i != 0 && j != 0) ? 1.41421356 : 1.0);
			float diff = texelFetch(st, q, 0).r - s.r;
			delta += max(diff - limit, 0.0) - max(-diff - limit, 0.0);
		}
	}
	// 1/16: eight neighbours, each pair moves half its excess
	gl_FragColor = vec4(s.r + relax * 0.0625 * delta, s.g, s.b, s.a);
}
]],
	compose = [[
uniform sampler2D src;
uniform sampler2D st;
uniform int mode;
uniform float strength;
uniform float heightMin;
uniform float heightMax;
uniform float heightFade;
uniform float stepHeight;
uniform float sharpness;
uniform float variation;
uniform float warp;
uniform float warpScale;
float terrace(float h, vec2 wxz) {
	// the warp only moves where the risers fall; treads stay flat at their level
	float hw = h + (fbm(wxz / warpScale) - 0.5) * 2.0 * warp;
	float t = hw / stepHeight;
	float i = floor(t);
	float riserAt = clamp(0.5 + (hash1(i) - 0.5) * variation, 0.1, 0.9);
	float w = 0.5 / sharpness;
	return (i + smoothstep(riserAt - w, riserAt + w, t - i)) * stepHeight;
}
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	float h0 = texelFetch(src, p, 0).r;
	float hf;
	if (mode == 0) {
		vec4 s = texelFetch(st, p, 0);
		hf = s.r + s.b; // the sediment still in suspension settles where it is
	} else {
		hf = terrace(h0, vec2(p) * CELL);
	}
	float mask = heightMask(h0, heightMin, heightMax, heightFade);
	gl_FragColor = vec4(mix(h0, hf, clamp(strength, 0.0, 1.0) * mask));
}
]],
	-- erosion masks on the heightmap grid, each squashed into 0..1
	masks = [[
uniform sampler2D src;
uniform sampler2D st;
uniform float iterations;
uniform float flowGain;
uniform float heightMin;
uniform float heightMax;
uniform float heightFade;
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	float h0 = texelFetch(src, p, 0).r;
	vec4 s = texelFetch(st, p, 0);
	float dh = s.r + s.b - h0;
	float flow = 1.0 - exp(-s.a / max(iterations, 1.0) * flowGain);
	float wear = 1.0 - exp(-max(-dh, 0.0) / 4.0);
	float depo = 1.0 - exp(-max(dh, 0.0) / 4.0);
	float mask = heightMask(h0, heightMin, heightMax, heightFade);
	gl_FragColor = vec4(vec3(flow, wear, depo) * mask, 1.0);
}
]],
	-- one direction of a separable gaussian, sigma in heightmap texels
	blur = [[
uniform sampler2D img;
uniform ivec2 dir;
uniform float sigma;
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	int radius = int(min(ceil(sigma * 2.5), float(MAX_TAPS)));
	vec4 sum = vec4(0.0);
	float wsum = 0.0;
	for (int k = -MAX_TAPS; k <= MAX_TAPS; k++) {
		if (abs(k) > radius) continue;
		float w = exp(-0.5 * float(k * k) / (sigma * sigma));
		sum += texelFetch(img, clamp(p + dir * k, ivec2(0), size - 1), 0) * w;
		wsum += w;
	}
	gl_FragColor = sum / wsum;
}
]],
	-- heightmap-grid masks onto the finer mask grid: a cubic B-spline is smooth through every
	-- texel, where bilinear shows the 8-elmo grid as creases and diamonds
	upsample = [[
uniform sampler2D lo;
uniform ivec2 loSize;
uniform float ratio; // mask texels per heightmap texel
vec4 loAt(ivec2 i) {
	return texelFetch(lo, clamp(i, ivec2(0), loSize - 1), 0);
}
vec4 bspline(float t) {
	float t2 = t * t;
	float t3 = t2 * t;
	float u = 1.0 - t;
	return vec4(u * u * u, 3.0 * t3 - 6.0 * t2 + 4.0, -3.0 * t3 + 3.0 * t2 + 3.0 * t + 1.0, t3) / 6.0;
}
void main() {
	vec2 f = (gl_FragCoord.xy - 0.5) / ratio;
	ivec2 i = ivec2(floor(f));
	vec2 t = f - vec2(i);
	vec4 wx = bspline(t.x);
	vec4 wy = bspline(t.y);
	vec4 sum = vec4(0.0);
	for (int y = 0; y < 4; y++) {
		vec4 row = loAt(i + ivec2(-1, y - 1)) * wx.x + loAt(i + ivec2(0, y - 1)) * wx.y
			+ loAt(i + ivec2(1, y - 1)) * wx.z + loAt(i + ivec2(2, y - 1)) * wx.w;
		sum += row * wy[y];
	}
	gl_FragColor = vec4(clamp(sum.rgb, 0.0, 1.0), 1.0);
}
]],
	-- $normals layout: .r = normal x, .a = normal z
	normals = [[
uniform sampler2D hgt;
float hAt(ivec2 q) {
	return texelFetch(hgt, clamp(q, ivec2(0), size - 1), 0).r;
}
void main() {
	ivec2 p = ivec2(gl_FragCoord.xy);
	float dx = (hAt(p + ivec2(1, 0)) - hAt(p - ivec2(1, 0))) / (2.0 * CELL);
	float dz = (hAt(p + ivec2(0, 1)) - hAt(p - ivec2(0, 1))) / (2.0 * CELL);
	vec3 n = normalize(vec3(-dx, 1.0, -dz));
	gl_FragColor = vec4(n.x, n.y, 0.0, n.z);
}
]],
}
FRAG.blur = "const int MAX_TAPS = " .. MAX_BLUR_TAPS .. ";\n" .. FRAG.blur

local SAMPLERS = {
	init = { src = 0 },
	flux = { st = 0, fl = 1 },
	erode = { st = 0, fl = 1 },
	advect = { st = 0, fl = 1 },
	thermal = { st = 0 },
	compose = { src = 0, st = 1 },
	masks = { src = 0, st = 1 },
	blur = { img = 0 },
	upsample = { lo = 0 },
	normals = { hgt = 0 },
}
local UNIFORMS = {
	flux = { "pipeK", "damp" },
	erode = {
		"rain",
		"capacity",
		"erodeK",
		"depositK",
		"evap",
		"layerAmount",
		"layerThickness",
		"layerWarp",
	},
	thermal = { "talus", "relax" },
	compose = {
		"mode",
		"strength",
		"heightMin",
		"heightMax",
		"heightFade",
		"stepHeight",
		"sharpness",
		"variation",
		"warp",
		"warpScale",
	},
	masks = { "iterations", "flowGain", "heightMin", "heightMax", "heightFade" },
	blur = { "dir", "sigma" },
	upsample = { "loSize", "ratio" },
}

local function makeTexture(w, h, format, linear)
	local filter = linear and GL.LINEAR or GL.NEAREST
	return gl.CreateTexture(w, h, {
		format = format,
		fbo = true,
		min_filter = filter,
		mag_filter = filter,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})
end

local function deleteTextures(list)
	for _, key in ipairs(list) do
		local t = tex[key]
		if type(t) == "table" then
			for _, inner in pairs(t) do
				gl.DeleteTexture(inner)
			end
		elseif t then
			gl.DeleteTexture(t)
		end
		tex[key] = nil
	end
end

local function tileset()
	local T = WG.TilesetTerrain
	if T and T.setHeightPreview and T.isActive and T.isActive() then
		return T
	end
	return nil
end

-- false unbinds a mask this widget did not push itself
local function pushMask(what)
	local T = WG.TilesetTerrain
	if T and T.setErosionMask and S.maskPushed ~= what then
		T.setErosionMask(what or nil)
		S.maskPushed = what or nil
	end
end

-- back to what is saved for this map (or nothing): an unbaked tint preview ends here
local function restoreSavedMask()
	if S.maskPushed == nil or S.maskPushed ~= tex.mask then
		return
	end
	if VFS.FileExists(maskPath()) then
		local name = ":l:" .. maskPath()
		gl.DeleteTexture(name)
		pushMask(name)
	else
		pushMask(nil)
	end
end

local function freeGL()
	restoreSavedMask()
	deleteTextures({ "src", "st", "fl", "outH", "outN", "maskLo", "mask" })
	for _, sh in pairs(shaders) do
		gl.DeleteShader(sh.id)
	end
	shaders = {}
	S.glReady = false
	S.maskW, S.maskH = 0, 0
end

local function buildGL()
	for name, body in pairs(FRAG) do
		local id = gl.CreateShader({ vertex = VERT, fragment = COMMON .. body, uniformInt = SAMPLERS[name] })
		if not id then
			Spring.Echo("[Terraform Filters] shader '" .. name .. "' failed:\n" .. tostring(gl.GetShaderLog()))
			return false
		end
		local loc = { size = gl.GetUniformLocation(id, "size"), seed = gl.GetUniformLocation(id, "seed") }
		for _, u in ipairs(UNIFORMS[name] or {}) do
			loc[u] = gl.GetUniformLocation(id, u)
		end
		shaders[name] = { id = id, loc = loc }
	end
	tex.src = makeTexture(TEX_W, TEX_H, GL_R32F, false)
	tex.st = { makeTexture(TEX_W, TEX_H, GL.RGBA32F, true), makeTexture(TEX_W, TEX_H, GL.RGBA32F, true) }
	tex.fl = { makeTexture(TEX_W, TEX_H, GL.RGBA32F, false), makeTexture(TEX_W, TEX_H, GL.RGBA32F, false) }
	-- linear like $heightmap / $normals: the ground pass interpolates between vertices
	tex.outH = makeTexture(TEX_W, TEX_H, GL_R32F, true)
	tex.outN = makeTexture(TEX_W, TEX_H, GL_RGBA16F, true)
	tex.maskLo = { makeTexture(TEX_W, TEX_H, GL_RGBA16F, false), makeTexture(TEX_W, TEX_H, GL_RGBA16F, false) }
	if
		not (
			tex.src
			and tex.st[1]
			and tex.st[2]
			and tex.fl[1]
			and tex.fl[2]
			and tex.outH
			and tex.outN
			and tex.maskLo[1]
			and tex.maskLo[2]
		)
	then
		Spring.Echo("[Terraform Filters] could not create the float textures")
		return false
	end
	return true
end

local function ensureGL()
	if S.glReady then
		return true
	end
	if S.glFailed then
		return false
	end
	if buildGL() then
		S.glReady = true
		return true
	end
	freeGL()
	S.glFailed = true
	S.status = "GPU setup failed (see infolog)"
	return false
end

-- One full-target pass on a w x h grid (default the heightmap grid). `inputs` binds texture
-- units in order; `setUniforms` runs with the shader bound.
local function runPass(name, target, inputs, setUniforms, w, h)
	local sh = shaders[name]
	gl.RenderToTexture(target, function()
		gl.Blending(false)
		gl.DepthTest(false)
		gl.UseShader(sh.id)
		gl.UniformInt(sh.loc.size, w or TEX_W, h or TEX_H)
		if sh.loc.seed then
			gl.Uniform(sh.loc.seed, params.seed)
		end
		if setUniforms then
			setUniforms(sh.loc)
		end
		for unit = 1, #inputs do
			gl.Texture(unit - 1, inputs[unit])
		end
		gl.TexRect(-1, -1, 1, 1)
		for unit = 1, #inputs do
			gl.Texture(unit - 1, false)
		end
		gl.UseShader(0)
	end)
end

local function clearTexture(target)
	gl.RenderToTexture(target, function()
		gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	end)
end

local function captureSource()
	runPass("init", tex.src, { "$heightmap" })
end

local function resetSimulation()
	runPass("init", tex.st[1], { tex.src })
	clearTexture(tex.fl[1])
	S.iteration = 0
end

local function setFluxUniforms(loc)
	gl.Uniform(loc.pipeK, 0.2)
	gl.Uniform(loc.damp, 0.95)
end

local function setErodeUniforms(loc)
	gl.Uniform(loc.rain, params.rain)
	gl.Uniform(loc.capacity, params.capacity)
	gl.Uniform(loc.erodeK, params.erosion)
	gl.Uniform(loc.depositK, params.deposition)
	gl.Uniform(loc.evap, params.evaporation)
	gl.Uniform(loc.layerAmount, params.layerAmount)
	gl.Uniform(loc.layerThickness, params.layerThickness)
	gl.Uniform(loc.layerWarp, params.layerWarp)
end

local function setThermalUniforms(loc)
	gl.Uniform(loc.talus, math.tan(math.rad(params.talusAngle)) * SQ)
	gl.Uniform(loc.relax, params.talusRelax)
end

-- st[1] / fl[1] hold the current state; each pass writes the other slot, then they swap
local function runIterations(count)
	local st, fl = tex.st, tex.fl
	for _ = 1, count do
		runPass("flux", fl[2], { st[1], fl[1] }, setFluxUniforms)
		fl[1], fl[2] = fl[2], fl[1]
		runPass("erode", st[2], { st[1], fl[1] }, setErodeUniforms)
		st[1], st[2] = st[2], st[1]
		runPass("advect", st[2], { st[1], fl[1] })
		st[1], st[2] = st[2], st[1]
		if params.talusRelax > 0 then
			runPass("thermal", st[2], { st[1] }, setThermalUniforms)
			st[1], st[2] = st[2], st[1]
		end
	end
	S.iteration = S.iteration + count
end

local function setComposeUniforms(loc)
	gl.UniformInt(loc.mode, S.filter == "erosion" and 0 or 1)
	gl.Uniform(loc.strength, params.strength)
	gl.Uniform(loc.heightMin, params.heightMin)
	gl.Uniform(loc.heightMax, params.heightMax)
	gl.Uniform(loc.heightFade, params.heightFade)
	gl.Uniform(loc.stepHeight, params.stepHeight)
	gl.Uniform(loc.sharpness, params.sharpness)
	gl.Uniform(loc.variation, params.variation)
	gl.Uniform(loc.warp, params.warp)
	gl.Uniform(loc.warpScale, params.warpScale)
end

local function compose()
	runPass("compose", tex.outH, { tex.src, tex.st[1] }, setComposeUniforms)
	runPass("normals", tex.outN, { tex.outH })
end

local function setMaskUniforms(loc)
	gl.Uniform(loc.iterations, S.iteration)
	gl.Uniform(loc.flowGain, FLOW_GAIN)
	gl.Uniform(loc.heightMin, params.heightMin)
	gl.Uniform(loc.heightMax, params.heightMax)
	gl.Uniform(loc.heightFade, params.heightFade)
end

-- the requested mask resolution, stepped down until it fits MAX_MASK_SIZE
local function maskRatio()
	local ratio = floor(params.maskResolution + 0.5)
	while ratio > 1 and (max(TEX_W, TEX_H) - 1) * ratio + 1 > MAX_MASK_SIZE do
		ratio = ratio - 1
	end
	return ratio
end

-- simulation state -> masks (heightmap grid) -> blur -> B-spline onto the mask grid
local function buildMasks()
	local lo = tex.maskLo
	runPass("masks", lo[1], { tex.src, tex.st[1] }, setMaskUniforms)
	local sigma = params.maskBlur / SQ
	if sigma > 0.05 then
		runPass("blur", lo[2], { lo[1] }, function(loc)
			gl.UniformInt(loc.dir, 1, 0)
			gl.Uniform(loc.sigma, sigma)
		end)
		runPass("blur", lo[1], { lo[2] }, function(loc)
			gl.UniformInt(loc.dir, 0, 1)
			gl.Uniform(loc.sigma, sigma)
		end)
	end
	local ratio = maskRatio()
	local w, h = (TEX_W - 1) * ratio + 1, (TEX_H - 1) * ratio + 1
	if tex.mask and (S.maskW ~= w or S.maskH ~= h) then
		restoreSavedMask()
		gl.DeleteTexture(tex.mask)
		tex.mask = nil
	end
	if not tex.mask then
		tex.mask = makeTexture(w, h, GL.RGBA8, true)
		if not tex.mask then
			S.status = "Not enough GPU memory for this mask resolution; try a lower one"
			return false
		end
		S.maskW, S.maskH = w, h
	end
	runPass("upsample", tex.mask, { lo[1] }, function(loc)
		gl.UniformInt(loc.loSize, TEX_W, TEX_H)
		gl.Uniform(loc.ratio, ratio)
	end, w, h)
	S.maskCell = SQ / ratio
	return true
end

local function showPreview()
	local T = tileset()
	if not T then
		return false
	end
	if S.previewShown then
		T.refreshHeightPreview()
	else
		T.setHeightPreview(tex.outH, tex.outN)
		S.previewShown = true
	end
	return true
end

local function hidePreview()
	if S.previewShown then
		local T = WG.TilesetTerrain
		if T and T.setHeightPreview then
			T.setHeightPreview(nil, nil)
		end
		S.previewShown = false
	end
end

local function tintPreviewWanted()
	return S.open and S.preview and S.filter == "erosion" and S.previewMode == "tint"
end

-- the live masks on the tileset shader's EROSION TINT, switched on if it was off
local function showTint()
	local T = tileset()
	if not T or not T.setErosionMask then
		return false
	end
	if (T.getKnobs().erosEnabled or 0) < 1 then
		T.setKnob("erosEnabled", 1)
	end
	if S.maskPushed == tex.mask then
		T.setErosionMask(tex.mask) -- same texture, new contents: rebake the caches
	else
		pushMask(tex.mask)
	end
	return true
end

local function saveMasks()
	local path = maskPath()
	Spring.CreateDir(MASK_DIR)
	gl.RenderToTexture(tex.mask, function()
		gl.SaveImage(0, 0, S.maskW, S.maskH, path, { yflip = false, alpha = true })
	end)
	-- a cached copy of the previous PNG would come back on the next load
	gl.DeleteTexture(":l:" .. path)
	pushMask(tex.mask)
	S.status = string.format("Tint masks baked (%dx%d, %.1f elmos per texel)", S.maskW, S.maskH, S.maskCell)
	local T = WG.TilesetTerrain
	if not (T and T.isActive and T.isActive()) then
		S.status = S.status .. ". Turn the tileset shader on to see them."
	end
end

-- a mask baked in an earlier session, once the tileset shader widget is up
local function loadSavedMask()
	local T = WG.TilesetTerrain
	if S.maskLoadTried or not (T and T.setErosionMask) then
		return
	end
	S.maskLoadTried = true
	if T.hasErosionMask() or not VFS.FileExists(maskPath()) then
		return
	end
	local name = ":l:" .. maskPath()
	gl.DeleteTexture(name)
	if gl.Texture(0, name) then
		gl.Texture(0, false)
		pushMask(name)
	end
end

local function clearMasks()
	pushMask(nil)
	gl.DeleteTexture(":l:" .. maskPath())
	os.remove(maskPath())
	S.status = "Tint masks removed"
end

-- the mask file was replaced or removed on disk (a map project load): bind what is there now
local function reloadSavedMask()
	local name = ":l:" .. maskPath()
	gl.DeleteTexture(name)
	S.maskPushed = nil
	local T = WG.TilesetTerrain
	if not (T and T.setErosionMask) then
		S.maskLoadTried = false
		return
	end
	S.maskLoadTried = true
	pushMask(VFS.FileExists(maskPath()) and name or false)
end

local function simulationDone()
	return not FILTERS[S.filter].simulated or S.iteration >= params.iterations
end

local function applyDoneCounter()
	return Spring.GetGameRulesParam("tfb_import_done") or 0
end

local function readColumns()
	local first = S.readColumn
	local last = min(first + READ_COLUMNS_PER_FRAME - 1, TEX_W - 1)
	local columns = S.columns
	gl.RenderToTexture(tex.outH, function()
		for x = first, last do
			local column = gl.ReadPixels(x, 0, 1, TEX_H, GL.RED)
			columns[x + 1] = column
		end
	end)
	S.readColumn = last + 1
	if S.readColumn < TEX_W then
		S.status = string.format("Reading result %d%%", floor(100 * S.readColumn / TEX_W))
		return
	end
	S.readColumn = nil
	S.columns = nil
	local brush = WG.TerraformBrush
	if not (brush and brush.applyHeightColumns) then
		S.status = "Apply needs the Terraform Brush widget"
		return
	end
	S.applyDoneMark = applyDoneCounter()
	if brush.applyHeightColumns(columns, FILTERS[S.filter].label) then
		S.applying = true
		S.status = "Applying..."
	else
		S.status = "Another heightmap import is still running; try again"
	end
end

local function finishApply()
	S.applying = false
	S.applyDoneMark = nil
	-- the map now holds the result: filtering it again would apply the filter twice
	S.preview = false
	hidePreview()
	restoreSavedMask()
	S.srcDirty = true
	S.srcChangedAt = nil
	S.status = "Applied. Undo restores the map; turn the preview on to filter again."
end

-- the preview the current mode wants; the other one goes back to the map's own state
local function refreshPreview()
	local tint = tintPreviewWanted()
	if S.preview and not tint and not S.applyWanted then
		S.previewBlocked = not showPreview()
	else
		hidePreview()
	end
	if tint then
		if S.maskDirty and buildMasks() then
			S.maskDirty = false
		end
		if tex.mask then
			S.previewBlocked = not showTint()
		end
	else
		restoreSavedMask()
	end
end

function widget:DrawGenesis()
	loadSavedMask()
	if S.applying then
		local brush = WG.TerraformBrush
		local busy, sent, total = false, 0, 0
		if brush and brush.getImportStatus then
			busy, sent, total = brush.getImportStatus()
		end
		if busy then
			S.status = string.format("Applying %d%%", total > 0 and floor(100 * sent / total) or 0)
		elseif applyDoneCounter() ~= S.applyDoneMark then
			finishApply()
		end
		return
	end
	if not S.open or not (S.preview or S.applyWanted or S.bakeWanted or S.readColumn) then
		return
	end
	if not ensureGL() then
		return
	end
	if S.readColumn then
		readColumns()
		return
	end
	if S.srcDirty then
		if S.srcChangedAt and spDiffTimers(spGetTimer(), S.srcChangedAt) < SOURCE_SETTLE_SECONDS then
			return
		end
		captureSource()
		S.srcDirty = false
		S.simDirty = true
	end
	if S.simDirty then
		if FILTERS[S.filter].simulated then
			resetSimulation()
		end
		S.simDirty = false
		S.composeDirty = true
	end
	local urgent = S.applyWanted or S.bakeWanted
	if not simulationDone() then
		-- an apply or bake waiting on the simulation runs it faster: the preview is not redrawn meanwhile
		runIterations(min(urgent and ITERATIONS_PER_FRAME * 4 or ITERATIONS_PER_FRAME, params.iterations - S.iteration))
		S.framesSinceCompose = S.framesSinceCompose + 1
		if S.framesSinceCompose >= COMPOSE_EVERY_FRAMES or simulationDone() then
			S.composeDirty = true
		end
		S.status = string.format("Simulating %d / %d", S.iteration, params.iterations)
	elseif not urgent and (S.status:sub(1, 10) == "Simulating" or S.status == "" or S.status == NEEDS_TILESET) then
		S.status = S.previewBlocked and NEEDS_TILESET or "Ready"
	end
	if S.composeDirty then
		compose()
		S.composeDirty = false
		S.framesSinceCompose = 0
		S.maskDirty = true
		refreshPreview()
	elseif S.maskDirty and tintPreviewWanted() then
		refreshPreview()
	elseif S.previewBlocked and S.preview and tileset() then
		-- the tileset shader came on after the result was ready
		refreshPreview()
	end
	if not simulationDone() then
		return
	end
	if S.bakeWanted then
		S.bakeWanted = false
		if (S.maskDirty or not tex.mask) and buildMasks() then
			S.maskDirty = false
		end
		if tex.mask and not S.maskDirty then
			saveMasks()
		end
	end
	if S.applyWanted then
		S.applyWanted = false
		S.readColumn = 0
		S.columns = {}
		S.status = "Reading result 0%"
	end
end

function widget:UnsyncedHeightMapUpdate()
	if not (S.applying or S.readColumn) then
		S.srcDirty = true
		S.srcChangedAt = spGetTimer()
	end
end

local function setParam(key, value)
	local spec = SPEC_BY_KEY[key]
	value = tonumber(value)
	if not spec or not value then
		return false
	end
	value = max(spec[3], min(spec[4], value))
	if params[key] == value then
		return true
	end
	params[key] = value
	if SIM_KEYS[key] and FILTERS[S.filter].simulated then
		S.simDirty = true
	elseif spec[6] == "mask" then
		S.maskDirty = true
	else
		S.composeDirty = true
	end
	if MASK_KEYS[key] then
		S.maskDirty = true
	end
	S.status = ""
	return true
end

local function setPreview(on)
	S.preview = on and true or false
	if S.preview then
		S.composeDirty = true
	else
		S.previewBlocked = false
		hidePreview()
		restoreSavedMask()
	end
	S.status = ""
end

-- settings persist per map (masks are per map), with the last used set seeding maps not seen yet
---@type table<string, any>
local config = { maps = {} }

local function mapKey()
	return tostring(Game.mapName or "unknown")
end

local function snapshotParams()
	local out = {}
	for _, s in ipairs(SPECS) do
		out[s[1]] = params[s[1]]
	end
	return out
end

local function restoreParams(saved)
	if type(saved) ~= "table" then
		return
	end
	for key, value in pairs(saved) do
		local spec = SPEC_BY_KEY[key]
		if spec and type(value) == "number" then
			params[key] = max(spec[3], min(spec[4], value))
		end
	end
end

function widget:GetConfigData()
	local current = snapshotParams()
	config.maps[mapKey()] = current
	return { version = 1, filter = S.filter, previewMode = S.previewMode, params = current, maps = config.maps }
end

function widget:SetConfigData(data)
	if type(data) ~= "table" or data.version ~= 1 then
		return
	end
	if FILTERS[data.filter] then
		S.filter = data.filter
	end
	if data.previewMode == "tint" or data.previewMode == "shape" then
		S.previewMode = data.previewMode
	end
	if type(data.maps) == "table" then
		for name, saved in pairs(data.maps) do
			if type(name) == "string" and type(saved) == "table" then
				config.maps[name] = saved
			end
		end
	end
	restoreParams(data.params)
	restoreParams(config.maps[mapKey()])
end

-- A generated canvas gets a new name at every start, so a mask staged for an earlier one never
-- binds again. Masks worth keeping live in the map project.
local function removeStaleCanvasMasks()
	local keep = maskPath():lower()
	for _, file in ipairs(VFS.DirList(MASK_DIR, "*.png", VFS.RAW) or {}) do
		local path = file:gsub("\\", "/")
		if path:match("/Editor_Flat_%d+x%d+_s%d+%.png$") and path:lower() ~= keep then
			os.remove(path)
		end
	end
end

function widget:Initialize()
	removeStaleCanvasMasks()
	WG.TerraformFilters = {
		---@return table specs `{ key, default, min, max, step, group|nil, label }` rows
		getSpecs = function()
			return SPECS
		end,
		---@return table params the live parameter table (read-only for callers)
		getParams = function()
			return params
		end,
		setParam = setParam,
		---@return table filters `{ key, label }` rows in display order
		getFilters = function()
			return { { key = "erosion", label = "Erosion" }, { key = "terraces", label = "Terraces" } }
		end,
		getFilter = function()
			return S.filter
		end,
		setFilter = function(name)
			if not FILTERS[name] or name == S.filter then
				return
			end
			S.filter = name
			S.simDirty = true
			S.status = ""
		end,
		---Opening allocates the GPU textures on first use; closing drops the preview.
		setOpen = function(on)
			S.open = on and true or false
			if not S.open then
				S.applyWanted, S.bakeWanted = false, false
				S.readColumn, S.columns = nil, nil
				hidePreview()
				freeGL()
				S.srcDirty, S.simDirty, S.maskDirty = true, true, true
			elseif S.preview then
				S.composeDirty = true
			end
		end,
		isOpen = function()
			return S.open
		end,
		getPreview = function()
			return S.preview
		end,
		setPreview = setPreview,
		---@return "tint"|"shape" mode what the erosion preview shows
		getPreviewMode = function()
			return S.previewMode
		end,
		---@param mode "tint"|"shape"
		setPreviewMode = function(mode)
			if (mode == "tint" or mode == "shape") and mode ~= S.previewMode then
				S.previewMode = mode
				S.composeDirty = true
				S.status = ""
			end
		end,
		---Runs the filter to completion, then writes it to the map as one undo step.
		apply = function()
			if S.applying or S.readColumn or not S.open then
				return false
			end
			S.applyWanted = true
			S.status = "Preparing apply..."
			return true
		end,
		---Runs the erosion to completion, then saves its masks and hands them to the tileset shader.
		bakeMasks = function()
			if not S.open or S.filter ~= "erosion" then
				return false
			end
			S.bakeWanted = true
			S.status = "Baking tint masks..."
			return true
		end,
		clearMasks = clearMasks,
		---@return string? path the baked mask PNG of this map, nil without one
		getMaskFile = function()
			return VFS.FileExists(maskPath()) and maskPath() or nil
		end,
		-- where this map's mask PNG lives, baked or not
		getMaskPath = maskPath,
		---Binds the mask PNG again after it changed on disk; unbinds when it is gone.
		reloadMask = reloadSavedMask,
		---@return table state `{ filter, params }`, what a bake of this map was made with
		getState = function()
			return { filter = S.filter, params = snapshotParams() }
		end,
		---@param state table as getState returns it; unknown keys are ignored, values are clamped
		setState = function(state)
			if type(state) ~= "table" then
				return
			end
			if FILTERS[state.filter] then
				S.filter = state.filter
			end
			restoreParams(state.params)
			S.simDirty, S.maskDirty = true, true
		end,
		---@return boolean present a tint mask is bound to the tileset shader
		hasMasks = function()
			return S.maskPushed ~= nil
		end,
		---@param group string? a filter key, or nil for every parameter
		resetParams = function(group)
			resetParams(group or "all")
			S.simDirty = true
			S.maskDirty = true
			S.status = ""
		end,
		---@return string status one line for the panel
		---@return boolean busy true while simulating, reading back or applying
		getStatus = function()
			local busy = S.applying
				or S.readColumn ~= nil
				or S.applyWanted
				or S.bakeWanted
				or (S.open and S.preview and not simulationDone())
			return S.status, busy
		end,
	}
end

function widget:Shutdown()
	hidePreview()
	freeGL()
	WG.TerraformFilters = nil
end

--- Draws a snap_grid.lua grid in one fullscreen pass: on the ground through the map depth,
--- or on its flat plane by meeting the view ray with it. Call draw() from DrawWorldPreUnit.

local SnapGrid = VFS.Include("luaui/Include/snap_grid.lua")

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

local GridDraw = {}

local vsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 10000

layout (location = 0) in vec4 position; // xy = NDC, zw = screen UV

out vec2 screenUV;

void main() {
	screenUV = position.zw;
	gl_Position = vec4(position.xy, 0.0, 1.0);
}
]]

local fsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#line 20000

//__ENGINEUNIFORMBUFFERDEFS__

uniform sampler2D mapDepths;

uniform vec4 gridMat;    // world to grid: u = x*a + z*b, v = x*c + z*d
uniform vec4 gridOfs;    // u offset, v offset, plane elevation, 1 = flat plane
uniform vec4 gridLines;  // parts per cell, cells per block, opacity, unused
uniform vec4 hlRect;     // highlight: centre u, v, half size u, v (none when half <= 0)
uniform vec4 hlOuter;    // highlight skirt in grid units: u, v; z = 1 blocked, w unused

in vec2 screenUV;
out vec4 fragColor;

vec3 unproject(vec2 uv, float depth) {
	vec4 p = cameraViewProjInv * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return p.xyz / p.w;
}

// 1 on a line of the integer lattice of `c`, `px` pixels wide, fading out once dense.
float lattice(vec2 c, float px) {
	vec2 fw = max(fwidth(c), vec2(1e-6));
	vec2 d = abs(fract(c - 0.5) - 0.5) / fw;
	float line = 1.0 - smoothstep(px * 0.5, px * 0.5 + 1.0, min(d.x, d.y));
	return line * (1.0 - smoothstep(0.12, 0.4, max(fw.x, fw.y)));
}

float axisLine(float c, float px) {
	float fw = max(fwidth(c), 1e-6);
	return 1.0 - smoothstep(px * 0.5, px * 0.5 + 1.0, abs(c) / fw);
}

// Signed pixel distance to the edge of a box around `centre`, negative inside.
float boxPixels(vec2 uv, vec2 centre, vec2 halfSize) {
	vec2 fw = max(fwidth(uv), vec2(1e-6));
	vec2 d = (abs(uv - centre) - halfSize) / fw;
	return max(d.x, d.y);
}

void main() {
	float depth = texture(mapDepths, screenUV).x;
	bool sky = depth >= 0.999999;
	vec3 ground = unproject(screenUV, depth);
	vec3 world = ground;
	float dim = 1.0;

	if (gridOfs.w > 0.5) {
		vec3 rayFrom = unproject(screenUV, 0.0);
		vec3 dir = unproject(screenUV, 1.0) - rayFrom;
		if (abs(dir.y) < 1e-6) discard;
		float t = (gridOfs.z - rayFrom.y) / dir.y;
		if (t <= 0.0 || t >= 1.0) discard;
		world = rayFrom + dir * t;
		// Behind the terrain: still shown, faintly.
		if (!sky && distance(world, rayFrom) > distance(ground, rayFrom) + 2.0) dim = 0.22;
	} else if (sky) {
		discard;
	}

	vec2 uv = vec2(dot(world.xz, gridMat.xy), dot(world.xz, gridMat.zw)) + gridOfs.xy;

	vec3 base = vec3(0.80, 0.90, 1.00);
	vec3 accent = vec3(1.00, 0.82, 0.30);

	float cell = lattice(uv, 1.25);
	vec4 col = vec4(base, cell * 0.50);

	if (gridLines.x > 1.5) {
		float sub = lattice(uv * gridLines.x, 1.0) * 0.20;
		col.a = max(col.a, sub);
	}
	if (gridLines.y > 1.5) {
		float major = lattice(uv / gridLines.y, 2.25);
		col.rgb = mix(col.rgb, vec3(1.0), major);
		col.a = max(col.a, major * 0.95);
	}

	// The grid's own axes through its origin, and the origin itself.
	float axU = axisLine(uv.y, 2.5);
	float axV = axisLine(uv.x, 2.5);
	col.rgb = mix(col.rgb, vec3(1.00, 0.35, 0.35), axU);
	col.rgb = mix(col.rgb, vec3(0.40, 0.60, 1.00), axV);
	col.a = max(col.a, max(axU, axV) * 0.95);
	vec2 originPx = uv / max(fwidth(uv), vec2(1e-6));
	float origin = 1.0 - smoothstep(5.0, 6.5, length(originPx));
	col.rgb = mix(col.rgb, vec3(1.0), origin);
	col.a = max(col.a, origin);

	col.a *= gridLines.z;

	// Past the map edge the grid goes on, quieter.
	if (world.x < 0.0 || world.z < 0.0 || world.x > mapSize.x || world.z > mapSize.y) col.a *= 0.35;

	if (hlRect.z > 0.0) {
		vec3 tint = hlOuter.z > 0.5 ? vec3(1.00, 0.30, 0.25) : accent;
		float d = boxPixels(uv, hlRect.xy, hlRect.zw);
		float fill = (1.0 - smoothstep(-1.0, 0.0, d)) * 0.16;
		float edge = 1.0 - smoothstep(1.0, 2.25, abs(d));
		if (hlOuter.x > 0.0 || hlOuter.y > 0.0) {
			float dOut = boxPixels(uv, hlRect.xy, hlRect.zw + hlOuter.xy);
			float dash = step(0.5, fract((screenUV.x + screenUV.y) * 180.0));
			edge = max(edge, (1.0 - smoothstep(0.5, 1.5, abs(dOut))) * dash * 0.7);
		}
		float a = max(fill, edge * 0.95);
		col.rgb = mix(col.rgb, tint, a / max(max(a, col.a), 1e-4));
		col.a = max(col.a, a);
	}

	col.a *= dim;
	if (col.a < 0.004) discard;
	fragColor = col;
}
]]

---@type table?
local shader
---@type table?
local quadVAO
local allowDeferred = Spring.GetConfigInt("AllowDeferredMapRendering") == 1

---@return boolean ok
function GridDraw.init()
	if shader then
		return true
	end
	if not (LuaShader and InstanceVBOTable and allowDeferred) then
		return false
	end
	local fs = fsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", LuaShader.GetEngineUniformBufferDefs())
	local s = LuaShader({
		vertex = vsSrc,
		fragment = fs,
		uniformInt = { mapDepths = 0 },
		uniformFloat = {
			gridMat = { 1, 0, 0, 1 },
			gridOfs = { 0, 0, 0, 0 },
			gridLines = { 1, 1, 0.6, 0 },
			hlRect = { 0, 0, 0, 0 },
			hlOuter = { 0, 0, 0, 0 },
		},
	}, "Snap Grid")
	if s:Initialize() ~= true then
		Spring.Echo("[Snap Grid] shader compilation failed")
		return false
	end
	shader = s
	quadVAO = InstanceVBOTable.MakeTexRectVAO()
	return quadVAO ~= nil
end

function GridDraw.shutdown()
	if shader then
		shader:Delete()
		shader = nil
	end
	quadVAO = nil
end

--- `hl` highlights a box: { u, v, halfU, halfV, skirtU, skirtV, blocked }, all in cells.
function GridDraw.draw(g, hl)
	if not (shader and quadVAO) then
		return
	end
	local a, b, c, d, tu, tv = SnapGrid.inverse(g)

	gl.Texture(0, "$map_gbuffer_zvaltex")
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Culling(false)
	gl.DepthTest(false)
	gl.DepthMask(false)

	shader:Activate()
	shader:SetUniform("gridMat", a, b, c, d)
	shader:SetUniform("gridOfs", tu, tv, g.elevation, g.plane and 1 or 0)
	shader:SetUniform("gridLines", g.sub, g.major, g.opacity, 0)
	if hl then
		shader:SetUniform("hlRect", hl[1], hl[2], hl[3], hl[4])
		shader:SetUniform("hlOuter", hl[5] or 0, hl[6] or 0, hl[7] and 1 or 0, 0)
	else
		shader:SetUniform("hlRect", 0, 0, 0, 0)
		shader:SetUniform("hlOuter", 0, 0, 0, 0)
	end
	quadVAO:DrawArrays(GL.TRIANGLES)
	shader:Deactivate()

	gl.Texture(0, false)
	gl.DepthTest(true)
end

return GridDraw

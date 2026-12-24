--[[
	Map Randomizer - GPU side of the map transform (GLSL source held in Lua long strings), assembled from pieces.

	This is a GLSL port of chain.lua's tap evaluation. The Lua side flattens a Transform into the `prog` float
	array (Transform:program(), 20 floats per node, see "PACKED PROGRAM LAYOUT" below) and this shader interprets it.

	Pieces:
	  common/glsl.lua                   helpers every kind may use (matFromRows, smooth01, seamWeight, waveOffset, ...)
	  transforms/<name>.lua  .glsl      { helpers = "...", branch = "..." } of each kind (reflect and rotate share one)
	  this file                         uniforms, the chain interpreter (stack machine + select, kind 6), fetch*, entry

	Vocabulary used throughout the GLSL:
	  out position  (outX, outZ) = a texel of the OUTPUT (generated) map; vec2 `outPos`, x = X, y = Z.
	  src position  (srcX, srcZ) = the place in the ORIGINAL map that the output texel copies from; vec2 `srcPos`.
	  tap           = one source position that contributes to an output texel. Seams blend several taps, each one
	                  with its own blend weight; the final colour is the weight-sum of all taps.
	  Jacobian      = 2x2 matrix d(srcPos) / d(outPos) of the chain at that tap. Vector-valued textures (normals)
	                  are turned with it so they follow the terrain they were copied from.

	The pieces are concatenated by Shader.fragment(kind):
	  "#version 120" + head + (fetchTiled | fetchWhole | fetchNormals) + gather + mainGL
	`head` + `gather` are plain GLSL that compiles as #version 120 and as 330 (the tests use the latter).
	Note for the tests: they cut each string out with a regex up to the first closing double square bracket, so
	the GLSL must never contain that character pair.
]]

local Registry = include("core/registry.lua")
local commonGlsl = include("common/glsl.lua")

local Shader = {}

-- Transform.MAX_NODES * Transform.NODE_STRIDE; must match `uniform float prog[400]` below.
Shader.PROG_FLOATS = 400

-- kind code of the select combinator, whose branch lives in Shader.gather itself
local SELECT_KIND_ID = 6

-- The transform's glsl table, or nil for a transform that has no shader code of its own (shared kind, patch-like).
-- Raises an error for a transform that has a shader program (pack) but no glsl table, or a malformed one.
local function glslOf(transform)
	local glsl = transform.glsl
	if transform.glslSharedWith then
		return nil
	end
	if glsl == nil then
		if transform.pack then
			error("map randomizer shader: transform '" .. transform.name .. "' has pack() but no glsl = { helpers, branch }")
		end
		return nil
	end
	if type(glsl) ~= "table" or type(glsl.helpers) ~= "string" or type(glsl.branch) ~= "string" then
		error("map randomizer shader: transform '" .. transform.name .. "' needs glsl = { helpers = string, branch = string }")
	end
	return glsl
end

------------------------------------------------------------------------------------------------------------------------
-- Shader.head: uniforms and small math helpers shared by every variant
------------------------------------------------------------------------------------------------------------------------
-- PACKED PROGRAM LAYOUT (`prog`): node n (0-based) starts at base = n * 20 and owns 5 vec4-sized slots:
--   slot 0 (base+0..3)   : kind, next, aheadHead, behindHead   (node references are 1-based, 0 = end of chain)
--                          kind = kindId + 16 * edgeCode, edgeCode = edgeX + 3 * edgeZ (0 none / 1 mirror / 2 repeat)
--   slot 1 (base+4..7), slot 2 (base+8..11), slot 3 (base+12..15), slot 4 (base+16..19): parameters per kind
-- kind 1 reflect/rotate : s1 = (linePointX, linePointZ, lineDirX, lineDirZ)
--                         s2 = (sideSign, band, isRotate, always)
--                         s3 = (rotCenterX, rotCenterZ, rotCos, rotSin)   [rotate only]
--                         s4 = (waveAmp, waveFreq, wavePhase, waveEnabled)
-- kind 2 nfold          : s1 = (centerX, centerZ, sectorCount, phase)
--                         s2 = (mirror, band, twist, wedge)
--                         s3 = (ring, ringMirror, 0, 0)
-- kind 3 tile           : s1 = (originX, originZ, cos, sin)   s2 = (cellWidth, cellHeight, mirror, band)
-- kind 4 warp           : s1 = (amplitude, frequency, phaseForX, phaseForZ)
-- kind 5 zoom           : s1 = (centerX, centerZ, targetX, targetZ)   s2 = (scale, cos, sin, 0)
-- kind 6 select         : slot 0 carries both heads; s1 = (maskType 1 = line / 2 = disc, band, sign, 0)
--                         s2 = line: (pointX, pointZ, dirX, dirZ)   disc: (centerX, centerZ, radius, 0)
-- kind 7 wallpaper      : s1 = (originX, originZ, cos, sin)
--                         s2 = (cellSize, group 1 = p4m / 2 = p3m1 / 3 = p6m, 0, 0)
-- kind 8 patch          : s1 = (outCenterX, outCenterZ, srcCenterX, srcCenterZ)   s2 = (m00, m01, m10, m11)
--                         (written by patches.lua, a single node)
-- kind 9 displace       : s1 = (shiftX, shiftZ, 0, 0)

local HEAD_UNIFORMS = [[
uniform float prog[400];
uniform vec4 mapInfo;   // map width, map depth (world units), node count, unused
uniform vec4 outInfo;   // world origin x, z of the output rectangle, its extent x, z
uniform vec4 passInfo;  // tiled mode: source tile x, z, tile size, unused
uniform vec4 tileInfo;  // tiled mode: tiles in x, z
uniform vec4 maskInfo;  // patch disc: centre x, z, solid radius, outer radius (outer 0 = no mask)
uniform vec4 maskMode;  // x: 1 = write only the mask weight into alpha (used to clear the area before a patch is added)

const float TWO_PI = 6.28318530717959;

]]

-- uniforms + TWO_PI + common helpers + the helpers of every registered transform (registry order)
local function assembleHead()
	local pieces = { HEAD_UNIFORMS, commonGlsl }
	for _, transform in ipairs(Registry.list) do
		local glsl = glslOf(transform)
		if glsl and glsl.helpers ~= "" then
			pieces[#pieces + 1] = "\n" .. glsl.helpers
		end
	end
	return table.concat(pieces)
end

Shader.head = assembleHead()

------------------------------------------------------------------------------------------------------------------------
-- Shader.gather: the chain interpreter
------------------------------------------------------------------------------------------------------------------------
-- Walks the node chain for one output position. Every node maps the current position one step towards the original
-- map; nodes with a soft seam split the walk in two taps (the second one is parked on a small stack together with its
-- blend weight and Jacobian and resumed once the first one has reached the end of the chain). At the end of a chain
-- the tap is sampled with fetchTap() and added to the result, scaled by its blend weight.
-- Needs a function vec4 fetchTap(vec2 srcPos, mat2 jac) declared before it.
-- The per-kind branches (`if (kind == N) { ... } else if ...`) are the glsl.branch of each transform, in kindId order.

local GATHER_START = [[
#ifdef TRACK_SRC
vec2 gSrcSum; // weighted sum of the (map-folded) source positions of every tap of the last gatherTaps call
#endif
vec4 gatherTaps(vec2 outPos) {
	// stack of parked taps (second branches of seams that still have to be walked)
	vec2 stackPos[16];
	mat2 stackJac[16];
	float stackWeight[16];
	int stackNode[16];
	int stackTop = 0;

	vec4 accum = vec4(0.0);
	vec2 curPos = outPos;      // current position along the chain (ends up as the src position of the tap)
	mat2 curJac = mat2(1.0);   // Jacobian d(curPos) / d(outPos) so far
	float curWeight = 1.0;     // blend weight of the tap currently being walked
	int node = mapInfo.z > 0.5 ? 0 : -1;

	for (int iteration = 0; iteration < 512; iteration++) {
		if (node < 0) {
			// end of the chain: sample the original map and continue with a parked tap, if any
			accum += curWeight * fetchTap(curPos, curJac);
#ifdef TRACK_SRC
			vec2 trackFlip;
			gSrcSum += curWeight * foldMapPos(curPos, trackFlip);
#endif
			if (stackTop == 0) {
				break;
			}
			stackTop--;
			curPos = stackPos[stackTop];
			curJac = stackJac[stackTop];
			curWeight = stackWeight[stackTop];
			node = stackNode[stackTop];
		} else {
			int base = node * 20;
			int kindAll = int(prog[base] + 0.5);
			int edgeCode = kindAll / 16;               // the step's out-of-bounds rule: edgeX + 3 * edgeZ
			int kind = kindAll - edgeCode * 16;
			int edgeZ = edgeCode / 3;                  // 0 none / 1 mirror / 2 repeat, per axis
			int edgeX = edgeCode - edgeZ * 3;
			int nextNode = int(prog[base + 1] + 0.5) - 1;

			if (kind == 6) {
				// select: pick between two sub-chains with a line or disc mask (slot 0 holds both heads)
				int headA = int(prog[base + 2] + 0.5) - 1;
				int headB = int(prog[base + 3] + 0.5) - 1;
				float seamBand = prog[base + 5];
				float weightB;
				if (prog[base + 4] < 1.5) {
					vec2 linePoint = vec2(prog[base + 8], prog[base + 9]);
					vec2 lineDir = vec2(prog[base + 10], prog[base + 11]);
					float sideSign = prog[base + 6];
					weightB = seamWeight(dot(curPos - linePoint, vec2(-lineDir.y, lineDir.x)) * sideSign, seamBand);
				} else {
					vec2 discCenter = vec2(prog[base + 8], prog[base + 9]);
					float discRadius = prog[base + 10];
					weightB = seamWeight(length(curPos - discCenter) - discRadius, seamBand);
				}
				if (weightB <= 0.0) {
					node = headA;
				} else if (weightB >= 1.0) {
					node = headB;
				} else {
					if (stackTop < 16) {
						stackPos[stackTop] = curPos;
						stackJac[stackTop] = curJac;
						stackWeight[stackTop] = curWeight * weightB;
						stackNode[stackTop] = headB;
						stackTop++;
					}
					curWeight *= (1.0 - weightB);
					node = headA;
				}
			} else {
				// Every other kind produces up to two candidate positions: A (the transformed one) and B (the
				// untouched or neighbouring one); blendA is the weight of A. blendA == 1 -> only A, 0 -> only B.
				vec2 posA = curPos;
				vec2 posB = curPos;
				mat2 jacA = mat2(1.0);
				mat2 jacB = mat2(1.0);
				float blendA = 0.0;

]]

local GATHER_END = [[

				// the step's out-of-bounds rule: a position that left the map is mirrored or wrapped back in (a branch
				// that parks taps on the stack itself, like tile, folds those the same way with edgeX / edgeZ)
				if (edgeCode > 0) {
					edgeFold(posA, jacA, edgeX, edgeZ);
					edgeFold(posB, jacB, edgeX, edgeZ);
				}

				// continue with A, B, or (soft seam) park one of them on the stack and continue with the other
				if (blendA >= 1.0) {
					curPos = posA;
					curJac = jacA * curJac;
				} else if (blendA <= 0.0) {
					curPos = posB;
					curJac = jacB * curJac;
				} else {
					if (stackTop < 16) {
						stackPos[stackTop] = posA;
						stackJac[stackTop] = jacA * curJac;
						stackWeight[stackTop] = curWeight * blendA;
						stackNode[stackTop] = nextNode;
						stackTop++;
					}
					curWeight *= (1.0 - blendA);
					curPos = posB;
					curJac = jacB * curJac;
				}
				node = nextNode;
			}
		}
	}
	return accum;
}
]]

-- The `if (kind == N) { ... } else if ... else { }` chain of the per-kind branches, kind codes in ascending order
-- (one branch per kind code: a transform that shares its code with another has no branch of its own).
local function assembleBranches()
	local kindIds = {}
	for kindId in pairs(Registry.byKindId) do
		kindIds[#kindIds + 1] = kindId
	end
	table.sort(kindIds)
	local pieces = {}
	for _, kindId in ipairs(kindIds) do
		if kindId == SELECT_KIND_ID then
			error("map randomizer shader: kind code " .. kindId .. " is reserved for select")
		end
		local glsl = glslOf(Registry.byKindId[kindId])
		if glsl then
			local branch = glsl.branch
			if branch:sub(-1) ~= "\n" then
				branch = branch .. "\n"
			end
			pieces[#pieces + 1] = (#pieces == 0 and "\t\t\t\tif (kind == " or " else if (kind == ")
				.. kindId .. ") {\n" .. branch .. "\t\t\t\t}"
		end
	end
	if #pieces == 0 then
		error("map randomizer shader: no transform provides a glsl branch")
	end
	-- the final else is never reached by a valid program (kind codes outside the table do nothing)
	pieces[#pieces + 1] = " else {\n\t\t\t\t}\n"
	return table.concat(pieces)
end

Shader.gather = GATHER_START .. assembleBranches() .. GATHER_END

------------------------------------------------------------------------------------------------------------------------
-- Shader.fetch*: how a tap is sampled from the original map (all define vec4 fetchTap(vec2 srcPos, mat2 jac))
------------------------------------------------------------------------------------------------------------------------

-- Source tile of a tiled map texture: contributes only the taps that land inside the tile.
Shader.fetchTiled = [[
uniform sampler2D src;
vec4 fetchTap(vec2 srcPos, mat2 jac) {
	vec2 flipSign;
	srcPos = foldMapPos(srcPos, flipSign);
	float tileSize = passInfo.z;
	float tileX = min(floor(srcPos.x / tileSize), tileInfo.x - 1.0);
	float tileZ = min(floor(srcPos.y / tileSize), tileInfo.y - 1.0);
	if (tileX != passInfo.x || tileZ != passInfo.y) {
		return vec4(0.0);
	}
	return texture2D(src, (srcPos - vec2(tileX, tileZ) * tileSize) / tileSize);
}
]]

-- Map-wide texture sampled over the whole map in one go.
Shader.fetchWhole = [[
uniform sampler2D src;
vec4 fetchTap(vec2 srcPos, mat2 jac) {
	vec2 flipSign;
	srcPos = foldMapPos(srcPos, flipSign);
	return texture2D(src, srcPos / mapInfo.xy);
}
]]

-- Map-wide tangent-space normal texture: rgb = (s, t, n) * 0.5 + 0.5 with s/t aligned to world x/z, a = blend weight.
-- The horizontal part behaves like a height gradient, so it is pulled back with J^T.
Shader.fetchNormals = [[
uniform sampler2D src;
// Disc sampling pattern shared by the fold rounding (see mainNormals): the centre (weight 1), 8 directions at half the
// radius (weight 1 each) and 8 at the full radius (weight 2 each); the weights add up to 25. Symmetric about the
// centre, so at a fold the half on each side cancels exactly.
vec2 patternDir(int index) {
	float angle = (float(index) + 0.5) * 0.7853982; // half an octant off, so no direction lies ON an axis-aligned or diagonal fold
	return vec2(cos(angle), sin(angle));
}
// detail-only mode (set by the normals entry near a fold): returns the fine detail of a tap, i.e. the texel minus the
// pattern mean of the texels around it IN THE ORIGINAL MAP, where the terrain has no fold. The pattern offsets are
// turned by the Jacobian so they sit where the output-space pattern sits (they cancel exactly in an affine piece).
bool gDetailOnly = false;
float gDetailRadius = 0.0;
vec4 fetchTap(vec2 srcPos, mat2 jac) {
	vec2 flipSign;
	srcPos = foldMapPos(srcPos, flipSign);
	jac = matFromRows(flipSign.x, 0.0, 0.0, flipSign.y) * jac;
	vec4 texel = texture2D(src, srcPos / mapInfo.xy);
	if (gDetailOnly) {
		vec2 ignored;
		vec4 sum = texel;
		for (int i = 0; i < 8; i++) {
			vec2 offset = jac * patternDir(i);
			sum += texture2D(src, foldMapPos(srcPos + offset * (0.5 * gDetailRadius), ignored) / mapInfo.xy);
			sum += 2.0 * texture2D(src, foldMapPos(srcPos + offset * gDetailRadius, ignored) / mapInfo.xy);
		}
		vec4 detail = texel - sum / 25.0;
		vec2 detailSlope = (detail.xy * 2.0) * jac;
		return vec4(detailSlope * 0.5, detail.z, 0.0);
	}
	vec2 srcSlope = texel.xy * 2.0 - 1.0;   // horizontal part of the stored normal, in the original map
	vec2 outSlope = clamp(srcSlope * jac, vec2(-1.0), vec2(1.0));   // row vector times J = J^T applied to it
	return vec4(outSlope * 0.5 + 0.5, texel.z, texel.w);
}
]]

------------------------------------------------------------------------------------------------------------------------
-- Vertex / fragment entry points
------------------------------------------------------------------------------------------------------------------------

-- Pass-through vertex shader (the quad is already in clip space).
Shader.vertex = [[
#version 120
void main() {
	gl_Position = gl_Vertex;
	gl_TexCoord[0] = gl_MultiTexCoord0;
}
]]

-- Fragment entry: output position of the texel -> gatherTaps, scaled by the patch mask weight.
Shader.mainGL = [[
// 1 everywhere unless maskInfo describes a patch disc: 1 inside the solid radius, fading to 0 at the outer radius.
float maskWeight(vec2 outPos) {
	if (maskInfo.w <= 0.0) {
		return 1.0;
	}
	return 1.0 - smooth01((length(outPos - maskInfo.xy) - maskInfo.z) / (maskInfo.w - maskInfo.z));
}

void main() {
	vec2 uv = gl_TexCoord[0].xy;
	vec2 outPos = outInfo.xy + uv * outInfo.zw;
	float maskAmount = maskWeight(outPos);
	if (maskMode.x > 0.5) {
		// clear mode: only the mask weight goes into alpha
		gl_FragColor = vec4(0.0, 0.0, 0.0, maskAmount);
	} else {
		gl_FragColor = gatherTaps(outPos) * maskAmount;
	}
}
]]

-- Fragment entry of the normals pass. The map's detail normals (rgb = tangent-space normal, a = how much of it replaces
-- the engine's own normal) are 1 texel per elmo and carry the terrain's slope: mirrored at a fold of the terrain they
-- flip the slope within a single texel, a razor-sharp line that the rounded heightmap (services/crease.lua) no longer
-- has. Near a fold the normal is therefore rebuilt as
--   result = wideMean + detail
-- wideMean = the mean of the transformed normal over half the zone width: the slope field with the fold rounded off;
-- detail = the fine detail of the tap, computed in the ORIGINAL map (texel minus the mean of the texels around it, see
-- fetchNormals), where the terrain has no fold, so it is continuous and keeps all the fine texture. Away from a fold
-- wideMean + detail equals the plain normal (same radius), so only the fold itself changes.
-- Fold detector: the blended source position of the texel and of the four texels `creaseInfo.x` away along x and z; an
-- affine piece keeps them collinear, a fold / seam / tile edge bends them (bend = 2 * (width - distance to the fold)).
-- Needs #define TRACK_SRC before the gather piece.
Shader.mainNormals = [[
uniform vec4 creaseInfo; // x: width of the fold zone in elmos (0 = no rounding)
uniform vec4 heightInfo; // x: the final height multiplier minus 1 (0 = heights not scaled, the default of an unset uniform)

// gatherTaps and the weighted sum of its source positions.
vec4 gatherTracked(vec2 outPos, out vec2 srcSum) {
	gSrcSum = vec2(0.0);
	vec4 result = gatherTaps(outPos);
	srcSum = gSrcSum;
	return result;
}

// Pattern mean (see patternDir) of the transformed normal around outPos; `center` is the already gathered value there.
vec4 discMean(vec2 outPos, vec4 center, float radius) {
	vec2 ignored;
	vec4 sum = center;
	for (int i = 0; i < 8; i++) {
		vec2 direction = patternDir(i);
		sum += gatherTracked(outPos + direction * (0.5 * radius), ignored);
		sum += 2.0 * gatherTracked(outPos + direction * radius, ignored);
	}
	return sum / 25.0;
}
void main() {
	vec2 uv = gl_TexCoord[0].xy;
	vec2 outPos = outInfo.xy + uv * outInfo.zw;
	vec2 centerSrc;
	vec4 result = gatherTracked(outPos, centerSrc);
	float width = creaseInfo.x;
	// near the map border the neighbours would fall outside the map: no folds are looked for there
	if (width > 0.0 && outPos.x > width && outPos.y > width && outPos.x < mapInfo.x - width && outPos.y < mapInfo.y - width) {
		vec2 srcPlus;
		vec2 srcMinus;
		gatherTracked(outPos + vec2(width, 0.0), srcPlus);
		gatherTracked(outPos - vec2(width, 0.0), srcMinus);
		float bend = length(srcPlus + srcMinus - 2.0 * centerSrc);
		gatherTracked(outPos + vec2(0.0, width), srcPlus);
		gatherTracked(outPos - vec2(0.0, width), srcMinus);
		bend = max(bend, length(srcPlus + srcMinus - 2.0 * centerSrc));
		// 0 beyond 0.9 widths from a fold, 1 within 0.3 widths of it
		float fold = smooth01((bend / width - 0.2) / 1.2);
		if (fold > 0.0) {
			vec2 ignored;
			gDetailOnly = true;
			gDetailRadius = 0.5 * width;
			vec4 detail = gatherTracked(outPos, ignored);
			gDetailOnly = false;
			vec4 wideMean = discMean(outPos, result, 0.5 * width);
			result.rgb = mix(result.rgb, wideMean.rgb + detail.rgb, fold);
		}
	}
	// The final heights were multiplied by m (mr_flatness) after the transform, so every slope is m times its old self:
	// the tilt of the detail normals scales with it, and a negative m (relief turned upside down) flips it. The vertical
	// part is rebuilt from the unit length.
	if (heightInfo.x != 0.0) {
		vec2 tilt = clamp((result.xy * 2.0 - 1.0) * (1.0 + heightInfo.x), vec2(-1.0), vec2(1.0));
		result.xy = tilt * 0.5 + 0.5;
		result.z = sqrt(max(1.0 - dot(tilt, tilt), 0.0)) * 0.5 + 0.5;
	}
	gl_FragColor = result;
}
]]

-- kind: "tiled", "whole" or "normals". Fragment source for gl.CreateShader.
function Shader.fragment(kind)
	local fetch = Shader.fetchTiled
	local entry = Shader.mainGL
	local define = ""
	if kind == "whole" then
		fetch = Shader.fetchWhole
	elseif kind == "normals" then
		fetch = Shader.fetchNormals
		entry = Shader.mainNormals
		define = "#define TRACK_SRC\n"
	end
	return "#version 120\n" .. define .. Shader.head .. fetch .. Shader.gather .. entry
end

return Shader

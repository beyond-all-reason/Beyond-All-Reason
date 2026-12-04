-- wallpaper: reflection into the fundamental triangle of a p4m / p3m1 / p6m mirror lattice.
-- (build = old prims.wallpaper, pack = the wallpaper branch of the old Transform:program, make = old makers.wallpaper,
-- glsl = the old wallLine helper and the kind 7 branch of Shader.gather.)
local Mathx = include("common/mathx.lua")
local Draw = include("common/draw.lua")

local floor, sin, cos, sqrt = math.floor, math.sin, math.cos, math.sqrt
local min, max = math.min, math.max
local pi = math.pi
local push = Mathx.push

-- upper bound on the number of candidate pre-images collected while inverting a chain
local MAX_CANDIDATES = 4096

--------------------------------------------------------------------------------
-- wallpaper: reflect the plane into the fundamental triangle of a mirror-line wallpaper group
--------------------------------------------------------------------------------

local SQ3 = sqrt(3)
-- Mirror lines of the fundamental triangle in units of `size`: { point u, point v, inward normal u, inward normal v }
local WALL_LINES = {
	p4m = { { 0, 0, 0, 1 }, { 1, 0, -1, 0 }, { 0, 0, 0.7071067811865476, -0.7071067811865476 } }, -- (0,0) (1,0) (1,1)
	p3m1 = { { 0, 0, 0, 1 }, { 0, 0, SQ3 / 2, -0.5 }, { 1, 0, -SQ3 / 2, -0.5 } }, -- equilateral (0,0) (1,0) (1/2,s3/2)
	p6m = { { 0, 0, 0, 1 }, { 0, 0, 0.5, -SQ3 / 2 }, { 1, 0, -SQ3 / 2, -0.5 } }, -- 30-60-90 (0,0) (1,0) (3/4,sqrt3/4)
}
-- Centroid of each fundamental triangle in units of `size` (used to identify triangles while enumerating images)
local WALL_CENTROID = { p4m = { 2 / 3, 1 / 3 }, p3m1 = { 0.5, SQ3 / 6 }, p6m = { 1.75 / 3, SQ3 / 12 } }

-- group: "p4m" (square lattice, 45-45-90 triangle), "p3m1" (equilateral triangles), "p6m" (hexagonal, 30-60-90)
-- size: triangle scale in elmos, (ox, oz) its corner, angle its rotation
-- A point is reflected across any triangle edge it lies behind until it sits inside the triangle at (ox, oz):
-- the result is continuous across every seam and the whole map becomes copies of that one triangle of the map.
-- Triangle coordinates are called (u, v): world coordinates relative to the corner, rotated by `angle`,
-- divided by size.
local function build(d, ctx)
	local lines = WALL_LINES[d.group]
	if not lines then
		error("map randomizer transform: unknown wallpaper group '" .. tostring(d.group) .. "'")
	end
	local size = d.size
	local originX = d.ox
	local originZ = d.oz
	local cosAngle = cos(d.angle or 0)
	local sinAngle = sin(d.angle or 0)
	local centroid = WALL_CENTROID[d.group]
	local mapWidth = ctx.W
	local mapHeight = ctx.H
	local pad = max(mapWidth, mapHeight)

	-- World position -> triangle coordinates (u, v).
	local function toLocal(x, z)
		local relX = x - originX
		local relZ = z - originZ
		return (relX * cosAngle + relZ * sinAngle) / size, (-relX * sinAngle + relZ * cosAngle) / size
	end

	-- Triangle coordinates (u, v) -> world position.
	local function toWorld(u, v)
		u = u * size
		v = v * size
		return originX + u * cosAngle - v * sinAngle, originZ + u * sinAngle + v * cosAngle
	end

	-- Reflects (u, v) across every mirror line it lies behind, repeatedly, until it is inside the triangle.
	-- Same pass limit and tolerance as the shader, so both sides fold identically.
	local function fold(u, v)
		for _ = 1, 128 do
			local moved = false
			for k = 1, 3 do
				local line = lines[k]
				local signedDist = (u - line[1]) * line[3] + (v - line[2]) * line[4]
				if signedDist < -1e-6 then
					u = u - 2 * signedDist * line[3]
					v = v - 2 * signedDist * line[4]
					moved = true
				end
			end
			if not moved then
				break
			end
		end
		return u, v
	end

	local item = {}

	-- Gather step: fold the position into the fundamental triangle.
	item.f = function(x, z)
		local u, v = toLocal(x, z)
		u, v = fold(u, v)
		local srcX, srcZ = toWorld(u, v)
		return srcX, srcZ, 1
	end

	-- Every image of the query point under the group, found by walking from triangle to triangle through the
	-- mirrors. Each triangle is described by the affine map { m11, m12, m21, m22, tx, tz } taking the fundamental
	-- triangle to it: (u, v) -> (m11 * u + m12 * v + tx, m21 * u + m22 * v + tz).
	item.cand = function(x, z, candidates)
		local queryU, queryV = toLocal(x, z)
		for k = 1, 3 do
			local line = lines[k]
			if (queryU - line[1]) * line[3] + (queryV - line[2]) * line[4] < -1e-6 then
				return -- the fold never produces points outside the fundamental triangle
			end
		end

		-- Returns a string key for the triangle (its rounded centroid), and the centroid itself.
		local function triangleKey(affine)
			local centroidX = affine.m11 * centroid[1] + affine.m12 * centroid[2] + affine.tx
			local centroidZ = affine.m21 * centroid[1] + affine.m22 * centroid[2] + affine.tz
			return floor(centroidX * 1000 + 0.5) .. "," .. floor(centroidZ * 1000 + 0.5), centroidX, centroidZ
		end

		local queue = { { m11 = 1, m12 = 0, m21 = 0, m22 = 1, tx = 0, tz = 0 } }
		local seen = {}
		seen[(triangleKey(queue[1]))] = true
		local head = 1
		-- triangles whose centroid is far outside the (padded) map cannot hold candidates and are not expanded
		local minX = -pad - size
		local maxX = mapWidth + pad + size
		local minZ = -pad - size
		local maxZ = mapHeight + pad + size
		while head <= #queue and #candidates < MAX_CANDIDATES do
			local affine = queue[head]
			head = head + 1
			local imageU = affine.m11 * queryU + affine.m12 * queryV + affine.tx
			local imageV = affine.m21 * queryU + affine.m22 * queryV + affine.tz
			local candX, candZ = toWorld(imageU, imageV)
			push(candidates, candX, candZ)
			for k = 1, 3 do
				local line = lines[k]
				local normalU = line[3]
				local normalV = line[4]
				-- neighbour = affine o reflect(line k): linear part R = I - 2 n n^T, translation 2 (n.P) n
				local refl11 = 1 - 2 * normalU * normalU
				local refl12 = -2 * normalU * normalV
				local refl22 = 1 - 2 * normalV * normalV
				local lineOffset = 2 * (normalU * line[1] + normalV * line[2])
				local neighbour = {
					m11 = affine.m11 * refl11 + affine.m12 * refl12,
					m12 = affine.m11 * refl12 + affine.m12 * refl22,
					m21 = affine.m21 * refl11 + affine.m22 * refl12,
					m22 = affine.m21 * refl12 + affine.m22 * refl22,
					tx = affine.m11 * lineOffset * normalU + affine.m12 * lineOffset * normalV + affine.tx,
					tz = affine.m21 * lineOffset * normalU + affine.m22 * lineOffset * normalV + affine.tz,
				}
				local neighbourKey, centroidX, centroidZ = triangleKey(neighbour)
				if not seen[neighbourKey] then
					seen[neighbourKey] = true
					local worldX, worldZ = toWorld(centroidX, centroidZ)
					if worldX >= minX and worldX <= maxX and worldZ >= minZ and worldZ <= maxZ then
						queue[#queue + 1] = neighbour
					end
				end
			end
		end
	end

	return item
end

--------------------------------------------------------------------------------
-- shader program packing
--------------------------------------------------------------------------------

local WALL_CODE = { p4m = 1, p3m1 = 2, p6m = 3 }

local function pack(desc, node, slot)
	local angle = desc.angle or 0
	slot[2] = { desc.ox, desc.oz, cos(angle), sin(angle) }
	slot[3] = { desc.size, WALL_CODE[desc.group], 0, 0 }
end

local function describe(desc)
	return string.format("wallpaper(%s s=%.0f)", desc.group, desc.size)
end

--------------------------------------------------------------------------------
-- descriptor maker
--------------------------------------------------------------------------------

-- Mirror-line kaleidoscope lattices: the fundamental triangle is the only part of the map that is shown (repeated), so
-- it is made large and kept completely inside the map, away from the border strip.
-- Vertices are in unit size: p4m is a 45-45-90 triangle, p3m1 an equilateral one (0.866... = sqrt(3) / 2), p6m a
-- 30-60-90 one (0.433... = sqrt(3) / 4).
local WALL_VERTS = {
	p4m = { { 0, 0 }, { 1, 0 }, { 1, 1 } },
	p3m1 = { { 0, 0 }, { 1, 0 }, { 0.5, 0.8660254037844386 } },
	p6m = { { 0, 0 }, { 1, 0 }, { 0.75, 0.4330127018922193 } },
}

-- Draws (5): group, angle, size, offset x, offset z (the offsets are used when the triangle fits, else the middle).
local function make(take, mapWidth, mapHeight)
	local groupDraw, angleDraw, sizeDraw, offsetXDraw, offsetZDraw = take(), take(), take(), take(), take()
	local group = Draw.pick(groupDraw, { "p4m", "p3m1", "p6m" })
	local angle = Draw.range(angleDraw, 0, 2 * pi)
	local size = Draw.range(sizeDraw, 0.35, 0.6) * min(mapWidth, mapHeight)
	local cosAngle, sinAngle = math.cos(angle), math.sin(angle)
	local margin = 0.05 -- the triangle must stay at least 5% of the map size away from every edge

	-- Shrink the triangle (by 10% per round, at most 12 times) until some offset places it fully inside the margin.
	-- The offset range for each axis is [offsetMin, offsetMax]; the triangle fits when both ranges are non-empty.
	local offsetMin, offsetMax
	for _ = 1, 12 do
		-- bounding box of the rotated, scaled triangle
		local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
		for _, vertex in ipairs(WALL_VERTS[group]) do
			local vertX = (vertex[1] * cosAngle - vertex[2] * sinAngle) * size
			local vertZ = (vertex[1] * sinAngle + vertex[2] * cosAngle) * size
			minX = min(minX, vertX)
			maxX = math.max(maxX, vertX)
			minZ = min(minZ, vertZ)
			maxZ = math.max(maxZ, vertZ)
		end
		offsetMin = { margin * mapWidth - minX, margin * mapHeight - minZ }
		offsetMax = { (1 - margin) * mapWidth - maxX, (1 - margin) * mapHeight - maxZ }
		if offsetMin[1] <= offsetMax[1] and offsetMin[2] <= offsetMax[2] then
			break
		end
		size = size * 0.9
	end

	-- pick a random offset in the valid range (or the middle of the inverted range if it never fitted)
	local offsetX = offsetMin[1] <= offsetMax[1] and Draw.range(offsetXDraw, offsetMin[1], offsetMax[1])
		or (offsetMin[1] + offsetMax[1]) / 2
	local offsetZ = offsetMin[2] <= offsetMax[2] and Draw.range(offsetZDraw, offsetMin[2], offsetMax[2])
		or (offsetMin[2] + offsetMax[2]) / 2
	return { kind = "wallpaper", group = group, size = size, ox = offsetX, oz = offsetZ, angle = angle }
end

--------------------------------------------------------------------------------
-- GLSL
--------------------------------------------------------------------------------

local glsl = {
	helpers = [==[
// Wallpaper mirror lines of the fundamental triangle of wallpaper group `group` (1 = p4m, 2 = p3m1, 3 = p6m);
// lineIdx 0..2 picks the line. Result: (point x, point z, inward normal x, inward normal z), see transform.lua.
vec4 wallLine(float group, int lineIdx) {
	if (group < 1.5) {
		if (lineIdx == 0) return vec4(0.0, 0.0, 0.0, 1.0);
		if (lineIdx == 1) return vec4(1.0, 0.0, -1.0, 0.0);
		return vec4(0.0, 0.0, 0.7071067811865476, -0.7071067811865476);
	}
	if (group < 2.5) {
		if (lineIdx == 0) return vec4(0.0, 0.0, 0.0, 1.0);
		if (lineIdx == 1) return vec4(0.0, 0.0, 0.8660254037844386, -0.5);
		return vec4(1.0, 0.0, -0.8660254037844386, -0.5);
	}
	if (lineIdx == 0) return vec4(0.0, 0.0, 0.0, 1.0);
	if (lineIdx == 1) return vec4(0.0, 0.0, 0.5, -0.8660254037844386);
	return vec4(1.0, 0.0, -0.8660254037844386, -0.5);
}
]==],
	branch = [==[
					// wallpaper: fold the plane into the fundamental triangle of a wallpaper group by repeatedly
					// mirroring across its three lines (in a frame rotated and scaled by cellScale)
					vec2 frameOrigin = vec2(prog[base + 4], prog[base + 5]);
					float frameCos = prog[base + 6];
					float frameSin = prog[base + 7];
					float cellScale = prog[base + 8];
					float group = prog[base + 9];
					vec2 relPos = curPos - frameOrigin;
					// position in triangle space (one cell = 1 unit)
					vec2 triPos = vec2(relPos.x * frameCos + relPos.y * frameSin,
						-relPos.x * frameSin + relPos.y * frameCos) / cellScale;
					mat2 foldJac = mat2(1.0);   // accumulated reflections
					for (int foldPass = 0; foldPass < 128; foldPass++) {
						bool moved = false;
						for (int lineIdx = 0; lineIdx < 3; lineIdx++) {
							vec4 mirrorLine = wallLine(group, lineIdx);   // (point x, point z, normal x, normal z)
							float distToLine = (triPos.x - mirrorLine.x) * mirrorLine.z
								+ (triPos.y - mirrorLine.y) * mirrorLine.w;
							if (distToLine < -1e-6) {
								triPos -= 2.0 * distToLine * mirrorLine.zw;
								foldJac = matFromRows(
									1.0 - 2.0 * mirrorLine.z * mirrorLine.z, -2.0 * mirrorLine.z * mirrorLine.w,
									-2.0 * mirrorLine.z * mirrorLine.w, 1.0 - 2.0 * mirrorLine.w * mirrorLine.w
								) * foldJac;
								moved = true;
							}
						}
						if (!moved) {
							break;
						}
					}
					triPos *= cellScale;
					posA = frameOrigin + vec2(triPos.x * frameCos - triPos.y * frameSin,
						triPos.x * frameSin + triPos.y * frameCos);
					jacA = matFromRows(frameCos, -frameSin, frameSin, frameCos) * foldJac
						* matFromRows(frameCos, frameSin, -frameSin, frameCos);
					blendA = 1.0;
]==],
}

return {
	name = "wallpaper",
	kindId = 7,
	draws = 5,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = glsl,
}

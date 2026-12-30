-- nfold: n-sector kaleidoscope around a centre (optionally mirrored; twist, radial rings, narrow wedge).
--   srcX, srcZ  a position in the ORIGINAL map that an output position reads from
--   outX, outZ  a position in the transformed (output) map
--   x, z        a position with no particular source/output meaning (e.g. between two chain steps)
local Mathx = include("common/mathx.lua")
local Draw = include("common/draw.lua")

local floor, sin, cos, sqrt, pi = math.floor, math.sin, math.cos, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan
local min, max = math.min, math.max
local TWO_PI = 2 * pi

local smooth = Mathx.smooth
local push = Mathx.push
local mirrorAxis = Mathx.mirrorAxis

--------------------------------------------------------------------------------
-- nfold (kaleidoscope)
--------------------------------------------------------------------------------

-- Extra parameters (all optional, defaults give the plain kaleidoscope):
--   twist       radians of extra rotation per elmo of radius, applied before folding (swirl)
--   ring        radial period in elmos: the radius is folded too (concentric echoes); ringMirror = ping-pong
--   wedge       0..1: the source wedge is `wedge` times the sector width, stretched to fill the sector
-- d: descriptor (cx, cz centre; n sectors; phase; mirror; band; twist; ring; ringMirror; wedge)
local function build(d, ctx)
	local centerX = d.cx
	local centerZ = d.cz
	local sectorCount = d.n
	local sectorAngle = TWO_PI / sectorCount
	local phase = d.phase or 0
	local mirror = d.mirror and true or false
	local bandWidth = d.band or 0
	local twist = d.twist or 0
	local ring = d.ring or 0
	local ringMirror = d.ringMirror and true or false
	local wedge = d.wedge or 1
	local far = 3 * max(ctx.W, ctx.H)

	-- Folds the radius into one ring period (identity when rings are off).
	local function ringFold(radius)
		if ring <= 0 then
			return radius
		elseif ringMirror then
			return mirrorAxis(radius, ring)
		end
		return radius % ring
	end

	-- Position inside sector `sectorIndex` that corresponds to angle `theta` (measured from phase) and radius.
	local function mapSector(sectorIndex, theta, radius)
		local angleInSector = theta - sectorIndex * sectorAngle
		if mirror and (sectorIndex % sectorCount) % 2 == 1 then
			angleInSector = sectorAngle - angleInSector
		end
		local srcAngle = phase + wedge * angleInSector
		local srcRadius = ringFold(radius)
		return centerX + srcRadius * cos(srcAngle), centerZ + srcRadius * sin(srcAngle)
	end

	local item = {}

	-- Gather step: finds the sector of (x, z) and maps into it; near a sector border also taps the neighbour sector.
	item.f = function(x, z)
		local deltaX = x - centerX
		local deltaZ = z - centerZ
		local radius = sqrt(deltaX * deltaX + deltaZ * deltaZ)
		if radius < 1e-6 then
			return x, z, 0
		end
		local theta = (atan2(deltaZ, deltaX) - phase + twist * radius) % TWO_PI
		local sectorIndex = floor(theta / sectorAngle)
		local sectorFraction = theta / sectorAngle - sectorIndex
		local tapAX, tapAZ = mapSector(sectorIndex, theta, radius)
		if bandWidth <= 0 then
			return tapAX, tapAZ, 1
		end
		-- arc length to the lower and upper sector borders
		local distToLower = sectorFraction * sectorAngle * radius
		local distToUpper = (1 - sectorFraction) * sectorAngle * radius
		local otherIndex
		local borderDist
		if distToLower < bandWidth then
			otherIndex = sectorIndex - 1
			borderDist = distToLower
		elseif distToUpper < bandWidth then
			otherIndex = sectorIndex + 1
			borderDist = distToUpper
		else
			return tapAX, tapAZ, 1
		end
		local otherWeight = smooth((bandWidth - borderDist) / (2 * bandWidth))
		local tapBX, tapBZ = mapSector(otherIndex, theta, radius)
		return tapAX, tapAZ, 1 - otherWeight, tapBX, tapBZ
	end

	-- Candidate pre-images of (x, z): one per sector (and per ring repeat when rings are on).
	item.cand = function(x, z, candidates)
		local deltaX = x - centerX
		local deltaZ = z - centerZ
		local queryRadius = sqrt(deltaX * deltaX + deltaZ * deltaZ)
		-- output angle inside the sector: phase + wedge * angleInSector
		local angleFromPhase = (atan2(deltaZ, deltaX) - phase) % TWO_PI
		local queryAngleInSector = angleFromPhase / wedge
		if queryAngleInSector > sectorAngle + 1e-9 then
			return -- the narrow wedge never produces this angle
		end
		local radii = { queryRadius }
		if ring > 0 then
			radii = {}
			if queryRadius <= ring + 1e-9 then
				for i = 0, min(200, floor(far / ring)) do
					if ringMirror and i % 2 == 1 then
						radii[#radii + 1] = i * ring + (ring - queryRadius)
					else
						radii[#radii + 1] = i * ring + queryRadius
					end
				end
			end
		end
		for _, radius in ipairs(radii) do
			for sectorIndex = 0, sectorCount - 1 do
				local angleInSector = queryAngleInSector
				if mirror and sectorIndex % 2 == 1 then
					angleInSector = sectorAngle - queryAngleInSector
				end
				-- angle in twisted space, then undo the twist (it depends on the pre-image radius)
				local angle = phase + sectorIndex * sectorAngle + angleInSector - twist * radius
				push(candidates, centerX + radius * cos(angle), centerZ + radius * sin(angle))
			end
		end
	end

	return item
end

-- Shader program slots 2..4 (slot 5 is unused by nfold).
local function pack(desc, node, slot)
	slot[2] = { desc.cx, desc.cz, desc.n, desc.phase or 0 }
	slot[3] = { desc.mirror and 1 or 0, desc.band or 0, desc.twist or 0, desc.wedge or 1 }
	slot[4] = { desc.ring or 0, desc.ringMirror and 1 or 0, 0, 0 }
end

local function describe(desc)
	return string.format(
		"nfold(n=%d%s%s%s%s)",
		desc.n,
		desc.mirror and ",mirror" or "",
		desc.twist and string.format(",twist=%.2f", desc.twist * 1000) or "",
		desc.ring and string.format(",ring=%.0f%s", desc.ring, desc.ringMirror and "m" or "") or "",
		desc.wedge and string.format(",wedge=%.2f", desc.wedge) or ""
	)
end

-- N-fold kaleidoscope around a point near the map centre, optionally mirrored, swirled, wedged or ringed.
-- Draws (13): fold count, mirror, centre x, centre z, phase, then for each extra its chance and its values
-- (twist: chance, sign, size; wedge: chance, size; ring: chance, size, mirror).
local function make(take, mapWidth, mapHeight, bandWidth)
	local countDraw, mirrorDraw, centerXDraw, centerZDraw, phaseDraw = take(), take(), take(), take(), take()
	local twistChance, twistSign, twistSize = take(), take(), take()
	local wedgeChance, wedgeSize = take(), take()
	local ringChance, ringSize, ringMirrorDraw = take(), take(), take()
	local foldCount = Draw.pick(countDraw, { 3, 4, 5, 6, 8 })
	local desc = {
		kind = "nfold",
		n = foldCount,
		-- mirrored (dihedral) folds only make sense for an even count
		mirror = (foldCount % 2 == 0) and Draw.chance(mirrorDraw, 0.5),
		cx = mapWidth * 0.5 + Draw.range(centerXDraw, -0.1, 0.1) * mapWidth,
		cz = mapHeight * 0.5 + Draw.range(centerZDraw, -0.1, 0.1) * mapHeight,
		phase = Draw.range(phaseDraw, 0, 2 * pi),
		band = bandWidth,
	}
	-- extras: swirl (angle per elmo of radius), narrow source wedge, concentric echoes of the centre disc.
	-- Twist is limited so the swirl turns by at most ~0.5 rad out to half the map, the wedge to a mild squeeze.
	if Draw.chance(twistChance, 0.35) then
		desc.twist = (Draw.chance(twistSign, 0.5) and 1 or -1) * Draw.range(twistSize, 0.15, 0.5) / (0.5 * min(mapWidth, mapHeight))
	end
	if Draw.chance(wedgeChance, 0.3) then
		desc.wedge = Draw.range(wedgeSize, 0.7, 0.95)
	end
	if Draw.chance(ringChance, 0.2) then
		desc.ring = Draw.range(ringSize, 0.2, 0.4) * min(mapWidth, mapHeight)
		desc.ringMirror = Draw.chance(ringMirrorDraw, 0.5)
	end
	return desc
end

local glslHelpers = [==[
// Radial fold of the nfold ring option: wraps the radius into [0, ring), mirrored on every second ring if
// ringMirror is set; slope = d foldedRadius / d radius.
float ringFold(float radius, float ring, float ringMirror, out float slope) {
	slope = 1.0;
	if (ring <= 0.0) {
		return radius;
	}
	if (ringMirror > 0.5) {
		float wrapped = mod(radius, 2.0 * ring);
		if (wrapped > ring) {
			slope = -1.0;
			return 2.0 * ring - wrapped;
		}
		return wrapped;
	}
	return mod(radius, ring);
}

// nfold: position (in the original map) of the image of the polar point (theta, radius) in sector `sector`.
// sectorAngle = 2 pi / sectorCount; the sector is optionally mirrored (mirrorFlag) and its angular extent scaled by
// `wedge`; `ring` / `ringMirror` fold the radius.
vec2 sectorMap(
	float sector, float theta, float radius, vec2 center, float sectorAngle, float phase,
	float mirrorFlag, float wedge, float ring, float ringMirror, float sectorCount
) {
	float angleInSector = theta - sector * sectorAngle;
	if (mirrorFlag > 0.5 && mod(mod(sector, sectorCount), 2.0) > 0.5) {
		angleInSector = sectorAngle - angleInSector;
	}
	float srcAngle = phase + wedge * angleInSector;
	float unusedSlope;
	float foldedRadius = ringFold(radius, ring, ringMirror, unusedSlope);
	return center + foldedRadius * vec2(cos(srcAngle), sin(srcAngle));
}

// nfold: Jacobian d(srcPos) / d(outPos) of sectorMap. rawTheta is the polar angle of the output point before the
// twist is applied; twist is the spiral term (theta = rawTheta - phase + twist * radius).
mat2 sectorJac(
	float sector, float theta, float radius, float rawTheta, float sectorAngle, float phase,
	float mirrorFlag, float wedge, float twist, float ring, float ringMirror, float sectorCount
) {
	float flipSign = 1.0;
	float angleInSector = theta - sector * sectorAngle;
	if (mirrorFlag > 0.5 && mod(mod(sector, sectorCount), 2.0) > 0.5) {
		angleInSector = sectorAngle - angleInSector;
		flipSign = -1.0;
	}
	float srcAngle = phase + wedge * angleInSector;
	float radialSlope;
	float foldedRadius = ringFold(radius, ring, ringMirror, radialSlope);
	vec2 srcRadialDir = vec2(cos(srcAngle), sin(srcAngle));
	vec2 srcTangentDir = vec2(-srcRadialDir.y, srcRadialDir.x);
	// how srcPos moves for a unit step of the output point along / across its own radial direction
	vec2 srcPerRadial = radialSlope * srcRadialDir + foldedRadius * flipSign * wedge * twist * srcTangentDir;
	vec2 srcPerTangent = (foldedRadius * flipSign * wedge / radius) * srcTangentDir;
	vec2 outRadialDir = vec2(cos(rawTheta), sin(rawTheta));
	vec2 outTangentDir = vec2(-outRadialDir.y, outRadialDir.x);
	return matFromRows(
		srcPerRadial.x * outRadialDir.x + srcPerTangent.x * outTangentDir.x,
		srcPerRadial.x * outRadialDir.y + srcPerTangent.x * outTangentDir.y,
		srcPerRadial.y * outRadialDir.x + srcPerTangent.y * outTangentDir.x,
		srcPerRadial.y * outRadialDir.y + srcPerTangent.y * outTangentDir.y
	);
}
]==]

local glslBranch = [==[
					// nfold: fold the plane into sectorCount sectors around a centre (kaleidoscope), with optional
					// mirroring, spiral twist, wedge scaling, radial ring folding and soft sector borders
					vec2 center = vec2(prog[base + 4], prog[base + 5]);
					float sectorCount = prog[base + 6];
					float phase = prog[base + 7];
					float mirrorFlag = prog[base + 8];
					float seamBand = prog[base + 9];
					float twist = prog[base + 10];
					float wedge = prog[base + 11];
					float ring = prog[base + 12];
					float ringMirror = prog[base + 13];
					float sectorAngle = TWO_PI / sectorCount;
					vec2 toCenter = curPos - center;
					float radius = length(toCenter);
					if (radius >= 1e-6) {
						float rawTheta = atan(toCenter.y, toCenter.x);
						float theta = mod(rawTheta - phase + twist * radius, TWO_PI);
						float sector = floor(theta / sectorAngle);
						float sectorFrac = theta / sectorAngle - sector;   // 0..1 across the sector
						posA = sectorMap(sector, theta, radius, center, sectorAngle, phase,
							mirrorFlag, wedge, ring, ringMirror, sectorCount);
						jacA = sectorJac(sector, theta, radius, rawTheta, sectorAngle, phase,
							mirrorFlag, wedge, twist, ring, ringMirror, sectorCount);
						blendA = 1.0;
						if (seamBand > 0.0) {
							// near a sector border blend with the neighbouring sector
							float distToLowerEdge = sectorFrac * sectorAngle * radius;
							float distToUpperEdge = (1.0 - sectorFrac) * sectorAngle * radius;
							if (distToLowerEdge < seamBand) {
								blendA = 1.0 - smooth01((seamBand - distToLowerEdge) / (2.0 * seamBand));
								posB = sectorMap(sector - 1.0, theta, radius, center, sectorAngle, phase,
									mirrorFlag, wedge, ring, ringMirror, sectorCount);
								jacB = sectorJac(sector - 1.0, theta, radius, rawTheta, sectorAngle, phase,
									mirrorFlag, wedge, twist, ring, ringMirror, sectorCount);
							} else if (distToUpperEdge < seamBand) {
								blendA = 1.0 - smooth01((seamBand - distToUpperEdge) / (2.0 * seamBand));
								posB = sectorMap(sector + 1.0, theta, radius, center, sectorAngle, phase,
									mirrorFlag, wedge, ring, ringMirror, sectorCount);
								jacB = sectorJac(sector + 1.0, theta, radius, rawTheta, sectorAngle, phase,
									mirrorFlag, wedge, twist, ring, ringMirror, sectorCount);
							}
						}
					}
]==]

return {
	name = "nfold",
	kindId = 2,
	draws = 13,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = { helpers = glslHelpers, branch = glslBranch },
}

-- What the "reflect" and "rotate" transforms share: both fold the plane along a (possibly wavy) line, reflect by
-- mirroring across it, rotate by turning about a centre. One builder, one program packing, one description.
--   srcX, srcZ  a position in the ORIGINAL map, outX, outZ a position in the transformed map, x, z = either.
local Mathx = include("common/mathx.lua")

local cos, sin, pi = math.cos, math.sin, math.pi
local unitVector = Mathx.unitVector
local seamWeight = Mathx.seamWeight
local wave = Mathx.wave
local push = Mathx.push

local Fold = {}

-- Builds a "reflect" or "rotate" step: everything on the remapped side of a line is mirrored across it
-- (or rotated about a centre), optionally cross-faded over a band and with a wavy line.
-- d: descriptor (px, pz point on the line; angle of the line; source side; band; wave; rot, cx, cz for rotate)
-- ctx: build context; ctx.always makes the fold apply everywhere (inside select branches)
-- Returns: item { f, cand } (see chain.lua)
function Fold.build(d, ctx)
	local lineX = d.px
	local lineZ = d.pz
	local tangentX, tangentZ = unitVector(d.angle)
	local normalX = -tangentZ
	local normalZ = tangentX
	local sign = d.source or 1
	local bandWidth = d.band or 0
	local waveParams = d.wave
	local isRotate = d.kind == "rotate"
	-- inside a select branch the fold applies everywhere: the mask already decided where the branch is used,
	-- and a second side test would make a fold on the "wrong" side do nothing at all
	local always = ctx and ctx.always
	local centerX, centerZ, cosRot, sinRot
	if isRotate then
		centerX = d.cx or lineX
		centerZ = d.cz or lineZ
		local rotAngle = d.rot or pi
		cosRot = cos(rotAngle)
		sinRot = sin(rotAngle)
	end

	local item = {}

	-- Gather step: returns the folded position and its weight (0 = untouched, 1 = fully folded).
	item.f = function(x, z)
		local relX = x - lineX
		local relZ = z - lineZ
		local signedDist = relX * normalX + relZ * normalZ
		if waveParams then
			signedDist = signedDist - wave(relX * tangentX + relZ * tangentZ, waveParams)
		end
		local weight = always and 1 or seamWeight(signedDist * sign, bandWidth)
		if weight <= 0 then
			return x, z, 0
		end
		if isRotate then
			local offX = x - centerX
			local offZ = z - centerZ
			return centerX + offX * cosRot - offZ * sinRot, centerZ + offX * sinRot + offZ * cosRot, weight
		end
		return x - 2 * signedDist * normalX, z - 2 * signedDist * normalZ, weight
	end

	-- Candidate pre-image of (x, z): the reflection (or inverse rotation) of the point.
	item.cand = function(x, z, candidates)
		if isRotate then
			local offX = x - centerX
			local offZ = z - centerZ
			push(candidates, centerX + offX * cosRot + offZ * sinRot, centerZ - offX * sinRot + offZ * cosRot)
		else
			local relX = x - lineX
			local relZ = z - lineZ
			local signedDist = relX * normalX + relZ * normalZ
			if waveParams then
				signedDist = signedDist - wave(relX * tangentX + relZ * tangentZ, waveParams)
			end
			push(candidates, x - 2 * signedDist * normalX, z - 2 * signedDist * normalZ)
		end
	end

	return item
end

-- Fills slot[2]..slot[5] (4 numbers each) of the shader program for a "reflect" or "rotate" node.
-- desc: descriptor; node: chain node (node.always = fold applies everywhere); slot: table of 5 slots {0, 0, 0, 0}.
function Fold.pack(desc, node, slot)
	local tangentX, tangentZ = unitVector(desc.angle)
	local isRotate = desc.kind == "rotate"
	local rotAngle = desc.rot or pi
	slot[2] = { desc.px, desc.pz, tangentX, tangentZ }
	slot[3] = { desc.source or 1, desc.band or 0, isRotate and 1 or 0, node.always and 1 or 0 }
	if isRotate then
		slot[4] = { desc.cx or desc.px, desc.cz or desc.pz, cos(rotAngle), sin(rotAngle) }
	end
	if desc.wave then
		slot[5] = { desc.wave.amp, desc.wave.freq, desc.wave.phase, 1 }
	end
end

-- One-line text of a "reflect" or "rotate" descriptor, e.g. "reflect(45 deg)[closing vertical]".
function Fold.describe(desc)
	return desc.kind
		.. string.format("(%.0f deg)", (desc.angle or 0) * 180 / pi)
		.. (desc.closing and ("[closing " .. desc.closing .. "]") or "")
end

return Fold

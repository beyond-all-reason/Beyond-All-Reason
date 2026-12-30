-- Small math helpers shared by the transform files (pure functions, no state).
--   srcX, srcZ  a position in the ORIGINAL map, outX, outZ a position in the transformed map, x, z = either.
local sin, cos, pi = math.sin, math.cos, math.pi

local Mathx = {}

-- Smoothstep: 0 for t <= 0, 1 for t >= 1, an S-shaped curve in between.
function Mathx.smooth(t)
	if t <= 0 then
		return 0
	elseif t >= 1 then
		return 1
	end
	return t * t * (3 - 2 * t)
end

-- signedDist is a signed distance to the seam, negative on the side that gets remapped.
-- Returns the weight of the remapped branch: 1 beyond -bandWidth, 0 beyond +bandWidth, 0.5 on the seam.
function Mathx.seamWeight(signedDist, bandWidth)
	if bandWidth <= 0 then
		return signedDist < 0 and 1 or 0
	end
	return Mathx.smooth((bandWidth - signedDist) / (2 * bandWidth))
end

-- Wavy offset along a line: a sum of three sine/cosine harmonics of the position t along the line.
-- waveParams = { amp, freq, phase }. Returns the offset perpendicular to the line.
function Mathx.wave(t, waveParams)
	local freq = waveParams.freq
	local phase = waveParams.phase
	return waveParams.amp
		* (
			0.5 * sin(t * freq + phase)
			+ 0.25 * sin(t * freq * 3 + phase * 0.5)
			+ 0.25 * cos(t * freq * 5 + phase * 1.5)
		)
end

-- Appends the point (x, z) to the candidate list.
function Mathx.push(candidates, x, z)
	candidates[#candidates + 1] = { x, z }
end

-- Ping-pong reflection of u into [0, size]: used for tile cells, radial rings and for positions outside the map.
function Mathx.mirrorAxis(u, size)
	local folded = u % (2 * size)
	if folded > size then
		return 2 * size - folded
	end
	return folded
end

-- A step's out-of-bounds rule on one axis: a position u outside [0, size] is brought back in, by mirroring it
-- ("mirror": reflection onto the edge, the map is mirrored endlessly) or by wrapping it ("repeat": same orientation, the
-- map is tiled endlessly). A position inside is returned as it is.
function Mathx.edgeFold(u, size, mode)
	if u >= 0 and u <= size then
		return u
	end
	if mode == "repeat" then
		return u % size
	end
	return Mathx.mirrorAxis(u, size)
end

-- Exact unit vector (cos, sin) for the axis-aligned angles so axial symmetry has no rounding error.
function Mathx.unitVector(angle)
	if angle == 0 then
		return 1, 0
	elseif angle == pi / 2 then
		return 0, 1
	elseif angle == pi then
		return -1, 0
	end
	return cos(angle), sin(angle)
end

return Mathx

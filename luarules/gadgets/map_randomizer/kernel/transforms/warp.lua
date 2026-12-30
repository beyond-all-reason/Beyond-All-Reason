-- warp: smooth sine domain warp.
local Mathx = include("common/mathx.lua")
local Draw = include("common/draw.lua")

local pi = math.pi
local min = math.min
local wave = Mathx.wave
local push = Mathx.push

-- Smooth sine domain warp: x is displaced by a wave of z and z by a wave of x.
-- d: descriptor (amp, freq, p1 and p2 = phases of the x and z displacement)
local function build(d)
	local waveX = { amp = d.amp, freq = d.freq, phase = d.p1 }
	local waveZ = { amp = d.amp, freq = d.freq, phase = d.p2 }

	local item = {}

	item.f = function(x, z)
		return x + wave(z, waveX), z + wave(x, waveZ), 1
	end

	-- the generator keeps amp * freq small enough for this to be a contraction
	-- (fixed-point iteration solving x' + wave(z') = x, z' + wave(x') = z)
	item.cand = function(x, z, candidates)
		local candX = x
		local candZ = z
		for _ = 1, 8 do
			candX, candZ = x - wave(candZ, waveX), z - wave(candX, waveZ)
		end
		push(candidates, candX, candZ)
	end

	return item
end

-- Fills slot[2]..slot[5] of the shader program.
local function pack(desc, node, slot)
	slot[2] = { desc.amp, desc.freq, desc.p1, desc.p2 }
end

local function describe(desc)
	return string.format("warp(amp=%.0f)", desc.amp)
end

-- Sinusoidal distortion of the terrain. Draws (4): wavelength, amplitude, phase of each axis' wave.
local function make(take, mapWidth, mapHeight)
	local wavelengthDraw, ampDraw, phaseXDraw, phaseZDraw = take(), take(), take(), take()
	-- Distortion budget: a warp stretches / squeezes the terrain by up to 2.5 * amp * freq (its slope) and shifts it by
	-- up to amp. Both stay small so no detail is lost: at most about 12% stretch and 48 elmos of shift.
	local freq = 2 * pi / (Draw.range(wavelengthDraw, 0.3, 0.8) * min(mapWidth, mapHeight))
	local maxAmp = min(0.12 / (2.5 * freq), 48)
	return {
		kind = "warp",
		amp = Draw.range(ampDraw, 0.3, 1) * maxAmp,
		freq = freq,
		p1 = Draw.range(phaseXDraw, 0, 100), -- random phases of the two axes' waves
		p2 = Draw.range(phaseZDraw, 0, 100),
	}
end

return {
	name = "warp",
	kindId = 4,
	draws = 4,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = {
		helpers = "",
		branch = [==[
					// warp: displace every position by a wave of the other coordinate
					float warpAmp = prog[base + 4];
					float warpFreq = prog[base + 5];
					float phaseForX = prog[base + 6];
					float phaseForZ = prog[base + 7];
					posA = curPos + vec2(waveOffset(curPos.y, warpAmp, warpFreq, phaseForX),
						waveOffset(curPos.x, warpAmp, warpFreq, phaseForZ));
					jacA = matFromRows(1.0, waveSlope(curPos.y, warpAmp, warpFreq, phaseForX),
						waveSlope(curPos.x, warpAmp, warpFreq, phaseForZ), 1.0);
					blendA = 1.0;
]==],
	},
}

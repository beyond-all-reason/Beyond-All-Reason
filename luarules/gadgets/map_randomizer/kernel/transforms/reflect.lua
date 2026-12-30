-- reflect: fold across a line (optionally wavy); everything on the remapped side is mirrored onto the other side.
local Fold = include("common/fold.lua")
local GeometryMake = include("common/geometry_make.lua")
local Draw = include("common/draw.lua")

local pi = math.pi
local min = math.min
local randomLine, copyLine = GeometryMake.randomLine, GeometryMake.copyLine

-- Mirror across a line, sometimes with a wavy (sinusoidal) axis. Draws: the line (5), then wave chance, wavelength,
-- amplitude, phase.
local function make(take, mapWidth, mapHeight, bandWidth)
	local desc = copyLine("reflect", randomLine(take, mapWidth, mapHeight, bandWidth))
	local waveChance, wavelengthDraw, ampDraw, phaseDraw = take(), take(), take(), take()
	if Draw.chance(waveChance, 0.25) then
		-- long wavelength; amplitude capped so the line's slope (about 2.5 * amp * freq) stays under ~15%
		local wavelength = Draw.range(wavelengthDraw, 0.3, 0.7) * min(mapWidth, mapHeight)
		local freq = 2 * pi / wavelength
		desc.wave = {
			amp = Draw.range(ampDraw, 0.3, 1) * min(0.01 * min(mapWidth, mapHeight), 0.15 / (2.5 * freq)),
			freq = freq,
			phase = Draw.range(phaseDraw, 0, 100),
		}
	end
	return desc
end

return {
	name = "reflect",
	kindId = 1,
	draws = GeometryMake.LINE_DRAWS + 4,
	build = Fold.build,
	pack = Fold.pack,
	describe = Fold.describe,
	make = make,
	glsl = {
		helpers = "",
		-- shared with rotate (same kind code)
		branch = [==[
					// reflect / rotate across a (possibly wavy) line: only the side given by sideSign is replaced
					vec2 linePoint = vec2(prog[base + 4], prog[base + 5]);
					vec2 lineDir = vec2(prog[base + 6], prog[base + 7]);
					vec2 lineNormal = vec2(-lineDir.y, lineDir.x);
					float sideSign = prog[base + 8];
					float seamBand = prog[base + 9];
					float isRotate = prog[base + 10];
					float alwaysApply = prog[base + 11];
					vec2 relPos = curPos - linePoint;
					float signedDist = dot(relPos, lineNormal);  // distance to the line, along its normal
					vec2 distGradient = lineNormal;              // d signedDist / d curPos
					if (prog[base + 19] > 0.5) {
						float waveAmp = prog[base + 16];
						float waveFreq = prog[base + 17];
						float wavePhase = prog[base + 18];
						float alongLine = dot(relPos, lineDir);
						signedDist -= waveOffset(alongLine, waveAmp, waveFreq, wavePhase);
						distGradient -= waveSlope(alongLine, waveAmp, waveFreq, wavePhase) * lineDir;
					}
					blendA = seamWeight(signedDist * sideSign, seamBand);
					if (alwaysApply > 0.5) {
						blendA = 1.0;
					}
					if (blendA > 0.0) {
						if (isRotate > 0.5) {
							vec2 rotCenter = vec2(prog[base + 12], prog[base + 13]);
							float rotCos = prog[base + 14];
							float rotSin = prog[base + 15];
							vec2 relCenter = curPos - rotCenter;
							posA = rotCenter + vec2(relCenter.x * rotCos - relCenter.y * rotSin,
								relCenter.x * rotSin + relCenter.y * rotCos);
							jacA = matFromRows(rotCos, -rotSin, rotSin, rotCos);
						} else {
							posA = curPos - 2.0 * signedDist * lineNormal;
							jacA = matFromRows(
								1.0 - 2.0 * lineNormal.x * distGradient.x, -2.0 * lineNormal.x * distGradient.y,
								-2.0 * lineNormal.y * distGradient.x, 1.0 - 2.0 * lineNormal.y * distGradient.y
							);
						}
					}
]==],
	},
}

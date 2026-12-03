-- zoom: similarity transform (scale + rotate + translate).
local Mathx = include("common/mathx.lua")
local Draw = include("common/draw.lua")

local pi = math.pi
local cos, sin = math.cos, math.sin
local push = Mathx.push

-- Similarity transform: the neighbourhood of (cx, cz) is shown scaled by `scale`, rotated by `angle`,
-- and moved to (tx, tz).
-- d: descriptor (cx, cz, tx, tz, scale, angle)
local function build(d)
	local centerX = d.cx
	local centerZ = d.cz
	local targetX = d.tx
	local targetZ = d.tz
	local scale = d.scale
	local cosAngle = cos(d.angle or 0)
	local sinAngle = sin(d.angle or 0)

	local item = {}

	item.f = function(x, z)
		local offX = (x - centerX) / scale
		local offZ = (z - centerZ) / scale
		return targetX + offX * cosAngle - offZ * sinAngle, targetZ + offX * sinAngle + offZ * cosAngle, 1
	end

	item.cand = function(x, z, candidates)
		local offX = x - targetX
		local offZ = z - targetZ
		push(
			candidates,
			centerX + scale * (offX * cosAngle + offZ * sinAngle),
			centerZ + scale * (-offX * sinAngle + offZ * cosAngle)
		)
	end

	return item
end

-- Fills slot[2]..slot[5] of the shader program.
local function pack(desc, node, slot)
	local angle = desc.angle or 0
	slot[2] = { desc.cx, desc.cz, desc.tx, desc.tz }
	slot[3] = { desc.scale, cos(angle), sin(angle), 0 }
end

local function describe(desc)
	return string.format("zoom(x%.2f)", desc.scale)
end

-- Enlarges the map around the centre and looks at a random part of it, optionally rotated.
-- Draws (5): scale, rotated chance, angle, target x, target z.
local function make(take, mapWidth, mapHeight)
	local scaleDraw, rotateChance, angleDraw, targetXDraw, targetZDraw = take(), take(), take(), take(), take()
	local scale = Draw.range(scaleDraw, 1.1, 1.3) -- stronger zooms blur the terrain: it is being enlarged
	return {
		kind = "zoom",
		scale = scale,
		angle = Draw.chance(rotateChance, 0.7) and 0 or Draw.range(angleDraw, -pi / 8, pi / 8),
		cx = mapWidth * 0.5,
		cz = mapHeight * 0.5,
		-- target point: the source position shown at the centre; the visible window of size map / scale stays inside
		tx = Draw.range(targetXDraw, mapWidth / (2 * scale), mapWidth - mapWidth / (2 * scale)),
		tz = Draw.range(targetZDraw, mapHeight / (2 * scale), mapHeight - mapHeight / (2 * scale)),
	}
end

return {
	name = "zoom",
	kindId = 5,
	draws = 5,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = {
		helpers = "",
		branch = [==[
					// zoom (kind 5): scale by 1 / zoomScale around zoomCenter, rotate, move to zoomTarget
					vec2 zoomCenter = vec2(prog[base + 4], prog[base + 5]);
					vec2 zoomTarget = vec2(prog[base + 6], prog[base + 7]);
					float zoomScale = prog[base + 8];
					float zoomCos = prog[base + 9];
					float zoomSin = prog[base + 10];
					vec2 relCenter = (curPos - zoomCenter) / zoomScale;
					posA = zoomTarget + vec2(relCenter.x * zoomCos - relCenter.y * zoomSin,
						relCenter.x * zoomSin + relCenter.y * zoomCos);
					jacA = matFromRows(
						zoomCos / zoomScale, -zoomSin / zoomScale,
						zoomSin / zoomScale, zoomCos / zoomScale
					);
					blendA = 1.0;
]==],
	},
}

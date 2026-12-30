-- Random line helpers shared by the descriptor makers (reflect, rotate and the select mask in core/compose.lua).
-- They take their unit draws (see common/draw.lua) in a fixed order and always take all of them.
local Draw = include("common/draw.lua")

local pi = math.pi

local GeometryMake = {}

-- Number of unit draws randomLine takes.
GeometryMake.LINE_DRAWS = 5

-- Draws a random infinite line near the map centre, used as the axis of reflections, rotations and select masks.
-- Params: take (draw reader), mapWidth, mapHeight, bandWidth (blend width across the line, elmos).
-- Returns: table { px, pz (point on the line), source (+1 / -1: which side is the source), band, angle (radians) }.
function GeometryMake.randomLine(take, mapWidth, mapHeight, bandWidth)
	-- anchor point: up to 12% of the map size away from the centre
	local anchorX = Draw.range(take(), -0.12, 0.12)
	local anchorZ = Draw.range(take(), -0.12, 0.12)
	local sourceDraw = take()
	local axisDraw = take()
	local angleDraw = take() -- the angle of either branch below
	local line = {
		px = mapWidth * 0.5 + anchorX * mapWidth,
		pz = mapHeight * 0.5 + anchorZ * mapHeight,
		source = Draw.chance(sourceDraw, 0.5) and 1 or -1,
		band = bandWidth,
	}
	if Draw.chance(axisDraw, 0.6) then
		-- mostly axis-aligned or diagonal lines: 0, 90, 45 and 135 degrees
		line.angle = Draw.pick(angleDraw, { 0, pi / 2, pi / 4, 3 * pi / 4 })
	else
		line.angle = Draw.range(angleDraw, 0, pi)
	end
	return line
end

-- Params: angle (radians).
-- Returns: unit vector (cos, sin) pointing in that direction.
function GeometryMake.unitVec(angle)
	return math.cos(angle), math.sin(angle)
end

-- Params: kind (string), line (table, e.g. from randomLine).
-- Returns: a new descriptor { kind = kind } with every field of `line` copied into it.
function GeometryMake.copyLine(kind, line)
	local desc = { kind = kind }
	for key, value in pairs(line) do
		desc[key] = value
	end
	return desc
end

return GeometryMake

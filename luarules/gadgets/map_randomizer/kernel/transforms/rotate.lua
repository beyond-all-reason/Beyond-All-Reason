-- rotate: fold with a rotation about a point instead of a mirror (180 degrees by default). Same kind code and shader
-- branch as reflect (see reflect.lua).
local Fold = include("common/fold.lua")
local GeometryMake = include("common/geometry_make.lua")
local Draw = include("common/draw.lua")

local pi = math.pi
local randomLine, copyLine = GeometryMake.randomLine, GeometryMake.copyLine

-- 180 degree rotation about a point on (or near) a random line. Draws: the line (5), then the slide.
local function make(take, mapWidth, mapHeight, bandWidth)
	local desc = copyLine("rotate", randomLine(take, mapWidth, mapHeight, bandWidth))
	-- slide the rotation centre along the line, up to 20% of the map width either way
	local slide = Draw.range(take(), -0.2, 0.2) * mapWidth
	desc.cx = desc.px + slide * math.cos(desc.angle)
	desc.cz = desc.pz + slide * math.sin(desc.angle)
	desc.rot = pi
	return desc
end

return {
	name = "rotate",
	kindId = 1,
	draws = GeometryMake.LINE_DRAWS + 1,
	glslSharedWith = "reflect",
	glsl = nil,
	build = Fold.build,
	pack = Fold.pack,
	describe = Fold.describe,
	make = make,
}

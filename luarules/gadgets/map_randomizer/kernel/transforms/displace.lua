-- displace: pure translation of the terrain. The output position p shows the source position p + (dx, dz).
-- Where p + d leaves the map the final mirror fold (see core/chain.lua) reflects it back in, so the strip that is
-- shifted in from outside is a mirror image of the map edge: heights stay continuous (no seam, no hard cliff).
local push = include("common/mathx.lua").push
local Draw = include("common/draw.lua")

-- Translation: output(p) = source(p + d).
-- d: descriptor (dx, dz)
local function build(d)
	local shiftX = d.dx
	local shiftZ = d.dz

	local item = {}

	item.f = function(x, z)
		return x + shiftX, z + shiftZ, 1
	end

	item.cand = function(x, z, candidates)
		push(candidates, x - shiftX, z - shiftZ)
	end

	return item
end

-- Fills slot[2]..slot[5] of the shader program.
local function pack(desc, node, slot)
	slot[2] = { desc.dx, desc.dz, 0, 0 }
end

local function describe(desc)
	return string.format("displace(dx=%.0f,dz=%.0f)", desc.dx, desc.dz)
end

-- Shifts the terrain by 10-40% of the map size, along one axis (40%) or diagonally (60%), in a random direction.
-- At most 40% keeps the mirrored strip a single reflection of the map edge.
-- Draws: single-axis chance, which axis, then sign and size of the x shift and of the z shift.
local function make(take, mapWidth, mapHeight)
	local singleChance, axisDraw = take(), take()
	local function amount(size)
		local signDraw, sizeDraw = take(), take()
		return (Draw.chance(signDraw, 0.5) and 1 or -1) * Draw.range(sizeDraw, 0.1, 0.4) * size
	end
	local amountX, amountZ = amount(mapWidth), amount(mapHeight)
	local shiftX, shiftZ = 0, 0
	if Draw.chance(singleChance, 0.4) then
		if Draw.chance(axisDraw, 0.5) then
			shiftX = amountX
		else
			shiftZ = amountZ
		end
	else
		shiftX = amountX
		shiftZ = amountZ
	end
	return { kind = "displace", dx = shiftX, dz = shiftZ }
end

return {
	name = "displace",
	kindId = 9,
	draws = 6,
	build = build,
	pack = pack,
	describe = describe,
	make = make,
	glsl = {
		helpers = "",
		branch = [==[
					// displace (kind 9): translate by (dx, dz); the final fetch mirrors positions back into the map
					posA = curPos + vec2(prog[base + 4], prog[base + 5]);
					jacA = mat2(1.0);
					blendA = 1.0;
]==],
	},
}

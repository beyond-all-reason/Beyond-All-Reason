local BrushShapes = require("common/brush_shapes")

local isInside = BrushShapes.isInside
local R = 100
local SHAPES = { "circle", "square", "hexagon", "octagon", "triangle" }

local function near(expectedX, expectedZ, x, z)
	assert.near(expectedX, x, 1e-3)
	assert.near(expectedZ, z, 1e-3)
end

describe("brush_shapes", function()
	it("puts a vertex or edge of every shape on +X at the radius", function()
		for _, shape in ipairs(SHAPES) do
			assert.is_true((isInside(R * 0.999, 0, R, shape)), shape)
			assert.is_false((isInside(R * 1.001, 0, R, shape)), shape)
		end
	end)

	it("puts the edge midpoints of a hexagon and octagon at the apothem", function()
		for shape, sides in pairs({ hexagon = 6, octagon = 8 }) do
			local angle = math.pi / sides
			local x, z = R * math.cos(angle) ^ 2, R * math.cos(angle) * math.sin(angle)
			assert.is_true((isInside(x * 0.999, z * 0.999, R, shape)), shape)
			assert.is_false((isInside(x * 1.001, z * 1.001, R, shape)), shape)
		end
	end)

	it("turns the corners of a square onto the axes at 45 degrees", function()
		assert.is_true((isInside(99, 99, R, "square")))
		assert.is_false((isInside(99, 99, R, "square", 45)))
		assert.is_true((isInside(141, 0, R, "square", 45)))
		assert.is_false((isInside(142, 0, R, "square", 45)))
	end)

	it("stretches only Z by the length scale", function()
		assert.is_true((isInside(0, 199, R, "circle", 0, 2)))
		assert.is_false((isInside(0, 201, R, "circle", 0, 2)))
		assert.is_false((isInside(101, 0, R, "circle", 0, 2)))
	end)

	it("rejects a shape it does not know", function()
		assert.are.same({ false, 1 }, { isInside(0, 0, R, "ring") })
	end)

	it("turns +X toward +Z, and rotateInv undoes it", function()
		near(0, 1, BrushShapes.rotate(1, 0, 90))
		local x, z = BrushShapes.rotate(30, -70, 33)
		near(30, -70, BrushShapes.rotateInv(x, z, 33))
	end)

	it("falls off from 1 at the center to 0 at the edge", function()
		assert.equal(1, BrushShapes.computeFalloff(0, 2))
		assert.equal(0, BrushShapes.computeFalloff(1, 2))
		assert.equal(0, BrushShapes.computeFalloff(1.5, 1))
		assert.equal(0.25, BrushShapes.computeFalloff(0.75, 1))
		assert.is_true(BrushShapes.computeFalloff(0.5, 0.5) > 0.5)
	end)

	describe("extent", function()
		it("is the unturned box at angle 0", function()
			assert.are.same({ R, R * 3 }, { BrushShapes.extent(R, 0, 3) })
			assert.are.same({ R, R }, { BrushShapes.extent(R) })
		end)

		it("reaches the corners of a turned square", function()
			near(R * math.sqrt(2), R * math.sqrt(2), BrushShapes.extent(R, 45))
			near(R * 3, R, BrushShapes.extent(R, 90, 3))
			near(R * 3, R, BrushShapes.extent(R, -90, 3))
		end)

		it("holds every point of every shape", function()
			for _, shape in ipairs(SHAPES) do
				for _, angle in ipairs({ 0, 22.5, 45, 90 }) do
					for _, lengthScale in ipairs({ 0.5, 1, 3 }) do
						local extentX, extentZ = BrushShapes.extent(R, angle, lengthScale)
						for x = -420, 420, 30 do
							for z = -420, 420, 30 do
								if isInside(x, z, R, shape, angle, lengthScale) then
									assert.is_true(math.abs(x) <= extentX + 1e-3 and math.abs(z) <= extentZ + 1e-3)
								end
							end
						end
					end
				end
			end
		end)
	end)
end)

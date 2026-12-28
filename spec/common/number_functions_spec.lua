describe("common.numberfunctions", function()
	describe("isInRect", function()
		it("counts the edges as inside", function()
			assert.is_true(math.isInRect(1, 2, 1, 2, 3, 4))
			assert.is_true(math.isInRect(3, 4, 1, 2, 3, 4))
			assert.is_false(math.isInRect(0.5, 3, 1, 2, 3, 4))
			assert.is_false(math.isInRect(2, 4.5, 1, 2, 3, 4))
		end)
	end)

	describe("isPointInArea", function()
		it("tests a rectangle, edges included", function()
			local area = { x1 = 0, z1 = 0, x2 = 10, z2 = 20 }

			assert.is_true(math.isPointInArea(10, 20, area))
			assert.is_false(math.isPointInArea(11, 20, area))
		end)

		it("tests a circle, edge included", function()
			local area = { x = 10, z = 10, radius = 5 }

			assert.is_true(math.isPointInArea(13, 14, area))
			assert.is_false(math.isPointInArea(14, 14, area))
		end)
	end)

	describe("squared distances", function()
		it("adds up the squared differences", function()
			assert.are.equal(25, math.distance2dSquared(1, 1, 4, 5))
			assert.are.equal(9, math.distance3dSquared(1, 1, 1, 2, 3, 3))
		end)
	end)

	describe("getClosestPosition", function()
		it("gives the nearest position, the first one on a tie", function()
			local far, near, tied = { x = 9, z = 0 }, { x = 2, z = 0 }, { x = -2, z = 0 }

			assert.are.equal(near, math.getClosestPosition(0, 0, { far, near, tied }))
		end)

		it("gives nil without positions or coordinates", function()
			assert.is_nil(math.getClosestPosition(0, 0, {}))
			assert.is_nil(math.getClosestPosition(0, 0, nil))
			assert.is_nil(math.getClosestPosition(nil, 0, { { x = 1, z = 1 } }))
		end)
	end)

	describe("clampRadians", function()
		it("wraps an angle into (-pi, pi]", function()
			assert.are.equal(0, math.clampRadians(0))
			assert.are.equal(math.pi, math.clampRadians(-math.pi))
			assert.is_near(-math.pi / 2, math.clampRadians(-math.pi / 2), 1e-5)
			assert.is_near(-math.pi / 2, math.clampRadians(3.5 * math.pi), 1e-5)
		end)
	end)

	describe("quadraticRoots", function()
		it("gives the larger root first when a is positive", function()
			assert.are.same({ 2, 1 }, { math.quadraticRoots(1, -3, 2) })
		end)

		it("gives nothing when the roots are complex", function()
			assert.is_nil(math.quadraticRoots(1, 0, 1))
		end)
	end)
end)

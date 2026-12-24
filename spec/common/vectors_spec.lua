local vectors = require("common/vectors")

describe("common.vectors", function()
	describe("slerp", function()
		local function assertVector(expected, ...)
			for axis, component in ipairs(expected) do
				assert.is_near(component, (select(axis, ...)), 1e-5)
			end
		end

		it("turns by the given angle and keeps the length", function()
			assertVector({ math.sqrt(3), 0, 1 }, vectors.slerp(2, 0, 0, 2, 0, 0, 1, math.pi / 6))
		end)

		it("stops at the target direction", function()
			assertVector({ 0, 0, 2 }, vectors.slerp(2, 0, 0, 2, 0, 0, 1, math.pi))
		end)

		it("leaves a parallel or opposite vector unchanged", function()
			assertVector({ 2, 0, 0 }, vectors.slerp(2, 0, 0, 2, 1, 0, 0, 1))
			assertVector({ 2, 0, 0 }, vectors.slerp(2, 0, 0, 2, -1, 0, 0, 1))
		end)
	end)
end)

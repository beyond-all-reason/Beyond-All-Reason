local Mock = require("common/testing/mock")

describe("common.testing.mock", function()
	local target, received

	before_each(function()
		received = nil
		target = {
			fn = function(...)
				received = { count = select("#", ...), ... }
				return "original"
			end,
		}
	end)

	it("spies without changing the arguments or the result", function()
		local control = Mock.spy(target, "fn")

		assert.are.equal("original", target.fn(nil, nil, 3, nil))
		assert.are.same({ count = 4, [3] = 3 }, received)
		assert.are.equal(3, control.calls[1][3])
	end)

	it("hands a mock every argument", function()
		local count
		local control = Mock.mock(target, "fn", function(...)
			count = select("#", ...)
			return "mocked"
		end)

		assert.are.equal("mocked", target.fn(nil, nil, 3, nil))
		assert.are.equal(4, count)
		assert.are.equal(3, control.calls[1][3])
		assert.is_nil(received)
	end)

	it("returns nothing from a mock without a function", function()
		Mock.mock(target, "fn")

		assert.are.equal(0, select("#", target.fn(1)))
	end)

	it("restores the original when stacked mocks are removed in reverse", function()
		local original = target.fn
		local first = Mock.mock(target, "fn")
		local second = Mock.mock(target, "fn")
		second.remove()
		first.remove()

		assert.are.equal(original, target.fn)
	end)
end)

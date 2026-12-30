local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("common.testing.assertions", function()
	local frame, Assertions

	before_each(function()
		frame = 0
		Assertions = SpecEnv.include(
			SpecEnv.new({
				Test = {
					waitFrames = function(frames)
						frame = frame + frames
					end,
				},
			}),
			"common/testing/assertions.lua"
		)
	end)

	describe("assertTablesEqual", function()
		it("compares a sub-table that is shared", function()
			local shared = { 1, 2 }
			Assertions.assertTablesEqual({ shared, shared }, { { 1, 2 }, { 1, 2 } })
			Assertions.assertTablesEqual({ { 1, 2 }, { 1, 2 } }, { shared, shared })

			local isOk, message = pcall(Assertions.assertTablesEqual, { shared, shared }, { { 1, 2 }, { 1, 3 } })
			assert.is_false(isOk)
			assert.is_truthy(message:find("[2][2]", 1, true))
		end)

		it("stops at a circular reference", function()
			local first, second = {}, {}
			first.self = first
			second.self = second
			Assertions.assertTablesEqual(first, first)

			local isOk, message = pcall(Assertions.assertTablesEqual, first, second)
			assert.is_false(isOk)
			assert.is_truthy(message:find("circular reference", 1, true))
		end)
	end)

	describe("assertSuccessBefore", function()
		local function succeedsFrom(successFrame)
			return function()
				return frame >= successFrame
			end
		end

		it("checks once more after the last wait", function()
			Assertions.assertSuccessBefore(1, 10, succeedsFrom(30))
			assert.are.equal(30, frame)
		end)

		it("checks after a wait longer than the time given", function()
			Assertions.assertSuccessBefore(1, 60, succeedsFrom(1))
		end)

		it("fails with the given message when the function never succeeds", function()
			local isOk, message = pcall(Assertions.assertSuccessBefore, 1, 10, succeedsFrom(math.huge), "too late")
			assert.is_false(isOk)
			assert.is_truthy(message:find("too late", 1, true))
		end)
	end)

	describe("assertThrowsMessage", function()
		local function raises(message)
			return function()
				error(message, 0)
			end
		end

		it("fails when the error is not a string", function()
			local isOk, message = pcall(Assertions.assertThrowsMessage, raises({}), "boom")
			assert.is_false(isOk)
			assert.is_truthy(message:find("assertThrowsMessage: error was not a string", 1, true))
		end)

		it("drops the position of a file with digits in its name", function()
			Assertions.assertThrowsMessage(loadstring('error("boom")', "LuaUI/Tests/gfx/test_gl4.lua"), "boom")
		end)

		it("drops only the first position", function()
			local position = '[string "LuaUI/Tests/test_gl4.lua"]:12: '
			Assertions.assertThrowsMessage(raises(position .. position .. "boom"), position .. "boom")
		end)
	end)
end)

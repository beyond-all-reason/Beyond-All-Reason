local SetList = require("common/SetList")

for _, constructor in ipairs({ "NewSetList", "NewSetListMin", "NewSetListNoTable" }) do
	describe(constructor, function()
		local set

		local function drain()
			local drawn = {}
			while set.count > 0 do
				local key = set:GetRandom()
				drawn[#drawn + 1] = key
				set:Remove(key)
			end
			table.sort(drawn)
			return drawn
		end

		before_each(function()
			set = SetList[constructor]()
			for _, key in ipairs({ "a", "b", "c", "d" }) do
				set:Add(key)
			end
		end)

		it("counts a key added twice once", function()
			set:Add("a")
			assert.equal(4, set.count)
			assert.same({ "a", "b", "c", "d" }, drain())
		end)

		it("removes a middle key and the last key", function()
			set:Remove("b")
			assert.equal(3, set.count)
			set:Remove("c")
			assert.equal(2, set.count)
			assert.same({ "a", "d" }, drain())
		end)

		it("ignores a missing key", function()
			set:Remove("z")
			assert.same({ "a", "b", "c", "d" }, drain())
		end)

		it("draws nil from an empty set", function()
			drain()
			assert.is_nil(set:GetRandom())
		end)
	end)
end

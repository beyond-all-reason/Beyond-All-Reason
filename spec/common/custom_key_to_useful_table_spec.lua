local tableFunctions = VFS.Include("common/springUtilities/tableFunctions.lua")

local decode = tableFunctions.CustomKeyToUsefulTable

describe("CustomKeyToUsefulTable", function()
	it("returns nothing for an absent or empty option", function()
		assert.are.same({}, { decode(nil) })
		assert.are.same({}, { decode("") })
	end)

	it("keeps an underscore inside the payload", function()
		local payload = string.base64Encode("{d=[[why?]]}")
		assert.is_truthy(payload:find("_%w"))
		assert.are.same({ d = "why?" }, decode(payload))
		assert.are.same({ d = "why?" }, decode((payload:gsub("_", "/"))))
	end)

	it("reads padding written as '=', as '_' or left out", function()
		for _, source in ipairs({ "{a=1}", "{ab=1 }" }) do
			local payload = string.base64Encode(source)
			local expected = loadstring("return " .. source)()
			assert.is_truthy(payload:find("=$"))
			assert.are.same(expected, decode(payload))
			assert.are.same(expected, decode((payload:gsub("=", "_"))))
			assert.are.same(expected, decode((payload:gsub("=", ""))))
		end
	end)

	it("returns the error of a table that does not compile", function()
		local result, err = decode(string.base64Encode("{a="))
		assert.is_nil(result)
		assert.is_truthy(err:find("unexpected symbol", 1, true))
	end)

	it("returns the error of a table that throws", function()
		local result, err = decode(string.base64Encode("{a=UnitDefs.x}"))
		assert.is_nil(result)
		assert.is_truthy(err:find("UnitDefs", 1, true))
	end)
end)

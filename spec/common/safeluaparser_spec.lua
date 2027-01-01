local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("SafeLuaTableParser", function()
	local env = SpecEnv.new()
	local parse = SpecEnv.include(env, "common/springUtilities/safeluaparser.lua").SafeLuaTableParser

	local function assertReadsLikeLua(source)
		local result, err = parse(source)
		assert.is_nil(err, source)
		assert.are.same(loadstring("return " .. source)(), result, source)
	end

	local function assertFails(source)
		local result, err = parse(source)
		assert.are.same({}, result)
		assert.is_string(err)
	end

	it("reads tables, keys, booleans and comments", function()
		assertReadsLikeLua([[{key = "value", [2] = {inner = 'nested'; true, false}, _x = -1.5,}]])
		assertReadsLikeLua("--[[ block ]] {a = 1}")
		assertReadsLikeLua("--[=[ block with ]] inside ]=] {a = 1}")
		assertReadsLikeLua("\n-- line\n{ -- another\na = 1, --[=[ block ]=]\nb = true\n}")
	end)

	it("reads bare words followed by whitespace as array elements", function()
		assertReadsLikeLua("{ true , 5, false\n, true --[[ last ]] }")
		assert.are.same({ "word", 5 }, (parse("{ word , 5 }")))
		assert.are.same({ "a", "function (x) return x end" }, (parse("{'a', function (x) return x end}")))
	end)

	it("skips a leading return", function()
		assert.are.same({ setting = true }, (parse("-- config\nreturn {\n setting = true,\n}")))
	end)

	it("reads the number formats of Lua", function()
		assertReadsLikeLua("{1e3, 1.5E-3, -2e+3, .5e1, 0x10, -0x10, .5, 5., 42}")
		assertFails("{a=3x}")
		assertFails("{a=1..2}")
		assertFails("{a=1e}")
		assertFails("{a=-inf}")
	end)

	it("reads the string escapes of Lua", function()
		assertReadsLikeLua([[{"\065", "\0669", "\7x", '\n\t\r\a\b\f\v\\\"\'']] .. "}")
	end)

	it("reads long strings", function()
		assertReadsLikeLua("{a = [[Hello]], b = [[]], c = [[Line 1\nLine 2]]}")
		assertReadsLikeLua("{a = [===[This is a [=[nested]=] string]===]}")
		assertReadsLikeLua("{a = [[\nfirst newline dropped]], b = [[\n\nsecond kept]]}")
	end)

	it("returns functions and in-place calls as their source", function()
		for _, source in ipairs({
			"function() return true end",
			"function(a, b) return a + b end",
			"function() local inner = function() return 1 end; return inner() end",
			"function() for i=1,3 do end end",
			"function() while true do end end",
			"function() repeat local x = 1 until x end",
			"function(t) for k,v in pairs(t) do if type(v) == 'table' then v[3] = 1.0 - v[3] end end end",
			"function() -- don't\n return 1 end",
			"function() -- the end\n return 1 end",
			"function() return [[ end ]] end",
			"function() local _end = 1 return 2 end",
			"function() local _if = 1 end",
			"(function() return true end)()",
			"(function(x) return x * 2 end)(5)",
			'(function(x) return x end)(")", (1))',
			"(function() local a={1} for i=1,2 do a[i]=1 end return a end)()",
		}) do
			local result, err = parse("{f=" .. source .. ", b=2}")
			assert.is_nil(err, source)
			assert.are.same({ f = source, b = 2 }, result)
		end
	end)

	it("returns an empty table and an error for what it cannot read", function()
		assertFails(nil)
		assertFails("")
		assertFails("{a=1")
		assertFails("{a=@}")
		assertFails("{a=1} b")
		assertFails("{a=2*3}")
		assertFails("{f=function() return 1")
		assertFails("{f=(function() end)(1}")
	end)

	it("writes no globals", function()
		parse("{[1]=2, a=@}")
		assert.is_nil(rawget(env, "err"))
	end)
end)

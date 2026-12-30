-- common/luaUtilities/json.lua: escape handling, values and structure, malformed input.
--
-- Strings are unescaped by handing the literal to loadstring, so any escape Lua 5.1
-- rejects used to fail the whole decode rather than the one string. Long strings below
-- keep backslashes literal, so the JSON really does carry escapes.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local Json = require("common/luaUtilities/json")

local function value(text)
	return Json.decode(text).a
end

describe("json string escapes", function()
	describe("escapes Lua rejects", function()
		it("decodes \\uXXXX below 0x80", function()
			assert.are.equal("x&y", value([[{"a":"x\u0026y"}]]))
			assert.are.equal("it's", value([[{"a":"it\u0027s"}]]))
			assert.are.equal("<tag>", value([[{"a":"\u003ctag\u003e"}]]))
		end)

		it("decodes an escaped forward slash", function()
			assert.are.equal("a/b", value([[{"a":"a\/b"}]]))
		end)
	end)

	describe("multi-byte code points", function()
		it("encodes two- and three-byte code points as UTF-8", function()
			assert.are.equal("\195\169", value([[{"a":"\u00e9"}]]))
			assert.are.equal("\226\130\172", value([[{"a":"\u20ac"}]]))
		end)

		it("combines a surrogate pair into one 4-byte code point", function()
			assert.are.equal("\240\159\152\128", value([[{"a":"\ud83d\ude00"}]]))
		end)

		it("does not swallow a digit that follows the escape", function()
			assert.are.equal("\195\1691", value([[{"a":"\u00e91"}]]))
		end)
	end)

	describe("escapes that already worked", function()
		it("keeps handling the ones Lua shares with JSON", function()
			assert.are.equal("line\nbreak", value([[{"a":"line\nbreak"}]]))
			assert.are.equal("tab\there", value([[{"a":"tab\there"}]]))
			assert.are.equal('quote"inside', value([[{"a":"quote\"inside"}]]))
			assert.are.equal("back\\slash", value([[{"a":"back\\slash"}]]))
		end)
	end)

	describe("an escaped backslash", function()
		it("does not let the next character start an escape", function()
			-- the characters a \ u 0 0 4 1 b, not an escaped code point
			assert.are.equal("a\\u0041b", value([[{"a":"a\\u0041b"}]]))
			assert.are.equal("a\\/b", value([[{"a":"a\\/b"}]]))
		end)
	end)

	describe("a code point that decodes to a character Lua source cares about", function()
		-- These are the ones that could break the loadstring approach: a quote or backslash
		-- arriving inside the literal would end or re-escape it. They survive because the
		-- rewrite emits three-digit decimal escapes rather than the characters themselves.
		it("keeps quotes, backslashes and control characters intact", function()
			assert.are.equal(string.char(34), value([[{"a":"\u0022"}]]))
			assert.are.equal(string.char(92), value([[{"a":"\u005C"}]]))
			assert.are.equal(string.char(10), value([[{"a":"\u000A"}]]))
			assert.are.equal(string.char(0), value([[{"a":"\u0000"}]]))
			assert.are.equal("x" .. string.char(34) .. "y", value([[{"a":"x\u0022y"}]]))
		end)

		it("does not let a decoded backslash start an escape of its own", function()
			assert.are.equal("x" .. string.char(92) .. "u0041", value([[{"a":"x\u005Cu0041"}]]))
		end)
	end)

	describe("a surrogate with no partner", function()
		-- Half a pair is not a code point. Encoding it produces bytes no UTF-8 reader accepts,
		-- and that travels on into fonts and text layout, so it is dropped instead. The pair it
		-- was meant to be half of still decodes normally.
		it("is dropped rather than encoded", function()
			assert.are.equal("", value([[{"a":"\ud83d"}]]))
			assert.are.equal("", value([[{"a":"\udc00"}]]))
			assert.are.equal("xy", value([[{"a":"x\ud83dy"}]]))
			assert.are.equal("A", value([[{"a":"\ud83dA"}]]))
		end)

		it("still decodes a complete pair", function()
			assert.are.equal("\240\159\152\128", value([[{"a":"\ud83d\ude00"}]]))
		end)
	end)

	describe("a malformed code point escape", function()
		-- Four hex digits is the only legal form. Anything shorter or non-hex either loses
		-- characters or pushes the rest of the literal out of step, so it has to be caught
		-- where it is parsed rather than surfacing as a loadstring failure later.
		it("is rejected rather than silently dropped", function()
			assert.has_error(function()
				Json.decode([[{"a":"\u47"}]])
			end)
			assert.has_error(function()
				Json.decode([[{"a":"\uZZZZ"}]])
			end)
			assert.has_error(function()
				Json.decode([[{"a":"\u"}]])
			end)
			assert.has_error(function()
				Json.decode([[{"a":"x\u47y"}]])
			end)
		end)

		it("names the escape it choked on", function()
			local ok, err = pcall(Json.decode, [[{"a":"\uZZZZ"}]])
			assert.is_false(ok)
			assert.is_truthy(tostring(err):find("\uZZZZ", 1, true))
		end)
	end)

	describe("control characters on the way out", function()
		-- JSON has no literal control characters and the decoder has no token for most
		-- of them, so encoding one raw produced a file this module could not read back.
		local function roundTrip(text)
			return Json.decode(Json.encode({ a = text })).a
		end

		it("escapes the ones with a shorthand", function()
			assert.are.equal([[{"a":"\b\f\n\r\t"}]], Json.encode({ a = "\b\f\n\r\t" }))
		end)

		it("escapes the rest as code points", function()
			local encoded = Json.encode({ a = string.char(0, 27, 31) })

			assert.is_truthy(encoded:find("u0000", 1, true))
			assert.is_truthy(encoded:find("u001b", 1, true))
			assert.is_truthy(encoded:find("u001f", 1, true))
			assert.is_nil(encoded:find(string.char(0), 1, true))
		end)

		it("reads back every control character it writes", function()
			for byte = 0, 0x1f do
				local text = "a" .. string.char(byte) .. "b"
				assert.are.equal(text, roundTrip(text), "byte " .. byte)
			end
		end)

		it("leaves printable characters alone", function()
			local text = "eco/lab " .. string.char(195, 169)

			assert.are.equal('{"a":"' .. text .. '"}', Json.encode({ a = text }))
		end)
	end)

	describe("a shipped file that carries these escapes", function()
		it("decodes interface.json with the escaped characters intact", function()
			local path = "language/en/interface.json"
			local f = assert(io.open(path, "r"), "cannot open " .. path)
			local body = f:read("*a")
			f:close()

			local decoded = Json.decode(body)
			assert.is_table(decoded, path .. " failed to decode")
			-- Asserting the value, not just that it parsed: an interpreter that treats an
			-- unknown escape as the bare character decodes happily but corrupts the string.
			assert.are.equal(true, decoded.cmd.set.AutoAddBuiltUnitsToFactoryGroup:find("factory's", 1, true) ~= nil)
		end)
	end)
end)

describe("json numbers", function()
	it("decodes integers, negatives, decimals and exponents", function()
		assert.are.same({ 12, -1, 0.5, 1e5, 1e-3 }, Json.decode("[12,-1,0.5,1e5,1E-3]"))
	end)

	it("decodes an exponent with a plus sign", function()
		assert.are.equal(100000, Json.decode("[1e+5]")[1])
		assert.are.equal(1e10, Json.decode("[1.0e+10]")[1])
		assert.are.equal(1e-9, Json.decode("[1.0e-09]")[1])
		assert.are.equal(1e15, Json.decode(Json.encode({ a = 1e15 })).a)
	end)

	it("rejects a plus sign in front of a number", function()
		assert.has_error(function()
			Json.decode("[+5]")
		end)
	end)

	it("reports a number it cannot read", function()
		for _, text in ipairs({ '{"a":1-2}', '{"a":1.2.3}', "[-]", "[1e]", "[1+2]" }) do
			local ok, err = pcall(Json.decode, text)

			assert.is_false(ok, text)
			assert.is_truthy(err:find("Invalid number at Line 1", 1, true), err)
		end
	end)

	it("reports the line of a bad number that ends its line", function()
		local ok, err = pcall(Json.decode, '{\n"a": 1-2\n}')

		assert.is_false(ok)
		assert.is_truthy(err:find("Invalid number at Line 2", 1, true), err)
	end)

	it("encodes inf and nan as null", function()
		for _, number in ipairs({ math.huge, -math.huge, 0 / 0 }) do
			local encoded = Json.encode({ a = number })

			assert.are.equal('{"a":null}', encoded)
			assert.is_nil(Json.decode(encoded).a)
		end
	end)

	it("encodes finite numbers and booleans as they print", function()
		assert.are.equal("[1,2.5]", Json.encode({ 1, 2.5 }))
		assert.are.equal("[true,false]", Json.encode({ true, false }))
	end)
end)

describe("json structure", function()
	it("encodes an empty table as an array", function()
		assert.are.equal("[]", Json.encode({}))
	end)

	it("fills holes in an array with null", function()
		assert.are.equal("[null,null,1]", Json.encode({ [3] = 1 }))
	end)

	it("encodes a table with a 0 key as an object", function()
		assert.are.same({ ["0"] = "a", ["1"] = "b" }, Json.decode(Json.encode({ [0] = "a", [1] = "b" })))
	end)

	it("decodes null to nil", function()
		local object = Json.decode('{"a":null,"b":1}')
		assert.is_nil(object.a)
		assert.are.equal(1, object.b)

		local array = Json.decode("[1,null,3]")
		assert.is_nil(array[2])
		assert.are.equal(3, array[3])
	end)

	it("decodes booleans", function()
		assert.are.same({ a = true, b = false }, Json.decode('{"a":true,"b":false}'))
	end)

	it("skips comments", function()
		assert.are.same({ a = { 1, 2 } }, Json.decode('{/* one */"a":/* two */[1,/* three */2]}'))
	end)

	it("round trips nested tables", function()
		local nested = { list = { 1, { 2, 3 }, { x = "y" } }, child = { flag = true, deep = { name = "z" } } }

		assert.are.same(nested, Json.decode(Json.encode(nested)))
	end)

	it("ignores text after the value", function()
		assert.are.same({ a = 1 }, Json.decode('{"a":1} garbage'))
	end)

	it("skips a leading byte order mark only", function()
		assert.are.equal(1, value('\239\187\191{"a":1}'))
		assert.are.equal(1, Json.decode("\239\187\191[1]")[1])
		assert.are.equal("x\239\187\191", value('{"a":"x\239\187\191"}'))
	end)
end)

describe("json malformed input", function()
	it("raises", function()
		for _, text in ipairs({ "", "{", "word" }) do
			assert.has_error(function()
				Json.decode(text)
			end)
		end
	end)

	it("closes the tracy zone and keeps the message", function()
		local opened, closed = 0, 0
		local env = SpecEnv.new({
			tracy = {
				ZoneBeginN = function()
					opened = opened + 1
				end,
				ZoneEnd = function()
					closed = closed + 1
				end,
			},
		})
		local tracedJson = SpecEnv.include(env, "common/luaUtilities/json.lua")

		assert.are.same({ 1 }, tracedJson.decode("[1]"))
		local _, plainError = pcall(Json.decode, "[x]")
		local ok, tracedError = pcall(tracedJson.decode, "[x]")

		assert.is_false(ok)
		assert.are.equal(plainError, tracedError)
		assert.are.equal(2, opened)
		assert.are.equal(2, closed)
	end)
end)

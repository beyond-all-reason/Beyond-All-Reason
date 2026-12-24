describe("common.stringFunctions", function()
	describe("split", function()
		it("splits at whitespace by default", function()
			assert.are.same({ "a", "b", "c" }, string.split(" a b\t\nc "))
			assert.are.same({}, string.split(""))
		end)

		it("splits at a delimiter and drops empty fields", function()
			assert.are.same({ "a", "b c" }, string.split("a,,b c,", ","))
		end)

		it("splits at each character of the delimiter", function()
			assert.are.same({ "a", "b", "c" }, string.split("a:b;c", ":;"))
			assert.are.same({ "a", "b" }, string.split("a%b", "%%"))
		end)
	end)

	describe("trim", function()
		it("removes the whitespace around the text", function()
			assert.are.equal("a b", string.trim("  a b\t\n"))
			assert.are.equal("ab", string.trim("ab"))
			assert.are.equal("a", string.trim("a "))
		end)

		it("keeps a single last character", function()
			assert.are.equal("a", string.trim("a"))
			assert.are.equal("a", string.trim("  a"))
			assert.are.equal("a", string.trim("\t\na"))
		end)

		it("gives an empty string for blank text", function()
			assert.are.equal("", string.trim(""))
			assert.are.equal("", string.trim(" "))
			assert.are.equal("", string.trim(" \t\n"))
		end)

		it("removes control bytes too", function()
			assert.are.equal("a", string.trim("\1a\8"))
			assert.are.equal("a\0b", string.trim("\0a\0b\0"))
		end)
	end)

	describe("lines", function()
		it("splits at both kinds of newline", function()
			assert.are.same({ "a", "b", "c" }, string.lines("a\nb\r\nc"))
		end)

		it("keeps empty lines, and gives one after a final newline", function()
			assert.are.same({ "" }, string.lines(""))
			assert.are.same({ "a", "" }, string.lines("a\n"))
			assert.are.same({ "", "", "" }, string.lines("\n\n"))
			assert.are.same({ "", "" }, string.lines("\r\n"))
			assert.are.same({ "", "" }, string.lines("\n"))
			assert.are.same({ "a", "", "b" }, string.lines("a\r\n\nb"))
		end)

		it("keeps a carriage return that is not part of a newline", function()
			assert.are.same({ "a\r" }, string.lines("a\r"))
			assert.are.same({ "\r" }, string.lines("\r"))
			assert.are.same({ "a\rb", "\r" }, string.lines("a\rb\n\r"))
			assert.are.same({ "a\r", "b" }, string.lines("a\r\r\nb"))
		end)

		it("keeps zero bytes", function()
			assert.are.same({ "a\0b", "\0" }, string.lines("a\0b\r\n\0"))
		end)
	end)

	describe("stripColorCodes", function()
		it("removes each code with its colour bytes", function()
			assert.are.equal("redx", string.stripColorCodes("\255abcred\8x"))
			assert.are.equal("HiYo", string.stripColorCodes("\17abcHi\18abcdefghYo"))
		end)

		it("reads a code byte inside another code as a colour byte", function()
			assert.are.equal("hello world", string.stripColorCodes("\254\1\2\3\255\4\5\6\7hello world"))
			assert.are.equal("X", string.stripColorCodes("\255\255\255\255X"))
		end)

		it("removes a code that is cut off at the end", function()
			assert.are.equal("a", string.stripColorCodes("a\255\1"))
			assert.are.equal("a", string.stripColorCodes("a\255"))
		end)

		it("keeps text without codes", function()
			assert.are.equal("", string.stripColorCodes(""))
			assert.are.equal("\195\190\195\191", string.stripColorCodes("\195\190\195\191"))
		end)

		it("returns one value", function()
			assert.are.equal(1, select("#", string.stripColorCodes("\255abcred")))
		end)
	end)

	describe("escapeXml", function()
		it("escapes markup and double quotes", function()
			assert.are.equal("a&lt;b &amp; &quot;c&quot;&gt;", string.escapeXml('a<b & "c">'))
		end)

		it("keeps other text", function()
			assert.are.equal("", string.escapeXml(""))
			assert.are.equal("\195\190\195\191", string.escapeXml("\195\190\195\191"))
		end)

		it("turns any value into one string", function()
			assert.are.equal("", string.escapeXml(nil))
			assert.are.equal("5", string.escapeXml(5))
			assert.are.equal(1, select("#", string.escapeXml("<<")))
		end)
	end)

	describe("formatTime", function()
		it("shows hours only from one hour", function()
			local expectedBySeconds = {
				[0] = "0:00",
				[59.9] = "0:59",
				[61] = "1:01",
				[3600] = "1:00:00",
				[36125] = "10:02:05",
			}
			for seconds, expected in pairs(expectedBySeconds) do
				assert.are.equal(expected, string.formatTime(seconds))
			end
		end)
	end)

	describe("formatThousands", function()
		it("puts a space between the thousands", function()
			assert.are.equal("1 000", string.formatThousands(1000))
			assert.are.equal("1 005", string.formatThousands(1005))
			assert.are.equal("1 234 567", string.formatThousands(1234567))
			assert.are.equal("16 776 999", string.formatThousands(16776999))
		end)

		it("gives a string below one thousand", function()
			assert.are.equal("0", string.formatThousands(0))
			assert.are.equal("999", string.formatThousands(999))
		end)

		it("keeps decimals only below one thousand", function()
			assert.are.equal("12.5", string.formatThousands(12.5))
			assert.are.equal("1 234", string.formatThousands(1234.5))
		end)
	end)

	describe("formatSI", function()
		local function assertFormats(expectedByNumber, options)
			for number, expected in pairs(expectedByNumber) do
				assert.are.equal(expected, string.formatSI(number, options))
			end
		end

		it("shows three significant figures with a prefix", function()
			assertFormats({
				[0] = "0",
				[5.25] = "5.25",
				[999] = "999",
				[1000] = "1k",
				[-1234] = "-1.23k",
				[12345] = "12.3k",
				[1e6] = "1M",
				[1e9] = "1G",
			})
		end)

		it("takes the next prefix only for a number that rounds up to it", function()
			assertFormats({
				[999.4] = "999",
				[999.6] = "1k",
				[999310] = "999k",
				[-999400] = "-999k",
				[999600] = "1M",
				[999999] = "1M",
			})
		end)

		it("shows plain decimals below one", function()
			assertFormats({
				[0.4] = "0.4",
				[-0.4] = "-0.4",
				[0.05] = "0.05",
				[0.999] = "1",
				[0.004] = "0",
				[-0.004] = "0",
				[0.00002] = "0",
			})
		end)

		it("gives nil without a number or a prefix", function()
			assert.is_nil(string.formatSI(nil))
			assert.is_nil(string.formatSI(1e33))
		end)

		it("can keep trailing zeros and show a plus sign", function()
			assertFormats({ [1000] = "1.00k", [999.7] = "1.00k", [0.4] = "0.40" }, { leaveTrailingZeros = true })
			assertFormats({ [5] = "+5", [-5] = "-5" }, { showSign = true })
		end)
	end)
end)

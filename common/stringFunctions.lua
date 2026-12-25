local base64 = require("common/luaUtilities/base64")

if not string.split then
	---Splits a string at any of the delimiter characters; empty fields are dropped.
	---@param val string
	---@param delimiter string? characters of a Lua [] class, so a "%" is written "%%" (default "%s")
	---@return string[]
	function string.split(val, delimiter)
		delimiter = delimiter or "%s"
		local results = {}
		local n = 0
		for part in string.gmatch(val, "[^" .. delimiter .. "]+") do
			n = n + 1
			results[n] = part
		end
		return results
	end
end

if not string.trim then
	---Removes the spaces and control bytes around the text, e.g. " a sd   " gives "a sd".
	---@param str string
	---@return string
	function string.trim(str)
		return str:match("[^%z\1-\32].*%f[%z\1-\32]") or ""
	end
end

if not string.base64Encode then
	---@return string
	function string:base64Encode()
		return base64.Encode(self)
	end

	---@return string
	function string:base64Decode()
		return base64.Decode(self)
	end
end

if not string.lines then
	---Splits text at \n or \r\n. Text that ends with a newline gives a last empty line.
	---@return string[]
	function string:lines()
		local text = {}
		local n = 0
		local ended = false
		-- not find or gmatch: a byte position above 2^24 is not exact in the engine's 32-bit numbers
		self:gsub("([^\n]*)(\n?)", function(line, newline)
			if not ended then
				ended = newline == ""
				if not ended and line:byte(-1) == 13 then
					line = line:sub(1, -2)
				end
				n = n + 1
				text[n] = line
			end
			return ""
		end)
		return text
	end
end

if not string.formatTime then
	---@return string
	function string:formatTime()
		local hours = math.floor(self / 3600)
		local minutes = math.floor((self % 3600) / 60)
		local seconds = math.floor(self % 60)
		if hours > 0 then
			return string.format("%d:%02d:%02d", hours, minutes, seconds)
		else
			return string.format("%d:%02d", minutes, seconds)
		end
	end
end

if not string.formatThousands then
	---Formats a number with a space between its thousands, e.g. 1234567 as "1 234 567".
	---@param number number not negative
	---@return string
	function string.formatThousands(number)
		if number < 1000 then
			return tostring(number)
		end
		return string.format("%s %03d", string.formatThousands(math.floor(number / 1000)), number % 1000)
	end
end

if not string.stripColorCodes then
	-- the engine's inline colour codes, and how many colour bytes follow each
	local COLOR_BYTES = { ["\8"] = 0, ["\17"] = 3, ["\18"] = 8, ["\254"] = 8, ["\255"] = 3 }

	---Removes the engine's inline colour codes.
	---@param text string
	---@return string
	function string.stripColorCodes(text)
		local skip = 0
		local stripped = text:gsub("([\8\17\18\254\255])([^\8\17\18\254\255]*)", function(code, rest)
			skip = skip > 0 and skip - 1 or COLOR_BYTES[code]
			local kept = rest:sub(skip + 1)
			skip = math.max(skip - #rest, 0)
			return kept
		end)
		return stripped
	end
end

if not string.escapeXml then
	local XML_ENTITIES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }

	---Escapes text for RML and XML, both as content and in a quoted attribute.
	---@param value any nil gives an empty string
	---@return string
	function string.escapeXml(value)
		return (tostring(value or ""):gsub('[&<>"]', XML_ENTITIES))
	end
end

if not string.randomString then
	local mathRandom = math.random
	local randomCharset = {}
	for c = 48, 57 do
		randomCharset[#randomCharset + 1] = string.char(c)
	end
	for c = 65, 90 do
		randomCharset[#randomCharset + 1] = string.char(c)
	end
	for c = 97, 122 do
		randomCharset[#randomCharset + 1] = string.char(c)
	end
	---@param length integer? (default 4)
	---@return string
	function string.randomString(length)
		length = length or 4
		local result = {}
		for i = 1, length do
			result[i] = randomCharset[mathRandom(1, #randomCharset)]
		end
		return table.concat(result)
	end
end

if not string.formatSI then
	local mathFloor = math.floor
	local mathMax = math.max
	local mathLog10 = math.log10
	local mathPow = math.pow
	local stringFormat = string.format

	local SI_PREFIXES_LOG1K = {
		[10] = "Q",
		[9] = "R",
		[8] = "Y",
		[7] = "Z",
		[6] = "E",
		[5] = "P",
		[4] = "T",
		[3] = "G",
		[2] = "M",
		[1] = "k",
		[0] = "",
	}

	local DIVIDE_LOG1K = {}
	for i = 0, 10 do
		DIVIDE_LOG1K[i] = 1 / mathPow(1000, i)
	end

	local PRECISION_FORMATS = {}
	for p = 0, 10 do
		PRECISION_FORMATS[p] = "%." .. p .. "f"
	end

	---@class FormatSIOptions
	---@field leaveTrailingZeros boolean? Whether to leave any trailing zeros (default: false)
	---@field showSign boolean? Whether to show a "+" for positive numbers (default: false)

	--- Formats a number with an SI prefix, and at most 3 significant figures; below 1 as a plain decimal
	---@param number number
	---@param options FormatSIOptions?
	---@return string
	function string.formatSI(number, options)
		if number == nil then
			return nil
		end

		if number >= -0.005 and number <= 0.005 then
			return "0"
		end

		local sign = 1
		if number < 0 then
			number = number * -1
			sign = -1
		end

		local numberLog10 = mathLog10(number)
		-- 999.5 and up rounds to 1000, so it takes the next prefix (-log10(0.9995) / 3 is 7.24e-5)
		local numberLog1k = mathMax(mathFloor(numberLog10 / 3 + 7.3e-5), 0)
		local siPrefix = SI_PREFIXES_LOG1K[numberLog1k]
		if siPrefix == nil then
			return nil
		end

		local precision = 2 - mathMax(mathFloor(numberLog10 - 3 * numberLog1k), 0)

		local str = stringFormat(PRECISION_FORMATS[precision], sign * number * DIVIDE_LOG1K[numberLog1k])

		if precision > 0 and not (options and options.leaveTrailingZeros) then
			str = str:gsub("%.?0+$", "")
		end

		if sign == 1 and options and options.showSign then
			str = "+" .. str
		end

		return str .. siPrefix
	end
end

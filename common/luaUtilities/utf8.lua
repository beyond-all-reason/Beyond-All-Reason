-- VENDORED FROM: https://github.com/blitmap/lua-utf8-simple/blob/master/utf8_simple.lua
--
-- ABNF from RFC 3629
--
-- UTF8-octets = *( UTF8-char )
-- UTF8-char = UTF8-1 / UTF8-2 / UTF8-3 / UTF8-4
-- UTF8-1 = %x00-7F
-- UTF8-2 = %xC2-DF UTF8-tail
-- UTF8-3 = %xE0 %xA0-BF UTF8-tail / %xE1-EC 2( UTF8-tail ) /
-- %xED %x80-9F UTF8-tail / %xEE-EF 2( UTF8-tail )
-- UTF8-4 = %xF0 %x90-BF 2( UTF8-tail ) / %xF1-F3 3( UTF8-tail ) /
-- %xF4 %x80-8F 2( UTF8-tail )
-- UTF8-tail = %x80-BF

-- 0xxxxxxx                            | 007F   (127)
-- 110xxxxx	10xxxxxx                   | 07FF   (2047)
-- 1110xxxx	10xxxxxx 10xxxxxx          | FFFF   (65535)
-- 11110xxx	10xxxxxx 10xxxxxx 10xxxxxx | 10FFFF (1114111)

local pattern = '[%z\1-\127\194-\244][\128-\191]*'
local positionPattern = '()' .. pattern .. '()'

-- helper function
local posrelat =
	function (pos, len)
		if pos < 0 then
			pos = len + pos + 1
		end

		return pos
	end

local utf8 = {}

-- THE MEAT

-- maps f over s's utf8 characters f can accept args: (visual_index, utf8_character, byte_index)
utf8.map =
	function (s, f, no_subs)
		local i = 0

		if no_subs then
			for b, e in s:gmatch('()' .. pattern .. '()') do
				i = i + 1
				local c = e - b
				f(i, c, b)
			end
		else
			for b, c in s:gmatch('()(' .. pattern .. ')') do
				i = i + 1
				f(i, c, b)
			end
		end
	end

-- THE REST

-- generator for the above -- to iterate over all utf8 chars
utf8.chars =
	function (s, no_subs)
		return coroutine.wrap(function () return utf8.map(s, coroutine.yield, no_subs) end)
	end

-- returns the number of characters in a UTF-8 string
utf8.len =
	function (s)
		-- count the number of non-continuing bytes
		return select(2, s:gsub('[^\128-\193]', ''))
	end

-- replace all utf8 chars with mapping
utf8.replace =
	function (s, map)
		return s:gsub(pattern, map)
	end

-- reverse a utf8 string
utf8.reverse =
	function (s)
		-- reverse the individual greater-than-single-byte characters
		s = s:gsub(pattern, function (c) return #c > 1 and c:reverse() end)

		return s:reverse()
	end

-- strip non-ascii characters from a utf8 string
utf8.strip =
	function (s)
		return s:gsub(pattern, function (c) return #c > 1 and '' end)
	end

-- like string.sub() but i, j are utf8 strings
-- a utf8-safe string.sub()
utf8.sub =
	function (s, i, j)
		local l = utf8.len(s)

		i =       posrelat(i, l)
		j = j and posrelat(j, l) or l

		if i < 1 then i = 1 end
		if j > l then j = l end

		if i > j then return '' end

		-- walks the characters directly; utf8.chars would make a coroutine per call
		local count, first = 0, 1
		for b, e in s:gmatch(positionPattern) do
			count = count + 1
			if count == i then
				first = b
			end
			if count == j then
				return string.sub(s, first, e - 1)
			end
		end

		-- utf8.len counts lead bytes the pattern does not match (\245-\255)
		error("utf8.sub: malformed UTF-8 string")
	end

-- upper-case form of each lower-case letter outside ASCII
local upperOf = {
	['\195\191'] = '\197\184', -- y with diaeresis
	['\196\177'] = 'I',        -- dotless i
	['\207\130'] = '\206\163', -- final sigma
}

-- maps every step-th code point from first to last to the one offset below it
local addUpper =
	function (first, last, offset, step)
		local encode = function (code)
			return string.char(192 + math.floor(code / 64), 128 + code % 64)
		end

		for code = first, last, step or 1 do
			upperOf[encode(code)] = encode(code - offset)
		end
	end

-- Latin-1 Supplement, without the division sign
addUpper(0x00E0, 0x00F6, 32)
addUpper(0x00F8, 0x00FE, 32)
-- Latin Extended-A
addUpper(0x0101, 0x012F, 1, 2)
addUpper(0x0133, 0x0137, 1, 2)
addUpper(0x013A, 0x0148, 1, 2)
addUpper(0x014B, 0x0177, 1, 2)
addUpper(0x017A, 0x017E, 1, 2)
-- Greek
addUpper(0x03AC, 0x03AC, 38)
addUpper(0x03AD, 0x03AF, 37)
addUpper(0x03B1, 0x03C1, 32)
addUpper(0x03C3, 0x03CB, 32)
addUpper(0x03CC, 0x03CC, 64)
addUpper(0x03CD, 0x03CE, 63)
-- Cyrillic
addUpper(0x0430, 0x044F, 32)
addUpper(0x0450, 0x045F, 80)
addUpper(0x0461, 0x0481, 1, 2)
addUpper(0x048B, 0x04BF, 1, 2)
addUpper(0x04C2, 0x04CE, 1, 2)
addUpper(0x04CF, 0x04CF, 15)
addUpper(0x04D1, 0x04FF, 1, 2)

-- colour bytes after each of the engine's inline colour codes
local colorBytes = { ['\17'] = 3, ['\18'] = 8, ['\254'] = 8, ['\255'] = 3 }

-- string.upper() for Latin, Greek and Cyrillic; inline colour codes stay as they are
utf8.upper =
	function (s)
		if not s:find('[\17\18\128-\255]') then
			return s:upper()
		end

		local parts = {}
		local from = 1
		while from <= #s do
			local code = s:find('[\17\18\254\255]', from) or #s + 1
			parts[#parts + 1] = s:sub(from, code - 1):gsub('[\195-\211][\128-\191]', upperOf):upper()
			from = code + 1 + (colorBytes[s:sub(code, code)] or 0)
			parts[#parts + 1] = s:sub(code, from - 1)
		end

		return table.concat(parts)
	end

return utf8

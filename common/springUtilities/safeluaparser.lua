--[[
    File: safeluaparser.lua
    Description: This file contains the implementation of a safe Lua table parser.
                 The `safeLuaTableParser` function parses Lua table-like strings into Lua tables,
                 while handling potential errors and ensuring safety by avoiding execution of arbitrary code.

    License: GPLv2 
    Usage: 
        local parsedTable, err = safeLuaTableParser("{key = 'value', nested = {subkey = 123}}")
        if not err then
            print("Parsed successfully!")
        else
            print("Error: " .. err)
        end
]]

-- TODO:
-- [x] Handle the case where a single table is returned from the input string, e.g:
-- return {key = "value" }
-- [x] Handle function definitions, by returning them as a string,
-- func = function() return true end
-- Should become:
-- func = "function() return true end"
-- [x] Handle in-place function executions, by also returning them as a string:
-- func = (function() return true end)()
-- Should become:
-- func = "(function() return true end)()"
-- [x] wrap the whole safeLuaTableParser in a pcall and return an empty table on failure
--

-- Internal parser function that does the actual parsing
local function _safeLuaTableParserInternal(text)
	if not text or type(text) ~= "string" then
		return nil, "Invalid input: expected string"
	end

	local pos = 1
	local len = #text

	-- Skip whitespace and comments
	local function skipWhitespaceAndComments()
		while pos <= len do
			local char = text:sub(pos, pos)
			if char:match("%s") then
				pos = pos + 1
			elseif text:sub(pos, pos + 1) == "--" then
				-- Check if this is a block comment --[[...]]
				if pos + 3 <= len and text:sub(pos + 2, pos + 2) == "[" then
					-- This might be a block comment, check for opening pattern
					local blockStart = pos + 2
					local equalCount = 0
					local checkPos = blockStart + 1

					-- Count equals after first '['
					while checkPos <= len and text:sub(checkPos, checkPos) == "=" do
						equalCount = equalCount + 1
						checkPos = checkPos + 1
					end

					-- Check for second '['
					if checkPos <= len and text:sub(checkPos, checkPos) == "[" then
						-- This is a block comment --[=*[...]=*]
						pos = checkPos + 1
						local closePattern = "]" .. string.rep("=", equalCount) .. "]"

						-- Find the matching closing pattern
						local found = false
						while pos <= len - #closePattern + 1 do
							if text:sub(pos, pos + #closePattern - 1) == closePattern then
								pos = pos + #closePattern
								found = true
								break
							end
							pos = pos + 1
						end

						if not found then
							-- Unterminated block comment, skip to end
							pos = len + 1
						end
					else
						-- Not a block comment, treat as line comment
						while pos <= len and text:sub(pos, pos) ~= "\n" do
							pos = pos + 1
						end
					end
				else
					-- Regular line comment
					while pos <= len and text:sub(pos, pos) ~= "\n" do
						pos = pos + 1
					end
				end
			else
				break
			end
		end
	end

	local escapes = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v" }

	-- Parse a string literal
	local function parseString()
		local quote = text:sub(pos, pos)
		if quote ~= '"' and quote ~= "'" then
			return nil, "Expected string"
		end

		pos = pos + 1
		local result = ""

		while pos <= len do
			local char = text:sub(pos, pos)
			if char == quote then
				pos = pos + 1
				return result
			elseif char == "\\" then
				pos = pos + 1
				if pos <= len then
					local digits = text:match("^%d%d?%d?", pos)
					if digits then
						result = result .. string.char(tonumber(digits))
						pos = pos + #digits
					else
						local escaped = text:sub(pos, pos)
						result = result .. (escapes[escaped] or escaped)
						pos = pos + 1
					end
				end
			else
				result = result .. char
				pos = pos + 1
			end
		end

		return nil, "Unterminated string"
	end

	-- Parse a long string literal [[...]]
	local function parseLongString()
		-- We expect to be at the first '['
		if pos > len or text:sub(pos, pos) ~= "[" then
			return nil, "Expected '['"
		end

		-- Count the number of '=' characters between the brackets
		pos = pos + 1
		local equalCount = 0

		-- Count equals after first '['
		while pos <= len and text:sub(pos, pos) == "=" do
			equalCount = equalCount + 1
			pos = pos + 1
		end

		-- Expect second '['
		if pos > len or text:sub(pos, pos) ~= "[" then
			return nil, "Expected second '[' in long string"
		end
		pos = pos + 1
		pos = pos + #(text:match("^\r?\n", pos) or "") -- a line break right after the opening is not part of the string

		-- Build the closing pattern
		local closePattern = "]" .. string.rep("=", equalCount) .. "]"

		local result = ""
		local contentStart = pos

		-- Find the matching closing bracket sequence
		while pos <= len do
			if text:sub(pos, pos) == "]" then
				-- Check if this is our closing pattern
				if pos + #closePattern - 1 <= len and text:sub(pos, pos + #closePattern - 1) == closePattern then
					-- Found the end
					result = text:sub(contentStart, pos - 1)
					pos = pos + #closePattern
					return result
				end
			end
			pos = pos + 1
		end

		return nil, "Unterminated long string"
	end

	-- Parse a number
	local function parseNumber()
		-- the sign stays out of tonumber, which can read "-0x10" as 4294967280
		local sign = text:sub(pos, pos) == "-" and "-" or ""
		local start = pos + #sign
		local token = text:match("^[%d.]+[eE][+-]?%d+", start) or text:match("^%.?%d[%w.]*", start)
		local num = token and tonumber(token)
		if not num then
			return nil, "Invalid number: " .. (token or sign)
		end
		pos = start + #token
		return sign == "-" and -num or num
	end

	-- Parse an identifier/key
	local function parseIdentifier()
		local start = pos
		local char = text:sub(pos, pos)

		if not (char:match("%a") or char == "_") then
			return nil, "Invalid identifier start"
		end

		while pos <= len do
			char = text:sub(pos, pos)
			if char:match("%w") or char == "_" then
				pos = pos + 1
			else
				break
			end
		end

		return text:sub(start, pos - 1)
	end

	-- Forward declaration
	local parseValue

	-- Where the expression at start ends: the first match of pattern up to which Lua compiles it. Nothing is run.
	local function findCompiledEnd(start, from, pattern)
		local _, stop = text:find(pattern, from)
		while stop and not loadstring("return " .. text:sub(start, stop)) do
			_, stop = text:find(pattern, stop + 1)
		end
		return stop
	end

	-- Parse a function definition and return it as a string
	local function parseFunction()
		local start = pos

		-- We expect to be at the beginning of "function"
		if pos + 7 > len or text:sub(pos, pos + 7) ~= "function" then
			return nil, "Expected 'function'"
		end

		local stop = findCompiledEnd(start, pos + 8, "%f[%w_]end%f[^%w_]")
		if not stop then
			return nil, "Unterminated function"
		end

		pos = stop + 1
		return text:sub(start, stop)
	end

	-- Parse an in-place function execution: (function() ... end)()
	local function parseInPlaceFunctionExecution()
		local start = pos

		-- We expect to be at the beginning of "("
		if text:sub(pos, pos) ~= "(" then
			return nil, "Expected '('"
		end

		pos = pos + 1 -- Skip "("
		skipWhitespaceAndComments()

		-- Check if this is a function
		if text:sub(pos, pos + 7) ~= "function" then
			return nil, "Expected 'function' after '('"
		end

		-- Parse the function
		local functionStr, err = parseFunction()
		if not functionStr then
			return nil, err
		end

		skipWhitespaceAndComments()

		-- Expect closing parenthesis
		if pos > len or text:sub(pos, pos) ~= ")" then
			return nil, "Expected ')' after function"
		end
		pos = pos + 1

		skipWhitespaceAndComments()

		-- Expect opening parenthesis for function call
		if pos > len or text:sub(pos, pos) ~= "(" then
			return nil, "Expected '(' for function call"
		end

		local stop = findCompiledEnd(start, pos + 1, "%)")
		if not stop then
			return nil, "Unterminated function call"
		end

		pos = stop + 1
		return text:sub(start, stop)
	end

	-- Parse a table
	local function parseTable()
		local result = {}
		local arrayIndex = 1

		skipWhitespaceAndComments()
		if pos > len or text:sub(pos, pos) ~= "{" then
			return nil, "Expected '{'"
		end
		pos = pos + 1

		skipWhitespaceAndComments()

		-- Empty table
		if pos <= len and text:sub(pos, pos) == "}" then
			pos = pos + 1
			return result
		end

		while pos <= len do
			skipWhitespaceAndComments()

			if pos > len then
				return nil, "Unexpected end of input"
			end

			if text:sub(pos, pos) == "}" then
				pos = pos + 1
				return result
			end

			local key, value, err
			local char = text:sub(pos, pos)

			-- Check for explicit key
			if char == "[" then
				-- Bracketed key [key] = value
				pos = pos + 1
				skipWhitespaceAndComments()

				key, err = parseValue()
				if not key then
					return nil, err
				end

				skipWhitespaceAndComments()
				if pos > len or text:sub(pos, pos) ~= "]" then
					return nil, "Expected ']'"
				end
				pos = pos + 1

				skipWhitespaceAndComments()
				if pos > len or text:sub(pos, pos) ~= "=" then
					return nil, "Expected '=' after key"
				end
				pos = pos + 1
			elseif char:match("%a") or char == "_" then
				-- Identifier key
				local identifierStart = pos
				local identifier = parseIdentifier()
				if not identifier then
					return nil, "Invalid identifier"
				end

				skipWhitespaceAndComments()
				if pos <= len and text:sub(pos, pos) == "=" then
					-- It's a key = value pair
					pos = pos + 1
					key = identifier
				else
					-- It's just a value (identifier as string)
					key = arrayIndex
					arrayIndex = arrayIndex + 1
					-- Reset position to parse the identifier as a value
					pos = identifierStart
				end
			else
				-- Array element
				key = arrayIndex
				arrayIndex = arrayIndex + 1
			end

			skipWhitespaceAndComments()
			value, err = parseValue()
			if not value and err then
				return nil, err
			end

			result[key] = value

			skipWhitespaceAndComments()
			if pos <= len then
				char = text:sub(pos, pos)
				if char == "," or char == ";" then
					pos = pos + 1
				elseif char == "}" then
					-- Will be handled in next iteration
				else
					return nil, string.format("Expected ',' or '}', got '%s' at pos %d", char, pos)
				end
			end
		end

		return nil, "Unterminated table"
	end

	-- Parse any value
	parseValue = function()
		skipWhitespaceAndComments()

		if pos > len then
			return nil, "Unexpected end of input"
		end

		local char = text:sub(pos, pos)

		-- String
		if char == '"' or char == "'" then
			return parseString()

		-- Long string [[...]]
		elseif char == "[" then
			-- Check if this is a long string (starts with '[' followed by optional '=' and another '[')
			local nextPos = pos + 1
			local isLongString = false

			-- Skip any '=' characters
			while nextPos <= len and text:sub(nextPos, nextPos) == "=" do
				nextPos = nextPos + 1
			end

			-- Check if we have another '[' after the equals
			if nextPos <= len and text:sub(nextPos, nextPos) == "[" then
				isLongString = true
			end

			if isLongString then
				return parseLongString()
			else
				return nil, "Unexpected character: " .. char
			end

		-- Number
		elseif char:match("%d") or char == "-" or char == "." then
			return parseNumber()

		-- Table
		elseif char == "{" then
			return parseTable()

		-- In-place function execution: (function() ... end)()
		elseif char == "(" then
			return parseInPlaceFunctionExecution()

		-- Boolean or nil
		elseif char:match("%a") then
			local identifier = parseIdentifier()
			if identifier == "true" then
				return true
			elseif identifier == "false" then
				return false
			elseif identifier == "nil" then
				return nil
			elseif identifier == "function" then
				-- Reset position to start of "function" keyword
				pos = pos - #identifier
				return parseFunction()
			else
				-- Treat as string literal (unquoted identifier)
				return identifier
			end
		else
			return nil, "Unexpected character: " .. char
		end
	end

	-- First, check if the input starts with "return"
	skipWhitespaceAndComments()

	-- Check for "return" keyword at the beginning
	if pos <= len - 5 and text:sub(pos, pos + 5) == "return" then
		-- Check if it's followed by whitespace or a valid character
		local nextPos = pos + 6
		if nextPos > len or text:sub(nextPos, nextPos):match("%s") or text:sub(nextPos, nextPos) == "{" then
			pos = pos + 6 -- Skip "return"
			skipWhitespaceAndComments()
		end
	end

	local result, err = parseValue()
	if err then
		return nil, err
	end

	-- Make sure we've consumed all input (except trailing whitespace/comments)
	skipWhitespaceAndComments()
	if pos <= len then
		return nil, "Unexpected trailing content"
	end

	return result
end

-- Public safe parser function that wraps the internal parser with pcall
local function safeLuaTableParser(text)
	local success, result, err = pcall(_safeLuaTableParserInternal, text)

	if success then
		-- Internal function succeeded, return its result
		if result then
			return result, err
		else
			-- Internal function returned nil with error message
			return {}, err or "Parse failed"
		end
	else
		-- pcall failed, return empty table
		return {}, "Parser error: " .. tostring(result)
	end
end

return { SafeLuaTableParser = safeLuaTableParser }

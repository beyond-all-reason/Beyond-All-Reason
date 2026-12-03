-- Recipe: a chain's descriptor list as one short text, and back. The gadget publishes the text and the unsynced side
-- parses it instead of regenerating the chain from the seed (a searched chain cannot be regenerated from the seed).
--
-- Format (version tag first, no whitespace):
--   recipe  := "R1:" list
--   value   := list | object | number | boolean | word
--   list    := "[" [ value { "," value } ] "]"           tables whose keys are 1..n (also the empty table)
--   object  := "{" key "=" value { "," key "=" value } "}"   tables with string keys, keys sorted ascending
--   number  := string.format("%.9g", x)                    e.g. 1, -0.5, 3.14159274, 1e-05, 1.5e+20
--   boolean := "true" | "false"
--   word    := [%w_]+ not starting with a digit and not "true"/"false"   (kind names, closing, mode, ...)
-- Example: R1:[{band=192,closing=central,cx=1024,kind=rotate,rot=3.14159274,source=1},{angle=0.5,kind=reflect}]
-- Numbers that are exactly representable in float32 (or came out of the generator) survive the round trip so that
-- Transform.signature (which also prints %.9g) is the same before and after.

local Recipe = {}

local VERSION_TAG = "R1:"
local MAX_DEPTH = 64 -- nesting limit of the parser (real chains nest 3 levels)

local format = string.format
local huge = math.huge

-- ===========================================================================================================
-- Serialize
-- ===========================================================================================================

-- Text of a number: %.9g, rejecting values the format cannot carry.
-- Params: value (number), path (where it sits, for the error message). Returns: string.
local function numberText(value, path)
	if value ~= value or value == huge or value == -huge then
		error("recipe: cannot serialize non-finite number at " .. path, 0)
	end
	return format("%.9g", value)
end

-- Text of a string value: only plain words are allowed.
-- Params: value (string), path. Returns: the same string.
local function wordText(value, path)
	if not value:match("^[%a_][%w_]*$") or value == "true" or value == "false" then
		error("recipe: string '" .. value .. "' at " .. path .. " is not a plain word", 0)
	end
	return value
end

-- Text of any supported value (number, boolean, word, array table, string-keyed table), recursively.
-- Params: value, path (for error messages), depth. Returns: string.
local function valueText(value, path, depth)
	local valueType = type(value)
	if valueType == "number" then
		return numberText(value, path)
	elseif valueType == "boolean" then
		return value and "true" or "false"
	elseif valueType == "string" then
		return wordText(value, path)
	elseif valueType ~= "table" then
		error("recipe: cannot serialize a " .. valueType .. " at " .. path, 0)
	end
	if depth > MAX_DEPTH then
		error("recipe: nesting too deep at " .. path, 0)
	end

	local count, stringKeys = 0, {}
	for key in pairs(value) do
		count = count + 1
		if type(key) == "string" then
			stringKeys[#stringKeys + 1] = key
		end
	end

	local parts = {}
	if #stringKeys == 0 then
		-- array: keys must be exactly 1..count (the empty table is the empty array)
		for index = 1, count do
			if value[index] == nil then
				error("recipe: table at " .. path .. " is neither an array nor string keyed", 0)
			end
			parts[index] = valueText(value[index], path .. "[" .. index .. "]", depth + 1)
		end
		return "[" .. table.concat(parts, ",") .. "]"
	end

	if #stringKeys ~= count then
		error("recipe: table at " .. path .. " mixes string and other keys", 0)
	end
	table.sort(stringKeys)
	for index, key in ipairs(stringKeys) do
		if not key:match("^[%a_][%w_]*$") then
			error("recipe: key '" .. key .. "' at " .. path .. " is not a plain word", 0)
		end
		parts[index] = key .. "=" .. valueText(value[key], path .. "." .. key, depth + 1)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- Writes a descriptor list as recipe text.
-- Params: descriptors (list of step descriptors, as Generate.descriptors / Search.run return them).
-- Returns: the text "R1:[...]". Raises an error for values the format cannot carry (nan, inf, odd strings, functions).
function Recipe.serialize(descriptors)
	if type(descriptors) ~= "table" then
		error("recipe: serialize wants a descriptor list, got " .. type(descriptors), 2)
	end
	local ok, textOrError = pcall(valueText, descriptors, "chain", 0)
	if not ok then
		error(textOrError, 2)
	end
	return VERSION_TAG .. textOrError
end

-- ===========================================================================================================
-- Parse
-- ===========================================================================================================

-- Reads one number token (already known to start like a number) into a finite number.
-- Params: token (string), position (index of its first character, for the message). Returns: number.
local function numberFromToken(token, position)
	local valid = token:match("^-?%d+$")
		or token:match("^-?%d+%.%d*$")
		or token:match("^-?%d+[eE][+-]?%d+$")
		or token:match("^-?%d+%.%d*[eE][+-]?%d+$")
	local value = valid and tonumber(token)
	if not value or value ~= value or value == huge or value == -huge then
		error(format("recipe: bad number '%s' at position %d", token, position), 0)
	end
	return value
end

-- Recursive descent reader over a recipe text. `text` is the whole string, `position` the next unread index.
-- Each readX function returns its value and leaves `position` after what it consumed; errors are raised as plain
-- strings (Recipe.parse turns them into nil, message).
local function newReader(text)
	local reader = { text = text, position = #VERSION_TAG + 1 }

	-- Raises a parse error naming the position and what was found there.
	local function fail(message)
		local found = reader.position <= #text and ("'" .. text:sub(reader.position, reader.position) .. "'")
			or "end of text"
		error(format("recipe: %s at position %d (found %s)", message, reader.position, found), 0)
	end

	-- Consumes the given single character or fails.
	local function expect(char)
		if text:sub(reader.position, reader.position) ~= char then
			fail("expected '" .. char .. "'")
		end
		reader.position = reader.position + 1
	end

	local readValue

	-- Reads "[v,v,...]" into an array table.
	local function readList(depth)
		expect("[")
		local list = {}
		if text:sub(reader.position, reader.position) == "]" then
			reader.position = reader.position + 1
			return list
		end
		while true do
			list[#list + 1] = readValue(depth + 1)
			local char = text:sub(reader.position, reader.position)
			reader.position = reader.position + 1
			if char == "]" then
				return list
			elseif char ~= "," then
				reader.position = reader.position - 1
				fail("expected ',' or ']'")
			end
		end
	end

	-- Reads "{key=v,key=v,...}" into a string-keyed table (keys must be unique and ascending).
	local function readObject(depth)
		expect("{")
		local object = {}
		local previousKey
		if text:sub(reader.position, reader.position) == "}" then
			fail("empty object")
		end
		while true do
			local key = text:match("^[%a_][%w_]*", reader.position)
			if not key then
				fail("expected a key")
			end
			if previousKey and key <= previousKey then
				fail("key '" .. key .. "' is duplicated or out of order")
			end
			previousKey = key
			reader.position = reader.position + #key
			expect("=")
			object[key] = readValue(depth + 1)
			local char = text:sub(reader.position, reader.position)
			reader.position = reader.position + 1
			if char == "}" then
				return object
			elseif char ~= "," then
				reader.position = reader.position - 1
				fail("expected ',' or '}'")
			end
		end
	end

	-- Reads any value: a list, an object, a number, true / false or a plain word.
	readValue = function(depth)
		if depth > MAX_DEPTH then
			fail("nesting too deep")
		end
		local char = text:sub(reader.position, reader.position)
		if char == "[" then
			return readList(depth)
		elseif char == "{" then
			return readObject(depth)
		end
		local start = reader.position
		local token = text:match("^[%w_%.%+%-]+", start)
		if not token then
			fail("unexpected character")
		end
		reader.position = start + #token
		if token:match("^[%d%-]") then
			return numberFromToken(token, start)
		elseif token == "true" then
			return true
		elseif token == "false" then
			return false
		elseif token == "inf" or token == "nan" then
			reader.position = start
			fail("non-finite number '" .. token .. "'")
		elseif token:match("^[%a_][%w_]*$") then
			return token
		end
		reader.position = start
		fail("unexpected token '" .. token .. "'")
	end

	reader.readList = readList
	reader.fail = fail
	return reader
end

-- Reads recipe text back into a descriptor list.
-- Params: text (string as written by Recipe.serialize; surrounding whitespace is ignored).
-- Returns: the descriptor list (same structure: arrays as 1..n tables, numbers via tonumber), or nil, errorMessage
-- when the text is not a valid recipe (unknown version, bad syntax, unbalanced brackets, trailing garbage). Never raises.
function Recipe.parse(text)
	if type(text) ~= "string" then
		return nil, "recipe: text expected, got " .. type(text)
	end
	text = text:match("^%s*(.-)%s*$")
	if text:sub(1, #VERSION_TAG) ~= VERSION_TAG then
		return nil, "recipe: unknown version tag (expected '" .. VERSION_TAG .. "' at the start)"
	end
	local ok, resultOrError = pcall(function()
		local reader = newReader(text)
		local descriptors = reader.readList(1)
		if reader.position <= #text then
			reader.fail("trailing garbage")
		end
		return descriptors
	end)
	if not ok then
		return nil, tostring(resultOrError)
	end
	return resultOrError
end

return Recipe

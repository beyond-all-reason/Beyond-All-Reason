-- Lua 5.1 backwards compatibility
---@param ... any
---@return table
table.pack = table.pack or function(...)
	return { n = select("#", ...), ... }
end

if not table.copy then
	local pairs, type = pairs, type

	---@param tbl table
	---@return table
	local function copy(tbl)
		local result = {}
		for key, value in pairs(tbl) do
			if type(value) == "table" then
				result[key] = copy(value)
			else
				result[key] = value
			end
		end
		return result
	end

	table.copy = copy
end

if not table.shallowCopy then
	---Returns a copy of the table that shares its subtables, unlike `table.copy`.
	---@generic K, V
	---@param tbl table<K, V>
	---@return table<K, V>
	function table.shallowCopy(tbl)
		local result = {}
		for key, value in pairs(tbl) do
			result[key] = value
		end
		return result
	end
end

if not table.merge then
	---Return a new table of values from mergeData recursively merged into
	---mergeTarget, using deep copies. When there is a conflict, values in
	---mergeData take precedence.
	---@param mergeTarget table
	---@param mergeData table
	---@return table
	function table.merge(mergeTarget, mergeData)
		local new = table.copy(mergeTarget)
		for key, value in pairs(mergeData) do
			if type(value) ~= "table" then
				new[key] = value
			elseif type(new[key]) == "table" then
				new[key] = table.merge(new[key], value)
			else
				new[key] = table.copy(value)
			end
		end
		return new
	end
end

if not table.mergeInPlace then
	---Recursively in-place merge values from mergeData into mergeTarget. When
	---there is a conflict, values in mergeData take precedence.
	---@param mergeTarget table
	---@param mergeData table
	---@param deep? boolean if true, deep copy tables coming from mergeData (default: false)
	---@return table mergeTarget
	function table.mergeInPlace(mergeTarget, mergeData, deep)
		deep = deep or false
		for key, value in pairs(mergeData) do
			if type(value) == "table" and type(mergeTarget[key] or false) == "table" then
				table.mergeInPlace(mergeTarget[key], value, deep)
			elseif type(value) == "table" and deep then
				mergeTarget[key] = table.copy(value)
			else
				mergeTarget[key] = value
			end
		end
		return mergeTarget
	end
end

if not table.sortStable then
	local function compareDefault(a, b)
		return a < b
	end

	---Sorts list elements in a given order, *in-place*, from `list[1]` to `list[#list]`.
	---This method preserves elements' original order when possible, unlike `table.sort`.
	---@generic T
	---@param tbl T[]
	---@param compare? fun(a: T, b: T) : boolean|nil where true := less than, false := greater than, nil := equal to
	table.sortStable = function(tbl, compare)
		if not compare then
			compare = compareDefault
		end

		local originalIndex = {}
		for index = 1, #tbl do
			originalIndex[tbl[index]] = index
		end
		table.sort(tbl, function(a, b)
			local comparison = compare(a, b)
			if comparison ~= nil then
				return comparison
			end
			return originalIndex[a] < originalIndex[b]
		end)
	end
end

if not table.ensureTable then
	---Ensures a table exists at the specified key, creating one if needed.
	---@param tbl table
	---@param key any
	---@return table nested in tbl at key
	function table.ensureTable(tbl, key)
		local sub = tbl[key]
		if sub == nil then
			sub = {}
			tbl[key] = sub
		elseif type(sub) ~= "table" then
			error("existing entry is not a table")
		end
		return sub
	end
end

if not table.toString then
	local stringRep = string.rep
	local tableSort = table.sort
	local DEFAULT_INDENT_STEP = 2

	local function tableToString(tbl, options, _seen, _depth, _keySort) end

	-- table.toString of each non-number key in the sort in progress
	local NO_KEY_STRINGS = {}
	local keyStrings = NO_KEY_STRINGS

	local function keyCmp(a, b)
		local ta = type(a)
		local tb = type(b)

		-- numbers always sort before other keys
		-- compare pairs of numbers directly
		-- for everything else, convert to string first
		if ta == "number" and tb == "number" then
			return a < b
		elseif ta == "number" and tb ~= "number" then
			return true
		elseif tb == "number" and ta ~= "number" then
			return false
		else
			return keyStrings[a] < keyStrings[b]
		end
	end

	local tableConcat = table.concat

	---@class TableToStringOptions
	---@field pretty boolean? Whether to add newlines and indentation (default: false)
	---@field indent number? If pretty=true, the number of spaces to indent by at each indent step (default: 2)
	---@field keyCmp (fun(a: any, b: any): boolean)? Custom comparison function for sorting keys, used instead of the default comparison based on `table.toString(key)`

	---Recursively turns a table into a string, suitable for printing.
	---
	---All types of keys and values are valid. How some special types are handled:
	--- * functions and userdata are printed with `tostring`, so a function prints its address, which differs between runs
	--- * each table is printed once: any later reference to it, shared or cyclic, is turned into "<recursive_reference>"
	--- * keys that are not strings or numbers (tables, functions, etc) are first run through table.toString
	---
	---In order to keep the output deterministic, keys are sorted.
	---@param tbl table
	---@param options TableToStringOptions?
	---@return string
	tableToString = function(tbl, options, _seen, _depth, _keySort)
		local inputType = type(tbl)

		if inputType == "string" then
			return '"' .. tbl .. '"'
		elseif inputType == "userdata" then
			return tostring(tbl) or "<userdata>"
		elseif inputType ~= "table" then
			return tostring(tbl)
		end

		_seen = _seen or {}
		_depth = _depth or 0
		_keySort = _keySort or { owners = {}, texts = {} }

		if _seen[tbl] then
			return "<recursive_reference>"
		end

		_seen[tbl] = true

		local keys = {}
		local keyCount = 0
		for key in pairs(tbl) do
			keyCount = keyCount + 1
			keys[keyCount] = key
		end
		if options and options.keyCmp then
			tableSort(keys, options.keyCmp)
		else
			local owners, texts = _keySort.owners, _keySort.texts
			owners[tbl] = true
			for i = 1, keyCount do
				local key = keys[i]
				if type(key) ~= "number" and not texts[key] then
					-- not _seen: the order must not depend on what was printed before
					local keySeen = type(key) == "table" and table.shallowCopy(owners) or nil
					texts[key] = tableToString(key, nil, keySeen, nil, _keySort)
				end
			end
			owners[tbl] = nil
			keyStrings = texts
			tableSort(keys, keyCmp)
			keyStrings = NO_KEY_STRINGS
		end

		local indent = (options and options.indent) or DEFAULT_INDENT_STEP
		local pretty = options and options.pretty

		local parts = {}
		local n = 0

		n = n + 1
		parts[n] = "{"
		if keyCount > 0 and pretty then
			n = n + 1
			parts[n] = "\n"
		end
		for i = 1, keyCount do
			local key = keys[i]
			if pretty then
				n = n + 1
				parts[n] = stringRep(" ", (_depth + 1) * indent)
			end
			if key ~= i then
				local keyType = type(key)
				if keyType == "string" then
					n = n + 1
					parts[n] = key
					n = n + 1
					parts[n] = "="
				elseif keyType == "number" then
					n = n + 1
					parts[n] = "["
					n = n + 1
					parts[n] = tostring(key)
					n = n + 1
					parts[n] = "]="
				else
					n = n + 1
					parts[n] = "["
					n = n + 1
					parts[n] = tableToString(key, options, _seen, nil, _keySort)
					n = n + 1
					parts[n] = "]="
				end
			end
			n = n + 1
			parts[n] = tableToString(tbl[key], options, _seen, _depth + 1, _keySort)
			if i < keyCount or pretty then
				n = n + 1
				parts[n] = ","
			end
			if pretty then
				n = n + 1
				parts[n] = "\n"
			end
		end
		if keyCount > 0 and pretty then
			n = n + 1
			parts[n] = stringRep(" ", _depth * indent)
		end
		n = n + 1
		parts[n] = "}"

		return tableConcat(parts)
	end

	table.toString = tableToString
end

if not table.invert then
	---@generic K, V
	---@param tbl table<K, V>
	---@return table<V, K>
	function table.invert(tbl)
		local inverted = {}
		for key, value in pairs(tbl) do
			inverted[value] = key
		end
		return inverted
	end
end

if not table.getUniqueArray then
	local sort, floor = table.sort, math.floor

	local lookup = {}
	local function sortLookup(a, b)
		return lookup[a] < lookup[b]
	end

	---Produces a new table that contains no duplicate and/or non-sequence-able entries.
	---
	---Values with non-integer keys are _ignored_. Values with integer keys are _sorted_.
	---
	---The final/sorted array forms a compact sequence with no gaps so can have new keys.
	---@param tbl table may contain array, hash, or mixed data and can have gaps
	---@return table sequence containing only unique entries, ordered by their integer indices
	function table.getUniqueArray(tbl)
		local unique, count = {}, 0
		local invert = {}

		-- Iterate the hash part to pull hashed integer keys back into the array part.
		for index, option in pairs(tbl) do
			if type(index) == "number" and index >= 1 and index == floor(index) then
				if not invert[option] then
					count = count + 1
					unique[count] = option
					invert[option] = index
				elseif invert[option] > index then
					invert[option] = index
				end
			end
		end

		lookup = invert
		sort(unique, sortLookup)

		return unique
	end
end

if not table.append then
	---@generic V
	---@param appendTarget V[]
	---@param appendData V[]
	function table.append(appendTarget, appendData)
		local n = #appendTarget
		for i = 1, #appendData do
			n = n + 1
			appendTarget[n] = appendData[i]
		end
	end
end

if not table.count then
	---Count the number of values in table.
	---Note that this always works, whereas the default length operator (#table)
	---only works if the table is a Lua sequence (i.e. indexes form a contiguous
	---sequence starting from 1).
	---@param tbl table
	---@return number
	function table.count(tbl)
		local count = 0
		for _ in pairs(tbl) do
			count = count + 1
		end
		return count
	end
end

if not table.isEmpty then
	---Check if the table is empty.
	---@param tbl table
	---@return boolean
	function table.isEmpty(tbl)
		return next(tbl) == nil
	end
end

if not table.isNilOrEmpty then
	---Check if the table is empty.
	---@param tbl table
	---@return boolean
	function table.isNilOrEmpty(tbl)
		return tbl == nil or table.isEmpty(tbl)
	end
end

if not table.isCompactSequence then
	---Check that all values in the table form a compact sequence, 1..n, without gaps.
	---@param tbl table
	function table.isCompactSequence(tbl)
		local count = 0
		for _ in pairs(tbl) do
			count = count + 1
			if tbl[count] == nil then
				return false
			end
		end
		return true
	end
end

if not table.getKeyOf then
	---Find key of value in table.
	---Will always return the first key found, no matter if the table contains
	---multiple instances of the value.
	---@generic K, V
	---@param tbl table<K, V>
	---@param value V
	---@return K? # key if found, nil otherwise
	function table.getKeyOf(tbl, value)
		for key, v in pairs(tbl) do
			if v == value then
				return key
			end
		end
		return nil
	end
end

if not table.contains then
	---Check if value is in table.
	---@generic V
	---@param tbl table<any, V>
	---@param value V
	---@return boolean
	function table.contains(tbl, value)
		return table.getKeyOf(tbl, value) ~= nil
	end
end

if not table.sameArray then
	---Check if two arrays hold equal values in the same order.
	---@param tbl any[]
	---@param other any[]
	---@return boolean
	function table.sameArray(tbl, other)
		local count = #tbl
		if count ~= #other then
			return false
		end
		for index = 1, count do
			if tbl[index] ~= other[index] then
				return false
			end
		end
		return true
	end
end

if not table.keys then
	---Returns all keys of a table as an array, and the count of keys.
	---@generic K
	---@param tbl table<K, any>
	---@return K[] keys
	---@return number count
	function table.keys(tbl)
		local keys, count = {}, 0
		for key in pairs(tbl) do
			count = count + 1
			keys[count] = key
		end
		return keys, count
	end
end

if not table.toSet then
	---Returns a set of the values of a list: `{ [value] = true }`.
	---@generic V
	---@param list V[]
	---@return table<V, true>
	function table.toSet(list)
		local set = {}
		for _, value in ipairs(list) do
			set[value] = true
		end
		return set
	end
end

if not table.sortedKeys then
	---Returns the keys of a table as a sorted array.
	---@generic K
	---@param tbl table<K, any>
	---@param compare? fun(a: K, b: K): boolean passed to table.sort
	---@return K[]
	function table.sortedKeys(tbl, compare)
		local keys = table.keys(tbl)
		table.sort(keys, compare)
		return keys
	end
end

if not table.removeIf then
	---Remove values in table if they match the given predicate.
	---Leaves gaps in an array; use table.filterArray for those.
	---@generic V
	---@param tbl table<any, V>
	---@param predicate fun(value: V): boolean
	function table.removeIf(tbl, predicate)
		for key, value in pairs(tbl) do
			if predicate(value) then
				tbl[key] = nil
			end
		end
	end
end

if not table.removeAll then
	---Remove all instances of value in table.
	---Leaves gaps in an array; use table.filterArray for those.
	---@generic V
	---@param tbl table<any, V>
	---@param value V
	function table.removeAll(tbl, value)
		table.removeIf(tbl, function(v)
			return v == value
		end)
	end
end

if not table.removeFirst then
	---Remove first instance of value in table.
	---If table is a Lua sequence (i.e. indexes form a contiguous sequence
	---starting from 1), it will use `table.remove` to keep the sequence
	---contiguous, otherwise it will `nil` the instance.
	---@generic V
	---@param tbl V[]|table<any, V>
	---@param value V
	---@return boolean # true if a value was removed, false otherwise
	function table.removeFirst(tbl, value)
		-- first, try to handle the table as a proper Lua sequence
		-- this will fail as soon as there's a gap (missing integer index), but if
		-- the table is a sequence then we want to keep that property by using
		-- `table.remove` to keep the sequence intact without any gaps
		for index, v in ipairs(tbl) do
			if v == value then
				table.remove(tbl, index)
				return true
			end
		end

		-- otherwise, try to handle the table normally and simply `nil` the value
		local found = table.getKeyOf(tbl, value)
		if found ~= nil then
			tbl[found] = nil
			return true
		end

		return false
	end
end

if not table.shuffle then
	---Shuffle sequence using Knuth (Fisher–Yates) algorithm.
	---@param sequence any[] must be a Lua sequence (i.e. indexes form a contiguous sequence starting from 1), with the exception that we optionally allow starting from 0
	---@param firstIndex? 0|1 first index in the sequence (optional, default: 1)
	function table.shuffle(sequence, firstIndex)
		firstIndex = firstIndex or 1
		for i = firstIndex, #sequence - 1 do
			local j = math.random(i, #sequence)
			sequence[i], sequence[j] = sequence[j], sequence[i]
		end
	end
end

if not table.map then
	--- Applies a function to all elements of a table and returns a new table with the results.
	---@generic K, V, RV, RK
	---@param tbl table<K, V> The input table.
	---@param callback fun(value: V, key: K, tbl: table<K, V>): RV, RK The function to apply to each element. It receives three arguments: the element's value, its key, and the original table. It should return the new value, and optionally, a new key.
	---@return table<RK, RV> A new table containing the results of applying the callback to each element.
	function table.map(tbl, callback)
		local result = {}
		for k, v in pairs(tbl) do
			local mappedValue, mappedKey = callback(v, k, tbl)
			if mappedKey ~= nil then
				result[mappedKey] = mappedValue
			else
				result[k] = mappedValue
			end
		end
		return result
	end
end

if not table.reduce then
	--- Reduces a table to a single value by applying a function to each element in order.
	---@generic K, V, R
	---@param tbl table<K, V> The input table.
	---@param callback fun(acc: R, value: V, key: K, tbl: table<K, V>): R The function to apply to each element. It receives four arguments: the accumulator, the element's value, its key, and the original table.
	---@param initial R The initial value of the accumulator. If no value is specified, the first callback will receive nil as the accumulator value.
	---@return R The final value of the accumulator after applying the callback to all elements.
	function table.reduce(tbl, callback, initial)
		local accumulator = initial

		for k, v in pairs(tbl) do
			accumulator = callback(accumulator, v, k, tbl)
		end

		return accumulator
	end
end

if not table.filterArray then
	--- Creates a new (array-style) table containing only the elements that satisfy a given condition.
	---@generic V
	---@param tbl V[] The input table.
	---@param callback fun(value: V, index: number, tbl: V[]): boolean The condition to check for each element. It receives three arguments: the element's value, its key, and the original table. It should return true if the element satisfies the condition, false otherwise.
	---@return V[] A new table containing only the elements that satisfy the condition.
	function table.filterArray(tbl, callback)
		local result = {}
		for i, v in ipairs(tbl) do
			if callback(v, i, tbl) then
				result[#result + 1] = v
			end
		end
		return result
	end
end

if not table.filterTable then
	--- Creates a new (dictionary-style) table containing only the elements that satisfy a given condition.
	---@generic K, V, R
	---@param tbl table<K, V> The input table.
	---@param callback fun(value: V, key: K, tbl: table<K, V>): boolean The condition to check for each element. It receives three arguments: the element's value, its index, and the original table. It should return true if the element satisfies the condition, false otherwise.
	---@return table<K, V> A new table containing only the elements that satisfy the condition.
	function table.filterTable(tbl, callback)
		local result = {}
		for k, v in pairs(tbl) do
			if callback(v, k, tbl) then
				result[k] = v
			end
		end
		return result
	end
end

if not table.all then
	--- Checks if all elements of a table satisfy a condition.
	---@generic K, V, R
	---@param tbl table<K, V> The input table.
	---@param callback fun(value: V, key: K, tbl: table<K, V>): boolean The condition to check for each element. It receives three arguments: the element's value, its key, and the original table. It should return true if the element satisfies the condition, false otherwise.
	---@return boolean True if all elements satisfy the condition, false otherwise.
	function table.all(tbl, callback)
		for k, v in pairs(tbl) do
			if not callback(v, k, tbl) then
				return false
			end
		end
		return true
	end
end

if not table.any then
	--- Checks if at least one element of a table satisfies a condition.
	---@generic K, V, R
	---@param tbl table<K, V> The input table.
	---@param callback fun(value: V, key: K, tbl: table<K, V>): boolean The condition to check for each element. It receives three arguments: the element's value, its key, and the original table. It should return true if the element satisfies the condition, false otherwise.
	---@return boolean True if at least one element satisfies the condition, false otherwise.
	function table.any(tbl, callback)
		for k, v in pairs(tbl) do
			if callback(v, k, tbl) then
				return true
			end
		end
		return false
	end
end

if not table.valueIntersection then
	---Creates a new array-style table containing the intersection of all input arrays.
	---Returns only unique elements that appear in all input arrays.
	---@generic V
	---@param ... V[] Any number of array-style tables.
	---@return V[] A new array containing only values present in all input arrays.
	function table.valueIntersection(...)
		local tables = { ... }

		-- Count occurrences of each value across all arrays
		local valueCounts = {}
		for _, tbl in pairs(tables) do
			-- Use a set for each array to handle duplicates correctly
			local seen = {}
			for _, value in pairs(tbl) do
				if not seen[value] then
					seen[value] = true
					valueCounts[value] = (valueCounts[value] or 0) + 1
				end
			end
		end

		-- Keep only values that appear in all arrays
		local result = {}
		local numTables = table.count(tables)
		for value, count in pairs(valueCounts) do
			if count == numTables then
				result[#result + 1] = value
			end
		end

		return result
	end
end

if not pairsByKeys then
	---pairs-like iterator function traversing the table in the order of its keys.
	---Natural sort order will be used by default, optionally pass a comparator
	---function for custom sorting.
	---@generic K, V
	---@param tbl table<K, V>
	---@param keySortFunction? fun(a: K, b: K): boolean comparator function passed to table.sort for sorting keys
	---@return fun(table: table<K, V>, index?: K): K, V
	---@return table<K, V>
	---(Implementation copied straight from the docs at https://www.lua.org/pil/19.3.html.)
	function pairsByKeys(tbl, keySortFunction)
		local keys = {}
		for key in pairs(tbl) do
			table.insert(keys, key)
		end
		table.sort(keys, keySortFunction)
		local i = 0 -- iterator variable
		local iter = function() -- iterator function
			i = i + 1
			if keys[i] == nil then
				return nil
			else
				return keys[i], tbl[keys[i]]
			end
		end
		return iter
	end
end

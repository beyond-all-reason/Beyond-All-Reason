describe("common.tablefunctions", function()
	describe("sortStable", function()
		local function byKey(a, b)
			if a.key ~= b.key then
				return a.key < b.key
			end
		end

		local function elementsWithKeys(...)
			local elements = {}
			for position, key in ipairs({ ... }) do
				elements[position] = { key = key, initialPosition = position }
			end
			return elements
		end

		local function toKeysAndInitialPositions(elements)
			local rendered = {}
			for index, element in ipairs(elements) do
				rendered[index] = element.key .. ":" .. element.initialPosition
			end
			return rendered
		end

		it("sorts by the given comparison", function()
			local elements = elementsWithKeys("c", "a", "b")

			table.sortStable(elements, byKey)

			assert.are.same({ "a:2", "b:3", "c:1" }, toKeysAndInitialPositions(elements))
		end)

		it("sorts without a comparison", function()
			local list = { 3, 1, 2 }

			table.sortStable(list)

			assert.are.same({ 1, 2, 3 }, list)
		end)

		it("sorts an empty list", function()
			local elements = {}

			table.sortStable(elements, byKey)

			assert.are.same({}, elements)
		end)

		it("keeps equal elements in the order they were in", function()
			local elements = elementsWithKeys("b", "a", "b", "a", "b", "a")

			table.sortStable(elements, byKey)

			assert.are.same({ "a:2", "a:4", "a:6", "b:1", "b:3", "b:5" }, toKeysAndInitialPositions(elements))
		end)

		it("keeps equal elements in the order they were in, in a long list", function()
			local keys = {}
			for position = 1, 60 do
				keys[position] = tostring(position % 3)
			end
			local elements = elementsWithKeys(unpack(keys))

			table.sortStable(elements, byKey)

			local expected = {}
			for _, sortedKey in ipairs({ "0", "1", "2" }) do
				for position, key in ipairs(keys) do
					if key == sortedKey then
						expected[#expected + 1] = key .. ":" .. position
					end
				end
			end
			assert.are.same(expected, toKeysAndInitialPositions(elements))
		end)
	end)

	describe("copy", function()
		it("copies nested tables", function()
			local source = { a = 1, nested = { b = false } }

			local copy = table.copy(source)

			assert.are.same(source, copy)
			assert.are_not.equal(source.nested, copy.nested)
		end)
	end)

	describe("shallowCopy", function()
		it("copies the table and shares its subtables", function()
			local source = { 1, 2, 3, off = false, nested = { b = 1 } }

			local copy = table.shallowCopy(source)
			copy.added = true

			assert.are.equal(3, #copy)
			assert.is_false(copy.off)
			assert.are.equal(source.nested, copy.nested)
			assert.is_nil(source.added)
		end)

		it("copies an empty table", function()
			assert.are.same({}, table.shallowCopy({}))
		end)
	end)

	describe("merge", function()
		it("copies a source table over a scalar, false and a missing key", function()
			local source = { scalar = { 1 }, off = { 2 }, missing = { 3 } }

			local merged = table.merge({ scalar = 1, off = false }, source)

			assert.are.same(source, merged)
			for key, value in pairs(source) do
				assert.are_not.equal(value, merged[key])
			end
		end)

		it("merges nested tables and leaves both inputs alone", function()
			local target = { nested = { a = 1, b = 1 }, replaced = { 1 } }
			local source = { nested = { b = 2, c = 2 }, replaced = 5 }

			assert.are.same({ nested = { a = 1, b = 2, c = 2 }, replaced = 5 }, table.merge(target, source))
			assert.are.same({ nested = { a = 1, b = 1 }, replaced = { 1 } }, target)
			assert.are.same({ nested = { b = 2, c = 2 }, replaced = 5 }, source)
		end)
	end)

	describe("mergeInPlace", function()
		local function mergeInPlace(deep)
			local target = {
				overridden = "old",
				merged = { overridden = "old", merged = { "old", "old", "kept" }, "kept" },
				kept = "kept",
				[1] = "old",
				[2] = "kept",
			}
			local source = {
				overridden = "new",
				merged = { overridden = "new", merged = { "new", "new" }, added = { "new" } },
				added = { "new" },
				[1] = "new",
				[3] = "new",
			}

			assert.are.equal(target, table.mergeInPlace(target, source, deep))
			assert.are.same({
				overridden = "new",
				merged = { overridden = "new", merged = { "new", "new", "kept" }, added = { "new" }, "kept" },
				added = { "new" },
				kept = "kept",
				[1] = "new",
				[2] = "kept",
				[3] = "new",
			}, target)

			return target, source
		end

		it("shares the source's tables by default", function()
			local target, source = mergeInPlace()

			assert.are.equal(source.added, target.added)
			assert.are.equal(source.merged.added, target.merged.added)
		end)

		it("copies the source's tables when deep", function()
			local target, source = mergeInPlace(true)

			assert.are_not.equal(source.added, target.added)
			assert.are_not.equal(source.merged.added, target.merged.added)
		end)
	end)

	describe("toString", function()
		it("sorts the keys", function()
			assert.are.equal('{1,[5]=2,a=3,b="x"}', table.toString({ 1, [5] = 2, b = "x", a = 3 }))
			assert.are.equal("{[{1}]=1,[{2}]=2}", table.toString({ [{ 2 }] = 2, [{ 1 }] = 1 }))
		end)

		it("indents when pretty", function()
			assert.are.equal("{\n  a={\n    1,\n  },\n}", table.toString({ a = { 1 } }, { pretty = true }))
		end)

		it("prints each table once", function()
			local shared = { 1 }

			assert.are.equal("{a={1},b=<recursive_reference>}", table.toString({ a = shared, b = shared }))
		end)

		it("prints a table that is its own key", function()
			local tbl = {}
			tbl[tbl] = 1

			assert.are.equal("{[<recursive_reference>]=1}", table.toString(tbl))
		end)

		it("prints table keys that lead back to the table", function()
			local direct, key = {}, {}
			direct[key] = 1
			key.owner = direct
			assert.are.equal("{[{owner=<recursive_reference>}]=1}", table.toString(direct))

			local container, outerKey, innerKey = {}, {}, {}
			container[outerKey] = 1
			outerKey[innerKey] = 2
			innerKey.owner = container
			assert.are.equal("{[{[{owner=<recursive_reference>}]=2}]=1}", table.toString(container))
		end)

		it("sorts table keys by content when they were printed before", function()
			for _ = 1, 50 do
				local list, set = {}, {}
				for i = 1, 4 do
					list[i] = { i }
					set[list[i]] = i
				end

				assert.are.equal(
					"{a={{1},{2},{3},{4}},b={[<recursive_reference>]=1,[<recursive_reference>]=2,[<recursive_reference>]=3,[<recursive_reference>]=4}}",
					table.toString({ a = list, b = set })
				)
			end
		end)

		it("prints tables that are all keys of each other", function()
			local nodes = {}
			for i = 1, 12 do
				nodes[i] = { id = i, neighbours = {} }
			end
			for _, node in ipairs(nodes) do
				for _, neighbour in ipairs(nodes) do
					node.neighbours[neighbour] = true
				end
			end

			local printed = table.toString(nodes)

			for i = 1, 12 do
				assert.are.equal(1, select(2, printed:gsub("id=" .. i .. ",", "")))
			end
		end)
	end)

	describe("ensureTable", function()
		it("creates a missing table and returns an existing one", function()
			local tbl = {}

			local created = table.ensureTable(tbl, "sub")

			assert.are.same({ sub = {} }, tbl)
			assert.are.equal(tbl.sub, created)
			assert.are.equal(created, table.ensureTable(tbl, "sub"))
		end)

		it("raises when the entry is not a table", function()
			assert.has_error(function()
				table.ensureTable({ sub = 1 }, "sub")
			end)
		end)
	end)

	describe("append", function()
		it("adds the values to the end of the target", function()
			local target = { 1, 2 }

			table.append(target, { 3, 4 })

			assert.are.same({ 1, 2, 3, 4 }, target)
		end)
	end)

	describe("invert", function()
		it("swaps keys and values", function()
			assert.are.same({ a = 1, b = "x" }, table.invert({ "a", x = "b" }))
		end)
	end)

	describe("count", function()
		it("counts list and keyed entries", function()
			assert.are.equal(3, table.count({ 1, 2, x = false }))
			assert.are.equal(0, table.count({}))
		end)
	end)

	describe("getKeyOf", function()
		it("finds the key of a value", function()
			assert.are.equal("b", table.getKeyOf({ a = 1, b = 2 }, 2))
			assert.is_nil(table.getKeyOf({ a = 1 }, 2))
		end)
	end)

	describe("getUniqueArray", function()
		it("holds each value once", function()
			local unique = table.getUniqueArray({ 1, 2, 1, x = 2 })

			assert.are.equal(2, #unique)
			assert.are.same({ [1] = true, [2] = true }, table.toSet(unique))
		end)
	end)

	describe("valueIntersection", function()
		it("holds the values that every table has", function()
			local shared = table.valueIntersection({ 1, 2, 3 }, { 3, 2 }, { 2, 3, 4 })

			assert.are.equal(2, #shared)
			assert.are.same({ [2] = true, [3] = true }, table.toSet(shared))
		end)
	end)

	describe("keys", function()
		it("returns every key", function()
			local keys = table.keys({ 5, a = false })

			assert.are.equal(2, #keys)
			assert.are.same({ [1] = true, a = true }, table.toSet(keys))
		end)
	end)

	describe("toSet", function()
		it("holds each value of the list once", function()
			local list = { 3, 5, 3, false }

			assert.are.same({ [3] = true, [5] = true, [false] = true }, table.toSet(list))
			assert.are.same({ 3, 5, 3, false }, list)
		end)

		it("reads the list part only", function()
			assert.are.same({}, table.toSet({}))
			assert.are.same({ [1] = true }, table.toSet({ 1, nil, 3 }))
			assert.are.same({ a = true }, table.toSet({ "a", x = "b" }))
		end)
	end)

	describe("sortedKeys", function()
		it("sorts string keys and number keys", function()
			assert.are.same({ "a", "b", "c" }, table.sortedKeys({ b = 1, a = 1, c = 1 }))
			assert.are.same({ -1, 2, 10 }, table.sortedKeys({ [10] = 1, [2] = 1, [-1] = 1 }))
			assert.are.same({}, table.sortedKeys({}))
		end)

		it("sorts by the given comparison", function()
			local function descending(a, b)
				return a > b
			end

			assert.are.same({ "c", "b", "a" }, table.sortedKeys({ b = 1, a = 1, c = 1 }, descending))
		end)

		it("returns the keys only", function()
			assert.are.equal(1, select("#", table.sortedKeys({ a = 1 })))
		end)

		it("raises on mixed keys without a comparison", function()
			assert.has_error(function()
				table.sortedKeys({ 1, a = 1 })
			end)
		end)
	end)

	describe("removeIf", function()
		it("removes the matching entries of a keyed table", function()
			local tbl = { a = 1, b = 2, c = 3, d = 4, e = 5 }

			table.removeIf(tbl, function(value)
				return value % 2 == 1
			end)

			assert.are.same({ b = 2, d = 4 }, tbl)
		end)
	end)

	describe("removeAll", function()
		it("removes every instance from a keyed table", function()
			local tbl = { a = 1, b = 2, c = 1, d = 2, e = 1 }

			table.removeAll(tbl, 1)

			assert.are.same({ b = 2, d = 2 }, tbl)
		end)
	end)

	describe("removeFirst", function()
		it("keeps a sequence contiguous", function()
			local sequence = { "a", "b", "c", "b" }

			assert.is_true(table.removeFirst(sequence, "b"))
			assert.are.same({ "a", "c", "b" }, sequence)
			assert.is_false(table.removeFirst(sequence, "x"))
		end)

		it("removes from a table with a gap", function()
			local tbl = { "a", "b", [4] = "c" }

			assert.is_true(table.removeFirst(tbl, "c"))
			assert.are.same({ "a", "b" }, tbl)
		end)

		it("removes from a keyed table", function()
			local tbl = { a = "x", b = "y" }

			assert.is_true(table.removeFirst(tbl, "y"))
			assert.are.same({ a = "x" }, tbl)
		end)
	end)

	describe("shuffle", function()
		local LETTERS = { "a", "b", "c", "d" }

		local function countOrders(size, firstIndex)
			local seen, orders = {}, 0
			for _ = 1, 3000 do
				-- a table shuffled again every round would hide a biased shuffle
				local sequence = {}
				for i = 1, size do
					sequence[firstIndex + i - 1] = LETTERS[i]
				end

				table.shuffle(sequence, firstIndex)

				local order = table.concat(sequence, "", firstIndex, firstIndex + size - 1)
				if not seen[order] then
					seen[order] = true
					orders = orders + 1
				end
			end
			return orders
		end

		it("reaches every order", function()
			for firstIndex = 0, 1 do
				assert.are.equal(2, countOrders(2, firstIndex))
				assert.are.equal(6, countOrders(3, firstIndex))
				assert.are.equal(24, countOrders(4, firstIndex))
			end
		end)

		it("leaves an empty and a one-element sequence alone", function()
			assert.are.equal(1, countOrders(0, 1))
			assert.are.equal(1, countOrders(1, 1))
			assert.are.equal(1, countOrders(0, 0))
			assert.are.equal(1, countOrders(1, 0))
		end)
	end)
end)

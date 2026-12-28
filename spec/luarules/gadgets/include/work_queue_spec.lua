-- Queues and sweeps spread work over frames: deadlines, order, and lists that change under a visit.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MODULE_PATH = "luarules/gadgets/include/work_queue.lua"

local zones ---@type string[]
local openZones ---@type integer

local env = SpecEnv.new({
	tracy = {
		ZoneBeginN = function(name)
			zones[#zones + 1] = name
			openZones = openZones + 1
		end,
		ZoneEnd = function()
			openZones = openZones - 1
		end,
	},
})
local workQueue = SpecEnv.include(env, MODULE_PATH)
local NewSetList = SpecEnv.include(env, "common/SetList.lua").NewSetList

local newQueue, push, drain = workQueue.newQueue, workQueue.push, workQueue.drain
local newSweep, sweep = workQueue.newSweep, workQueue.sweep

local function noop() end

local function pushRange(queue, first, last)
	for item = first, last do
		push(queue, item)
	end
end

local function range(first, last)
	local values = {}
	for value = first, last do
		values[#values + 1] = value
	end
	return values
end

---Drains one frame and returns the items it visited.
local function drainFrame(queue, cost)
	local visited = {}
	drain(queue, function(item)
		visited[#visited + 1] = item
		return cost
	end)
	return visited
end

local function setListOf(count)
	local set = NewSetList()
	for key = 1, count do
		set:Add(key)
	end
	return set
end

---Kilobytes that `frames` calls of `step` allocate; the measuring itself costs a few bytes.
local function allocated(frames, step)
	collectgarbage("collect")
	collectgarbage("stop")
	local before = collectgarbage("count")
	for frame = 1, frames do
		step(frame)
	end
	local after = collectgarbage("count")
	collectgarbage("restart")
	return after - before
end

describe("work_queue", function()
	before_each(function()
		zones, openZones = {}, 0
	end)

	describe("drain", function()
		it("visits perFrame items a frame, oldest first", function()
			local queue = newQueue("orders", 3, 100)
			pushRange(queue, 1, 7)

			assert.are.equal(7, queue.pending)
			assert.are.same({ 1, 2, 3 }, drainFrame(queue))
			assert.are.equal(4, queue.pending)
			assert.are.same({ 4, 5, 6 }, drainFrame(queue))
			assert.are.same({ 7 }, drainFrame(queue))
			assert.are.equal(0, queue.pending)
			assert.are.same({}, drainFrame(queue))
		end)

		it("stops when the visits have used perFrame", function()
			local queue = newQueue("orders", 10, 1000)
			pushRange(queue, 1, 9)

			assert.are.same({ 1, 2 }, drainFrame(queue, 5))
			assert.are.same({ 3, 4, 5, 6 }, drainFrame(queue, 3))
		end)

		it("keeps the order when items arrive while others wait", function()
			local queue = newQueue("orders", 2, 1000)
			pushRange(queue, 1, 3)
			assert.are.same({ 1, 2 }, drainFrame(queue))
			pushRange(queue, 4, 5)
			assert.are.same({ 3, 4 }, drainFrame(queue))
			assert.are.same({ 5 }, drainFrame(queue))

			-- An index that only grew would lose precision in the engine's float32 numbers.
			assert.are.equal(1, queue.first)
			pushRange(queue, 6, 8)
			assert.are.same({ 6, 7 }, drainFrame(queue))
			assert.are.same({ 8 }, drainFrame(queue))
		end)

		for _, cost in ipairs({ 1, 5 }) do
			it("empties within maxDelay frames when an item uses " .. cost, function()
				for _, count in ipairs({ 1, 29, 30, 31, 100, 457, 5000 }) do
					local queue = newQueue("orders", 2, 30)
					pushRange(queue, 1, count)
					for _ = 1, 30 do
						drainFrame(queue, cost)
					end
					assert.are.equal(0, queue.pending)
				end
			end)
		end

		it("lets no item wait longer than maxDelay while others keep arriving", function()
			local queue = newQueue("orders", 2, 10)
			local pushedAt, visits, longest = {}, 0, 0
			for frame = 1, 400 do
				if frame <= 300 then
					for _ = 1, (frame * 7) % 23 do
						pushedAt[#pushedAt + 1] = frame
						push(queue, #pushedAt)
					end
				end
				for _, item in ipairs(drainFrame(queue, 5)) do
					visits = visits + 1
					longest = math.max(longest, frame - pushedAt[item] + 1)
				end
			end
			assert.are.equal(#pushedAt, visits)
			assert.is_true(longest <= 10)
		end)

		it("returns to perFrame once the queue was empty", function()
			local queue = newQueue("orders", 2, 10)
			pushRange(queue, 1, 100)
			for _ = 1, 10 do
				assert.are.equal(10, #drainFrame(queue))
			end

			pushRange(queue, 1, 6)
			assert.are.equal(2, #drainFrame(queue))
			assert.are.equal(2, #drainFrame(queue))
		end)

		it("leaves items pushed by a visit for the next frame", function()
			local queue = newQueue("orders", 100, 10)
			pushRange(queue, 1, 20)
			local visits = 0
			local function pushAgain(item)
				visits = visits + 1
				push(queue, item)
				return 0
			end

			drain(queue, pushAgain)
			assert.are.equal(20, visits)
			assert.are.equal(20, queue.pending)
			assert.are.same(range(1, 20), drainFrame(queue))
		end)

		it("does not meet an item again after its visit threw", function()
			local queue = newQueue("orders", 10, 10)
			pushRange(queue, 1, 5)
			local visited = {}
			local function throwOnTwo(item)
				if item == 2 then
					error("bad item")
				end
				visited[#visited + 1] = item
			end

			assert.has_error(function()
				drain(queue, throwOnTwo)
			end)
			assert.are.equal(3, queue.pending)
			drain(queue, throwOnTwo)
			assert.are.same({ 1, 3, 4, 5 }, visited)
		end)

		it("returns to perFrame when the last item throws", function()
			local queue = newQueue("orders", 1, 1)
			pushRange(queue, 1, 8)
			assert.has_error(function()
				drain(queue, function(item)
					if item == 8 then
						error("bad item")
					end
				end)
			end)

			queue.maxDelay = 100
			pushRange(queue, 1, 8)
			assert.are.equal(1, #drainFrame(queue))
		end)

		it("allocates nothing", function()
			local queue = newQueue("orders", 3, 50)
			local function step(frame)
				for item = 1, (frame % 2) * 6 do
					push(queue, item)
				end
				drain(queue, noop)
			end
			pushRange(queue, 1, 100)
			allocated(200, step)
			pushRange(queue, 1, 40)
			zones = setmetatable({}, { __newindex = noop })

			assert.is_true(allocated(5000, step) < 1)
		end)
	end)

	describe("sweep", function()
		for _, count in ipairs({ 1, 5, 5000 }) do
			it("visits each of " .. count .. " entries once per period, evenly", function()
				local state = newSweep("idle", 60)
				local list = range(1, count)
				local visits, inFrame, busiest = {}, 0, 0
				local function visit(entry)
					visits[entry] = (visits[entry] or 0) + 1
					inFrame = inFrame + 1
				end

				for period = 1, 3 do
					for _ = 1, 60 do
						inFrame = 0
						sweep(state, list, visit)
						busiest = math.max(busiest, inFrame)
					end
					local wrong = {}
					for entry = 1, count do
						if visits[entry] ~= period then
							wrong[#wrong + 1] = entry
						end
					end
					assert.are.same({}, wrong)
				end
				assert.are.equal(math.ceil(count / 60), busiest)
			end)
		end

		it("skips no entry when a visit removes any entry", function()
			local skipped = {}
			for size = 1, 12 do
				for removeDuring = 1, size do
					for removed = 1, size do
						local set = setListOf(size)
						local state = newSweep("idle", 5)
						local visited, visits = {}, 0
						for _ = 1, 5 do
							sweep(state, set.list, function(entry)
								visits = visits + 1
								visited[entry] = true
								if visits == removeDuring then
									set:Remove(removed)
								end
							end)
						end
						for entry = 1, size do
							if not visited[entry] and entry ~= removed then
								skipped[#skipped + 1] = { size, removeDuring, removed, entry }
							end
						end
					end
				end
			end
			assert.are.same({}, skipped)
		end)

		it("visits each entry once when every visit removes its own", function()
			local set = setListOf(100)
			local state = newSweep("idle", 10)
			local visits = {}
			for _ = 1, 10 do
				sweep(state, set.list, function(entry)
					visits[#visits + 1] = entry
					set:Remove(entry)
				end)
			end
			table.sort(visits)
			assert.are.same(range(1, 100), visits)
		end)

		it("visits every remaining entry when the list changes between frames", function()
			local set = setListOf(8)
			local state = newSweep("idle", 4)
			local visited = {}
			local function visit(entry)
				visited[entry] = true
			end

			sweep(state, set.list, visit)
			sweep(state, set.list, visit)
			assert.are.same({ [5] = true, [6] = true, [7] = true, [8] = true }, visited)

			set:Remove(7)
			set:Remove(2)
			set:Add(9)
			sweep(state, set.list, visit)
			sweep(state, set.list, visit)
			for _, entry in ipairs({ 1, 3, 4, 5, 6, 8 }) do
				assert.is_true(visited[entry], "entry " .. entry)
			end
		end)

		it("copes with an empty list and one emptied by a visit", function()
			local state = newSweep("idle", 4)
			local list = {}
			for _ = 1, 6 do
				sweep(state, list, error)
			end

			state = newSweep("idle", 1)
			list = range(1, 9)
			local visits = 0
			sweep(state, list, function()
				visits = visits + 1
				for i = #list, 1, -1 do
					list[i] = nil
				end
			end)
			assert.are.equal(1, visits)

			list[1] = "added"
			sweep(state, list, function()
				visits = visits + 1
			end)
			assert.are.equal(2, visits)
		end)

		it("does not retry an entry whose visit threw", function()
			local state = newSweep("idle", 2)
			local visited = {}
			local function throwOnThree(entry)
				if entry == 3 then
					error("bad entry")
				end
				visited[#visited + 1] = entry
			end

			assert.has_error(function()
				sweep(state, { 1, 2, 3, 4 }, throwOnThree)
			end)
			sweep(state, { 1, 2, 3, 4 }, throwOnThree)
			assert.are.same({ 4, 2, 1 }, visited)
		end)

		it("allocates nothing", function()
			local state = newSweep("idle", 15)
			local list = range(1, 500)
			local function step()
				sweep(state, list, noop)
			end
			zones = setmetatable({}, { __newindex = noop })

			assert.is_true(allocated(3000, step) < 1)
		end)
	end)

	it("opens one zone per call, named after the queue or sweep, and none without work", function()
		local queue, state = newQueue("orders", 1, 1), newSweep("idle", 1)
		drain(queue, noop)
		sweep(state, {}, noop)
		assert.are.same({}, zones)

		pushRange(queue, 1, 5)
		drain(queue, noop)
		sweep(state, { 1, 2, 3 }, noop)
		assert.are.same({ "orders", "idle" }, zones)
		assert.are.equal(0, openZones)
	end)
end)

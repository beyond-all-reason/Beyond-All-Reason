-- work_queue.lua --------------------------------------------------------------
-- Spreads work over frames, counted in items because synced code has no clock.

local mathCeil = math.ceil
local mathMax = math.max
local mathMin = math.min

-- Call the zone functions as tracy.X(...): engines built without Tracy erase that text from the source.
local tracy = tracy ---@type any

---@class WorkQueue
---@field name string
---@field perFrame number how much a frame may use, in the unit that `visit` returns
---@field maxDelay integer frames within which every item is visited
---@field pending integer
---@field minItems integer items a frame takes even over `perFrame`, 0 while the queue is empty
---@field items table
---@field first integer

---@param name string
---@param perFrame number
---@param maxDelay integer
---@return WorkQueue
local function newQueue(name, perFrame, maxDelay)
	return {
		name = name,
		perFrame = perFrame,
		maxDelay = maxDelay,
		pending = 0,
		minItems = 0,
		items = {},
		first = 1,
	}
end

---@param queue WorkQueue
---@param item any plain data, not nil
local function push(queue, item)
	local pending = queue.pending
	queue.items[queue.first + pending] = item
	queue.pending = pending + 1
end

---Call once per frame. Items pushed by `visit` wait for the next call.
---@param queue WorkQueue
---@param visit fun(item: any): number? how much of `perFrame` the item used, default 1
local function drain(queue, visit)
	local present = queue.pending
	if present == 0 then
		return
	end

	-- Kept until the queue is empty: recomputed from a shrinking count it would miss the deadline.
	local minItems = mathMax(queue.minItems, mathCeil(present / queue.maxDelay))
	queue.minItems = minItems

	tracy.ZoneBeginN(queue.name)
	local perFrame, items = queue.perFrame, queue.items
	local taken = 0
	local used = 0 ---@type number
	while taken < present and (used < perFrame or taken < minItems) do
		-- Taken out before the visit, so an item that throws is not met again next frame.
		local first = queue.first
		local item = items[first]
		items[first] = nil
		queue.first = first + 1
		queue.pending = queue.pending - 1
		if queue.pending == 0 then
			queue.minItems = 0
			queue.first = 1
		end
		taken = taken + 1
		used = used + (visit(item) or 1)
	end
	tracy.ZoneEnd()
end

---@class WorkSweep
---@field name string
---@field periodFrames integer
---@field framesLeft integer
---@field position integer

---@param name string
---@param periodFrames integer
---@return WorkSweep
local function newSweep(name, periodFrames)
	return { name = name, periodFrames = periodFrames, framesLeft = 0, position = 0 }
end

---Call once per frame. Swap-removing from `list` skips no entry, but can give another one a second visit that period.
---@param state WorkSweep
---@param list table array, such as the `list` of a SetList
---@param visit fun(entry: any)
local function sweep(state, list, visit)
	if state.framesLeft == 0 then
		state.framesLeft = state.periodFrames
		state.position = #list
	end
	local count = mathCeil(mathMin(state.position, #list) / state.framesLeft)
	state.framesLeft = state.framesLeft - 1
	if count == 0 then
		return
	end

	tracy.ZoneBeginN(state.name)
	for _ = 1, count do
		local position = mathMin(state.position, #list)
		if position == 0 then
			break
		end
		state.position = position - 1
		visit(list[position])
	end
	tracy.ZoneEnd()
end

return {
	newQueue = newQueue,
	push = push,
	drain = drain,
	newSweep = newSweep,
	sweep = sweep,
}

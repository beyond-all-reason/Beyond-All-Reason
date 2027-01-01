-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "CommandInsert",
		desc = "When pressing spacebar and shift, you can insert commands to arbitrary places in queue. When pressing spacebar alone, commands are inserted on front of queue. Based on FrontInsert by jK",
		author = "dizekat",
		date = "Jan,2008",
		license = "GNU GPL, v2 or later",
		layer = 5,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetUnitPosition = Spring.GetUnitPosition
local spGetGameFrame = Spring.GetGameFrame
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand

local MAX_QUEUE_WALK = 100

local math_sqrt = math.sqrt

local modifiers = {
	prepend_between = false,
	prepend_queue = false,
}

-- Current position in prepend queue for prepend_queue mode
local prependPos = 0

function widget:GameStart()
	widget:PlayerChanged()
end

function widget:PlayerChanged()
	if Spring.GetSpectatingState() and spGetGameFrame() > 0 then
		widgetHandler:RemoveWidget()
	end
end

local function pressHandler(_, _, args)
	if not args then
		return
	end

	if modifiers[args[1]] == nil then
		return
	end

	modifiers[args[1]] = true

	if args[1] == "prepend_queue" then
		prependPos = 0
	end
end

local function releaseHandler(_, _, args)
	if not args then
		return
	end

	if modifiers[args[1]] == nil then
		return
	end

	modifiers[args[1]] = false
end

local function GetUnitOrFeaturePosition(id)
	if id < Game.maxUnits then
		return spGetUnitPosition(id)
	else
		return Spring.GetFeaturePosition(id - Game.maxUnits)
	end
end

-- commands given at a spot or on a target
local positionCommands = {
	[CMD.MOVE] = true,
	[CMD.REPAIR] = true,
	[CMD.RECLAIM] = true,
	[CMD.RESURRECT] = true,
	[CMD.MANUALFIRE] = true,
	[CMD.GUARD] = true,
	[CMD.FIGHT] = true,
	[CMD.ATTACK] = true,
	[CMD.CAPTURE] = true,
	[CMD.LOAD_UNITS] = true,
	[CMD.UNLOAD_UNIT] = true,
	[CMD.UNLOAD_UNITS] = true,
	[CMD.RESTORE] = true,
}

-- working on an area, the engine puts an order with the target in front of the area's position and radius
local targetBeforeArea = {
	[CMD.REPAIR] = true,
	[CMD.RECLAIM] = true,
	[CMD.RESURRECT] = true,
}

local function GetCommandPos(id, p1, p2, p3, p4, p5) --- get the command position
	if id < 0 or positionCommands[id] then
		if p5 ~= nil and targetBeforeArea[id] then
			return p2, p3, p4
		elseif p3 ~= nil then
			return p1, p2, p3
		elseif p1 ~= nil then
			return GetUnitOrFeaturePosition(p1)
		end
	end
	return -10, -10, -10
end

-- where in the queue the order at cx, cy, cz makes the shortest walk, nil for the end
local function findInsertPosition(unitID, cx, cy, cz, last)
	local ex, ey, ez = cx, cy, cz
	if last then
		ex, ey, ez = last[1], last[2], last[3]
	end
	local commandCount = math.min(spGetUnitCommandCount(unitID) or 0, MAX_QUEUE_WALK)
	local px, py, pz = spGetUnitPosition(unitID)
	if not px then
		return nil
	end
	local min_dlen = math.huge
	local insert_pos = 0
	for j = 1, commandCount do
		local cmdID, _, _, p1, p2, p3, p4, p5 = spGetUnitCurrentCommand(unitID, j)
		local px2, py2, pz2
		if cmdID == CMD.PATROL then
			-- walked through, but not inserted: a patrol moves itself to the back of the queue
			px2, py2, pz2 = p1, p2, p3
		else
			px2, py2, pz2 = GetCommandPos(cmdID, p1, p2, p3, p4, p5)
		end
		if px2 and px2 > -1 then
			local dlen = math_sqrt(((px2 - ex) * (px2 - ex)) + ((py2 - ey) * (py2 - ey)) + ((pz2 - ez) * (pz2 - ez)))
				+ math_sqrt(((px - cx) * (px - cx)) + ((py - cy) * (py - cy)) + ((pz - cz) * (pz - cz)))
				- math_sqrt((((px2 - px) * (px2 - px)) + ((py2 - py) * (py2 - py)) + ((pz2 - pz) * (pz2 - pz))))
			if dlen < min_dlen then
				min_dlen = dlen
				insert_pos = j
			end
			px, py, pz = px2, py2, pz2
		end
	end
	-- check for insert at end of queue if its shortest walk.
	local dlen = math_sqrt(((px - cx) * (px - cx)) + ((py - cy) * (py - cy)) + ((pz - cz) * (pz - cz)))
	if dlen < min_dlen then
		return nil
	end
	return insert_pos - 1
end

---Gives an order with the held insert modifier applied; a plain order from another widget would clear the queue.
---@param id integer
---@param params number[] the order as the player gave it
---@param options table
---@param replacements { units: integer[]?, orders: number[][], routeEnd: number[]? }[] units nil: the selection; orders run in list order
---@return boolean given false without a held modifier or a position to insert at
local function giveOrders(id, params, options, replacements)
	if not (modifiers.prepend_between or modifiers.prepend_queue) then
		return false
	end

	local opt = 0
	if options.alt then
		opt = opt + CMD.OPT_ALT
	end
	if options.ctrl then
		opt = opt + CMD.OPT_CTRL
	end
	if options.right then
		opt = opt + CMD.OPT_RIGHT
	end
	-- options.meta not forwarded since we're doing insert with it
	-- and don't want to alias with engine at the same time.
	if options.shift then
		opt = opt + CMD.OPT_SHIFT
	end

	if modifiers.prepend_queue or not options.shift then
		local position = options.shift and prependPos or 0
		local longest = 0
		for i = 1, #replacements do
			local units, orders = replacements[i].units, replacements[i].orders
			for k = 1, #orders do
				local insertParams = { position + k - 1, id, opt, unpack(orders[k]) }
				if units then
					spGiveOrderToUnitArray(units, CMD.INSERT, insertParams, { "alt" })
				else
					Spring.GiveOrder(CMD.INSERT, insertParams, { "alt" })
				end
			end
			longest = math.max(longest, #orders)
		end
		if options.shift then
			prependPos = prependPos + longest
		end

		return true
	end

	local cx, cy, cz = GetCommandPos(id, params[1], params[2], params[3])
	if not cx or cx < -1 then
		return false
	end

	for i = 1, #replacements do
		local units = replacements[i].units or Spring.GetSelectedUnits()
		local orders = replacements[i].orders
		for j = 1, #units do
			local unitID = units[j]
			local position = findInsertPosition(unitID, cx, cy, cz, replacements[i].routeEnd)
			for k = 1, #orders do
				if position then
					spGiveOrderToUnit(unitID, CMD.INSERT, { position + k - 1, id, opt, unpack(orders[k]) }, { "alt" })
				else
					spGiveOrderToUnit(unitID, id, orders[k], { "shift" })
				end
			end
		end
	end

	-- When we are editing the build order we want to keep same active command after unset by engine
	if id < 0 and replacements[1] and not replacements[1].units then
		Spring.SetActiveCommand(Spring.GetCmdDescIndex(id), 1, true, false, options.alt, options.ctrl, false, false)
	end

	return true
end

---Where orders that another widget gives itself go in each unit's queue, nil without a held insert modifier.
---@param groups { units: integer[], orders: table[] }[] orders: { cmdID, params } entries, the first one with a position
---@param shift boolean?
---@return table<integer, integer|false>? positions false: at the end
local function getPositions(groups, shift)
	if not (modifiers.prepend_between or modifiers.prepend_queue) then
		return nil
	end

	local front = modifiers.prepend_queue or not shift
	local frontPosition = shift and prependPos or 0
	local longest = 0
	local positions = {}
	for i = 1, #groups do
		local units, orders = groups[i].units, groups[i].orders
		local first = orders[1][2]
		for j = 1, #units do
			positions[units[j]] = front and frontPosition
				or findInsertPosition(units[j], first[1], first[2], first[3])
				or false
		end
		longest = math.max(longest, #orders)
	end
	if front and shift then
		prependPos = prependPos + longest
	end
	return positions
end

function widget:CommandNotify(id, params, options)
	return giveOrders(id, params, options, { { orders = { params } } })
end

function widget:Initialize()
	WG.CommandInsert = {
		GiveOrders = giveOrders,
		GetPositions = getPositions,
		IsBetweenActive = function()
			return modifiers.prepend_between and not modifiers.prepend_queue
		end,
	}

	if Spring.IsReplay() or spGetGameFrame() > 0 then
		widget:PlayerChanged()
	end

	widgetHandler:AddAction("commandinsert", pressHandler, nil, "p")
	widgetHandler:AddAction("commandinsert", releaseHandler, nil, "r")
end

function widget:Shutdown()
	WG.CommandInsert = nil
end

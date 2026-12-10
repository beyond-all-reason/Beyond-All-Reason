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
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand

local MAX_QUEUE_WALK = 100

local modifiers = {
	prepend_between = false,
	prepend_queue = false,
} ---@type table<string, boolean>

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

local function GetCommandPos(id, p1, p2, p3) --- get the command position
	if
		id < 0
		or id == CMD.MOVE
		or id == CMD.REPAIR
		or id == CMD.RECLAIM
		or id == CMD.RESURRECT
		or id == CMD.DGUN
		or id == CMD.GUARD
		or id == CMD.FIGHT
		or id == CMD.ATTACK
	then
		if p3 ~= nil then
			return p1, p2, p3
		elseif p1 ~= nil then
			return GetUnitOrFeaturePosition(p1)
		end
	end
	return -10, -10, -10
end

local function distance(x, y, z, x2, y2, z2)
	local dx, dy, dz = x - x2, y - y2, z - z2
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function getInsertionIndex(unitID, first, last)
	local commandCount = math.min(spGetUnitCommandCount(unitID) or 0, MAX_QUEUE_WALK)
	local px, py, pz = spGetUnitPosition(unitID)
	if not px then
		return
	end

	local bestCost = math.huge
	local bestIndex ---@type integer?
	for i = 1, commandCount do
		local cmdID, _, _, p1, p2, p3 = spGetUnitCurrentCommand(unitID, i)
		if not cmdID then
			break
		end
		local x, y, z = GetCommandPos(cmdID, p1, p2, p3)
		if x and x > -1 then
			-- The internal length of the new route is the same at every insertion point.
			local cost = distance(px, py, pz, first[1], first[2], first[3])
				+ distance(last[1], last[2], last[3], x, y, z)
				- distance(px, py, pz, x, y, z)
			if cost < bestCost then
				bestCost, bestIndex = cost, i - 1
			end
			px, py, pz = x, y, z
		end
	end

	if distance(px, py, pz, first[1], first[2], first[3]) >= bestCost then
		return bestIndex
	end
end

local function isBetweenActive()
	return modifiers.prepend_between and not modifiers.prepend_queue
end

local function commandNotify(id, params, options, unitIDs)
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

		if modifiers.prepend_queue then
			Spring.GiveOrder(CMD.INSERT, { prependPos, id, opt, unpack(params) }, { "alt" })

			prependPos = prependPos + 1

			return true
		end
	else
		Spring.GiveOrder(CMD.INSERT, { 0, id, opt, unpack(params) }, { "alt" })

		return true
	end

	-- Spring.GiveOrder(CMD.INSERT,{0,id,opt,unpack(params)},{"alt"})
	local cx, cy, cz = GetCommandPos(id, params[1], params[2], params[3])
	if not cx or cx < -1 then
		return false
	end

	local position = { cx, cy, cz }
	for _, unitID in ipairs(unitIDs or Spring.GetSelectedUnits()) do
		local index = getInsertionIndex(unitID, position, position)
		if index then
			spGiveOrderToUnit(unitID, CMD.INSERT, { index, id, opt, unpack(params) }, { "alt" })
		else
			spGiveOrderToUnit(unitID, id, params, { "shift" })
		end
	end

	-- When we are editing the build order we want to keep same active command after unset by engine
	if id < 0 and not unitIDs then
		Spring.SetActiveCommand(Spring.GetCmdDescIndex(id), 1, true, false, options.alt, options.ctrl, false, false)
	end

	return true
end

function widget:CommandNotify(id, params, options)
	return commandNotify(id, params, options)
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		widget:PlayerChanged()
	end

	widgetHandler:AddAction("commandinsert", pressHandler, nil, "p")
	widgetHandler:AddAction("commandinsert", releaseHandler, nil, "r")
	WG.command_insert = {
		isBetweenActive = isBetweenActive,
		getInsertionIndex = getInsertionIndex,
		tryInsertBuild = function(unitIDs, id, params)
			if isBetweenActive() then
				return commandNotify(id, params, { shift = true }, unitIDs)
			end
			return false
		end,
	}
end

function widget:Shutdown()
	WG.command_insert = nil
end

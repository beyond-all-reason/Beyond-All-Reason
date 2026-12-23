local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Command Queue Manager",
		desc = "Skips current command or cancels the last command in command",
		author = "[DE]LSR",
		date = "5 Apr, 2022",
		license = "GNU GPL, v2 or later",
		layer = 1, --  after the normal widgets
		enabled = true,
	}
end

-- Handlers
function widget:Initialize()
	widgetHandler:AddAction("command_skip_current", SkipCurrentCommand, nil, "p")
	widgetHandler:AddAction("command_cancel_last", CancelLastCommand, nil, "p")
end

-- Locals
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetUnitCommands = Spring.GetUnitCommands
local spGetGameFrame = Spring.GetGameFrame

local CMDREPAIR = CMD.REPAIR
local CMDRECLAIM = CMD.RECLAIM
local CMDGUARD = CMD.GUARD
local CMDPATROL = CMD.PATROL
local CMDFIGHT = CMD.FIGHT
local CMDRESURRECT = CMD.RESURRECT
local CMDCAPTURE = CMD.CAPTURE

-- The engine works through an area order by putting an order for one target in front of it: the target
-- followed by the area for these three, only the target for capture.
local areaTargetCmds = {
	[CMDRECLAIM] = true,
	[CMDREPAIR] = true,
	[CMDRESURRECT] = true,
}

-- whether cmdID is such an order, with the order that made it (an area order or a fight) next in the queue
local function isMadeByNextOrder(cmdID, cmdOptions, cmdParam5, nextID, nextParam4)
	if cmdID == CMDCAPTURE then
		return math.bit_and(cmdOptions, CMD.OPT_INTERNAL) ~= 0 and nextID == CMDCAPTURE and nextParam4 ~= nil
	end
	if not cmdParam5 then
		return false
	end
	-- a finished resurrection turns into a repair, still in front of the area resurrect
	return nextID == CMDFIGHT
		or (nextParam4 ~= nil and (nextID == cmdID or (cmdID == CMDREPAIR and nextID == CMDRESURRECT)))
end

-- Main functions
function SkipCurrentCommand()
	ProcessSelectedUnits(function(id, force)
		if force then
			RemoveCommand(nil, 1, nil)
		else
			RemoveCommand(id, 1, spGetUnitCommandCount(id))
		end
	end)
	return true
end

function CancelLastCommand()
	ProcessSelectedUnits(function(id, force)
		if force then
			RemoveCommand(nil, #WG["pregame-build"].getBuildQueue(), nil)
		else
			local commandQueueSize = spGetUnitCommandCount(id)
			if not commandQueueSize or commandQueueSize < 1 then
				return
			end
			RemoveCommand(id, commandQueueSize, commandQueueSize)
		end
	end)
	return true
end

-- Helper functions
function RemoveCommand(unitID, cmdIndex, commandQueueSize)
	if spGetGameFrame() > 0 then
		local cmdID, cmdOptions, cmdTag, _, cmdParam2, _, _, cmdParam5 = spGetUnitCurrentCommand(unitID, cmdIndex)
		local commandDeleted = false
		if cmdID == CMDCAPTURE or (areaTargetCmds[cmdID] and cmdParam2) then -- second param means it is an area order
			local nextID, _, nextTag, _, _, _, nextParam4 = spGetUnitCurrentCommand(unitID, cmdIndex + 1)
			if isMadeByNextOrder(cmdID, cmdOptions, cmdParam5, nextID, nextParam4) then
				spGiveOrderToUnit(unitID, CMD.REMOVE, { nextTag, cmdTag }, 0)
				commandDeleted = true
				commandQueueSize = commandQueueSize - 1 -- the pair counts as one order below
			end
		elseif cmdID == CMDREPAIR and cmdIndex ~= commandQueueSize then
			--dirty way to remove weird guard behaviors
			local cmdID2, _, cmdTag2 = spGetUnitCurrentCommand(unitID, cmdIndex + 1)
			if cmdID2 == CMDGUARD then
				spGiveOrderToUnit(unitID, CMD.REMOVE, { cmdTag2, cmdTag }, 0)
				commandDeleted = true
			end
		elseif cmdID == CMDGUARD and cmdIndex ~= 1 then
			--again same thing
			local cmdID2, _, cmdTag2 = spGetUnitCurrentCommand(unitID, cmdIndex - 1)
			if cmdID2 == CMDREPAIR then
				spGiveOrderToUnit(unitID, CMD.REMOVE, { cmdTag, cmdTag2 }, 0)
				commandDeleted = true
			end
		elseif cmdID == CMD.FIGHT and cmdIndex == 1 then --removes patrol commands too
			local commands = spGetUnitCommands(unitID, -1)
			if commands and commands[2] and commands[2].id == CMDPATROL then
				commandQueueSize = commandQueueSize - 2
				spGiveOrderToUnit(unitID, CMD.STOP, {}, {})

				for i = 1, #commands do
					if i == 1 then
						spGiveOrderToUnit(unitID, CMD.MOVE, commands[i].params, {})
					end
					if i ~= cmdIndex then
						spGiveOrderToUnit(unitID, commands[i].id, commands[i].params, { "shift" })
					end
				end
				commandDeleted = true
			end
		end
		if cmdID and not commandDeleted then
			spGiveOrderToUnit(unitID, CMD.REMOVE, { cmdTag }, 0)
		end

		-- If there was only one command on queue, issue stop (keeps performing command otherwise)
		if commandQueueSize == 1 then
			spGiveOrderToUnit(unitID, CMD.STOP, {}, 0)
		end
	else
		if WG["pregame-build"] then
			local buildQueue = WG["pregame-build"].getBuildQueue()
			local newQueue = {}
			for k, item in ipairs(buildQueue) do
				if k ~= cmdIndex then
					newQueue[#newQueue + 1] = item
				end
			end
			WG["pregame-build"].setBuildQueue(newQueue)
		end
	end
end

function ProcessSelectedUnits(processCommandFunc)
	local selectedUnits = spGetSelectedUnits()
	if spGetGameFrame() > 0 then
		for i = 1, #selectedUnits do
			local id = selectedUnits[i]
			processCommandFunc(id)
		end
	else
		processCommandFunc(nil, true)
	end
end

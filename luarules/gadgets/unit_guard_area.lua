local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Guard Area",
		desc = "Expands dragged guard commands into queued guard orders for allied units in the area",
		author = "uBdead",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local CMD_GUARD = CMD.GUARD
local CMD_OPT_SHIFT = CMD.OPT_SHIFT
local CMDTYPE_ICON_UNIT_OR_AREA = CMDTYPE.ICON_UNIT_OR_AREA

-- Units that never receive guard orders from an area drag.
local ignoreUnits = {}
local canGuardDefs = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.canGuard then
		canGuardDefs[unitDefID] = true
	end
	if unitDef.modCategories.object or unitDef.customParams.objectify then
		ignoreUnits[unitDefID] = true
	end
end

if gadgetHandler:IsSyncedCode() then
	local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
	local spGetUnitCmdDescs = Spring.GetUnitCmdDescs
	local spEditUnitCmdDesc = Spring.EditUnitCmdDesc
	local spGetAllUnits = Spring.GetAllUnits
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetUnitCommands = Spring.GetUnitCommands
	local spGiveOrderArrayToUnit = Spring.GiveOrderArrayToUnit
	local spGetGameFrame = Spring.GetGameFrame
	local spEcho = Spring.Echo

	-- Canonical area-command expansion limit.
	local MAX_GUARD_TARGETS = 2000

	-- Area-form desc makes drags issue {x, y, z, radius}; editing in place keeps the button position.
	local function makeGuardArea(unitID)
		local cmdIdx = spFindUnitCmdDesc(unitID, CMD_GUARD)
		if not cmdIdx then
			return
		end
		local cmdDesc = spGetUnitCmdDescs(unitID, cmdIdx, cmdIdx)[1]
		if cmdDesc and cmdDesc.type ~= CMDTYPE_ICON_UNIT_OR_AREA then
			cmdDesc.type = CMDTYPE_ICON_UNIT_OR_AREA
			spEditUnitCmdDesc(unitID, cmdIdx, cmdDesc)
		end
	end

	local function collectGuardTargets(unitID, x, z, radius)
		local allyTeam = spGetUnitAllyTeam(unitID)
		local targets = {}
		local cylinder = spGetUnitsInCylinder(x, z, radius)
		for _, targetID in ipairs(cylinder) do
			local targetDefID = spGetUnitDefID(targetID)
			if targetID ~= unitID and targetDefID and not ignoreUnits[targetDefID] and spGetUnitAllyTeam(targetID) == allyTeam then
				targets[#targets + 1] = targetID
			end
		end
		return targets
	end

	local function removeQueuedTargets(unitID, targets)
		local queued = {}
		for _, cmd in ipairs(spGetUnitCommands(unitID, -1)) do
			if cmd.id == CMD_GUARD and cmd.params[1] then
				queued[cmd.params[1]] = true
			end
		end
		local newTargets = {}
		for _, targetID in ipairs(targets) do
			if not queued[targetID] then
				newTargets[#newTargets + 1] = targetID
			end
		end
		return newTargets
	end

	local function sortTargetsByDistance(targets, centerX, centerZ)
		local distances = {}
		for _, targetID in ipairs(targets) do
			local targetX, _, targetZ = spGetUnitPosition(targetID)
			local dx, dz = targetX - centerX, targetZ - centerZ
			distances[targetID] = dx * dx + dz * dz
		end
		table.sort(targets, function(a, b)
			local distanceA, distanceB = distances[a], distances[b]
			if distanceA ~= distanceB then
				return distanceA < distanceB
			end
			return a < b
		end)
	end

	local truncationEchoFrame

	local function expandGuardArea(unitID, x, z, radius, append)
		local targets = collectGuardTargets(unitID, x, z, radius)
		-- Dedup only when appending: the engine flushes the whole queue for a
		-- non-append first order, so deduped targets would lose their guard order.
		if append then
			targets = removeQueuedTargets(unitID, targets)
		end
		if #targets == 0 then
			return
		end

		sortTargetsByDistance(targets, x, z)

		if #targets > MAX_GUARD_TARGETS then
			local frame = spGetGameFrame()
			if truncationEchoFrame ~= frame then
				truncationEchoFrame = frame
				spEcho(string.format("Area guard: %d guard targets, limited to %d.", #targets, MAX_GUARD_TARGETS))
			end
			for i = MAX_GUARD_TARGETS + 1, #targets do
				targets[i] = nil
			end
		end

		local orders = {}
		for i, targetID in ipairs(targets) do
			-- The first order replaces the command queue unless the drag appended (shift held).
			local options = (i == 1 and not append) and 0 or CMD_OPT_SHIFT
			orders[#orders + 1] = { CMD_GUARD, targetID, options }
		end
		spGiveOrderArrayToUnit(unitID, orders)
	end

	function gadget:Initialize()
		gadgetHandler:RegisterAllowCommand(CMD_GUARD)
		for _, unitID in ipairs(spGetAllUnits()) do
			if canGuardDefs[spGetUnitDefID(unitID)] then
				makeGuardArea(unitID)
			end
		end
	end

	function gadget:UnitCreated(unitID, unitDefID)
		if canGuardDefs[unitDefID] then
			makeGuardArea(unitID)
		end
	end

	function gadget:UnitFinished(unitID, unitDefID)
		if canGuardDefs[unitDefID] then
			makeGuardArea(unitID)
		end
	end

	function gadget:UnitGiven(unitID, unitDefID)
		if canGuardDefs[unitDefID] then
			makeGuardArea(unitID)
		end
	end

	function gadget:AllowCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions)
		if cmdID ~= CMD_GUARD or not canGuardDefs[unitDefID] then
			return true
		end
		if #cmdParams ~= 4 then
			return true -- Single-target guard runs engine-native.
		end

		-- The engine cannot execute a 4-param GUARD, so expand it into queued orders here.
		expandGuardArea(unitID, cmdParams[1], cmdParams[3], cmdParams[4], cmdOptions.shift)
		return false
	end
else
	-- Matches the guard queue-line color set by gui_commands_fx.lua.
	local GUARD_CIRCLE_COLOR = { 0.6, 1.0, 1.0, 0.7 }

	function gadget:Initialize()
		Spring.SetCustomCommandDrawData(CMD_GUARD, CMD_GUARD, GUARD_CIRCLE_COLOR, true)
	end
end

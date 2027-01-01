local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Let me heal you",
		desc = "Helps units reach their own guards for actions such as repair and reclaim",
		author = "eun-ice",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitCmdDescs = Spring.GetUnitCmdDescs ---@as fun(unitID: UnitID, index: integer): {type: integer}[]?

local CMD_GUARD = CMD.GUARD
local guardRules = VFS.Include("gamedata/guard.lua")
local GUARD_RANGE_SQ = guardRules.guardMovingProximityGoal ^ 2
local pending = {} ---@type table<UnitID, UnitID>

local unitTargetTypes = {
	[CMDTYPE.ICON_UNIT] = true,
	[CMDTYPE.ICON_UNIT_OR_AREA] = true,
	[CMDTYPE.ICON_UNIT_FEATURE_OR_AREA] = true,
	[CMDTYPE.ICON_UNIT_OR_MAP] = true,
	[CMDTYPE.ICON_UNIT_OR_RECTANGLE] = true,
}

-- Targeted repair and reclaim can carry x, y, z and radius after the unit ID.
local function hasUnitTargetShape(cmdID, count)
	return count == 1 or (count == 5 and (cmdID == CMD.RECLAIM or cmdID == CMD.REPAIR))
end

local function currentUnitOrder(cmdID, _, _, ...)
	if hasUnitTargetShape(cmdID, select("#", ...)) then
		return cmdID, (...)
	end
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams)
	-- Read past INSERT's position, command ID and options without modifying shared parameters.
	local offset = cmdID == CMD.INSERT and 3 or 0
	local command = offset == 3 and cmdParams[2] or cmdID
	local guardID = cmdParams[offset + 1]
	if
		not guardID
		or guardID < 0
		or guardID >= Game.maxUnits
		or not hasUnitTargetShape(command, #cmdParams - offset)
	then
		return
	end
	if unitTeam ~= Spring.GetLocalTeamID() or Spring.GetSpectatingState() or UnitDefs[unitDefID].isImmobile then
		return
	end
	local order, _, _, guarded = spGetUnitCurrentCommand(guardID)
	if order == CMD_GUARD and guarded == unitID and spGetUnitTeam(guardID) == unitTeam then
		pending[guardID] = unitID
	end
end

local function checkGuard(guardID, guardedID, teamID)
	if spGetUnitTeam(guardedID) ~= teamID or spGetUnitTeam(guardID) ~= teamID then
		return
	end
	local command, target = currentUnitOrder(spGetUnitCurrentCommand(guardedID))
	local guard, _, tag, guarded = spGetUnitCurrentCommand(guardID)
	if not command or target ~= guardID or guard ~= CMD_GUARD or guarded ~= guardedID then
		return
	end

	local guardDefID = Spring.GetUnitDefID(guardID)
	if not guardDefID then
		return
	end
	local def = UnitDefs[guardDefID]
	if not def or def.canFly or def.isBuilder or def.isImmobile then
		return
	end
	local bx, _, bz = spGetUnitPosition(guardedID)
	local gx, _, gz = spGetUnitPosition(guardID)
	local radius = Spring.GetUnitBuildeeRadius(guardID)
	local buildRange = Spring.GetUnitEffectiveBuildRange(guardedID)
	if not bx or not gx or not radius then
		return
	end
	local dx, dz = gx - bx, gz - bz
	local range = buildRange and buildRange + radius or guardRules.guardStoppedExtraDistance
	local distanceSq = dx * dx + dz * dz
	if distanceSq <= range * range then
		return
	end

	-- Inside guardMovingProximityGoal the guard can copy the approaching unit's velocity.
	if distanceSq >= GUARD_RANGE_SQ then
		return true
	end
	local vx, _, vz = spGetUnitVelocity(guardID)
	local ux, _, uz = spGetUnitVelocity(guardedID)
	if not vx or not ux or dx * vx + dz * vz <= 0 or dx * ux + dz * uz <= 0 then
		return true
	end

	-- A single parameter can also be a state or a number unrelated to the guard.
	local index = Spring.FindUnitCmdDesc(guardedID, command)
	local descriptions = index and spGetUnitCmdDescs(guardedID, index)
	local desc = descriptions and descriptions[1]
	if not desc or not unitTargetTypes[desc.type] then
		return
	end

	-- Insert before this guard tag only. If the player replaced it in the meantime, the insert is ignored.
	local scale = 0.9 * range / math.sqrt(distanceSq)
	local x, z = bx + dx * scale, bz + dz * scale
	local y = Spring.GetGroundHeight(x, z)
	if Spring.TestMoveOrder(guardDefID, x, y, z) then
		Spring.GiveOrderToUnit(guardID, CMD.INSERT, { tag, CMD.MOVE, CMD.OPT_INTERNAL, x, y, z }, 0)
	end
end

function widget:GameFrame(frame)
	if frame % 5 ~= 0 or not next(pending) then
		return
	end
	local teamID = Spring.GetLocalTeamID()
	local spectating = Spring.GetSpectatingState()
	for guardID, guardedID in pairs(pending) do
		if spectating or not checkGuard(guardID, guardedID, teamID) then
			pending[guardID] = nil
		end
	end
end

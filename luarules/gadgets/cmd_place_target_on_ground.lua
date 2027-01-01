local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Place Target On Ground",
		desc = "Make some units, like nukes, target ground instead of units",
		author = "Itanthias, Chronographer",
		date = "August 2023",
		license = "GNU GPL, v2 or later",
		layer = -12,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local place_target_on_ground = {}
for uDefID, uDef in pairs(UnitDefs) do
	local weapons = uDef.weapons
	for i = 1, #weapons do
		local wDef = WeaponDefs[weapons[i].weaponDef]
		if wDef.customParams then
			if wDef.customParams.place_target_on_ground then
				place_target_on_ground[uDefID] = true
			end
		end
	end
end

local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spGetUnitCmdDescs = Spring.GetUnitCmdDescs
local spEditUnitCmdDesc = Spring.EditUnitCmdDesc
local spGetUnitPosition = Spring.GetUnitPosition
local spGetGroundHeight = Spring.GetGroundHeight
local reissueOrder = Game.Commands.ReissueOrder
local spGetTeamAllyTeamID = Spring.GetTeamAllyTeamID
local spGetPlayerList = Spring.GetPlayerList
local spGetUnitLosState = Spring.GetUnitLosState
local spGetUnitLeavesGhost = Spring.GetUnitLeavesGhost
local CallAsTeam = CallAsTeam
local clamp = math.clamp
local bit_and = math.bit_and
local mapx = Game.mapSizeX
local mapz = Game.mapSizeZ

local LOS_PREVLOS = 4 -- raw los state bit: has been in los before

local CMD_ATTACK = CMD.ATTACK
local CMD_UNIT_SET_TARGET = GameCMD.UNIT_SET_TARGET
local CMD_UNIT_SET_TARGET_NO_GROUND = GameCMD.UNIT_SET_TARGET_NO_GROUND
local CMD_UNIT_SET_TARGET_RECTANGLE = GameCMD.UNIT_SET_TARGET_RECTANGLE
local CMDTYPE_ICON_MAP = CMDTYPE.ICON_MAP

local hasVoid = BAR.Lava.isVoidWater

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(GameCMD.GHOST_ATTACK)
	gadgetHandler:RegisterAllowCommand(GameCMD.GHOST_SET_TARGET)
	gadgetHandler:RegisterAllowCommand(CMD_ATTACK)
	-- note to future devs, if you are registering UNIT_SET_TARGET, then the gadget layer must be below unit_target_on_the_move.lua
	gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET)
	gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET_NO_GROUND)
	gadgetHandler:RegisterAllowCommand(CMD_UNIT_SET_TARGET_RECTANGLE)
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	if place_target_on_ground[unitDefID] then
		local cmdDesc
		local cmdIdx = spFindUnitCmdDesc(unitID, CMD_ATTACK)
		if cmdIdx then
			cmdDesc = spGetUnitCmdDescs(unitID, cmdIdx, cmdIdx)[1]
			if cmdDesc then
				cmdDesc.type = CMDTYPE_ICON_MAP -- Forces attack commands to accept (x,y,z) spatial coordinates, and not allow unitIDs as valid parameters.
				-- HOWEVER, this does not seem to propagate to default right click commands.
				-- so the below AllowCommand function checks for any attacks just targeting a unitID and places the command on the floor.
				spEditUnitCmdDesc(unitID, cmdIdx, cmdDesc)
			end
		end

		cmdIdx = spFindUnitCmdDesc(unitID, CMD_UNIT_SET_TARGET)
		if cmdIdx then
			cmdDesc = spGetUnitCmdDescs(unitID, cmdIdx, cmdIdx)[1]
			if cmdDesc then
				cmdDesc.type = CMDTYPE_ICON_MAP
				spEditUnitCmdDesc(unitID, cmdIdx, cmdDesc)
			end
		end

		cmdIdx = spFindUnitCmdDesc(unitID, CMD_UNIT_SET_TARGET_NO_GROUND)
		if cmdIdx then
			cmdDesc = spGetUnitCmdDescs(unitID, cmdIdx, cmdIdx)[1]
			if cmdDesc then
				cmdDesc.type = CMDTYPE_ICON_MAP
				spEditUnitCmdDesc(unitID, cmdIdx, cmdDesc)
			end
		end

		cmdIdx = spFindUnitCmdDesc(unitID, CMD_UNIT_SET_TARGET_RECTANGLE)
		if cmdIdx then
			cmdDesc = spGetUnitCmdDescs(unitID, cmdIdx, cmdIdx)[1]
			if cmdDesc then
				cmdDesc.type = CMDTYPE_ICON_MAP
				spEditUnitCmdDesc(unitID, cmdIdx, cmdDesc)
			end
		end
	end
end

-- The target position as the team knows it, or nil. Synced Lua and teams without players read the true position.
local function getKnownPosition(targetID, teamID, fromLua)
	if fromLua or not spGetPlayerList(teamID)[1] then
		return spGetUnitPosition(targetID)
	end

	local x, y, z = CallAsTeam(teamID, spGetUnitPosition, targetID)
	if x then
		-- Radar error can move the position off the map, where the engine refuses attack orders.
		return clamp(x, 0, mapx - 1), y, clamp(z, 0, mapz - 1)
	end

	local allyTeamID = spGetTeamAllyTeamID(teamID)
	if Spring.GetGhostPosition then
		-- Contact was lost while the unit order was in flight. Only the observer's
		-- saved sighting is safe, even if the engine has reused the unit ID.
		if GG.GetLostUnitGhost then
			local _, gx, gy, gz = GG.GetLostUnitGhost(targetID, allyTeamID)
			return gx, gy, gz
		end
		return
	end

	-- Older engines show a ghost for previously seen buildings.
	if spGetUnitLeavesGhost(targetID) and bit_and(spGetUnitLosState(targetID, allyTeamID, true), LOS_PREVLOS) ~= 0 then
		return spGetUnitPosition(targetID)
	end
end

function gadget:AllowCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua,
	fromInsert
)
	-- Final fallback if an attack or set-target command with a unitID parameter is otherwise given unexpectedly
	-- usually from user side DefaultCommand widget function
	if place_target_on_ground[unitDefID] then
		local ghostAttack = cmdID == GameCMD.GHOST_ATTACK
		local ghostOrder = ghostAttack or cmdID == GameCMD.GHOST_SET_TARGET
		if ghostOrder and (#cmdParams ~= 1 or not Spring.GetGhostPosition) then
			return false
		end
		-- no need to check cmdID due to RegisterAllowCommand above
		if hasVoid and (#cmdParams == 3 or #cmdParams == 4) then
			local x, y, z = cmdParams[1], cmdParams[2], cmdParams[3]
			if x ~= nil and (y < 0) and (x >= 0 and x <= mapx) and (z >= 0 and z <= mapz) then
				return false
			end
		elseif #cmdParams == 1 then -- give an attack command at the ground, and deny the initial attack unit command
			local basePointX, _, basePointZ
			if ghostOrder then
				basePointX, _, basePointZ = Spring.GetGhostPosition(cmdParams[1], spGetTeamAllyTeamID(unitTeam))
				cmdID = ghostAttack and CMD_ATTACK or CMD_UNIT_SET_TARGET
			else
				basePointX, _, basePointZ = getKnownPosition(cmdParams[1], unitTeam, fromLua)
			end
			if basePointX and basePointZ then
				local yGround = spGetGroundHeight(basePointX, basePointZ)
				if hasVoid and (yGround < 0) then
					return false
				end
				reissueOrder(unitID, cmdID, { basePointX, yGround, basePointZ }, cmdOptions, cmdTag, fromInsert)
			end
			return false
		end
	end
	return true
end

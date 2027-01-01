local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "No Rush Mode",
		desc = "Stops players from executing commands out-of-their or within-an-enemy startbox for a set amount of time.",
		author = "Damgam, Chemdude8",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = Spring.GetModOptions().norushtimer > 0,
	}
end

local spGetGameFrame = Spring.GetGameFrame
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam

local norushtimer = Spring.GetModOptions().norushtimer * 60 * Game.gameSpeed -- modoption is in minutes
local confinedToBase = not Spring.GetModOptions().norushmiddlefree
local teamToAllyTeamTable = {}
local CMD_ATTACK_TARGETS = GameCMD.ATTACK_TARGETS
local CMD_UNIT_SET_TARGETS = GameCMD.UNIT_SET_TARGETS

local CommandsToCatchMap =
	{ -- CMDTYPES: ICON_MAP, ICON_AREA, ICON_UNIT_OR_MAP, ICON_UNIT_OR_AREA, ICON_UNIT_FEATURE_OR_AREA, ICON_BUILDING
		[CMD.MOVE] = true,
		[CMD.PATROL] = true,
		[CMD.FIGHT] = true,
		[CMD.ATTACK] = true,
		[CMD.AREA_ATTACK] = true,
		[CMD.REPAIR] = true,
		[CMD.LOAD_UNITS] = true,
		[CMD.UNLOAD_UNITS] = true,
		[CMD.UNLOAD_UNIT] = true,
		[CMD.RECLAIM] = true,
		[CMD.DGUN] = true,
		[CMD.RESTORE] = true,
		[CMD.RESURRECT] = true,
		[CMD.CAPTURE] = true,
		[34923] = true, -- Set Target
	}

local CommandsToCatchUnit = { -- CMDTYPES: ICON_UNIT, ICON_UNIT_OR_MAP, ICON_UNIT_OR_AREA
	[CMD.ATTACK] = true,
	[CMD.GUARD] = true,
	[CMD.REPAIR] = true,
	[CMD.LOAD_UNITS] = true,
	[CMD.LOAD_ONTO] = true,
	[CMD.UNLOAD_UNITS] = true,
	[CMD.RECLAIM] = true,
	[CMD.DGUN] = true,
	[CMD.CAPTURE] = true,
	[34923] = true, -- Set Target
	[34926] = true, -- Set Targets
	[CMD_ATTACK_TARGETS] = true,
}

local CommandsToCatchFeature = { -- CMDTYPES: ICON_UNIT_FEATURE_OR_AREA
	[CMD.RECLAIM] = true,
	[CMD.RESURRECT] = true,
}

local TeamIDsToExclude = {} -- dynamically filled below

for _, teamID in ipairs(Spring.GetTeamList()) do
	if BAR.Utilities.IsPvETeam(teamID) then
		TeamIDsToExclude[teamID] = true
	end
end

if gadgetHandler:IsSyncedCode() then
	local StartboxLib = require("luarules/gadgets/include/startbox_utilities")
	local SPAWN_CHOOSE_IN_GAME = 2
	local isFFA = BAR.Utilities.Gametype.IsFFA()
	local gaiaAllyTeamID = Spring.GetTeamAllyTeamID(Spring.GetGaiaTeamID())
	local rushTimerComplete = false

	local hasPolygonBoxes = false
	local boxBounds = {} -- by allyTeamID, nil for Gaia and for ally teams without a box

	local function readStartboxes()
		hasPolygonBoxes = select(3, StartboxLib.GetConfig())
		for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
			if allyTeamID ~= gaiaAllyTeamID and StartboxLib.HasStartbox(allyTeamID) then
				local xMin, zMin, xMax, zMax = StartboxLib.GetBounds(allyTeamID)
				boxBounds[allyTeamID] = { xMin = xMin, zMin = zMin, xMax = xMax, zMax = zMax }
			end
		end
	end

	-- With fixed start positions game_startbox_config widens the engine boxes to the whole map in its Initialize.
	if norushtimer > 0 and not isFFA then
		readStartboxes()
	end

	local function isInBox(allyTeamID, x, z)
		local bounds = boxBounds[allyTeamID]
		if not bounds then
			return true
		end
		return x >= bounds.xMin
			and x <= bounds.xMax
			and z >= bounds.zMin
			and z <= bounds.zMax
			and (not hasPolygonBoxes or StartboxLib.IsInside(allyTeamID, x, z))
	end

	local function RushStartboxCheck(posx, posy, posz, allyTeamID)
		if confinedToBase then
			return isInBox(allyTeamID, posx, posz)
		end
		for boxedAllyTeamID in pairs(boxBounds) do
			if boxedAllyTeamID ~= allyTeamID and isInBox(boxedAllyTeamID, posx, posz) then
				return false
			end
		end
		return true
	end

	-- Environmental damage is not an attack, so it is never negated inside the startbox:
	-- lava (map_lava.lua), drowning and water fall damage (unit_water_depth_damage.lua) use the
	-- engine water damage type, and ground/object collisions are fall damage.
	local environmentalDamageTypes = {
		[Game.envDamageTypes.Water] = true,
		[Game.envDamageTypes.GroundCollision] = true,
		[Game.envDamageTypes.ObjectCollision] = true,
	}

	function gadget:Initialize()
		-- After game_ffa_start_setup's shuffle. Assigned FFA start positions do not follow the boxes, so none are read.
		if isFFA and Game.startPosType == SPAWN_CHOOSE_IN_GAME then
			readStartboxes()
		end

		gadgetHandler:RegisterAllowCommand(CMD.BUILD)

		local registered = { [CMD.BUILD] = true }

		for _, commandList in ipairs({ CommandsToCatchMap, CommandsToCatchUnit, CommandsToCatchFeature }) do
			for command in pairs(commandList) do
				if not registered[command] then
					gadgetHandler:RegisterAllowCommand(command)
					registered[command] = true
				end
			end
		end
	end

	local function isNoRushRestricted()
		if rushTimerComplete then
			return false
		end
		local frame = spGetGameFrame()
		if frame < norushtimer then
			return true
		end

		rushTimerComplete = true
		return false
	end

	function gadget:AllowCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag, synced)
		local allowed = true

		if isNoRushRestricted() and not TeamIDsToExclude[unitTeam] then
			local _, _, _, _, _, allyTeamID = Spring.GetTeamInfo(unitTeam, false)

			if cmdID < 0 then
				if cmdParams[1] and cmdParams[2] and cmdParams[3] then
					if not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3], allyTeamID) then
						allowed = false
					end
				end
			elseif CommandsToCatchMap[cmdID] and #cmdParams >= 3 then
				if not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3], allyTeamID) then
					allowed = false
				end

				if cmdParams[4] and not cmdParams[6] then -- might be map pos with radius, check radius range too
					if
						not RushStartboxCheck(cmdParams[1] + cmdParams[4], cmdParams[2], cmdParams[3], allyTeamID)
						or not RushStartboxCheck(cmdParams[1] - cmdParams[4], cmdParams[2], cmdParams[3], allyTeamID)
						or not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3] + cmdParams[4], allyTeamID)
						or not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3] - cmdParams[4], allyTeamID)
					then
						allowed = false
					end
				end
			elseif cmdID == CMD_ATTACK_TARGETS or cmdID == CMD_UNIT_SET_TARGETS then
				for i = 1, #cmdParams do
					local x, y, z = Spring.GetUnitPosition(cmdParams[i])
					if x and not RushStartboxCheck(x, y, z, allyTeamID) then
						allowed = false
						break
					end
				end
			elseif CommandsToCatchUnit[cmdID] and #cmdParams == 1 then
				local targetUnitID = cmdParams[1]
				if Spring.GetUnitDefID(targetUnitID) then
					local x, y, z = Spring.GetUnitPosition(targetUnitID)
					if not RushStartboxCheck(x, y, z, allyTeamID) then
						allowed = false
					end
				elseif Spring.GetFeatureDefID(targetUnitID - Game.maxUnits) and CommandsToCatchFeature[cmdID] then -- maybe it's a feature that we want to reclaim?
					local x, y, z = Spring.GetFeaturePosition(targetUnitID - Game.maxUnits)
					if not RushStartboxCheck(x, y, z, allyTeamID) then
						allowed = false
					end
				end
			elseif CommandsToCatchFeature[cmdID] and #cmdParams == 1 then
				local targetFeatureID = cmdParams[1]
				if Spring.GetFeatureDefID(targetFeatureID - Game.maxUnits) then
					local x, y, z = Spring.GetFeaturePosition(targetFeatureID - Game.maxUnits)
					if not RushStartboxCheck(x, y, z, allyTeamID) then
						allowed = false
					end
				end
			end
		end

		return allowed
	end

	function gadget:UnitPreDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponID,
		projectileID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if not isNoRushRestricted() or environmentalDamageTypes[weaponID] then
			return
		end
		-- compare (damaged) unit location to allyTeam startboxes and negate damage if they are in their box
		local posx, _, posz = spGetUnitPosition(unitID)
		local unitAllyTeam = teamToAllyTeamTable[unitTeam]
		if not unitAllyTeam then
			unitAllyTeam = spGetUnitAllyTeam(unitID)
			teamToAllyTeamTable[unitTeam] = unitAllyTeam
		end

		if isInBox(unitAllyTeam, posx, posz) then
			return 0, 0
		end
	end
end

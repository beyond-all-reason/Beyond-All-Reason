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

-- Get Startbox Area of every player
local positionCheckLibrary = require("luarules/Utilities/damgam_lib/position_checks")
local norushtimer = Spring.GetModOptions().norushtimer * 60 * Game.gameSpeed -- modoption is in minutes
local confinedToBase = not Spring.GetModOptions().norushmiddlefree
local teamToAllyTeamTable = {}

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
		[GameCMD.TRANSPORT_UNLOAD_UNIT] = true,
		[GameCMD.TRANSPORT_UNLOAD_ALL] = true,
		[CMD.RECLAIM] = true,
		[CMD.DGUN] = true,
		[CMD.RESTORE] = true,
		[CMD.RESURRECT] = true,
		[CMD.CAPTURE] = true,
		[34923] = true, -- Set Target
	}

local noAreaCommands = { -- commands that cannot ever use params[4] as an area
		[CMD.MOVE] = true, -- i can't find if the "line dragged" move is an actual 4th param, it seems not;
		[CMD.PATROL] = true, -- no 4th params, one 4th params is probably a game-side modified malformed command
		--[CMD.FIGHT] = true, -- to be defined, it seems to take a variety of 1 to >= 6 params and i couldn't tell which are those yet.
		[CMD.UNLOAD_UNIT] = true, -- params[4] is passengerID|nil
		[GameCMD.TRANSPORT_UNLOAD_UNIT] = true, -- params[4] is passengerID|nil
		[GameCMD.TRANSPORT_UNLOAD_ALL] = true, -- params[4] is originalX|nil
		[CMD.DGUN] = true, -- never a 4th param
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
}

local CommandsToCatchFeature = { -- CMDTYPES: ICON_UNIT_FEATURE_OR_AREA
	[CMD.RECLAIM] = true,
	[CMD.RESURRECT] = true,
}

local LuaAIsToExclude = {
	ScavengersAI = true,
	RaptorsAI = true,
}

local TeamIDsToExclude = {} -- dynamically filled below

local function RushStartboxCheck(posx, posy, posz, allyTeamID)
	if confinedToBase then
		return positionCheckLibrary.StartboxCheck(posx, posy, posz, allyTeamID)
	end
	return positionCheckLibrary.NotInEnemyStartboxCheck(posx, posy, posz, allyTeamID)
end

for _, teamID in ipairs(Spring.GetTeamList()) do
	local teamLuaAI = Spring.GetTeamLuaAI(teamID)
	if teamLuaAI and LuaAIsToExclude[teamLuaAI] then
		TeamIDsToExclude[teamID] = true
	end
end

if gadgetHandler:IsSyncedCode() then
	local rushTimerComplete = false

	-- Environmental damage is not an attack, so it is never negated inside the startbox:
	-- lava (map_lava.lua), drowning and water fall damage (unit_water_depth_damage.lua) use the
	-- engine water damage type, and ground/object collisions are fall damage.
	local environmentalDamageTypes = {
		[Game.envDamageTypes.Water] = true,
		[Game.envDamageTypes.GroundCollision] = true,
		[Game.envDamageTypes.ObjectCollision] = true,
	}

	function gadget:Initialize()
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

				if (not noAreaCommands[cmdID]) and cmdParams[4] and not cmdParams[6] then -- might be map pos with radius, check radius range too
					if
						not RushStartboxCheck(cmdParams[1] + cmdParams[4], cmdParams[2], cmdParams[3], allyTeamID)
						or not RushStartboxCheck(cmdParams[1] - cmdParams[4], cmdParams[2], cmdParams[3], allyTeamID)
						or not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3] + cmdParams[4], allyTeamID)
						or not RushStartboxCheck(cmdParams[1], cmdParams[2], cmdParams[3] - cmdParams[4], allyTeamID)
					then
						allowed = false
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
		local posx, posy, posz = spGetUnitPosition(unitID)
		local unitAllyTeam = teamToAllyTeamTable[unitTeam]
		if not unitAllyTeam then
			unitAllyTeam = spGetUnitAllyTeam(unitID)
			teamToAllyTeamTable[unitTeam] = unitAllyTeam
		end

		if positionCheckLibrary.StartboxCheck(posx, posy, posz, unitAllyTeam) then
			return 0, 0
		end
	end
end

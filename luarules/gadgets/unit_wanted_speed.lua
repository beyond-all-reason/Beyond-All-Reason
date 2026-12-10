--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if not gadgetHandler:IsSyncedCode() then
	return
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name = "Wanted Speed",
		desc = "Adds a command which sets maxWantedSpeed.",
		author = "rlcevg",
		date = "10 December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = not CMD.SET_WANTED_MAX_SPEED, --  loaded by default?
	}
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local CMD_WANTED_SPEED = GameCMD.WANTED_SPEED

local attributes = VFS.Include("luarules/gadgets/include/unit_attributes_control.lua")

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
-- Command Handling

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
	if cmdID ~= CMD_WANTED_SPEED then
		return true
	end
	local wantedSpeed = cmdParams[1]
	attributes.SetUnitAttribute(unitID, "maxWantedSpeed", (wantedSpeed or 2000))
	return false
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

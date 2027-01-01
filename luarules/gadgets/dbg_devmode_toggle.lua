local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Dev Mode Toggle",
		desc = "Switches the game's dev mode (the isDevMode rules param) on or off in a single player game",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- (with other players it would change what everyone's game runs)
if not BAR.Utilities.Gametype.IsSinglePlayer() then
	return
end

if gadgetHandler:IsSyncedCode() then
	-- "devmode:1" / "devmode:0", from the options' dev tab; luarules/gadgets.lua keeps devModeToggle over a LuaRules reload
	local function onDevMode(payload, playerID)
		local on = payload:match("^[01]$")
		if not on then
			return
		end
		local _, _, spectator = Spring.GetPlayerInfo(playerID, false)
		if spectator ~= false then
			return
		end
		on = tonumber(on)
		Spring.SetGameRulesParam("devModeToggle", on)
		Spring.SetGameRulesParam("isDevMode", on)
		SendToUnsynced("devModeToggled", playerID)
	end

	function gadget:Initialize()
		gadgetHandler:RegisterLuaMsg("devmode", onDevMode)
	end
else
	-- the switcher's interface reloads: most widgets check dev mode as they load
	local function toggled(_, playerID)
		if playerID == Spring.GetMyPlayerID() and not Spring.IsReplay() then
			Spring.SendCommands("luaui reload")
		end
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("devModeToggled", toggled)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction("devModeToggled")
	end
end

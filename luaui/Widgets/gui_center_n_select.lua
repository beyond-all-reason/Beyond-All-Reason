local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Select n Center!",
		desc = "Selects and centers the Commander at the start of the game.",
		author = "quantum and Evil4Zerggin",
		date = "19 April 2008",
		license = "GNU GPL, v2 or later",
		layer = 5,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	-- map editor sessions start without commanders; missions set editor_sandbox too, but do have units to center on
	local modOptions = Spring.GetModOptions()
	local isMission = tostring(modOptions.mission_editor_play or "") == "1" or modOptions.missionoptions ~= nil
	if tostring(modOptions.editor_sandbox or "") == "1" and not isMission then
		widgetHandler:RemoveWidget()
	end
end

function widget:Update()
	local t = Spring.GetGameSeconds()
	local isSpec = select(3, Spring.GetPlayerInfo(Spring.GetLocalPlayerID(), false))
	if isSpec or t > 10 then
		widgetHandler:RemoveWidget()
		return
	end
	if t > 0 then
		local unitArray = Spring.GetTeamUnits(Spring.GetLocalTeamID())
		if unitArray[1] then
			-- scenarios can start with other units than the commander, or without one: then only center
			local commanderID
			for i = 1, #unitArray do
				local unitDefID = Spring.GetUnitDefID(unitArray[i])
				if unitDefID and UnitDefs[unitDefID].customParams.iscommander then
					commanderID = unitArray[i]
					break
				end
			end
			local x, y, z = Spring.GetUnitPosition(commanderID or unitArray[1])
			Spring.SetCameraTarget(x, y, z)
			if commanderID then
				Spring.SelectUnitArray({ commanderID })
			end
			widgetHandler:RemoveWidget()
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

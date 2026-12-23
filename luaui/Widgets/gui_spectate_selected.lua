local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Spectate Selected",
		desc = "Automatically spectates owner of selected unit",
		author = "Niobium",
		version = "1.0",
		date = "April 2011",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetSpectatingState = Spring.GetSpectatingState

local spGetUnitTeam = Spring.GetUnitTeam
local spec, fullview = spGetSpectatingState()
local myTeamID = spGetMyTeamID()

local switchToTeam

function widget:PlayerChanged()
	spec, fullview = spGetSpectatingState()
	if myTeamID ~= spGetMyTeamID() then
		myTeamID = spGetMyTeamID()
		switchToTeam = nil
	end
end

function widget:SelectionChanged(sel)
	if spec then
		local selTeam = sel[1] and spGetUnitTeam(sel[1])
		switchToTeam = selTeam ~= myTeamID and selTeam or nil
	end
end

local sec = 0
function widget:Update(dt)
	if spec then
		sec = sec + dt
		if sec > 1.5 and switchToTeam ~= nil then -- added a delay cause doing too quick changes is perf costly, happens when you area drag lots of mixed team units
			local teamID = switchToTeam
			local oldMapDrawMode = Spring.GetMapDrawMode()
			Spring.SendCommands("specteam " .. teamID) -- runs PlayerChanged, which clears switchToTeam
			local newMapDrawMode = Spring.GetMapDrawMode()
			if oldMapDrawMode == "los" and oldMapDrawMode ~= newMapDrawMode then
				Spring.SendCommands("togglelos")
			end

			myTeamID = teamID
			sec = 0
			switchToTeam = nil
		end
	end
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Auto First Build Facing",
		desc = "Set buildfacing toward map center on the first building placed",
		author = "zwzsg with lotsa help from #lua channel",
		date = "October 26, 2008",
		license = "Free",
		layer = 0,
		enabled = true,
	}
end

-- Localized functions for performance
local mathAbs = math.abs

-- Localized Spring API for performance
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetBuildFacing = Spring.GetBuildFacing

local FACING_SOUTH, FACING_EAST, FACING_NORTH, FACING_WEST = 0, 1, 2, 3

local initialFacing = spGetBuildFacing()
local x = 0
local z = 0
local n = 0

function widget:Initialize()
	-- after a mid-game reload the first building is long placed, and the units' center is never computed
	if Spring.GetGameFrame() >= 3 or Spring.GetSpectatingState() then
		widgetHandler:RemoveWidget()
	end
end

-- Count all units and calculate their barycenter
function widget:GameFrame(f)
	if f == 3 then
		if Spring.GetTeamUnitCount(spGetMyTeamID()) and Spring.GetTeamUnitCount(spGetMyTeamID()) > 0 then
			local units = Spring.GetTeamUnits(spGetMyTeamID())
			for i = 1, #units do
				local ux = 0
				local uz = 0
				ux, _, uz = Spring.GetUnitPosition(units[i])
				if ux and uz then
					x = x + ux
					z = z + uz
					n = n + 1
				end
			end
		end
		if n == 0 then
			widgetHandler:RemoveWidget()
			return
		end
		x = x / n
		z = z / n
		widget.widgetHandler.RemoveCallIn(widget.widget, "GameFrame")
	end
end

function widget:PlayerChanged()
	if Spring.GetSpectatingState() then
		widgetHandler:RemoveWidget()
	end
end

local function getFacingTowardCenter(fromX, fromZ)
	if mathAbs(Game.mapSizeX - 2 * fromX) > mathAbs(Game.mapSizeZ - 2 * fromZ) then
		return 2 * fromX > Game.mapSizeX and FACING_WEST or FACING_EAST
	else
		return 2 * fromZ > Game.mapSizeZ and FACING_NORTH or FACING_SOUTH
	end
end

-- Where the building being placed is faced from: the start position in pregame, later the units' center.
-- nil while no building is being placed, or that place is not known yet
local function getFirstBuildOrigin()
	if Spring.GetGameFrame() <= 0 then
		local pregameBuild = WG["pregame-build"]
		if pregameBuild and pregameBuild.getPreGameDefID and pregameBuild.getPreGameDefID() then
			local startX, _, startZ = Spring.GetTeamStartPosition(spGetMyTeamID())
			-- 0, 0 when none is chosen
			if startX and (startX ~= 0 or startZ ~= 0) then
				return startX, startZ
			end
		end
	elseif n > 0 then
		local _, cmd = Spring.GetActiveCommand()
		if cmd and cmd < 0 then
			return x, z
		end
	end
end

-- Set buildfacing the first time a building is about to be built, unless the player has set one before that
function widget:Update()
	if spGetBuildFacing() == initialFacing then
		local fromX, fromZ = getFirstBuildOrigin()
		if not fromX then
			return
		end
		Spring.SetBuildFacing(getFacingTowardCenter(fromX, fromZ))
	end
	widget.widgetHandler.RemoveCallIn(widget.widget, "Update")
end

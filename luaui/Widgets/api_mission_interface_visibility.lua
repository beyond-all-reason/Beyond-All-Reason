local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mission Interface Visibility",
		desc = "Hides the interface components a mission asks to hide, leaving the player in control",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		hidden = true, -- not in the widget selector: the player cannot switch it off
	}
end

local spGetGameRulesParam = Spring.GetGameRulesParam

local REASON = "missionInterfaceVisibility"
-- Written by luarules/mission_api/actions/interface/interface_visibility.lua. Read every Update, as the
-- Player Input Lock does: synced code runs between frames too, so a change during a pause shows at once.
local VISIBILITY_PARAM = "missionInterfaceVisibility"
-- What a mission tells the player with stays when it hides everything, unless it hides these by name.
local MISSION_COMPONENTS = { "intel", "objectives" }

local gameOver = false
local applied ---@type string? the param as last followed, nil while nothing is hidden

local function followRulesParam()
	local encoded = spGetGameRulesParam(VISIBILITY_PARAM) ---@as string?
	if gameOver then
		encoded = nil
	end
	if encoded == applied then
		return
	end
	applied = encoded
	if not encoded then
		widgetHandler:ShowComponents(REASON)
		return
	end

	local visibility = Json.decode(encoded)
	if not visibility.all then
		widgetHandler:HideComponents(REASON, visibility.hidden)
		return
	end

	local isHidden = table.toSet(visibility.hidden)
	local keep = visibility.shown
	for _, component in ipairs(MISSION_COMPONENTS) do
		if not isHidden[component] then
			keep[#keep + 1] = component
		end
	end
	widgetHandler:HideAllComponents(REASON, keep)
end

function widget:Update()
	followRulesParam()
end

-- The end screen needs the interface, also after a reload.
function widget:GameOver()
	gameOver = true
	followRulesParam()
end

function widget:Initialize()
	if not spGetGameRulesParam("inMission") then
		widgetHandler:RemoveWidget(self)
		return
	end
	gameOver = Spring.IsGameOver()
	followRulesParam()
end

function widget:Shutdown()
	if applied then
		widgetHandler:ShowComponents(REASON)
	end
end

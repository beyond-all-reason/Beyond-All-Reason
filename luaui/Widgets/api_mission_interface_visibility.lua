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

local REASON = "missionInterfaceVisibility"
-- Written by luarules/mission_api/actions/interface/interface_visibility.lua.
local VISIBILITY_PARAM = "missionInterfaceVisibility"
local CHANGED_GLOBAL = "MissionInterfaceVisibilityChanged"
-- What a mission tells the player with stays through HideUI, unless the mission hides it by name.
local MISSION_COMPONENTS = { "intel", "objectives" }

local gameOver = false
local hiding = false

local function showAll()
	if hiding then
		widgetHandler:ShowComponents(REASON)
		hiding = false
	end
end

local function followVisibility()
	local encoded = not gameOver and Spring.GetGameRulesParam(VISIBILITY_PARAM)
	if not encoded then
		showAll()
		return
	end

	hiding = true
	local visibility = Json.decode(encoded)
	if not visibility.all then
		widgetHandler:HideComponents(REASON, visibility.hidden)
		return
	end

	local isHidden = {}
	for _, component in ipairs(visibility.hidden or {}) do
		isHidden[component] = true
	end
	local shown = visibility.shown or {}
	for _, component in ipairs(MISSION_COMPONENTS) do
		if not isHidden[component] then
			shown[#shown + 1] = component
		end
	end
	widgetHandler:HideComponents(REASON, shown, true)
end

-- The end screen needs the interface, also after a reload.
function widget:GameOver()
	gameOver = true
	followVisibility()
end

function widget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		widgetHandler:RemoveWidget(self)
		return
	end
	gameOver = Spring.IsGameOver()
	widgetHandler:RegisterGlobal(CHANGED_GLOBAL, followVisibility)
	followVisibility()
end

function widget:Shutdown()
	widgetHandler:DeregisterGlobal(CHANGED_GLOBAL)
	showAll()
end

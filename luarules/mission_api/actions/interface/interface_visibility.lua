local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

-- Read by api_mission_interface_visibility; nil while nothing is hidden.
local VISIBILITY_PARAM = "missionInterfaceVisibility"
local SYNC_ACTION = "MissionInterfaceVisibilityChanged"

---@return string component the panel an element belongs to, the ID's part before its first dot
local function componentOf(elementID)
	return elementID:match("^[^.]*")
end

---@return table<string, true>
local function toSet(names)
	local set = {}
	for _, name in ipairs(names or {}) do
		set[name] = true
	end
	return set
end

---@return string[]? names sorted, nil for an empty set
local function toList(set)
	local names = {}
	for name in pairs(set) do
		names[#names + 1] = name
	end
	table.sort(names)
	return names[1] and names or nil
end

---@return boolean all whether every component is hidden but the shown ones
---@return table<string, true> shown
---@return table<string, true> hidden components hidden by name, also while not all are
local function read()
	local encoded = Spring.GetGameRulesParam(VISIBILITY_PARAM)
	local visibility = encoded and Json.decode(encoded) or {}
	return visibility.all == true, toSet(visibility.shown), toSet(visibility.hidden)
end

local function publish(all, shown, hidden)
	local visibility
	if all or next(hidden) then
		visibility = { all = all or nil, shown = all and toList(shown) or nil, hidden = toList(hidden) }
	end
	Spring.SetGameRulesParam(VISIBILITY_PARAM, visibility and Json.encode(visibility) or nil)
	SendToUnsynced(SYNC_ACTION)
end

local function hideUI()
	local _, _, hidden = read()
	publish(true, {}, hidden)
end

local function hideUIComponents(elementIDs)
	local all, shown, hidden = read()
	for _, elementID in ipairs(elementIDs) do
		local component = componentOf(elementID)
		hidden[component] = true
		shown[component] = nil
	end
	publish(all, shown, hidden)
end

local function showUI()
	publish(false, {}, {})
end

local function showUIComponents(elementIDs)
	local all, shown, hidden = read()
	for _, elementID in ipairs(elementIDs) do
		local component = componentOf(elementID)
		hidden[component] = nil
		shown[component] = true
	end
	publish(all, shown, hidden)
end

return {
	{
		type = "HideUI",
		parameters = {},
		actionFunction = hideUI,
	},
	{
		type = "HideUIComponents",
		parameters = {
			{ name = "elementIDs", required = true, type = ParameterTypes.UIElements },
		},
		actionFunction = hideUIComponents,
	},
	{
		type = "ShowUI",
		parameters = {},
		actionFunction = showUI,
	},
	{
		type = "ShowUIComponents",
		parameters = {
			{ name = "elementIDs", required = true, type = ParameterTypes.UIElements },
		},
		actionFunction = showUIComponents,
	},
}

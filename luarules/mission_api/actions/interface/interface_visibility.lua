local ParameterTypes = GG["MissionAPI"].Modules.ParameterTypes.Types

-- Read by the widget api_mission_interface_visibility; nil while nothing is hidden.
local VISIBILITY_PARAM = "missionInterfaceVisibility"

---@return boolean all whether every component is hidden but the shown ones
---@return table<string, true> shown
---@return table<string, true> hidden components hidden by name, also while not all are
local function read()
	local encoded = Spring.GetGameRulesParam(VISIBILITY_PARAM)
	if not encoded then
		return false, {}, {}
	end
	local visibility = Json.decode(encoded)
	return visibility.all, table.toSet(visibility.shown), table.toSet(visibility.hidden)
end

local function publish(all, shown, hidden)
	local encoded
	if all or next(hidden) then
		encoded = Json.encode({ all = all, shown = table.sortedKeys(shown), hidden = table.sortedKeys(hidden) })
	end
	Spring.SetGameRulesParam(VISIBILITY_PARAM, encoded)
end

---@param components table<string, true>? every component when left out
local function hideUI(components)
	local all, shown, hidden = read()
	if not components then
		publish(true, {}, hidden)
		return
	end

	for component in pairs(components) do
		hidden[component] = true
		shown[component] = nil
	end
	publish(all, shown, hidden)
end

---@param components table<string, true>? every component when left out
local function showUI(components)
	if not components then
		publish(false, {}, {})
		return
	end

	local all, shown, hidden = read()
	for component in pairs(components) do
		hidden[component] = nil
		shown[component] = all or nil
	end
	publish(all, shown, hidden)
end

return {
	{
		type = "HideUI",
		parameters = {
			{ name = "components", required = false, type = ParameterTypes.UIComponents },
		},
		actionFunction = hideUI,
	},
	{
		type = "ShowUI",
		parameters = {
			{ name = "components", required = false, type = ParameterTypes.UIComponents },
		},
		actionFunction = showUI,
	},
}

---
--- A player's interface events, such as clicks and hotkeys, carried from their client to the triggers.
---

local MESSAGE_PREFIX = "MissionInterfaceEvent:"
local MESSAGE_PATTERN = "^" .. MESSAGE_PREFIX .. "(%a+):(.+)$"
local AWAITED_KINDS_PARAM = "missionInterfaceEvents"

local CALLINS_BY_KIND = {
	click = "ElementClicked",
	hotkey = "HotkeyUsed",
}

---@param callins table<string, table?> the condition callins that have triggers
local function publishAwaitedKinds(callins)
	local awaitedKinds = {}
	for kind, callinName in pairs(CALLINS_BY_KIND) do
		if callins[callinName] then
			awaitedKinds[#awaitedKinds + 1] = kind
		end
	end
	if awaitedKinds[1] then
		Spring.SetGameRulesParam(AWAITED_KINDS_PARAM, table.concat(awaitedKinds, ","))
	end
end

---@return table<string, true>? isKindAwaited nil when the mission waits for no interface event
local function getAwaitedKinds()
	local awaitedKinds = Spring.GetGameRulesParam(AWAITED_KINDS_PARAM)
	if not awaitedKinds then
		return nil
	end
	local isKindAwaited = {}
	for _, kind in ipairs(string.split(awaitedKinds, ",")) do
		isKindAwaited[kind] = true
	end
	return isKindAwaited
end

---@return string message the Lua rules message that carries the event
local function writeEvent(kind, eventID)
	return MESSAGE_PREFIX .. kind .. ":" .. eventID
end

---@return string? callinName nil unless a player sent an interface event that a condition listens for
---@return string? eventID
local function readEvent(message, playerID)
	local kind, eventID = message:match(MESSAGE_PATTERN)
	local callinName = kind and CALLINS_BY_KIND[kind]
	if not callinName then
		return
	end

	local spectator = select(3, Spring.GetPlayerInfo(playerID, false))
	if spectator then
		return
	end

	return callinName, eventID
end

return {
	PublishAwaitedKinds = publishAwaitedKinds,
	GetAwaitedKinds = getAwaitedKinds,
	WriteEvent = writeEvent,
	ReadEvent = readEvent,
}

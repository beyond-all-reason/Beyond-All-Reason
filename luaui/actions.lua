--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  file:    actions.lua
--  brief:   action interface for text commands, and bound commands
--  author:  Dave Rodgers
--
--  Copyright (C) 2007.
--  Licensed under the terms of the GNU GPL, v2 or later.
--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local actionHandler = {
	textActions = {},
	keyPressActions = {},
	keyRepeatActions = {},
	keyReleaseActions = {},
	syncActions = {},
	-- Actions triggered by a currently held physical key, keyed by scancode and captured at press time.
	-- The engine rebuilds the action list at release time from a single key only with the live modifier state.
	-- So a modified bind (e.g. Shift+n) gets no matching release dispatch once the modifier is let go first.
	-- Capturing the press list makes chained or modified binds releasable.
	pressedKeyActions = {},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ParseTypes(types, def)
	if type(types) ~= "string" then
		types = def
	end
	local text = (string.find(types, "t") ~= nil)
	local keyPress = (string.find(types, "p") ~= nil)
	local keyRepeat = (string.find(types, "R") ~= nil)
	local keyRelease = (string.find(types, "r") ~= nil)
	return text, keyPress, keyRepeat, keyRelease
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Insertions
--

local function InsertCallInfo(callInfoList, widget, func, data, copiesActions)
	local layer = widget.whInfo.layer
	local index = 1
	for i, ci in ipairs(callInfoList) do
		local w = ci[1]
		if w == widget then
			return false --  already in the table
		end
		if layer >= w.whInfo.layer then
			index = i + 1
		end
	end
	table.insert(callInfoList, index, { widget, func, data, copiesActions })
	return true
end

function actionHandler:AddAction(widget, cmd, func, data, types, copiesActions)
	local function add(actionMap)
		local callInfoList = actionMap[cmd]
		if callInfoList == nil then
			callInfoList = {}
			actionMap[cmd] = callInfoList
		end
		return InsertCallInfo(callInfoList, widget, func, data, copiesActions)
	end

	-- make sure that this is a fully initialized widget
	if not widget.whInfo then
		error("LuaUI error adding action: please use widget:Initialize()")
	end

	-- default to text and keyPress  (not repeat or releases)
	local text, keyPress, keyRepeat, keyRelease = ParseTypes(types, "tp")

	local tSuccess, pSuccess, RSuccess, rSuccess = false, false, false, false

	if text then
		tSuccess = add(self.textActions)
	end
	if keyPress then
		pSuccess = add(self.keyPressActions)
	end
	if keyRepeat then
		RSuccess = add(self.keyRepeatActions)
	end
	if keyRelease then
		rSuccess = add(self.keyReleaseActions)
	end

	return tSuccess, pSuccess, RSuccess, rSuccess
end

local function AddMapAction(map, widget, cmd, func, data)
	local callInfoList = map[cmd]
	if callInfoList == nil then
		callInfoList = {}
		map[cmd] = callInfoList
	end
	return InsertCallInfo(callInfoList, widget, func, data)
end

function actionHandler:AddSyncAction(widget, cmd, func, data)
	return AddMapAction(self.syncActions, widget, cmd, func, data)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Removals
--

local function RemoveCallInfo(callInfoList, widget)
	local count = 0
	for i, callInfo in ipairs(callInfoList) do
		local w = callInfo[1]
		if w == widget then
			table.remove(callInfoList, i)
			count = count + 1
			-- break
		end
	end
	return count
end

function actionHandler:RemoveAction(widget, cmd, types)
	local function remove(actionMap)
		local callInfoList = actionMap[cmd]
		if callInfoList == nil then
			return false
		end
		local count = RemoveCallInfo(callInfoList, widget)
		if #callInfoList <= 0 then
			actionMap[cmd] = nil
		end
		return (count > 0)
	end

	-- default to removing all
	local text, keyPress, keyRepeat, keyRelease = ParseTypes(types, "tpRr")

	local tSuccess, pSuccess, RSuccess, rSuccess = false, false, false, false

	if text then
		tSuccess = remove(self.textActions)
	end
	if keyPress then
		pSuccess = remove(self.keyPressActions)
	end
	if keyRepeat then
		RSuccess = remove(self.keyRepeatActions)
	end
	if keyRelease then
		rSuccess = remove(self.keyReleaseActions)
	end

	return tSuccess, pSuccess, RSuccess, rSuccess
end

local function RemoveMapAction(map, widget, cmd)
	local callInfoList = map[cmd]
	if callInfoList == nil then
		return false
	end
	local count = RemoveCallInfo(callInfoList, widget)
	if #callInfoList <= 0 then
		map[cmd] = nil
	end
	return (count > 0)
end

function actionHandler:RemoveSyncAction(widget, cmd)
	return RemoveMapAction(self.syncActions, widget, cmd)
end

function actionHandler:RemoveWidgetActions(widget)
	local function clearActionList(actionMap)
		for cmd, callInfoList in pairs(actionMap) do
			RemoveCallInfo(callInfoList, widget)
			if #callInfoList <= 0 then
				actionMap[cmd] = nil
			end
		end
	end
	clearActionList(self.textActions)
	clearActionList(self.keyPressActions)
	clearActionList(self.keyRepeatActions)
	clearActionList(self.keyReleaseActions)
	clearActionList(self.syncActions)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Calls
--

local function CopyActionList(actions)
	local copy = {}
	for i, action in ipairs(actions) do
		local actionCopy = {}
		for k, v in pairs(action) do
			actionCopy[k] = v
		end
		copy[i] = actionCopy
	end
	return copy
end

actionHandler.CopyActionList = CopyActionList

-- A handler returns true to take the key, or false, true when it ran and leaves the key to the others.
-- muted: widgets whose handlers are passed over (actionHandler.mutedWidgets).
local function TryAction(actionMap, cmd, optLine, optWords, isRepeat, release, actions, key, scanCode, muted)
	local callInfoList = actionMap[cmd]
	if callInfoList == nil then
		return false
	end
	local shared = false
	for _, callInfo in ipairs(callInfoList) do
		if not (muted and muted[callInfo[1]]) then
			local func = callInfo[2]
			local data = callInfo[3]
			local callbacks = callInfo[4] and actions and CopyActionList(actions) or actions
			local taken, ran = func(cmd, optLine, optWords, data, isRepeat, release, callbacks, key, scanCode)
			if taken then
				return true
			end
			shared = shared or ran
		end
	end
	return false, shared
end

local function TryActionList(
	actionMap,
	actionsToTry,
	isRepeat,
	release,
	triggeringActions,
	key,
	scanCode,
	shared,
	muted
)
	for _, bAction in ipairs(actionsToTry) do
		local cmd = bAction.command
		local extra = bAction.extra
		local words = string.split(extra)

		local taken, ran =
			TryAction(actionMap, cmd, extra, words, isRepeat, release, triggeringActions, key, scanCode, muted)
		if taken then
			return true, bAction
		end
		-- Ran and left the key to the others: its handler said so, or it is held (a release handler ends it).
		if shared and (ran or actionMap[cmd] and actionHandler.keyReleaseActions[cmd]) then
			shared[#shared + 1] = bAction
		end
	end
	return false
end

---@param shared table[]? gets the press's actions that ran and left the key to the others
---@return boolean taken
---@return table? action the one of a press's actions that a handler took
function actionHandler:KeyAction(press, key, _, isRepeat, scanCode, actions, shared)
	local hasActions = actions ~= nil and next(actions) ~= nil

	if press then
		-- Remember which actions this physical key triggered, so their release can still be dispatched even when the modifier state no longer matches the bind at release time. Always written (nil included) so a press whose release never arrives cannot leave a stale list behind for the next press of the same key.
		if scanCode and not isRepeat then
			self.pressedKeyActions[scanCode] = hasActions and actions or nil
		end

		if not hasActions then
			return false
		end

		-- (a key press reaches no handler of a muted widget: the key goes on to its other actions. A release
		-- and a typed command still do)
		local actionSet = isRepeat and self.keyRepeatActions or self.keyPressActions
		return TryActionList(actionSet, actions, isRepeat, false, actions, key, scanCode, shared, self.mutedWidgets)
	end

	-- Release: prefer the action list captured at press time.
	local releaseActions = (scanCode and self.pressedKeyActions[scanCode]) or actions
	if scanCode then
		self.pressedKeyActions[scanCode] = nil
	end

	if not (releaseActions and next(releaseActions)) then
		return false
	end

	if TryActionList(self.keyReleaseActions, releaseActions, false, true, releaseActions, key, scanCode) then
		return true
	end

	return false
end

-- Drops a key's captured actions without dispatching them, for releases that never reach KeyAction: A textOwner can swallow the release of the key that installed it, which would otherwise leave the capture behind to be dispatched by some later release.
function actionHandler:ClearPressedKey(scanCode)
	if scanCode then
		self.pressedKeyActions[scanCode] = nil
	end
end

function actionHandler:TextAction(line)
	local words = string.split(line)
	local cmd = words[1]
	if cmd == nil then
		return false
	end
	-- remove the command from the words list and the raw line
	table.remove(words, 1)
	_, _, line = string.find(line, "[^%s]+[%s]+(.*)")
	if line == nil then
		line = "" -- no args
	end
	return TryAction(self.textActions, cmd, line, words, false, nil)
end

function actionHandler:RecvFromSynced(...)
	local arg1, arg2 = ...
	if type(arg1) == "string" then
		-- a raw sync msg
		local callInfoList = self.syncActions[arg1]
		if callInfoList == nil then
			return false
		end

		for _, callInfo in ipairs(callInfoList) do
			-- local widget = callInfo[1]
			local func = callInfo[2]
			if func(...) then
				return true
			end
		end
		return false
	end

	if type(arg1) == "number" then
		-- a proxied chat msg
		if type(arg2) == "string" then
			---@diagnostic disable-next-line: undefined-global
			return GotChatMsg(arg2, arg1)
		end
		return false
	end

	return false -- unknown type
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

actionHandler.HaveSyncAction = function()
	return (next(self.syncActions) ~= nil)
end

return actionHandler

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  file:    lua_messages.lua
--  brief:   sends each Lua rules message to the gadget that registered its type
--
--  A message is "type:payload" or only "type". Each type has a single receiver.
--  If the type is registered with an auth token, senders put the token directly
--  after the type: "type<authToken>:payload" or "type<authToken>".

local SEPARATOR = ":"

local isSynced = Script.GetSynced()

--------------------------------------------------------------------------------
--  Receivers  -----------------------------------------------------------------

---@class LuaMsgReceiver
---@field gadget table
---@field messageType string
---@field onMessage fun(payload: string, playerID: integer)

local luaMsgReceivers = {} ---@type table<string, LuaMsgReceiver?>
local function removeLuaMsgReceivers(gadget)
	for typeWithToken, receiver in pairs(luaMsgReceivers) do
		if receiver.gadget == gadget then
			luaMsgReceivers[typeWithToken] = nil
		end
	end
end

--------------------------------------------------------------------------------
--  Exports  -------------------------------------------------------------------

---Receives every Luarules message of a given type, until the gadget is removed.
---Gadgets can register from gadget:Initialize onward; registering fails while the gadget loads.
---@param gadget table
---@param messageType string
---@param onMessage fun(payload: string, playerID: integer)
---@param authToken string? A secret that senders add to the end of the type. It is never logged.
local function registerLuaMsg(handler, gadget, messageType, onMessage, authToken)
	local basename = gadget.ghInfo and gadget.ghInfo.basename or "?"
	Spring.Log("RecvLuaMsg", LOG.INFO, "<" .. basename .. "> Register " .. messageType)
	if not isSynced then
		Spring.Log("RecvLuaMsg", LOG.ERROR, "<" .. basename .. "> RecvLuaMsg runs only in synced code")
		return
	end
	if messageType == "" or string.find(messageType, SEPARATOR, 1, true) then
		Spring.Log("RecvLuaMsg", LOG.ERROR, "<" .. basename .. "> Invalid message type " .. messageType)
		return
	end
	if type(onMessage) ~= "function" then
		Spring.Log("RecvLuaMsg", LOG.ERROR, "<" .. basename .. "> Message type " .. messageType .. " has no callback")
		return
	end
	if not gadget.ghInfo then
		local message = "Register message type " .. messageType .. " in gadget:Initialize, not while the file loads"
		Spring.Log("RecvLuaMsg", LOG.ERROR, "<" .. basename .. "> " .. message)
		return
	end
	local typeWithToken = messageType .. (authToken or "")
	local receiver = luaMsgReceivers[typeWithToken]
	if receiver then
		local registeredBy = receiver.gadget.ghInfo.basename
		local message = "Message type " .. messageType .. " is already registered by " .. registeredBy
		Spring.Log("RecvLuaMsg", LOG.ERROR, "<" .. basename .. "> " .. message)
		return
	end

	luaMsgReceivers[typeWithToken] = { gadget = gadget, messageType = messageType, onMessage = onMessage }
	handler:UpdateCallIn("RecvLuaMsg")
end

---@param msg string
---@param playerID integer
---@return boolean received
local function dispatchLuaMsg(msg, playerID)
	local separator = string.find(msg, SEPARATOR, 1, true)
	local receiver = luaMsgReceivers[separator and string.sub(msg, 1, separator - 1) or msg]
	if not receiver then
		return false
	end
	receiver.onMessage(separator and string.sub(msg, separator + 1) or "", playerID)
	return true
end

--------------------------------------------------------------------------------
--  Install  -------------------------------------------------------------------

local function install(handler)
	handler.RegisterLuaMsg = registerLuaMsg
	handler.luaMsgReceivers = luaMsgReceivers

	-- Typed messages need RecvLuaMsg even when no gadget defines it.
	local holdsCallIn = handler.HoldsCallIn
	function handler:HoldsCallIn(listName)
		if listName == "RecvLuaMsgList" and next(luaMsgReceivers) ~= nil then
			return true
		end
		return holdsCallIn(self, listName)
	end

	local removeGadgetRaw = handler.RemoveGadgetRaw
	function handler:RemoveGadgetRaw(gadget)
		removeLuaMsgReceivers(gadget)
		removeGadgetRaw(self, gadget)
	end
end

---Registration and dispatch of Lua rules messages by type, for gadgets.lua.
---@class LuaMessagesAPI
local luaMessages = {
	install = install,
	dispatch = dispatchLuaMsg,
}

return luaMessages

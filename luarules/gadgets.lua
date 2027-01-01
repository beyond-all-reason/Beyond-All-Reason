--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  file:    gadgets.lua
--  brief:   the gadget manager, a call-in router
--  author:  Dave Rodgers
--
--  Copyright (C) 2007.
--  Licensed under the terms of the GNU GPL, v2 or later.
--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  TODO:  - get rid of the ':'/self referencing, it's a waste of cycles
--         - (De)RegisterCOBCallback(data) + callin?
--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local VFSMODE = VFS.ZIP_ONLY -- FIXME: ZIP_FIRST ?
if Spring.IsDevLuaEnabled() then
	VFSMODE = VFS.RAW_FIRST
end

VFS.Include("init.lua", nil, VFSMODE)

local SAFEWRAP = 0
-- 0: disabled
-- 1: enabled, but can be overridden by gadget.GetInfo().unsafe
-- 2: always enabled

local HANDLER_DIR = "LuaGadgets/"
local HANDLER_BASE_NAME = Script.GetName():gsub("US$", "") -- "LuaRules" or "LuaGaia" (unused)
local IS_LUARULES = HANDLER_BASE_NAME == "LuaRules"
local GADGETS_DIR = HANDLER_BASE_NAME .. "/Gadgets/"
local SCRIPT_DIR = Script.GetName() .. "/"
local LOG_SECTION = "" -- FIXME: "LuaRules" section is not registered anywhere

VFS.Include(HANDLER_DIR .. "setupdefs.lua", nil, VFSMODE)
VFS.Include(SCRIPT_DIR .. "system.lua", nil, VFSMODE)
VFS.Include(HANDLER_DIR .. "callins.lua", nil, VFSMODE)
VFS.Include(SCRIPT_DIR .. "utilities.lua", nil, VFSMODE)

local actionHandler = VFS.Include(HANDLER_DIR .. "actions.lua", nil, VFSMODE)

local tracyZoneBeginN = tracy.ZoneBeginN -- set by system.lua
local tracyZoneEnd = tracy.ZoneEnd

local CHAT_ACTION_PREFIX = "gui_chat:chataction:"
local CHAT_ACTION_REQUEST = "gui_chat:requestChatActions"
local CHAT_ACTION_SNAPSHOT = "snapshot"
local CHAT_ACTION_INITIAL_SNAPSHOT_UPDATES = 5

local chatActionRegistry = {
	synced = {},
	unsynced = {},
}
local chatActionBroadcastsEnabled = false
local chatActionInitialSnapshotUpdates = 0

local BroadcastChatActionUpdate

local function GetChatActionSource()
	return (SendToUnsynced ~= nil) and "synced" or "unsynced"
end

local function RegisterChatAction(source, cmd)
	local sourceRegistry = chatActionRegistry[source]
	if not sourceRegistry then
		return
	end
	sourceRegistry[cmd] = true
	if chatActionBroadcastsEnabled then
		BroadcastChatActionUpdate(source, "add", cmd)
	end
end

local function UnregisterChatAction(source, cmd)
	local sourceRegistry = chatActionRegistry[source]
	if not sourceRegistry then
		return
	end
	if sourceRegistry[cmd] then
		sourceRegistry[cmd] = nil
		if chatActionBroadcastsEnabled then
			BroadcastChatActionUpdate(source, "remove", cmd)
		end
	end
end

local rawAddChatAction = actionHandler.AddChatAction
local rawRemoveChatAction = actionHandler.RemoveChatAction

actionHandler.AddChatAction = function(widget, cmd, func, help)
	local textSuccess = rawAddChatAction(widget, cmd, func, help)
	if textSuccess then
		RegisterChatAction(GetChatActionSource(), cmd)
	end
	return textSuccess
end

actionHandler.RemoveChatAction = function(widget, cmd)
	local textSuccess = rawRemoveChatAction(widget, cmd)
	if textSuccess then
		UnregisterChatAction(GetChatActionSource(), cmd)
	end
	return textSuccess
end

local function SendChatActionMessage(msg)
	if Spring.SendLuaUIMsg then
		Spring.SendLuaUIMsg(msg)
	elseif SendToUnsynced then
		SendToUnsynced(msg)
	end
end

BroadcastChatActionUpdate = function(source, mode, cmd)
	SendChatActionMessage(CHAT_ACTION_PREFIX .. source .. ":" .. mode .. ":" .. cmd)
end

local function EncodeChatActionSnapshot(actionMap)
	local payload = {}
	for cmd in pairs(actionMap or {}) do
		if type(cmd) == "string" and cmd ~= "" then
			payload[#payload + 1] = tostring(#cmd)
			payload[#payload + 1] = ":"
			payload[#payload + 1] = cmd
		end
	end
	return table.concat(payload)
end

local function ApplyChatActionSnapshot(source, payload)
	local sourceRegistry = chatActionRegistry[source]
	if not sourceRegistry then
		return
	end
	for cmd in pairs(sourceRegistry) do
		sourceRegistry[cmd] = nil
	end
	local pos = 1
	local payloadLen = #payload
	while pos <= payloadLen do
		local sepStart, sepEnd = string.find(payload, ":", pos, true)
		if not sepStart then
			return
		end
		local cmdLen = tonumber(string.sub(payload, pos, sepStart - 1))
		if not cmdLen or cmdLen < 0 then
			return
		end
		local cmdStart = sepEnd + 1
		local cmdEnd = cmdStart + cmdLen - 1
		if cmdEnd > payloadLen then
			return
		end
		sourceRegistry[string.sub(payload, cmdStart, cmdEnd)] = true
		pos = cmdEnd + 1
	end
end

local function ApplyChatActionMessage(msg)
	local source, mode, cmd = string.sub(msg, #CHAT_ACTION_PREFIX + 1):match("^([^:]+):([^:]+):?(.*)$")
	local sourceRegistry = source and chatActionRegistry[source]
	if not sourceRegistry or not mode then
		return
	end
	if mode == CHAT_ACTION_SNAPSHOT then
		ApplyChatActionSnapshot(source, cmd or "")
	elseif mode == "clear" then
		for action in pairs(sourceRegistry) do
			sourceRegistry[action] = nil
		end
	elseif mode == "add" and cmd ~= "" then
		sourceRegistry[cmd] = true
	elseif mode == "remove" and cmd ~= "" then
		sourceRegistry[cmd] = nil
	end
end

local function BroadcastChatActionSnapshot(source, actionMap)
	chatActionBroadcastsEnabled = true
	local payload = EncodeChatActionSnapshot(actionMap or chatActionRegistry[source])
	SendChatActionMessage(CHAT_ACTION_PREFIX .. source .. ":" .. CHAT_ACTION_SNAPSHOT .. ":" .. payload)
end

-- Utility call
local isSyncedCode = (SendToUnsynced ~= nil)
local function IsSyncedCode()
	return isSyncedCode
end

local isHeadless = (Platform and Platform.isHeadless) or false

if IsSyncedCode() then
	-- (Dev Mode Toggle's switch, devModeToggle, outlasts a LuaRules reload)
	local devModeEnabled = Spring.GetGameRulesParam("devModeToggle")
		or string.find(string.upper(Game.gameVersion), "$VERSION", 1, true)
	Spring.SetGameRulesParam("isDevMode", devModeEnabled)

	-- (LuaUI reads it after a reload, when resigned players have left their teams)
	if not Spring.GetGameRulesParam("startPlayerCount") then
		Spring.SetGameRulesParam("startPlayerCount", BAR.Utilities.GetPlayerCount())
	end
end

--------------------------------------------------------------------------------

--function pgl()
--	-- (print gadget list)  FIXME: move this into a gadget
--	for k, v in ipairs(gadgetHandler.gadgets) do
--		Spring.Log(LOG_SECTION, LOG.ERROR,
--			string.format("%3i  %3i  %s", k, v.ghInfo.layer, v.ghInfo.name)
--		)
--	end
--end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  the gadgetHandler object
--

gadgetHandler = {

	gadgets = {},

	orderList = {},

	knownGadgets = {},
	knownCount = 0,
	knownChanged = true,

	GG = {}, -- shared table for gadgets

	globals = {}, -- global vars/funcs

	CMDIDs = {},

	xViewSize = 1,
	yViewSize = 1,
	xViewSizeOld = 1,
	yViewSizeOld = 1,

	actionHandler = actionHandler,
	mouseOwner = nil,
}

-- these call-ins are set to 'nil' if not used
-- they are setup in UpdateCallIns()
local callInLists = {
	"Shutdown",

	"GamePreload",
	"GameStart",
	"GameOver",
	"GameID",
	"TeamDied",
	"TeamChanged",

	"PlayerAdded",
	"PlayerChanged",
	"PlayerRemoved",

	"GameFrame",
	"GameFramePost",
	"GamePaused",
	"GameProgress",

	"ViewResize", -- FIXME ?

	"TextCommand",
	"GotChatMsg",
	"RecvLuaMsg",

	-- Unit CallIns
	"UnitCreated",
	"UnitFinished",
	"UnitReverseBuilt",
	"UnitFromFactory",
	"UnitDestroyed",
	"RenderUnitDestroyed",
	"UnitExperience",
	"UnitIdle",
	"UnitCmdDone",
	"UnitPreDamaged",
	"UnitDamaged",
	"UnitStunned",
	"UnitTaken",
	"UnitGiven",
	"UnitEnteredRadar",
	"UnitEnteredLos",
	"UnitLeftRadar",
	"UnitLeftLos",
	"UnitSeismicPing",
	"UnitLoaded",
	"UnitUnloaded",
	"UnitCloaked",
	"UnitDecloaked",

	-- optional
	-- "UnitUnitCollision",
	-- "UnitFeatureCollision",
	-- "UnitMoveFailed",
	"StockpileChanged",

	"ActiveCommandChanged",
	"CameraRotationChanged",
	"CameraPositionChanged",
	"CommandNotify",

	-- Feature CallIns
	"FeatureCreated",
	"FeatureDestroyed",
	"FeatureDamaged",
	"FeaturePreDamaged",

	-- Projectile CallIns
	"ProjectileCreated",
	"ProjectileDestroyed",

	-- Shield CallIns
	"ShieldPreDamaged",

	-- Misc Synced CallIns
	"Explosion",

	-- LUS callins
	"ScriptFireWeapon",
	"ScriptEndBurst",

	-- LuaRules CallIns (note: the *PreDamaged calls belong here too)
	"CommandFallback",
	"AllowCommand",
	"AllowStartPosition",
	"AllowUnitCreation",
	"AllowUnitTransfer",
	"AllowUnitBuildStep",
	"AllowUnitCaptureStep",
	"AllowUnitTransport",
	"AllowUnitTransportLoad",
	"AllowUnitTransportUnload",
	"AllowUnitCloak",
	"AllowUnitDecloak",
	"AllowUnitTargetRange",
	"AllowFeatureBuildStep",
	"AllowFeatureCreation",
	"AllowResourceLevel",
	"AllowResourceTransfer",
	"ResourceExcess",
	"AllowDirectUnitControl",
	"AllowBuilderHoldFire",
	"MoveCtrlNotify",
	"TerraformComplete",
	"AllowWeaponTargetCheck",
	"AllowWeaponTarget",
	"AllowWeaponInterceptTarget",

	-- unsynced
	"DrawProjectile",
	"RecvSkirmishAIMessage",

	"SunChanged",

	-- COB CallIn  (FIXME?)
	"CobCallback",

	-- Unsynced CallIns
	"Update",
	"DefaultCommand",
	"DrawGenesis",
	"DrawWorld",
	"DrawWorldPreUnit",
	"DrawWorldShadow",
	"DrawWorldReflection",
	"DrawWorldRefraction",
	"DrawScreenEffects",
	"DrawScreenPost",
	"DrawScreen",
	"DrawInMiniMap",
	"DrawOpaqueUnitsLua",
	"DrawOpaqueFeaturesLua",
	"DrawAlphaUnitsLua",
	"DrawAlphaFeaturesLua",
	"DrawShadowUnitsLua",
	"DrawShadowFeaturesLua",

	"FontsChanged",

	"RecvFromSynced",

	-- moved from LuaUI
	"KeyPress",
	"KeyRelease",
	"MousePress",
	"MouseRelease",
	"MouseMove",
	"MouseWheel",
	"IsAbove",
	"GetTooltip",

	-- FIXME -- not implemented  (more of these?)
	"WorldTooltip",
	"MapDrawCmd",
	"GameSetup",
	"DefaultCommand",

	-- Save/Load
	"Save",
	"Load",

	-- FIXME: NOT IN BASE
	"UnitCommand",
	"UnitEnteredWater",
	"UnitEnteredAir",
	"UnitLeftWater",
	"UnitLeftAir",

	"UnsyncedHeightMapUpdate",
}

local headlessDisabledCallIns = {
	DrawProjectile = true,
	ViewResize = true,
	DrawGenesis = true,
	DrawWorld = true,
	DrawWorldPreUnit = true,
	DrawWorldShadow = true,
	DrawWorldReflection = true,
	DrawWorldRefraction = true,
	DrawScreenEffects = true,
	DrawScreenPost = true,
	DrawScreen = true,
	DrawInMiniMap = true,
	DrawOpaqueUnitsLua = true,
	DrawOpaqueFeaturesLua = true,
	DrawAlphaUnitsLua = true,
	DrawAlphaFeaturesLua = true,
	DrawShadowUnitsLua = true,
	DrawShadowFeaturesLua = true,
	FontsChanged = true,
}

local headlessDisabledGadgetPrefixes = {
	"gfx_",
	"gui_",
	"snd_",
}

local function ShouldSkipHeadlessUnsyncedGadget(gadget, basename)
	if not isHeadless or IsSyncedCode() then
		return false
	end

	for i = 1, #headlessDisabledGadgetPrefixes do
		local prefix = headlessDisabledGadgetPrefixes[i]
		if string.sub(basename, 1, #prefix) == prefix then
			return true
		end
	end

	for _, ciName in ipairs(callInLists) do
		if type(gadget[ciName]) == "function" and not headlessDisabledCallIns[ciName] then
			return false
		end
	end

	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Synthetic callins
--
--  The game injects some of its own callins into the engine-driven event system:
local synthetic = VFS.Include(SCRIPT_DIR .. "callins/synthetic_callins.lua", nil, VFSMODE) ---@type SyntheticCallinsAPI

-- stylua: ignore start
local unitStepMarked,    unitStepList,    unitStepCount,    unitStepTotals,    unitStepActive    = synthetic.getMarks("UnitBuildStep")
local featureStepMarked, featureStepList, featureStepCount, featureStepTotals, featureStepActive = synthetic.getMarks("FeatureBuildStep")
local unitIdleMarked,    unitIdleList,    unitIdleCount                                          = synthetic.getMarks("UnitIdle")
-- stylua: ignore end

local function markIdle(unitID)
	local idleCount = unitIdleCount[1]
	if idleCount and not unitIdleMarked[unitID] then
		unitIdleMarked[unitID] = true
		idleCount = idleCount + 1
		unitIdleCount[1] = idleCount
		unitIdleList[idleCount] = unitID
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Registered callins
--
--  Gadgets register the IDs that they want from some of the busiest callins:
local registered = VFS.Include(SCRIPT_DIR .. "callins/registered_callins.lua", nil, VFSMODE) ---@type RegisteredCallinsAPI

local allowCommandLists = registered.getLists("AllowCommand")
local unitCommandLists = registered.getLists("UnitCommand")
local projectileCreatedLists = registered.getLists("ProjectileCreated")
local projectileDestroyedLists = registered.getLists("ProjectileDestroyed")
local explosionLists = registered.getLists("Explosion")
local weaponTargetCheckLists = registered.getLists("AllowWeaponTargetCheck")
local weaponTargetLists = registered.getLists("AllowWeaponTarget")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Lua messages
--
--  Gadgets register the types of the Lua rules messages that they receive:
local luaMessages = VFS.Include(SCRIPT_DIR .. "callins/lua_messages.lua", nil, VFSMODE) ---@type LuaMessagesAPI

local dispatchLuaMsg = luaMessages.dispatch

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Initialize the call-in lists.
--

for _, name in ipairs(synthetic.callinNames) do
	callInLists[#callInLists + 1] = name
end

do
	for _, listname in ipairs(callInLists) do
		gadgetHandler[listname .. "List"] = {}
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  returns:  basename, dirname
--

local function Basename(fullpath)
	local _, _, base = string.find(fullpath, "([^\\/:]*)$")
	local _, _, path = string.find(fullpath, "(.*[\\/:])[^\\/:]*$")
	if path == nil then
		path = ""
	end
	return base, path
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- This table stores gadget paths that we want to override game side.
-- Please indicate why you are adding each file in a comment
local VFSMODE_OVERRIDE = {
	["luagaia/gadgets/fp_featureplacer.lua"] = VFS.GAME,
}

-- Nothing runs between two startup inserts, so the next insert only has to update its own callins.
local startupInsertUpdatesOwnCallIns = false

function gadgetHandler:Initialize()
	gadgetHandler:CreateQueuedReorderFuncs()
	local syncedHandler = Script.GetSynced()

	local unsortedGadgets = {}
	-- get the gadget names
	local gadgetFiles = VFS.DirList(GADGETS_DIR, "*.lua", VFSMODE)
	--  table.sort(gadgetFiles)

	if IS_LUARULES then
		local ModuleHandler = require("modules/module_handler", nil, VFSMODE) ---@type ModuleHandler
		ModuleHandler.Register(VFSMODE)
		for _, moduleGadgetDir in ipairs(ModuleHandler.GadgetDirs(VFSMODE)) do
			for _, gf in ipairs(VFS.DirList(moduleGadgetDir, "*.lua", VFSMODE)) do
				gadgetFiles[#gadgetFiles + 1] = gf
			end
		end
	end

	--  for k,gf in ipairs(gadgetFiles) do
	--    Spring.Echo('gf1 = ' .. gf) -- FIXME
	--  end
	local doMoreYield = (Spring.Yield ~= nil)
	-- stuff the gadgets into unsortedGadgets
	for k, gf in ipairs(gadgetFiles) do
		--    Spring.Echo('gf2 = ' .. gf) -- FIXME
		local gadget = self:LoadGadget(gf, VFSMODE_OVERRIDE[string.lower(gf)])
		if gadget then
			table.insert(unsortedGadgets, gadget)
			if not IsSyncedCode() and doMoreYield then
				doMoreYield = Spring.Yield()
				if doMoreYield == false then --GetThreadSafety == false
					--Spring.Echo("GadgetHandler Yield: entering critical section")
				end
			end
		end
	end

	-- sort the gadgets
	table.sort(unsortedGadgets, function(g1, g2)
		local l1 = g1.ghInfo.layer
		local l2 = g2.ghInfo.layer
		if l1 ~= l2 then
			return (l1 < l2)
		end
		local n1 = g1.ghInfo.name
		local n2 = g2.ghInfo.name
		local o1 = self.orderList[n1]
		local o2 = self.orderList[n2]
		if o1 ~= o2 then
			return (o1 < o2)
		else
			return (n1 < n2)
		end
	end)

	-- add the gadgets
	for i, g in ipairs(unsortedGadgets) do
		startupInsertUpdatesOwnCallIns = i > 1
		gadgetHandler:InsertGadgetRaw(g)

		local gtype = ((syncedHandler and "synced") or "unsynced")
		local gname = g.ghInfo.name
		local gbasename = g.ghInfo.basename

		Spring.Log(LOG_SECTION, LOG.INFO, string.format("Loaded %s gadget:  %-18s  <%s>", gtype, gname, gbasename))
	end
	-- Since Initialize is run out of the normal callin wrapper, we
	-- need to reorder explicitly here.
	gadgetHandler:PerformReorders()
	BroadcastChatActionSnapshot(GetChatActionSource(), self.actionHandler.textActions)
	chatActionInitialSnapshotUpdates = CHAT_ACTION_INITIAL_SNAPSHOT_UPDATES
end

function gadgetHandler:LoadGadget(filename, overridevfsmode)
	local kbytes = false -- set to number to enable
	if kbytes and collectgarbage then -- only present in special debug builds, otherwise collectgarbage is not preset in synced context!
		collectgarbage("collect") -- call it twice, mark
		collectgarbage("collect") -- sweep
		kbytes = collectgarbage("count")
	end

	local basename = Basename(filename)
	local text = VFS.LoadFile(filename, overridevfsmode or VFSMODE)
	if text == nil then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to load: " .. filename)
		return nil
	end
	local chunk, err = loadstring(text, filename)
	if chunk == nil then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to load: " .. basename .. "  (" .. err .. ")")
		return nil
	end

	local gadget = gadgetHandler:NewGadget()

	setfenv(chunk, gadget)
	local success, err = pcall(chunk)
	if not success then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to load: " .. basename .. "  (" .. err .. ")")
		return nil
	end
	if err == false then -- note that all "normal" gadgets return `nil` implicitly at EOF, so don't do "if not err"
		return nil -- gadget asked for a quiet death
	end

	if gadget.GetInfo and (Platform and not Platform.check(gadget.GetInfo().depends)) then
		Spring.Echo("Missing capabilities:  " .. gadget:GetInfo().name .. ". Disabling.")
		return nil
	end

	-- raw access to gadgetHandler
	if gadget.GetInfo and gadget:GetInfo().handler then
		gadget.gadgetHandler = self
	end

	self:FinalizeGadget(gadget, filename, basename)
	local name = gadget.ghInfo.name

	err = self:ValidateGadget(gadget)
	if err then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to load: " .. basename .. "  (" .. err .. ")")
		return nil
	end

	if ShouldSkipHeadlessUnsyncedGadget(gadget, basename) then
		Spring.Log(LOG_SECTION, LOG.INFO, "Headless: skipped unsynced gadget: " .. basename)
		return nil
	end

	local knownInfo = self.knownGadgets[name]
	if knownInfo then
		if knownInfo.active then
			Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to load: " .. basename .. "  (duplicate name)")
			return nil
		end
	else
		-- create a knownInfo table
		knownInfo = {}
		knownInfo.desc = gadget.ghInfo.desc
		knownInfo.author = gadget.ghInfo.author
		knownInfo.basename = gadget.ghInfo.basename
		knownInfo.filename = gadget.ghInfo.filename
		self.knownGadgets[name] = knownInfo
		self.knownCount = self.knownCount + 1
		self.knownChanged = true
	end
	knownInfo.active = true

	local info = gadget.GetInfo and gadget:GetInfo()
	local order = self.orderList[name]
	if (order ~= nil and order > 0) or (order == nil and (info == nil or info.enabled)) then
		-- this will be an active gadget
		if order == nil then
			self.orderList[name] = 12345 -- back of the pack
		else
			self.orderList[name] = order
		end
	else
		self.orderList[name] = 0
		self.knownGadgets[name].active = false
		return nil
	end

	if kbytes then
		collectgarbage("collect") -- mark
		collectgarbage("collect") -- sweep
		Spring.Echo(
			"LoadGadget",
			filename,
			"delta=",
			collectgarbage("count") - kbytes,
			"total=",
			collectgarbage("count"),
			"KB, synced =",
			IsSyncedCode()
		)
	end
	return gadget
end

-- Spring calls UnitCreated inside CreateUnit. Mark the matching builder there,
-- before any gameplay gadget can see it. Synced LuaRules runs before unsynced.
local creating ---@type {def: UnitDefID, team: TeamID, id: UnitID?}?
local pregameUnits = {}
local function createPregameUnit(_, def, team, id)
	assert(Spring.GetGameFrame() <= 0 and not creating)
	creating = { def = def, team = team, id = id }
	local ok, result = pcall(Spring.CreateUnit, def, 0, 0, 0, 0, team, false, false, id)
	creating = nil
	if not ok then
		error(result, 0)
	end
	return result
end

function gadgetHandler:NewGadget()
	local gadget = {}
	-- load the system calls into the gadget table
	for k, v in pairs(System) do
		gadget[k] = v
	end
	gadget._G = _G -- the global table
	gadget.GG = self.GG -- the shared table
	gadget.gadget = gadget -- easy self referencing

	-- wrapped calls (closures)
	gadget.gadgetHandler = {}
	local gh = gadget.gadgetHandler
	local self = self

	gadget.include = function(f)
		return VFS.Include(f, gadget, VFSMODE)
	end

	gh.RaiseGadget = function(_)
		self:RaiseGadget(gadget)
	end
	gh.LowerGadget = function(_)
		self:LowerGadget(gadget)
	end
	gh.RemoveGadget = function(_)
		self:RemoveGadget(gadget)
	end
	gh.CreatePregameUnit = createPregameUnit
	gh.GetViewSizes = function(_)
		return self:GetViewSizes()
	end
	gh.GetHourTimer = function(_)
		return self:GetHourTimer()
	end
	gh.IsSyncedCode = function(_)
		return IsSyncedCode()
	end

	gh.UpdateCallIn = function(_, name)
		self:UpdateGadgetCallIn(name, gadget)
	end
	gh.RemoveCallIn = function(_, name)
		self:RemoveGadgetCallIn(name, gadget)
	end

	gh.RegisterCMDID = function(_, id)
		self:RegisterCMDID(gadget, id)
	end

	gh.RegisterGlobal = function(_, name, value)
		return self:RegisterGlobal(gadget, name, value)
	end
	gh.DeregisterGlobal = function(_, name)
		return self:DeregisterGlobal(gadget, name)
	end
	gh.SetGlobal = function(_, name, value)
		return self:SetGlobal(gadget, name, value)
	end

	gh.AddChatAction = function(_, cmd, func, help)
		return actionHandler.AddChatAction(gadget, cmd, func, help)
	end
	gh.RemoveChatAction = function(_, cmd)
		return actionHandler.RemoveChatAction(gadget, cmd)
	end
	gh.RegisterAllowCommand = function(_, cmdID)
		return self:RegisterAllowCommand(gadget, cmdID)
	end
	gh.DeregisterAllowCommand = function(_, cmdID)
		return self:DeregisterAllowCommand(gadget, cmdID)
	end
	gh.RegisterUnitCommand = function(_, cmdID)
		return self:RegisterUnitCommand(gadget, cmdID)
	end
	gh.DeregisterUnitCommand = function(_, cmdID)
		return self:DeregisterUnitCommand(gadget, cmdID)
	end
	gh.RegisterProjectile = function(_, weaponDefID)
		return self:RegisterProjectile(gadget, weaponDefID)
	end
	gh.DeregisterProjectile = function(_, weaponDefID)
		return self:DeregisterProjectile(gadget, weaponDefID)
	end
	gh.RegisterExplosion = function(_, weaponDefID)
		return self:RegisterExplosion(gadget, weaponDefID)
	end
	gh.DeregisterExplosion = function(_, weaponDefID)
		return self:DeregisterExplosion(gadget, weaponDefID)
	end
	gh.RegisterWeaponTarget = function(_, weaponDefID)
		return self:RegisterWeaponTarget(gadget, weaponDefID)
	end
	gh.DeregisterWeaponTarget = function(_, weaponDefID)
		return self:DeregisterWeaponTarget(gadget, weaponDefID)
	end
	gh.RegisterLuaMsg = function(_, messageType, onMessage, authToken)
		return self:RegisterLuaMsg(gadget, messageType, onMessage, authToken)
	end
	gh.RegisterUnitPreDamagedWeapon = function(_, weaponDefID)
		return self:RegisterUnitPreDamagedWeapon(gadget, weaponDefID)
	end

	if not IsSyncedCode() then
		gh.AddSyncAction = function(_, cmd, func, help)
			return actionHandler.AddSyncAction(gadget, cmd, func, help)
		end
		gh.RemoveSyncAction = function(_, cmd)
			return actionHandler.RemoveSyncAction(gadget, cmd)
		end
	end

	-- for proxied call-ins
	gh.IsMouseOwner = function(_)
		return (self.mouseOwner == gadget)
	end
	gh.DisownMouse = function(_)
		if self.mouseOwner == gadget then
			self.mouseOwner = nil
		end
	end

	return gadget
end

function gadgetHandler:FinalizeGadget(gadget, filename, basename)
	local gi = {}

	gi.filename = filename
	gi.basename = basename
	if gadget.GetInfo == nil then
		gi.name = basename
		gi.layer = 0
	else
		local info = gadget:GetInfo()
		gi.name = info.name or basename
		gi.layer = info.layer or 0
		gi.desc = info.desc or ""
		gi.author = info.author or ""
		gi.license = info.license or ""
		gi.enabled = info.enabled or false
	end

	gadget.ghInfo = {} --  a proxy table
	local mt = {
		__index = gi,
		__newindex = function()
			error("ghInfo tables are read-only")
		end,
		__metatable = "protected",
	}
	setmetatable(gadget.ghInfo, mt)
	-- cache tracy zone name strings to avoid per-frame string allocation
	if tracy then
		gadget._tracyGameFrameName = "G:GameFrame:" .. gi.name
		gadget._tracyGameFramePostName = "G:GameFramePost:" .. gi.name
		gadget._tracyViewResizeName = "G:ViewResize:" .. gi.name
		gadget._tracyPlayerChangedName = "G:PlayerChanged:" .. gi.name
		gadget._tracyUpdateName = "G:Update:" .. gi.name
		gadget._tracyDrawWorldName = "G:DrawWorld:" .. gi.name
		gadget._tracyDrawWorldPreUnitName = "G:DrawWorldPreUnit:" .. gi.name
		gadget._tracyUnitFinishedName = "G:UnitFinished:" .. gi.name
	end
end

function gadgetHandler:ValidateGadget(gadget)
	if gadget.GetTooltip and not gadget.IsAbove then
		return "Gadget has GetTooltip() but not IsAbove()"
	end
	return nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function SafeWrap(func, funcName)
	local gh = gadgetHandler
	return function(g, ...)
		local ok, r1, r2, r3 = pcall(func, g, ...)
		if ok then
			return r1, r2, r3
		else
			if funcName ~= "Shutdown" then
				gadgetHandler:RemoveGadget(g)
			else
				Spring.Log(LOG_SECTION, LOG.ERROR, "Error in Shutdown")
			end
			local name = g.ghInfo.name
			Spring.Log(LOG_SECTION, LOG.INFO, r1)
			Spring.Log(LOG_SECTION, LOG.INFO, "Removed gadget: " .. name)
			return nil
		end
	end
end

local function SafeWrapGadget(gadget)
	if SAFEWRAP <= 0 then
		return
	elseif SAFEWRAP == 1 then
		if gadget.GetInfo and gadget.GetInfo().unsafe then
			Spring.Log(LOG_SECTION, LOG.ERROR, "LuaUI: loaded unsafe gadget: " .. gadget.ghInfo.name)
			return
		end
	end

	for _, ciName in ipairs(callInLists) do
		if gadget[ciName] then
			gadget[ciName] = SafeWrap(gadget[ciName], ciName)
		end
		if gadget.Initialize then
			gadget.Initialize = SafeWrap(gadget.Initialize, "Initialize")
		end
	end
end

--------------------------------------------------------------------------------

local function ArrayInsert(t, f, g)
	if f then
		local layer = g.ghInfo.layer
		local index = 1
		for i, v in ipairs(t) do
			if v == g then
				return -- already in the table
			end
			if layer >= v.ghInfo.layer then
				index = i + 1
			end
		end
		table.insert(t, index, g)
	end
end

--------------------------------------------------------------------------------
--- Safe reordering

-- Since we are traversing lists, some of the gadgetHandler api would be dangerous to use.
--
-- We will queue all the dangerous methods to process after callin loop finishes iterating.
-- The 'real' methods have 'Raw' appended to them, and are unsafe to use unless you know what
-- you are doing.

local reorderQueue = {}
local reorderNeeded = false
local reorderFuncs = {}
local callinDepth = 0

function gadgetHandler:CreateQueuedReorderFuncs()
	-- This will create an array with linked Raw methods so we can find them by index.
	-- It will also create the gadgetHandler usual api queueing the calls.
	local reorderFuncNames = {
		"InsertGadget",
		"RemoveGadget",
		"EnableGadget",
		"DisableGadget",
		"LowerGadget",
		"RaiseGadget",
		"UpdateGadgetCallIn",
		"RemoveGadgetCallIn",
	}
	local queueReorder = gadgetHandler.QueueReorder

	for idx, name in ipairs(reorderFuncNames) do
		-- linked method index
		reorderFuncs[#reorderFuncs + 1] = gadgetHandler[name .. "Raw"]

		-- gadgetHandler api
		gadgetHandler[name] = function(s, ...)
			queueReorder(s, idx, ...)
		end
	end
end

function gadgetHandler:QueueReorder(methodIndex, ...)
	reorderQueue[#reorderQueue + 1] = { methodIndex, ... }
	reorderNeeded = true
end

function gadgetHandler:PerformReorder(methodIndex, ...)
	reorderFuncs[methodIndex](self, ...)
end

function gadgetHandler:PerformReorders()
	-- Reset and store the list so we can support nested reorderings
	reorderNeeded = false
	local nextReorder = reorderQueue
	reorderQueue = {}
	-- Process the reorder queue
	for _, elmts in ipairs(nextReorder) do
		self:PerformReorder(unpack(elmts))
	end
	-- Check for further reordering
	if reorderNeeded then
		self:PerformReorders()
	end
end

--------------------------------------------------------------------------------
--- Unsafe insert/remove

function gadgetHandler:InsertGadgetRaw(gadget)
	local ownCallInsOnly = startupInsertUpdatesOwnCallIns
	startupInsertUpdatesOwnCallIns = false
	if gadget == nil then
		return
	end
	ArrayInsert(self.gadgets, true, gadget)
	for _, listname in ipairs(callInLists) do
		local func = gadget[listname]
		if type(func) == "function" then
			ArrayInsert(self[listname .. "List"], func, gadget)
		end
	end

	local kbytes = nil -- set to number to enable
	if kbytes and collectgarbage then
		collectgarbage("collect")
		collectgarbage("collect")
		kbytes = collectgarbage("count")
	end

	if ownCallInsOnly then
		for _, listname in ipairs(callInLists) do
			if type(gadget[listname]) == "function" then
				self:UpdateCallIn(listname)
			end
		end
	else
		self:UpdateCallIns()
	end
	if gadget.Initialize then
		gadget:Initialize()
	end
	self:UpdateCallIns()

	if kbytes then
		collectgarbage("collect")
		collectgarbage("collect")
		Spring.Echo(
			"Initialize",
			gadget.ghInfo.name,
			"delta=",
			collectgarbage("count") - kbytes,
			"total=",
			collectgarbage("count"),
			"KB, synced =",
			IsSyncedCode()
		)
	end
end

function gadgetHandler:RemoveGadgetRaw(gadget)
	if gadget == nil then
		return
	end

	local name = gadget.ghInfo.name
	self.knownGadgets[name].active = false
	if gadget.Shutdown then
		gadget:Shutdown()
	end

	table.removeFirst(self.gadgets, gadget)
	self:RemoveGadgetGlobals(gadget)
	actionHandler.RemoveGadgetActions(gadget)
	for _, listname in ipairs(callInLists) do
		table.removeFirst(self[listname .. "List"], gadget)
	end

	for id, g in pairs(self.CMDIDs) do
		if g == gadget then
			self.CMDIDs[id] = nil
		end
	end

	self:UpdateCallIns()
end

--------------------------------------------------------------------------------

-- name -> { router, handler, installed global } of the last update. Every gadget insert updates all
-- callins twice, so most updates change nothing and are skipped.
local lastCallInUpdate = {} ---@type table<string, table>

function gadgetHandler:UpdateCallIn(name)
	local listName = name .. "List"
	local forceUpdate = (name == "GotChatMsg" or name == "RecvFromSynced") -- redundant?

	local selffunc
	if not (isHeadless and headlessDisabledCallIns[name]) then
		if forceUpdate or #self[listName] > 0 or self:HoldsCallIn(listName) then
			selffunc = self[name]
			if selffunc == nil then
				Spring.Log(LOG_SECTION, LOG.ERROR, "UpdateCallIn: " .. name .. " is not implemented")
			end
		end
	end

	local last = lastCallInUpdate[name]
	if last and last[1] == selffunc and last[2] == self and _G[name] == last[3] then
		return
	end

	_G[name] = nil
	local installed
	if selffunc ~= nil then
		-- max 2 return parameters for top level callins!
		installed = function(...)
			callinDepth = callinDepth + 1

			local res1, res2 = selffunc(self, ...)

			callinDepth = callinDepth - 1
			if reorderNeeded and callinDepth == 0 then
				self:PerformReorders()
			end

			return res1, res2
		end
		_G[name] = installed
	end

	Script.UpdateCallIn(name)
	lastCallInUpdate[name] = { selffunc, self, installed }
end

function gadgetHandler:UpdateGadgetCallInRaw(name, g)
	local listName = name .. "List"
	local ciList = self[listName]
	if ciList then
		local func = g[name]
		if type(func) == "function" then
			ArrayInsert(ciList, func, g)
		else
			table.removeFirst(ciList, g)
		end
		self:UpdateCallIn(name)
	else
		Spring.Log(LOG_SECTION, LOG.ERROR, "UpdateGadgetCallIn: bad name: " .. name)
	end
end

function gadgetHandler:RemoveGadgetCallInRaw(name, g)
	local listName = name .. "List"
	local ciList = self[listName]
	if ciList then
		table.removeFirst(ciList, g)
		self:UpdateCallIn(name)
	else
		Spring.Log(LOG_SECTION, LOG.ERROR, "RemoveGadgetCallIn: bad name: " .. name)
	end
end

function gadgetHandler:UpdateCallIns()
	for _, name in ipairs(callInLists) do
		self:UpdateCallIn(name)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadgetHandler:EnableGadgetRaw(name)
	local ki = self.knownGadgets[name]
	if not ki then
		Spring.Log(LOG_SECTION, LOG.ERROR, "EnableGadget(), could not find gadget: " .. tostring(name))
		return false
	end
	if not ki.active then
		Spring.Log(LOG_SECTION, LOG.INFO, "Loading:  " .. ki.filename)
		local order = gadgetHandler.orderList[name]
		if not order or order <= 0 then
			self.orderList[name] = 1
		end
		local w = self:LoadGadget(ki.filename)
		if not w then
			return false
		end
		self:InsertGadgetRaw(w)
	end
	return true
end

function gadgetHandler:DisableGadgetRaw(name)
	local ki = self.knownGadgets[name]
	if not ki then
		Spring.Log(LOG_SECTION, LOG.ERROR, "DisableGadget(), could not find gadget: " .. tostring(name))
		return false
	end
	if ki.active then
		local w = self:FindGadget(name)
		if not w then
			return false
		end
		Spring.Log(LOG_SECTION, LOG.INFO, "Removed:  " .. ki.filename)
		self:RemoveGadgetRaw(w) -- deactivate
		self.orderList[name] = 0 -- disable
	end
	return true
end

function gadgetHandler:ToggleGadget(name)
	local ki = self.knownGadgets[name]
	if not ki then
		Spring.Log(LOG_SECTION, LOG.ERROR, "ToggleGadget(), could not find gadget: " .. tostring(name))
		return
	end
	if ki.active then
		return self:DisableGadget(name)
	elseif self.orderList[name] <= 0 then
		return self:EnableGadget(name)
	else
		-- the gadget is not active, but enabled; disable it
		self.orderList[name] = 0
	end
	return true
end

--------------------------------------------------------------------------------

local function FindLowestIndex(t, i, layer)
	for x = (i - 1), 1, -1 do
		if t[x].ghInfo.layer < layer then
			return x + 1
		end
	end
	return 1
end

function gadgetHandler:RaiseGadgetRaw(gadget)
	if gadget == nil then
		return
	end
	local function Raise(t, f, w)
		if f == nil then
			return
		end
		local i = table.getKeyOf(t, w)
		if i == nil then
			return
		end
		local n = FindLowestIndex(t, i, w.ghInfo.layer)
		if n and n < i then
			table.remove(t, i)
			table.insert(t, n, w)
		end
	end
	Raise(self.gadgets, true, gadget)
	for _, listname in ipairs(callInLists) do
		Raise(self[listname .. "List"], gadget[listname], gadget)
	end
end

local function FindHighestIndex(t, i, layer)
	local ts = #t
	for x = (i + 1), ts do
		if t[x].ghInfo.layer > layer then
			return (x - 1)
		end
	end
	return ts
end

function gadgetHandler:LowerGadgetRaw(gadget)
	if gadget == nil then
		return
	end
	local function Lower(t, f, w)
		if f == nil then
			return
		end
		local i = table.getKeyOf(t, w)
		if i == nil then
			return
		end
		local n = FindHighestIndex(t, i, w.ghInfo.layer)
		if n and n > i then
			table.insert(t, n + 1, w)
			table.remove(t, i)
		end
	end
	Lower(self.gadgets, true, gadget)
	for _, listname in ipairs(callInLists) do
		Lower(self[listname .. "List"], gadget[listname], gadget)
	end
end

function gadgetHandler:FindGadget(name)
	if type(name) ~= "string" then
		return nil
	end
	for k, v in ipairs(self.gadgets) do
		if name == v.ghInfo.name then
			return v, k
		end
	end
	return nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Global var/func management
--

function gadgetHandler:RegisterGlobal(owner, name, value)
	if name == nil then
		return false
	end
	if _G[name] ~= nil then
		return false
	end
	if self.globals[name] ~= nil then
		return false
	end
	if CALLIN_MAP[name] ~= nil then
		return false
	end

	_G[name] = value
	self.globals[name] = owner
	return true
end

function gadgetHandler:DeregisterGlobal(owner, name)
	if name == nil then
		return false
	end
	_G[name] = nil
	self.globals[name] = nil
	return true
end

function gadgetHandler:SetGlobal(owner, name, value)
	if name == nil or self.globals[name] ~= owner then
		return false
	end
	_G[name] = value
	return true
end

function gadgetHandler:RemoveGadgetGlobals(owner)
	local count = 0
	for name, o in pairs(self.globals) do
		if o == owner then
			_G[name] = nil
			self.globals[name] = nil
			count = count + 1
		end
	end
	return count
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  Helper facilities
--

local hourTimer = 0

function gadgetHandler:GetHourTimer()
	return hourTimer
end

function gadgetHandler:GetViewSizes()
	return self.xViewSize, self.yViewSize
end

function gadgetHandler:RegisterCMDID(gadget, id)
	if id <= 1000 then
		Spring.Log(
			LOG_SECTION,
			LOG.ERROR,
			"Gadget (" .. gadget.ghInfo.name .. ") " .. "tried to register a reserved CMD_ID"
		)
		Script.Kill("Reserved CMD_ID code: " .. id)
	end

	if self.CMDIDs[id] ~= nil then
		Spring.Log(
			LOG_SECTION,
			LOG.ERROR,
			"Gadget (" .. gadget.ghInfo.name .. ") " .. "tried to register a duplicated CMD_ID"
		)
		Script.Kill("Duplicate CMD_ID code: " .. id)
	end

	self.CMDIDs[id] = gadget
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
--  The call-in distribution routines
--
function gadgetHandler:GameSetup(state, ready, playerStates)
	local success, newReady = false, ready
	for _, g in ipairs(self.GameSetupList) do
		success, newReady = g:GameSetup(state, newReady, playerStates)
	end
	return success, newReady
end

function gadgetHandler:GamePreload()
	for _, g in ipairs(self.GamePreloadList) do
		g:GamePreload()
	end
	return
end

function gadgetHandler:GameStart()
	for _, g in ipairs(self.GameStartList) do
		g:GameStart()
	end
	return
end

function gadgetHandler:Shutdown()
	for _, g in ipairs(self.ShutdownList) do
		g:Shutdown()
	end
	return
end

local gameFrameList = {} ---@type table[]
local gameFrameNum = 0
local gameFrameIndex = 0 -- next gadget to run; 0 once the list is done
local gameFrameGadget ---@type table

local function runGameFrames()
	local list, frameNum = gameFrameList, gameFrameNum
	-- while loops in the hot routers keep ipairs semantics without its per-gadget call
	local i = gameFrameIndex
	local g = list[i]
	while g do
		gameFrameIndex, gameFrameGadget = i, g
		tracyZoneBeginN(g._tracyGameFrameName)
		g:GameFrame(frameNum)
		tracyZoneEnd()
		i = i + 1
		g = list[i]
	end
	gameFrameIndex = 0
end

-- Runs at the throw. debug is off in synced code, but error() can still resolve stack levels.
local function describeGameFrameError(message)
	local sites = {}
	for level = 3, 10 do -- 1 is pcall, 2 is this function
		local _, site = pcall(error, "", level)
		---@cast site string
		if site:find("gadgets.lua:", 1, true) then
			break
		elseif site ~= "" then
			sites[#sites + 1] = site:sub(1, -3)
		end
	end
	local name = "[" .. gameFrameGadget.ghInfo.name .. "] " .. tostring(message)
	return sites[1] and (name .. " at " .. table.concat(sites, " < ")) or name
end

function gadgetHandler:GameFrame(frameNum)
	if IsSyncedCode() and chatActionInitialSnapshotUpdates > 0 then
		BroadcastChatActionSnapshot("synced", self.actionHandler.textActions)
		chatActionInitialSnapshotUpdates = chatActionInitialSnapshotUpdates - 1
	end
	-- Since GameGrame should never be called nested ensure here the callinDepth
	-- is ok. We set it to 1 so after the run it will be set to 0 again.
	callinDepth = 1
	tracyZoneBeginN("G:GameFrame")
	gameFrameList, gameFrameNum, gameFrameIndex = self.GameFrameList, frameNum, 1
	local failures ---@type string?
	while gameFrameIndex > 0 do
		-- A failing gadget must not cost the remaining gadgets their frame.
		local ok, failure = xpcall(runGameFrames, describeGameFrameError)
		if not ok then
			tracyZoneEnd() -- the failed gadget's zone
			failures = failures and (failures .. "; " .. failure) or failure
			gameFrameIndex = gameFrameIndex + 1
		end
	end
	tracyZoneEnd()
	if failures then
		error(failures, 0) -- the engine still logs and reports it
	end
end

function gadgetHandler:GameFramePost(frameNum)
	callinDepth = 1 -- See notes on GameFrame.
	tracyZoneBeginN("G:GameFramePost")
	for _, g in ipairs(self.GameFramePostList) do
		tracyZoneBeginN(g._tracyGameFramePostName)
		g:GameFramePost(frameNum)
		tracyZoneEnd()
	end
	tracyZoneEnd()
end

function gadgetHandler:GamePaused(playerID, paused)
	for _, g in ipairs(self.GamePausedList) do
		g:GamePaused(playerID, paused)
	end
	return
end

function gadgetHandler:RecvFromSynced(...)
	local arg1, _ = ...
	if arg1 == CHAT_ACTION_REQUEST then
		BroadcastChatActionSnapshot("unsynced", self.actionHandler.textActions)
		return true
	end
	if type(arg1) == "string" and string.sub(arg1, 1, #CHAT_ACTION_PREFIX) == CHAT_ACTION_PREFIX then
		ApplyChatActionMessage(arg1)
		if Spring.SendLuaUIMsg then
			Spring.SendLuaUIMsg(arg1)
		end
		return true
	end
	if type(arg1) == "string" then
		tracyZoneBeginN("G:RecvFromSynced:" .. arg1)
	else
		tracyZoneBeginN("G:RecvFromSynced")
	end
	if actionHandler.RecvFromSynced(...) then
		tracyZoneEnd()
		return
	end
	for _, g in ipairs(self.RecvFromSyncedList) do
		if g:RecvFromSynced(...) then
			tracyZoneEnd()
			return
		end
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:GotChatMsg(msg, player)
	if player == 0 and Spring.IsCheatingEnabled() then
		local sp = "^%s*" -- start pattern
		local ep = "%s+(.*)" -- end pattern
		local s, e, match
		s, e, match = string.find(msg, sp .. "togglegadget" .. ep)
		if match then
			self:ToggleGadget(match)
			return true
		end
		s, e, match = string.find(msg, sp .. "enablegadget" .. ep)
		if match then
			self:EnableGadget(match)
			return true
		end
		s, e, match = string.find(msg, sp .. "disablegadget" .. ep)
		if match then
			self:DisableGadget(match)
			return true
		end
	end

	if actionHandler.GotChatMsg(msg, player) then
		return true
	end

	for _, g in ipairs(self.GotChatMsgList) do
		if g:GotChatMsg(msg, player) then
			return true
		end
	end

	return false
end

function gadgetHandler:RecvLuaMsg(msg, player)
	if msg == CHAT_ACTION_REQUEST then
		BroadcastChatActionSnapshot("synced", self.actionHandler.textActions)
		if SendToUnsynced then
			SendToUnsynced(CHAT_ACTION_REQUEST)
		end
		return true
	end
	tracyZoneBeginN("G:RecvLuaMsg")
	if dispatchLuaMsg(msg, player) then
		tracyZoneEnd()
		return true
	end
	for _, g in ipairs(self.RecvLuaMsgList) do
		if g:RecvLuaMsg(msg, player) then
			tracyZoneEnd()
			return true
		end
	end
	tracyZoneEnd()
	return false
end

function gadgetHandler:TextCommand(command)
	for _, g in ipairs(self.TextCommandList) do
		if g:TextCommand(command) then
			return true
		end
	end
	return
end

--------------------------------------------------------------------------------
--
--  Drawing call-ins
--

-- generates ViewResize() calls for the gadgets
function gadgetHandler:SetViewSize(vsx, vsy)
	self.xViewSize = vsx
	self.yViewSize = vsy
	if self.xViewSizeOld ~= vsx or self.yViewSizeOld ~= vsy then
		gadgetHandler:ViewResize(vsx, vsy)
		self.xViewSizeOld = vsx
		self.yViewSizeOld = vsy
	end
end

function gadgetHandler:ViewResize(vsx, vsy)
	tracyZoneBeginN("G:ViewResize")
	for _, g in ipairs(self.ViewResizeList) do
		tracyZoneBeginN(g._tracyViewResizeName)
		g:ViewResize(vsx, vsy)
		tracyZoneEnd()
	end
	tracyZoneEnd()
	return
end

--------------------------------------------------------------------------------
--
--  Game call-ins
--

function gadgetHandler:GameOver(winningAllyTeams)
	for _, g in ipairs(self.GameOverList) do
		g:GameOver(winningAllyTeams)
	end
	return
end

function gadgetHandler:GameID(gameID)
	for _, g in ipairs(self.GameIDList) do
		g:GameID(gameID)
	end
	return
end

function gadgetHandler:TeamDied(teamID)
	for _, g in ipairs(self.TeamDiedList) do
		g:TeamDied(teamID)
	end
	return
end

function gadgetHandler:TeamChanged(teamID)
	for _, g in ipairs(self.TeamChangedList) do
		g:TeamChanged(teamID)
	end
	return
end

function gadgetHandler:PlayerChanged(playerID)
	tracyZoneBeginN("G:PlayerChanged")
	for _, g in ipairs(self.PlayerChangedList) do
		tracyZoneBeginN(g._tracyPlayerChangedName)
		g:PlayerChanged(playerID)
		tracyZoneEnd()
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:PlayerAdded(playerID)
	for _, g in ipairs(self.PlayerAddedList) do
		g:PlayerAdded(playerID)
	end
	return
end

function gadgetHandler:PlayerRemoved(playerID, reason)
	for _, g in ipairs(self.PlayerRemovedList) do
		g:PlayerRemoved(playerID, reason)
	end
	return
end

--------------------------------------------------------------------------------
--
--  LuaRules Game call-ins
--

local CMD_ANY = CMD.ANY
local CMD_NIL = CMD.NIL
local CMD_BUILD = CMD.BUILD
local CMD_INSERT = CMD.INSERT
local unpackInsertParams = Game.Commands.UnpackInsertParams

function gadgetHandler:DrawProjectile(projectileID, drawMode)
	for _, g in ipairs(self.DrawProjectileList) do
		if g:DrawProjectile(projectileID, drawMode) then
			return true
		end
	end
	return false
end

function gadgetHandler:RecvSkirmishAIMessage(aiTeam, dataStr)
	for _, g in ipairs(self.RecvSkirmishAIMessageList) do
		local dataRet = g:RecvSkirmishAIMessage(aiTeam, dataStr)
		if dataRet then
			return dataRet
		end
	end
end

function gadgetHandler:CommandFallback(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag)
	for _, g in ipairs(self.CommandFallbackList) do
		local used, remove = g:CommandFallback(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag)
		if used then
			return remove
		end
	end
	return true -- remove the command
end

function gadgetHandler:AllowCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua
)
	local fromInsert
	-- NB: State commands can be inserted, so should not update state or produce other side effects from
	-- within g:AllowCommand callins without checking if they were inserted, first (`fromInsert ~= nil`).
	if cmdID == CMD_INSERT then
		fromInsert = cmdOptions
		cmdTag, cmdID, cmdOptions = unpackInsertParams(cmdParams)
	end

	local cmdKey = cmdID or CMD_NIL
	local allowCommandList = allowCommandLists[cmdKey]
	if allowCommandList == nil then
		if type(cmdKey) == "number" and cmdKey < 0 then
			cmdKey = CMD_BUILD
		else
			cmdKey = CMD_ANY
		end
		allowCommandList = allowCommandLists[cmdKey]
	end

	tracyZoneBeginN("G:AllowCommand")
	for _, g in ipairs(allowCommandList) do
		--tracyZoneBeginN("G:AllowCommand:"..g.ghInfo.name)
		if
			not g:AllowCommand(
				unitID,
				unitDefID,
				unitTeam,
				cmdID,
				cmdParams,
				cmdOptions,
				cmdTag,
				playerID,
				fromSynced,
				fromLua,
				fromInsert
			)
		then
			--tracyZoneEnd()
			tracyZoneEnd()
			return false
		end
		--tracyZoneEnd()
	end
	tracyZoneEnd()
	return true
end

function gadgetHandler:AllowStartPosition(playerID, teamID, readyState, cx, cy, cz, rx, ry, rz)
	for _, g in ipairs(self.AllowStartPositionList) do
		if not g:AllowStartPosition(playerID, teamID, readyState, cx, cy, cz, rx, ry, rz) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z, facing)
	for _, g in ipairs(self.AllowUnitCreationList) do
		if not g:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z, facing) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitTransport(
	transporterID,
	transporterUnitDefID,
	transporterTeam,
	transporteeID,
	transporteeUnitDefID,
	transporteeTeam
)
	for _, g in ipairs(self.AllowUnitTransportList) do
		if
			not g:AllowUnitTransport(
				transporterID,
				transporterUnitDefID,
				transporterTeam,
				transporteeID,
				transporteeUnitDefID,
				transporteeTeam
			)
		then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitTransportLoad(
	transporterID,
	transporterUnitDefID,
	transporterTeam,
	transporteeID,
	transporteeUnitDefID,
	transporteeTeam,
	loadX,
	loadY,
	loadZ
)
	for _, g in ipairs(self.AllowUnitTransportLoadList) do
		if
			not g:AllowUnitTransportLoad(
				transporterID,
				transporterUnitDefID,
				transporterTeam,
				transporteeID,
				transporteeUnitDefID,
				transporteeTeam,
				loadX,
				loadY,
				loadZ
			)
		then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitTransportUnload(
	transporterID,
	transporterUnitDefID,
	transporterTeam,
	transporteeID,
	transporteeUnitDefID,
	transporteeTeam,
	unloadPosX,
	unloadPosY,
	unloadPosZ
)
	for _, g in ipairs(self.AllowUnitTransportUnloadList) do
		if
			not g:AllowUnitTransportUnload(
				transporterID,
				transporterUnitDefID,
				transporterTeam,
				transporteeID,
				transporteeUnitDefID,
				transporteeTeam,
				unloadPosX,
				unloadPosY,
				unloadPosZ
			)
		then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	for _, g in ipairs(self.AllowUnitTransferList) do
		if not g:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitBuildStep(builderID, builderTeam, unitID, unitDefID, part)
	tracyZoneBeginN("G:AllowUnitBuildStep")

	local list = self.AllowUnitBuildStepList ---@type table[]
	local i, g = 1, list[1]
	while g do
		if not g:AllowUnitBuildStep(builderID, builderTeam, unitID, unitDefID, part) then
			tracyZoneEnd()
			return false
		end
		i = i + 1
		g = list[i]
	end

	-- Disallowed requests record no marks and no totals.
	local marks = unitStepCount[1]
	if marks then
		if not unitStepMarked[unitID] then
			unitStepMarked[unitID] = true
			marks = marks + 1
			unitStepCount[1] = marks
			unitStepList[marks] = unitID
			if unitStepActive[1] then
				unitStepTotals[unitID] = part
			end
		elseif unitStepActive[1] then
			unitStepTotals[unitID] = (unitStepTotals[unitID] or 0) + part
		end
	end

	tracyZoneEnd()
	return true
end

function gadgetHandler:AllowUnitCaptureStep(builderID, builderTeam, unitID, unitDefID, part)
	for _, g in ipairs(self.AllowUnitCaptureStepList) do
		if not g:AllowUnitCaptureStep(builderID, builderTeam, unitID, unitDefID, part) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitCloak(unitID, enemyID)
	for _, g in ipairs(self.AllowUnitCloakList) do
		if not g:AllowUnitCloak(unitID, enemyID) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowUnitDecloak(unitID, objectID, weaponID)
	for _, g in ipairs(self.AllowUnitDecloakList) do
		if not g:AllowUnitDecloak(unitID, objectID, weaponID) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, part)
	tracyZoneBeginN("G:AllowFeatureBuildStep")

	local list = self.AllowFeatureBuildStepList ---@type table[]
	local i, g = 1, list[1]
	while g do
		if not g:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, part) then
			tracyZoneEnd()
			return false
		end
		i = i + 1
		g = list[i]
	end

	-- Disallowed requests record no marks and no totals.
	local marks = featureStepCount[1]
	if marks then
		if not featureStepMarked[featureID] then
			featureStepMarked[featureID] = true
			marks = marks + 1
			featureStepCount[1] = marks
			featureStepList[marks] = featureID
			if featureStepActive[1] then
				featureStepTotals[featureID] = part
			end
		elseif featureStepActive[1] then
			featureStepTotals[featureID] = (featureStepTotals[featureID] or 0) + part
		end
	end

	tracyZoneEnd()
	return true
end

function gadgetHandler:AllowFeatureCreation(featureDefID, teamID, x, y, z)
	for _, g in ipairs(self.AllowFeatureCreationList) do
		if not g:AllowFeatureCreation(featureDefID, teamID, x, y, z) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowResourceLevel(teamID, res, level)
	for _, g in ipairs(self.AllowResourceLevelList) do
		if not g:AllowResourceLevel(teamID, res, level) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowResourceTransfer(oldTeamID, newTeamID, res, amount)
	for _, g in ipairs(self.AllowResourceTransferList) do
		if not g:AllowResourceTransfer(oldTeamID, newTeamID, res, amount) then
			return false
		end
	end
	return true
end

function gadgetHandler:ResourceExcess(resourceExcess)
	for _, g in ipairs(self.ResourceExcessList) do
		if g:ResourceExcess(resourceExcess) then
			return true
		end
	end
	return false
end

function gadgetHandler:AllowDirectUnitControl(unitID, unitDefID, unitTeam, playerID)
	for _, g in ipairs(self.AllowDirectUnitControlList) do
		if not g:AllowDirectUnitControl(unitID, unitDefID, unitTeam, playerID) then
			return false
		end
	end
	return true
end

function gadgetHandler:AllowBuilderHoldFire(unitID, unitDefID, action)
	for _, g in ipairs(self.AllowBuilderHoldFireList) do
		if not g:AllowBuilderHoldFire(unitID, unitDefID, action) then
			return false
		end
	end
	return true
end

function gadgetHandler:MoveCtrlNotify(unitID, unitDefID, unitTeam, data)
	local state = false
	for _, g in ipairs(self.MoveCtrlNotifyList) do
		if g:MoveCtrlNotify(unitID, unitDefID, unitTeam, data) then
			state = true
		end
	end
	return state
end

function gadgetHandler:TerraformComplete(unitID, unitDefID, unitTeam, buildUnitID, buildUnitDefID, buildUnitTeam)
	for _, g in ipairs(self.TerraformCompleteList) do
		local stop = g:TerraformComplete(unitID, unitDefID, unitTeam, buildUnitID, buildUnitDefID, buildUnitTeam)
		if stop then
			return true
		end
	end
	return false
end

function gadgetHandler:AllowWeaponTargetCheck(attackerID, attackerWeaponNum, attackerWeaponDefID)
	local ignore = true
	for _, g in ipairs(weaponTargetCheckLists[attackerWeaponDefID]) do
		local allowCheck, ignoreCheck = g:AllowWeaponTargetCheck(attackerID, attackerWeaponNum, attackerWeaponDefID)
		if not ignoreCheck then
			if not allowCheck then
				return 0
			end
			ignore = false
		end
	end
	return ((ignore and -1) or 1)
end

function gadgetHandler:AllowWeaponTarget(attackerID, targetID, attackerWeaponNum, attackerWeaponDefID, defPriority)
	local allowed = true
	local result = 1.0

	if targetID == -1 and attackerWeaponNum == -1 then
		-- The `defPriority` return value here is actually the autotarget search radius,
		-- and applies to the unit's targeting search for its command AI, not weapons.
		-- Note: this cannot ever fire without watching WeaponDefID 0 via Script.SetWatchAllowTarget,
		-- which would then enable this callin for ALL weapons
		-- This piece of code is therefor a no-op under current circumstances
		for _, g in ipairs(self.UnitAutoTargetRangeList) do
			defPriority = g:UnitAutoTargetRange(attackerID, defPriority)
		end
		allowed, result = defPriority > 0, defPriority
	else
		-- The actual callin. BAR uses `AllowWeaponTarget` for both allow/disallow and target priority, now.
		for _, g in ipairs(weaponTargetLists[attackerWeaponDefID]) do
			local allow, priority =
				g:AllowWeaponTarget(attackerID, targetID, attackerWeaponNum, attackerWeaponDefID, defPriority)
			if not allow then
				return false, defPriority
			end
			if priority ~= nil then
				defPriority = priority
			end
		end
		result = defPriority
	end
	return allowed, result
end

function gadgetHandler:AllowWeaponInterceptTarget(interceptorUnitID, interceptorWeaponNum, interceptorTargetID)
	for _, g in ipairs(self.AllowWeaponInterceptTargetList) do
		if not g:AllowWeaponInterceptTarget(interceptorUnitID, interceptorWeaponNum, interceptorTargetID) then
			return false
		end
	end

	return true
end

--------------------------------------------------------------------------------
--
--  Unit call-ins
--

function gadgetHandler:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if
		creating
		and creating.def == unitDefID
		and creating.team == unitTeam
		and (not creating.id or creating.id == unitID)
	then
		creating = nil
		Spring.SetUnitRulesParam(unitID, "pregame_proxy", 1, { public = true })
		pregameUnits[unitID] = true
		return
	elseif
		not isSyncedCode
		and Spring.GetGameFrame() <= 0
		and Spring.GetUnitRulesParam(unitID, "pregame_proxy") == 1
	then
		pregameUnits[unitID] = true
		return
	end
	tracyZoneBeginN("G:UnitCreated")
	self:MetaUnitAdded(unitID, unitDefID, unitTeam)

	local list = self.UnitCreatedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		g:UnitCreated(unitID, unitDefID, unitTeam, builderID)
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitFinished(unitID, unitDefID, unitTeam)
	if pregameUnits[unitID] then
		return
	end
	tracyZoneBeginN("G:UnitFinished")
	for _, g in ipairs(self.UnitFinishedList) do
		tracyZoneBeginN(g._tracyUnitFinishedName)
		g:UnitFinished(unitID, unitDefID, unitTeam)
		tracyZoneEnd()
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	for _, g in ipairs(self.UnitFromFactoryList) do
		g:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	end
	return
end

function gadgetHandler:UnitReverseBuilt(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitReverseBuiltList) do
		g:UnitReverseBuilt(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitStunned(unitID, unitDefID, unitTeam, stunned)
	for _, g in ipairs(self.UnitStunnedList) do
		g:UnitStunned(unitID, unitDefID, unitTeam, stunned)
	end
	return
end

function gadgetHandler:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	if pregameUnits[unitID] then
		pregameUnits[unitID] = nil
		markIdle(unitID)
		return
	end
	tracyZoneBeginN("G:UnitDestroyed")
	self:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	local list = self.UnitDestroyedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		g:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
		i = i + 1
		g = list[i]
	end
	markIdle(unitID)
	tracyZoneEnd()
	return
end

function gadgetHandler:RenderUnitDestroyed(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.RenderUnitDestroyedList) do
		g:RenderUnitDestroyed(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitExperience(unitID, unitDefID, unitTeam, experience, oldExperience)
	for _, g in ipairs(self.UnitExperienceList) do
		g:UnitExperience(unitID, unitDefID, unitTeam, experience, oldExperience)
	end
	return
end

function gadgetHandler:UnitIdle(unitID, unitDefID, unitTeam)
	tracyZoneBeginN("G:UnitIdle")
	for _, g in ipairs(self.UnitIdleList) do
		g:UnitIdle(unitID, unitDefID, unitTeam)
	end
	markIdle(unitID)
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitCmdDone(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
	for _, g in ipairs(self.UnitCmdDoneList) do
		g:UnitCmdDone(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOpts, cmdTag)
	end
	return
end

function gadgetHandler:UnitPreDamaged(
	unitID,
	unitDefID,
	unitTeam,
	damage,
	paralyzer,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	tracyZoneBeginN("G:UnitPreDamaged")
	local retDamage = damage
	local retImpulse = 1.0

	-- To future devs
	-- yes, multiple gadgets can affect damage and impulse
	-- and that ordering *does* matter
	-- so if your new UnitPreDamaged is behaving weird
	-- check every other gadget that may be handing damage or impulse
	-- and check the layering and ordering of the gadgets
	local list = self.UnitPreDamagedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		local weapons = g._preDamagedWeapons
		if not weapons or weapons[weaponDefID] then
			local dmg, imp = g:UnitPreDamaged(
				unitID,
				unitDefID,
				unitTeam,
				retDamage,
				paralyzer,
				weaponDefID,
				projectileID,
				attackerID,
				attackerDefID,
				attackerTeam
			)

			if dmg ~= nil then
				retDamage = dmg
			end
			if imp ~= nil then
				retImpulse = retImpulse * imp
			end
		end
		i = i + 1
		g = list[i]
	end

	tracyZoneEnd()
	return retDamage, retImpulse
end

function gadgetHandler:UnitDamaged(
	unitID,
	unitDefID,
	unitTeam,
	damage,
	paralyzer,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	tracyZoneBeginN("G:UnitDamaged")
	local list = self.UnitDamagedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		g:UnitDamaged(
			unitID,
			unitDefID,
			unitTeam,
			damage,
			paralyzer,
			weaponDefID,
			projectileID,
			attackerID,
			attackerDefID,
			attackerTeam
		)
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
end

function gadgetHandler:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
	self:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitTakenList) do
		g:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
	end
	markIdle(unitID)
	return
end

function gadgetHandler:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
	self:MetaUnitAdded(unitID, unitDefID, unitTeam)

	for _, g in ipairs(self.UnitGivenList) do
		g:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
	end
	return
end

-- Limits gadget:UnitPreDamaged to hits by the registered weaponDefIDs (environmental damage types
-- included). Gadgets that never register get every hit.
function gadgetHandler:RegisterUnitPreDamagedWeapon(gadget, weaponDefID)
	gadget._preDamagedWeapons = gadget._preDamagedWeapons or {}
	gadget._preDamagedWeapons[weaponDefID] = true
end

function gadgetHandler:UnitCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdId,
	cmdParams,
	cmdOpts,
	cmdTag,
	playerID,
	fromSynced,
	fromLua
)
	tracyZoneBeginN("G:UnitCommand")
	local fromInsert
	if cmdId == CMD_INSERT then
		fromInsert = cmdOpts
		cmdTag, cmdId, cmdOpts = unpackInsertParams(cmdParams)
	end
	local list = unitCommandLists[cmdId] or unitCommandLists[cmdId < 0 and CMD_BUILD or CMD_ANY]
	for i = 1, #list do
		local g = list[i]
		g:UnitCommand(
			unitID,
			unitDefID,
			unitTeam,
			cmdId,
			cmdParams,
			cmdOpts,
			cmdTag,
			playerID,
			fromSynced,
			fromLua,
			fromInsert
		)
	end
	markIdle(unitID)
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitEnteredWater(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitEnteredWaterList) do
		g:UnitEnteredWater(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitLeftWater(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitLeftWaterList) do
		g:UnitLeftWater(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitEnteredAir(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitEnteredAirList) do
		g:UnitEnteredAir(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitLeftAir(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitLeftAirList) do
		g:UnitLeftAir(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitEnteredRadar(unitID, unitTeam, allyTeam, unitDefID)
	for _, g in ipairs(self.UnitEnteredRadarList) do
		g:UnitEnteredRadar(unitID, unitTeam, allyTeam, unitDefID)
	end
	return
end

function gadgetHandler:UnitEnteredLos(unitID, unitTeam, allyTeam, unitDefID)
	tracyZoneBeginN("G:UnitEnteredLos")
	for _, g in ipairs(self.UnitEnteredLosList) do
		g:UnitEnteredLos(unitID, unitTeam, allyTeam, unitDefID)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitLeftRadar(unitID, unitTeam, allyTeam, unitDefID)
	for _, g in ipairs(self.UnitLeftRadarList) do
		g:UnitLeftRadar(unitID, unitTeam, allyTeam, unitDefID)
	end
	return
end

function gadgetHandler:UnitLeftLos(unitID, unitTeam, allyTeam, unitDefID)
	tracyZoneBeginN("G:UnitLeftLos")
	for _, g in ipairs(self.UnitLeftLosList) do
		g:UnitLeftLos(unitID, unitTeam, allyTeam, unitDefID)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:UnitSeismicPing(x, y, z, strength, allyTeam, unitID, unitDefID)
	for _, g in ipairs(self.UnitSeismicPingList) do
		g:UnitSeismicPing(x, y, z, strength, allyTeam, unitID, unitDefID)
	end
	return
end

function gadgetHandler:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	for _, g in ipairs(self.UnitLoadedList) do
		g:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	end
	return
end

function gadgetHandler:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	for _, g in ipairs(self.UnitUnloadedList) do
		g:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	end
	return
end

function gadgetHandler:UnitCloaked(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitCloakedList) do
		g:UnitCloaked(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitDecloaked(unitID, unitDefID, unitTeam)
	for _, g in ipairs(self.UnitDecloakedList) do
		g:UnitDecloaked(unitID, unitDefID, unitTeam)
	end
	return
end

function gadgetHandler:UnitUnitCollision(colliderID, collideeID)
	for _, g in ipairs(self.UnitUnitCollisionList) do
		g:UnitUnitCollision(colliderID, collideeID)
	end
end

function gadgetHandler:UnitFeatureCollision(colliderID, collideeID)
	for _, g in ipairs(self.UnitFeatureCollisionList) do
		if g:UnitFeatureCollision(colliderID, collideeID) then
			return true
		end
	end
	return false
end

function gadgetHandler:StockpileChanged(unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
	for _, g in ipairs(self.StockpileChangedList) do
		g:StockpileChanged(unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
	end
	return
end

--------------------------------------------------------------------------------
--
--  Feature call-ins
--

function gadgetHandler:FeatureCreated(featureID, allyTeam, sourceID)
	tracyZoneBeginN("G:FeatureCreated")
	local list = self.FeatureCreatedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		g:FeatureCreated(featureID, allyTeam, sourceID)
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:FeatureDestroyed(featureID, allyTeam)
	tracyZoneBeginN("G:FeatureDestroyed")
	local list = self.FeatureDestroyedList ---@type table[]
	local i, g = 1, list[1]
	while g do
		g:FeatureDestroyed(featureID, allyTeam)
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:FeatureDamaged(
	featureID,
	featureDefID,
	featureTeam,
	damage,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	for _, g in ipairs(self.FeatureDamagedList) do
		g:FeatureDamaged(
			featureID,
			featureDefID,
			featureTeam,
			damage,
			weaponDefID,
			projectileID,
			attackerID,
			attackerDefID,
			attackerTeam
		)
	end
end

function gadgetHandler:FeaturePreDamaged(
	featureID,
	featureDefID,
	featureTeam,
	damage,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	local retDamage = damage
	local retImpulse = 1.0

	for _, g in ipairs(self.FeaturePreDamagedList) do
		local dmg, imp = g:FeaturePreDamaged(
			featureID,
			featureDefID,
			featureTeam,
			retDamage,
			weaponDefID,
			projectileID,
			attackerID,
			attackerDefID,
			attackerTeam
		)

		if dmg ~= nil then
			retDamage = dmg
		end
		if imp ~= nil then
			retImpulse = imp
		end
	end

	return retDamage, retImpulse
end

--------------------------------------------------------------------------------
--
--  Projectile call-ins
--

function gadgetHandler:ProjectileCreated(proID, proOwnerID, proWeaponDefID)
	tracyZoneBeginN("G:ProjectileCreated")
	local list = projectileCreatedLists[proWeaponDefID]
	for i = 1, #list do
		list[i]:ProjectileCreated(proID, proOwnerID, proWeaponDefID)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:ProjectileDestroyed(proID, proOwnerID, proWeaponDefID)
	tracyZoneBeginN("G:ProjectileDestroyed")
	local list = projectileDestroyedLists[proWeaponDefID]
	for i = 1, #list do
		list[i]:ProjectileDestroyed(proID, proOwnerID, proWeaponDefID)
	end
	tracyZoneEnd()
	return
end

--------------------------------------------------------------------------------
--
--  Shield call-ins
--
--ShieldPreDamaged(proID, proOwnerID, shieldEmitterWeaponNum, shieldCarrierUnitID, bounceProjectile, beamEmitterWeaponNum, beamEmitterUnitID, startX, startY, startZ, hitX, hitY, hitZ)
function gadgetHandler:ShieldPreDamaged(
	proID,
	proOwnerID,
	shieldEmitterWeaponNum,
	shieldCarrierUnitID,
	bounceProjectile,
	beamEmitterWeaponNum,
	beamEmitterUnitID,
	startX,
	startY,
	startZ,
	hitX,
	hitY,
	hitZ
)
	for _, g in ipairs(self.ShieldPreDamagedList) do
		-- first gadget to handle this consumes the event
		if
			g:ShieldPreDamaged(
				proID,
				proOwnerID,
				shieldEmitterWeaponNum,
				shieldCarrierUnitID,
				bounceProjectile,
				beamEmitterWeaponNum,
				beamEmitterUnitID,
				startX,
				startY,
				startZ,
				hitX,
				hitY,
				hitZ
			)
		then
			return true
		end
	end

	return false
end

--------------------------------------------------------------------------------
--
--  Misc call-ins
--

function gadgetHandler:Explosion(weaponID, px, py, pz, ownerID, projectileID)
	-- "noGfx = noGfx or ..." short-circuits, so equivalent to this
	local list = explosionLists[weaponID]
	for i = 1, #list do
		local g = list[i]
		if g:Explosion(weaponID, px, py, pz, ownerID, projectileID) then
			return true
		end
	end

	return false
end

--------------------------------------------------------------------------------
--
--  Draw call-ins
--

function gadgetHandler:SunChanged()
	for _, g in ipairs(self.SunChangedList) do
		g:SunChanged()
	end
	return
end

function gadgetHandler:Update()
	local deltaTime = Spring.GetLastUpdateSeconds()
	if chatActionInitialSnapshotUpdates > 0 then
		BroadcastChatActionSnapshot("synced", chatActionRegistry.synced)
		BroadcastChatActionSnapshot("unsynced", self.actionHandler.textActions)
		chatActionInitialSnapshotUpdates = chatActionInitialSnapshotUpdates - 1
	end
	tracyZoneBeginN("G:Update")
	local list = self.UpdateList ---@type table[]
	local i, g = 1, list[1]
	while g do
		tracyZoneBeginN(g._tracyUpdateName)
		g:Update(deltaTime)
		tracyZoneEnd()
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DefaultCommand(type, id, cmd)
	for _, g in ipairs(self.DefaultCommandList) do
		local id = g:DefaultCommand(type, id, cmd)
		if id then
			return id
		end
	end
	return
end

function gadgetHandler:ActiveCommandChanged(id, cmdType)
	for _, g in ipairs(self.ActiveCommandChangedList) do
		g:ActiveCommandChanged(id, cmdType)
	end
end

function gadgetHandler:CameraRotationChanged(rotx, roty, rotz)
	for _, g in ipairs(self.CameraRotationChangedList) do
		g:CameraRotationChanged(rotx, roty, rotz)
	end
end

function gadgetHandler:CameraPositionChanged(posx, posy, posz)
	for _, g in ipairs(self.CameraPositionChangedList) do
		g:CameraPositionChanged(posx, posy, posz)
	end
end

function gadgetHandler:CommandNotify(id, params, options)
	for _, g in ipairs(self.CommandNotifyList) do
		if g:CommandNotify(id, params, options) then
			return true
		end
	end
	return false
end

function gadgetHandler:DrawGenesis()
	tracyZoneBeginN("G:DrawGenesis")
	for _, g in ipairs(self.DrawGenesisList) do
		g:DrawGenesis()
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawWorld()
	tracyZoneBeginN("G:DrawWorld")
	local list = self.DrawWorldList ---@type table[]
	local i, g = 1, list[1]
	while g do
		tracyZoneBeginN(g._tracyDrawWorldName)
		g:DrawWorld()
		tracyZoneEnd()
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawWorldPreUnit()
	tracyZoneBeginN("G:DrawWorldPreUnit")
	local list = self.DrawWorldPreUnitList ---@type table[]
	local i, g = 1, list[1]
	while g do
		tracyZoneBeginN(g._tracyDrawWorldPreUnitName)
		g:DrawWorldPreUnit()
		tracyZoneEnd()
		i = i + 1
		g = list[i]
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawOpaqueUnitsLua(deferredPass, drawReflection, drawRefraction)
	for _, g in ipairs(self.DrawOpaqueUnitsLuaList) do
		g:DrawOpaqueUnitsLua(deferredPass, drawReflection, drawRefraction)
	end
	return
end

function gadgetHandler:DrawOpaqueFeaturesLua(deferredPass, drawReflection, drawRefraction)
	for _, g in ipairs(self.DrawOpaqueFeaturesLuaList) do
		g:DrawOpaqueFeaturesLua(deferredPass, drawReflection, drawRefraction)
	end
	return
end

function gadgetHandler:DrawAlphaUnitsLua(drawReflection, drawRefraction)
	for _, g in ipairs(self.DrawAlphaUnitsLuaList) do
		g:DrawAlphaUnitsLua(drawReflection, drawRefraction)
	end
	return
end

function gadgetHandler:DrawAlphaFeaturesLua(drawReflection, drawRefraction)
	for _, g in ipairs(self.DrawAlphaFeaturesLuaList) do
		g:DrawAlphaFeaturesLua(drawReflection, drawRefraction)
	end
	return
end

function gadgetHandler:DrawShadowUnitsLua()
	for _, g in ipairs(self.DrawShadowUnitsLuaList) do
		g:DrawShadowUnitsLua()
	end
	return
end

function gadgetHandler:DrawShadowFeaturesLua()
	for _, g in ipairs(self.DrawShadowFeaturesLuaList) do
		g:DrawShadowFeaturesLua()
	end
	return
end

function gadgetHandler:DrawWorldShadow()
	for _, g in ipairs(self.DrawWorldShadowList) do
		g:DrawWorldShadow()
	end
	return
end

function gadgetHandler:DrawWorldReflection()
	for _, g in ipairs(self.DrawWorldReflectionList) do
		g:DrawWorldReflection()
	end
	return
end

function gadgetHandler:DrawWorldRefraction()
	for _, g in ipairs(self.DrawWorldRefractionList) do
		g:DrawWorldRefraction()
	end
	return
end

function gadgetHandler:DrawScreenEffects(vsx, vsy)
	tracyZoneBeginN("G:DrawScreenEffects")
	for _, g in ipairs(self.DrawScreenEffectsList) do
		g:DrawScreenEffects(vsx, vsy)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawScreenPost()
	tracyZoneBeginN("G:DrawScreenPost")
	for _, g in ipairs(self.DrawScreenPostList) do
		g:DrawScreenPost(vsx, vsy)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawScreen(vsx, vsy)
	tracyZoneBeginN("G:DrawScreen")
	for _, g in ipairs(self.DrawScreenList) do
		g:DrawScreen(vsx, vsy)
	end
	tracyZoneEnd()
	return
end

function gadgetHandler:DrawInMiniMap(mmsx, mmsy)
	tracyZoneBeginN("G:DrawInMiniMap")
	for _, g in ipairs(self.DrawInMiniMapList) do
		g:DrawInMiniMap(mmsx, mmsy)
	end
	tracyZoneEnd()
	return
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadgetHandler:KeyPress(key, mods, isRepeat, label, unicode)
	for _, g in ipairs(self.KeyPressList) do
		if g:KeyPress(key, mods, isRepeat, label, unicode) then
			return true
		end
	end
	return false
end

function gadgetHandler:KeyRelease(key, mods, label, unicode)
	for _, g in ipairs(self.KeyReleaseList) do
		if g:KeyRelease(key, mods, label, unicode) then
			return true
		end
	end
	return false
end

function gadgetHandler:MousePress(x, y, button)
	local mo = self.mouseOwner
	if mo then
		mo:MousePress(x, y, button)
		return true --  already have an active press
	end
	for _, g in ipairs(self.MousePressList) do
		if g:MousePress(x, y, button) then
			self.mouseOwner = g
			return true
		end
	end
	return false
end

function gadgetHandler:MouseMove(x, y, dx, dy, button)
	tracyZoneBeginN("G:MouseMove")
	local mo = self.mouseOwner
	if mo and mo.MouseMove then
		tracyZoneEnd()
		return mo:MouseMove(x, y, dx, dy, button)
	end
	tracyZoneEnd()
end

function gadgetHandler:MouseRelease(x, y, button)
	tracyZoneBeginN("G:MouseRelease")
	local mo = self.mouseOwner
	local mx, my, lmb, mmb, rmb = Spring.GetMouseState()
	if not (lmb or mmb or rmb) then
		self.mouseOwner = nil
	end
	if mo and mo.MouseRelease then
		tracyZoneEnd()
		return mo:MouseRelease(x, y, button)
	end
	tracyZoneEnd()
	return -1
end

function gadgetHandler:MouseWheel(up, value)
	for _, g in ipairs(self.MouseWheelList) do
		if g:MouseWheel(up, value) then
			return true
		end
	end
	return false
end

function gadgetHandler:IsAbove(x, y)
	for _, g in ipairs(self.IsAboveList) do
		if g:IsAbove(x, y) then
			return true
		end
	end
	return false
end

function gadgetHandler:GetTooltip(x, y)
	for _, g in ipairs(self.GetTooltipList) do
		if g:IsAbove(x, y) then
			local tip = g:GetTooltip(x, y)
			if string.len(tip) > 0 then
				return tip
			end
		end
	end
	return ""
end

function gadgetHandler:UnsyncedHeightMapUpdate(x1, z1, x2, z2)
	for _, g in ipairs(self.UnsyncedHeightMapUpdateList) do
		g:UnsyncedHeightMapUpdate(x1, z1, x2, z2)
	end
	return
end

function gadgetHandler:GameProgress(serverFrameNum)
	for _, g in ipairs(self.GameProgressList) do
		g:GameProgress(serverFrameNum)
	end
	return
end

function gadgetHandler:MapDrawCmd(playerID, cmdType, px, py, pz, labelText)
	for _, g in ipairs(self.MapDrawCmdList) do
		if g:MapDrawCmd(playerID, cmdType, px, py, pz, labelText) then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadgetHandler:Save(zip)
	for _, g in ipairs(self.SaveList) do
		g:Save(zip)
	end
	return
end

function gadgetHandler:Load(zip)
	for _, g in ipairs(self.LoadList) do
		g:Load(zip)
	end
	return
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadgetHandler:FontsChanged()
	tracyZoneBeginN("G:FontsChanged")
	for _, g in ipairs(self.FontsChangedList) do
		g:FontsChanged()
	end
	tracyZoneEnd()
	return
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

synthetic.install(gadgetHandler)
registered.install(gadgetHandler)
luaMessages.install(gadgetHandler)

gadgetHandler:Initialize()

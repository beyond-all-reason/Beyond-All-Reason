local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Gadget Profiler",
		desc = "",
		author = "jK, Bluestone",
		date = "2007+",
		license = "GNU GPL, v2 or later",
		layer = 1000000,
		handler = true,
		enabled = true,
	}
end

-- use 'luarules profile' to switch on the profiler: its figures show in LuaUI's window (the widget Gadget Profiler FlowUI2,
--   switched on for it) when the game has that, else in this gadget's own list; 'luarules profile text' asks for the list
-- it needs cheats, singleplayer, a replay or the devhelpers permission; a second 'luarules profile' or 'luarules kill_profiler' stops it
-- both act only for the player who typed them; the synced hooks stay until the last profiling player stops or leaves

-- the DrawScreen call of this profiler has a performance impact, but note that this profiler does not profile its own time/allocation loads

-- while anyone profiles, the synced hooks cost every client two messages per synced callin

--------------------------------------------------------------------------------
-- Localizations
--------------------------------------------------------------------------------

-- Localize frequently used functions
local tableSort = table.sort
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local mathExp = math.exp
local stringByte = string.byte
local stringChar = string.char
local stringSub = string.sub
local stringFind = string.find
local stringLower = string.lower
local stringFormat = string.format
local stringMatch = string.match
local pairs = pairs
local ipairs = ipairs
local next = next
local select = select

--------------------------------------------------------------------------------
-- Prefixed Gadget Names
--------------------------------------------------------------------------------

local usePrefixedNames = true

local prefixColor = {
	gui = "\255\100\222\100",
	gfx = "\255\222\160\100",
	game = "\255\166\166\255",
	cmd = "\255\166\255\255",
	unit = "\255\255\166\255",
	map = "\255\255\255\080",
	dbg = "\255\120\120\120",
}
local prefixedGnames = {}
local gadgetNameColors = {} -- Store RGB values for background tinting
local function ConstructPrefixedName(ghInfo)
	local gadgetName = ghInfo.name
	local baseName = ghInfo.basename
	local _pos = stringFind(baseName, "_", 1, true)
	local prefix = ""
	if _pos and usePrefixedNames then
		local prefixKey = stringSub(baseName, 1, _pos - 1)
		local prefixClr = prefixColor[prefixKey] or "\255\166\166\166"
		prefix = prefixClr .. prefixKey .. "     "
	end
	-- Seeded by the name: math.random would advance the simulation's generator in synced code
	-- (the products stay under 2^24, exact in the engine's 32-bit float numbers)
	local seed = 0
	for i = 1, #gadgetName do
		seed = (seed * 31 + stringByte(gadgetName, i)) % 53125
	end
	local function NameRandom(low, high)
		seed = (seed * 171 + 11213) % 53125
		return low + seed % (high - low + 1)
	end
	-- Cache random color generation with more contrast
	local r, g, b = NameRandom(30, 255), NameRandom(30, 255), NameRandom(30, 255)
	-- Ensure at least one channel is bright for visibility and prevent too dark colors
	local maxChannel = mathMax(r, g, b)
	if maxChannel < 150 then
		-- If all channels are too dark, make at least one bright
		local brightChannel = NameRandom(1, 3)
		if brightChannel == 1 then
			r = NameRandom(180, 255)
		elseif brightChannel == 2 then
			g = NameRandom(180, 255)
		else
			b = NameRandom(180, 255)
		end
	end
	gadgetNameColors[gadgetName] = { r / 255, g / 255, b / 255 } -- Store normalized RGB
	prefixedGnames[gadgetName] = prefix .. stringChar(255, r, g, b) .. gadgetName .. "   "
	return prefixedGnames[gadgetName]
end

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------

local callinStats = {}
local callinStatsSYNCED = {}

local highres = false
local tick = 0.2
local retainSortTime = 10

local spGetTimer = Spring.GetTimer

local spDiffTimers = Spring.DiffTimers
local spGetLuaMemUsage = Spring.GetLuaMemUsage or function()
	return 0, 0, 0, 0, 0, 0, 0, 0
end
local profilerEchoEnabled = false

local function ProfilerEcho(...)
	if profilerEchoEnabled then
		Spring.Echo(...)
	end
end

--------------------------------------------------------------------------------
-- Default Value Helpers
--------------------------------------------------------------------------------

local function ValueForKey_SetDefaultInOriginalTable(table, key, defaultValue)
	local value = table[key] or defaultValue
	table[key] = value
	return value
end

--------------------------------------------------------------------------------
-- Hooks
--------------------------------------------------------------------------------

local oldUpdateGadgetCallIn
local hookedUpdateGadgetCallIn
local oldRegisterLuaMsg
local hookedRegisterLuaMsg

local hookset = false
local inHook = false
local listOfHooks = {} -- hook function -> the function it wraps
setmetatable(listOfHooks, { __mode = "kv" })

local function IsHook(func)
	return listOfHooks[func] ~= nil
end

local hookPreRealFunction
local hookPostRealFunction
local RecordCall

if gadgetHandler:IsSyncedCode() then
	hookPreRealFunction = function(gadgetName, callinName)
		SendToUnsynced("prf_started_from_synced", gadgetName, callinName)
	end
	hookPostRealFunction = function(gadgetName, callinName)
		SendToUnsynced("prf_finished_from_synced", gadgetName, callinName)
	end
else
	local t, s

	if Spring.GetTimerMicros and Spring.GetConfigInt("UseHighResTimer", 0) == 1 then
		spGetTimer = Spring.GetTimerMicros
		highres = true
	end
	if not highres then
		ProfilerEcho("Profiler not using highres timers", highres, Spring.GetConfigInt("UseHighResTimer", 0))
	end

	hookPreRealFunction = function(gadgetName, callinName)
		t = spGetTimer()
		_, _, s, _ = spGetLuaMemUsage()
	end

	hookPostRealFunction = function(gadgetName, callinName)
		RecordCall(callinStats, gadgetName, callinName, t, s)
	end

	RecordCall = function(allStats, gadgetName, callinName, startTimer, startSpace)
		local dt = spDiffTimers(spGetTimer(), startTimer, nil, highres)

		local _, _, new_s, _ = spGetLuaMemUsage()
		local ds = new_s - startSpace

		local gadgetCallinStats = ValueForKey_SetDefaultInOriginalTable(allStats, gadgetName, {})
		local stats = ValueForKey_SetDefaultInOriginalTable(gadgetCallinStats, callinName, { 0, 0, 0, 0, 0 })

		stats[1] = stats[1] + dt
		stats[2] = stats[2] + dt
		stats[3] = stats[3] + ds
		stats[4] = stats[4] + ds
		stats[5] = stats[5] + 1 -- calls this tick
	end
end

local gname2name = {}
Hook = function(gadget, callinName, realFunc)
	local gadgetName = gadget.ghInfo.name

	if gadgetName == "Gadget Profiler" then
		return realFunc -- don't profile the profilers callins within synced (nothing to profile!)
	end

	local gname = prefixedGnames[gadgetName] or ConstructPrefixedName(gadget.ghInfo)
	gname2name[gname] = gadgetName

	-- never nested, so inHook set here was left behind by a callin that raised an error
	local isGameFrame = callinName == "GameFrame"

	local hook_func = function(...)
		if not hookset or (inHook and not isGameFrame) then
			return realFunc(...)
		end

		inHook = true
		hookPreRealFunction(gname, callinName)

		-- Use this to prevent allocating nearly empty tables every single time, instead of return unpack({realFunc(...)})
		local r1, r2, r3, r4, r5, r6, r7, r8 = realFunc(...)

		hookPostRealFunction(gname, callinName)
		inHook = false

		return r1, r2, r3, r4, r5, r6, r7, r8
	end

	listOfHooks[hook_func] = realFunc -- !!!note: using functions as keys is unsafe in synced code!!!

	return hook_func
end

-- A synced callin is timed in unsynced, between the two messages its hook sends there: the time read includes what
-- passing them costs, which makes cheap callins read heavier than they are. Starting sends CALIBRATION_CALLS such
-- pairs with nothing between them, under this name; the unsynced side takes their average off every synced call.
local CALIBRATION = "#calibration"
local CALIBRATION_CALLS = 500

local dummyTable = {} -- Avoid re-creating an empty table that will never be given elements

-- Cache the CallInsList to avoid rebuilding it every time
local cachedCallInsList
local function BuildCallInsList()
	local CallInsList = {}
	local CallInsListCount = 0

	for key, value in pairs(gadgetHandler) do
		local i = stringFind(key, "List", nil, true)
		if i and type(value) == "table" then
			CallInsListCount = CallInsListCount + 1
			CallInsList[CallInsListCount] = stringSub(key, 1, i - 1)
		end
	end

	return CallInsList
end

local function ForAllGadgetCallins(action)
	if not cachedCallInsList then
		cachedCallInsList = BuildCallInsList()
	end

	for i = 1, #cachedCallInsList do
		local callin = cachedCallInsList[i]
		local callinGadgets = gadgetHandler[callin .. "List"]
		for j = 1, #(callinGadgets or dummyTable) do
			action(callinGadgets[j], callin)
		end
	end
end

-- Helper for StartHook
local function AddHook(gadget, callin)
	if not IsHook(gadget[callin]) then
		gadget[callin] = Hook(gadget, callin, gadget[callin])
	end
end

local function AddLuaMsgHook(receiver)
	if not IsHook(receiver.onMessage) then
		receiver.onMessage = Hook(receiver.gadget, "RecvLuaMsg:" .. receiver.messageType, receiver.onMessage)
	end
end

local function StartHook()
	if hookset then
		return
	end

	hookset = true
	inHook = false
	ProfilerEcho("start profiling (" .. (SendToUnsynced ~= nil and "synced" or "unsynced") .. ")")

	--// hook all existing callins
	ForAllGadgetCallins(AddHook)

	ProfilerEcho("hooked all callins")

	--// hook the UpdateCallin function
	-- (its own local: another profiler can keep this wrapper installed past KillHook, under a later one)
	local updateGadgetCallIn = gadgetHandler.UpdateGadgetCallIn
	oldUpdateGadgetCallIn = updateGadgetCallIn
	hookedUpdateGadgetCallIn = function(self, name, g)
		if hookset and self[name .. "List"] and type(g[name]) == "function" then
			AddHook(g, name)
		end
		return updateGadgetCallIn(self, name, g)
	end
	gadgetHandler.UpdateGadgetCallIn = hookedUpdateGadgetCallIn

	ProfilerEcho("hooked UpdateCallin")

	for _, receiver in pairs(gadgetHandler.luaMsgReceivers) do
		AddLuaMsgHook(receiver)
	end

	ProfilerEcho("hooked all Lua message receivers")

	local registerLuaMsg = gadgetHandler.RegisterLuaMsg
	oldRegisterLuaMsg = registerLuaMsg
	hookedRegisterLuaMsg = function(self, g, messageType, onMessage, authToken)
		registerLuaMsg(self, g, messageType, onMessage, authToken)
		local receiver = self.luaMsgReceivers[messageType .. (authToken or "")]
		if hookset and receiver then
			AddLuaMsgHook(receiver)
		end
	end
	gadgetHandler.RegisterLuaMsg = hookedRegisterLuaMsg

	ProfilerEcho("hooked RegisterLuaMsg")
end

function KillHook()
	if not hookset then
		return
	end

	ProfilerEcho("stop profiling (" .. (SendToUnsynced ~= nil and "synced" or "unsynced") .. ")")

	-- every gadget, not only the listed ones: a callin can be toggled off right now
	local gadgets = gadgetHandler.gadgets
	for i = 1, #gadgets do
		local g = gadgets[i]
		for j = 1, #cachedCallInsList do
			local callin = cachedCallInsList[j]
			local realFunc = listOfHooks[g[callin]]
			if realFunc then
				g[callin] = realFunc
			end
		end
	end

	ProfilerEcho("unhooked all callins")

	--// unhook the UpdateCallin function
	if gadgetHandler.UpdateGadgetCallIn == hookedUpdateGadgetCallIn then
		gadgetHandler.UpdateGadgetCallIn = oldUpdateGadgetCallIn
	end

	ProfilerEcho("unhooked UpdateCallin")

	for _, receiver in pairs(gadgetHandler.luaMsgReceivers) do
		receiver.onMessage = listOfHooks[receiver.onMessage] or receiver.onMessage
	end

	ProfilerEcho("unhooked all Lua message receivers")

	if gadgetHandler.RegisterLuaMsg == hookedRegisterLuaMsg then
		gadgetHandler.RegisterLuaMsg = oldRegisterLuaMsg
	end

	ProfilerEcho("unhooked RegisterLuaMsg")

	hookset = false
	inHook = false
end

--------------------------------------------------------------------------------
-- Other
--------------------------------------------------------------------------------
if gadgetHandler:IsSyncedCode() then
	--------------------------------------------------------------------------------
	-- Synced Setup
	--------------------------------------------------------------------------------

	local profilingPlayers = {} -- [playerID] = true

	local function isAuthorized(playerID)
		if Spring.IsCheatingEnabled() then
			return true
		end
		local playername = Spring.GetPlayerInfo(playerID, false)
		if Game.demoPlayName and not playername then
			return true -- a replay's viewer: synced code cannot see one
		end
		local accountID = BAR.Utilities.GetAccountID(playerID)
		local devhelpers = _G.permissions.devhelpers -- (singleplayer grants it)
		return devhelpers and (devhelpers[accountID] or (playername and devhelpers[playername]))
	end

	local function StopPlayer(playerID)
		if not profilingPlayers[playerID] then
			return
		end
		profilingPlayers[playerID] = nil
		SendToUnsynced("prf_profiling", playerID, false)
		if next(profilingPlayers) == nil then
			KillHook()
			gadgetHandler:RemoveGadgetCallIn("GameFrame", gadget)
		end
	end

	local function StartPlayer(playerID)
		if not isAuthorized(playerID) then
			Spring.SendMessageToPlayer(playerID, "You are not authorized to use the gadget profiler")
			return
		end
		profilingPlayers[playerID] = true
		SendToUnsynced("prf_profiling", playerID, true)
		StartHook()
		gadget.GameFrame = gadget.GameFrame_
		gadgetHandler:UpdateGadgetCallIn("GameFrame", gadget)

		for _ = 1, CALIBRATION_CALLS do
			hookPreRealFunction(CALIBRATION, "pass")
			hookPostRealFunction(CALIBRATION, "pass")
		end
	end

	-- synced code gets no PlayerRemoved
	function gadget:GameFrame_(n)
		if n % 30 ~= 0 then
			return
		end
		for playerID in pairs(profilingPlayers) do
			local _, active = Spring.GetPlayerInfo(playerID, false)
			if active == false then -- (nil for a replay's viewer)
				StopPlayer(playerID)
			end
		end
	end

	local function Profile(_, _, _, playerID)
		if profilingPlayers[playerID] then
			StopPlayer(playerID)
		else
			StartPlayer(playerID)
		end
		return false -- allow the unsynced chataction to execute too
	end

	local function KillProfiler(_, _, _, playerID)
		StopPlayer(playerID)
		return false
	end

	function gadget:Initialize()
		gadgetHandler.actionHandler.AddChatAction(gadget, "profile", Profile, " : starts the gadget profiler") -- first hook the synced callins, then the unsynced chataction (really) starts it
		gadgetHandler.actionHandler.AddChatAction(gadget, "kill_profiler", KillProfiler, " : kills the gadget profiler")
	end

	function gadget:Shutdown()
		-- (tells the unsynced half too: 'disablegadget' reaches only this one)
		for playerID in pairs(profilingPlayers) do
			StopPlayer(playerID)
		end
	end
else
	--------------------------------------------------------------------------------
	-- Unsynced Setup
	--------------------------------------------------------------------------------

	local running = false
	local profiling = false -- whether synced has this player down as profiling (it decides who may)

	-- Per-callin drill-down state (only populated for the gadget currently drilled into).
	-- Declared here, above Start/Kill, so every function captures the same upvalues.
	local selectedGadget = nil -- plain prefixed gname currently drilled into, or nil
	local selectedSynced = false -- which list (unsynced/synced) the selection came from
	local selectedCallinAvgs = {} -- { [cname] = { tLoad, sLoad } } smoothed, reset on selection
	local clickableRows = {} -- reused each frame: { {x1, y1, x2, y2, gname, synced}, ... }
	local clickableRowCount = 0 -- how many entries of clickableRows are valid this frame
	local columnReserve = 0 -- width reserved left of column 0 for the detail panel (0 when none)
	local detailColour = "\255\255\255\255"

	local startTickTimer

	-- LuaUI's window (Gadget Profiler FlowUI2), while it listens: each tick's figures go to it in place of being
	-- drawn here. It asks for its tick and for the gadget whose callins to smooth through config values.
	-- Starting asks LuaUI for that window when the game has it (its widget switched on), and draws nothing here
	-- while it comes up: this gadget's own list shows only without it (no FlowUI2, the widget unable to start) or
	-- when asked for ("/luarules profile text").
	local UI_STATS = "GadgetProfilerStats"
	local UI_WIDGET = "Gadget Profiler FlowUI2"
	local UI_WIDGET_FILE = "luaui/Widgets/dbg_gadget_profiler_flowui2.lua"
	local UI_WAIT = 1.5 -- seconds given to the window to start listening
	local uiWaitTimer = nil -- the window was asked for: at this time
	local ownList = false -- "/luarules profile text"
	local uiDetail = nil -- the gadget it has open, by its plain name (selectedSynced: which half)
	local syncedPass = 0 -- seconds passing one synced callin to unsynced costs (see CALIBRATION)
	local plainNames = {}

	-- whether the figures go to LuaUI's window; nil while it is waited for (nothing drawn)
	local function ToUI()
		if ownList then
			return false
		elseif Script.LuaUI(UI_STATS) then
			uiWaitTimer = nil
			return true
		elseif uiWaitTimer then
			if spDiffTimers(spGetTimer(), uiWaitTimer, nil, highres) < UI_WAIT then
				return nil
			end
			uiWaitTimer = nil
		end
		return false
	end

	-- a gadget's name without its prefix, colour codes and padding (a synced one's arrives from synced with them)
	local function PlainName(gname)
		local plain = plainNames[gname]
		if not plain then
			plain = gname2name[gname] or stringMatch(gname, "\255...([^\255]*)$") or gname
			plain = stringMatch(plain, "^(.-)%s*$")
			plainNames[gname] = plain
		end
		return plain
	end

	local function ReadUIDetail()
		local side, name = stringMatch(Spring.GetConfigString("profiler_gadget_detail", ""), "^([su]):(.+)$")
		local synced = side == "s"
		if name ~= uiDetail or (name and synced ~= selectedSynced) then
			uiDetail, selectedSynced = name, synced
			selectedGadget = nil
			selectedCallinAvgs = {} -- start a fresh smoothing window
		end
	end

	local function SetDrawCallin(drawCallin)
		-- when the profiler isn't running, the profiler gadget should have *no* draw callin
		gadget.DrawScreen = drawCallin
		gadgetHandler:UpdateGadgetCallIn("DrawScreen", gadget)
	end

	local function EnableMousePressCallin()
		-- only claim mouse clicks while the profiler is drawn (for the drill-down)
		rawset(gadget, "MousePress", gadget.MousePress_)
		rawset(gadget, "MouseRelease", gadget.MouseRelease_)
		gadgetHandler:UpdateGadgetCallIn("MousePress", gadget)
		gadgetHandler:UpdateGadgetCallIn("MouseRelease", gadget)
	end

	local function DisableMousePressCallin()
		-- If this gadget currently owns the mouse press sequence, release ownership
		-- before detaching MousePress so gadgetHandler won't call into stale owner state.
		if gadgetHandler.DisownMouse then
			gadgetHandler:DisownMouse()
		elseif gadgetHandler.mouseOwner == gadget then
			rawset(gadgetHandler, "mouseOwner", nil)
		end
		gadgetHandler:RemoveGadgetCallIn("MousePress", gadget)
		gadgetHandler:RemoveGadgetCallIn("MouseRelease", gadget)
	end

	-- (apart from the unsynced hooks' start: unsynced callins run inside synced ones)
	local syncedTimer, syncedSpace

	local function SyncedCallinStarted()
		if not profiling then
			return
		end
		syncedTimer = spGetTimer()
		_, _, syncedSpace, _ = spGetLuaMemUsage()
	end

	local function SyncedCallinFinished(_, gname, cname)
		if not profiling then
			return
		end
		RecordCall(callinStatsSYNCED, gname, cname, syncedTimer, syncedSpace)
	end

	local function Start(optName, line, words, pID, _)
		if profiling and not running and pID == Spring.GetLocalPlayerID() then
			running = true

			-- "/luarules profile [seconds] [text]"
			ownList = false
			for _, word in ipairs(words or {}) do
				tick = tonumber(word) or tick
				ownList = ownList or word == "text"
			end
			uiWaitTimer = nil
			if not ownList and not Script.LuaUI(UI_STATS) and VFS.FileExists(UI_WIDGET_FILE) then
				Spring.SendCommands("luaui enablewidget " .. UI_WIDGET)
				uiWaitTimer = spGetTimer()
			end

			if highres and true then -- this tests the timers for correctness
				local starttime = Spring.GetTimer()
				local starttimeus = Spring.GetTimerMicros()
				local j = 0
				for i = 1, 1000000 do
					j = j + 1
				end

				local endtime = Spring.GetTimer()
				local endtimeus = Spring.GetTimerMicros()

				ProfilerEcho("GetTimer secs", Spring.DiffTimers(endtime, starttime, nil))
				ProfilerEcho("GetTimer msecs", Spring.DiffTimers(endtime, starttime, true))
				ProfilerEcho("GetTimerMicros secs", Spring.DiffTimers(endtimeus, starttimeus, nil, true))
				ProfilerEcho("GetTimerMicros msecs", Spring.DiffTimers(endtimeus, starttimeus, true, true))
			end

			StartHook() -- the unsynced one!
			startTickTimer = spGetTimer()

			SetDrawCallin(gadget.DrawScreen_)
			EnableMousePressCallin()

			ProfilerEcho("luarules profiler started (player " .. pID .. ")")
		end
	end

	local function Kill()
		if running then
			running = false

			ProfilerEcho("Killing...")
			gadgetHandler:RemoveGadgetCallIn("DrawScreen", gadget)
			DisableMousePressCallin()
			KillHook()

			selectedGadget = nil
			selectedCallinAvgs = {}

			startTickTimer = nil

			if Script.LuaUI(UI_STATS) then
				Script.LuaUI.GadgetProfilerStats(false) -- stopped
			end

			ProfilerEcho("luarules profiler killed")
		end
	end

	local function ProfilingChanged(_, playerID, nowProfiling)
		if playerID == Spring.GetLocalPlayerID() then
			profiling = nowProfiling
			if not nowProfiling then
				Kill()
			end
		end
	end

	function gadget:Initialize()
		gadgetHandler.actionHandler.AddChatAction(gadget, "profile", Start)

		gadgetHandler.actionHandler.AddSyncAction(gadget, "prf_profiling", ProfilingChanged) -- internal, not meant to be called by user
		gadgetHandler.actionHandler.AddSyncAction(gadget, "prf_started_from_synced", SyncedCallinStarted) -- internal, not meant to be called by user
		gadgetHandler.actionHandler.AddSyncAction(gadget, "prf_finished_from_synced", SyncedCallinFinished) -- internal, not meant to be called by user
	end

	function gadget:Shutdown()
		Kill()
	end

	--------------------------------------------------------------------------------
	-- Data
	--------------------------------------------------------------------------------

	local timeLoadAverages = {}
	local spaceLoadAverages = {}
	local redStrength = {}
	local timeLoadAveragesSYNCED = {}
	local spaceLoadAveragesSYNCED = {}
	local redStrengthSYNCED = {}

	local luarulesMemory, _, globalMemory, _, unsyncedMemory, _, syncedMemory, _ = spGetLuaMemUsage()

	local exp = math.exp

	local function CalcLoad(old_load, new_load, t)
		if t and t > 0 then
			local exptick = exp(-tick / t)
			return old_load * exptick + new_load * (1 - exptick)
		else
			return new_load
		end
	end

	local allOverTimeSec = 0 -- currently unused

	--------------------------------------------------------------------------------
	-- Presentation
	--------------------------------------------------------------------------------

	local avgTLoads = {}
	local avgTLoadsSYNCED = {}

	local sortedList = {}
	local sortedListSYNCED = {}
	local function SortFunc(a, b)
		return a.avgTLoad > b.avgTLoad
		--return a.plainname < b.plainname
	end

	local minPerc = 0.0005 -- above this value, we fade in how red we mark a widget (/gadget)
	local maxPerc = 0.002 -- above this value, we mark a widget as red
	local minSpace = 10 -- Kb
	local maxSpace = 100

	local title_colour = "\255\160\255\160"
	local totals_colour = "\255\200\200\255"

	-- Cache color char conversion
	local colorCharCache = {}
	local function ColorChar(color)
		local key = mathFloor(color * 255)
		if not colorCharCache[key] then
			colorCharCache[key] = stringChar(key)
		end
		return colorCharCache[key]
	end

	local function ColourString(R, G, B)
		return "\255" .. ColorChar(R) .. ColorChar(G) .. ColorChar(B)
	end

	-- Precompute constants
	local colorScaleFactor = (255 - 64) / 255
	local percRange = maxPerc - minPerc
	local spaceRange = maxSpace - minSpace

	function GetRedColourStrings(tTime, sLoad, name, redStr, deltaTime)
		local u = mathExp(-deltaTime / 5) --magic colour changing rate
		local oneMinusU = 1 - u

		-- Clamp tTime
		if tTime > maxPerc then
			tTime = maxPerc
		elseif tTime < minPerc then
			tTime = minPerc
		end

		-- time
		local new_r = (tTime - minPerc) / percRange
		local timeKey = name .. "_time"
		redStr[timeKey] = redStr[timeKey] or 0
		redStr[timeKey] = u * redStr[timeKey] + oneMinusU * new_r
		local timeRedStrength = redStr[timeKey]
		local colorFactor = 1 - timeRedStrength * colorScaleFactor
		local r, g, b = 1, colorFactor, colorFactor
		local timeColourString = ColourString(r, g, b)

		-- space
		new_r = (sLoad - minSpace) / spaceRange
		if new_r > 1 then
			new_r = 1
		elseif new_r < 0 then
			new_r = 0
		end

		local spaceKey = name .. "_space"
		redStr[spaceKey] = redStr[spaceKey] or 0
		redStr[spaceKey] = u * redStr[spaceKey] + oneMinusU * new_r
		local spaceColorFactor = 1 - redStr[spaceKey] * colorScaleFactor
		local spaceColourString = ColourString(r, spaceColorFactor, spaceColorFactor)
		return timeColourString, spaceColourString
	end

	-- `out` (LuaUI's window listening): every gadget's figures appended to its parallel arrays
	local function ProcessCallinStats(stats, timeLoadAvgs, spaceloadAvgs, redStr, deltaTime, isSynced, out)
		local avgTLoad = isSynced and avgTLoadsSYNCED or avgTLoads
		local allOverTime = 0
		local allOverSpace = 0
		local n = 1

		local sorted = {}

		-- Only smooth the per-callin breakdown for the gadget being drilled into,
		-- and only in the list (unsynced/synced) it was selected from.
		local captureThisList = (selectedGadget or uiDetail) and (isSynced == selectedSynced)

		local averageTime = Spring.GetConfigFloat("profiler_averagetime", 2)
		local sortByLoad = Spring.GetConfigInt("profiler_sort_by_load", 1) == 1

		-- the synced callins' passing cost, measured when it started; taken off each of their calls below
		local pass = 0
		if isSynced then
			local measured = stats[CALIBRATION] and stats[CALIBRATION].pass
			if measured then
				if measured[5] > 0 then
					syncedPass = measured[1] / measured[5]
				end
				stats[CALIBRATION] = nil
			end
			pass = syncedPass
		end

		-- Cache FPS and frame calculation
		local frames = mathMin(1 / tick, mathMax(1, Spring.GetFPS())) * retainSortTime -- (0 fps: a division by 0)
		local framesMinusOne = frames - 1

		for gname, callins in pairs(stats) do
			local t = 0 -- would call it time, but protected
			local cmax_t = 0
			local cmaxname_t = "-"
			local space = 0
			local cmax_space = 0
			local cmaxname_space = "-"

			local captureGadget = captureThisList
				and (gname == selectedGadget or (uiDetail ~= nil and PlainName(gname) == uiDetail))

			for cname, c in pairs(callins) do
				local c1, c2, c3, c4, calls = c[1], c[2], c[3], c[4], c[5] or 0
				c[5] = 0
				if pass > 0 then
					c1 = mathMax(0, c1 - calls * pass)
				end
				t = t + c1
				if c2 > cmax_t then
					cmax_t = c2
					cmaxname_t = cname
				end
				c[1] = 0

				space = space + c3
				if c4 > cmax_space then
					cmax_space = c4
					cmaxname_space = cname
				end
				c[3] = 0

				if captureGadget then
					local relT = 100 * c1 / deltaTime
					local relS = c3 / deltaTime
					local relC = calls / deltaTime -- calls a second
					local prev = selectedCallinAvgs[cname]
					if prev then
						prev[1] = CalcLoad(prev[1], relT, averageTime)
						prev[2] = CalcLoad(prev[2], relS, averageTime)
						prev[3] = CalcLoad(prev[3] or relC, relC, averageTime)
					else
						selectedCallinAvgs[cname] = { relT, relS, relC }
					end
				end
			end

			local relTime = 100 * t / deltaTime
			timeLoadAvgs[gname] = CalcLoad(timeLoadAvgs[gname] or relTime, relTime, averageTime)

			local relSpace = space / deltaTime
			spaceloadAvgs[gname] = CalcLoad(spaceloadAvgs[gname] or relSpace, relSpace, averageTime)

			allOverTimeSec = allOverTimeSec + t

			local tLoad = timeLoadAvgs[gname]
			local sLoad = spaceloadAvgs[gname]
			local tTime = t / deltaTime

			if not avgTLoad[gname] then
				avgTLoad[gname] = tLoad * 0.7
			end
			avgTLoad[gname] = ((avgTLoad[gname] * framesMinusOne) + tLoad) / frames
			if out then
				local i = out.n + 1
				out.n = i
				out.names[i], out.load[i], out.space[i] = PlainName(gname), tLoad, sLoad
				out.share[i], out.heavy[i] = tTime, cmaxname_t
			end
			local tColourString, sColourString = GetRedColourStrings(tTime, sLoad, gname, redStr, deltaTime)
			if avgTLoad[gname] >= 0.02 or sLoad >= 2 then -- only show heavy ones
				sorted[n] = {
					name = gname2name[gname] or gname,
					plainname = gname,
					fullname = gname .. " \255\200\200\200(" .. cmaxname_t .. "," .. cmaxname_space .. ")",
					tLoad = tLoad,
					sLoad = sLoad,
					tTime = tTime,
					tColourString = tColourString,
					sColourString = sColourString,
					avgTLoad = avgTLoad[gname],
				}
				n = n + 1
			end
			allOverTime = allOverTime + tLoad
			allOverSpace = allOverSpace + sLoad
		end
		if sortByLoad then
			tableSort(sorted, SortFunc)
		else
			tableSort(sorted, function(a, b)
				return a.name < b.name
			end)
		end

		sorted.allOverTime = allOverTime
		sorted.allOverSpace = allOverSpace

		return sorted
	end

	--------------------------------------------------------------------------------
	-- Layout
	--------------------------------------------------------------------------------

	-- Layout constants. Defaults are provided here, and updated by gadget:ViewResize() directly after it is defined.
	-- These initial values should never be used to perform an actual layout, and are just provided as examples.
	local viewWidth, viewHeight = gl.GetViewSizes()
	local fontSize = 11
	local lineSpace = 13

	local dataColWidth = 15
	local nameColWidth = 55
	local colWidth = 200
	local maxLines = 20

	-- initial coord for writing
	local initialY
	local initialX

	function gadget:ViewResize(vsx, vsy)
		viewWidth, viewHeight = gl.GetViewSizes()

		fontSize = mathMax(11, mathFloor(11 * viewWidth / 1920))
		lineSpace = fontSize + 2

		dataColWidth = fontSize * 5
		nameColWidth = fontSize * 15

		colWidth = dataColWidth * 3 + nameColWidth * 2

		initialX = viewWidth - colWidth
		initialY = viewHeight * 0.77

		maxLines = mathMax(20, mathFloor(initialY / lineSpace) - 3)
	end
	gadget:ViewResize(viewWidth, viewHeight)

	--------------------------------------------------------------------------------
	-- Drawing helpers
	--------------------------------------------------------------------------------

	-- Initialised to 0 at the start of gadget:DrawScreen_
	local currentLineIndex
	-- Initialised to 0 at the start of gadget:DrawScreen_
	local currentColumnIndex

	local function RequireSpace(requiredLines)
		if currentLineIndex + requiredLines > maxLines then
			currentColumnIndex = currentColumnIndex + 1
			currentLineIndex = 0
		end
	end

	-- Horizontal offset of the current column. When a gadget is drilled into, a
	-- band is reserved immediately left of column 0 for the detail panel, so every
	-- overflow column (index >= 1) is pushed further left to clear it.
	local function ColumnShift()
		return currentColumnIndex * colWidth + (currentColumnIndex >= 1 and columnReserve or 0)
	end

	local function Text(color, string, dataColIndex)
		gl.Text(
			color .. string,
			initialX + dataColWidth * dataColIndex - ColumnShift(),
			initialY - lineSpace * currentLineIndex,
			fontSize,
			"no"
		)
	end

	-- Helper function to render percentage with dimmed leading zeros
	local function DrawPercentWithDimmedZeros(colorString, value, x, y, fontSize, decimalPlaces)
		local formatStr = "%." .. (decimalPlaces or 3) .. "f%%"
		local formatted = stringFormat(formatStr, value)
		local leadingPart, significantPart = stringMatch(formatted, "^(0%.0*)(.+)$")

		if leadingPart then
			-- Has leading zeros - render them dimmed
			gl.Text(colorString .. "\255\150\150\150" .. leadingPart, x, y, fontSize, "no")
			local leadingWidth = gl.GetTextWidth(leadingPart) * fontSize
			gl.Text(colorString .. significantPart, x + leadingWidth, y, fontSize, "no")
		else
			-- No leading zeros - render normally
			gl.Text(colorString .. formatted, x, y, fontSize, "no")
		end
	end

	-- Helper function to render memory allocation with dimmed leading zeros and right-alignment
	local function DrawMemoryWithDimmedZeros(colorString, value, x, y, fontSize, decimalPlaces, suffix)
		local formatStr = "%." .. (decimalPlaces or 1) .. "f"
		local formatted = stringFormat(formatStr, value)
		local fullText = formatted .. suffix

		-- Calculate total width for right alignment with left padding
		local totalWidth = gl.GetTextWidth(fullText) * fontSize
		local rightAlignedX = x + (dataColWidth * 0.75) - totalWidth -- Adjust to 75% to add more spacing

		-- Check if value is 0.0 (all zeros)
		if tonumber(formatted) == 0 then
			-- Render entire "0.0" dimmed and right-aligned
			gl.Text(colorString .. "\255\150\150\150" .. fullText, rightAlignedX, y, fontSize, "no")
		else
			local leadingPart, significantPart = stringMatch(formatted, "^(0%.0*)(.+)$")
			if leadingPart then
				-- Has leading zeros - render them dimmed and right-aligned
				gl.Text(colorString .. "\255\150\150\150" .. leadingPart, rightAlignedX, y, fontSize, "no")
				local leadingWidth = gl.GetTextWidth(leadingPart) * fontSize
				gl.Text(colorString .. significantPart .. suffix, rightAlignedX + leadingWidth, y, fontSize, "no")
			else
				-- No leading zeros - render normally and right-aligned
				gl.Text(colorString .. fullText, rightAlignedX, y, fontSize, "no")
			end
		end
	end

	-- Spacing above indicates the number of blank lines left. spacingAbove = 0 will still result in a line break.
	local function Line(spacingAbove, color, col1String, col2String, col3String, color2, color3, gadgetName)
		local advance = 1 + spacingAbove
		RequireSpace(advance)
		currentLineIndex = currentLineIndex + advance

		-- Draw tinted background and colored square for gadget line
		if gadgetName then
			local gadgetColor = gadgetNameColors[gadgetName]
			if gadgetColor then
				local x = initialX - ColumnShift()
				local textY = initialY - lineSpace * currentLineIndex

				-- Draw opaque colored square on the left
				gl.Color(gadgetColor[1], gadgetColor[2], gadgetColor[3], 1.0)
				gl.Rect(x - 12, textY - 3, x - 5, textY + fontSize - 3)

				-- Draw subtle tinted background across the whole line
				gl.Color(gadgetColor[1], gadgetColor[2], gadgetColor[3], 0.25)
				gl.Rect(x - 5, textY - 3, x + colWidth - 15, textY + fontSize - 3)

				gl.Color(1, 1, 1, 1) -- Reset color
			end
		end

		if col1String then
			Text(color, col1String, 0)
		end
		if col2String then
			Text(color2 or color, col2String, 1)
		end
		if col3String then
			Text(color3 or color, col3String, 2)
		end
	end

	local function NewSection(title)
		RequireSpace(15)
		if currentLineIndex ~= 0 then
			currentLineIndex = currentLineIndex + 3
		end
		Text(title_colour, title, 2)
		currentLineIndex = currentLineIndex + 1
	end

	-- Cache format strings
	local noDataColor = "\255\200\200\200"

	local function DrawSortedList(list, name, isSynced)
		NewSection(name)

		local listLen = #list
		if listLen == 0 then
			Line(0, noDataColor, nil, nil, "No data!")
			return
		end

		for i = 1, listLen do
			local v = list[i]
			local gname = v.fullname
			local tLoad = v.tLoad
			local sLoad = v.sLoad
			local tColour = v.tColourString
			local sColour = v.sColourString

			-- Draw line with background and dimmed zeros
			RequireSpace(1)
			currentLineIndex = currentLineIndex + 1

			local x = initialX - ColumnShift()
			local textY = initialY - lineSpace * currentLineIndex

			-- Draw tinted background and colored square for gadget line
			local gadgetColor = gadgetNameColors[v.name]
			if not gadgetColor then
				-- no unsynced half: take the colour from its coloured name
				local r, g, b = stringByte(stringMatch(v.plainname, "\255(...)[^\255]*$"), 1, 3)
				gadgetColor = { r / 255, g / 255, b / 255 }
				gadgetNameColors[v.name] = gadgetColor
			end

			if gadgetColor then
				-- Draw opaque colored square on the left
				gl.Color(gadgetColor[1], gadgetColor[2], gadgetColor[3], 1.0)
				gl.Rect(x - 12, textY - 3, x - 5, textY + fontSize - 3)

				-- Draw subtle tinted background across the whole line
				gl.Color(gadgetColor[1], gadgetColor[2], gadgetColor[3], 0.25)
				gl.Rect(x - 5, textY - 3, x + colWidth - 15, textY + fontSize - 3)

				gl.Color(1, 1, 1, 1) -- Reset color
			end

			-- Highlight the row that is currently drilled into
			if v.plainname == selectedGadget and isSynced == selectedSynced then
				gl.Color(1, 1, 1, 0.18)
				gl.Rect(x - 12, textY - 3, x + colWidth - 15, textY + fontSize - 3)
				gl.Color(1, 1, 1, 1)
			end

			-- Record click target so MousePress can map a click back to this gadget.
			-- Reuse the row tables across frames to avoid per-frame GC churn.
			clickableRowCount = clickableRowCount + 1
			local r = clickableRows[clickableRowCount]
			if not r then
				r = {}
				clickableRows[clickableRowCount] = r
			end
			r[1], r[2], r[3], r[4], r[5], r[6] =
				x - 12, textY - 3, x + colWidth - 15, textY + fontSize - 3, v.plainname, isSynced

			-- Draw percentage with dimmed zeros
			DrawPercentWithDimmedZeros(tColour, tLoad, x + dataColWidth * 0, textY, fontSize, 3)

			-- Draw memory with dimmed zeros
			DrawMemoryWithDimmedZeros(sColour, sLoad, x + dataColWidth * 1, textY, fontSize, 1, "kB/s")

			-- Draw gadget name
			Text(tColour, gname, 2)
		end

		RequireSpace(1)
		currentLineIndex = currentLineIndex + 1

		-- Draw totals with dimmed zeros
		DrawPercentWithDimmedZeros(
			totals_colour,
			list.allOverTime,
			initialX + dataColWidth * 0 - ColumnShift(),
			initialY - lineSpace * currentLineIndex,
			fontSize,
			3
		)

		DrawMemoryWithDimmedZeros(
			totals_colour,
			list.allOverSpace,
			initialX + dataColWidth * 1 - ColumnShift(),
			initialY - lineSpace * currentLineIndex,
			fontSize,
			1,
			"kB/s"
		)

		Text(totals_colour, "totals (" .. stringLower(name) .. ")", 2)
	end

	-- Drill-down view: every callin of the selected gadget, sorted by cpu time.
	-- Absolutely positioned (outside the column flow) in the band reserved to the
	-- left of column 0 by columnReserve.
	local function DrawDetailPanel(x, y, panelWidth)
		local avgs = selectedCallinAvgs

		-- Hide a callin only when BOTH its cpu and alloc rate are negligible; hidden
		-- callins still count towards the total so it stays accurate.
		local minCallinPerc = 0.003 -- % of running time
		local minCallinKB = 0.1 -- kB/s allocated

		local list = {}
		local hidden = 0
		local total_t, total_s = 0, 0
		for cname, a in pairs(avgs) do
			total_t = total_t + a[1]
			total_s = total_s + a[2]
			if a[1] >= minCallinPerc or a[2] >= minCallinKB then
				list[#list + 1] = { name = cname, tLoad = a[1], sLoad = a[2] }
			else
				hidden = hidden + 1
			end
		end
		tableSort(list, function(a, b)
			return a.tLoad > b.tLoad
		end)

		local colW = fontSize * 8 -- one column width, wide enough for "9999.9 kB/s"
		local timeColX = x
		local allocsColX = x + colW
		local callinColX = x + colW * 2
		local panelRight = x + panelWidth

		-- Fixed lines: title, blank, header, total, blank, close-hint (+ optional hidden line)
		local lineCount = #list + 6 + (hidden > 0 and 1 or 0)

		-- translucent backdrop (drawn first so the text lands on top of it)
		gl.Color(0, 0, 0, 0.55)
		gl.Rect(x - 10, y - lineSpace * lineCount - 3, panelRight, y + lineSpace)
		gl.Color(1, 1, 1, 1)

		-- Line cursor: returns the current line's y, then advances past it plus any trailing blanks.
		local cy = y
		local function line(blanks)
			local ly = cy
			cy = cy - lineSpace * (1 + (blanks or 0))
			return ly
		end

		local label = (selectedSynced and "\255\200\200\255[synced] " .. detailColour or "")
			.. (gname2name[selectedGadget] or selectedGadget)
		gl.Text(title_colour .. "CALLIN BREAKDOWN  " .. detailColour .. label, x, line(1), fontSize, "no")

		local hy = line()
		gl.Text(totals_colour .. "time", timeColX, hy, fontSize, "no")
		gl.Text(totals_colour .. "allocs", allocsColX, hy, fontSize, "no")
		gl.Text(totals_colour .. "callin", callinColX, hy, fontSize, "no")

		for i = 1, #list do
			local v = list[i]
			local ry = line()
			DrawPercentWithDimmedZeros(detailColour, v.tLoad, timeColX, ry, fontSize, 3)
			DrawMemoryWithDimmedZeros(detailColour, v.sLoad, allocsColX, ry, fontSize, 1, "kB/s")
			gl.Text(detailColour .. v.name, callinColX, ry, fontSize, "no")
		end

		local ty = line()
		DrawPercentWithDimmedZeros(totals_colour, total_t, timeColX, ty, fontSize, 2)
		DrawMemoryWithDimmedZeros(totals_colour, total_s, allocsColX, ty, fontSize, 0, "kB/s")
		gl.Text(totals_colour .. "total", callinColX, ty, fontSize, "no")

		if hidden > 0 then
			gl.Text(
				totals_colour .. "\255\140\140\140" .. stringFormat("(%d negligible callins hidden)", hidden),
				x,
				line(),
				fontSize,
				"no"
			)
		end

		line() -- blank separator before the close hint
		gl.Text(title_colour .. "click the gadget again to close", x, line(), fontSize, "no")
	end

	--------------------------------------------------------------------------------
	-- Drawing
	--------------------------------------------------------------------------------

	function gadget:DrawScreen_()
		if not running then
			return
		end

		inHook = false -- (never drawn from inside a hook: left behind by a callin that raised an error)

		if not next(callinStats) and not next(callinStatsSYNCED) then
			ProfilerEcho("no data in profiler!")
			return
		end

		local toUI = ToUI()
		if toUI == nil then
			return
		elseif toUI then
			local wanted = Spring.GetConfigFloat("profiler_gadget_tick", 0)
			if wanted > 0 then
				tick = wanted
			end
		end

		local deltaTime = spDiffTimers(spGetTimer(), startTickTimer, nil, highres)

		if deltaTime >= tick then
			startTickTimer = spGetTimer()

			local out
			if toUI then
				ReadUIDetail()
				out = { n = 0, names = {}, load = {}, space = {}, share = {}, heavy = {} }
			end

			sortedList =
				ProcessCallinStats(callinStats, timeLoadAverages, spaceLoadAverages, redStrength, deltaTime, false, out)
			local unsyncedCount = out and out.n
			sortedListSYNCED = ProcessCallinStats(
				callinStatsSYNCED,
				timeLoadAveragesSYNCED,
				spaceLoadAveragesSYNCED,
				redStrengthSYNCED,
				deltaTime,
				true,
				out
			)

			luarulesMemory, _, globalMemory, _, unsyncedMemory, _, syncedMemory, _ = spGetLuaMemUsage()

			if out then
				-- parallel arrays (cross-state calls copy their arguments; arrays copy cheapest): the unsynced
				-- gadgets first, then the synced; the open gadget's callins
				local callins, callinTime, callinSpace, callinCalls = {}, {}, {}, {}
				if uiDetail then
					local c = 0
					for cname, avg in pairs(selectedCallinAvgs) do
						c = c + 1
						callins[c], callinTime[c], callinSpace[c], callinCalls[c] = cname, avg[1], avg[2], avg[3] or 0
					end
				end
				Script.LuaUI.GadgetProfilerStats(
					out.names,
					unsyncedCount,
					out.load,
					out.space,
					out.share,
					out.heavy,
					deltaTime,
					tick,
					luarulesMemory,
					globalMemory,
					unsyncedMemory,
					syncedMemory,
					callins,
					callinTime,
					callinSpace,
					callinCalls,
					syncedPass
				)
			end
		end

		if toUI then
			clickableRowCount = 0 -- (nothing drawn here: nothing to click)
			return
		end

		currentLineIndex = 0
		currentColumnIndex = 0

		clickableRowCount = 0 -- refilled below so MousePress hit-testing matches what is on screen

		-- When a gadget is drilled into, reserve a band immediately left of column 0
		-- for the detail panel; overflow columns then wrap to the left of it.
		local panelGap = fontSize * 2 -- gutter between the panel and column 0
		local panelWidth = mathMin(colWidth - panelGap, fontSize * 30)
		columnReserve = selectedGadget and (panelWidth + panelGap) or 0

		gl.Color(1, 1, 1, 1)
		gl.BeginText()

		DrawSortedList(sortedList, "UNSYNCED", false)
		DrawSortedList(sortedListSYNCED, "SYNCED", true)

		if selectedGadget then
			-- Fixed slot in the reserved band, just left of column 0.
			DrawDetailPanel(initialX - panelGap - panelWidth, initialY, panelWidth)
		end

		NewSection("ALL")

		-- Cache combined totals
		local totalTime = (sortedList.allOverTime or 0) + (sortedListSYNCED.allOverTime or 0)
		local totalSpace = (sortedList.allOverSpace or 0) + (sortedListSYNCED.allOverSpace or 0)

		Line(
			0,
			totals_colour,
			nil,
			stringFormat("%.1f%%", totalTime),
			"total percentage of running time spent in luarules callins"
		)

		Line(
			0,
			totals_colour,
			nil,
			stringFormat("%.0f", totalSpace) .. "kB/s",
			"total rate of mem allocation by luarules callins"
		)

		-- Cache memory calculations
		local globalMemMB = globalMemory / 1000
		local luarulesPercent = 100 * luarulesMemory / globalMemory
		local unsyncedPercent = 100 * unsyncedMemory / globalMemory
		local syncedPercent = 100 * syncedMemory / globalMemory

		Line(1, title_colour, "total lua memory usage is " .. stringFormat("%.0f", globalMemMB) .. "MB, of which:")

		Line(1, totals_colour, nil, stringFormat("%.0f", luarulesPercent) .. "% is from unsynced luarules")
		Line(
			0,
			totals_colour,
			nil,
			stringFormat("%.0f", unsyncedPercent) .. "% is from unsynced states (luarules+luagaia+luaui)"
		)
		Line(0, totals_colour, nil, stringFormat("%.0f", syncedPercent) .. "% is from synced states (luarules+luagaia)")

		Line(1, title_colour, "All data excludes load from garbage collection & executing GL calls")
		Line(0, title_colour, "Callins in brackets are heaviest per gadget for (time,allocs)")
		Line(0, title_colour, "Click a gadget to break it down per-callin")

		Line(1, title_colour, "Tick time: " .. tick .. "s")
		Line(0, title_colour, "Smoothing time: " .. Spring.GetConfigFloat("profiler_averagetime", 2) .. "s")

		gl.EndText()
	end

	-- Click a gadget row to drill into its per-callin breakdown; click it again to close.
	-- Only attached while the profiler is running (see SetMousePressCallin).
	function gadget:MousePress_(mx, my, button)
		if not running or button ~= 1 or clickableRowCount == 0 then
			return false
		end
		for i = 1, clickableRowCount do
			local r = clickableRows[i]
			if mx >= r[1] and mx <= r[3] and my >= r[2] and my <= r[4] then
				if selectedGadget == r[5] and selectedSynced == r[6] then
					selectedGadget = nil
				else
					selectedGadget = r[5]
					selectedSynced = r[6]
					selectedCallinAvgs = {} -- start a fresh smoothing window
				end
				return true -- consume the click so it doesn't fall through to the map
			end
		end
		return false
	end

	function gadget:MouseRelease_()
		if gadgetHandler.DisownMouse then
			gadgetHandler:DisownMouse()
		elseif gadgetHandler.mouseOwner == gadget then
			rawset(gadgetHandler, "mouseOwner", nil)
		end
		return false
	end
end

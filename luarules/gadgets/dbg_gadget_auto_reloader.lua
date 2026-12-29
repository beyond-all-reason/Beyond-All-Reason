-- a replay re-runs the recorded scan requests, and reloading synced gadgets mid-replay breaks it
if not BAR.Utilities.IsDevMode() or Game.demoPlayName then
	return
end

-- GetConfigInt is unsynced only; the synced half scans when any player's unsynced half asks, so it stays
-- in every client's gadget list and the config only stops this client from asking
if not gadgetHandler:IsSyncedCode() and Spring.GetConfigInt("GadgetAutoReloader", 1) == 0 then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Gadget Auto Reloader",
		desc = "Reloads all gadgets that have changed after the mouse returned to the game window, including gadgets whose included files changed",
		author = "Beherith, Floris",
		date = "2026.04.01",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
		handler = true,
	}
end

local SELF_NAME = "Gadget Auto Reloader"
local SCAN_MSG = "gadgetAutoReloader:scan"

local spEcho = Spring.Echo

local gadgetContents = {}
local gadgetFileNames = {}
local failedGadgets = {}
local gadgetDependents = {} -- gadgetName -> {dependentName1, dependentName2, ...}
local includeFiles = {} ---@type table[] { path, mode, contents, includes = { includeFile, ... }, broken }
local includeFilesByKey = {} -- read mode .. lowercased path -> includeFile
local gadgetIncludes = {} -- gadgetName -> the includeFiles its own file names
local staleGadgets = {} -- gadgetName -> path of the changed file it still has to be reloaded for
local unloadedByReload = {} -- gadgetName -> true when it did not come back from its last reload

-- each mode is what the call itself reads with: init.lua sets the first two, gadgets.lua the last
local includeCalls = {
	{ name = "VFS.Include", extension = "", mode = VFS.ZIP },
	{ name = "require", extension = ".lua", mode = VFS.ZIP },
	{ name = "include", extension = "", mode = Spring.IsDevLuaEnabled() and VFS.RAW_FIRST or VFS.ZIP_ONLY },
}

-- an edit here would reload "Mission API loader" without its trigger gadget and wipe a running mission's GG.MissionAPI
local unfollowedPrefixes = { "luarules/mission_api/" }

local COMMENT_LOOKBACK = 200 -- characters; some files have huge lines, and copying one for every call in it is slow

local function IsIncludeCall(source, pos)
	local lineStart = source:sub(math.max(1, pos - COMMENT_LOOKBACK), pos - 1):match("[^\n]*$")
	return not lineStart:find("--", 1, true) and not lineStart:find("[%w_]$")
end

local FindIncludes

-- returns nil for a file that is not followed or cannot be read
local function GetIncludeFile(path, mode)
	local lowerPath = path:lower()
	for _, prefix in ipairs(unfollowedPrefixes) do
		if lowerPath:sub(1, #prefix) == prefix then
			return nil
		end
	end
	local key = mode .. lowerPath
	local file = includeFilesByKey[key]
	if not file then
		local contents = VFS.LoadFile(path, mode)
		if not contents then
			return nil
		end
		file = { path = path, mode = mode, contents = contents, includes = {} }
		includeFiles[#includeFiles + 1] = file
		includeFilesByKey[key] = file -- before following its includes, which may lead back here
		file.includes = FindIncludes(contents)
	end
	return file
end

-- only paths written as one string literal can be followed; the IconGenerator's own include() starts with a folder
function FindIncludes(source)
	local includes = {}
	for _, call in ipairs(includeCalls) do
		local pos, callEnd = source:find(call.name, 1, true)
		while pos do
			local _, path = source:match("^%s*%(%s*([\"'])([^\"'\n]*[^\"'\n/])%1%s*[,)]", callEnd + 1)
			if path and IsIncludeCall(source, pos) then
				includes[#includes + 1] = GetIncludeFile(path .. call.extension, call.mode)
			end
			pos, callEnd = source:find(call.name, callEnd + 1, true)
		end
	end
	return includes
end

local function CollectIncludes(includes, collected)
	for _, file in ipairs(includes) do
		if not collected[file] then
			collected[file] = true
			CollectIncludes(file.includes, collected)
		end
	end
	return collected
end

local function SetContents(gadgetName, contents)
	gadgetContents[gadgetName] = contents
	gadgetIncludes[gadgetName] = FindIncludes(contents)
end

-- at Initialize the gadgets sorted after this one are loaded but not inserted yet; reading their
-- ~170 files on the first scan instead cost ~15 ms in one Update
local function CacheContents()
	for name, ki in pairs(gadgetHandler.knownGadgets) do
		if ki.active and name ~= SELF_NAME and not gadgetContents[name] then
			SetContents(name, VFS.LoadFile(ki.filename))
		end
	end
end

local function CacheGadgets()
	for _, g in pairs(gadgetHandler.gadgets) do
		local ghInfo = g.ghInfo
		local name = ghInfo.name
		if name ~= SELF_NAME then
			gadgetFileNames[name] = ghInfo.filename
			if g.GetInfo then
				local info = g:GetInfo()
				if info.dependents then
					gadgetDependents[name] = info.dependents
				end
			end
		end
	end
end

local pendingReHook = {}

local function ReHookProfiler(gadgetName)
	local g = gadgetHandler:FindGadget(gadgetName)
	unloadedByReload[gadgetName] = not g or nil
	if not g then
		return
	end
	for key, value in pairs(gadgetHandler) do
		if type(value) == "table" then
			local i = string.find(key, "List", 1, true)
			if i then
				local callinName = string.sub(key, 1, i - 1)
				if type(g[callinName]) == "function" then
					gadgetHandler:UpdateGadgetCallIn(callinName, g)
				end
			end
		end
	end
end

local function ReloadGadget(gadgetName, label)
	spEcho("Reloading gadget (" .. label .. "): " .. gadgetName)
	gadgetHandler:DisableGadget(gadgetName)
	gadgetHandler:EnableGadget(gadgetName)
	pendingReHook[gadgetName] = true
end

local function CheckIncludeForChanges(file)
	local newContents = VFS.LoadFile(file.path, file.mode)
	if not newContents or newContents == file.contents then
		return
	end
	file.contents = newContents
	file.includes = FindIncludes(newContents)
	local chunk, err = loadstring(newContents, file.path)
	file.broken = chunk == nil
	if file.broken then
		spEcho("Failed to load: " .. file.path .. "  (" .. err .. ")")
		return
	end
	for gadgetName, includes in pairs(gadgetIncludes) do
		if CollectIncludes(includes, {})[file] then
			staleGadgets[gadgetName] = staleGadgets[gadgetName] or file.path
		end
	end
end

local function HasBrokenInclude(gadgetName)
	for file in pairs(CollectIncludes(gadgetIncludes[gadgetName], {})) do
		if file.broken then
			return true
		end
	end
	return false
end

local function CheckForChanges(gadgetName, fileName, label)
	local newContents = VFS.LoadFile(fileName)
	if not newContents then
		return
	end
	local oldContents = gadgetContents[gadgetName]
	if newContents ~= oldContents then
		SetContents(gadgetName, newContents)
		if oldContents == nil then
			return -- enabled after Initialize: this read is its baseline
		end
		local chunk, err = loadstring(newContents, fileName)
		if chunk == nil then
			spEcho("Failed to load: " .. fileName .. "  (" .. err .. ")")
			failedGadgets[gadgetName] = fileName
			return
		end
		failedGadgets[gadgetName] = nil
		staleGadgets[gadgetName] = fileName
	end
	local changedPath = staleGadgets[gadgetName]
	-- a file that does not compile would only unload the gadget
	if not changedPath or failedGadgets[gadgetName] or HasBrokenInclude(gadgetName) then
		return
	end
	staleGadgets[gadgetName] = nil
	if changedPath ~= fileName and not gadgetHandler:FindGadget(gadgetName) and not unloadedByReload[gadgetName] then
		return -- it removed itself or was disabled; an include edit must not switch it back on
	end
	ReloadGadget(gadgetName, label .. ", " .. changedPath .. " changed")
	-- Reload dependents
	local deps = gadgetDependents[gadgetName]
	if deps then
		for i = 1, #deps do
			local depName = deps[i]
			if gadgetHandler:FindGadget(depName) then
				ReloadGadget(depName, label .. ", dependent of " .. gadgetName)
			end
		end
	end
end

local scanQueue = {} -- includeFiles first, then gadget names, so a gadget sees the include changes of the same scan
local scanIndex = 1

local function StartScan()
	CacheGadgets()
	scanQueue = {}
	scanIndex = 1
	for i, file in ipairs(includeFiles) do
		scanQueue[i] = file
	end
	for gadgetName in pairs(gadgetFileNames) do
		scanQueue[#scanQueue + 1] = gadgetName
	end
end

local function CheckNextInScan(label)
	local item = scanQueue[scanIndex]
	scanIndex = scanIndex + 1
	if type(item) == "table" then
		CheckIncludeForChanges(item)
	else
		CheckForChanges(item, gadgetFileNames[item], label)
	end
end

if gadgetHandler:IsSyncedCode() then
	function gadget:Initialize()
		CacheContents()
		CacheGadgets()
	end

	-- full scan when the unsynced half sees the mouse return to the game window (a scan every few seconds
	-- re-read 8 gadget files per sim frame, ~190 us of every dev-mode sim frame)
	function gadget:RecvLuaMsg(msg)
		if msg == SCAN_MSG then
			StartScan()
		end
	end

	local lastCheckFrame = 0
	function gadget:GameFrame(frame)
		if next(pendingReHook) then
			for name in pairs(pendingReHook) do
				ReHookProfiler(name)
			end
			pendingReHook = {}
		end

		local numFiles = 8
		while numFiles > 0 and scanQueue[scanIndex] do
			CheckNextInScan("synced")
			numFiles = numFiles - 1
		end

		if frame - lastCheckFrame < 30 then
			return
		end
		lastCheckFrame = frame
		for name, fileName in pairs(failedGadgets) do
			CheckForChanges(name, fileName, "synced")
		end
	end
else
	local spGetMouseState = Spring.GetMouseState
	local mouseOffscreen = select(6, spGetMouseState())

	function gadget:Initialize()
		CacheContents()
		CacheGadgets()
	end

	local timeSinceCheck = 0
	function gadget:Update(dt)
		if next(pendingReHook) then
			for name in pairs(pendingReHook) do
				ReHookProfiler(name)
			end
			pendingReHook = {}
		end

		if scanQueue[scanIndex] then
			local startTime = Spring.GetTimer()
			-- 3 ms budget per frame
			while scanQueue[scanIndex] and (Spring.DiffTimers(Spring.GetTimer(), startTime, true) < 3.0) do
				CheckNextInScan("unsynced")
			end
		end

		timeSinceCheck = timeSinceCheck + dt
		if timeSinceCheck < 1 then
			return
		end
		timeSinceCheck = 0

		local prevMouseOffscreen = mouseOffscreen
		mouseOffscreen = select(6, spGetMouseState())

		if not mouseOffscreen and prevMouseOffscreen then
			Spring.SendLuaRulesMsg(SCAN_MSG)
			StartScan()
		else
			for name, fileName in pairs(failedGadgets) do
				CheckForChanges(name, fileName, "unsynced")
			end
		end
	end
end

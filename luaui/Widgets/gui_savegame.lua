local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Save Game Menu",
		desc = "Manual saves and periodic single-player autosaves",
		author = "KingRaptor, stripped down to nothing by beherith", --https://raw.githubusercontent.com/ZeroK-RTS/Zero-K/c765e592cb1cc6fc34438d274874f4c33f6e5f9c/LuaUI/Widgets/gui_savegame.lua
		date = "2021",
		license = "GNU GPL, v2 or later",
		layer = -9999,
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor

-- Localized Spring API for performance
local spGetGameFrame = Spring.GetGameFrame

local SAVE_DIR = "Saves"
local SAVE_DIR_LENGTH = string.len(SAVE_DIR) + 2

local SAVE_TYPE = "save "

local function trim(str)
	return str:match("^()%s*$") and "" or str:match("^%s*(.*%S)")
end

--------------------------------------------------------------------------------
-- Savegame utility functions
--------------------------------------------------------------------------------
-- FIXME: currently unused as it doesn't seem to give the correct order

local function FindFirstEmptySaveSlot()
	-- Find the first unused save slot number (e.g., save001, save002, etc.)
	local saveFiles = VFS.DirList(SAVE_DIR, "*.lua")
	local usedSlots = {}

	for _, path in ipairs(saveFiles) do
		local filename = string.sub(path, SAVE_DIR_LENGTH, -5)
		local slotNum = string.match(filename, "^save(%d+)$")
		if slotNum then
			usedSlots[tonumber(slotNum)] = true
		end
	end

	-- Find first empty slot starting from 1
	for i = 1, 999 do
		if not usedSlots[i] then
			return i
		end
	end

	return 1 -- fallback
end

local function gameID()
	return Spring.GetGameRulesParam("save_gameID") or Game.gameID or Spring.GetGameRulesParam("GameID")
end

local function refreshSaves()
	if Spring.GetMenuName and string.find(string.lower(Spring.GetMenuName()), "chobby") then
		Spring.SendLuaMenuMsg("gameSaved")
	end
end

-- Both paths use Recoil's /save and BAR's metadata. Autosave publishes metadata after the writer finishes.
local function SaveGame(filename, description, autosave)
	if not autosave and WG.Analytics and WG.Analytics.SendRepeatEvent then
		WG.Analytics.SendRepeatEvent("game_start:savegame", filename)
	end
	local success, result = pcall(function()
		Spring.CreateDir(SAVE_DIR)
		filename = (filename and trim(filename)) or ("save" .. string.format("%03d", FindFirstEmptySaveSlot()))
		local path = SAVE_DIR .. "/" .. filename .. ".lua"
		local saveData = {}
		--saveData.filename = filename
		saveData.date = os.date("*t")
		saveData.description = description or "No description"
		saveData.gameName = Game.gameName
		saveData.gameVersion = Game.gameVersion
		saveData.engineVersion = Engine.version
		saveData.map = Game.mapName
		saveData.gameID = gameID()
		saveData.gameframe = spGetGameFrame()
		saveData.totalGameframe = spGetGameFrame() + (Spring.GetGameRulesParam("totalSaveGameFrame") or 0)
		saveData.playerName = Spring.GetPlayerInfo(Spring.GetLocalPlayerID(), false)
		if autosave then
			Spring.SendCommands(SAVE_TYPE .. filename)
		else
			table.save(saveData, path)
			Spring.SendCommands(SAVE_TYPE .. filename .. " -y")
			Spring.Log(widget:GetInfo().name, LOG.INFO, "Saved game to " .. path)
			refreshSaves()
		end
		return saveData
	end)
	if success then
		return result
	end
	Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error saving game: " .. result)
end

local MAX_AUTOSAVES = 5
local AUTOSAVE_HEADER = "-- BAR autosave "
local intervalFrames = 0 ---@type number
local nextFrame ---@type number?
local preparing = false
local pending ---@type table?
local gameOver = false
local devMode = BAR.Utilities.IsDevMode()

local function setInterval(minutes)
	local interval = minutes >= 2 and math.min(minutes, 15) or 0
	-- Use simulation time so pausing or changing game speed keeps the interval in game minutes.
	intervalFrames = interval * 60 * Game.gameSpeed
	nextFrame = not gameOver and intervalFrames > 0 and math.max(0, spGetGameFrame()) + intervalFrames or nil
	preparing = false
end

local function canAutosave()
	if Spring.IsReplay() or Spring.GetSpectatingState() or not BAR.Utilities.Gametype.IsSinglePlayer() then
		return false
	end
	local gaia = Spring.GetGaiaTeamID()
	for _, teamID in ipairs(Spring.GetTeamList() or {}) do
		if teamID ~= gaia and select(4, Spring.GetTeamInfo(teamID, false)) then
			return true
		end
	end
	return false
end

-- Only marked metadata can enter the rotation, even if a manual save has the same naming pattern.
local function readAutosaveID(path)
	local file = io.open(path, "r")
	if not file then
		return nil
	end
	local firstLine = file:read("*l")
	file:close()
	if firstLine and firstLine:sub(1, #AUTOSAVE_HEADER) == AUTOSAVE_HEADER then
		return firstLine:sub(#AUTOSAVE_HEADER + 1):match("^%x+$")
	end
end

local function rotateAutosaves()
	local saves = {} ---@type string[]
	for _, path in ipairs(VFS.DirList(SAVE_DIR, "Autosave_*.lua")) do
		if
			path:match("^Saves/Autosave_%d%d%d%d%d%d%d%d_%d%d%d%d%d%d%.lua$")
			and readAutosaveID(path)
			and VFS.FileExists(path:sub(1, -5) .. ".ssf")
		then
			saves[#saves + 1] = path
		end
	end
	-- The fixed-width date and time sort from oldest to newest.
	table.sort(saves)
	for index = 1, #saves - MAX_AUTOSAVES do
		local path = saves[index] --[[@as string]]
		if os.remove(path:sub(1, -5) .. ".ssf") then
			os.remove(path)
		end
	end
end

-- Recoil has no .ssf completion callback. Its background writer leaves an empty gzip member
-- after gzflush(Z_FINISH) and gzclose, which we use to detect the end of the write.
-- Recheck this marker if Recoil changes the save format or the gzip writer.
local function writeFinished(path)
	local file = io.open(path, "rb")
	if not file then
		return false
	end
	local tail = file:seek("end", -20) and file:read(20)
	file:close()
	-- The first three bytes mark gzip with DEFLATE. The last ten hold an empty block and zero CRC and size.
	return tail and #tail == 20 and tail:sub(1, 3) == "\31\139\8" and tail:sub(11) == "\3\0\0\0\0\0\0\0\0\0"
end

local function finishAutosave(save, elapsed)
	-- Publish the lobby entry before deleting older saves, in case writing the metadata fails.
	local path = save.path .. ".lua"
	local header = AUTOSAVE_HEADER .. save.data.gameID
	table.save(save.data, path, header)
	if readAutosaveID(path) ~= save.data.gameID then
		Spring.Echo(BAR.I18N("ui.topbar.save.failed"))
		return
	end
	rotateAutosaves()
	refreshSaves()
	if devMode then
		Spring.Echo(BAR.I18N("ui.topbar.save.completed", { delay = save.delay, total = mathFloor(elapsed) }))
	end
end

local function savegameCmd(_, _, params)
	if nextFrame then
		nextFrame = spGetGameFrame() + intervalFrames
		preparing = false
	end
	Spring.Echo("Trying to save:", params[1])
	local savefilename = params[1]
	SaveGame(savefilename, savefilename, false)
end

function widget:Initialize()
	WG.savegame = { setInterval = setInterval }
	setInterval(Spring.GetConfigInt("AutosaveMinutes", 0))
	widgetHandler:AddAction("savegame", savegameCmd, nil, "t")
end

function widget:Shutdown()
	WG.savegame = nil
	widgetHandler:RemoveAction("savegame")
end

function widget:GameOver()
	gameOver = true
	nextFrame = nil
end

-- Returning the prior selection lets the widget handler restore it before notifying other widgets.
function widget:SelectionChanged(units)
	if pending and pending.selection and #pending.selection > 0 and #units == 0 then
		return pending.selection
	end
end

function widget:Update()
	if pending then
		local elapsed = Spring.DiffTimers(Spring.GetTimer(), pending.started, true)
		if pending.selection then
			-- The engine clears the selection when it processes the queued save on the next main loop.
			if #pending.selection > 0 and Spring.GetSelectedUnitsCount() == 0 then
				Spring.SelectUnitArray(pending.selection)
			end
			pending.selection = nil
			pending.delay = mathFloor(elapsed)
		end
		if elapsed >= pending.checkAt then
			pending.checkAt = elapsed + 100
			if writeFinished(pending.path .. ".ssf") then
				finishAutosave(pending, elapsed)
				pending = nil
			elseif elapsed > 60000 then
				Spring.Echo(BAR.I18N("ui.topbar.save.failed"))
				pending = nil
			end
		end
		return
	end
	if not nextFrame or spGetGameFrame() < nextFrame then
		return
	end
	-- Defer autosaves while a save or quit dialog is open, or while the player is issuing orders.
	if WG.topbar and WG.topbar.showingQuit and WG.topbar.showingQuit() then
		return
	end
	local _, _, left, middle, right = Spring.GetMouseState()
	if left or middle or right or select(2, Spring.GetActiveCommand()) or select(3, Spring.GetGameSpeed()) then
		return
	end
	if not canAutosave() then
		nextFrame = nil
		return
	end
	-- Give the preparation notice a frame to draw before the engine blocks on serialization.
	if not preparing then
		Spring.Echo(BAR.I18N("ui.topbar.save.preparing"))
		preparing = true
		return
	end
	-- A later update queues the save and resets the notice for the next interval.
	preparing = false
	nextFrame = spGetGameFrame() + intervalFrames
	local id = gameID()
	if not id or not id:match("^%x+$") then
		Spring.Echo(BAR.I18N("ui.topbar.save.failed"))
		return
	end
	local name = "Autosave_" .. os.date("%Y%m%d_%H%M%S")
	local path = SAVE_DIR .. "/" .. name
	if VFS.FileExists(path .. ".lua") or VFS.FileExists(path .. ".ssf") then
		return
	end
	local started = Spring.GetTimer()
	local selection = Spring.GetSelectedUnits()
	local data = SaveGame(name, name, true)
	if data then
		pending = { path = path, data = data, selection = selection, started = started, checkAt = 0 }
	else
		Spring.Echo(BAR.I18N("ui.topbar.save.failed"))
	end
end

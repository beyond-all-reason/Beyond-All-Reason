--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "State Prefs V2",
		desc = "Sets pre-defined units states. Hold bindable action 'stateprefs_record' while clicking a unit's state commands to define the preferred state for newly produced units of its type. V2 fixes bug, improves console output to show unit and state change details.",
		author = "Errrrrrr, quantum + Doo, sneyed, Chronographer",
		date = "April 21, 2023",
		license = "GNU GPL, v2 or later",
		layer = 1000,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetUnitDefID = Spring.GetUnitDefID
local spGetSelectedUnits = Spring.GetSelectedUnits
local spEcho = Spring.Echo

--[[------------------------------------------------------------------------------

Usage:
Bind actions to a key of your choice in Settings > Keybinds, or in /Beyond-All-Reason/data/uikeys.txt
stateprefs_record 		will save the preferred state for the selected unit/units for the selected command.
stateprefs_clear 		will clears the preferred state for the selected unit/units for the selected command.
stateprefs_clearunit 	will clears all saved states for the selected unit/units for all commands.
stateprefs_apply 		will apply the saved states to the selected unit/units, e.g. units given to you, which keep their states.
WG.stateprefs.apply(unitIDs) does the same for any units, e.g. from a widget that applies them to every unit given to you.

e.g. 
bind alt 	stateprefs_clear
bind ctrl 	stateprefs_record
bind sc_\ 	stateprefs_clearunit
bind ctrl+sc_\ 	stateprefs_apply

--]]
------------------------------------------------------------------------------

local unitName = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
end

local unitSet = {}

-- the English state names, by user fire state (modules/custom_firestate_defs.lua)
local fireStateNames = { [0] = "Hold fire", "Defend", "Return fire", "Fire at will", "Fire at all" }

local function echoPref(message, name, state, value)
	spEcho(BAR.I18N("ui.statePrefs." .. message, {
		unit = UnitDefNames[name].translatedHumanName,
		state = state,
		value = value and BAR.I18N("commands." .. value, { default = tostring(value) }),
	}))
end

local function pruneUnitPrefs(name)
	if unitSet[name] and next(unitSet[name]) == nil then
		unitSet[name] = nil
	end
end

local function pruneAllUnitPrefs()
	for name, prefs in pairs(unitSet) do
		if type(prefs) ~= "table" or next(prefs) == nil then
			unitSet[name] = nil
		end
	end
end

-- The config was previously using a separate file, but after a bug with this file
-- it was decided to simply use the widgetHandler shared config instead.
local function migrateOldConfig()
	local oldConfigPath = "LuaUI/config/StatesPrefs.lua"
	local chunk = loadfile(oldConfigPath)
	if not chunk then
		-- no old config/already migrated
		return nil
	end

	setfenv(chunk, {})
	local merged = chunk()
	-- in case a widgetHandler config exists, we want those to take preference, since they are definitely newer, but we still want to use
	-- the old ones if there's no entry for that unit. This is mainly just for users that move config files, for example from an old backup.
	table.mergeInPlace(merged, unitSet)
	os.remove(oldConfigPath)
	return merged
end

function widget:GetConfigData()
	unitSet = migrateOldConfig() or unitSet -- remove this line and the migration function once sufficient time has passed (implemented 2026-06-03)
	pruneAllUnitPrefs()
	return unitSet
end

function widget:SetConfigData(data)
	unitSet = data
	pruneAllUnitPrefs()
end

local clearSound = "LuaUI/Sounds/switchoff.wav"
local CMDTYPE_ICON_MODE = CMDTYPE.ICON_MODE
local CMD_STOCKPILE = CMD.STOCKPILE
local isRecordPressed = false
local isClearPressed = false
local spawnInitialFrame = Game.spawnInitialFrame
local spectatingState = select(1, Spring.GetSpectatingState())
local priorUserFirestateFunction = nil
local applyPrefsTo -- defined with applyPrefs below; WG.stateprefs.apply

require("luaui/Include/user_firestate_commands")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function GetCmdOpts(alt, ctrl, meta, shift, right)
	local opts = { alt = alt, ctrl = ctrl, meta = meta, shift = shift, right = right }
	local coded = 0

	if alt then
		coded = coded + CMD.OPT_ALT
	end
	if ctrl then
		coded = coded + CMD.OPT_CTRL
	end
	if meta then
		coded = coded + CMD.OPT_META
	end
	if shift then
		coded = coded + CMD.OPT_SHIFT
	end
	if right then
		coded = coded + CMD.OPT_RIGHT
	end

	opts.coded = coded
	return opts
end

-- Match unit_stockpile_limit: adjust engine queue toward a desired stock+queued target.
local function setUnitStockpileTarget(unitID, target)
	local stock, queued = Spring.GetUnitStockpile(unitID)
	if stock == nil or queued == nil then
		return
	end
	local count = stock + queued - target
	while count < 0 do
		if count <= -100 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "ctrl", "shift" })
			count = count + 100
		elseif count <= -20 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "ctrl" })
			count = count + 20
		elseif count <= -5 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "shift" })
			count = count + 5
		else
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, 0)
			count = count + 1
		end
	end
	while count > 0 do
		if count >= 100 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "ctrl", "shift", "right" })
			count = count - 100
		elseif count >= 20 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "ctrl", "right" })
			count = count - 20
		elseif count >= 5 then
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "shift", "right" })
			count = count - 5
		else
			Spring.GiveOrderToUnit(unitID, CMD_STOCKPILE, {}, { "right" })
			count = count - 1
		end
	end
end

-- Snapshot current desired stockpile. Block the click so record/clear binds (often ctrl/alt)
-- do not also change the queue via stockpile modifiers.
local function handleStockpilePref(unitID, name)
	local prefs = unitSet[name]
	if isClearPressed then
		if prefs and prefs[CMD_STOCKPILE] ~= nil then
			prefs[CMD_STOCKPILE] = nil
			pruneUnitPrefs(name)
			echoPref("removed", name, BAR.I18N("ui.statePrefs.stockpile"))
		end
		return true
	end

	local stock, queued = Spring.GetUnitStockpile(unitID)
	if stock == nil then
		return true
	end
	local target = stock + (queued or 0)
	if not prefs or prefs[CMD_STOCKPILE] ~= target then
		prefs = prefs or {}
		prefs[CMD_STOCKPILE] = target
		unitSet[name] = prefs
		echoPref("saved", name, BAR.I18N("ui.statePrefs.stockpile"), target)
	end
	return true
end

local function recordUserFirestateChanged(unitID, userState)
	if priorUserFirestateFunction then
		priorUserFirestateFunction(unitID, userState)
	end
	if not isRecordPressed and not isClearPressed then
		return
	end
	local selectedUnits = spGetSelectedUnits()
	for index = 1, #selectedUnits do
		local unitDefID = spGetUnitDefID(selectedUnits[index])
		local name = unitName[unitDefID]
		local prefs = unitSet[name]
		if isClearPressed then
			if prefs and prefs[CMD.FIRE_STATE] ~= nil then
				prefs[CMD.FIRE_STATE] = nil
				pruneUnitPrefs(name)
				echoPref("removed", name, BAR.I18N("ui.orderMenu.fireState"))
			end
		elseif not prefs or prefs[CMD.FIRE_STATE] ~= userState then
			prefs = prefs or {}
			prefs[CMD.FIRE_STATE] = userState
			unitSet[name] = prefs
			echoPref("saved", name, BAR.I18N("ui.orderMenu.fireState"), fireStateNames[userState])
		end
	end
end

function widget:PlayerChanged(playerID)
	if Spring.GetSpectatingState() then
		widget:GameOver()
	end
end

function widget:Initialize()
	if Spring.IsReplay() then
		widgetHandler:RemoveWidget()
		return
	end

	widgetHandler:AddAction("stateprefs_record", onRecordPress, nil, "p")
	widgetHandler:AddAction("stateprefs_record", onRecordRelease, nil, "r")
	widgetHandler:AddAction("stateprefs_clear", onClearPress, nil, "p")
	widgetHandler:AddAction("stateprefs_clear", onClearRelease, nil, "r")
	widgetHandler:AddAction("stateprefs_clearunit", doClearUnit, nil, "p")
	widgetHandler:AddAction("stateprefs_apply", doApplyPrefs, nil, "p")

	priorUserFirestateFunction = WG.firestate.userFirestateChanged
	WG.firestate.userFirestateChanged = recordUserFirestateChanged

	WG.stateprefs = { apply = applyPrefsTo }
end

function onRecordPress()
	isRecordPressed = true
end

function onRecordRelease()
	isRecordPressed = false
end

function onClearPress()
	isClearPressed = true
end

function onClearRelease()
	isClearPressed = false
end

function doClearUnit()
	local selectedUnits = spGetSelectedUnits()
	for i = 1, #selectedUnits do
		local unitID = selectedUnits[i]
		local unitDefID = spGetUnitDefID(unitID)
		local name = unitName[unitDefID]
		if unitSet[name] then
			unitSet[name] = nil
			echoPref("cleared", name)
		end
	end
	Spring.PlaySoundFile(clearSound, 0.6, "ui")
	return true
end

function widget:CommandNotify(cmdID, cmdParams, cmdOpts)
	if not isRecordPressed and not isClearPressed then
		return false
	end

	local selectedUnits = spGetSelectedUnits()

	-- Stockpile is CMDTYPE.ICON (not ICON_MODE); snapshot current stock+queued as the pref.
	if cmdID == CMD_STOCKPILE then
		local block = false
		for i = 1, #selectedUnits do
			local unitID = selectedUnits[i]
			local name = unitName[spGetUnitDefID(unitID)]
			if handleStockpilePref(unitID, name) then
				block = true
			end
		end
		return block
	end

	local index = Spring.GetCmdDescIndex(cmdID)
	local command = Spring.GetActiveCmdDesc(index)
	-- need to filter only state commands!
	if type(command) ~= "table" or command.type ~= CMDTYPE_ICON_MODE then
		return
	end

	for i = 1, #selectedUnits do
		local unitID = selectedUnits[i]
		local unitDefID = spGetUnitDefID(unitID)
		local name = unitName[unitDefID]
		local prefs = unitSet[name]

		if #cmdParams == 1 and isClearPressed then
			if prefs and prefs[cmdID] ~= nil then
				prefs[cmdID] = nil
				pruneUnitPrefs(name)
				echoPref("removed", name, command.name)
			end
		elseif #cmdParams == 1 then
			prefs = prefs or {}
			if prefs[cmdID] ~= cmdParams[1] then
				prefs[cmdID] = cmdParams[1]
				unitSet[name] = prefs
				echoPref("saved", name, command.name, command.params[cmdParams[1] + 2] or cmdParams[1])
			end
		end
	end
end

local function applyPrefs(unitID, unitDefID, unitTeam)
	local cmdOpts = GetCmdOpts(false, false, false, true, false)

	local name = unitName[unitDefID]
	local prefs = unitSet[name]
	if unitTeam == Spring.GetLocalTeamID() then
		for cmdID, cmdParam in pairs(prefs or {}) do
			if cmdID == 115 then
				-- skip "repeat" for now
			elseif cmdID == CMD.FIRE_STATE then
				WG.firestate.setFirestateForUnits(cmdParam, { unitID }, { userInitiated = false })
			elseif cmdID == CMD_STOCKPILE then
				-- stockpile_limit sets desired to max on UnitCreated; adjust down/up to the pref
				setUnitStockpileTarget(unitID, cmdParam)
			else
				Spring.GiveOrderToUnit(unitID, cmdID, { cmdParam }, cmdOpts)
			end
		end
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	applyPrefs(unitID, unitDefID, unitTeam)
end

-- a unit given to me keeps the states its owner set, so my prefs reach it only on request
function applyPrefsTo(unitIDs)
	for i = 1, #unitIDs do
		local unitID = unitIDs[i]
		if not Spring.GetUnitIsBeingBuilt(unitID) then
			applyPrefs(unitID, spGetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
		end
	end
end

function doApplyPrefs()
	applyPrefsTo(spGetSelectedUnits())
end

local function ApplyUnitStates()
	local teamID = (not spectatingState) and Spring.GetLocalTeamID()
	local units = (teamID and Spring.GetTeamUnits(teamID)) or Spring.GetAllUnits()
	if units then
		for i = 1, #units do
			applyPrefs(units[i], Spring.GetUnitDefID(units[i]), teamID or Spring.GetUnitTeam(units[i]))
		end
	end
end

function widget:GameFrame(n)
	if Spring.GetGameState then
		local _, loadedFromSave, _, _ = Spring.GetGameState()
		if loadedFromSave then
			widgetHandler:RemoveCallIn("GameFrame", self)
			return
		end
	end
	if n <= spawnInitialFrame then
		return
	end
	ApplyUnitStates()
	widgetHandler:RemoveCallIn("GameFrame", self)
end

function widget:GameOver()
	widgetHandler:RemoveWidget()
end

function widget:Shutdown()
	WG.firestate.userFirestateChanged = priorUserFirestateFunction
	WG.stateprefs = nil
	widgetHandler:RemoveAction("stateprefs_record")
	widgetHandler:RemoveAction("stateprefs_clear")
	widgetHandler:RemoveAction("stateprefs_clearunit")
	widgetHandler:RemoveAction("stateprefs_apply")
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

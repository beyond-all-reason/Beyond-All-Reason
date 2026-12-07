local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "SmartSelect",
		desc = "Selects units as you drag over them.",
		author = "aegis (Ryan Hileman)",
		date = "Jan 2, 2011",
		license = "Public Domain",
		layer = -999999,
		enabled = true,
		handler = true,
	}
end

-- Localized Spring API for performance
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetViewGeometry = Spring.GetViewGeometry
local spGetSpectatingState = Spring.GetSpectatingState

local minimapToWorld = require("luaui/Include/minimap_utils").minimapToWorld
local selectApi = require("luaui/Include/select_api")

local skipSel
local inSelection = false
local inMiniMapSel = false
local issueOrderOnRelease = false
local interruptedSelect ---@type integer[]?

local referenceX, referenceY
local pressX, pressY = 0, 0 ---@type number, number
local pressPosition
local pressIsSelect = false

local selectBuildingsWithMobile = false -- whether to select buildings when mobile units are inside selection rectangle
local includeNanosAsMobile = true
local includeBuilders = false
local includeResurrectors = false
local includeAntinuke = false
local includeRadar = false
local includeJammer = false

-- selection modifiers
local mods = {
	idle = false, -- whether to select only idle units
	same = false, -- whether to select only units that share type with current selection
	deselect = false, -- whether to select units not present in current selection
	all = false, -- whether to select without filters and append (backwards compatibility, it's like append+any)
	mobile = false, -- whether to select only mobile units
	append = false, -- whether to append units to current selection
	any = false, -- whether to select without filters
}
local customFilterDef = ""
local lastMods = mods
local lastCustomFilterDef = customFilterDef
local lastMouseSelection = {}
local lastMouseSelectionCount = 0
local externalSelectionReference = {} -- Track initial selection for external (PIP) box drags

local spGetMouseState = Spring.GetMouseState
local spGetModKeyState = Spring.GetModKeyState
local spGetSelectionBox = Spring.GetSelectionBox

local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spIsGodModeEnabled = Spring.IsGodModeEnabled

local spGetUnitsInScreenRectangle = Spring.GetUnitsInScreenRectangle
local spGetUnitsInRectangle = Spring.GetUnitsInRectangle
local spGetUnitTeam = Spring.GetUnitTeam
local spSelectUnitArray = Spring.SelectUnitArray
local spGetActiveCommand = Spring.GetActiveCommand
local spSetActiveCommand = Spring.SetActiveCommand
local spSetBoxSelectionByEngine = Spring.SetBoxSelectionByEngine
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spTraceScreenRay = Spring.TraceScreenRay

local spIsAboveMiniMap = Spring.IsAboveMiniMap

local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitNoSelect = Spring.GetUnitNoSelect

local GaiaTeamID = Spring.GetGaiaTeamID()
local selectedUnits = spGetSelectedUnits()

local spec = spGetSpectatingState()
local myTeamID = spGetMyTeamID()

local areaCommandTypes = {
	[CMDTYPE.ICON_AREA] = true,
	[CMDTYPE.ICON_UNIT_OR_AREA] = true,
	[CMDTYPE.ICON_UNIT_FEATURE_OR_AREA] = true,
}
local areaCommandThreshold = Spring.GetConfigInt("MouseDragCircleCommandThreshold", 4)

local ignoreUnits = {}
local combatFilter = {}
local builderFilter = {}
local resurrectorFilter = {}
local buildingFilter = {}
local mobileFilter = {}
local utilFilter = {}
local antinukeFilter = {}
local radarFilter = {}
local jammerFilter = {}
local customFilter = {}

for udid, udef in pairs(UnitDefs) do
	if udef.modCategories.object or udef.customParams.objectify then
		ignoreUnits[udid] = true
	end

	local isMobile = not udef.isImmobile or (includeNanosAsMobile and (udef.isStaticBuilder and not udef.isFactory))
	local builder = (udef.buildOptions and udef.buildOptions[1])
		or ((udef.canRepair and udef.repairSpeed > 0) or (udef.canReclaim and udef.reclaimSpeed > 0))
			and not (udef.canResurrect and udef.resurrectSpeed > 0)
	local resurrector = (udef.canResurrect and udef.resurrectSpeed > 0)
		and not (udef.buildOptions and udef.buildOptions[1])
	local building = (isMobile == false)
	local isUtil = udef.customParams.unitgroup == "util"
	local antinuke = isMobile and udef.customParams.unitgroup == "antinuke"
	local radar = isMobile and isUtil and udef.radarDistance > 0
	local jammer = isMobile and isUtil and udef.radarDistanceJam > 0

	if udef.customParams.selectable_as_combat_unit then
		builder = false
		resurrector = false
	end

	local combat = ((not builder) and isMobile and (#udef.weapons > 0)) or udef.customParams.selectable_as_combat_unit

	combatFilter[udid] = combat
	builderFilter[udid] = builder
	resurrectorFilter[udid] = resurrector
	buildingFilter[udid] = building
	mobileFilter[udid] = isMobile
	utilFilter[udid] = isUtil
	antinukeFilter[udid] = antinuke
	radarFilter[udid] = radar
	jammerFilter[udid] = jammer
end

local function smartSelectIncludeFilter(udid)
	if UnitDefs[udid].customParams and UnitDefs[udid].customParams.selectable_as_combat_unit then
		return true
	end

	local smartSelectFilters = {
		{ include = includeBuilders, filter = builderFilter },
		{ include = includeResurrectors, filter = resurrectorFilter },
		{ include = includeAntinuke, filter = antinukeFilter },
		{ include = includeRadar, filter = radarFilter },
		{ include = includeJammer, filter = jammerFilter },
	}
	for _, unit in ipairs(smartSelectFilters) do
		if not unit.include and unit.filter[udid] then
			return false
		end
	end
	return true
end

local dualScreen
local vpy = select(spGetViewGeometry(), 4)
local referenceSelection = {}
local referenceSelectionTypes = {}

local function sort(v1, v2)
	if v1 > v2 then
		return v2, v1
	else
		return v1, v2
	end
end

local function GetUnitsInMinimapRectangle(x, y)
	local left = referenceX
	local top = referenceY
	local right, _, bottom = minimapToWorld(x, y, vpy, dualScreen)

	left, right = sort(left, right)
	bottom, top = sort(bottom, top)

	return spGetUnitsInRectangle(left, bottom, right, top, not spec and -2) -- -2 = own units
end

local function handleSetModifier(_, _, _, data)
	mods[data[1]] = data[2]
end

local function handleSetCustomFilter(_, ruleDef)
	customFilter = selectApi.getFilter(ruleDef)
	customFilterDef = ruleDef
end

local function handleClearCustomFilter(_, _, _)
	customFilter = {}
	customFilterDef = ""
end

local inIdleWorkerTask = table.ensureTable(WG, "InIdleWorkerTask")

local function isUnitIdle(unitID)
	return inIdleWorkerTask[unitID] or spGetUnitCommandCount(unitID) == 0
end

function widget:ViewResize()
	dualScreen = Spring.GetMiniMapDualScreen()
	_, _, _, vpy = spGetViewGeometry()
end

function widget:SelectionChanged(sel)
	-- Check if engine has just deselected via mouserelease on selectbox.
	-- We want to ignore engine passed selection and make sure we retain smartselect state
	if inSelection and not select(3, spGetMouseState()) then -- left mouse button
		inSelection = false

		if #sel == 0 and not select(2, spGetModKeyState()) then -- ctrl
			-- if empty selection box and engine hardcoded deselect modifier is not
			-- pressed, user is selected empty space
			-- let engine deselect everything by itself since we didn't modify its provided value
			selectedUnits = {}
			return false
		else
			-- we also want to override back from engine selection to our selection
			spSelectUnitArray(selectedUnits)
		end
		return selectedUnits
	end

	selectedUnits = sel
end

-- function mousePress is called after all widgets have had their chance with widget:MousePress.
-- If any of those widgets change the selection on mouse press, referenceSelection will not only become stale, it will be stale inconsistently because widget:SelectionChanged is deferred.
-- So we make a snapshot of the selection before any widget has had a chance to change it (layer -999999), and use that as the reference for the selection box.
-- This produces a consistent behavior for Ctrl+drag deselect, even if other widgets select on mouse press (e.g. Squad Selection on ctrl+left click).
function widget:MousePress(x, y, button)
	if button == 1 then
		referenceSelection = spGetSelectedUnits()
		pressIsSelect = spGetActiveCommand() == 0
		pressX, pressY = x, y
		_, pressPosition = spTraceScreenRay(x, y, true, true, false, true) ---@diagnostic disable-line: param-type-mismatch -- integer/number
	end
	return false
end

-- this widget gets called early due to its layer
-- this function will get called after all widgets have had their chance with widget:MousePress
local function mousePress(x, y, button, hasMouseOwner) --function widget:MousePress(x, y, button)
	if hasMouseOwner or button ~= 1 then
		skipSel = true
		return
	end

	skipSel = false

	referenceSelectionTypes = {}
	for i = 1, #referenceSelection do
		local udid = spGetUnitDefID(referenceSelection[i])
		if udid then
			referenceSelectionTypes[udid] = 1
		end
	end

	inMiniMapSel = spIsAboveMiniMap(x, y)
	if inMiniMapSel then
		referenceX, _, referenceY = minimapToWorld(x, y, vpy, dualScreen)
	end
end

function widget:PlayerChanged()
	spec = spGetSpectatingState()
	myTeamID = spGetMyTeamID()
end

local function giveActiveAreaOrder()
	local _, commandID, commandType = spGetActiveCommand()
	local x, y = spGetMouseState()
	if not areaCommandTypes[commandType] or math.diag(x - pressX, y - pressY) <= areaCommandThreshold then
		return
	end
	---@cast commandID -nil

	local _, releasePosition = spTraceScreenRay(x, y, true, true, false, true) ---@as any, table<integer, number>?
	if not pressPosition or not releasePosition then
		return
	end
	local radius = math.diag(releasePosition[1] - pressPosition[1], releasePosition[3] - pressPosition[3])
	local alt, ctrl, meta, shift = spGetModKeyState()
	local commandParams = { pressPosition[1], pressPosition[2], pressPosition[3], radius }
	local commandOptions = { alt = alt, ctrl = ctrl, meta = meta, shift = shift }
	if not widgetHandler:CommandNotify(commandID, commandParams, commandOptions) then
		spGiveOrderToUnitArray(spGetSelectedUnits(), commandID, commandParams, commandOptions)
	end
	spSetActiveCommand(0)
end

local sec = 0
---@type SelectionBoxRect
local prevSelRect = {}
function widget:Update(dt)
	sec = sec + dt

	if interruptedSelect and not select(3, spGetMouseState()) then -- left mouse button
		-- The engine ends the drag as a click, which can select the unit under the cursor.
		spSetBoxSelectionByEngine(true)
		selectedUnits = interruptedSelect
		interruptedSelect = nil
		spSelectUnitArray(selectedUnits)
		if issueOrderOnRelease then
			giveActiveAreaOrder()
		end
	end

	if skipSel or interruptedSelect then
		return
	end

	local activeCommandIndex, _, activeCommandType = spGetActiveCommand()
	if activeCommandIndex ~= 0 then
		if pressIsSelect and areaCommandTypes[activeCommandType] and select(3, spGetMouseState()) then
			issueOrderOnRelease = not spGetSelectionBox() and not inMiniMapSel
			interruptedSelect = spGetSelectedUnits()
			inSelection = false
			spSetBoxSelectionByEngine(false)
		end
		return
	end

	local x, y, lmb = spGetMouseState()
	if lmb == false then
		inMiniMapSel = false
	end

	local x1, y1, x2, y2 = spGetSelectionBox()
	local selRectChanged = false
	if
		(prevSelRect[1] and prevSelRect[1] ~= x1)
		or (not prevSelRect[1] and x1)
		or (prevSelRect[2] and prevSelRect[2] ~= y1)
		or (not prevSelRect[2] and y1)
		or (prevSelRect[3] and prevSelRect[3] ~= x2)
		or (not prevSelRect[3] and x2)
		or (prevSelRect[4] and prevSelRect[4] ~= y2)
		or (not prevSelRect[4] and y2)
	then
		selRectChanged = true
	end
	prevSelRect = { x1, y1, x2, y2 }

	inSelection = inMiniMapSel or (x1 ~= nil)
	if not inSelection then
		return
	end -- not in valid selection box (mouserelease/minimum threshold/chorded/etc)

	if #referenceSelection == 0 then -- no point in inverting an empty selection
		mods.deselect = false
	end

	-- limit updaterate  (cause Spring.GetUnitsIn.... expensive mem alloc wise)
	if
		(not selRectChanged and sec < 1 / 30) -- limit to 30 updates per sec when selection rectangle didn't change
		or selRectChanged and sec < 1 / 60 -- limit to 60 updates per sec
	then
		return
	end
	sec = 0

	-- get units under selection rectangle
	local isGodMode = spIsGodModeEnabled()
	local mouseSelection
	if inMiniMapSel then
		mouseSelection = GetUnitsInMinimapRectangle(x, y)
	else
		mouseSelection = spGetUnitsInScreenRectangle(x1, y1, x2, y2, not spec and not isGodMode and -2) or {} -- -2 = own units
	end

	local newSelection = {}
	local uid, udid

	local included = {}
	local n = 0
	local equalsMouseSelection = #mouseSelection == lastMouseSelectionCount
	if equalsMouseSelection and lastMouseSelectionCount == 0 and not mods.deselect and not mods.append then
		-- if its an empty selection but reference selection isn't empty consider
		-- it non equal so deselect by selecting empty space always works.
		-- skip if deselect or append since it won't deselect on empty selection.
		equalsMouseSelection = #referenceSelection == 0
	end

	for i = 1, #mouseSelection do
		uid = mouseSelection[i]
		-- filter unselectable units
		-- filter gaia units + ignored units (objects)
		if
			not spGetUnitNoSelect(uid)
			and (isGodMode or ((not spec or spGetUnitTeam(uid) ~= GaiaTeamID) and not ignoreUnits[spGetUnitDefID(uid)]))
		then
			n = n + 1
			included[n] = uid
			if equalsMouseSelection and not lastMouseSelection[uid] then
				equalsMouseSelection = false
			end
		end
	end
	if
		equalsMouseSelection
		and mods.idle == lastMods[1]
		and mods.same == lastMods[2]
		and mods.deselect == lastMods[3]
		and mods.all == lastMods[4]
		and mods.mobile == lastMods[5]
		and mods.append == lastMods[6]
		and mods.any == lastMods[7]
		and customFilterDef == lastCustomFilterDef
	then
		return
	end

	lastMods = { mods.idle, mods.same, mods.deselect, mods.all, mods.mobile, mods.append, mods.any }
	lastCustomFilterDef = customFilterDef

	-- Fill dictionary for set comparison
	-- We increase slightly the perf cost of cache misses but at the same
	-- we hit caches way more often. At thousands of units, this improvement
	-- is massive
	lastMouseSelection = {}
	lastMouseSelectionCount = #mouseSelection
	for i = 1, #mouseSelection do
		lastMouseSelection[mouseSelection[i]] = true
	end

	mouseSelection = included

	if next(customFilter) ~= nil then -- use custom filter if it's not empty
		included = {}
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]

			if selectApi.unitPassesFilter(uid, customFilter) then
				included[#included + 1] = uid
			end
		end
		mouseSelection = included
	end

	if mods.idle then
		included = {}
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			udid = spGetUnitDefID(uid)
			if isUnitIdle(uid) then
				included[#included + 1] = uid
			end
		end
		mouseSelection = included
	end

	-- only select new units identical to those already selected
	if mods.same and next(referenceSelectionTypes) ~= nil then
		included = {}
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			if referenceSelectionTypes[spGetUnitDefID(uid)] ~= nil then
				included[#included + 1] = uid
			end
		end
		mouseSelection = included
	end

	if mods.mobile then -- only select mobile combat units
		if not mods.deselect then
			included = {}
			for i = 1, #referenceSelection do
				uid = referenceSelection[i]
				if combatFilter[spGetUnitDefID(uid)] then -- is a combat unit
					included[#included + 1] = uid
				end
			end
			newSelection = included
		end

		included = {}
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			if combatFilter[spGetUnitDefID(uid)] then -- is a combat unit
				included[#included + 1] = uid
			end
		end
		mouseSelection = included
	elseif
		selectBuildingsWithMobile == false
		and (mods.any == false and mods.all == false)
		and mods.deselect == false
	then
		-- only select mobile units, not buildings
		local mobiles = false
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			if mobileFilter[spGetUnitDefID(uid)] then
				mobiles = true
				break
			end
		end

		if mobiles then
			included = {}
			local excluded = {}
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				udid = spGetUnitDefID(uid)
				if buildingFilter[udid] == false then
					if smartSelectIncludeFilter(udid) then
						included[#included + 1] = uid
					else
						excluded[#excluded + 1] = uid
					end
				end
			end
			if #included == 0 then
				included = excluded
			end
			mouseSelection = included
		end
	end

	if #newSelection < 1 then
		newSelection = referenceSelection
	end

	if mods.deselect then -- deselect units inside the selection rectangle, if we already had units selected
		local negative = {}
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			negative[uid] = true
		end

		included = {}
		for i = 1, #newSelection do
			uid = newSelection[i]
			if not negative[uid] then
				included[#included + 1] = uid
			end
		end
		newSelection = included
		selectedUnits = newSelection
		spSelectUnitArray(selectedUnits)
	elseif mods.append or mods.all then -- append units inside selection rectangle to current selection
		spSelectUnitArray(newSelection)
		spSelectUnitArray(mouseSelection, true)
		selectedUnits = spGetSelectedUnits()
	elseif #mouseSelection > 0 then -- select units inside selection rectangle
		selectedUnits = mouseSelection
		spSelectUnitArray(selectedUnits)
	elseif #mouseSelection == 0 then
		selectedUnits = {}
		spSelectUnitArray(selectedUnits)
	else -- keep current selection while dragging until more things are selected
		selectedUnits = referenceSelection
		spSelectUnitArray(selectedUnits)
	end
end

--- Profiling Update, remember to change widget:Update to local function update above
--
--local spGetTimer = Spring.GetTimer
--local highres = nil
--if Spring.GetTimerMicros and  Spring.GetConfigInt("UseHighResTimer", 0) == 1 then
--	spGetTimer = Spring.GetTimerMicros
--	highres = true
--end
--
--function widget:Update()
--	local sTimer = spGetTimer()
--
--	update()
--
--	Spring.Echo('Update time:', Spring.DiffTimers(spGetTimer(), sTimer, nil, highres))
--end
--
function widget:Shutdown()
	WG.smartselect = nil
	WG.SmartSelect_MousePress2 = nil
	WG.SmartSelect_SelectUnits = nil
	WG.SmartSelect_SetReference = nil
	WG.SmartSelect_ClearReference = nil
	spSetBoxSelectionByEngine(true)
end

-- (the options' drag threshold)
function widget:SettingChanged(key)
	if key == "MouseDragCircleCommandThreshold" then
		areaCommandThreshold = Spring.GetConfigInt("MouseDragCircleCommandThreshold", 4)
	end
end

function widget:Initialize()
	WG.SmartSelect_MousePress2 = mousePress

	-- Function to set the reference selection for external box selections
	WG.SmartSelect_SetReference = function()
		externalSelectionReference = {}
		referenceSelectionTypes = {}
		local current = spGetSelectedUnits()
		for i = 1, #current do
			externalSelectionReference[current[i]] = true
			local udid = spGetUnitDefID(current[i])
			if udid then
				referenceSelectionTypes[udid] = 1
			end
		end
	end

	-- Function to clear the reference selection
	WG.SmartSelect_ClearReference = function()
		externalSelectionReference = {}
	end

	-- Function to handle external unit selections (e.g., from PIP widget)
	-- ignoredMods: optional set of modifier names the caller's own key holds down (the loop select key is also selectbox_idle)
	WG.SmartSelect_SelectUnits = function(units, ignoredMods)
		-- Apply smart select filtering to the provided units
		local mouseSelection = units
		local uid, udid
		ignoredMods = ignoredMods or {}
		local idle = mods.idle and not ignoredMods.idle
		local same = mods.same and not ignoredMods.same
		local mobile = mods.mobile and not ignoredMods.mobile
		local anyType = (mods.any and not ignoredMods.any) or (mods.all and not ignoredMods.all)

		local included = {}

		-- Filter unselectable units and ignored units (always apply this basic filter)
		local isGodMode = spIsGodModeEnabled()
		for i = 1, #mouseSelection do
			uid = mouseSelection[i]
			if
				not spGetUnitNoSelect(uid)
				and (
					isGodMode
					or ((not spec or spGetUnitTeam(uid) ~= GaiaTeamID) and not ignoreUnits[spGetUnitDefID(uid)])
				)
			then
				included[#included + 1] = uid
			end
		end
		mouseSelection = included

		-- Check modifiers to determine mode
		local _, ctrl, _, shift = spGetModKeyState()

		-- Ctrl mode: deselect units in mouseSelection from current selection
		-- Use RAW mouseSelection (no filters) for deselect to match engine behavior
		if ctrl then
			-- If no reference selection (started with nothing selected), don't select anything
			if next(externalSelectionReference) == nil then
				selectedUnits = {}
				spSelectUnitArray(selectedUnits)
				return
			end

			-- Build set of units to deselect (use RAW list, no filters)
			local unitsToDeselect = {}
			for i = 1, #mouseSelection do
				unitsToDeselect[mouseSelection[i]] = true
			end

			-- Keep units from reference that are not in the deselect set
			local newSelection = {}
			for unitID, _ in pairs(externalSelectionReference) do
				if not unitsToDeselect[unitID] then
					newSelection[#newSelection + 1] = unitID
				end
			end

			selectedUnits = newSelection
			spSelectUnitArray(selectedUnits)
			return
		end

		-- For non-deselect modes, apply smart select filters

		-- Apply custom filter if set
		if next(customFilter) ~= nil then
			included = {}
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				if selectApi.unitPassesFilter(uid, customFilter) then
					included[#included + 1] = uid
				end
			end
			mouseSelection = included
		end

		-- Apply idle filter if active
		if idle then
			included = {}
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				if isUnitIdle(uid) then
					included[#included + 1] = uid
				end
			end
			mouseSelection = included
		end

		-- Apply same-type filter if active
		if same and next(referenceSelectionTypes) ~= nil then
			included = {}
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				if referenceSelectionTypes[spGetUnitDefID(uid)] then
					included[#included + 1] = uid
				end
			end
			mouseSelection = included
		end

		-- Apply mobile filter if active
		if mobile then
			included = {}
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				if combatFilter[spGetUnitDefID(uid)] then
					included[#included + 1] = uid
				end
			end
			mouseSelection = included
		elseif selectBuildingsWithMobile == false and not anyType then
			-- Filter out buildings if mobile units are present
			local mobiles = false
			for i = 1, #mouseSelection do
				uid = mouseSelection[i]
				if mobileFilter[spGetUnitDefID(uid)] then
					mobiles = true
					break
				end
			end

			if mobiles then
				included = {}
				local excluded = {}
				for i = 1, #mouseSelection do
					uid = mouseSelection[i]
					udid = spGetUnitDefID(uid)
					if buildingFilter[udid] == false then
						if smartSelectIncludeFilter(udid) then
							included[#included + 1] = uid
						else
							excluded[#excluded + 1] = uid
						end
					end
				end
				if #included == 0 then
					included = excluded
				end
				mouseSelection = included
			end
		end

		-- Shift mode: append units to reference selection
		if shift and next(externalSelectionReference) ~= nil then
			-- Append mode with reference - start with reference units, then add/keep box units
			local combined = {}
			local unitSet = {}

			-- Add reference selection (units selected before box drag started)
			for unitID, _ in pairs(externalSelectionReference) do
				unitSet[unitID] = true
				combined[#combined + 1] = unitID
			end

			-- Add new units from box selection
			for i = 1, #mouseSelection do
				if not unitSet[mouseSelection[i]] then
					unitSet[mouseSelection[i]] = true
					combined[#combined + 1] = mouseSelection[i]
				end
			end

			selectedUnits = combined
			spSelectUnitArray(selectedUnits)
		else
			-- Replace mode - only select units in the current box
			selectedUnits = mouseSelection
			spSelectUnitArray(selectedUnits)
		end
	end

	local actionHandler = widgetHandler.actionHandler
	for modifierName, _ in pairs(mods) do
		actionHandler:AddAction(self, "selectbox_" .. modifierName, handleSetModifier, { modifierName, true }, "p")
		actionHandler:AddAction(self, "selectbox_" .. modifierName, handleSetModifier, { modifierName, false }, "r")
	end

	actionHandler:AddAction(self, "selectbox", handleSetCustomFilter, nil, "p")
	actionHandler:AddAction(self, "selectbox", handleClearCustomFilter, nil, "r")

	WG.smartselect = {}
	WG.smartselect.getIncludeBuildings = function()
		return selectBuildingsWithMobile
	end
	WG.smartselect.setIncludeBuildings = function(value)
		selectBuildingsWithMobile = value
	end
	WG.smartselect.getIncludeBuilders = function()
		return includeBuilders
	end
	WG.smartselect.setIncludeBuilders = function(value)
		includeBuilders = value
	end
	WG.smartselect.getIncludeResurrectors = function()
		return includeResurrectors
	end
	WG.smartselect.setIncludeResurrectors = function(value)
		includeResurrectors = value
	end
	WG.smartselect.getIncludeAntinuke = function()
		return includeAntinuke
	end
	WG.smartselect.setIncludeAntinuke = function(value)
		includeAntinuke = value
	end
	WG.smartselect.getIncludeRadar = function()
		return includeRadar
	end
	WG.smartselect.setIncludeRadar = function(value)
		includeRadar = value
	end
	WG.smartselect.getIncludeJammer = function()
		return includeJammer
	end
	WG.smartselect.setIncludeJammer = function(value)
		includeJammer = value
	end

	widget:ViewResize()
end

function widget:GetConfigData()
	return {
		selectBuildingsWithMobile = selectBuildingsWithMobile,
		includeNanosAsMobile = includeNanosAsMobile,
		includeBuilders = includeBuilders,
		includeResurrectors = includeResurrectors,
		includeAntinuke = includeAntinuke,
		includeRadar = includeRadar,
		includeJammer = includeJammer,
	}
end

function widget:SetConfigData(data)
	if data.selectBuildingsWithMobile ~= nil then
		selectBuildingsWithMobile = data.selectBuildingsWithMobile
	end
	if data.includeNanosAsMobile ~= nil then
		includeNanosAsMobile = data.includeNanosAsMobile
	end
	if data.includeBuilders ~= nil then
		includeBuilders = data.includeBuilders
	end
	if data.includeResurrectors ~= nil then
		includeResurrectors = data.includeResurrectors
	end
	if data.includeAntinuke ~= nil then
		includeAntinuke = data.includeAntinuke
	end
	if data.includeRadar ~= nil then
		includeRadar = data.includeRadar
	end
	if data.includeJammer ~= nil then
		includeJammer = data.includeJammer
	end
end

local versionNumber = 1.8

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "FactoryQ Manager",
		desc = "Saves and Loads Factory Queues. Load: Meta+[0-9], Save: Alt+Meta+[0-9] (v"
			.. string.format("%.1f", versionNumber)
			.. ")",
		author = "very_bad_soldier, Chronographer, Baldric",
		date = "Jul 6, 2008",
		license = "GNU GPL, v2 or later",
		layer = -9000,
		enabled = false,
		component = "factoryqueues",
	}
end

-- Localized functions for performance
local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min

-- Localized Spring API for performance
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetGameFrame = Spring.GetGameFrame
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetViewGeometry = Spring.GetViewGeometry
local spGetSelectedUnitsSorted = Spring.GetSelectedUnitsSorted
local CMD_REPEAT = CMD.REPEAT
local CMD_INSERT = CMD.INSERT
local CMD_REMOVE = CMD.REMOVE
local CMD_WAIT = CMD.WAIT
local CMD_OPT_INTERNAL = CMD.OPT_INTERNAL
local CMD_OPT_CTRL = CMD.OPT_CTRL
local CMD_OPT_ALT = CMD.OPT_ALT

--Changelog
--1.8: added: contextual hotkeys - load actions only fire/consume while the preset panel is shown and armed, so they fall through to other widgets otherwise; added 'factory_preset_toggle' action (tap to show/arm, tap again to hide).
--1.7: fixed: save unit presets by unit name not unitDefId
--1.6: added: support of quotas and 'alt' queued priority units in preset
--1.5: added repeat icon and bindable keybind actions to activate
--1.4: fixed text alignment, changed layer cause other widgets are eating events otherwise (e.g. smartselect)
--1.3: fixed for 0.83
--1.21:
--added: some speedups, but its still quite hungry will displaying menu

--1.2:
--added: "Repeat"-State gets saved. Repeating queues show up as green preset number labels, non-repeated in gray as usual
--added: Queues can be loaded by left-clicking on the preset box
--added: Queues get saved for each mod separately

local vsx, vsy = spGetViewGeometry()

local iboxOuterMargin = 3
local iboxWidth = 298
local iboxHeight = 40
local iboxHeightTitle = 50
local iboxIconBorder = 3
local ifontSizeTitle = 16
local ifontSizeGroup = 16
local ifontSizeUnitCount = 12
local ifontSizeModifed = 28
local iunitIconSpacing = 1
local ifontModifiedYOff = 16
local igroupLabelMargin = 30
local ititleTextXOff = 10
local ititleTextYOff = 10
local iunitCountXOff = 10.0
local iunitCountYOff = 5.0
local idrawY = 650

local igroupLabelXOff = 17
local igroupLabelYOff = 10

local drawFadeTime = 0.10
local loadedBorderDisplayTime = 1.0

local repeatIcon = "LuaUI/Images/repeat.png"
local SAVED_TEXT = BAR.I18N("ui.factoryqmanager.saved")
local LOADED_TEXT = BAR.I18N("ui.factoryqmanager.loaded")

--------------------------------------------------------------------------------
--INTERNAL USE
--------------------------------------------------------------------------------

---@type number
local totalTime = 0 -- real time, so the panel also works while the game is paused
local alpha = 0.0
local modifiedSaved = nil
local modifiedGroup = nil
local modifiedGroupTime = nil
local defaultScreenResY = 960 --dont change it, its just to keep the same absolute size i had while developing
local savedQueues = {} ---@type table<any, any>
local drawX = nil
local facRepeatIdx = "facq_repeat"
local facQuotaIdx = "facq_quotaMode"
local facQuota = "facq_quota"
local lastBoxX = nil
local lastBoxY = nil
local boxCoords = {}
local curModId = nil
local renderPresets = false
local loadEnabled = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local boxWidth = 0
local boxHeight = 0
local boxHeightTitle = 0
local boxIconBorder = 0

local fontSizeTitle
local fontSizeGroup
local fontSizeUnitCount
local fontSizeModifed

local unitIconSpacing
local fontModifiedYOff

local groupLabelXOff
local groupLabelYOff

local groupLabelMargin
local boxOuterMargin

local titleTextYOff
local titleTextXOff

local unitCountXOff
local unitCountYOff

local drawY
local calcScreenCoords
local RemoveBuildOrders
local getButtonUnderMouse
local ClearFactoryQueues
local getSingleFactory
local saveQueue
local loadQueue
local DrawBoxes
local DrawBoxGroup
local DrawBoxTitle
local SortQueueToUnits
local CalcDrawCoords
local UiUnit, UiElement

local font, gameStarted, selUnits

local udefTab = {}
local isFactory = {}
local unitName = {}
--local unitId = {}
for udid, ud in pairs(UnitDefs) do
	unitName[udid] = ud.name
	if ud.isFactory then
		isFactory[udid] = true
		udefTab[udid] = ud
	end
end

function calcScreenCoords()
	vsx, vsy = widgetHandler:GetViewSizes()

	local factor = vsy / defaultScreenResY

	boxWidth = mathFloor(iboxWidth * factor + 0.5)
	boxHeight = mathFloor(iboxHeight * factor + 0.5)
	repIcoSize = mathFloor(boxHeight * 0.3)
	boxHeightTitle = mathFloor(iboxHeightTitle * factor + 0.5)
	boxIconBorder = mathFloor(iboxIconBorder * factor + 0.5)

	fontSizeTitle = mathFloor(ifontSizeTitle * factor + 0.5)
	fontSizeGroup = mathFloor(ifontSizeGroup * factor + 0.5)
	fontSizeUnitCount = mathFloor(ifontSizeUnitCount * factor + 0.5)
	fontSizeModifed = mathFloor(ifontSizeModifed * factor + 0.5)

	unitIconSpacing = mathFloor(iunitIconSpacing * factor + 0.5)
	fontModifiedYOff = mathFloor(ifontModifiedYOff * factor + 0.5)

	groupLabelXOff = mathFloor(igroupLabelXOff * factor + 0.5)
	groupLabelYOff = mathFloor(igroupLabelYOff * factor + 0.5)

	groupLabelMargin = mathFloor(igroupLabelMargin * factor + 0.5)
	boxOuterMargin = mathFloor(iboxOuterMargin * factor + 0.5)

	titleTextYOff = mathFloor(ititleTextYOff * factor + 0.5)
	titleTextXOff = mathFloor(ititleTextXOff * factor + 0.5)

	unitCountXOff = mathFloor(iunitCountXOff * factor + 0.5)
	unitCountYOff = mathFloor(iunitCountYOff * factor + 0.5)

	drawY = mathFloor(idrawY * factor + 0.5)

	drawX = vsx - boxWidth
end

function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()

	font = WG.fonts.getFont(1, 1.5)

	UiUnit = WG.FlowUI.Draw.Unit
	UiElement = WG.FlowUI.Draw.Element

	calcScreenCoords()
end

function maybeRemoveSelf()
	if Spring.GetSpectatingState() and (spGetGameFrame() > 0 or gameStarted) then
		widgetHandler:RemoveWidget()
	end
end

function widget:GameStart()
	gameStarted = true
	maybeRemoveSelf()
end

function widget:PlayerChanged(playerID)
	maybeRemoveSelf()
end

function migratePresets(presets)
	if not presets then
		return
	end
	local toDelete = {}

	for key, defID in pairs(presets) do
		if type(key) == "number" then
			toDelete[#toDelete + 1] = key
		end
	end
	if #toDelete == 0 then
		return
	end
	Spring.Echo("FactoryQ Manager: Warning - Removed old presets. Newly saved presets will persist between games.")
	for _, oldKey in ipairs(toDelete) do
		presets[oldKey] = nil
	end
end

-- Included FactoryClear Lua widget
function RemoveBuildOrders(unitID, buildDefID, count)
	local opts = {}
	while count > 0 do
		if count >= 100 then
			opts = { "right", "ctrl", "shift" }
			count = count - 100
		elseif count >= 20 then
			opts = { "right", "ctrl" }
			count = count - 20
		elseif count >= 5 then
			opts = { "right", "shift" }
			count = count - 5
		else
			opts = { "right" }
			count = count - 1
		end
		spGiveOrderToUnit(unitID, -buildDefID, {}, opts)
	end
end

function getButtonUnderMouse(mx, my)
	local x1 = boxCoords.x
	if x1 == nil then
		return
	end
	local x2 = x1 + boxWidth
	local y1, y2
	for groupNo, ycoord in pairs(boxCoords) do
		if type(groupNo) == "number" then
			y1 = ycoord
			y2 = y1 - boxHeight

			if mx >= x1 and mx <= x2 and my <= y1 and my >= y2 then
				return groupNo
			end
		end
	end
	return nil
end

function widget:MousePress(x, y, button)
	--1 LMB, 3 RMB
	if button ~= 1 and button ~= 3 then
		return false
	end

	local btn = getButtonUnderMouse(x, y)
	if btn == nil then
		return false
	end

	local selUnit, unitDef = getSingleFactory()
	if selUnit == nil or not renderPresets then
		return false
	end

	if button == 1 then
		--LMB
		loadQueue(selUnit, unitDef, btn)
	elseif button == 3 then
		--RMB
		--saving disabled
		return false
		--	saveQueue(selUnit, unitDef, btn)
	end

	return true
end

function ClearFactoryQueues()
	local udTable = spGetSelectedUnitsSorted()
	for udidFac, uTable in pairs(udTable) do
		if isFactory[udidFac] then
			for _, uid in ipairs(uTable) do
				local queue = Spring.GetRealBuildQueue(uid)
				if queue ~= nil then
					for udid, buildPair in ipairs(queue) do
						local udid, count = next(buildPair, nil)
						RemoveBuildOrders(uid, udid, count)
					end
				end
			end
		end
	end
end
-- End of Included FactoryClear Lua widget

function getSingleFactory()
	selUnits = spGetSelectedUnits()

	--only do something when exactly ONE factory is selected to avoid execution by mistake
	if #selUnits ~= 1 then
		return nil, nil
	end

	local unitDefID = Spring.GetUnitDefID(selUnits[1])
	if not isFactory[unitDefID] then
		return nil, nil
	else
		local unitDef = udefTab[unitDefID]
		return selUnits[1], unitDef
	end
end

function orderToName(orderId)
	if orderId >= 0 then
		return nil
	else
		return unitName[-1 * orderId] or nil
	end
end

function nameToOrder(name)
	return UnitDefNames[name] and -1 * UnitDefNames[name].id or nil
end

function saveQueue(unitId, unitDef, groupNo)
	if savedQueues[curModId] == nil then
		savedQueues[curModId] = {}
	end
	if savedQueues[curModId][unitDef.name] == nil then
		savedQueues[curModId][unitDef.name] = {}
	end

	local unitQ = Spring.GetFactoryCommands(unitId, -1)
	local unitQuota = {}
	local unitQuotaIdx = false

	if WG.Quotas then
		local quotas = WG.Quotas.getQuotas()
		local quota = quotas[unitId]
		if quota then
			for quotaDefID, quotaCount in pairs(quota) do
				if quotaCount ~= 0 then
					name = unitName[quotaDefID]
					if name then
						unitQuota[name] = quotaCount
					end
				end
			end
		end
		unitQuotaIdx = WG.Quotas.isOnQuotaMode(unitId)
	end

	-- Quota-issued orders are saved separately but can't be distinguished from some player orders.
	-- When a player alt-enqueues a build order to the front, then, we distinguish it by counting.
	local quotaOrdersLeft = {}
	local function isQuotaOrder(cmd)
		if not (WG.Quotas and cmd.options.internal and cmd.options.alt) then
			return false
		end
		local quotaDefID = -cmd.id
		if not quotaOrdersLeft[quotaDefID] then
			quotaOrdersLeft[quotaDefID] = WG.Quotas.getQuotaOrderCount(unitId, quotaDefID)
		end
		if quotaOrdersLeft[quotaDefID] > 0 then
			quotaOrdersLeft[quotaDefID] = quotaOrdersLeft[quotaDefID] - 1
			return true
		end
		return false
	end

	for i = #unitQ, 1, -1 do
		if unitQ[i].id >= 0 or (unitQ[i].options.internal and not unitQ[i].options.alt) or isQuotaOrder(unitQ[i]) then
			table.remove(unitQ, i) -- We don't want to save these commands
		else
			unitQ[i].name = orderToName(unitQ[i].id)
			unitQ[i].id = nil
		end
	end
	if #unitQ <= 0 and next(unitQuota) == nil then
		--queue is empty -> signal to delete preset
		savedQueues[curModId][unitDef.name][groupNo] = nil
	else
		savedQueues[curModId][unitDef.name][groupNo] = unitQ
		savedQueues[curModId][unitDef.name][groupNo][facQuota] = unitQuota
		savedQueues[curModId][unitDef.name][groupNo][facRepeatIdx] =
			select(4, Spring.GetUnitStates(unitId, false, true)) -- 4=repeat
		savedQueues[curModId][unitDef.name][groupNo][facQuotaIdx] = unitQuotaIdx
	end

	modifiedGroup = groupNo
	modifiedGroupTime = totalTime
	modifiedSaved = true

	--force box coords table refresh
	lastBoxX = nil
	lastBoxY = nil
end

-- Whether any unit of a preset exists in this game
local function isPresetUsable(queue)
	for i = 1, #queue do
		if nameToOrder(queue[i].name) then
			return true
		end
	end
	return WG.Quotas ~= nil and queue[facQuota] ~= nil and next(quotaByID(queue[facQuota])) ~= nil
end

function loadQueue(unitId, unitDef, groupNo)
	if savedQueues[curModId] == nil or savedQueues[curModId][unitDef.name] == nil then
		--there are no queues for this factory type
		return
	end

	local queue = savedQueues[curModId][unitDef.name][groupNo]
	if queue ~= nil and isPresetUsable(queue) then
		modifiedGroup = groupNo
		modifiedGroupTime = totalTime
		modifiedSaved = false
		ClearFactoryQueues()

		if #queue > 0 then
			local insertPos = 0
			for i = 1, #queue do
				local cmd = queue[i]
				local cmdID = nameToOrder(cmd.name)
				if cmdID and cmd.options.alt then
					insertPos = insertPos + 1
					local opts = CMD_OPT_ALT + CMD_OPT_INTERNAL
					spGiveOrderToUnit(
						unitId,
						CMD_INSERT,
						{ insertPos - 1, cmdID, opts, unpack(cmd.params) },
						CMD_OPT_ALT + CMD_OPT_CTRL
					)
				elseif cmdID then
					spGiveOrderToUnit(unitId, cmdID, cmd.params, 0)
				end
			end
		end
		spGiveOrderToUnit(unitId, CMD_REMOVE, CMD_WAIT, CMD_OPT_ALT + CMD_OPT_CTRL)

		--set factory to repeat on/off
		local repVal = 1
		if queue[facRepeatIdx] == false then
			repVal = 0
		end
		spGiveOrderToUnit(unitId, CMD_REPEAT, { repVal }, 0)

		if WG.Quotas and queue[facQuota] then
			local quotas = WG.Quotas.getQuotas()
			local quotaTable = {}
			for quotaNames, quotaCount in pairs(queue[facQuota]) do
				local udid = UnitDefNames[quotaNames] and UnitDefNames[quotaNames].id or nil
				if udid then
					quotaTable[udid] = quotaCount
				end
			end
			quotas[unitId] = quotaTable

			--set factory to quota mode on/off
			local quotaVal = 1
			if queue[facQuotaIdx] == false then
				quotaVal = 0
			end
			spGiveOrderToUnit(unitId, GameCMD.QUOTA_BUILD_TOGGLE, { quotaVal }, 0)
		end
	end
end

local function factoryPresetKeyHandler(_, _, args)
	args = args or {}
	local mode = args[1]

	local key = args[2]
	local selUnit, unitDef = getSingleFactory()
	local gr = tonumber(key)

	if selUnit == nil or widgetHandler:IsComponentHidden("factoryqueues") then
		return false
	end

	if mode == "save" then
		saveQueue(selUnit, unitDef, gr)
		return true
	elseif mode == "load" then
		-- only act on (and consume) the load hotkey while the preset panel is shown AND the load has been armed
		if not (renderPresets and loadEnabled) then
			return false
		end
		loadQueue(selUnit, unitDef, gr)
		return true
	end

	return false
end

local function factoryPresetShow(_, _, _, _, _, release)
	if not release then
		renderPresets = true
		loadEnabled = true
	else
		renderPresets = false
		loadEnabled = false
	end
	return false
end

-- Contextual show/arm handler (action: factory_preset_toggle).
-- State machine (renderPresets, loadEnabled):
--   press   while not shown          -> show the panel            (true, false)
--   release while shown & not armed  -> arm the load hotkeys      (true, true)
--   press   while shown              -> nothing but the load hotkeys are armed
--   release while shown & armed      -> hide panel & disarm       (false, false)
local function factoryPresetToggle(_, _, _, _, _, release)
	if getSingleFactory() == nil then
		return false
	end

	if not release then
		if not renderPresets then
			renderPresets = true
		end
	else
		if renderPresets then
			if not loadEnabled then
				loadEnabled = true
			else
				renderPresets = false
				loadEnabled = false
			end
		end
	end

	return false
end

function CalcDrawCoords(unitId, heightAll)
	local xw, yw, zw = Spring.GetUnitViewPosition(unitId)
	local x, y, _ = Spring.WorldToScreenCoords(xw, yw, zw)

	if x + boxWidth - 1 > vsx then
		x = x - boxWidth
	end
	if y - heightAll < 0 then
		y = y + heightAll
	end

	local staticPos = false
	if x < 0 or x + boxWidth > vsx then
		staticPos = true
	end

	if y - heightAll < 0 or y > vsy then
		staticPos = true
	end

	if staticPos then
		y = drawY
		x = drawX
	end

	return x, y
end

function DrawBoxTitle(x, y, alpha, unitDef, selUnit)
	UiElement(x, y - boxHeightTitle, x + boxWidth, y, 1, 1, 1, 0, 1, 1, 0, 1, WG.FlowUI.clampedOpacity)
	gl.Color(1, 1, 1, 1)

	UiUnit(
		x + boxIconBorder,
		y - boxHeightTitle + boxIconBorder,
		x + boxHeightTitle,
		y - boxIconBorder,
		nil,
		1,
		1,
		1,
		1,
		0.08,
		nil,
		nil,
		"#" .. unitDef.id
	)
	local text = unitDef.translatedHumanName

	font:Begin()
	font:SetTextColor(0.5, 1, 0.5, alpha or 1)
	font:Print(text, x + boxHeightTitle + titleTextXOff, y - boxHeightTitle / 2.0 - titleTextYOff, fontSizeTitle, "nd0")
	font:End()
end

function SortQueueToUnits(queue)
	local units = {}
	for i = 1, #queue do
		local entity = queue[i]
		if type(entity) == "table" then
			if entity.name then
				local idx = UnitDefNames[entity.name] and UnitDefNames[entity.name].id or nil
				if idx then
					local queuedunit = units[idx]
					if not queuedunit then
						queuedunit = { alt = 0, normal = 0 }
						units[idx] = queuedunit
					end
					local isAlt = entity.options and entity.options.alt
					if isAlt then
						queuedunit.alt = queuedunit.alt + 1
					else
						queuedunit.normal = queuedunit.normal + 1
					end
				end
			end
		end
	end
	return units
end

function quotaByID(quota)
	local quotaIDs = {}
	for unitQuotaName, unitQuotaCount in pairs(quota) do
		if unitQuotaCount ~= 0 then
			local defID = UnitDefNames[unitQuotaName] and UnitDefNames[unitQuotaName].id or nil
			if defID then
				quotaIDs[defID] = unitQuotaCount
			end
		end
	end
	return quotaIDs
end

function DrawBoxGroup(x, y, yOffset, unitDef, selUnit, alpha, groupNo, queue)
	local xOff = 0
	local loadedBorderWidth = 1

	--if units == nil then
	local units = SortQueueToUnits(queue)
	local quota = quotaByID(queue[facQuota]) -- already in a sorted table
	--end
	--Draw "loaded" border
	if modifiedGroup == groupNo and modifiedGroupTime > totalTime - loadedBorderDisplayTime then
		if modifiedSaved == true then
			gl.Color(1, 0, 0, mathMin(alpha, 1.0))
		else
			gl.Color(0, 1, 0, mathMin(alpha, 1.0))
		end
		gl.Rect(
			x - loadedBorderWidth,
			y + loadedBorderWidth,
			x + boxWidth + loadedBorderWidth,
			y - boxHeight - loadedBorderWidth
		)
	end

	--Draw Background Box
	UiElement(x, y - boxHeight, x + boxWidth, y, 0, 1, 1, 1, 1, 1, 1, 1, WG.FlowUI.clampedOpacity)
	--UiElement(x + boxIconBorder, y - boxHeight + 3, x + groupLabelMargin, y - 3, 1, 1, 1, 1)
	--gl.Color(0, 0, 0, mathMin(alpha, 0.6))
	--gl.Rect(x, y, x + boxWidth, y - boxHeight)
	--if queue[facRepeatIdx] == nil or queue[facRepeatIdx] == true then
	--	gl.Color(0.0, 0.7, 0.0, mathMin(alpha or 1, 0.5))
	--else
	--	gl.Color(0.7, 0.7, 0.7, mathMin(alpha or 1, 0.5))
	--end
	--gl.Rect(x + boxIconBorder, y - 3, x + groupLabelMargin, y - boxHeight + 3)

	font:Begin()
	--Draw group Label
	if queue[facQuotaIdx] and queue[facQuotaIdx] == true then
		font:SetTextColor(1, 0.51, 0.745, alpha or 1)
	elseif queue[facRepeatIdx] == nil or queue[facRepeatIdx] == true then
		font:SetTextColor(0, 1, 0, alpha or 1)
	else
		font:SetTextColor(1, 1, 1, alpha or 1)
	end

	font:Print(groupNo, x + groupLabelXOff, y - boxHeight / 2.0 - groupLabelYOff, fontSizeGroup, "cdn")
	xOff = xOff + groupLabelMargin
	if queue[facRepeatIdx] == false then
		for k, unitCounts in pairs(units) do
			local altCount = unitCounts.alt
			local normalCount = unitCounts.normal
			local unitCount = altCount + normalCount
			if unitCount == 0 then
				break
			end
			if x + boxHeight + boxIconBorder + xOff + unitCountXOff + unitIconSpacing > x + boxWidth then
				font:SetTextColor(1, 1, 1, alpha)
				font:Print("...", x + xOff + unitCountXOff, y - boxHeight + unitCountYOff, fontSizeUnitCount, "nd")
				break
			else
				gl.Color(0.8, 0.8, 0.8, 1)
				UiUnit(
					x + boxIconBorder + xOff,
					y - boxHeight + boxIconBorder,
					x + boxHeight - boxIconBorder + xOff,
					y - boxIconBorder,
					nil,
					1,
					1,
					1,
					1,
					0.08,
					nil,
					nil,
					"#" .. k
				)
				font:SetTextColor(1, 1, 1, alpha)
				font:Print(
					unitCount,
					x + (boxHeight * 0.5) - boxIconBorder + xOff,
					y - boxHeight + unitCountYOff,
					fontSizeUnitCount,
					"cndo"
				)
			end
			xOff = xOff + boxHeight - boxIconBorder - boxIconBorder + unitIconSpacing
		end
	elseif queue[facRepeatIdx] == true then
		for k, unitCounts in pairs(units) do
			local altCount = unitCounts.alt
			if altCount ~= 0 then
				if x + boxHeight + boxIconBorder + xOff + unitCountXOff + unitIconSpacing > x + boxWidth then
					font:SetTextColor(1, 1, 1, alpha)
					font:Print("...", x + xOff + unitCountXOff, y - boxHeight + unitCountYOff, fontSizeUnitCount, "nd")
					break
				else
					gl.Color(0.8, 0.8, 0.8, 1)
					UiUnit(
						x + boxIconBorder + xOff,
						y - boxHeight + boxIconBorder,
						x + boxHeight - boxIconBorder + xOff,
						y - boxIconBorder,
						nil,
						1,
						1,
						1,
						1,
						0.08,
						nil,
						nil,
						"#" .. k
					)
					font:SetTextColor(1, 1, 1, alpha)
					font:Print(
						altCount,
						x + (boxHeight * 0.5) - boxIconBorder + xOff,
						y - boxHeight + unitCountYOff,
						fontSizeUnitCount,
						"cndo"
					)
				end
				xOff = xOff + boxHeight - boxIconBorder - boxIconBorder + unitIconSpacing
			end
		end
		for k, unitCounts in pairs(units) do
			local normalCount = unitCounts.normal
			if normalCount ~= 0 then
				if x + boxHeight + boxIconBorder + xOff + unitCountXOff + unitIconSpacing > x + boxWidth then
					font:SetTextColor(1, 1, 1, alpha)
					font:Print("...", x + xOff + unitCountXOff, y - boxHeight + unitCountYOff, fontSizeUnitCount, "nd")
					break
				else
					gl.Color(0.8, 0.8, 0.8, 1)
					local x1 = x + boxIconBorder + xOff
					local y1 = y - boxHeight + boxIconBorder
					local x2 = x + boxHeight - boxIconBorder + xOff
					local y2 = y - boxIconBorder
					UiUnit(x1, y1, x2, y2, nil, 1, 1, 1, 1, 0.08, nil, nil, "#" .. k)
					gl.Color(1, 1, 1, 0.8)
					UiUnit(x2 - repIcoSize, y2 - repIcoSize, x2, y2, nil, 1, 1, 1, 1, 0.08, nil, nil, repeatIcon)
					font:SetTextColor(1, 1, 1, alpha)
					font:Print(
						normalCount,
						x + (boxHeight * 0.5) - boxIconBorder + xOff,
						y - boxHeight + unitCountYOff,
						fontSizeUnitCount,
						"cndo"
					)
				end
				xOff = xOff + boxHeight - boxIconBorder - boxIconBorder + unitIconSpacing
			end
		end
	end

	for unitQuotaID, unitQuotaCount in pairs(quota) do
		if unitQuotaCount ~= 0 then
			if x + boxHeight + boxIconBorder + xOff + boxHeight + unitIconSpacing > x + boxWidth then
				font:SetTextColor(1, 1, 1, alpha)
				font:Print("...", x + xOff + unitCountXOff, y - boxHeight + unitCountYOff, fontSizeUnitCount, "nd")
				break
			else
				gl.Color(0.8, 0.8, 0.8, 1)
				UiUnit(
					x + boxIconBorder + xOff,
					y - boxHeight + boxIconBorder,
					x + boxHeight - boxIconBorder + xOff,
					y - boxIconBorder,
					nil,
					1,
					1,
					1,
					1,
					0.08,
					nil,
					nil,
					"#" .. unitQuotaID
				)
				font:SetTextColor(1, 0.51, 0.745, alpha)
				font:Print(
					unitQuotaCount,
					x + (boxHeight * 0.5) - boxIconBorder + xOff,
					y - boxHeight + unitCountYOff,
					fontSizeUnitCount,
					"cndo"
				)
			end
			xOff = xOff + boxHeight - boxIconBorder - boxIconBorder + unitIconSpacing
		end
	end

	--draw "loaded" text
	if modifiedGroup == groupNo and modifiedGroupTime > totalTime - loadedBorderDisplayTime then
		local lText = LOADED_TEXT
		if modifiedSaved == true then
			lText = SAVED_TEXT
		end
		font:SetTextColor(0.9, 0.9, 0.9, alpha)
		font:Print(
			lText,
			x + (boxWidth + 0.5) / 2,
			y - (boxHeight + 0.5) / 2 - fontModifiedYOff,
			fontSizeModifed,
			"cnd"
		)
	end
	font:End()
	gl.Color(1, 1, 1, 1)
end

local function clearBoxCoords()
	boxCoords = {}
	--force box coords table refresh
	lastBoxX = nil
	lastBoxY = nil
end

function DrawBoxes()
	local selUnit, unitDef = getSingleFactory()
	if selUnit == nil and unitDef == nil then
		clearBoxCoords()
		return
	end

	local itemCount = 0
	if savedQueues[curModId] ~= nil and savedQueues[curModId][unitDef.name] ~= nil then
		itemCount = #savedQueues[curModId][unitDef.name]
	end
	local heightAll = boxHeightTitle + itemCount * (boxHeight + boxOuterMargin)

	local x, y, _ = CalcDrawCoords(selUnit, heightAll)

	local coordsChanged = false
	if x ~= lastBoxX or y ~= lastBoxY then
		coordsChanged = true
	end
	lastBoxY = y
	lastBoxX = x

	DrawBoxTitle(x, y, alpha, unitDef, selUnit)

	if savedQueues[curModId] == nil or savedQueues[curModId][unitDef.name] == nil then
		clearBoxCoords()
		return
	end

	--save box x coord
	boxCoords.x = x

	local yOffset = 0
	local k = 1
	local first = true
	while k < 10 do
		local q = savedQueues[curModId][unitDef.name][k]
		if q ~= nil then
			local height = boxHeight
			if first == true then
				height = boxHeightTitle
			end
			yOffset = yOffset - height
			DrawBoxGroup(x, y + yOffset, yOffset, unitDef, selUnit, alpha, k, q)
			first = false
		end

		--update box coord table if needed
		if coordsChanged == true then
			if q == nil then
				boxCoords[k] = nil
			else
				boxCoords[k] = y + yOffset
			end
		end

		if k == 0 then
			break
		elseif k == 9 then
			k = 0
		else
			k = k + 1
		end
	end
end

function widget:Initialize()
	if Spring.IsReplay() or spGetGameFrame() > 0 then
		maybeRemoveSelf()
	end
	widget:ViewResize()

	curModId = string.upper(Game.gameShortName or "")
	migratePresets(savedQueues[curModId]) -- remove old presets that were saved by version < 1.7 which used numeric unitDefID instead of names

	widgetHandler:AddAction("factory_preset", factoryPresetKeyHandler, nil, "p")
	widgetHandler:AddAction("factory_preset_show", factoryPresetShow, nil, "pr")
	widgetHandler:AddAction("factory_preset_toggle", factoryPresetToggle, nil, "pr")
end

function widget:Update(dt)
	totalTime = totalTime + dt

	-- reset the show/arm state whenever a single factory is no longer selected
	if (renderPresets or loadEnabled) and getSingleFactory() == nil then
		renderPresets = false
		loadEnabled = false
	end

	if renderPresets then
		-- meta (space)
		if alpha < 1.0 then
			alpha = alpha + dt / drawFadeTime
			alpha = mathMin(1.0, alpha)
		end
	else
		if alpha > 0.0 then
			alpha = alpha - dt / drawFadeTime
			alpha = mathMax(0.0, alpha)
		end
	end
end

function widget:DrawScreen()
	if alpha > 0.0 then
		DrawBoxes()
	else
		clearBoxCoords()
	end
end

--save / load to config file
function widget:GetConfigData()
	return savedQueues
end

function widget:SetConfigData(data)
	if data ~= nil then
		savedQueues = data
	end
end

function widget:Shutdown()
	widgetHandler:RemoveAction("factory_preset")
	widgetHandler:RemoveAction("factory_preset_show")
	widgetHandler:RemoveAction("factory_preset_toggle")
end

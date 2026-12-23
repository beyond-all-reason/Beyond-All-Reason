local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Share Unit Command",
		desc = "Draws the target preview for the Share Unit command (see luarules/gadgets/cmd_share_unit.lua). Target the command on any allied unit to share to its owning player.",
		author = "SuperKitowiec",
		date = "2024",
		license = "GNU GPL, v2 or later",
		version = 1.0,
		layer = 0,
		enabled = true,
		handler = true,
	}
end

--------------------------------------------------------------------------------
--vars
--------------------------------------------------------------------------------
local aoeLineWidthMult = 100
local circleDivs = 96
local numAoECircles = 5
local circleList
local secondPart = 0
local mouseDistance = 1000
local range = 200

-- queued share orders are marked with the share icon, in the target team's color
local shareIconTexture = "luaui/images/advplayerslist/share.dds"
local shareIconSize = 16 -- world units, half width
local shareIconAlpha = 0.85
local shareIconHeight = 24 -- above the spot where the unit is shared
local queueRefreshInterval = 0.1
local queueRefreshTimer = queueRefreshInterval
local shareQueues = {} -- unitID -> command queue, for selected units that have a share order queued
local selectedSet = {} -- unitID -> true
local trackedUnits = {} -- unitID -> true, selected units that have a share order or were just given one

--------------------------------------------------------------------------------
--speedups
--------------------------------------------------------------------------------
local GetUnitsInCylinder = Spring.GetUnitsInCylinder
local GetMyTeamID = Spring.GetLocalTeamID
local GetUnitTeam = Spring.GetUnitTeam
local GetTeamAllyTeamID = Spring.GetTeamAllyTeamID
local I18N = BAR.I18N
local GetTeamColor = Spring.GetTeamColor
local GetActiveCommand = Spring.GetActiveCommand
local GetCameraPosition = Spring.GetCameraPosition
local GetMouseState = Spring.GetMouseState
local TraceScreenRay = Spring.TraceScreenRay
local GetPlayerList = Spring.GetPlayerList
local GetPlayerInfo = Spring.GetPlayerInfo
local GetGameRulesParam = Spring.GetGameRulesParam
local GetSelectedUnits = Spring.GetSelectedUnits
local GetUnitCommands = Spring.GetUnitCommands
local GetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local GetUnitPosition = Spring.GetUnitPosition
local GetFeaturePosition = Spring.GetFeaturePosition
local ValidUnitID = Spring.ValidUnitID
local IsGUIHidden = Spring.IsGUIHidden
local GiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local PlaySoundFile = Spring.PlaySoundFile
local maxUnits = Game.maxUnits

local glBeginEnd = gl.BeginEnd
local glCallList = gl.CallList
local glCreateList = gl.CreateList
local glColor = gl.Color
local glDeleteList = gl.DeleteList
local glLineWidth = gl.LineWidth
local glPopMatrix = gl.PopMatrix
local glPushMatrix = gl.PushMatrix
local glScale = gl.Scale
local glTranslate = gl.Translate
local glVertex = gl.Vertex
local glDepthTest = gl.DepthTest
local glBillboard = gl.Billboard
local glTexture = gl.Texture
local glTexRect = gl.TexRect
local GL_LINE_LOOP = GL.LINE_LOOP

local PI = math.pi
local cos = math.cos
local sin = math.sin
local floor = math.floor
local sqrt = math.sqrt
local max = math.max

local defaultColor
local textScale = 1 -- the label's size and distance from the cursor: 1080p's times this

local cmdQuickShareToTargetId = GameCMD.SHARE_UNIT
local myTeamID = GetMyTeamID()
local myAllyTeamID = GetTeamAllyTeamID(myTeamID)

local function tablelength(T)
	local count = 0
	for _ in pairs(T) do
		count = count + 1
	end
	return count
end

local function getSecondPart(offset)
	local result = secondPart + (offset or 0)
	return result - floor(result)
end

local function unitCircleVertices()
	for i = 1, circleDivs do
		local theta = 2 * PI * i / circleDivs
		glVertex(cos(theta), 0, sin(theta))
	end
end

local function drawUnitCircle()
	glBeginEnd(GL_LINE_LOOP, unitCircleVertices)
end

local function setupDisplayLists()
	circleList = glCreateList(drawUnitCircle)
end

local function deleteDisplayLists()
	glDeleteList(circleList)
end

local function drawCircle(x, y, z, radius)
	glPushMatrix()
	glTranslate(x, y, z)
	glScale(radius, radius, radius)

	glCallList(circleList)

	glPopMatrix()
end

local function getMouseTargetPosition()
	local mx, my = GetMouseState()
	local mouseTargetType, mouseTarget = TraceScreenRay(mx, my)
	if mouseTarget and mouseTargetType then
		if mouseTargetType == "ground" then
			return mouseTarget[1], mouseTarget[2], mouseTarget[3]
		elseif mouseTargetType == "unit" then
			local _, coordinates = TraceScreenRay(mx, my, true)
			if coordinates then
				return coordinates[1], coordinates[2], coordinates[3], mouseTarget
			else
				return nil, nil, nil, mouseTarget
			end
		elseif mouseTargetType == "feature" then
			local _, coordinates = TraceScreenRay(mx, my, true)
			if coordinates then
				return coordinates[1], coordinates[2], coordinates[3]
			end
		else
			return nil
		end
	else
		return nil
	end
end

local function getMouseDistance()
	local cx, cy, cz = GetCameraPosition()
	local mx, my, mz = getMouseTargetPosition()
	if not mz then
		return nil
	end
	local dx = cx - mx
	local dy = cy - my
	local dz = cz - mz
	return sqrt(dx * dx + dy * dy + dz * dz)
end

local function getTeamColorWithAlpha(teamId)
	local tred, tgreen, tblue = GetTeamColor(teamId)
	return { tred, tgreen, tblue, 1 }
end

local function drawAoE(tx, ty, tz, selectedTeam)
	--local color = selectedTeam and getTeamColorWithAlpha(selectedTeam) or defaultColor
	local color = defaultColor

	mouseDistance = getMouseDistance() or 1000
	glLineWidth(max(aoeLineWidthMult * range / mouseDistance, 0.5))

	for i = 1, numAoECircles do
		local proportion = i / (numAoECircles + 1)
		local radius = range * proportion
		local alpha = color[4] * (1 - proportion) / (1 - proportion) * (1 - getSecondPart(0))
		glColor(color[1], color[2], color[3], alpha)
		drawCircle(tx, ty, tz, radius)
	end

	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

local function findPlayerName(teamId)
	local name = ""
	if GetGameRulesParam("ainame_" .. teamId) then
		name = I18N("ui.playersList.aiName", { name = GetGameRulesParam("ainame_" .. teamId) })
	else
		local players = GetPlayerList(teamId)
		name = (#players > 0) and GetPlayerInfo(players[1], false) or "------"

		for _, pID in ipairs(players) do
			local pname, active, isspec = GetPlayerInfo(pID, false)
			if active and not isspec then
				name = pname
				break
			end
		end
	end
	return name
end

local function colourNames(teamId)
	if tonumber(teamId) < 0 then
		return ""
	end
	local nameColourR, nameColourG, nameColourB, _ = Spring.GetTeamColor(teamId)
	return BAR.Utilities.Color.ToString(nameColourR, nameColourG, nameColourB)
end

local function drawName(teamId)
	local mouseX, mouseY = GetMouseState()
	local textY = mouseY + 40 * textScale
	local textSize = 20 * textScale

	if teamId then
		font:Begin()
		font:SetTextColor(defaultColor)
		font:SetOutlineColor({ 0, 0, 0, 1 })
		font:Print(
			I18N("ui.quickShareToTarget.shareTo", {
				playerColor = colourNames(teamId),
				player = findPlayerName(teamId),
			}),
			mouseX,
			textY,
			textSize,
			"con"
		)
		font:End()
	else
		font:Begin()
		font:SetTextColor(defaultColor)
		font:SetOutlineColor({ 0, 0, 0, 1 })
		font:Print(I18N("ui.quickShareToTarget.noTarget"), mouseX, textY, textSize, "con")
		font:End()
	end
end

local function isAlly(unitTeamId)
	return unitTeamId ~= myTeamID and GetTeamAllyTeamID(unitTeamId) == myAllyTeamID
end

local function findTeamInArea(x, z)
	local foundUnits = GetUnitsInCylinder(x, z, range, -3)

	if #foundUnits < 1 then
		return nil
	end

	local unitTeamCounters = {}

	for _, unitId in ipairs(foundUnits) do
		local unitTeamId = GetUnitTeam(unitId)
		if unitTeamId ~= myTeamID then
			unitTeamId = tostring(unitTeamId)
			if unitTeamCounters[unitTeamId] == nil then
				unitTeamCounters[unitTeamId] = 1
			else
				unitTeamCounters[unitTeamId] = unitTeamCounters[unitTeamId] + 1
			end
		end
	end

	if tablelength(unitTeamCounters) < 1 then
		return nil
	end

	local selectedTeam
	for unitTeamId, count in pairs(unitTeamCounters) do
		if selectedTeam == nil then
			selectedTeam = unitTeamId
		elseif count > unitTeamCounters[selectedTeam] then
			selectedTeam = unitTeamId
		end
	end
	return selectedTeam
end

-- whether the mouse was over the interface last frame: few panels have IsAbove, but over themselves
-- they set the normal cursor in their DrawScreen (in place of this command's), read after all of them
local overInterface = false

function widget:DrawScreenPost()
	local _, cmd = GetActiveCommand()
	overInterface = cmd == cmdQuickShareToTargetId and Spring.GetMouseCursor() == "cursornormal"
end

local function getSelectedTeam()
	local _, cmd, _ = GetActiveCommand()

	if cmd ~= cmdQuickShareToTargetId then
		return nil
	end

	-- over the interface (a player list takes clicks on its players itself): no world target
	local mx, my = GetMouseState()
	if overInterface or widgetHandler:IsAbove(mx, my) then
		return nil
	end

	local tx, ty, tz, targetUnitID = getMouseTargetPosition()

	if not tx and not targetUnitID then
		return nil
	end

	local selectedTeam
	if targetUnitID then
		local targetUnitTeamID = GetUnitTeam(targetUnitID)
		if isAlly(targetUnitTeamID) then
			selectedTeam = targetUnitTeamID
		end
	else
		selectedTeam = findTeamInArea(tx, tz)
	end

	return tx, ty, tz, selectedTeam
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID ~= cmdQuickShareToTargetId then
		return false
	end

	local targetTeamID
	if #cmdParams == 1 then
		targetTeamID = GetUnitTeam(cmdParams[1])
	elseif #cmdParams == 3 then
		targetTeamID = tonumber(findTeamInArea(cmdParams[1], cmdParams[3]))
	end

	if targetTeamID and isAlly(targetTeamID) then
		GiveOrderToUnitArray(GetSelectedUnits(), cmdQuickShareToTargetId, { targetTeamID }, cmdOptions)
		PlaySoundFile("beep4", 1, "ui")
	else
		PlaySoundFile("FailedCommand", 1, "ui")
		Spring.Echo(I18N("ui.quickShareToTarget.noTarget"))
	end
	return true -- always consume, the raw target params are not a valid order
end

-- position a command in the queue points at, nil if it has none
local function getCommandPosition(cmd)
	local params = cmd.params
	local paramCount = #params
	if paramCount >= 3 then
		return params[1], params[2], params[3]
	elseif paramCount == 1 then
		local targetID = params[1]
		if targetID >= maxUnits then
			return GetFeaturePosition(floor(targetID - maxUnits))
		elseif ValidUnitID(targetID) then
			return GetUnitPosition(targetID)
		end
	end
end

-- for factories this is the queue given to the units they build
local function hasShareOrder(unitID)
	local index = 1
	local cmdID = GetUnitCurrentCommand(unitID, index)
	while cmdID do
		if cmdID == cmdQuickShareToTargetId then
			return true
		end
		index = index + 1
		cmdID = GetUnitCurrentCommand(unitID, index)
	end
	return false
end

local function trackUnit(unitID)
	if not next(trackedUnits) then
		widgetHandler:UpdateWidgetCallIn("Update", widget)
	end
	trackedUnits[unitID] = true
	queueRefreshTimer = queueRefreshInterval -- read its queue on the next Update
end

local function untrackUnit(unitID)
	trackedUnits[unitID] = nil
	shareQueues[unitID] = nil
end

local function refreshShareQueues()
	for unitID in pairs(trackedUnits) do
		if hasShareOrder(unitID) then
			shareQueues[unitID] = GetUnitCommands(unitID, -1)
		else
			untrackUnit(unitID)
		end
	end
	if not next(trackedUnits) then
		widgetHandler:RemoveWidgetCallIn("Update", widget)
	end
end

function widget:SelectionChanged(selectedUnits)
	local previousSet = selectedSet
	selectedSet = {}
	for i = 1, #selectedUnits do
		local unitID = selectedUnits[i]
		selectedSet[unitID] = true
		if not previousSet[unitID] and hasShareOrder(unitID) then
			trackUnit(unitID)
		end
	end
	for unitID in pairs(trackedUnits) do
		if not selectedSet[unitID] then
			untrackUnit(unitID)
		end
	end
end

-- called before the order is in the queue
function widget:UnitCommand(unitID, _, _, cmdID, cmdParams)
	if
		selectedSet[unitID]
		and (cmdID == cmdQuickShareToTargetId or (cmdID == CMD.INSERT and cmdParams[2] == cmdQuickShareToTargetId))
	then
		trackUnit(unitID)
	end
end

local function drawShareIcon(x, y, z, teamID)
	local r, g, b = GetTeamColor(teamID)
	glPushMatrix()
	glTranslate(x, y + shareIconHeight, z)
	glBillboard()
	glColor(r or 1, g or 1, b or 1, shareIconAlpha)
	glTexture(shareIconTexture)
	glTexRect(-shareIconSize, -shareIconSize, shareIconSize, shareIconSize)
	glTexture(false)
	glPopMatrix()
end

local function drawShareQueueIcons()
	glDepthTest(false)
	for unitID, commands in pairs(shareQueues) do
		local px, py, pz = GetUnitPosition(unitID)
		for i = 1, #commands do
			local cmd = commands[i]
			if cmd.id == cmdQuickShareToTargetId then
				local targetTeamID = cmd.params[1]
				if targetTeamID and px then
					drawShareIcon(px, py, pz, targetTeamID)
				end
			else
				local x, y, z = getCommandPosition(cmd)
				if x then
					px, py, pz = x, y, z
				end
			end
		end
	end
	glColor(1, 1, 1, 1)
	glDepthTest(true)
end

function widget:Update(dt)
	queueRefreshTimer = queueRefreshTimer + dt
	if queueRefreshTimer >= queueRefreshInterval then
		queueRefreshTimer = 0
		refreshShareQueues()
	end
end

function widget:DrawWorld()
	if next(shareQueues) and not IsGUIHidden() then
		drawShareQueueIcons()
	end

	local targetX, targetY, targetZ, selectedTeam = getSelectedTeam()

	if not targetX then
		return
	end

	drawAoE(targetX, targetY + 10, targetZ, selectedTeam)
end

function widget:DrawScreen()
	local targetX, _, _, selectedTeam = getSelectedTeam()

	if not targetX then
		return
	end

	drawName(selectedTeam)
end

function widget:ViewResize()
	local _, vsy = Spring.GetViewGeometry()
	textScale = (vsy / 1080) * Spring.GetConfigFloat("ui_scale", 1)
	font = WG.fonts.getFont(2, 1.5)
end

local function hasAllies()
	local gaiaTeamID = Spring.GetGaiaTeamID()
	for _, teamID in ipairs(Spring.GetTeamList(myAllyTeamID) or {}) do
		if teamID ~= myTeamID and teamID ~= gaiaTeamID then
			return true
		end
	end
	return false
end

-- a player without allies has nobody to share with; Update only runs while a unit is tracked
local sharingCallIns =
	{ "SelectionChanged", "UnitCommand", "CommandNotify", "DrawWorld", "DrawScreen", "DrawScreenPost" }
local sharingEnabled = true

local function updateSharingEnabled()
	local enabled = Spring.GetSpectatingState() or hasAllies()
	if enabled == sharingEnabled then
		return
	end
	sharingEnabled = enabled
	for i = 1, #sharingCallIns do
		if enabled then
			widgetHandler:UpdateWidgetCallIn(sharingCallIns[i], widget)
		else
			widgetHandler:RemoveWidgetCallIn(sharingCallIns[i], widget)
		end
	end
	if enabled then
		widget:SelectionChanged(GetSelectedUnits())
	end
end

function widget:PlayerChanged()
	myTeamID = GetMyTeamID()
	myAllyTeamID = GetTeamAllyTeamID(myTeamID)
	updateSharingEnabled()
end

function widget:Initialize()
	widget:ViewResize()
	defaultColor = { 0.88, 0.88, 0.88, 1 }
	setupDisplayLists()

	widgetHandler:RegisterUnitCommand(widget, cmdQuickShareToTargetId)
	widgetHandler:RegisterUnitCommand(widget, CMD.INSERT)
	widgetHandler:RemoveWidgetCallIn("Update", widget)
	updateSharingEnabled()
	if sharingEnabled then
		widget:SelectionChanged(GetSelectedUnits())
	end
end

function widget:Shutdown()
	deleteDisplayLists()
end

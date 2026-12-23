local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Ally Selected Units", -- GL4
		desc = "Shows units selected by teammates",
		author = "Beherith, Floris",
		date = "April 2022",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetUnitDefID = Spring.GetUnitDefID
local spGetGameFrame = Spring.GetGameFrame
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetGroundHeight = Spring.GetGroundHeight
local spIsGUIHidden = Spring.IsGUIHidden

local showAsSpectator = true
local selectPlayerUnits = true -- when lockcamera player
local hideBelowGameframe = 100

local mapHasWater = (Spring.GetGroundExtremes() < 0)

-- unit platter, more opaque on maps without water
local lineSize = 1.45
local lineOpacity = mapHasWater and 0.3 or 0.45 -- on top of platterOpacity
local enablePlatter = true
local platterOpacity = mapHasWater and 0.1 or 0.19

local useHexagons = true
local nextWaterPassCheckFrame = 0
local waterPassCheckInterval = 6
local lavaWaterLevel = nil

----------------------------------------------------------------------------

local InstanceVBOTable = gl.InstanceVBOTable

local pushElementInstance = InstanceVBOTable.pushElementInstance
local popElementInstance = InstanceVBOTable.popElementInstance
local uploadAllElements = InstanceVBOTable.uploadAllElements

local selectionVBOGround ---@type InstanceVBOTable
local selectionVBOWater ---@type InstanceVBOTable? -- only on maps with water
local selectShader ---@type LuaShader -- ground and water platters
local luaShaderDir = "LuaUI/Include/"
local drawWorldEnabled = true
local drawWorldPreUnitEnabled = true

local glStencilFunc = gl.StencilFunc
local glStencilOp = gl.StencilOp
local glStencilTest = gl.StencilTest
local glStencilMask = gl.StencilMask
local glDepthTest = gl.DepthTest
local glColorMask = gl.ColorMask
local GL_ALWAYS = GL.ALWAYS
local GL_NOTEQUAL = GL.NOTEQUAL
local GL_KEEP = GL.KEEP
local GL_REPLACE = GL.REPLACE
local GL_ZERO = GL.ZERO
local GL_POINTS = GL.POINTS

local spGetUnitDefID = spGetUnitDefID
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetSpectatingState = Spring.GetSpectatingState
local spGetTeamInfo = Spring.GetTeamInfo
local spGetMyPlayerID = Spring.GetLocalPlayerID
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spSelectUnitArray = Spring.SelectUnitArray
local spValidUnitID = Spring.ValidUnitID
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetPlayerList = Spring.GetPlayerList

local playerIsSpec = {}
for i, playerID in pairs(Spring.GetPlayerList()) do
	playerIsSpec[playerID] = select(3, spGetPlayerInfo(playerID, false))
end

local spec, fullview = spGetSpectatingState()
local myTeamID = spGetMyTeamID()
local myAllyTeam = spGetMyAllyTeamID()
local myPlayerID = spGetMyPlayerID()
local selectedUnits = {}
local playerSelectedUnits = {} -- [playerID][unitID] = true
local playerSelectedUnitsCount = {}
local playerSelectionVersion = {}
local playerTeamID = {}
local lockPlayerID
local lockPlayerLastAppliedID
local lockPlayerLastAppliedVersion = -1
local lockSelectionDirty = false

local unitAllyteam = {}
local unitDefOf = {}
local spGetUnitTeam = Spring.GetUnitTeam
local teamAllyTeam = {}
local unitWaterPass = {}

local function bumpPlayerSelectionVersion(playerID)
	playerSelectionVersion[playerID] = (playerSelectionVersion[playerID] or 0) + 1
end

local unitScale = {}
local unitCanFly = {}
local unitBuilding = {}
local sizeAdd = -(lineSize * 1.5)
for unitDefID, unitDef in pairs(UnitDefs) do
	unitScale[unitDefID] = (7.5 * (unitDef.xsize * unitDef.xsize + unitDef.zsize * unitDef.zsize) ^ 0.5) + 8
	unitScale[unitDefID] = unitScale[unitDefID] + sizeAdd
	if unitDef.canFly then
		unitCanFly[unitDefID] = true
		unitScale[unitDefID] = unitScale[unitDefID] * 0.7
	elseif unitDef.isBuilding or unitDef.isFactory or unitDef.speed == 0 then
		unitBuilding[unitDefID] = {
			(unitDef.xsize * 8.2 + 12) + sizeAdd,
			(unitDef.zsize * 8.2 + 12) + sizeAdd,
		}
	end
end

local instanceCache = {
	0,
	0,
	0,
	0, -- lengthwidthcornerheight
	0, -- teamID
	useHexagons and 6 or 64, -- how many triangles should we make
	0,
	0,
	0,
	0, -- the gameFrame (for animations), and any other parameters one might want to add
	0,
	1,
	0,
	1, -- These are our default UV atlas transformations
	0,
	0,
	0,
	0, -- these are just padding zeros, that will get filled in
}

local function getWaterLevel()
	if lavaWaterLevel then
		return lavaWaterLevel
	end
	local level = Spring.GetGameRulesParam("lavaLevel")
	if level and level ~= -99999 then
		return level
	end
	return 0
end

function widget:LavaRenderState(tideLevel)
	lavaWaterLevel = tideLevel
end

local function shouldUseWaterPassAtLevel(unitID, waterLevel)
	local x, y, z = spGetUnitPosition(unitID)
	return x ~= nil and y <= waterLevel + 20 and spGetGroundHeight(x, z) < waterLevel + 1
end

local function getTargetVBO(unitID, unitDefID)
	if unitCanFly[unitDefID] then
		unitWaterPass[unitID] = false
		return selectionVBOGround
	end
	local useWaterPass = mapHasWater and shouldUseWaterPassAtLevel(unitID, getWaterLevel())
	unitWaterPass[unitID] = useWaterPass
	return (useWaterPass and selectionVBOWater) or selectionVBOGround
end

-- Adds and removes only touch the Lua side of the VBOs, FlushVBOs uploads them once per event
local function AddPrimitiveAtUnit(unitID)
	local unitDefID = unitDefOf[unitID] or spGetUnitDefID(unitID)
	if unitDefID == nil then
		return
	end -- these can't be selected

	local numVertices = useHexagons and 6 or 64
	local cornersize = 0
	local radius = unitScale[unitDefID]
	local additionalheight = 0
	local width, length
	if unitCanFly[unitDefID] then
		numVertices = 3 -- triangles for planes
		width = radius
		length = radius
	elseif unitBuilding[unitDefID] then
		width = unitBuilding[unitDefID][1]
		length = unitBuilding[unitDefID][2]
		cornersize = (width + length) * 0.075
		numVertices = 2
	else
		width = radius
		length = radius
	end
	local targetVBO = getTargetVBO(unitID, unitDefID)
	if targetVBO == nil then
		return
	end
	instanceCache[1], instanceCache[2], instanceCache[3], instanceCache[4] = length, width, cornersize, additionalheight
	instanceCache[5] = spGetUnitTeam(unitID)
	instanceCache[7] = spGetGameFrame()

	pushElementInstance(
		targetVBO, -- push into this Instance VBO Table
		instanceCache,
		unitID, -- this is the key inside the VBO TAble,
		true, -- update existing element
		true, -- noupload
		unitID -- last one should be UNITID?
	)
end

local function RemovePrimitive(unitID)
	if selectionVBOGround.instanceIDtoIndex[unitID] then
		popElementInstance(selectionVBOGround, unitID, true)
	end
	if selectionVBOWater and selectionVBOWater.instanceIDtoIndex[unitID] then
		popElementInstance(selectionVBOWater, unitID, true)
	end
	unitWaterPass[unitID] = nil
end

local function DrawSelections(selectionVBO)
	local numElements = selectionVBO.usedElements
	if numElements == 0 then
		return
	end
	local vao = selectionVBO.VAO

	-- Fill, marking stencil bit 0: NOTEQUAL ensures that overlapping transparent fragments dont get written multiple times
	glDepthTest(true)
	glStencilFunc(GL_NOTEQUAL, 1, 1)
	glStencilOp(GL_KEEP, GL_KEEP, GL_REPLACE)
	vao:DrawArrays(GL_POINTS, numElements)

	-- Outline: the enlarged platters, where no fill got drawn
	glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP)
	selectShader:SetUniform("addRadius", lineSize)
	vao:DrawArrays(GL_POINTS, numElements)

	-- Unmark the fill again, so bit 0 ends at 0 without full-screen stencil clears
	glColorMask(false, false, false, false)
	glDepthTest(false)
	glStencilFunc(GL_ALWAYS, 0, 1)
	glStencilOp(GL_KEEP, GL_KEEP, GL_ZERO)
	selectShader:SetUniform("addRadius", 0)
	vao:DrawArrays(GL_POINTS, numElements)
	glColorMask(true, true, true, true)
end

local iconDistanceSet = false
local function DrawPlatters(selectionVBO)
	if spGetGameFrame() < hideBelowGameframe or spIsGUIHidden() then
		return
	end
	selectShader:Activate()
	if not iconDistanceSet then
		iconDistanceSet = true
		selectShader:SetUniform("iconDistance", 99999) -- pass
	end
	glStencilTest(true) --https://learnopengl.com/Advanced-OpenGL/Stencil-testing
	glStencilMask(1)
	DrawSelections(selectionVBO)
	selectShader:Deactivate()

	-- Exit stencil mode properly (same as gui_selectedunits_gl4), so stencil state doesn't
	-- leak into widgets drawn after this one:
	glStencilFunc(GL_ALWAYS, 1, 1)
	glDepthTest(true)
	glStencilTest(false)
	glStencilMask(255)
	glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP)
end

local function DrawWorld()
	DrawPlatters(selectionVBOWater)
end

local function DrawWorldPreUnit()
	DrawPlatters(selectionVBOGround)
end

widget.DrawWorld = DrawWorld
widget.DrawWorldPreUnit = DrawWorldPreUnit

-- Uploads the VBOs changed by an event, and runs each draw callin only while its VBO has platters
local function FlushVBOs()
	if selectionVBOGround.dirty then
		uploadAllElements(selectionVBOGround)
	end
	if selectionVBOWater and selectionVBOWater.dirty then
		uploadAllElements(selectionVBOWater)
	end

	local preUnit = selectionVBOGround.usedElements > 0
	if preUnit ~= drawWorldPreUnitEnabled then
		drawWorldPreUnitEnabled = preUnit
		widget.DrawWorldPreUnit = preUnit and DrawWorldPreUnit or nil
		widgetHandler:UpdateCallIn("DrawWorldPreUnit")
	end
	local world = selectionVBOWater ~= nil and selectionVBOWater.usedElements > 0
	if world ~= drawWorldEnabled then
		drawWorldEnabled = world
		widget.DrawWorld = world and DrawWorld or nil
		widgetHandler:UpdateCallIn("DrawWorld")
	end
end

-- End of a selection event: upload, and re-apply the locked player's selection once in the next Update
local function finishEvent(playerID)
	if lockPlayerID and playerID == lockPlayerID then
		lockSelectionDirty = true
	end
	FlushVBOs()
end

local function addUnit(unitID)
	if
		selectedUnits[unitID] ~= nil
		and selectedUnits[unitID] == false
		and (fullview or myAllyTeam == unitAllyteam[unitID])
	then
		if not spValidUnitID(unitID) or spGetUnitIsDead(unitID) then
			return
		end
		if enablePlatter then
			AddPrimitiveAtUnit(unitID)
		end
		selectedUnits[unitID] = true
	end
end

local function removeUnit(unitID)
	if selectedUnits[unitID] ~= nil and selectedUnits[unitID] then
		if enablePlatter then
			RemovePrimitive(unitID)
		end
		selectedUnits[unitID] = false
	end
end

local function unitRemoved(unitID)
	removeUnit(unitID)
	selectedUnits[unitID] = nil
	unitAllyteam[unitID] = nil
	unitDefOf[unitID] = nil
end

-- Players sharing a team can have the same unit selected.
-- Call it after the unit left the deselecting player's own entry in playerSelectedUnits.
local function unitDeselected(unitID)
	for playerID, units in pairs(playerSelectedUnits) do
		if units[unitID] and (not playerIsSpec[playerID] or playerID == lockPlayerID) then
			return
		end
	end
	unitRemoved(unitID)
end

local function showSelectedUnit(unitID)
	local unitDefID = spGetUnitDefID(unitID)
	if not unitDefID then
		return
	end
	unitDefOf[unitID] = unitDefID
	selectedUnits[unitID] = false
	local unitTeam = spGetUnitTeam(unitID)
	local allyTeam = teamAllyTeam[unitTeam]
	if allyTeam == nil then
		allyTeam = select(6, spGetTeamInfo(unitTeam, false))
		teamAllyTeam[unitTeam] = allyTeam
	end
	unitAllyteam[unitID] = allyTeam
	addUnit(unitID)
end

local function selectPlayerSelectedUnits(playerID)
	if not playerID then
		return
	end
	local selectedByPlayer = playerSelectedUnits[playerID]
	if not selectedByPlayer then
		spSelectUnitArray({})
		return
	end

	local units = {}
	local count = 0
	for unitID in pairs(selectedByPlayer) do
		if selectedUnits[unitID] and (fullview or myAllyTeam == unitAllyteam[unitID]) then
			count = count + 1
			units[count] = unitID
		end
	end
	spSelectUnitArray(units)
end

-- called by gadget
local function selectedUnitsClear(playerID)
	if not spec and playerID == myPlayerID then
		return
	end
	local selectedByPlayer = playerSelectedUnits[playerID]
	-- Clear per-player tracking
	if selectedByPlayer then
		playerSelectedUnits[playerID] = {}
		playerSelectedUnitsCount[playerID] = 0
		bumpPlayerSelectionVersion(playerID)
	end
	if not playerIsSpec[playerID] or (lockPlayerID ~= nil and playerID == lockPlayerID) then
		if selectedByPlayer then
			for unitID in pairs(selectedByPlayer) do
				unitDeselected(unitID)
			end
		end
	end
	finishEvent(playerID)
end

-- called by gadget
local function selectedUnitsAdd(playerID, unitID)
	if not spec and playerID == myPlayerID then
		return
	end
	-- Track per player
	if not playerSelectedUnits[playerID] then
		playerSelectedUnits[playerID] = {}
		playerSelectedUnitsCount[playerID] = 0
	end
	if not playerSelectedUnits[playerID][unitID] then
		playerSelectedUnits[playerID][unitID] = true
		playerSelectedUnitsCount[playerID] = playerSelectedUnitsCount[playerID] + 1
		bumpPlayerSelectionVersion(playerID)
	end

	if not playerIsSpec[playerID] or (lockPlayerID ~= nil and playerID == lockPlayerID) then
		showSelectedUnit(unitID)
	end
	finishEvent(playerID)
end

-- called by gadget
local function selectedUnitsRemove(playerID, unitID)
	if not spec and playerID == myPlayerID then
		return
	end
	-- Remove from per-player tracking
	if playerSelectedUnits[playerID] and playerSelectedUnits[playerID][unitID] then
		playerSelectedUnits[playerID][unitID] = nil
		local count = playerSelectedUnitsCount[playerID] or 0
		if count > 0 then
			playerSelectedUnitsCount[playerID] = count - 1
		end
		bumpPlayerSelectionVersion(playerID)
	end

	if not playerIsSpec[playerID] or (lockPlayerID ~= nil and playerID == lockPlayerID) then
		unitDeselected(unitID)
	end
	finishEvent(playerID)
end

-- called by gadget
local function selectedUnitsBatchUpdate(playerID, addUnits, addCount, remUnits, remCount)
	if not spec and playerID == myPlayerID then
		return
	end

	local selectedByPlayer = playerSelectedUnits[playerID]
	if not selectedByPlayer then
		selectedByPlayer = {}
		playerSelectedUnits[playerID] = selectedByPlayer
		playerSelectedUnitsCount[playerID] = 0
	end

	local count = playerSelectedUnitsCount[playerID] or 0
	local changed = false
	local shouldDraw = not playerIsSpec[playerID] or (lockPlayerID ~= nil and playerID == lockPlayerID)

	if remCount and remCount > 0 and remUnits then
		for i = 1, remCount do
			local unitID = remUnits[i]
			if unitID and selectedByPlayer[unitID] then
				selectedByPlayer[unitID] = nil
				if count > 0 then
					count = count - 1
				end
				changed = true
			end
			if unitID and shouldDraw then
				unitDeselected(unitID)
			end
		end
	end

	if addCount and addCount > 0 and addUnits then
		for i = 1, addCount do
			local unitID = addUnits[i]
			if unitID then
				if not selectedByPlayer[unitID] then
					selectedByPlayer[unitID] = true
					count = count + 1
					changed = true
				end

				if shouldDraw then
					showSelectedUnit(unitID)
				end
			end
		end
	end

	playerSelectedUnitsCount[playerID] = count
	if changed then
		bumpPlayerSelectionVersion(playerID)
	end

	finishEvent(playerID)
end

local function selectedUnitsSet(playerID, units, unitCount)
	if not spec and playerID == myPlayerID then
		return
	end

	local previousSelection = playerSelectedUnits[playerID] or {}
	local nextSelection = {}
	local nextCount = 0
	for i = 1, unitCount do
		local unitID = units[i]
		if unitID and not nextSelection[unitID] then
			nextSelection[unitID] = true
			nextCount = nextCount + 1
		end
	end

	local changed = nextCount ~= (playerSelectedUnitsCount[playerID] or 0)
	local shouldDraw = not playerIsSpec[playerID] or (lockPlayerID ~= nil and playerID == lockPlayerID)
	playerSelectedUnits[playerID] = nextSelection
	for unitID in pairs(previousSelection) do
		if not nextSelection[unitID] then
			changed = true
			if shouldDraw then
				unitDeselected(unitID)
			end
		end
	end
	for unitID in pairs(nextSelection) do
		if not previousSelection[unitID] then
			changed = true
			if shouldDraw then
				showSelectedUnit(unitID)
			end
		end
	end

	playerSelectedUnitsCount[playerID] = nextCount
	if changed then
		bumpPlayerSelectionVersion(playerID)
	end

	finishEvent(playerID)
end

function widget:SelectedUnitsClear(playerID)
	selectedUnitsClear(playerID)
end

function widget:SelectedUnitsSet(playerID, units, unitCount)
	selectedUnitsSet(playerID, units, unitCount)
end

function widget:SelectedUnitsAdd(playerID, unitID)
	selectedUnitsAdd(playerID, unitID)
end

function widget:SelectedUnitsRemove(playerID, unitID)
	selectedUnitsRemove(playerID, unitID)
end

function widget:SelectedUnitsBatchUpdate(playerID, addUnits, addCount, remUnits, remCount)
	selectedUnitsBatchUpdate(playerID, addUnits, addCount, remUnits, remCount)
end

function widget:PlayerRemoved(playerID, reason)
	local selectedByPlayer = playerSelectedUnits[playerID]
	playerTeamID[playerID] = nil
	playerSelectedUnits[playerID] = nil
	playerSelectedUnitsCount[playerID] = nil
	playerSelectionVersion[playerID] = nil
	playerIsSpec[playerID] = nil
	if selectedByPlayer then
		for unitID in pairs(selectedByPlayer) do
			unitDeselected(unitID)
		end
		FlushVBOs()
	end
end

function widget:PlayerAdded(playerID)
	local _, _, isSpec, teamID = spGetPlayerInfo(playerID, false)
	playerIsSpec[playerID] = isSpec
	playerTeamID[playerID] = teamID
	if not playerSelectedUnits[playerID] then
		playerSelectedUnits[playerID] = {}
		playerSelectedUnitsCount[playerID] = 0
		playerSelectionVersion[playerID] = 0
	end
end

function widget:PlayerChanged(playerID)
	if not showAsSpectator and not spec and spGetSpectatingState() then
		widgetHandler:RemoveWidget()
		return
	end
	myTeamID = spGetMyTeamID()
	myAllyTeam = spGetMyAllyTeamID()
	myPlayerID = spGetMyPlayerID()

	-- when changing fullview mode
	local prevFullview = fullview
	spec, fullview = spGetSpectatingState()
	if prevFullview ~= fullview then
		if fullview then
			-- units that were out of sight have no entry in selectedUnits
			for selectorID, units in pairs(playerSelectedUnits) do
				if not playerIsSpec[selectorID] or selectorID == lockPlayerID then
					for unitID in pairs(units) do
						if not selectedUnits[unitID] then
							showSelectedUnit(unitID)
						end
					end
				end
			end
			lockSelectionDirty = true
		else
			for unitID in pairs(selectedUnits) do
				if unitAllyteam[unitID] ~= myAllyTeam then
					removeUnit(unitID)
				end
			end
		end
	end

	for i, playerID in pairs(spGetPlayerList()) do
		local _, _, isSpec, teamID = spGetPlayerInfo(playerID, false)
		if isSpec and not playerIsSpec[playerID] then
			selectedUnitsClear(playerID)
		end
		playerTeamID[playerID] = teamID
		playerIsSpec[playerID] = isSpec
	end
	FlushVBOs()
end

function widget:VisibleUnitAdded(unitID, unitDefID, unitTeam)
	if selectedUnits[unitID] == false then
		addUnit(unitID)
		FlushVBOs()
	end
end

function widget:VisibleUnitRemoved(unitID, unitDefID, unitTeam, reason)
	-- The tracker immediately re-adds finished units, they stay selected
	if reason == "UnitFinished" then
		return
	end
	if selectedUnits[unitID] ~= nil then
		unitRemoved(unitID)
		FlushVBOs()
	end
end

function widget:VisibleUnitsChanged(extVisibleUnits, extNumVisibleUnits)
	InstanceVBOTable.clearInstanceTable(selectionVBOGround)
	if selectionVBOWater then
		InstanceVBOTable.clearInstanceTable(selectionVBOWater)
	end
	for unitID, drawn in pairs(selectedUnits) do
		removeUnit(unitID)
	end
	for unitID, unitDefID in pairs(extVisibleUnits) do
		addUnit(unitID)
	end
	FlushVBOs()
end

local updateTime = 0
local checkLockPlayerInterval = 1
function widget:Update(dt)
	if mapHasWater and next(selectedUnits) ~= nil then
		local gf = spGetGameFrame()
		if gf >= nextWaterPassCheckFrame then
			nextWaterPassCheckFrame = gf + waterPassCheckInterval
			local waterLevel = getWaterLevel()
			local changed = false
			for unitID, drawn in pairs(selectedUnits) do
				if drawn then
					local unitDefID = unitDefOf[unitID]
					if unitDefID and not unitCanFly[unitDefID] then
						if shouldUseWaterPassAtLevel(unitID, waterLevel) ~= unitWaterPass[unitID] then
							RemovePrimitive(unitID)
							AddPrimitiveAtUnit(unitID)
							changed = true
						end
					end
				end
			end
			if changed then
				FlushVBOs()
			end
		end
	end

	if WG.lockcamera then
		updateTime = updateTime + dt
		if updateTime > checkLockPlayerInterval then
			local newLockPlayerID = WG.lockcamera.GetPlayerID()
			if lockPlayerID ~= newLockPlayerID then
				lockPlayerID = newLockPlayerID
				lockPlayerLastAppliedID = nil
				lockPlayerLastAppliedVersion = -1
			end
			updateTime = 0
		end
	end
	-- once per frame: a "set" message arrives as a clear plus an add, each would change the selection
	if lockPlayerID ~= nil and selectPlayerUnits then
		local version = playerSelectionVersion[lockPlayerID] or 0
		if lockSelectionDirty or lockPlayerLastAppliedID ~= lockPlayerID or lockPlayerLastAppliedVersion ~= version then
			selectPlayerSelectedUnits(lockPlayerID)
			lockPlayerLastAppliedID = lockPlayerID
			lockPlayerLastAppliedVersion = version
		end
	end
	lockSelectionDirty = false
end

local function init()
	local DPatUnit = VFS.Include(luaShaderDir .. "DrawPrimitiveAtUnit.lua")
	local InitDrawPrimitiveAtUnit = DPatUnit.InitDrawPrimitiveAtUnit
	local shaderConfig = DPatUnit.shaderConfig -- MAKE SURE YOU READ THE SHADERCONFIG TABLE!
	shaderConfig.BILLBOARD = 0
	shaderConfig.TRANSPARENCY = platterOpacity
	shaderConfig.INITIALSIZE = 0.75
	shaderConfig.GROWTHRATE = 8
	shaderConfig.HEIGHTOFFSET = 3.9
	shaderConfig.USETEXTURE = 0
	shaderConfig.LINETRANSPARANCY = lineOpacity
	shaderConfig.ROTATE_CIRCLES = 0
	shaderConfig.MAXVERTICES = useHexagons and 8 or 64 -- cornered rects emit 8
	shaderConfig.USE_QUADS = nil
	shaderConfig.POST_SHADING =
		"fragColor.rgba = vec4(g_color.rgb, TRANSPARENCY + step( 0.01, addRadius) * LINETRANSPARANCY);"
	selectionVBOGround, selectShader = InitDrawPrimitiveAtUnit(shaderConfig, "allySelectedUnitsGround")
	if selectionVBOGround == nil then
		widgetHandler:RemoveWidget()
		return false
	end
	if mapHasWater then
		selectionVBOWater = InitDrawPrimitiveAtUnit(shaderConfig, "allySelectedUnitsWater", selectShader)
		if selectionVBOWater == nil then
			widgetHandler:RemoveWidget()
			return false
		end
	end
	FlushVBOs()
	return true
end

function widget:Initialize()
	if not gl.CreateShader then -- no shader support, so just remove the widget itself, especially for headless
		widgetHandler:RemoveWidget()
		return
	end
	if not init() then
		return
	end
	for _, playerID in pairs(spGetPlayerList()) do
		widget:PlayerAdded(playerID)
	end
	widget:PlayerChanged(myPlayerID)

	WG.allyselectedunits = {}
	WG.allyselectedunits.getSelectPlayerUnits = function()
		return selectPlayerUnits
	end
	WG.allyselectedunits.setSelectPlayerUnits = function(value)
		selectPlayerUnits = value
	end
	WG.allyselectedunits.getPlayerSelectedUnits = function(playerID)
		return playerSelectedUnits[playerID]
	end
end

function widget:Shutdown()
	WG.allyselectedunits = nil
	if type(selectShader) == "table" then
		selectShader:Finalize()
	end
	-- init can fail halfway
	for _, vbo in pairs({ selectionVBOGround, selectionVBOWater }) do
		vbo:Delete()
	end
end

function widget:GetConfigData()
	return {
		selectPlayerUnits = selectPlayerUnits,
		version = 2.0,
	}
end

function widget:SetConfigData(data)
	if data.version ~= nil and data.version == 2.0 then
		if data.selectPlayerUnits ~= nil then
			selectPlayerUnits = data.selectPlayerUnits
		end
	end
end

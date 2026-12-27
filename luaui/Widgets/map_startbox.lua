local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Start Boxes",
		desc = "Displays Start Boxes and Start Points",
		author = "trepan, jK, Beherith, SethDGamre",
		date = "2007-2009",
		license = "GNU GPL, v2 or later",
		layer = 1000000,
		enabled = true,
		depends = { "gl4" },
	}
end

local Spring = Spring
local gl = gl
local math = math
local mathFloor = math.floor
local mathRandom = math.random
local mathAbs = math.abs
local mathHuge = math.huge

local spGetGameFrame = Spring.GetGameFrame
local spGetMyTeamID = Spring.GetLocalTeamID
local spEcho = Spring.Echo
local spGetSpectatingState = Spring.GetSpectatingState
local spGetTeamList = Spring.GetTeamList
local spGetTeamInfo = Spring.GetTeamInfo
local spGetPlayerInfo = Spring.GetPlayerInfo
local spGetTeamStartPosition = Spring.GetTeamStartPosition
local spGetTeamRulesParam = Spring.GetTeamRulesParam
local spGetGroundHeight = Spring.GetGroundHeight
local spGetWaterPlaneLevel = Spring.GetWaterPlaneLevel
local spRequestStartPosition = Spring.RequestStartPosition
local glDrawGroundCircle = gl.DrawGroundCircle

local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA
local GL_SHADER_STORAGE_BUFFER = GL.SHADER_STORAGE_BUFFER
local GL_TRIANGLES = GL.TRIANGLES

local noRushTime = 0 -- was a bare read that always resolved nil; 0 matches runtime behavior

local StartboxLib = require("luarules/gadgets/include/startbox_utilities")
local getCurrentMiniMapRotationOption = require("luaui/Include/minimap_utils").getCurrentMiniMapRotationOption
local ROTATION = require("luaui/Include/minimap_utils").ROTATION
local StartPolygonSDF = require("luaui/Include/startpolygon_sdf_gl4")

if Game.startPosType ~= 2 then
	return false
end

local draftMode = Spring.GetModOptions().draft_mode
local allowEnemyAIPlacement = Spring.GetModOptions().allow_enemy_ai_spawn_placement

local tooCloseToSpawn

local fontfile = "fonts/" .. Spring.GetConfigString("bar_font", "Poppins-Regular.otf")
local vsx, vsy = Spring.GetViewGeometry()
local fontfileScale = 0.5 + (vsx * vsy / 5700000)
local fontfileSize = 50
local fontfileOutlineSize = 8
local fontfileOutlineStrength = 1.65
local fontfileOutlineStrength2 = 10
---@type boolean
local useThickLeterring = false
local font =
	gl.LoadFont(fontfile, fontfileSize * fontfileScale, fontfileOutlineSize * fontfileScale, fontfileOutlineStrength)
-- only thick lettering prints with it; its wide blurred outline is costly to rasterize at high resolutions
local shadowFont
if useThickLeterring then
	shadowFont = gl.LoadFont(fontfile, fontfileSize * fontfileScale, 35 * fontfileScale, 1.5)
end
local fontfile2 = "fonts/" .. Spring.GetConfigString("bar_font2", "Exo2-SemiBold.otf")
local font2 =
	gl.LoadFont(fontfile2, fontfileSize * fontfileScale, fontfileOutlineSize * fontfileScale, fontfileOutlineStrength2)

local fontSize = 18
local fontShadow = true -- only shows if font has a white outline
local shadowOpacity = 0.35

local infotextFontsize = 13

local commanderNameList = {}
local aiPlacementStatus = {}
local usedFontSize = fontSize
local widgetScale = (1 + (vsx * vsy / 5500000))
local startPosRatio = 0.0001
local startPosScale
if getCurrentMiniMapRotationOption() == ROTATION.DEG_90 or getCurrentMiniMapRotationOption() == ROTATION.DEG_270 then
	startPosScale = (vsx * startPosRatio) / select(4, Spring.GetMiniMapGeometry())
else
	startPosScale = (vsx * startPosRatio) / select(3, Spring.GetMiniMapGeometry())
end

local isSpec = spGetSpectatingState() or Spring.IsReplay()
local myTeamID = spGetMyTeamID()

local placeVoiceNotifTimer = false
local playedChooseStartLoc = false

local amPlaced = false

local gaiaTeamID

local startTimer = Spring.GetTimer()
local lastRot = -1 --TODO: switch this to use MiniMapRotationChanged Callin when it is added to Engine

local infotextList

local GetTeamColor = Spring.GetTeamColor

local ColorIsDark = BAR.Utilities.Color.ColorIsDark

local glTranslate = gl.Translate
local glCallList = gl.CallList
local glPushMatrix = gl.PushMatrix
local glPopMatrix = gl.PopMatrix
local glTexture = gl.Texture
local glColor = gl.Color
local glBeginEnd = gl.BeginEnd
local glVertex = gl.Vertex
local glTexCoord = gl.TexCoord
local GL_POLYGON = GL.POLYGON

local hasStartbox = false

-- Cache for start unit textures
local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

local coopStartPoints = {}
local aiCurrentlyBeingPlaced = nil
local aiPlacedPositions = {}
local aiPredictedPositions = {}

local draggingTeamID = nil
local dragOffsetX = 0
local dragOffsetZ = 0

local myAllyTeamID = Spring.GetLocalAllyTeamID()
local gameFrame = 0

local CONE_CLICK_RADIUS = 75
local LEFT_BUTTON = 1
local RIGHT_BUTTON = 3

require("common/lib_startpoint_guesser")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local aiNameI18NTable = { name = "" }
local aiLocationI18NTable = { playerName = "", aiName = "" }
local aiNameCache = {}
local aiNameLockedCache = {}

local function getAIName(teamID, includeLock)
	if includeLock and aiNameLockedCache[teamID] then
		local hasPlacement = aiPlacementStatus[teamID]
		if hasPlacement == nil then
			local startX, _, startZ = spGetTeamStartPosition(teamID)
			hasPlacement = (startX and startZ and startX > 0 and startZ > 0)
				or spGetTeamRulesParam(teamID, "aiManualPlacement")
		end
	end

	local baseName = aiNameCache[teamID]
	if not baseName then
		local _, playerID, _, isAI = spGetTeamInfo(teamID, false)
		if isAI then
			local _, _, _, aiName = Spring.GetAIInfo(teamID)
			local niceName = Spring.GetGameRulesParam("ainame_" .. teamID)
			if niceName then
				aiName = niceName
			end
			aiNameI18NTable.name = aiName
			baseName = BAR.I18N("ui.playersList.aiName", aiNameI18NTable)
		else
			local name = spGetPlayerInfo(playerID, false)
			baseName = WG.playernames and WG.playernames.getPlayername(playerID) or name
		end
		aiNameCache[teamID] = baseName
	end

	if includeLock then
		local hasPlacement = aiPlacementStatus[teamID]
		if hasPlacement == nil then
			local startX, _, startZ = spGetTeamStartPosition(teamID)
			hasPlacement = (startX and startZ and startX > 0 and startZ > 0)
				or spGetTeamRulesParam(teamID, "aiManualPlacement")
		end
		if hasPlacement then
			return baseName .. "\n🔒"
		end
	end

	return baseName
end

local teamColorComponents = {}
local cachedTeamList = {}
local teamInfoCache = {}
local totalTeams = 0
local aiManualPlacementCache = {}

local function getCachedManualPlacement(teamID)
	local raw = spGetTeamRulesParam(teamID, "aiManualPlacement")
	local cached = aiManualPlacementCache[teamID]
	if cached and cached.raw == raw then
		return cached.x, cached.z, raw
	end

	local x, z
	if raw then
		local sx, sz = string.match(raw, "([%d%.]+),([%d%.]+)")
		if sx and sz then
			x = tonumber(sx)
			z = tonumber(sz)
		end
	end

	aiManualPlacementCache[teamID] = { raw = raw, x = x, z = z }
	return x, z, raw
end

local function updateTeamList()
	cachedTeamList = spGetTeamList()
	totalTeams = 0

	for teamID in pairs(teamInfoCache) do
		teamInfoCache[teamID] = nil
	end

	for _, teamID in ipairs(cachedTeamList) do
		if teamID ~= gaiaTeamID then
			totalTeams = totalTeams + 1
		end

		local _, playerID, _, isAI, _, allyTeamID = spGetTeamInfo(teamID, false)
		local playerName, isPlayerSpec
		if playerID then
			playerName, _, isPlayerSpec = spGetPlayerInfo(playerID, false)
			if WG.playernames and WG.playernames.getPlayername then
				playerName = WG.playernames.getPlayername(playerID) or playerName
			end
		end

		teamInfoCache[teamID] = {
			playerID = playerID,
			isAI = isAI,
			allyTeamID = allyTeamID,
			isPlayerSpec = isPlayerSpec,
			playerName = playerName,
		}
	end
end

local function assignTeamColors()
	updateTeamList()
	local changed = false
	for _, teamID in ipairs(cachedTeamList) do
		local r, g, b = GetTeamColor(teamID)
		local cached = teamColorComponents[teamID]
		if not cached or cached[1] ~= r or cached[2] ~= g or cached[3] ~= b then
			if not cached then
				teamColorComponents[teamID] = { r, g, b }
			else
				cached[1], cached[2], cached[3] = r, g, b
			end
			changed = true
		end
	end
	return changed
end

local function createCommanderNameList(name, teamID)
	commanderNameList[teamID] = {}
	commanderNameList[teamID].name = name
	commanderNameList[teamID].list = gl.CreateList(function()
		local x, y = 0, 0
		local r, g, b = GetTeamColor(teamID)
		local outlineColor = { 0, 0, 0, 1 }
		if ColorIsDark(r, g, b) then
			outlineColor = { 1, 1, 1, 1 }
		end
		if useThickLeterring then
			if outlineColor[1] == 1 and fontShadow and shadowFont then
				glTranslate(0, -(usedFontSize / 44), 0)
				shadowFont:Begin()
				shadowFont:SetTextColor({ 0, 0, 0, shadowOpacity })
				shadowFont:SetOutlineColor({ 0, 0, 0, shadowOpacity })
				shadowFont:Print(name, x, y, usedFontSize, "con")
				shadowFont:End()
				glTranslate(0, (usedFontSize / 44), 0)
			end
			font2:Begin()
			font2:SetTextColor(outlineColor)
			font2:SetOutlineColor(outlineColor)

			font2:Print(name, x - (usedFontSize / 38), y - (usedFontSize / 33), usedFontSize, "con")
			font2:Print(name, x + (usedFontSize / 38), y - (usedFontSize / 33), usedFontSize, "con")
			font2:End()
		end
		font2:Begin()
		font2:SetTextColor({ r, g, b })
		font2:SetOutlineColor(outlineColor)
		font2:Print(name, x, y, usedFontSize, "con")
		font2:End()
	end)
end

local function drawName(x, y, name, teamID)
	if not (x > -mathHuge and x < mathHuge and y > -mathHuge and y < mathHuge) then
		return
	end

	if commanderNameList[teamID] == nil or commanderNameList[teamID].name ~= name then
		if commanderNameList[teamID] ~= nil then
			gl.DeleteList(commanderNameList[teamID].list)
		end
		createCommanderNameList(name, teamID)
	end
	glPushMatrix()
	glTranslate(mathFloor(x), mathFloor(y), 0)
	glCallList(commanderNameList[teamID].list)
	glPopMatrix()
end

local function createInfotextList()
	local infotext = BAR.I18N("ui.startSpot.anywhere")
	local infotextBoxes = BAR.I18N("ui.startSpot.startbox")

	if infotextList then
		gl.DeleteList(infotextList)
	end
	infotextList = gl.CreateList(function()
		font:Begin()
		font:SetTextColor(0.9, 0.9, 0.9, 1)
		if draftMode == nil or draftMode == "disabled" then -- otherwise draft mod will play it instead
			font:Print(hasStartbox and infotextBoxes or infotext, 0, 0, infotextFontsize * widgetScale, "cno")
		end
		font:End()
	end)
end

function widget:PlayerChanged(playerID)
	updateTeamList()
	isSpec = spGetSpectatingState()
	myTeamID = spGetMyTeamID()

	local nowHasStartbox = StartboxLib.HasStartbox(Spring.GetLocalAllyTeamID())
	if nowHasStartbox ~= hasStartbox then
		hasStartbox = nowHasStartbox
		createInfotextList()
	end
end

local posCache = {}

local function getEffectiveStartPosition(teamID)
	if draggingTeamID == teamID then
		local mouseX, mouseY = Spring.GetMouseState()
		local traceType, pos = Spring.TraceScreenRay(mouseX, mouseY, true)
		if traceType == "ground" then
			local x = pos[1] + dragOffsetX
			local z = pos[3] + dragOffsetZ
			local y = pos[2]
			return x, y, z
		end
	end

	local posCacheTeam = posCache[teamID]
	if posCacheTeam and posCacheTeam[4] then
		return posCacheTeam[1], posCacheTeam[2], posCacheTeam[3]
	end

	local playerID = select(2, spGetTeamInfo(teamID, false))
	local x, y, z = spGetTeamStartPosition(teamID)

	local coopStartPoint = coopStartPoints[playerID]
	if coopStartPoint then
		x, y, z = coopStartPoint[1], coopStartPoint[2], coopStartPoint[3]
	end

	if aiPlacedPositions[teamID] then
		local aiPlacedPos = aiPlacedPositions[teamID]
		x, z = aiPlacedPos.x, aiPlacedPos.z
		y = spGetGroundHeight(x, z)
	elseif aiPredictedPositions[teamID] then
		local aiPredictedPos = aiPredictedPositions[teamID]
		x, z = aiPredictedPos.x, aiPredictedPos.z
		y = spGetGroundHeight(x, z)
	end

	if posCacheTeam then
		posCacheTeam[1], posCacheTeam[2], posCacheTeam[3], posCacheTeam[4] = x, y, z, true
	else
		posCache[teamID] = { x, y, z, true }
	end
	return x, y, z
end

local function clearPosCache()
	for teamID, entry in pairs(posCache) do
		if entry then
			entry[4] = false
		end
	end
end

local function invalidatePosCacheEntry(teamID)
	local entry = posCache[teamID]
	if entry then
		entry[4] = false
	end
end

local function shouldRenderTeam(teamID, excludeMyTeam)
	if teamID == gaiaTeamID or (excludeMyTeam and teamID == myTeamID) then
		return false
	end

	local teamInfo = teamInfoCache[teamID]
	if not teamInfo then
		return false
	end

	local isAI = teamInfo.isAI
	local teamAllyTeamID = teamInfo.allyTeamID
	local spec = teamInfo.isPlayerSpec

	local x, y, z = getEffectiveStartPosition(teamID)

	local isVisible = (not spec or isAI)
		and teamID ~= gaiaTeamID
		and (not isAI or teamAllyTeamID == myAllyTeamID or isSpec or allowEnemyAIPlacement)

	local isValidPosition = x ~= nil and x > 0 and z > 0 and y > -500

	return isVisible and isValidPosition, x, y, z, isAI
end

local allSpawnPositions = {}
local function notifySpawnPositionsChanged()
	if not WG.quick_start_updateSpawnPositions then
		return
	end

	for k in pairs(allSpawnPositions) do
		allSpawnPositions[k] = nil
	end
	for _, teamID in ipairs(cachedTeamList) do
		local shouldRender, x, y, z = shouldRenderTeam(teamID, false)
		if shouldRender then
			local entry = allSpawnPositions[teamID]
			if not entry then
				allSpawnPositions[teamID] = { x = x, z = z }
			else
				entry.x, entry.z = x, z
			end
		end
	end
	WG.quick_start_updateSpawnPositions(allSpawnPositions)
end

function widget:LanguageChanged()
	createInfotextList()
end

-- Minimap icon display list cache
local minimapIconList = nil
local minimapIconListSx = 0
local minimapIconListSz = 0
local pipIconList = nil
local pipIconListSx = 0
local pipIconListSz = 0

local function invalidateMinimapIcons()
	if minimapIconList then
		gl.DeleteList(minimapIconList)
		minimapIconList = nil
	end
	if pipIconList then
		gl.DeleteList(pipIconList)
		pipIconList = nil
	end
end

local function CoopStartPoint(playerID, x, y, z)
	coopStartPoints[playerID] = { x, y, z }
	invalidateMinimapIcons()
	notifySpawnPositionsChanged()
end

---------------------------------- StartPolygons ----------------------------------
-- Note: this is now updated to support arbitrary start polygons via GL.SHADER_STORAGE_BUFFER

-- The format of the buffer is the following:
-- Triplets of :teamID, triangleID, x, z

-- spEcho(spGetTeamInfo(spGetMyTeamID()))

-- TODO:
-- [ ] Handle overlapping of boxes and myAllyTeamID
-- [X] Handle Minimap drawing too
-- [X] handle flipped minimaps
-- [ ] Pass in my team too
-- [ ] Handle Scavengers in scavenger color
-- [ ] Handle Raptors in raptor color

local scavengerStartBoxTexture = "LuaUI/Images/scav-tileable_v002_small.tga"

local raptorStartBoxTexture = "LuaUI/Images/rapt-tileable_v002_small.tga"

local scavengerAIAllyTeamID = BAR.Utilities.GetScavAllyTeamID()
local raptorsAIAllyTeamID = BAR.Utilities.GetRaptorAllyTeamID()

---- Config stuff ------------------
local autoReload = false -- refresh shader code every second (disable in production!)

local StartPolygons = {} -- list of points in clockwise order

local LuaShader = gl.LuaShader
local InstanceVBOTable = gl.InstanceVBOTable

local pushElementInstance = InstanceVBOTable.pushElementInstance

-- spEcho('Spring.GetGroundExtremes', minY, maxY, waterlevel)

local shaderSourceCache = {
	vssrcpath = "LuaUI/Shaders/map_startpolygon_gl4.vert.glsl",
	fssrcpath = "LuaUI/Shaders/map_startpolygon_gl4.frag.glsl",
	uniformInt = {
		mapDepths = 0,
		myAllyTeamID = -1,
		isMiniMap = 0,
		roationMiniMap = 0,
		waterSurfaceMode = 0,
		mapNormals = 1,
		heightMapTex = 2,
		scavTexture = 3,
		raptorTexture = 4,
		startPolygonSDF = 5,
	},
	uniformFloat = {
		pingData = { 0, 0, 0, -10000 }, -- x,y,z, time
		waterLevel = 0,
		isMiniMap = 0,
		pipVisibleArea = { 0, 1, 0, 1 }, -- left, right, bottom, top in normalized [0,1] coords for PIP minimap
	},
	shaderName = "Start Polygons GL4",
	shaderConfig = {
		ALPHA = 0.5,
		NUM_POLYGONS = 0,
		NUM_POINTS = 0,
		MAX_STEEPNESS = math.cos(math.rad(54)),
		SCAV_ALLYTEAM_ID = scavengerAIAllyTeamID, -- these neatly become undefined if not present
		RAPTOR_ALLYTEAM_ID = raptorsAIAllyTeamID,
	},
	silent = not autoReload,
}

local fullScreenRectVAO
local startPolygonShader
local startPolygonBuffer = nil -- GL.SHADER_STORAGE_BUFFER for polygon
local startPolygonSDF = nil -- baked distance field the fullscreen pass samples, see startpolygon_sdf_gl4.lua

local coneShaderSourceCache = {
	vssrcpath = "LuaUI/Shaders/map_startcone_gl4.vert.glsl",
	fssrcpath = "LuaUI/Shaders/map_startcone_gl4.frag.glsl",
	uniformInt = {
		mapDepths = 0,
		rotationMiniMap = 0,
	},
	uniformFloat = {
		isMiniMap = 0,
		pipVisibleArea = { 0, 1, 0, 1 }, -- left, right, bottom, top in normalized [0,1] coords for PIP minimap
	},
	shaderName = "Start Cones GL4",
	shaderConfig = {
		ALPHA = 0.5,
	},
	silent = not autoReload,
}

---@type InstanceVBOTable?
local startConeVBOTable = nil
local startConeShader = nil

local function DrawStartPolygons(inminimap)
	local _, advMapShading = Spring.HaveAdvShading()

	if advMapShading then
		gl.Texture(0, "$map_gbuffer_zvaltex")
	else
		if WG.screencopymanager and WG.screencopymanager.GetDepthCopy() then
			gl.Texture(0, WG.screencopymanager.GetDepthCopy())
		else
			spEcho("Start Polygons: Adv map shading not available, and no depth copy available")
			return
		end
	end

	-- The polygons never change, but the flags channel depends on which allyteam is "us",
	-- so the field is rebaked when that changes (spectators switching teams). Baking has
	-- to happen from the world pass: gl.RenderToTexture leaves framebuffer 0 bound, which
	-- would break the minimap texture pass. The minimap simply waits a frame instead.
	if not startPolygonSDF:IsBakedFor(myAllyTeamID) then
		if inminimap then
			gl.Texture(0, false)
			return
		end
		startPolygonSDF:Bake(startPolygonBuffer, fullScreenRectVAO, myAllyTeamID)
	end

	gl.Texture(1, "$normals")
	gl.Texture(2, "$heightmap") -- Texture file
	gl.Texture(3, scavengerStartBoxTexture)
	gl.Texture(4, raptorStartBoxTexture)
	gl.Texture(5, startPolygonSDF.texture)

	gl.Culling(true)
	gl.DepthTest(false)
	gl.DepthMask(false)

	startPolygonShader:Activate()

	startPolygonShader:SetUniform("noRushTimer", noRushTime)
	startPolygonShader:SetUniformInt("isMiniMap", inminimap and 1 or 0)

	startPolygonShader:SetUniformInt("rotationMiniMap", getCurrentMiniMapRotationOption() or ROTATION.DEG_0)
	startPolygonShader:SetUniformInt("myAllyTeamID", myAllyTeamID or -1)
	local _, buildCommand = Spring.GetActiveCommand()
	local selectedUnitDefID = buildCommand and buildCommand < 0 and -buildCommand
	local selectedUnitDef = selectedUnitDefID and UnitDefs[selectedUnitDefID]
	local waterSurfaceMode = not inminimap and selectedUnitDef and selectedUnitDef.floatOnWater
	startPolygonShader:SetUniformInt("waterSurfaceMode", waterSurfaceMode and 1 or 0)
	if waterSurfaceMode then
		startPolygonShader:SetUniform("waterLevel", spGetWaterPlaneLevel and spGetWaterPlaneLevel() or 0)
	end

	startPolygonShader:SetUniform("pipVisibleArea", 0, 1, 0, 1)

	fullScreenRectVAO:DrawArrays(GL_TRIANGLES)
	startPolygonShader:Deactivate()
	gl.Texture(1, false)
	gl.Texture(2, false)
	gl.Texture(3, false)
	gl.Texture(4, false)
	gl.Texture(5, false)
	gl.Culling(false)
	gl.DepthTest(false)
end

local function DrawStartCones(inminimap)
	startConeShader:Activate()
	startConeShader:SetUniform("isMinimap", inminimap and 1 or 0)
	startConeShader:SetUniformInt("rotationMiniMap", getCurrentMiniMapRotationOption() or ROTATION.DEG_0)

	startConeShader:SetUniform("pipVisibleArea", 0, 1, 0, 1)

	startConeShader:SetUniformFloat("startPosScale", startPosScale)

	startConeVBOTable:draw()
	startConeShader:Deactivate()
end

local iconEntries = {}
local iconEntriesCount = 0
local function compareIconEntryByTexture(a, b)
	return a.texPath < b.texPath
end

local borderX1, borderY1, borderX2, borderY2, borderChamferShared
local function drawBorderPolygon()
	glVertex(borderX1 + borderChamferShared, borderY1)
	glVertex(borderX2 - borderChamferShared, borderY1)
	glVertex(borderX2, borderY1 + borderChamferShared)
	glVertex(borderX2, borderY2 - borderChamferShared)
	glVertex(borderX2 - borderChamferShared, borderY2)
	glVertex(borderX1 + borderChamferShared, borderY2)
	glVertex(borderX1, borderY2 - borderChamferShared)
	glVertex(borderX1, borderY1 + borderChamferShared)
end

local fillX1, fillY1, fillX2, fillY2, fillChamferShared
local function drawFillPolygon()
	glVertex(fillX1 + fillChamferShared, fillY1)
	glVertex(fillX2 - fillChamferShared, fillY1)
	glVertex(fillX2, fillY1 + fillChamferShared)
	glVertex(fillX2, fillY2 - fillChamferShared)
	glVertex(fillX2 - fillChamferShared, fillY2)
	glVertex(fillX1 + fillChamferShared, fillY2)
	glVertex(fillX1, fillY2 - fillChamferShared)
	glVertex(fillX1, fillY1 + fillChamferShared)
end

local iconX1, iconY1, iconX2, iconY2
local iconChamferShared, texZoomShared, texChamferShared
local function drawIconPolygon()
	glTexCoord(texZoomShared + texChamferShared, 1 - texZoomShared)
	glVertex(iconX1 + iconChamferShared, iconY1)
	glTexCoord(1 - texZoomShared - texChamferShared, 1 - texZoomShared)
	glVertex(iconX2 - iconChamferShared, iconY1)
	glTexCoord(1 - texZoomShared, 1 - texZoomShared - texChamferShared)
	glVertex(iconX2, iconY1 + iconChamferShared)
	glTexCoord(1 - texZoomShared, texZoomShared + texChamferShared)
	glVertex(iconX2, iconY2 - iconChamferShared)
	glTexCoord(1 - texZoomShared - texChamferShared, texZoomShared)
	glVertex(iconX2 - iconChamferShared, iconY2)
	glTexCoord(texZoomShared + texChamferShared, texZoomShared)
	glVertex(iconX1 + iconChamferShared, iconY2)
	glTexCoord(texZoomShared, texZoomShared + texChamferShared)
	glVertex(iconX1, iconY2 - iconChamferShared)
	glTexCoord(texZoomShared, 1 - texZoomShared - texChamferShared)
	glVertex(iconX1, iconY1 + iconChamferShared)
end

local teamsToRender = {}
local teamsToRenderCount = 0

local function updateTeamsToRender()
	teamsToRenderCount = 0
	for _, teamID in ipairs(cachedTeamList) do
		local shouldRender, x, y, z, isAI = shouldRenderTeam(teamID, false)
		if shouldRender then
			local teamInfo = teamInfoCache[teamID]
			teamsToRenderCount = teamsToRenderCount + 1
			local entry = teamsToRender[teamsToRenderCount]
			if not entry then
				entry = {}
				teamsToRender[teamsToRenderCount] = entry
			end
			entry.teamID = teamID
			entry.x = x
			entry.y = y
			entry.z = z
			entry.isAI = isAI
			entry.displayName = isAI and getAIName(teamID, true) or (teamInfo and teamInfo.playerName)
		end
	end
end

local function getStartUnitTexture(teamID)
	-- Don't cache - need to update when player changes faction
	local startUnitDefID = spGetTeamRulesParam(teamID, "startUnit")
	if startUnitDefID then
		local uDef = UnitDefs[startUnitDefID]
		if uDef then
			-- Check if it's a "random" faction (dummy unit)
			if uDef.name == "yourmomdummy" or string.sub(uDef.name, 1, 3) == "dum" then
				return "unitpics/other/dice.dds"
			end
			return "unitpics/" .. uDef.name .. ".dds"
		end
	end
	-- Fallback: dice for unknown/random
	return "unitpics/other/dice.dds"
end

local function buildIconList(sx, sz)
	-- Ensure teams data is populated (DrawInMiniMap may be called before DrawWorld)
	if not teamsToRenderCount or teamsToRenderCount == 0 then
		clearPosCache()
		updateTeamsToRender()
	end

	local rotation = getCurrentMiniMapRotationOption() or ROTATION.DEG_0

	local iconSize = math.max(sx, sz) * 0.06
	if totalTeams > 24 then
		local t = math.min((totalTeams - 24) / (140 - 24), 1)
		iconSize = iconSize * (1 - 0.4 * t)
	end

	local sxOverMapX = sx / mapSizeX
	local szOverMapZ = sz / mapSizeZ
	local sxOverMapZ = sx / mapSizeZ
	local szOverMapX = sz / mapSizeX

	local halfSize = iconSize * 0.535
	local chamfer = math.max(1.5, math.min(3, math.max(sx, sz) * 0.008))
	local borderSize = 1
	local borderChamfer = chamfer + borderSize * 0.7
	local iconHalf = iconSize * 0.45
	local texZoom = 0.035
	local iconChamfer = chamfer * 0.7
	local iconSize2 = iconHalf * 2
	local texChamfer = (iconChamfer / iconSize2) * (1 - 2 * texZoom)

	-- Pre-compute all icon data and sort by texture to minimize state changes
	local entries = iconEntries
	local entryCount = 0
	for i = 1, teamsToRenderCount do
		local entry = teamsToRender[i]
		local teamID = entry.teamID
		local worldX, worldZ = entry.x, entry.z
		local texPath = getStartUnitTexture(teamID)
		if texPath then
			local drawX, drawY
			if rotation == ROTATION.DEG_0 then
				drawX = worldX * sxOverMapX
				drawY = sz - worldZ * szOverMapZ
			elseif rotation == ROTATION.DEG_90 then
				drawX = worldZ * sxOverMapZ
				drawY = worldX * szOverMapX
			elseif rotation == ROTATION.DEG_180 then
				drawX = sx - worldX * sxOverMapX
				drawY = worldZ * szOverMapZ
			elseif rotation == ROTATION.DEG_270 then
				drawX = sx - worldZ * sxOverMapZ
				drawY = sz - worldX * szOverMapX
			else
				drawX = worldX * sxOverMapX
				drawY = sz - worldZ * szOverMapZ
			end
			drawX = math.floor(drawX + 0.5)
			drawY = math.floor(drawY + 0.5)
			local r, g, b = GetTeamColor(teamID)
			entryCount = entryCount + 1
			local iconEntry = entries[entryCount]
			if not iconEntry then
				iconEntry = {}
				entries[entryCount] = iconEntry
			end
			iconEntry.drawX = drawX
			iconEntry.drawY = drawY
			iconEntry.r = r
			iconEntry.g = g
			iconEntry.b = b
			iconEntry.texPath = texPath
		end
	end

	if iconEntriesCount > entryCount then
		for i = entryCount + 1, iconEntriesCount do
			entries[i] = nil
		end
	end
	iconEntriesCount = entryCount

	-- Sort by texture path to batch texture state changes
	table.sort(entries, compareIconEntryByTexture)

	return gl.CreateList(function()
		-- Draw all borders + team-color backgrounds first (no texture needed)
		glTexture(false)
		for i = 1, entryCount do
			local e = entries[i]
			local x1, y1 = e.drawX - halfSize, e.drawY - halfSize
			local x2, y2 = e.drawX + halfSize, e.drawY + halfSize
			local bx1, by1 = x1 - borderSize, y1 - borderSize
			local bx2, by2 = x2 + borderSize, y2 + borderSize

			glColor(0, 0, 0, 0.25)
			borderX1, borderY1, borderX2, borderY2 = bx1, by1, bx2, by2
			borderChamferShared = borderChamfer
			glBeginEnd(GL_POLYGON, drawBorderPolygon)

			glColor(e.r, e.g, e.b, 0.7)
			fillX1, fillY1, fillX2, fillY2 = x1, y1, x2, y2
			fillChamferShared = chamfer
			glBeginEnd(GL_POLYGON, drawFillPolygon)
		end

		-- Draw all textured icons (sorted by texture to minimize state changes)
		glColor(1, 1, 1, 1)
		iconChamferShared = iconChamfer
		texZoomShared = texZoom
		texChamferShared = texChamfer
		local prevTex = nil
		for i = 1, entryCount do
			local e = entries[i]
			if e.texPath ~= prevTex then
				glTexture(e.texPath)
				prevTex = e.texPath
			end
			iconX1, iconY1 = e.drawX - iconHalf, e.drawY - iconHalf
			iconX2, iconY2 = e.drawX + iconHalf, e.drawY + iconHalf
			glBeginEnd(GL_POLYGON, drawIconPolygon)
		end
		glTexture(false)
	end)
end

local function DrawStartUnitIcons(sx, sz, inPip)
	-- Skip caching during drag (position follows mouse every frame)
	if draggingTeamID then
		invalidateMinimapIcons()
		local tempList = buildIconList(sx, sz)
		if tempList then
			glCallList(tempList)
			gl.DeleteList(tempList)
		end
		return
	end

	-- Use cached display list if valid
	if inPip then
		if pipIconList and pipIconListSx == sx and pipIconListSz == sz then
			glCallList(pipIconList)
			return
		end
		if pipIconList then
			gl.DeleteList(pipIconList)
		end
		pipIconList = buildIconList(sx, sz)
		pipIconListSx = sx
		pipIconListSz = sz
		glCallList(pipIconList)
	else
		if minimapIconList and minimapIconListSx == sx and minimapIconListSz == sz then
			glCallList(minimapIconList)
			return
		end
		if minimapIconList then
			gl.DeleteList(minimapIconList)
		end
		minimapIconList = buildIconList(sx, sz)
		minimapIconListSx = sx
		minimapIconListSz = sz
		glCallList(minimapIconList)
	end
end

local function InitStartPolygons()
	local gaiaAllyTeamID
	if Spring.GetGaiaTeamID() then
		gaiaAllyTeamID = select(6, spGetTeamInfo(Spring.GetGaiaTeamID(), false))
	end

	-- Polygon overlays render only for explicit modoption sources. When the
	-- hardcoded fallback fires we defer to the engine startrect path below so
	-- the lobby/host's rectangles remain authoritative.
	local configLoaded = false
	local ParseBoxes = StartboxLib and StartboxLib.ParseBoxes
	if ParseBoxes then
		local pok, startBoxConfig, _, isExplicit = pcall(ParseBoxes)
		if pok and startBoxConfig and isExplicit then
			local activeAllyTeams = {}
			for _, atID in ipairs(Spring.GetAllyTeamList()) do
				activeAllyTeams[atID] = true
			end
			for allyTeamID, entry in pairs(startBoxConfig) do
				if
					allyTeamID ~= gaiaAllyTeamID
					and activeAllyTeams[allyTeamID]
					and entry.boxes
					and not entry.wholeMap
				then
					for _, polygon in ipairs(entry.boxes) do
						StartPolygons[#StartPolygons + 1] = { team = allyTeamID, poly = polygon }
					end
					configLoaded = true
				end
			end
		end
	end

	-- fall back to engine AABB if no polygon configs were loaded
	if not configLoaded then
		for i, teamID in ipairs(Spring.GetAllyTeamList()) do
			if teamID ~= gaiaAllyTeamID then
				local xn, zn, xp, zp = Spring.GetAllyTeamStartBox(teamID)
				StartPolygons[#StartPolygons + 1] =
					{ team = teamID, poly = { { xn, zn }, { xp, zn }, { xp, zp }, { xn, zp } } }
			end
		end
	end

	if autoReload and false then
		-- MANUAL OVERRIDE FOR DEBUGGING
		-- lets add a bunch of silly StartPolygons:
		StartPolygons = {}
		for i = 2, 8 do
			local x0 = mathRandom(0, Game.mapSizeX)
			local y0 = mathRandom(0, Game.mapSizeZ)
			local polygon = { { x0, y0 } }

			for j = 2, math.ceil(mathRandom() * 10) do
				local x1 = mathRandom(0, Game.mapSizeX / 5)
				local y1 = mathRandom(0, Game.mapSizeZ / 5)
				polygon[#polygon + 1] = { x0 + x1, y0 + y1 }
			end
			StartPolygons[#StartPolygons + 1] = { team = i, poly = polygon }
		end
	end

	local numStartPolygons = #StartPolygons

	-- The shader requires at least 2 entries to avoid edge cases
	if numStartPolygons < 2 and numStartPolygons > 0 then
		StartPolygons[#StartPolygons + 1] = StartPolygons[1]
		numStartPolygons = numStartPolygons + 1
	end

	-- Sort so same-team polygons are not adjacent in the buffer.
	-- The shader merges consecutive same-teamID vertex blocks into one polygon,
	-- so we interleave by sorting on (index within team, teamID).
	local teamIndex = {}
	for i = 1, numStartPolygons do
		local t = StartPolygons[i].team
		teamIndex[t] = (teamIndex[t] or 0) + 1
		StartPolygons[i].sortKey = teamIndex[t]
	end
	table.sort(StartPolygons, function(a, b)
		if a.sortKey ~= b.sortKey then
			return a.sortKey < b.sortKey
		end
		return a.team < b.team
	end)

	shaderSourceCache.shaderConfig.NUM_BOXES = numStartPolygons

	local minY, maxY = Spring.GetGroundExtremes()
	local waterlevel = (Spring.GetModOption and Spring.GetModOptions().map_waterlevel) or 0
	if waterlevel > 0 then
		minY = minY - waterlevel
		maxY = maxY - waterlevel
	end
	shaderSourceCache.shaderConfig.MINY = minY - 1024
	shaderSourceCache.shaderConfig.MAXY = maxY + 1024

	local numvertices = 0
	local bufferdata = {}
	local numPolygons = 0
	for _, entry in ipairs(StartPolygons) do
		numPolygons = numPolygons + 1
		local polygon = entry.poly
		local teamID = entry.team
		local numPoints = #polygon
		for _, vertex in ipairs(polygon) do
			local x, z = vertex[1], vertex[2]
			bufferdata[#bufferdata + 1] = teamID
			bufferdata[#bufferdata + 1] = numPoints
			bufferdata[#bufferdata + 1] = x
			bufferdata[#bufferdata + 1] = z
			numvertices = numvertices + 1
		end
	end

	-- SHADER_STORAGE_BUFFER MUST HAVE 64 byte aligned data
	if numvertices % 4 ~= 0 then
		for i = 1, ((4 - (numvertices % 4)) * 4) do
			bufferdata[#bufferdata + 1] = -1
		end
		numvertices = numvertices + (4 - numvertices % 4)
	end

	startPolygonBuffer = gl.GetVBO(GL_SHADER_STORAGE_BUFFER, false) -- not updated a lot
	startPolygonBuffer:Define(numvertices, { { id = 0, name = "starttriangles", size = 4 } })
	startPolygonBuffer:Upload(bufferdata) --, -1, 0, 0, numvertices-1)

	-- Only the bake walks the polygons; the draw shader reads the baked field.
	local sdfError
	startPolygonSDF, sdfError = StartPolygonSDF.Create({
		format = GL.RGBA16F, -- sign, edge distance near zero and small integer flags all fit half floats
		shaderName = "Start Polygons SDF bake GL4",
		shaderConfig = {
			NUM_POLYGONS = numPolygons,
			NUM_POINTS = numvertices,
			SCAV_ALLYTEAM_ID = scavengerAIAllyTeamID, -- these neatly become undefined if not present
			RAPTOR_ALLYTEAM_ID = raptorsAIAllyTeamID,
		},
	})
	if not startPolygonSDF then
		spEcho("Error: Start Polygons " .. tostring(sdfError))
		widgetHandler:RemoveWidget()
		return
	end

	shaderSourceCache.shaderConfig.NUM_POLYGONS = numPolygons
	shaderSourceCache.shaderConfig.NUM_POINTS = numvertices
	startPolygonShader = LuaShader.CheckShaderUpdates(shaderSourceCache) or startPolygonShader

	if not startPolygonShader then
		spEcho("Error: startPolygonShader shader not initialized")
		widgetHandler:RemoveWidget()
		return
	end
	fullScreenRectVAO = InstanceVBOTable.fillVAOSlots(InstanceVBOTable.MakeTexRectVAO())

	local coneVBO, numConeVertices = InstanceVBOTable.makeConeVBO(32, 100, 25)
	startConeVBOTable = InstanceVBOTable.makeInstanceVBOTable(
		{
			-- Cause 0-1-2 contain primitive per-vertex data
			{ id = 3, name = "worldposradius", size = 4 }, -- xpos, ypos, zpos, radius
			{ id = 4, name = "teamColor", size = 4 }, -- rgba
		},
		64, -- maxelements
		"StartConeVBO" -- name
	)
	startConeVBOTable.numVertices = numConeVertices
	if startConeVBOTable == nil then
		Spring.Echo("Failed to create StartConeVBO")
		widgetHandler:RemoveWidget()
		return
	end

	startConeVBOTable.vertexVBO = coneVBO

	startConeVBOTable.VAO = InstanceVBOTable.fillVAOSlots(
		InstanceVBOTable.makeVAOandAttach(startConeVBOTable.vertexVBO, startConeVBOTable.instanceVBO),
		false,
		true
	)

	startConeShader = LuaShader.CheckShaderUpdates(coneShaderSourceCache) or startConeShader

	if not startConeShader then
		spEcho("Error: startConeShader shader not initialized")
		widgetHandler:RemoveWidget()
		return
	end
end

--------------------------------------------------------------------------------

function widget:Initialize()
	if spGetGameFrame() > 1 then
		widgetHandler:RemoveWidget()
		return
	end

	tooCloseToSpawn = Spring.GetGameRulesParam("tooCloseToSpawn") or 350

	WG.map_startbox = {}
	WG.map_startbox.GetEffectiveStartPosition = getEffectiveStartPosition

	updateTeamList()
	assignTeamColors()

	gaiaTeamID = Spring.GetGaiaTeamID()

	for _, teamID in ipairs(cachedTeamList) do
		if teamID ~= gaiaTeamID then
			local _, _, _, isAI, _, _ = spGetTeamInfo(teamID, false)
			if isAI then
				local startX, _, startZ = spGetTeamStartPosition(teamID)
				local mxNum, mzNum, aiManualPlacement = getCachedManualPlacement(teamID)

				if (startX and startZ and startX > 0 and startZ > 0) or aiManualPlacement then
					if aiManualPlacement then
						if mxNum and mzNum then
							startX, startZ = mxNum, mzNum
						end
					end

					if startX and startZ then
						aiPlacedPositions[teamID] = { x = startX, z = startZ }
						aiPlacementStatus[teamID] = true
					end
				else
					aiPlacementStatus[teamID] = false
				end
			end
		end
	end

	hasStartbox = StartboxLib.HasStartbox(myAllyTeamID)
	createInfotextList()

	InitStartPolygons()
end

function widget:GadgetCoopStartPoint(playerID, x, y, z)
	CoopStartPoint(playerID, x, y, z)
end

local function removeTeamLists()
	for _, teamID in ipairs(cachedTeamList) do
		if commanderNameList[teamID] ~= nil then
			gl.DeleteList(commanderNameList[teamID].list)
		end
	end
	commanderNameList = {}
end

local function removeLists()
	if infotextList then
		gl.DeleteList(infotextList)
		infotextList = nil
	end
	removeTeamLists()
	invalidateMinimapIcons()
end

function widget:Shutdown()
	if startPolygonSDF then
		startPolygonSDF:Delete()
		startPolygonSDF = nil
	end
	removeLists()
	gl.DeleteFont(font)
	gl.DeleteFont(font2)
	if shadowFont then
		gl.DeleteFont(shadowFont)
	end
	WG.map_startbox = nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:DrawWorldPreUnit()
	if autoReload then
		startPolygonShader = LuaShader.CheckShaderUpdates(shaderSourceCache) or startPolygonShader
		startConeShader = LuaShader.CheckShaderUpdates(coneShaderSourceCache) or startConeShader
	end
	DrawStartPolygons(false)
end

local drawStartCones = false
local coneInstanceData = {}

function widget:DrawWorld()
	clearPosCache()
	updateTeamsToRender() -- Calculate visibility once per frame
	if teamsToRenderCount == 0 then
		return
	end

	gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	gl.Color(1.0, 0.0, 0.0, 0.3)

	if drawStartCones then
		InstanceVBOTable.clearInstanceTable(startConeVBOTable)
	end

	local time, alpha
	if drawStartCones then
		time = Spring.DiffTimers(Spring.GetTimer(), startTimer)
		alpha = 0.5 + mathAbs(((time * 3) % 1) - 0.5)
	end

	for i = 1, teamsToRenderCount do
		local entry = teamsToRender[i]
		local teamID = entry.teamID
		local x, y, z = entry.x, entry.y, entry.z
		local isAI = entry.isAI

		if drawStartCones then
			local color = teamColorComponents[teamID]
			if color then
				coneInstanceData[1], coneInstanceData[2], coneInstanceData[3], coneInstanceData[4] = x, y, z, 1
				coneInstanceData[5], coneInstanceData[6], coneInstanceData[7], coneInstanceData[8] =
					color[1], color[2], color[3], alpha
				pushElementInstance(startConeVBOTable, coneInstanceData, nil, nil, true)
			end
		end

		if teamID == myTeamID then
			amPlaced = true
		end

		if teamID ~= myTeamID and (not isAI or aiPlacedPositions[teamID]) then
			glDrawGroundCircle(x, y, z, tooCloseToSpawn, 32)
		end
	end

	if drawStartCones then
		InstanceVBOTable.uploadAllElements(startConeVBOTable)
		DrawStartCones(false)
	end
end

function widget:DrawScreenEffects()
	if teamsToRenderCount == 0 then
		clearPosCache()
		updateTeamsToRender()
		if teamsToRenderCount == 0 then
			return
		end
	end

	-- show the names over the team start positions
	for i = 1, teamsToRenderCount do
		local entry = teamsToRender[i]
		local teamID = entry.teamID
		local x, y, z = entry.x, entry.y, entry.z
		local name = entry.displayName

		if name then
			local sx, sy, sz = Spring.WorldToScreenCoords(x, y + 120, z)
			if sz < 1 then
				drawName(sx, sy, name, teamID)
			end
		end
	end
end

function widget:DrawScreen()
	if not isSpec and infotextList then
		gl.PushMatrix()
		gl.Translate(vsx / 2, vsy / 6.2, 0)
		gl.Scale(1 * widgetScale, 1 * widgetScale, 1)
		gl.CallList(infotextList)
		gl.PopMatrix()
	end
end

function widget:DrawInMiniMap(sx, sz)
	if gameFrame > 1 then
		widgetHandler:RemoveWidget()
		return
	end

	-- Check if we're being called from PIP minimap
	local inPip = WG.minimap and WG.minimap.isDrawingInPip

	DrawStartPolygons(true)
	DrawStartUnitIcons(sx, sz, inPip)
end

function widget:ViewResize(x, y)
	vsx, vsy = x, y
	widgetScale = (0.75 + (vsx * vsy / 7500000))

	local currRot = getCurrentMiniMapRotationOption()
	if currRot == ROTATION.DEG_90 or currRot == ROTATION.DEG_270 then
		startPosScale = (vsx * startPosRatio) / select(4, Spring.GetMiniMapGeometry())
	else
		startPosScale = (vsx * startPosRatio) / select(3, Spring.GetMiniMapGeometry())
	end
	removeTeamLists()
	invalidateMinimapIcons()
	usedFontSize = fontSize * widgetScale
	local newFontfileScale = (0.5 + (vsx * vsy / 5700000))
	if fontfileScale ~= newFontfileScale then
		fontfileScale = newFontfileScale
		gl.DeleteFont(font)
		gl.DeleteFont(font2)
		font = gl.LoadFont(
			fontfile,
			fontfileSize * fontfileScale,
			fontfileOutlineSize * fontfileScale,
			fontfileOutlineStrength
		)
		font2 = gl.LoadFont(
			fontfile2,
			fontfileSize * fontfileScale,
			fontfileOutlineSize * fontfileScale,
			fontfileOutlineStrength2
		)
		if shadowFont then
			gl.DeleteFont(shadowFont)
			shadowFont = gl.LoadFont(fontfile, fontfileSize * fontfileScale, 35 * fontfileScale, 1.6)
		end
		createInfotextList()
	end
end

-- reset needed when waterlevel has changed by gadget (modoption)

local sec = 0
local updateCounter = 0
local lastKnownPlacements = {}
local currentPlacements = {}
local startPointTable = {}
local lastStartUnits = {}
function widget:Update(delta)
	myAllyTeamID = Spring.GetLocalAllyTeamID()
	gameFrame = spGetGameFrame()
	local currRot = getCurrentMiniMapRotationOption()
	if lastRot ~= currRot then
		lastRot = currRot
		widget:ViewResize(vsx, vsy)
		return
	end
	if gameFrame > 1 then
		widgetHandler:RemoveWidget()
	end
	if not placeVoiceNotifTimer then
		placeVoiceNotifTimer = os.clock() + 30
	end

	if draftMode == nil or draftMode == "disabled" then -- otherwise draft mod will play it instead
		if
			not isSpec
			and not amPlaced
			and not playedChooseStartLoc
			and placeVoiceNotifTimer < os.clock()
			and WG.notifications
		then
			playedChooseStartLoc = true
			WG.notifications.addEvent("ChooseStartLoc", true)
		end
	end

	sec = sec + delta
	if sec > 1 then
		sec = 0
		if assignTeamColors() then
			removeTeamLists()
			invalidateMinimapIcons()
		end
	end

	if gameFrame <= 0 and Game.startPosType == 2 then
		updateCounter = updateCounter + 1
		if updateCounter % 30 == 0 then
			for k in pairs(currentPlacements) do
				currentPlacements[k] = nil
			end
			updateTeamList()

			local hasResync = false
			for _, teamID in ipairs(cachedTeamList) do
				if teamID ~= gaiaTeamID then
					-- the minimap icons show the start unit
					local startUnit = spGetTeamRulesParam(teamID, "startUnit")
					if lastStartUnits[teamID] ~= startUnit then
						lastStartUnits[teamID] = startUnit
						invalidateMinimapIcons()
					end

					local _, _, _, isAI = spGetTeamInfo(teamID, false)
					if isAI then
						local startX, _, startZ = spGetTeamStartPosition(teamID)
						if startX and startZ and startX > 0 and startZ > 0 then
							local existing = aiPlacedPositions[teamID]
							if existing then
								if existing.x ~= startX or existing.z ~= startZ then
									existing.x, existing.z = startX, startZ
									invalidatePosCacheEntry(teamID)
									hasResync = true
								end
							else
								aiPlacedPositions[teamID] = { x = startX, z = startZ }
								hasResync = true
							end
							aiPlacementStatus[teamID] = true
						else
							local mxNum, mzNum, aiManualPlacement = getCachedManualPlacement(teamID)
							if aiManualPlacement then
								if mxNum and mzNum then
									local existing = aiPlacedPositions[teamID]
									if existing then
										if existing.x ~= mxNum or existing.z ~= mzNum then
											existing.x, existing.z = mxNum, mzNum
											invalidatePosCacheEntry(teamID)
											hasResync = true
										end
									else
										aiPlacedPositions[teamID] = { x = mxNum, z = mzNum }
										hasResync = true
									end
									aiPlacementStatus[teamID] = true
								else
									if aiPlacedPositions[teamID] then
										aiPlacedPositions[teamID] = nil
										invalidatePosCacheEntry(teamID)
										hasResync = true
									end
									aiPlacementStatus[teamID] = false
								end
							else
								if aiPlacedPositions[teamID] then
									aiPlacedPositions[teamID] = nil
									invalidatePosCacheEntry(teamID)
									hasResync = true
								end
								aiPlacementStatus[teamID] = false
							end
						end
					end

					local x, y, z = spGetTeamStartPosition(teamID)
					local playerID = select(2, spGetTeamInfo(teamID, false))
					if coopStartPoints[playerID] then
						x, z = coopStartPoints[playerID][1], coopStartPoints[playerID][3]
					end
					if aiPlacedPositions[teamID] then
						x, z = aiPlacedPositions[teamID].x, aiPlacedPositions[teamID].z
					end
					if x and x > 0 and z and z > 0 then
						local existing = currentPlacements[teamID]
						if existing then
							existing.x, existing.z = x, z
						else
							currentPlacements[teamID] = { x = x, z = z }
						end
					end
				end
			end

			local hasChanges = hasResync
			if not hasChanges then
				for teamID, placement in pairs(currentPlacements) do
					if
						not lastKnownPlacements[teamID]
						or lastKnownPlacements[teamID].x ~= placement.x
						or lastKnownPlacements[teamID].z ~= placement.z
					then
						hasChanges = true
						break
					end
				end
			end

			if not hasChanges then
				for teamID, placement in pairs(lastKnownPlacements) do
					if not currentPlacements[teamID] then
						hasChanges = true
						break
					end
				end
			end

			if hasChanges then
				for k in pairs(lastKnownPlacements) do
					lastKnownPlacements[k] = nil
				end
				for teamID, placement in pairs(currentPlacements) do
					local existing = lastKnownPlacements[teamID]
					if existing then
						existing.x, existing.z = placement.x, placement.z
					else
						lastKnownPlacements[teamID] = { x = placement.x, z = placement.z }
					end
				end

				for k in pairs(aiPredictedPositions) do
					aiPredictedPositions[k] = nil
				end
				for k in pairs(startPointTable) do
					startPointTable[k] = nil
				end
				for teamID, placement in pairs(currentPlacements) do
					local existing = startPointTable[teamID]
					if existing then
						existing[1], existing[2] = placement.x, placement.z
					else
						startPointTable[teamID] = { placement.x, placement.z }
					end
				end

				for _, teamID in ipairs(cachedTeamList) do
					if teamID ~= gaiaTeamID then
						local _, _, _, isAI, _, allyTeamID = spGetTeamInfo(teamID, false)
						if
							isAI
							and not aiPlacedPositions[teamID]
							and (
								allyTeamID == myAllyTeamID
								or isSpec
								or Spring.IsCheatingEnabled()
								or allowEnemyAIPlacement
							)
						then
							local xmin, zmin, xmax, zmax = Spring.GetAllyTeamStartBox(allyTeamID)
							local x, z = GuessStartSpot(teamID, allyTeamID, xmin, zmin, xmax, zmax, startPointTable)
							if x and x > 0 and z and z > 0 then
								local prevPos = aiPredictedPositions[teamID]
								if not prevPos or prevPos.x ~= x or prevPos.z ~= z then
									local existing = aiPredictedPositions[teamID]
									if existing then
										existing.x, existing.z = x, z
									else
										aiPredictedPositions[teamID] = { x = x, z = z }
									end
									invalidatePosCacheEntry(teamID)
									hasChanges = true
								end
							end
						end
					end
				end

				if hasChanges then
					invalidateMinimapIcons()
					notifySpawnPositionsChanged()
				end
			end
		end
	end
end

-- the same senders game_initial_spawn.lua accepts a position from
local function canPlaceAI(playerID, teamID)
	local _, _, playerIsSpec, _, allyTeamID = spGetPlayerInfo(playerID, false)
	local _, _, _, isAI, _, aiAllyTeamID = spGetTeamInfo(teamID, false)
	return playerIsSpec == false and isAI and (aiAllyTeamID == allyTeamID or allowEnemyAIPlacement)
end

local function getSenderName(playerID)
	return WG.playernames and WG.playernames.getPlayername(playerID) or spGetPlayerInfo(playerID, false)
end

function widget:RecvLuaMsg(msg, playerID)
	if string.sub(msg, 1, 16) == "aiPlacementMode:" then
		local teamID = tonumber(string.sub(msg, 17))
		if teamID and canPlaceAI(playerID, teamID) then
			aiCurrentlyBeingPlaced = teamID
		end
	elseif string.sub(msg, 1, 18) == "aiPlacementCancel:" then
		if aiCurrentlyBeingPlaced and canPlaceAI(playerID, aiCurrentlyBeingPlaced) then
			aiCurrentlyBeingPlaced = nil
		end
	elseif string.sub(msg, 1, 20) == "aiPlacementComplete:" then
		local data = string.sub(msg, 21)
		local teamID, x, z = string.match(data, "(%d+):([%d%.]+):([%d%.]+)")
		if teamID and x and z then
			teamID = tonumber(teamID)
			x = tonumber(x)
			z = tonumber(z)
			if not canPlaceAI(playerID, teamID) then
				return
			end
			if x == 0 and z == 0 then
				aiPlacedPositions[teamID] = nil
				aiPlacementStatus[teamID] = false
				invalidatePosCacheEntry(teamID)
				aiLocationI18NTable.playerName = getSenderName(playerID)
				aiLocationI18NTable.aiName = getAIName(teamID)
				Spring.SendMessage(BAR.I18N("ui.startbox.aiStartLocationRemoved", aiLocationI18NTable))
			else
				aiPlacedPositions[teamID] = { x = x, z = z }
				aiPlacementStatus[teamID] = true
				invalidatePosCacheEntry(teamID)
				aiLocationI18NTable.playerName = getSenderName(playerID)
				aiLocationI18NTable.aiName = getAIName(teamID)
				Spring.SendMessage(BAR.I18N("ui.startbox.aiStartLocationChanged", aiLocationI18NTable))
			end

			invalidateMinimapIcons()
			notifySpawnPositionsChanged()
		end
	end
end

function widget:MousePress(x, y, button)
	if gameFrame > 0 or isSpec then
		return false
	end

	if draggingTeamID and button ~= LEFT_BUTTON then
		draggingTeamID = nil
		dragOffsetX = 0
		dragOffsetZ = 0
		return true
	end

	if button ~= LEFT_BUTTON and button ~= RIGHT_BUTTON then
		return false
	end

	local traceType, pos = Spring.TraceScreenRay(x, y, true)
	if traceType ~= "ground" then
		return false
	end
	local worldX, worldY, worldZ = pos[1], pos[2], pos[3]

	if button == RIGHT_BUTTON then
		if aiCurrentlyBeingPlaced then
			aiCurrentlyBeingPlaced = nil
			Spring.SendLuaUIMsg("aiPlacementCancel:")
			return true
		end

		for teamID, placedPos in pairs(aiPlacedPositions) do
			if placedPos.x and placedPos.z then
				local _, _, _, isAI, _, aiAllyTeamID = spGetTeamInfo(teamID, false)
				if isAI and (aiAllyTeamID == myAllyTeamID or allowEnemyAIPlacement) then
					local dx = worldX - placedPos.x
					local dz = worldZ - placedPos.z
					if (dx * dx + dz * dz) <= (CONE_CLICK_RADIUS * CONE_CLICK_RADIUS) then
						aiPlacedPositions[teamID] = nil
						Spring.SendLuaRulesMsg("aiPlacedPosition:" .. teamID .. ":0:0")
						Spring.SendLuaUIMsg("aiPlacementComplete:" .. teamID .. ":0:0")
						return true
					end
				end
			end
		end
		return false
	end

	if aiCurrentlyBeingPlaced then
		local aiTeamID = aiCurrentlyBeingPlaced
		local _, _, _, _, _, aiAllyTeamID = spGetTeamInfo(aiTeamID, false)

		if StartboxLib.HasStartbox(aiAllyTeamID) then
			if StartboxLib.IsInside(aiAllyTeamID, worldX, worldZ) then
				Spring.SendLuaRulesMsg("aiPlacedPosition:" .. aiTeamID .. ":" .. worldX .. ":" .. worldZ)
				aiCurrentlyBeingPlaced = nil
				return true
			end
		end
		return false
	end

	for _, teamID in ipairs(cachedTeamList) do
		local _, _, _, isAI, _, aiAllyTeamID = spGetTeamInfo(teamID, false)
		if isAI and (aiAllyTeamID == myAllyTeamID or allowEnemyAIPlacement) then
			local coneX, coneZ
			local placedPos = aiPlacedPositions[teamID]
			local predictedPos = aiPredictedPositions[teamID]

			if placedPos and placedPos.x and placedPos.z then
				coneX, coneZ = placedPos.x, placedPos.z
			elseif predictedPos and predictedPos.x and predictedPos.z then
				coneX, coneZ = predictedPos.x, predictedPos.z
			end

			if coneX and coneZ then
				local dx = worldX - coneX
				local dz = worldZ - coneZ
				if (dx * dx + dz * dz) <= (CONE_CLICK_RADIUS * CONE_CLICK_RADIUS) then
					draggingTeamID = teamID
					dragOffsetX = coneX - worldX
					dragOffsetZ = coneZ - worldZ
					return true
				end
			end
		end
	end

	local _, activeCommand = Spring.GetActiveCommand()
	if not activeCommand then
		spRequestStartPosition(worldX, worldY, worldZ, false)
		return true
	end

	return false
end

function widget:MouseRelease(x, y, button)
	if gameFrame > 0 then
		return false
	end

	if button == LEFT_BUTTON and draggingTeamID then
		local traceType, pos = Spring.TraceScreenRay(x, y, true)
		if traceType == "ground" then
			local worldX, worldY, worldZ = pos[1], pos[2], pos[3]
			local finalX = worldX + dragOffsetX
			local finalZ = worldZ + dragOffsetZ

			local _, _, _, _, _, aiAllyTeamID = spGetTeamInfo(draggingTeamID, false)
			if StartboxLib.HasStartbox(aiAllyTeamID) then
				if StartboxLib.IsInside(aiAllyTeamID, finalX, finalZ) then
					aiPlacedPositions[draggingTeamID] = { x = finalX, z = finalZ }
					posCache[draggingTeamID] = nil
					Spring.SendLuaRulesMsg("aiPlacedPosition:" .. draggingTeamID .. ":" .. finalX .. ":" .. finalZ)
					notifySpawnPositionsChanged()
				end
			end
		end

		draggingTeamID = nil
		dragOffsetX = 0
		dragOffsetZ = 0
		return true
	end

	return false
end

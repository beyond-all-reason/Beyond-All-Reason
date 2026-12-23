local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Projectile Target AoE",
		desc = "Shows impact target indicators for launched starburst missiles and nukes.",
		author = "Floris",
		version = "1.0",
		date = "January 2026",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Localized functions
--------------------------------------------------------------------------------
local max = math.max
local min = math.min
local floor = math.floor
local ceil = math.ceil
local sqrt = math.sqrt
local sin = math.sin
local cos = math.cos
local pi = math.pi
local tau = math.tau
local rad = math.rad

local osClock = os.clock

local spGetAllProjectiles = Spring.GetAllProjectiles
local spGetProjectileDefID = Spring.GetProjectileDefID
local spGetProjectileTarget = Spring.GetProjectileTarget
local spGetProjectilePosition = Spring.GetProjectilePosition
local spGetProjectileVelocity = Spring.GetProjectileVelocity
local spGetProjectileTimeToLive = Spring.GetProjectileTimeToLive
local spGetProjectileOwnerID = Spring.GetProjectileOwnerID
local spGetGroundHeight = Spring.GetGroundHeight
local spGetGroundExtremes = Spring.GetGroundExtremes
local spTraceRayGroundBetweenPositions = Spring.TraceRayGroundBetweenPositions
local spGetMyAllyTeamID = Spring.GetLocalAllyTeamID
local spGetProjectileTeamID = Spring.GetProjectileTeamID
local spGetTeamInfo = Spring.GetTeamInfo
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetUnitExperience = Spring.GetUnitExperience
local spGetViewGeometry = Spring.GetViewGeometry
local spIsGUIHidden = Spring.IsGUIHidden
local spGetSpectatingState = Spring.GetSpectatingState
local spGetMyTeamID = Spring.GetLocalTeamID
local spIsSphereInView = Spring.IsSphereInView
local spGetCameraPosition = Spring.GetCameraPosition

local Starburst = require("modules/starburst")
local getStarburstWeapon = Starburst.getStarburstWeapon
local stepStarburst = Starburst.stepStarburst

local Verticalize = require("modules/verticalize")
local getVerticalizeWeapon = Verticalize.getVerticalizeWeapon
local getInFlightImpact = Verticalize.getInFlightImpact

local MinimapUtils = require("luaui/Include/minimap_utils")
local getCurrentMiniMapRotationOption = MinimapUtils.getCurrentMiniMapRotationOption
local ROTATION = MinimapUtils.ROTATION

local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ
local gameSpeed = Game.gameSpeed

local glBeginEnd = gl.BeginEnd
local glCallList = gl.CallList
local glCreateList = gl.CreateList
local glColor = gl.Color
local glDeleteList = gl.DeleteList
local glLineWidth = gl.LineWidth
local glPopMatrix = gl.PopMatrix
local glPushMatrix = gl.PushMatrix
local glRotate = gl.Rotate
local glScale = gl.Scale
local glTranslate = gl.Translate
local glVertex = gl.Vertex
local glDepthTest = gl.DepthTest

local GL_LINE_LOOP = GL.LINE_LOOP
local GL_LINES = GL.LINES
local GL_TRIANGLES = GL.TRIANGLES

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------
local Config = {
	minAoeThreshold = 30, -- Minimum AOE to show indicator
	circleDivs = 32, -- Circle segments
	baseLineWidth = 1.3, -- Base line width
	updateInterval = 0.25, -- Seconds between projectile updates (0 = every frame)
	impactFadeDuration = 0.66, -- Seconds to fade out after impact
	impactFadeEndEarly = 1.2, -- Seconds to start fading out before impact

	-- Colors (RGBA)
	allyColor = { 1.0, 0.3, 0.2, 1.0 }, -- Red for allied (your missiles)
	enemyColor = { 1.0, 0.3, 0.2, 1.0 }, -- Red for enemy (same, they shouldn't show for players)
	paralyzerColor = { 0.2, 0.8, 1.0, 1.0 }, -- Cyan for paralyzer weapons
	nukeAllyColor = { 1.0, 0.2, 0.0, 1.0 }, -- Orange for allied nukes
	nukeEnemyColor = { 1.0, 0.0, 0.0, 1.0 }, -- Bright red for enemy nukes
	junoAllyColor = { 0.2, 1.0, 0.2, 1.0 }, -- Green for allied juno missiles
	junoEnemyColor = { 0.2, 1.0, 0.2, 1.0 }, -- Green for enemy juno missiles

	-- Animation
	blinkSpeed = 0, -- Blinks per second at max urgency
	rotationSpeedMax = 100, -- Degrees per second at start
	rotationSpeedMin = 30, -- Degrees per second at end
	pulseMinOpacity = 0.2,
	pulseMaxOpacity = 0.4,
	targetMarkerTickStartRadius = 0.95,
	targetMarkerTickEndRadius = 0.34,
	targetMarkerTickLength = 0.15,
	targetMarkerTickCloseExponent = 0.7,
	targetMarkerTickEarlyProgress = 0.4,
	targetMarkerTickEarlyDuration = 0.35,

	-- Camera distance fade for smaller (non-nuke) starburst indicators
	smallAoeFadeStartDist = 3200, -- Distance at which indicators start fading
	smallAoeFadeEndDist = 6400, -- Distance at which indicators are fully invisible

	-- Ring animation
	ringCount = 4, -- Number of concentric rings
	ringPulseSpeed = 0.015, -- Ring pulse animation speed

	-- Nuke sub-layer animation
	nukeSubLayerMin = 12, -- Minimum sub-layers per trefoil blade
	nukeSubLayerMax = 64, -- Maximum sub-layers per trefoil blade
	nukeSubLayerAoeDivisor = 40, -- AOE / this = number of sub-layers
	nukeWaveSpeed = 1, -- Wave cycles per second (outside to inside)
	nukeWaveCount = 1.2, -- Number of wave bands visible across the shape at once
	nukeSubLayerGap = 0.25, -- Gap between sub-layers as fraction of layer thickness
	nukeBaseOpacity = 0.9, -- Overall opacity multiplier for nuke trefoil indicator (0-1)
	nukeGradientStrength = 0.75, -- Gradient strength: 0 = uniform, 1 = outer fully bright / inner fully dim
}

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------
local trackedProjectiles = {} -- Active projectiles we're tracking
local trackedCount = 0 -- Number of tracked projectiles (avoids pairs iteration)
local trackedNukeCount = 0 -- Number of tracked nuke projectiles (avoids iteration)
local fadingImpacts = {} -- Recently impacted targets that should fade out
local fadingImpactCount = 0 -- Number of active fading impacts
local starburstWeapons = {} -- Cache of starburst weapon info
local launcherDefs = {} -- [unitDefID] = true when it carries such a weapon, "allied" when teammates see its impacts too
local launchers = {} -- [unitID] = true for launchers whose missiles we would track
local launcherCount = 0 -- Without launchers a player's projectile scan is skipped
local isScanPending = true -- One more scan is due: a lost launcher may have fired since the last one
local circleList = nil -- Display list for circle
local targetMarkerList = nil -- Display list for target marker
local targetMarkerTickInnerRadius = 0
local targetMarkerTickOuterRadius = 0
local screenLineWidthScale = 1.0
local myAllyTeamID = 0
local myTeamID = 0
local isSpectator = false
local updateAccum = 0 -- Accumulator for update rate limiting
local currentGeneration = 0 -- Generation counter for tracking (avoids temp table allocation)

--------------------------------------------------------------------------------
-- Initialization - Build weapon cache
--------------------------------------------------------------------------------
local function BuildWeaponCache()
	for wdid, wd in pairs(WeaponDefs) do
		if wd.type == "StarburstLauncher" and wd.interceptor == 0 and not wd.tracks then
			local aoe = wd.damageAreaOfEffect or 0
			if aoe >= Config.minAoeThreshold then
				local isNuke = wd.customParams.nuclear ~= nil
				local isParalyzer = wd.paralyzer or false
				local isJuno = wd.name:lower():find("juno") ~= nil
				starburstWeapons[wdid] = {
					aoe = aoe,
					isNuke = isNuke,
					isParalyzer = isParalyzer,
					isJuno = isJuno,
					isShownToAllies = isNuke or isParalyzer or isJuno,
					name = wd.name,
					range = wd.range,
					projectileSpeed = wd.projectilespeed or 1,
					uptime = wd.uptime or 0,
					starburst = getStarburstWeapon(wd),
					verticalize = getVerticalizeWeapon(wd),
					waterWeapon = wd.waterWeapon,
					leadLimit = wd.leadLimit or -1,
					leadBonus = wd.leadBonus or 0,
					initialTimeToLive = wd.flightTime or 0,
					tracks = wd.tracks,
				}
				if starburstWeapons[wdid].initialTimeToLive == 0 then
					local uptimeFrames = floor(starburstWeapons[wdid].uptime * gameSpeed)
					starburstWeapons[wdid].initialTimeToLive =
						floor(min(3000, uptimeFrames + wd.range / starburstWeapons[wdid].projectileSpeed + 100))
				end
			end
		end
	end

	for unitDefID, unitDef in pairs(UnitDefs) do
		for _, weapon in ipairs(unitDef.weapons) do
			local weaponInfo = starburstWeapons[weapon.weaponDef]
			if weaponInfo then
				launcherDefs[unitDefID] = weaponInfo.isShownToAllies and "allied" or launcherDefs[unitDefID] or true
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Display Lists
--------------------------------------------------------------------------------
local function CreateDisplayLists()
	-- Circle display list
	circleList = glCreateList(function()
		glBeginEnd(GL_LINE_LOOP, function()
			for i = 0, Config.circleDivs - 1 do
				local theta = tau * i / Config.circleDivs
				glVertex(cos(theta), 0, sin(theta))
			end
		end)
	end)

	-- Target marker inner circle; the four ticks are animated separately.
	targetMarkerList = glCreateList(function()
		local innerRadius = 0.3

		-- Inner circle
		glBeginEnd(GL_LINE_LOOP, function()
			for i = 0, Config.circleDivs - 1 do
				local theta = tau * i / Config.circleDivs
				glVertex(cos(theta) * innerRadius, 0, sin(theta) * innerRadius)
			end
		end)
	end)
end

local function DeleteDisplayLists()
	if circleList then
		glDeleteList(circleList)
	end
	if targetMarkerList then
		glDeleteList(targetMarkerList)
	end
end

--------------------------------------------------------------------------------
-- Trefoil blade geometry, read when the nuke display lists are built
--------------------------------------------------------------------------------
local BLADE_SEGMENTS = 16
local BLADE_SEGMENTS_MINI = 8
---@type table<integer, table<integer, table<integer, number>>>
local bladeGeometry = {} -- [blade][segment] = {cos, sin} for world
---@type table<integer, table<integer, table<integer, number>>>
local bladeGeometryMini = {} -- [blade][segment] = {cos, sin} for minimap

local function PrecomputeBladeGeometry()
	local bladeAngle = rad(60)
	-- World-space (16 segments)
	for blade = 0, 2 do
		bladeGeometry[blade] = {}
		local baseAngle = blade * rad(120) - rad(90)
		local startAngle = baseAngle - bladeAngle / 2
		local step = bladeAngle / BLADE_SEGMENTS
		for i = 0, BLADE_SEGMENTS do
			local angle = startAngle + i * step
			bladeGeometry[blade][i] = { cos(angle), sin(angle) }
		end
	end
	-- Minimap (8 segments)
	for blade = 0, 2 do
		bladeGeometryMini[blade] = {}
		local baseAngle = blade * rad(120) - rad(90)
		local startAngle = baseAngle - bladeAngle / 2
		local step = bladeAngle / BLADE_SEGMENTS_MINI
		for i = 0, BLADE_SEGMENTS_MINI do
			local angle = startAngle + i * step
			bladeGeometryMini[blade][i] = { cos(angle), sin(angle) }
		end
	end
end

--------------------------------------------------------------------------------
-- Screen scaling
--------------------------------------------------------------------------------
local function UpdateScreenScale()
	local _, screenHeight = spGetViewGeometry()
	screenLineWidthScale = 1.0 + (screenHeight - 1080) * (1.5 / 1080)
	if screenLineWidthScale < 0.5 then
		screenLineWidthScale = 0.5
	end
end

--------------------------------------------------------------------------------
-- Helper functions
--------------------------------------------------------------------------------
local function DrawCircle(x, y, z, radius)
	glPushMatrix()
	glTranslate(x, y, z)
	glScale(radius, radius, radius)
	glCallList(circleList)
	glPopMatrix()
end

--------------------------------------------------------------------------------
-- World nukes: static unit-radius trefoil bands, animated through their color
--------------------------------------------------------------------------------
local visibleNukes = {}
local nukeBands = {} -- [layer count] = array of { list, wave phase offset, inner-to-outer brightness }

local function DrawTrefoilBand(rI, rO)
	for blade = 0, 2 do
		local bg = bladeGeometry[blade]
		for i = 0, BLADE_SEGMENTS - 1 do
			local c0, s0 = bg[i][1], bg[i][2]
			local c1, s1 = bg[i + 1][1], bg[i + 1][2]
			glVertex(rI * c0, 0, rI * s0)
			glVertex(rO * c0, 0, rO * s0)
			glVertex(rI * c1, 0, rI * s1)

			glVertex(rI * c1, 0, rI * s1)
			glVertex(rO * c0, 0, rO * s0)
			glVertex(rO * c1, 0, rO * s1)
		end
	end
end

local function GetNukeBands(aoe)
	local numLayers =
		max(Config.nukeSubLayerMin, min(Config.nukeSubLayerMax, floor(aoe / Config.nukeSubLayerAoeDivisor)))
	local bands = nukeBands[numLayers]
	if bands then
		return bands
	end

	bands = {}
	nukeBands[numLayers] = bands
	local innerR, outerR = 0.18, 0.85
	local layerThickness = (outerR - innerR) / numLayers
	local gap = layerThickness * Config.nukeSubLayerGap
	for layer = 1, numLayers do
		local rI = innerR + (layer - 1) * layerThickness + gap * 0.5
		local rO = innerR + layer * layerThickness - gap * 0.5
		local normalizedPos = (layer - 1) / max(1, numLayers - 1)
		bands[layer] = {
			glCreateList(glBeginEnd, GL_TRIANGLES, DrawTrefoilBand, rI, rO),
			normalizedPos * Config.nukeWaveCount,
			1 - Config.nukeGradientStrength * (1 - normalizedPos),
		}
	end
	return bands
end

local function DeleteNukeLists()
	for _, bands in pairs(nukeBands) do
		for layer = 1, #bands do
			glDeleteList(bands[layer][1])
		end
	end
	nukeBands = {}
end

local function DrawNukeTrefoil(data, currentTime)
	local aoe = data.weaponInfo.aoe
	local elapsed = currentTime - data.startTime
	local progress = elapsed / max(data.initialFlightTime, 0.1)
	if progress > 1 then
		progress = 1
	elseif progress < 0 then
		progress = 0
	end

	local blinkPhase = 0
	if Config.blinkSpeed > 0 then
		local blinkFreq = Config.blinkSpeed * (1 + progress * 2)
		blinkPhase = sin(currentTime * blinkFreq * tau)
	end

	local avgSpeed = Config.rotationSpeedMax - (Config.rotationSpeedMax - Config.rotationSpeedMin) * progress * 0.5
	local color = data.isAlly and Config.nukeAllyColor or Config.nukeEnemyColor
	local cr, cg, cb = color[1], color[2], color[3]
	local alpha = color[4] * Config.nukeBaseOpacity * (0.7 + 0.2 * progress + 0.1 * blinkPhase)
	local waveBase = currentTime * Config.nukeWaveSpeed
	local radius = aoe * 0.75 * (0.6 + 0.08 * sin(currentTime * tau * 0.4))
	local bands = GetNukeBands(aoe)

	glPushMatrix()
	glTranslate(data.targetX, data.targetY + 3, data.targetZ)
	glRotate((elapsed * avgSpeed) % 360, 0, 1, 0)
	glScale(radius, 1, radius)
	for layer = 1, #bands do
		local band = bands[layer]
		local waveBrightness = 0.25 + 0.75 * max(0, sin((waveBase + band[2]) * tau))
		local layerAlpha = alpha * waveBrightness * band[3]
		if layerAlpha > 0.005 then -- skip invisible layers
			glColor(cr, cg, cb, layerAlpha)
			glCallList(band[1])
		end
	end
	glPopMatrix()
end

--------------------------------------------------------------------------------
-- Minimap nukes: the trefoil is only 5-40 px there, so it is a few static bands
-- (display lists) animated through their color instead of per-frame vertices
--------------------------------------------------------------------------------
local MINIMAP_NUKE_BANDS = 6
local minimapBandLists = {} -- [band] = display list of a unit-radius trefoil band
local minimapBandWave = {} -- [band] = wave phase offset
local minimapBandGradient = {} -- [band] = inner-to-outer brightness
local minimapBandAlpha = {} -- [band] = wave * gradient, the same for every nuke in a frame
local mmAX, mmBX, mmCX, mmAY, mmBY, mmCY = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 -- world (x, z) -> minimap pixels

local function CreateMinimapNukeLists()
	local innerR, outerR = 0.18, 0.85
	local thickness = (outerR - innerR) / MINIMAP_NUKE_BANDS
	for band = 1, MINIMAP_NUKE_BANDS do
		local rI = innerR + (band - 1) * thickness
		local rO = rI + thickness
		minimapBandLists[band] = glCreateList(function()
			glBeginEnd(GL_TRIANGLES, function()
				for blade = 0, 2 do
					local bg = bladeGeometryMini[blade]
					for i = 0, BLADE_SEGMENTS_MINI - 1 do
						local c0, s0 = bg[i][1], bg[i][2]
						local c1, s1 = bg[i + 1][1], bg[i + 1][2]
						glVertex(rI * c0, rI * s0)
						glVertex(rO * c0, rO * s0)
						glVertex(rI * c1, rI * s1)
						glVertex(rI * c1, rI * s1)
						glVertex(rO * c0, rO * s0)
						glVertex(rO * c1, rO * s1)
					end
				end
			end)
		end)
		local normalizedPos = (band - 1) / (MINIMAP_NUKE_BANDS - 1)
		minimapBandWave[band] = normalizedPos * Config.nukeWaveCount
		minimapBandGradient[band] = 1 - Config.nukeGradientStrength * (1 - normalizedPos)
	end
end

local function DeleteMinimapNukeLists()
	for band = 1, #minimapBandLists do
		glDeleteList(minimapBandLists[band])
		minimapBandLists[band] = nil
	end
end

local function DrawMinimapNukeLines()
	for _, data in pairs(trackedProjectiles) do
		if data.weaponInfo.isNuke then
			local x, z = data.projectileX, data.projectileZ
			glVertex(mmAX * x + mmBX * z + mmCX, mmAY * x + mmBY * z + mmCY)
			x, z = data.targetX, data.targetZ
			glVertex(mmAX * x + mmBX * z + mmCX, mmAY * x + mmBY * z + mmCY)
		end
	end
end

local function DrawTargetMarkerTicks()
	for i = 0, 3 do
		local angle = i * (pi / 2)
		local cosA, sinA = cos(angle), sin(angle)
		glVertex(cosA * targetMarkerTickInnerRadius, 0, sinA * targetMarkerTickInnerRadius)
		glVertex(cosA * targetMarkerTickOuterRadius, 0, sinA * targetMarkerTickOuterRadius)
	end
end

local function DrawTargetMarker(x, y, z, radius, rotation, tickProgress)
	local tickRadius = Config.targetMarkerTickStartRadius
		+ (Config.targetMarkerTickEndRadius - Config.targetMarkerTickStartRadius) * tickProgress
	targetMarkerTickInnerRadius = tickRadius
	targetMarkerTickOuterRadius = tickRadius + Config.targetMarkerTickLength

	glPushMatrix()
	glTranslate(x, y, z)
	glRotate(rotation, 0, 1, 0)
	glScale(radius, radius, radius)
	glCallList(targetMarkerList)
	glBeginEnd(GL_LINES, DrawTargetMarkerTicks)
	glPopMatrix()
end

local function SetColor(color, alpha)
	glColor(color[1], color[2], color[3], color[4] * alpha)
end

local function AddFadingImpact(data, currentTime, impactProgress)
	if Config.impactFadeEndEarly > 0 then
		return
	end

	local clampedProgress = impactProgress
	if clampedProgress > 1 then
		clampedProgress = 1
	elseif clampedProgress < 0 then
		clampedProgress = 0
	end
	local impactRingScale = 1 - clampedProgress * 0.5
	local elapsed = currentTime - data.startTime
	local avgSpeed = Config.rotationSpeedMax
		- (Config.rotationSpeedMax - Config.rotationSpeedMin) * clampedProgress * 0.5
	local rotation = -((elapsed * avgSpeed) % 360) * 0.5

	fadingImpactCount = fadingImpactCount + 1
	fadingImpacts[fadingImpactCount] = {
		weaponInfo = data.weaponInfo,
		targetX = data.targetX,
		targetY = data.targetY,
		targetZ = data.targetZ,
		isAlly = data.isAlly,
		startTime = currentTime,
		initialFlightTime = data.initialFlightTime,
		fadeStartTime = currentTime,
		impactRingScale = impactRingScale,
		rotation = rotation,
	}
end

--------------------------------------------------------------------------------
-- Projectile tracking
--------------------------------------------------------------------------------

local function GetProjectileTargetPos(proID)
	local targetType, targetData = spGetProjectileTarget(proID)

	if not targetType then
		return nil
	end

	-- Ground target
	if targetType == 103 then -- ASCII 'g'
		if type(targetData) == "table" then
			return targetData[1], targetData[2], targetData[3], true
		end
	-- Unit target
	elseif targetType == 117 then -- ASCII 'u'
		local _, _, _, aimX, aimY, aimZ = spGetUnitPosition(targetData, false, true)
		if aimX then
			local velocityX, velocityY, velocityZ = spGetUnitVelocity(targetData)
			return aimX, aimY, aimZ, true, velocityX or 0, velocityY or 0, velocityZ or 0, true
		end
	-- Feature target
	elseif targetType == 102 then -- ASCII 'f'
		-- Could add feature position lookup if needed
		return nil
	-- Projectile target (interceptor)
	elseif targetType == 112 then -- ASCII 'p'
		local px, py, pz = spGetProjectilePosition(targetData)
		if px then
			local velocityX, velocityY, velocityZ = spGetProjectileVelocity(targetData)
			return px, py, pz, false, velocityX or 0, velocityY or 0, velocityZ or 0
		end
	end

	return nil
end

-- Recoil does not expose the firing weapon's random predictSpeedMod, whose mean is 1.
local function GetUntrackedUnitTargetPos(
	proID,
	weaponInfo,
	launchElapsed,
	px,
	py,
	pz,
	tx,
	ty,
	tz,
	velocityX,
	velocityY,
	velocityZ
)
	local ageFrames = launchElapsed * gameSpeed
	tx = tx - velocityX * ageFrames
	ty = ty - velocityY * ageFrames
	tz = tz - velocityZ * ageFrames

	local ownerID = spGetProjectileOwnerID(proID)
	local sourceX, sourceY, sourceZ = px, py, pz
	if ownerID then
		local baseX, baseY, baseZ, aimX, aimY, aimZ = spGetUnitPosition(ownerID, false, true)
		if aimX then
			sourceX, sourceY, sourceZ = aimX, aimY, aimZ
		elseif baseX then
			sourceX, sourceY, sourceZ = baseX, baseY, baseZ
		end
	end

	local dx, dy, dz = tx - sourceX, ty - sourceY, tz - sourceZ
	local leadFrames = sqrt(dx * dx + dy * dy + dz * dz) / weaponInfo.projectileSpeed
	local leadX, leadY, leadZ = velocityX * leadFrames, velocityY * leadFrames, velocityZ * leadFrames
	local leadLength = sqrt(leadX * leadX + leadY * leadY + leadZ * leadZ)
	if weaponInfo.leadLimit >= 0 and leadLength > 0 then
		local ownerExperience = ownerID and spGetUnitExperience(ownerID) or 0
		local maxLead = weaponInfo.leadLimit + weaponInfo.leadBonus * (ownerExperience or 0)
		if leadLength > maxLead then
			local leadScale = maxLead / leadLength
			leadX, leadY, leadZ = leadX * leadScale, leadY * leadScale, leadZ * leadScale
		end
	end

	tx = min(mapSizeX, max(0, tx + leadX))
	ty = ty + leadY
	tz = min(mapSizeZ, max(0, tz + leadZ))
	local groundY = spGetGroundHeight(tx, tz)
	if groundY and ty < groundY + 2 then
		ty = groundY + 2
	end
	return tx, ty, tz
end

-- Mirrors CStarburstProjectile's ascent, turn-to-target, and tracking stages from its live state.
local function GetPredictedImpactPos(
	proID,
	weaponInfo,
	launchElapsed,
	px,
	py,
	pz,
	tx,
	ty,
	tz,
	targetVelocityX,
	targetVelocityY,
	targetVelocityZ
)
	local vx, vy, vz = spGetProjectileVelocity(proID)
	if not vx then
		return tx, ty, tz, false
	end

	local velocityLength = sqrt(vx * vx + vy * vy + vz * vz)
	if velocityLength <= 0 then
		return tx, ty, tz, false
	end

	local simX, simY, simZ = px, py, pz
	local dirX, dirY, dirZ = vx / velocityLength, vy / velocityLength, vz / velocityLength
	targetVelocityX, targetVelocityY, targetVelocityZ = targetVelocityX or 0, targetVelocityY or 0, targetVelocityZ or 0
	local targetMoves = weaponInfo.tracks and (targetVelocityX ~= 0 or targetVelocityY ~= 0 or targetVelocityZ ~= 0)

	local ascentTimeRemaining = weaponInfo.uptime - launchElapsed
	local ascentFrames = max(0, ceil(ascentTimeRemaining * gameSpeed) - 1)
	local turnToTarget = true
	if ascentFrames == 0 then
		local targetDX, targetDY, targetDZ = tx - simX, ty - simY, tz - simZ
		local targetLength = sqrt(targetDX * targetDX + targetDY * targetDY + targetDZ * targetDZ)
		if targetLength > 0 then
			turnToTarget = (dirX * targetDX + dirY * targetDY + dirZ * targetDZ) / targetLength <= 0.99
		end
	end

	local starburstWeapon = weaponInfo.starburst
	local speed = velocityLength
	local _, _, _, groundMax = spGetGroundExtremes()

	local remainingTimeToLive = spGetProjectileTimeToLive(proID)
	local maxFrames = min(remainingTimeToLive or 512, 512)
	if maxFrames < 1 then
		maxFrames = 1
	end

	for frame = 1, maxFrames do
		if targetMoves then
			tx = min(mapSizeX, max(0, tx + targetVelocityX))
			ty = ty + targetVelocityY
			tz = min(mapSizeZ, max(0, tz + targetVelocityZ))
		end

		local targetDX, targetDY, targetDZ = tx - simX, ty - simY, tz - simZ
		local targetLength = sqrt(targetDX * targetDX + targetDY * targetDY + targetDZ * targetDZ)
		if targetLength <= 8 then
			return tx, ty, tz, false
		end

		dirX, dirY, dirZ, speed, ascentFrames, turnToTarget = stepStarburst(
			starburstWeapon,
			dirX,
			dirY,
			dirZ,
			speed,
			ascentFrames,
			turnToTarget,
			targetDX / targetLength,
			targetDY / targetLength,
			targetDZ / targetLength
		)

		if not turnToTarget and not targetMoves then
			local hitDistance, hitX, hitY, hitZ = spTraceRayGroundBetweenPositions(simX, simY, simZ, tx, ty, tz, false)
			if hitDistance and hitDistance + 8 < targetLength then
				return hitX, hitY, hitZ, true
			end
			return tx, ty, tz, false
		end

		local nextX, nextY, nextZ = simX + dirX * speed, simY + dirY * speed, simZ + dirZ * speed
		local groundY = nextY < groundMax and spGetGroundHeight(nextX, nextZ)
		if groundY and nextY < groundY then
			local hitDistance, hitX, hitY, hitZ =
				spTraceRayGroundBetweenPositions(simX, simY, simZ, nextX, nextY, nextZ, false)
			if not hitX then
				hitDistance = speed
				hitX, hitY, hitZ = nextX, groundY, nextZ
			end
			if hitDistance + 8 < targetLength then
				return hitX, hitY, hitZ, true
			end
		end
		if not turnToTarget and targetLength <= speed + 8 then
			return tx, ty, tz, false
		end
		simX, simY, simZ = nextX, nextY, nextZ
	end

	return tx, ty, tz, false
end

local function GetVerticalizeImpactPos(proID, weaponInfo, px, py, pz)
	local targetType, targetData = spGetProjectileTarget(proID)
	local aimX, aimY, aimZ
	if targetType == 103 and type(targetData) == "table" then -- ASCII 'g'
		aimX, aimY, aimZ = targetData[1], targetData[2], targetData[3]
	elseif targetType == 117 then -- ASCII 'u'
		local _
		_, _, _, aimX, aimY, aimZ = spGetUnitPosition(targetData, false, true)
	end
	local vx, vy, vz, speed = spGetProjectileVelocity(proID)
	if not aimX or not vx or speed <= 0 then
		return nil
	end

	local remainingTimeToLive = spGetProjectileTimeToLive(proID)
	local elapsedFrames = remainingTimeToLive and floor(max(0, weaponInfo.initialTimeToLive - remainingTimeToLive)) or 0

	return getInFlightImpact(
		weaponInfo.verticalize,
		weaponInfo.starburst,
		{ px, py, pz },
		{ vx, vy, vz, speed },
		elapsedFrames,
		{ aimX, aimY, aimZ },
		{ aimX, max(spGetGroundHeight(aimX, aimZ), 0), aimZ }
	)
end

local function ProjectImpactToSurface(x, y, z, projectToGround, waterWeapon)
	if projectToGround then
		local groundY = spGetGroundHeight(x, z)
		if groundY then
			y = waterWeapon and groundY or max(groundY, 0)
		end
	end
	return x, y, z
end

local function GetProjectileLaunchElapsed(proID, weaponInfo, fallbackElapsed)
	local remainingTimeToLive = spGetProjectileTimeToLive(proID)
	if remainingTimeToLive then
		return max(0, weaponInfo.initialTimeToLive - remainingTimeToLive) / gameSpeed
	end
	return fallbackElapsed
end

local function UpdateTrackedProjectiles()
	currentGeneration = currentGeneration + 1
	local gen = currentGeneration
	local currentTime = osClock()
	local allProjectiles = spGetAllProjectiles(false, true)
	local newCount = 0
	local newNukeCount = 0

	if not allProjectiles then
		if trackedCount > 0 then
			trackedProjectiles = {}
			trackedCount = 0
			trackedNukeCount = 0
		end
		return
	end

	for i = 1, #allProjectiles do
		local proID = allProjectiles[i]
		local defID = spGetProjectileDefID(proID)
		local weaponInfo = starburstWeapons[defID]

		if weaponInfo then
			local existingData = trackedProjectiles[proID]

			if existingData then
				if
					isSpectator
					or existingData.isOwnTeam
					or (existingData.isAlly and existingData.weaponInfo.isShownToAllies)
				then
					existingData.generation = gen
					newCount = newCount + 1
					if existingData.weaponInfo.isNuke then
						newNukeCount = newNukeCount + 1
					end
					local px, py, pz = spGetProjectilePosition(proID)
					if px then
						existingData.projectileX = px
						existingData.projectileY = py
						existingData.projectileZ = pz
					end

					if existingData.weaponInfo.tracks then
						local tx, ty, tz, projectToGround, targetVelocityX, targetVelocityY, targetVelocityZ =
							GetProjectileTargetPos(proID)
						if tx then
							existingData.impactX = tx
							existingData.impactY = ty
							existingData.impactZ = tz
							existingData.projectToGround = projectToGround
							existingData.targetVelocityX = targetVelocityX or 0
							existingData.targetVelocityY = targetVelocityY or 0
							existingData.targetVelocityZ = targetVelocityZ or 0
						else
							existingData.targetVelocityX = 0
							existingData.targetVelocityY = 0
							existingData.targetVelocityZ = 0
						end
					end

					local launchElapsed =
						GetProjectileLaunchElapsed(proID, existingData.weaponInfo, currentTime - existingData.startTime)
					local tx, ty, tz = existingData.impactX, existingData.impactY, existingData.impactZ
					if existingData.weaponInfo.verticalize then
						if px and not existingData.isImpactFromLaunch then
							local isFromLaunch
							tx, ty, tz, isFromLaunch =
								GetVerticalizeImpactPos(proID, existingData.weaponInfo, px, py, pz)
							if tx then
								tx, ty, tz = ProjectImpactToSurface(
									tx,
									ty,
									tz,
									existingData.projectToGround,
									existingData.weaponInfo.waterWeapon
								)
								existingData.targetX = tx
								existingData.targetY = ty
								existingData.targetZ = tz
								existingData.isImpactFromLaunch = isFromLaunch
							end
						end
					elseif px and tx then
						tx, ty, tz = GetPredictedImpactPos(
							proID,
							existingData.weaponInfo,
							launchElapsed,
							px,
							py,
							pz,
							tx,
							ty,
							tz,
							existingData.targetVelocityX,
							existingData.targetVelocityY,
							existingData.targetVelocityZ
						)
						tx, ty, tz = ProjectImpactToSurface(
							tx,
							ty,
							tz,
							existingData.projectToGround,
							existingData.weaponInfo.waterWeapon
						)
						existingData.targetX = tx
						existingData.targetY = ty
						existingData.targetZ = tz
					end
				end
			else
				local teamID = spGetProjectileTeamID(proID)
				local isOwnTeam = (teamID == myTeamID)
				local _, _, _, _, _, allyTeamID = spGetTeamInfo(teamID)
				local isAlly = (allyTeamID == myAllyTeamID)

				if isSpectator or isOwnTeam or (isAlly and weaponInfo.isShownToAllies) then
					local tx, ty, tz, projectToGround, targetVelocityX, targetVelocityY, targetVelocityZ, isUnitTarget =
						GetProjectileTargetPos(proID)
					local px, py, pz = spGetProjectilePosition(proID)

					if tx and px then
						local launchElapsed = GetProjectileLaunchElapsed(proID, weaponInfo, 0)
						if isUnitTarget and not weaponInfo.tracks then
							tx, ty, tz = GetUntrackedUnitTargetPos(
								proID,
								weaponInfo,
								launchElapsed,
								px,
								py,
								pz,
								tx,
								ty,
								tz,
								targetVelocityX,
								targetVelocityY,
								targetVelocityZ
							)
						end
						local impactX, impactY, impactZ = tx, ty, tz
						if not weaponInfo.tracks then
							targetVelocityX, targetVelocityY, targetVelocityZ = 0, 0, 0
						end
						local isImpactFromLaunch
						if weaponInfo.verticalize then
							local verticalizeX, verticalizeY, verticalizeZ
							verticalizeX, verticalizeY, verticalizeZ, isImpactFromLaunch =
								GetVerticalizeImpactPos(proID, weaponInfo, px, py, pz)
							if verticalizeX then
								tx, ty, tz = verticalizeX, verticalizeY, verticalizeZ
							end
						else
							tx, ty, tz = GetPredictedImpactPos(
								proID,
								weaponInfo,
								launchElapsed,
								px,
								py,
								pz,
								tx,
								ty,
								tz,
								targetVelocityX,
								targetVelocityY,
								targetVelocityZ
							)
						end
						tx, ty, tz = ProjectImpactToSurface(tx, ty, tz, projectToGround, weaponInfo.waterWeapon)

						local dx, dy, dz = tx - px, ty - py, tz - pz
						local distance = sqrt(dx * dx + dy * dy + dz * dz)
						local speed = max(weaponInfo.projectileSpeed * 30, 1)
						local estimatedFlightTime = distance / speed

						newCount = newCount + 1
						if weaponInfo.isNuke then
							newNukeCount = newNukeCount + 1
						end

						trackedProjectiles[proID] = {
							generation = gen,
							projectileID = proID,
							weaponInfo = weaponInfo,
							impactX = impactX,
							impactY = impactY,
							impactZ = impactZ,
							projectToGround = projectToGround,
							targetVelocityX = targetVelocityX or 0,
							targetVelocityY = targetVelocityY or 0,
							targetVelocityZ = targetVelocityZ or 0,
							targetX = tx,
							targetY = ty,
							targetZ = tz,
							projectileX = px,
							projectileY = py,
							projectileZ = pz,
							startTime = currentTime,
							initialDistance = distance,
							initialFlightTime = estimatedFlightTime,
							teamID = teamID,
							allyTeamID = allyTeamID,
							isOwnTeam = isOwnTeam,
							isAlly = isAlly,
							speed = speed,
							isImpactFromLaunch = isImpactFromLaunch,
						}
					end
				end
			end
		end
	end

	-- Remove stale projectiles (generation-based, no temp table needed)
	if trackedCount > 0 then
		for proID, data in pairs(trackedProjectiles) do
			if data.generation ~= gen then
				local elapsed = currentTime - data.startTime
				local progress = elapsed / max(data.initialFlightTime, 0.1)
				if progress >= 0.95 then
					AddFadingImpact(data, currentTime, progress)
				end
				trackedProjectiles[proID] = nil
			end
		end
	end

	trackedCount = newCount
	trackedNukeCount = newNukeCount
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------
-- Draws non-nuke starburst indicators (nukes are drawn by DrawNukeTrefoil)
local function DrawImpactIndicator(data, currentTime, camX, camY, camZ)
	local tx, ty, tz = data.targetX, data.targetY, data.targetZ -- targetY already ground-adjusted
	local weaponInfo = data.weaponInfo
	local aoe = weaponInfo.aoe

	-- Camera distance fade
	local dx, dy, dz = tx - camX, ty - camY, tz - camZ
	local camDist = sqrt(dx * dx + dy * dy + dz * dz)
	local camFade = 1.0
	if camDist >= Config.smallAoeFadeEndDist then
		return
	elseif camDist > Config.smallAoeFadeStartDist then
		camFade = 1.0
			- (camDist - Config.smallAoeFadeStartDist) / (Config.smallAoeFadeEndDist - Config.smallAoeFadeStartDist)
	end

	local elapsed = currentTime - data.startTime
	local progress = elapsed / max(data.initialFlightTime, 0.1)
	if progress > 1 then
		progress = 1
	elseif progress < 0 then
		progress = 0
	end

	local color
	if weaponInfo.isParalyzer then
		color = Config.paralyzerColor
	elseif weaponInfo.isJuno then
		color = data.isAlly and Config.junoAllyColor or Config.junoEnemyColor
	else
		color = data.isAlly and Config.allyColor or Config.enemyColor
	end

	local blinkPhase = 0
	if Config.blinkSpeed > 0 then
		local blinkFreq = Config.blinkSpeed * (1 + progress * 2)
		blinkPhase = sin(currentTime * blinkFreq * tau)
	end

	local baseOpacity = Config.pulseMinOpacity + (Config.pulseMaxOpacity - Config.pulseMinOpacity) * 0.5
	local minOpacity = Config.pulseMinOpacity + progress * 0.3
	local opacity = minOpacity > baseOpacity and minOpacity or baseOpacity

	if progress < 0.5 then
		opacity = opacity * (progress * 2)
	end
	opacity = opacity * camFade

	local projectileX, projectileY, projectileZ = spGetProjectilePosition(data.projectileID)
	if not projectileX then
		if Config.impactFadeEndEarly > 0 then
			return
		end
		projectileX, projectileY, projectileZ = data.projectileX, data.projectileY, data.projectileZ
	end
	local remainingDX = tx - projectileX
	local remainingDY = ty - projectileY
	local remainingDZ = tz - projectileZ
	local remainingDistance = sqrt(remainingDX * remainingDX + remainingDY * remainingDY + remainingDZ * remainingDZ)
	if Config.impactFadeEndEarly > 0 and remainingDistance <= 8 then
		return
	end

	local flightFade = 1
	if Config.impactFadeEndEarly > 0 and remainingDistance > 0 then
		local closingSpeed = data.speed
		local velocityX, velocityY, velocityZ = spGetProjectileVelocity(data.projectileID)
		if velocityX then
			local liveClosingSpeed = (remainingDX * velocityX + remainingDY * velocityY + remainingDZ * velocityZ)
				* gameSpeed
				/ remainingDistance
			if liveClosingSpeed > 0 then
				closingSpeed = liveClosingSpeed
			end
		end
		if closingSpeed > 0 then
			flightFade = min(1, remainingDistance / (closingSpeed * Config.impactFadeEndEarly))
		end
	end
	opacity = opacity * flightFade

	local avgSpeed = Config.rotationSpeedMax - (Config.rotationSpeedMax - Config.rotationSpeedMin) * progress * 0.5
	local rotation = (elapsed * avgSpeed) % 360

	-- Inner progress rings (shrinking as impact approaches)
	local ringCount = Config.ringCount
	for i = 1, ringCount do
		local ringProgress = i / ringCount
		local ringRadius = aoe * (1 - progress * 0.5) * ringProgress
		local ringOpacity = opacity * (0.2 + 0.3 * ringProgress)
		local ringPhase = sin(currentTime * tau * 1.5 + i * pi / 3)
		ringOpacity = ringOpacity * (0.6 + 0.4 * ringPhase)

		SetColor(color, ringOpacity)
		DrawCircle(tx, ty + 2, tz, ringRadius)
	end

	-- Center target marker (rotating)
	local markerSize = aoe * 0.4
	local markerOpacity = (0.6 + 0.3 * blinkPhase) * camFade * flightFade
	local distanceProgress = 1 - remainingDistance / max(data.initialDistance, 1)
	if distanceProgress > 1 then
		distanceProgress = 1
	elseif distanceProgress < 0 then
		distanceProgress = 0
	end
	distanceProgress = distanceProgress ^ Config.targetMarkerTickCloseExponent
	local earlyProgress = min(1, progress / Config.targetMarkerTickEarlyDuration)
	local tickProgress = sqrt(earlyProgress) * Config.targetMarkerTickEarlyProgress
	if distanceProgress > tickProgress then
		tickProgress = distanceProgress
	end
	SetColor(color, markerOpacity)
	DrawTargetMarker(tx, ty + 3, tz, markerSize, -rotation * 0.5, tickProgress)
end

local function DrawFadingImpactIndicator(data, currentTime, camX, camY, camZ)
	local tx, ty, tz = data.targetX, data.targetY, data.targetZ
	local aoe = data.weaponInfo.aoe

	local fadeProgress = (currentTime - data.fadeStartTime) / Config.impactFadeDuration
	if fadeProgress >= 1 then
		return false
	end

	local dx, dy, dz = tx - camX, ty - camY, tz - camZ
	local camDist = sqrt(dx * dx + dy * dy + dz * dz)
	local camFade = 1.0
	if camDist >= Config.smallAoeFadeEndDist then
		return true
	elseif camDist > Config.smallAoeFadeStartDist then
		camFade = 1.0
			- (camDist - Config.smallAoeFadeStartDist) / (Config.smallAoeFadeEndDist - Config.smallAoeFadeStartDist)
	end

	local color
	if data.weaponInfo.isParalyzer then
		color = Config.paralyzerColor
	elseif data.weaponInfo.isJuno then
		color = data.isAlly and Config.junoAllyColor or Config.junoEnemyColor
	else
		color = data.isAlly and Config.allyColor or Config.enemyColor
	end

	local fadeMul = (1 - fadeProgress) * camFade
	if fadeMul <= 0 then
		return true
	end

	local ringCount = Config.ringCount
	local impactRingScale = data.impactRingScale or 0.5
	for i = 1, ringCount do
		local ringProgress = i / ringCount
		local ringRadius = aoe * impactRingScale * ringProgress
		local ringOpacity = fadeMul * (0.15 + 0.2 * ringProgress)
		SetColor(color, ringOpacity)
		DrawCircle(tx, ty + 2, tz, ringRadius)
	end

	local markerSize = aoe * 0.4
	SetColor(color, fadeMul * 0.5)
	local rotation = data.rotation - (currentTime - data.fadeStartTime) * Config.rotationSpeedMin * 0.5
	DrawTargetMarker(tx, ty + 3, tz, markerSize, rotation, 1)

	return true
end

--------------------------------------------------------------------------------
-- Widget callins
--------------------------------------------------------------------------------
local function AddLauncher(unitID, unitDefID, teamID)
	local launcherType = launcherDefs[unitDefID]
	if not launcherType or launchers[unitID] then
		return
	end
	if teamID == myTeamID or (launcherType == "allied" and spGetUnitAllyTeam(unitID) == myAllyTeamID) then
		launchers[unitID] = true
		launcherCount = launcherCount + 1
	end
end

local function RemoveLauncher(unitID)
	if launchers[unitID] then
		launchers[unitID] = nil
		launcherCount = launcherCount - 1
		isScanPending = true
	end
end

local function FindLaunchers()
	launchers = {}
	launcherCount = 0
	isScanPending = true
	local units = Spring.GetAllUnits()
	for i = 1, #units do
		local unitID = units[i]
		AddLauncher(unitID, Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	AddLauncher(unitID, unitDefID, unitTeam)
end

function widget:UnitGiven(unitID, unitDefID, newTeam)
	AddLauncher(unitID, unitDefID, newTeam)
end

function widget:UnitTaken(unitID)
	RemoveLauncher(unitID)
end

function widget:UnitDestroyed(unitID)
	RemoveLauncher(unitID)
end

function widget:Initialize()
	myAllyTeamID = spGetMyAllyTeamID()
	myTeamID = spGetMyTeamID()
	isSpectator = spGetSpectatingState()
	BuildWeaponCache()
	FindLaunchers()
	CreateDisplayLists()
	PrecomputeBladeGeometry()
	CreateMinimapNukeLists()
	UpdateScreenScale()
end

function widget:Shutdown()
	DeleteDisplayLists()
	DeleteNukeLists()
	DeleteMinimapNukeLists()
end

function widget:ViewResize()
	UpdateScreenScale()
end

function widget:PlayerChanged(playerID)
	local allyTeamID, teamID, isSpec = spGetMyAllyTeamID(), spGetMyTeamID(), spGetSpectatingState()
	if allyTeamID == myAllyTeamID and teamID == myTeamID and isSpec == isSpectator then
		return
	end
	local wasSpectator = isSpectator
	myAllyTeamID, myTeamID, isSpectator = allyTeamID, teamID, isSpec

	-- A spectator tracks every team's missiles, so switching the viewed team keeps them
	if isSpectator and wasSpectator then
		for _, data in pairs(trackedProjectiles) do
			data.isOwnTeam = data.teamID == myTeamID
			data.isAlly = data.allyTeamID == myAllyTeamID
		end
		return
	end

	FindLaunchers()
	trackedProjectiles = {}
	trackedCount = 0
	trackedNukeCount = 0
	fadingImpacts = {}
	fadingImpactCount = 0
end

function widget:Update(dt)
	-- Rate limit updates for performance
	updateAccum = updateAccum + dt
	if updateAccum >= Config.updateInterval then
		updateAccum = 0
		-- Missiles outlive their launcher, so keep scanning while any are tracked
		if isSpectator or launcherCount > 0 or trackedCount > 0 or isScanPending then
			isScanPending = false
			UpdateTrackedProjectiles()
		end
	end
end

function widget:DrawWorld()
	if spIsGUIHidden() or (trackedCount == 0 and fadingImpactCount == 0) then
		return
	end

	glDepthTest(false)
	glLineWidth(Config.baseLineWidth * screenLineWidthScale)

	local currentTime = osClock()
	local camX, camY, camZ = spGetCameraPosition()
	local visibleNukeCount = 0

	for _, data in pairs(trackedProjectiles) do
		local aoe = data.weaponInfo.aoe
		if spIsSphereInView(data.targetX, data.targetY, data.targetZ, aoe) then
			if data.weaponInfo.isNuke then
				-- Drawn after the other indicators, so on top of them
				visibleNukeCount = visibleNukeCount + 1
				visibleNukes[visibleNukeCount] = data
			else
				DrawImpactIndicator(data, currentTime, camX, camY, camZ)
			end
		end
	end

	if fadingImpactCount > 0 then
		local writeIndex = 1
		for i = 1, fadingImpactCount do
			local data = fadingImpacts[i]
			if data and spIsSphereInView(data.targetX, data.targetY, data.targetZ, data.weaponInfo.aoe) then
				if DrawFadingImpactIndicator(data, currentTime, camX, camY, camZ) then
					if writeIndex ~= i then
						fadingImpacts[writeIndex] = data
					end
					writeIndex = writeIndex + 1
				end
			elseif data and (currentTime - data.fadeStartTime) < Config.impactFadeDuration then
				if writeIndex ~= i then
					fadingImpacts[writeIndex] = data
				end
				writeIndex = writeIndex + 1
			end
		end

		for i = writeIndex, fadingImpactCount do
			fadingImpacts[i] = nil
		end
		fadingImpactCount = writeIndex - 1
	end

	for i = 1, visibleNukeCount do
		DrawNukeTrefoil(visibleNukes[i], currentTime)
		visibleNukes[i] = nil
	end

	glDepthTest(true)
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

function widget:DrawInMiniMap(sx, sy)
	if trackedNukeCount == 0 then
		return
	end

	-- Lua minimap draws get no rotation transform: map world (x, z) to pixels per minimap rotation
	local rotation = getCurrentMiniMapRotationOption()
	local pixelScale
	if rotation == ROTATION.DEG_90 then
		mmAX, mmBX, mmCX, mmAY, mmBY, mmCY = 0, sx / mapSizeZ, 0, sy / mapSizeX, 0, 0
		pixelScale = sx / mapSizeZ
	elseif rotation == ROTATION.DEG_180 then
		mmAX, mmBX, mmCX, mmAY, mmBY, mmCY = -sx / mapSizeX, 0, sx, 0, sy / mapSizeZ, 0
		pixelScale = sx / mapSizeX
	elseif rotation == ROTATION.DEG_270 then
		mmAX, mmBX, mmCX, mmAY, mmBY, mmCY = 0, -sx / mapSizeZ, sx, -sy / mapSizeX, 0, sy
		pixelScale = sx / mapSizeZ
	else
		mmAX, mmBX, mmCX, mmAY, mmBY, mmCY = sx / mapSizeX, 0, 0, 0, -sy / mapSizeZ, sy
		pixelScale = sx / mapSizeX
	end

	local currentTime = osClock()
	local waveBase = currentTime * Config.nukeWaveSpeed
	for band = 1, MINIMAP_NUKE_BANDS do
		local waveBrightness = 0.25 + 0.75 * max(0, sin((waveBase + minimapBandWave[band]) * tau))
		minimapBandAlpha[band] = waveBrightness * minimapBandGradient[band]
	end
	local sizePulse = 0.75 * (0.6 + 0.08 * sin(currentTime * tau * 0.4))

	glLineWidth(1.5)
	glColor(1, 0.2, 0.2, 0.22)
	glBeginEnd(GL_LINES, DrawMinimapNukeLines)

	for _, data in pairs(trackedProjectiles) do
		local weaponInfo = data.weaponInfo
		if weaponInfo.isNuke then
			local elapsed = currentTime - data.startTime
			local progress = elapsed / max(data.initialFlightTime, 0.1)
			if progress > 1 then
				progress = 1
			elseif progress < 0 then
				progress = 0
			end

			local blinkPhase = 0
			if Config.blinkSpeed > 0 then
				blinkPhase = sin(currentTime * Config.blinkSpeed * (1 + progress * 2) * tau)
			end

			local avgSpeed = Config.rotationSpeedMax
				- (Config.rotationSpeedMax - Config.rotationSpeedMin) * progress * 0.5
			local size = min(40, max(5, weaponInfo.aoe * sizePulse * pixelScale))
			local color = data.isAlly and Config.nukeAllyColor or Config.nukeEnemyColor
			local cr, cg, cb = color[1], color[2], color[3]
			local alpha = color[4] * Config.nukeBaseOpacity * (0.8 + 0.15 * progress + 0.1 * blinkPhase)
			local x, z = data.targetX, data.targetZ

			glPushMatrix()
			glTranslate(mmAX * x + mmBX * z + mmCX, mmAY * x + mmBY * z + mmCY, 0)
			glRotate((elapsed * avgSpeed) % 360, 0, 0, 1)
			glScale(size, size, 1)
			for band = 1, MINIMAP_NUKE_BANDS do
				local bandAlpha = alpha * minimapBandAlpha[band]
				if bandAlpha > 0.005 then
					glColor(cr, cg, cb, bandAlpha)
					glCallList(minimapBandLists[band])
				end
			end
			glPopMatrix()
		end
	end

	glLineWidth(1)
	glColor(1, 1, 1, 1)
end

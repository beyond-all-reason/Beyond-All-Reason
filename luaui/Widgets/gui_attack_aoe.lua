local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Attack AoE",
		desc = "Cursor indicator for area of effect and scatter when giving attack command.",
		author = "Evil4Zerggin",
		date = "26 September 2008",
		license = "GNU LGPL, v2.1 or later",
		layer = -1,
		enabled = true,
	}
end

-- Localized functions for performance
local max = math.max
local min = math.min
local sqrt = math.sqrt
local sin = math.sin
local cos = math.cos
local atan2 = math.atan2
local pi = math.pi
local tau = math.tau
local floor = math.floor
local tan = math.tan
local abs = math.abs
local pow = math.pow
local lerp = math.mix
local distance2d = math.distance2d
local distance2dSquared = math.distance2dSquared
local distance3d = math.distance3d
local normalize = math.normalize
local ceil = math.ceil
local diag = math.diag
local rad = math.rad

local osClock = os.clock

local spGetMyTeamID = Spring.GetLocalTeamID
local spGetGroundHeight = Spring.GetGroundHeight
local spGetGroundExtremes = Spring.GetGroundExtremes
local spGetActiveCommand = Spring.GetActiveCommand
local spGetCameraPosition = Spring.GetCameraPosition
local spGetCameraFOV = Spring.GetCameraFOV
local spGetMouseState = Spring.GetMouseState
local spGetSelectedUnitsSorted = Spring.GetSelectedUnitsSorted
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetUnitExperience = Spring.GetUnitExperience
local spGetUnitWeaponVectors = Spring.GetUnitWeaponVectors
local spGetUnitRadius = Spring.GetUnitRadius
local spGetUnitStates = Spring.GetUnitStates
local spTraceScreenRay = Spring.TraceScreenRay
local spIsUnitAllied = Spring.IsUnitAllied
local spGetUnitDefID = Spring.GetUnitDefID
local spGetTeamResources = Spring.GetTeamResources
local spGetUnitWeaponTestRange = Spring.GetUnitWeaponTestRange
local spGetUnitStockpile = Spring.GetUnitStockpile
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spIsGUIHidden = Spring.IsGUIHidden
local spGetViewGeometry = Spring.GetViewGeometry
local spTraceRayGroundBetweenPositions = Spring.TraceRayGroundBetweenPositions

local Starburst = require("modules/starburst")
local getStarburstWeapon = Starburst.getStarburstWeapon
local stepStarburst = Starburst.stepStarburst

local Verticalize = require("modules/verticalize")
local getVerticalizeWeapon = Verticalize.getVerticalizeWeapon
local getLaunchTrajectory = Verticalize.getLaunchTrajectory

local pipCursor = VFS.Include("luaui/Include/pip_cursor.lua")
local MinimapUtils = VFS.Include("luaui/Include/minimap_utils.lua")
local getCurrentMiniMapRotationOption = MinimapUtils.getCurrentMiniMapRotationOption
local ROTATION = MinimapUtils.ROTATION

local CMD_ATTACK = CMD.ATTACK
local CMD_UNIT_SET_TARGET = GameCMD.UNIT_SET_TARGET
local CMD_UNIT_SET_TARGET_NO_GROUND = GameCMD.UNIT_SET_TARGET_NO_GROUND
local CMD_MANUALFIRE = CMD.MANUALFIRE
local CMD_MANUAL_LAUNCH = GameCMD.MANUAL_LAUNCH

local glBeginEnd = gl.BeginEnd
local glBillboard = gl.Billboard
local glCallList = gl.CallList
local glCreateList = gl.CreateList
local glColor = gl.Color
local glDeleteList = gl.DeleteList
local glDepthTest = gl.DepthTest
local glDrawGroundCircle = gl.DrawGroundCircle
local glLineWidth = gl.LineWidth
local glPopMatrix = gl.PopMatrix
local glPushMatrix = gl.PushMatrix
local glRotate = gl.Rotate
local glScale = gl.Scale
local glTranslate = gl.Translate
local glVertex = gl.Vertex
local LuaShader = gl.LuaShader

local GL_LINES = GL.LINES
local GL_LINE_LOOP = GL.LINE_LOOP
local GL_LINE_STRIP = GL.LINE_STRIP
local GL_TRIANGLE_STRIP = GL.TRIANGLE_STRIP
local GL_TRIANGLE_FAN = GL.TRIANGLE_FAN

--------------------------------------------------------------------------------
-- CONFIGURATION
--------------------------------------------------------------------------------
local Config = {
	General = {
		gameSpeed = Game.gameSpeed,
		minSpread = 8,
		drawAoeForAllSelectedUnits = true,
	},
	Colors = {
		aoe = { 1, 0, 0, 1 },
		none = { 0, 0, 0, 0 },
		noEnergy = { 1, 1, 0, 1 },
		juno = { 0.87, 0.94, 0.40, 1 },
		napalm = { 0.92, 0.62, 0.31, 1 },
		emp = { 0.5, 0.5, 1, 1 },
		scatter = { 1, 1, 0, 1 },
		noStockpile = { 0.88, 0.88, 0.88, 1 },
	},
	-- Flight path of starburst missiles, colored like the artillery arc preview. Sizes are pixels at 1440p
	Trajectory = {
		colors = {
			damage = { 1, 0.33, 0.25, 0.95 },
			emp = { 0.72, 0.84, 1, 0.95 },
			juno = { 0.55, 1, 0.4, 0.95 },
			blocked = { 1, 0.72, 0.1, 0.95 }, -- hits the terrain before the target
			outOfRange = { 0.72, 0.72, 0.72, 0.8 },
			edge = { 0, 0, 0, 0.55 },
		},
		lineWidth = 1.5,
		edgeWidth = 0.5,
		ringRadius = 4.5,
		ringWidth = 1.2,
		dotRadius = 1.35,
		minBlockedDistance = 32,
	},
	Render = {
		scatterLineWidthMult = 1024,
		-- Sideways distance from the body centre to the D-gun barrel, by model: the evolved, decoy and scavenger
		-- commanders share these
		dgunSideOffsets = {
			armcom = -10,
			armcomhilvl = -11,
			corcom = 14,
			corcomhilvl = 14,
			legcom = 14,
			legevocom1 = 15,
			legevocom2 = 15,
			legevocom3 = 16,
		},
		circleDivs = 96,
		minAoeAlphaInScatter = 0.6,
		baseLineWidth = 1, -- Base line width (scaled by screen resolution)
	},
	-- In pixels, the line width at 1440p
	MinimapRing = {
		lineWidth = 1.5,
		minRadius = 3.5, -- still shows where a small blast is aimed
		alpha = 0.9,
	},
	Animation = {
		salvoSpeed = 0.1,
	},
	-- Persistent rings at the ground positions of queued attack orders and
	-- user-set ground targets of selected units.
	Order = {
		enabled = true,
		refreshInterval = 0.15, -- seconds between command queue scans
		readsPerRefresh = 256, -- queue entries read per scan; larger selections take several scans
		queueDepth = 12, -- commands inspected per unit
		maxIndicators = 64, -- unique target positions drawn at once
		maxDetailedIndicators = 6, -- above this count, show the outer footprint of each order
		minAoe = 8, -- weapons with a smaller AoE get the marker instead of rings
		markerRadius = 20,
		markerQueuedAlpha = 0.5,
	},
}

-- Derived Constants
local g = Game.gravity
local gravityPerFrame = g / pow(Config.General.gameSpeed, 2)
local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ

-- Screen-based line width scale (1.0 at 1080p, ~2.3 at 2160p)
-- Uses linear interpolation: scale = 1 + (screenHeight - 1080) * (2.3 - 1) / (2160 - 1080)
local screenLineWidthScale = 1.0
local function UpdateScreenScale()
	local _, screenHeight = spGetViewGeometry()
	-- Linear scale: 1.0 at 1080p, 2.3 at 2160p
	screenLineWidthScale = 1.0 + (screenHeight - 1080) * (2 / 1080)
	if screenLineWidthScale < 0.5 then
		screenLineWidthScale = 0.5
	end -- Minimum for low res
end

--------------------------------------------------------------------------------
-- SHADER
--------------------------------------------------------------------------------
local napalmShader
local shaderSourceCache = {
	shaderName = "AoE Napalm Shader",
	vssrcpath = "LuaUI/Shaders/gui_attack_aoe_napalm.vert.glsl",
	fssrcpath = "LuaUI/Shaders/gui_attack_aoe_napalm.frag.glsl",
	uniformInt = {},
	uniformFloat = {
		time = 0.0,
		center = { 0, 0 },
		u_color = { 1, 0, 0, 0.5 },
	},
	shaderConfig = {},
}

--------------------------------------------------------------------------------
-- STATE & CACHE
--------------------------------------------------------------------------------
local Cache = {
	weaponInfos = {}, ---@type table<number, WeaponInfos>
	manualWeaponInfos = {}, ---@type table<number, WeaponInfos>
	-- Units that can attack the ground with weapons too precise for a cursor preview
	markerUnitDefs = {}, ---@type table<number, boolean>
	markerWeaponInfos = { primary = { type = "marker", aoe = 0 } },

	UnitProperties = {
		cost = {},
		isHover = {},
		alwaysTargetUnit = {},
	},

	Calculated = {
		unitCircles = {}, -- Unit circle vertices
	},
}

---@class IndicatorDrawData
---@field weaponInfo WeaponInfo
local defaultAimData = {
	weaponInfo = nil,
	unitID = nil,
	distanceFromCamera = nil,
	source = { x = 0, y = 0, z = 0 },
	target = { x = 0, y = 0, z = 0 },
	colors = {
		base = { 0, 0, 0, 0 },
		fill = { 0, 0, 0, 0 },
		scatter = { 0, 0, 0, 0 },
	},
}

local State = {
	hasSelection = false,
	selectionChanged = nil,
	selChangedSec = 0,

	isMonitoringStockpile = false,
	isStockpileForManualFire = false,
	unitsToMonitorStockpile = {},
	attackUnitDefID = nil,
	manualFireUnitDefID = nil,
	attackUnitID = nil,
	manualFireUnitID = nil,
	attackAimUnits = {},
	manualAimUnits = {},

	orderTargets = {}, ---@type OrderTarget[]
	orderClasses = {}, ---@type table<string, table<number, table<number, OrderTarget>>>
	orderUnits = {}, ---@type OrderUnit[]
	orderScanIndex = 1,
	orderScanCycle = 0,
	orderCatchUp = false,
	orderRefreshSec = 0, ---@type number
	orderPulsePhase = 0, ---@type number
	orderScanPending = false, ---@type boolean
	groundTargets = nil, ---@type table<integer, GroundTargets>?

	pulsePhase = 0,
	circleList = 0,
	unitDiskList = 0,

	aimData = defaultAimData,
	-- Selected units aiming at one spot share the AoE around it, which is drawn once per weaponInfo and frame
	sharedAoe = {
		drawn = {}, -- [weaponInfo] = true
		scatterFade = {}, -- [weaponInfo] = weakest fade among its units, so the AoE stays while any of them is accurate
	},
	isAiming = false,
	-- The widest blast area of this frame, shown on the minimap and in the PIPs
	aimRing = { x = 0, z = 0, radius = 0, color = { 0, 0, 0, 0 } },
	starburstPredictions = {},
	trajectories = {}, -- predictions to draw this frame
	trajectoryCount = 0,
}

for udid, ud in pairs(UnitDefs) do
	local alwaysTargetUnit = false
	if ud.isAirUnit then
		alwaysTargetUnit = true
	end
	if ud.modCategories then
		if ud.modCategories.ship or ud.modCategories.underwater then
			alwaysTargetUnit = true
		end
		if ud.modCategories.hover then
			Cache.UnitProperties.isHover[udid] = true
		end
	end
	Cache.UnitProperties.alwaysTargetUnit[udid] = alwaysTargetUnit
	Cache.UnitProperties.cost[udid] = ud.cost
end

for i = 0, Config.Render.circleDivs do
	local theta = tau * i / Config.Render.circleDivs
	Cache.Calculated.unitCircles[i] = { cos(theta), sin(theta) }
end

--------------------------------------------------------------------------------
-- STOCKPILE STATUS
--------------------------------------------------------------------------------
local StockpileStatus = {
	progressBarAlpha = 0,
	FADE_SPEED = 5.0,
}

function StockpileStatus:Update(dt, unitID, hasStockpile)
	local targetAlpha = 0

	if unitID and hasStockpile then
		local count = spGetUnitStockpile(unitID)
		if count == 0 then
			targetAlpha = 1
		end
	end

	if self.progressBarAlpha < targetAlpha then
		self.progressBarAlpha = min(targetAlpha, self.progressBarAlpha + (dt * self.FADE_SPEED))
	elseif self.progressBarAlpha > targetAlpha then
		self.progressBarAlpha = max(targetAlpha, self.progressBarAlpha - (dt * self.FADE_SPEED))
	end
end

--------------------------------------------------------------------------------
-- MOUSE LOGIC
--------------------------------------------------------------------------------
local function GetUnitAimTargetPosition(unitID)
	local x, y, z, aimX, aimY, aimZ = spGetUnitPosition(unitID, false, true)
	if not aimX then
		return x, y, z
	end

	local velocityX, velocityY, velocityZ = spGetUnitVelocity(unitID)
	return aimX, aimY, aimZ, velocityX or 0, velocityY or 0, velocityZ or 0
end

local function GetMouseTargetPosition(weaponType, aimingUnitID)
	local isDgun = weaponType == "dgun"
	local mx, my = spGetMouseState()
	local pip, pipX, pipY, pipZ = pipCursor.worldPos(mx, my)
	if pip then
		local enemyID = pipX and pipCursor.enemyAt(pip, pipX, pipZ)
		if enemyID and not (isDgun and WG.dgunnoenemy) then
			return GetUnitAimTargetPosition(enemyID)
		end
		return pipX, pipY, pipZ
	end

	-- through the minimap when the cursor is over it
	local targetType, target = spTraceScreenRay(mx, my, false, true)

	if not targetType or not target then
		return nil
	end

	local groundPositionCache
	local function GetGroundPosition()
		if groundPositionCache ~= nil then
			return groundPositionCache
		end
		local _, pos = spTraceScreenRay(mx, my, true, true)
		groundPositionCache = pos or false
		return groundPositionCache
	end

	if targetType == "ground" then
		return target[1], target[2], target[3]
	end

	if targetType == "feature" then
		local groundPosition = GetGroundPosition()
		if groundPosition then
			return groundPosition[1], groundPosition[2], groundPosition[3]
		end
		return nil
	end

	if targetType == "unit" then
		local unitID = target
		-- do not snap when aiming at yourself
		if unitID == aimingUnitID then
			local groundPosition = GetGroundPosition()
			if groundPosition then
				return groundPosition[1], groundPosition[2], groundPosition[3]
			else
				return nil
			end
		end
		local isAlly = spIsUnitAllied(unitID)
		local shouldIgnoreUnit = false

		if isDgun then
			shouldIgnoreUnit = (isAlly and WG.dgunnoally) or (not isAlly and WG.dgunnoenemy)
		else
			shouldIgnoreUnit = (isAlly and WG.attacknoally)
		end

		if not shouldIgnoreUnit then
			return GetUnitAimTargetPosition(unitID)
		end

		local unitProperties = Cache.UnitProperties
		local unitDefID = spGetUnitDefID(unitID)

		if unitProperties.alwaysTargetUnit[unitDefID] then
			return GetUnitAimTargetPosition(unitID)
		end

		local groundPosition = GetGroundPosition()
		if not groundPosition then
			return nil
		end

		if unitProperties.isHover[unitDefID] and spGetGroundHeight(groundPosition[1], groundPosition[3]) < 0 then
			return GetUnitAimTargetPosition(unitID)
		end

		return groundPosition[1], groundPosition[2], groundPosition[3]
	end

	return nil
end

--------------------------------------------------------------------------------
-- UTILITY FUNCTIONS
--------------------------------------------------------------------------------
local function GetSizeBasedAlpha(currentSize, minRadius)
	local maxRadius = minRadius * 2

	if currentSize >= maxRadius then
		return 1
	elseif currentSize <= minRadius then
		return 0
	else
		return (currentSize - minRadius) / (maxRadius - minRadius)
	end
end

local function FadeColorInPlace(color, alphaMult)
	color[4] = color[4] * alphaMult
end

-- A scatter much wider than the blast area dims it, but where the shots aim has to stay visible
local function FadeByScatter(color, scatterAlphaFactor)
	FadeColorInPlace(color, lerp(1, Config.Render.minAoeAlphaInScatter, scatterAlphaFactor))
end

local function SetGlColor(alphaFactor, color)
	glColor(color[1], color[2], color[3], color[4] * alphaFactor)
end

local function LerpColor(sourceColor, targetColor, t, out)
	out[1] = lerp(sourceColor[1], targetColor[1], t)
	out[2] = lerp(sourceColor[2], targetColor[2], t)
	out[3] = lerp(sourceColor[3], targetColor[3], t)
	out[4] = lerp(sourceColor[4], targetColor[4], t)
	return out
end

local function CopyColor(source, target)
	target[1] = source[1]
	target[2] = source[2]
	target[3] = source[3]
	target[4] = source[4]
end

local function ToBool(x)
	return x and x ~= 0 and x ~= "false"
end

local function GetNormalizedAndMagnitude(x, y, z)
	local mag = distance3d(x, y, z, 0, 0, 0)
	if mag ~= 0 then
		return x / mag, y / mag, z / mag, mag
	end
end

local function CreateStarburstTrajectoryList(prediction)
	local pathX, pathY, pathZ = prediction.pathX, prediction.pathY, prediction.pathZ
	local pathCount = prediction.pathCount
	return glCreateList(function()
		glBeginEnd(GL_LINE_STRIP, function()
			for i = 1, pathCount do
				glVertex(pathX[i], pathY[i], pathZ[i])
			end
		end)
	end)
end

-- Returns the impact, the length of the path, and how far from the target the terrain stops the missile
local function GetStarburstGroundCollisionPos(
	weaponInfo,
	unitID,
	tx,
	ty,
	tz,
	targetVelocityX,
	targetVelocityY,
	targetVelocityZ,
	prediction,
	px,
	py,
	pz,
	weaponDirX,
	weaponDirY,
	weaponDirZ
)
	if not px then
		px, py, pz, weaponDirX, weaponDirY, weaponDirZ = spGetUnitWeaponVectors(unitID, weaponInfo.weaponNum)
	end
	if not px then
		return nil
	end

	py = py + 2
	local pathX, pathY, pathZ = prediction.pathX, prediction.pathY, prediction.pathZ
	local pathCount = 1
	pathX[pathCount], pathY[pathCount], pathZ[pathCount] = px, py, pz
	local dirX, dirY, dirZ = 0, 1, 0
	if weaponInfo.fixedLauncher then
		dirX, dirY, dirZ = weaponDirX, weaponDirY, weaponDirZ
	end

	local verticalizeWeapon = weaponInfo.verticalize
	if verticalizeWeapon then
		local position = { px, py, pz }
		local direction = { dirX, dirY, dirZ }
		local target = { tx, max(spGetGroundHeight(tx, tz), 0), tz }
		local path = prediction.path
		local hitX, hitY, hitZ, hitCount =
			getLaunchTrajectory(verticalizeWeapon, weaponInfo.starburst, position, direction, target, path)
		return hitX, hitY, hitZ, hitCount, distance3d(hitX, hitY, hitZ, target[1], target[2], target[3])
	end

	local maxSpeed = weaponInfo.projectileSpeed
	targetVelocityX, targetVelocityY, targetVelocityZ = targetVelocityX or 0, targetVelocityY or 0, targetVelocityZ or 0
	local targetMoves = weaponInfo.tracks and (targetVelocityX ~= 0 or targetVelocityY ~= 0 or targetVelocityZ ~= 0)
	if not weaponInfo.tracks and (targetVelocityX ~= 0 or targetVelocityY ~= 0 or targetVelocityZ ~= 0) then
		local baseX, baseY, baseZ, aimX, aimY, aimZ = spGetUnitPosition(unitID, false, true)
		local sourceX, sourceY, sourceZ = aimX or baseX or px, aimY or baseY or py, aimZ or baseZ or pz
		local dx, dy, dz = tx - sourceX, ty - sourceY, tz - sourceZ
		local leadFrames = sqrt(dx * dx + dy * dy + dz * dz) / maxSpeed
		local leadX, leadY, leadZ =
			targetVelocityX * leadFrames, targetVelocityY * leadFrames, targetVelocityZ * leadFrames
		local leadLength = sqrt(leadX * leadX + leadY * leadY + leadZ * leadZ)
		if weaponInfo.leadLimit >= 0 and leadLength > 0 then
			local maxLead = weaponInfo.leadLimit + weaponInfo.leadBonus * (spGetUnitExperience(unitID) or 0)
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
	end
	-- The engine decrements uptime before the first trajectory update.
	local ascentFrames = max(0, ceil(weaponInfo.uptime * Config.General.gameSpeed) - 1)
	local starburstWeapon = weaponInfo.starburst
	local speed, turnToTarget = weaponInfo.startVelocity, true
	local _, _, _, groundMax = spGetGroundExtremes()

	for frame = 1, 512 do
		if targetMoves then
			tx = min(mapSizeX, max(0, tx + targetVelocityX))
			ty = ty + targetVelocityY
			tz = min(mapSizeZ, max(0, tz + targetVelocityZ))
		end

		local targetDX, targetDY, targetDZ = tx - px, ty - py, tz - pz
		local targetLength = sqrt(targetDX * targetDX + targetDY * targetDY + targetDZ * targetDZ)
		if targetLength <= 8 then
			pathCount = pathCount + 1
			pathX[pathCount], pathY[pathCount], pathZ[pathCount] = tx, ty, tz
			return tx, ty, tz, pathCount, 0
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
			local hitDistance, hitX, hitY, hitZ = spTraceRayGroundBetweenPositions(px, py, pz, tx, ty, tz, false)
			if hitDistance and hitDistance + 8 < targetLength then
				pathCount = pathCount + 1
				pathX[pathCount], pathY[pathCount], pathZ[pathCount] = hitX, hitY, hitZ
				return hitX, hitY, hitZ, pathCount, targetLength - hitDistance
			end
			pathCount = pathCount + 1
			pathX[pathCount], pathY[pathCount], pathZ[pathCount] = tx, ty, tz
			return tx, ty, tz, pathCount, 0
		end

		local nextX, nextY, nextZ = px + dirX * speed, py + dirY * speed, pz + dirZ * speed
		local groundY = nextY < groundMax and spGetGroundHeight(nextX, nextZ)
		if groundY and nextY < groundY then
			local hitDistance, hitX, hitY, hitZ =
				spTraceRayGroundBetweenPositions(px, py, pz, nextX, nextY, nextZ, false)
			if not hitX then
				hitDistance = speed
				hitX, hitY, hitZ = nextX, groundY, nextZ
			end
			if hitDistance + 8 < targetLength then
				pathCount = pathCount + 1
				pathX[pathCount], pathY[pathCount], pathZ[pathCount] = hitX, hitY, hitZ
				return hitX, hitY, hitZ, pathCount, targetLength - hitDistance
			end
		end
		if not turnToTarget and targetLength <= speed + 8 then
			pathCount = pathCount + 1
			pathX[pathCount], pathY[pathCount], pathZ[pathCount] = tx, ty, tz
			return tx, ty, tz, pathCount, 0
		end
		px, py, pz = nextX, nextY, nextZ
		if frame % 4 == 0 or (turnToTarget and ascentFrames <= 0) then -- every frame while it turns, for a smooth bend
			pathCount = pathCount + 1
			pathX[pathCount], pathY[pathCount], pathZ[pathCount] = px, py, pz
		end
	end

	return tx, ty, tz, pathCount, 0
end

local function IsInWeaponRange(weaponInfo, unitID, x, y, z)
	if spGetUnitWeaponTestRange(unitID, weaponInfo.weaponNum, x, y, z) then
		return true
	end
	if not weaponInfo.turnsBody then
		return false
	end
	-- The unit turns when the target is outside its firing angle, so the opposite point tells the same about range
	local ux, _, uz = spGetUnitPosition(unitID)
	return spGetUnitWeaponTestRange(unitID, weaponInfo.weaponNum, 2 * ux - x, y, 2 * uz - z)
end

-- The furthest point towards the target that the weapon reaches
local function GetRangeLimit(weaponInfo, unitID, tx, tz)
	local ux, _, uz = spGetUnitPosition(unitID)
	local reached, missed = 0, 1
	local limitX, limitY, limitZ
	for _ = 1, 12 do
		local fraction = (reached + missed) * 0.5
		local x, z = lerp(ux, tx, fraction), lerp(uz, tz, fraction)
		local y = spGetGroundHeight(x, z)
		if not weaponInfo.waterWeapon then
			y = max(y, 0)
		end
		if IsInWeaponRange(weaponInfo, unitID, x, y, z) then
			reached = fraction
			limitX, limitY, limitZ = x, y, z
		else
			missed = fraction
		end
	end
	return limitX, limitY, limitZ
end

-- Returns the impact and whether the target is in range. Out of range the path only runs up to where the weapon
-- reaches, and the target itself is returned.
local function GetCachedStarburstTarget(
	weaponInfo,
	unitID,
	tx,
	ty,
	tz,
	targetVelocityX,
	targetVelocityY,
	targetVelocityZ
)
	local predictions = State.starburstPredictions
	local prediction = predictions[unitID]
	if not prediction then
		local pathX, pathY, pathZ = {}, {}, {}
		prediction = { pathX = pathX, pathY = pathY, pathZ = pathZ, path = { pathX, pathY, pathZ } }
		predictions[unitID] = prediction
	end
	local launchX, launchY, launchZ, launchDirX, launchDirY, launchDirZ =
		spGetUnitWeaponVectors(unitID, weaponInfo.weaponNum)
	if not launchX then
		return tx, ty, tz, true
	end
	local currentTime = osClock()
	if
		prediction.unitID == unitID
		and prediction.weaponNum == weaponInfo.weaponNum
		and prediction.targetX == tx
		and prediction.targetY == ty
		and prediction.targetZ == tz
		and prediction.targetVelocityX == targetVelocityX
		and prediction.targetVelocityY == targetVelocityY
		and prediction.targetVelocityZ == targetVelocityZ
		and prediction.launchX == launchX
		and prediction.launchY == launchY
		and prediction.launchZ == launchZ
		and (not weaponInfo.fixedLauncher or (prediction.launchDirX == launchDirX and prediction.launchDirY == launchDirY and prediction.launchDirZ == launchDirZ))
		and currentTime - prediction.updatedTime < 0.1
	then
		return prediction.x, prediction.y, prediction.z, prediction.inRange
	end

	local inRange = IsInWeaponRange(weaponInfo, unitID, tx, ty, tz)
	local aimX, aimY, aimZ = tx, ty, tz
	if not inRange then
		aimX, aimY, aimZ = GetRangeLimit(weaponInfo, unitID, tx, tz)
	end
	local hitX, hitY, hitZ, pathCount, missDistance
	if aimX then
		hitX, hitY, hitZ, pathCount, missDistance = GetStarburstGroundCollisionPos(
			weaponInfo,
			unitID,
			aimX,
			aimY,
			aimZ,
			inRange and targetVelocityX or nil,
			inRange and targetVelocityY or nil,
			inRange and targetVelocityZ or nil,
			prediction,
			launchX,
			launchY,
			launchZ,
			launchDirX,
			launchDirY,
			launchDirZ
		)
	end
	local colors = Config.Trajectory.colors
	if not inRange then
		hitX, hitY, hitZ = tx, ty, tz
		prediction.color = colors.outOfRange
	elseif missDistance and missDistance > max(Config.Trajectory.minBlockedDistance, weaponInfo.aoe * 0.5) then
		prediction.color = colors.blocked
	else
		prediction.color = weaponInfo.trajectoryColor
	end
	prediction.inRange = inRange
	prediction.unitID = unitID
	prediction.weaponNum = weaponInfo.weaponNum
	prediction.targetX, prediction.targetY, prediction.targetZ = tx, ty, tz
	prediction.targetVelocityX, prediction.targetVelocityY, prediction.targetVelocityZ =
		targetVelocityX, targetVelocityY, targetVelocityZ
	prediction.launchX, prediction.launchY, prediction.launchZ = launchX, launchY, launchZ
	prediction.launchDirX, prediction.launchDirY, prediction.launchDirZ = launchDirX, launchDirY, launchDirZ
	prediction.updatedTime = currentTime
	prediction.x, prediction.y, prediction.z = hitX or tx, hitY or ty, hitZ or tz
	prediction.pathCount = pathCount or 0
	if prediction.trajectoryList and prediction.trajectoryList ~= 0 then
		glDeleteList(prediction.trajectoryList)
		prediction.trajectoryList = nil
	end
	if prediction.pathCount > 1 then
		prediction.trajectoryList = CreateStarburstTrajectoryList(prediction)
	end
	return prediction.x, prediction.y, prediction.z, inRange
end

local function ProjectImpactToSurface(x, y, z, waterWeapon)
	local groundY = spGetGroundHeight(x, z)
	if groundY then
		y = waterWeapon and groundY or max(groundY, 0)
	end
	return x, y, z
end

-- Clamp the max range for scatter calculations
---@param data IndicatorDrawData
local function GetClampedTarget(data)
	local ux, uy, uz = data.source.x, data.source.y, data.source.z
	local tx, ty, tz = data.target.x, data.target.y, data.target.z
	local range, unitID, weaponNum = data.weaponInfo.range, data.unitID, data.weaponInfo.weaponNum

	local initialSpeed = data.weaponInfo.v
	-- weapons with very low initial speed produce nasty effects if their max range lies on high hill which they
	-- can't reach. This makes sure that it the calculated target is reachable.
	-- if initialSpeed is null then it's probably not a ballistic weapon so it doesn't matter
	if initialSpeed then
		ty = min(ty, initialSpeed / 2)
	end

	local aimDist = distance3d(tx, ty, tz, ux, uy, uz)

	if aimDist > range then
		local factor = range / aimDist
		local cx = ux + (tx - ux) * factor
		local cz = uz + (tz - uz) * factor
		local cy = ty
		return cx, cy, cz, range
	end

	return tx, ty, tz, aimDist
end

-- we don't want to start in the middle of animation when enabling the command
local function ResetPulseAnimation()
	State.pulsePhase = 0
end

--------------------------------------------------------------------------------
-- RENDER HELPERS
--------------------------------------------------------------------------------
local SCATTER_SIDE_STEPS = 8

local function GroundVertex(x, z, minHeight)
	glVertex(x, max(spGetGroundHeight(x, z), minHeight) + 2, z)
end

---@param data IndicatorDrawData
local function DrawAnnularSectorFill(
	data,
	alphaFactor,
	segments,
	step,
	ux,
	uz,
	aimAngle,
	spreadAngle,
	rMin,
	rMax,
	minHeight
)
	local fillColor = data.colors.fill
	local shader = data.weaponInfo.shader
	shader:Activate()
	shader:SetUniform("time", osClock())
	shader:SetUniform("center", data.target.x, data.target.z)
	shader:SetUniform("u_color", fillColor[1], fillColor[2], fillColor[3], fillColor[4] * alphaFactor)
	glDepthTest(false)
	for ring = 1, SCATTER_SIDE_STEPS do
		local inner = lerp(rMin, rMax, (ring - 1) / SCATTER_SIDE_STEPS)
		local outer = lerp(rMin, rMax, ring / SCATTER_SIDE_STEPS)
		glBeginEnd(GL_TRIANGLE_STRIP, function()
			for i = 0, segments do
				local theta = (aimAngle - spreadAngle) + (i * step)
				local sinT, cosT = sin(theta), cos(theta)
				GroundVertex(ux + sinT * inner, uz + cosT * inner, minHeight)
				GroundVertex(ux + sinT * outer, uz + cosT * outer, minHeight)
			end
		end)
	end
	glDepthTest(true)
	shader:Deactivate()
end

local function DrawAnnularSectorOutline(
	data,
	alphaFactor,
	segments,
	step,
	ux,
	uz,
	aimAngle,
	spreadAngle,
	rMin,
	rMax,
	minHeight
)
	SetGlColor(alphaFactor, data.colors.scatter)
	glLineWidth(max(1, Config.Render.scatterLineWidthMult / data.distanceFromCamera))
	glDepthTest(false) -- the lines between two points cut through bumps in the ground
	glBeginEnd(GL_LINE_LOOP, function()
		for i = 0, segments do
			local theta = (aimAngle - spreadAngle) + (i * step)
			GroundVertex(ux + sin(theta) * rMax, uz + cos(theta) * rMax, minHeight)
		end
		local sinT, cosT = sin(aimAngle + spreadAngle), cos(aimAngle + spreadAngle)
		for i = 1, SCATTER_SIDE_STEPS - 1 do
			local radius = lerp(rMax, rMin, i / SCATTER_SIDE_STEPS)
			GroundVertex(ux + sinT * radius, uz + cosT * radius, minHeight)
		end

		for i = segments, 0, -1 do
			local theta = (aimAngle - spreadAngle) + (i * step)
			GroundVertex(ux + sin(theta) * rMin, uz + cos(theta) * rMin, minHeight)
		end
		sinT, cosT = sin(aimAngle - spreadAngle), cos(aimAngle - spreadAngle)
		for i = 1, SCATTER_SIDE_STEPS - 1 do
			local radius = lerp(rMin, rMax, i / SCATTER_SIDE_STEPS)
			GroundVertex(ux + sinT * radius, uz + cosT * radius, minHeight)
		end
	end)
	glDepthTest(true)
end

---@param data IndicatorDrawData
local function DrawScatterShape(data, ux, uz, aimAngle, spreadAngle, rMin, rMax, alphaFactor)
	if alphaFactor <= 0 then
		return
	end

	local arcLength = rMax * spreadAngle * 2
	local segments = ceil(arcLength / 20)

	if segments < 8 then
		segments = 8
	end
	if segments > 64 then
		segments = 64
	end

	local step = (spreadAngle * 2) / segments
	local minHeight = data.weaponInfo.waterWeapon and -math.huge or 0

	if data.weaponInfo.shader then
		DrawAnnularSectorFill(data, alphaFactor, segments, step, ux, uz, aimAngle, spreadAngle, rMin, rMax, minHeight)
	end

	DrawAnnularSectorOutline(data, alphaFactor, segments, step, ux, uz, aimAngle, spreadAngle, rMin, rMax, minHeight)

	-- Reset GL State
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

--------------------------------------------------------------------------------
-- INITIALIZATION LOGIC
--------------------------------------------------------------------------------
local function FindBestWeapon(unitDef)
	local maxSpread = Config.General.minSpread
	-- best = highest spread or lightning weapon
	local bestManual = { maxSpread = maxSpread }
	local best = { maxSpread = maxSpread }
	local bestRange = { range = 0 }
	local validSecondaryWeapons = {}
	local canAttackGround = false

	for weaponNum, weapon in ipairs(unitDef.weapons) do
		if weapon.weaponDef then
			local weaponDef = WeaponDefs[weapon.weaponDef]
			if weaponDef then
				local isValid = weaponDef.canAttackGround
					and not (weaponDef.type == "Shield")
					and not ToBool(weaponDef.interceptor)
					and not string.find(weaponDef.name, "flak", nil, true)

				if isValid then
					if weaponDef.manualFire and unitDef.canManualFire then
						local currentSpread = max(
							weaponDef.damageAreaOfEffect,
							weaponDef.range * (weaponDef.accuracy + weaponDef.sprayAngle)
						)
						if currentSpread > bestManual.maxSpread then
							bestManual.maxSpread = currentSpread
							bestManual.weaponDef = weaponDef
							bestManual.weaponNum = weaponNum
						end
					else
						-- Primary (highest spread)
						canAttackGround = true
						validSecondaryWeapons[weaponNum] = weaponDef
						local currentSpread = max(
							weaponDef.damageAreaOfEffect,
							weaponDef.range * (weaponDef.accuracy + weaponDef.sprayAngle)
						)
						if
							weaponDef.damageAreaOfEffect > best.maxSpread
							or weaponDef.range * (weaponDef.accuracy + weaponDef.sprayAngle) > best.maxSpread
							or weaponDef.type == "LightningCannon"
						then
							best.maxSpread = currentSpread
							best.weaponDef = weaponDef
							best.weaponNum = weaponNum
						end
					end
				end
			end
		end
	end
	-- Secondary (highest range)
	if best.weaponDef then
		for weaponNum, weaponDef in pairs(validSecondaryWeapons) do
			if weaponDef.waterWeapon == best.weaponDef.waterWeapon and weaponDef.range > bestRange.range then
				bestRange.range = weaponDef.range
				bestRange.weaponDef = weaponDef
				bestRange.weaponNum = weaponNum
			end
		end
	end

	return best, bestManual, bestRange, canAttackGround
end

---@return WeaponInfo
local function BuildWeaponInfo(unitDef, weaponDef, weaponNum)
	---@class WeaponInfo
	local info = {}
	local weaponType = weaponDef.type
	local scatter = weaponDef.accuracy + weaponDef.sprayAngle

	info.aoe = weaponDef.damageAreaOfEffect
	info.mobile = unitDef.speed > 0
	info.waterWeapon = weaponDef.waterWeapon
	info.ee = weaponDef.edgeEffectiveness
	info.weaponNum = weaponNum
	info.hasStockpile = weaponDef.stockpile
	info.isNuke = weaponDef.customParams and weaponDef.customParams.nuclear

	if weaponDef.paralyzer then
		info.color = Config.Colors.emp
	end
	if weaponDef.customParams.area_onhit_resistance == "fire" then
		info.color = Config.Colors.napalm
		info.shader = napalmShader
	end
	if weaponType == "StarburstLauncher" then
		info.isStarburst = true
		info.projectileSpeed = weaponDef.projectilespeed
		info.startVelocity = weaponDef.startvelocity
		info.uptime = weaponDef.uptime
		info.tracks = weaponDef.tracks
		info.leadLimit = weaponDef.leadLimit or -1
		info.leadBonus = weaponDef.leadBonus or 0
		info.fixedLauncher = weaponDef.fixedLauncher
		info.turnsBody = info.mobile and unitDef.weapons[weaponNum].maxAngleDif > -0.999
		info.starburst = getStarburstWeapon(weaponDef)
		info.verticalize = getVerticalizeWeapon(weaponDef)
		local colors = Config.Trajectory.colors
		info.trajectoryColor = weaponDef.customParams.junotype and colors.juno
			or weaponDef.paralyzer and colors.emp
			or colors.damage
	end
	if weaponType == "DGun" then
		info.type = "dgun"
		info.range = weaponDef.range
		local modelName = (unitDef.modelname or ""):lower():match("([^/]+)%.s3o$")
		info.sideOffset = modelName and Config.Render.dgunSideOffsets[modelName] or 0
		info.requiredEnergy = weaponDef.energyCost
	elseif weaponDef.customParams.speceffect == "sector_fire" then
		info.type = "sector"
		info.sector_angle = tonumber(weaponDef.customParams.spread_angle)
		info.sector_shortfall = tonumber(weaponDef.customParams.max_range_reduction)
		info.range = weaponDef.range
	elseif weaponDef.customParams.junotype then
		info.type = "juno"
		info.isMiniJuno = (weaponDef.customParams.junotype == "mini")
		info.color = Config.Colors.juno
		info.range = weaponDef.range
	elseif weaponType == "Cannon" then
		info.type = "ballistic"
		info.scatter = scatter
		info.range = weaponDef.range
		info.v = weaponDef.projectilespeed * Config.General.gameSpeed
		info.projectileCount = weaponDef.projectiles or 1
		info.salvoSize = weaponDef.salvoSize or 1
	elseif weaponType == "MissileLauncher" then
		local turnRate = weaponDef.turnRate or 0
		-- Missile wobbles only when turn rate is too small to counter it
		if weaponDef.wobble > turnRate * 1.5 then
			info.type = "wobble"
			info.wobble = weaponDef.wobble
			info.turnRate = turnRate
			info.v = weaponDef.projectilespeed
			info.range = weaponDef.range
			info.trajectoryHeight = weaponDef.trajectoryHeight
			info.overrangeDistance = tonumber(weaponDef.customParams.overrange_distance)
		elseif weaponDef.tracks then
			info.type = "tracking"
		else
			info.type = "direct"
			info.scatter = scatter
			info.range = weaponDef.range
		end
	elseif weaponType == "AircraftBomb" then
		-- Check for nuclear bombs (like armliche's atomic bomb)
		if info.isNuke then
			info.type = "nuke"
		else
			info.type = "dropped"
			info.scatter = scatter
			info.v = unitDef.speed
			info.range = weaponDef.range + (unitDef.isHoveringAirUnit and 0 or unitDef.speed) -- TODO: there are many WTFs
			info.salvoSize = weaponDef.salvoSize
			info.salvoDelay = weaponDef.salvoDelay
		end
	elseif weaponType == "StarburstLauncher" then
		-- Check for nuclear weapons (customParams.nuclear)
		if info.isNuke then
			info.type = "nuke"
		else
			info.type = weaponDef.tracks and "tracking" or "cruise"
		end
		info.range = weaponDef.range
	elseif weaponType == "TorpedoLauncher" then
		if weaponDef.tracks then
			info.type = "tracking"
			info.range = weaponDef.range
		else
			info.type = "direct"
			info.scatter = scatter
			info.range = weaponDef.range
		end
	elseif weaponType == "Flame" then
		info.type = "noexplode"
		info.range = weaponDef.range
	elseif weaponType == "LightningCannon" then
		info.type = "lightning"
		info.ee = 1 -- we don't want damage drop-off rings on lightning weapons because it works differently
		info.range = weaponDef.range
		info.aoe = tonumber(weaponDef.customParams.spark_range)
	else
		info.type = "direct"
		info.scatter = scatter
		info.range = weaponDef.range
	end

	return info
end

local function SetupUnitDef(unitDefID, unitDef)
	if not unitDef.weapons then
		return
	end

	local best, bestManual, longestRange, canAttackGround = FindBestWeapon(unitDef)
	Cache.markerUnitDefs[unitDefID] = canAttackGround and not best.weaponDef or nil
	if best.weaponDef then
		local infoPrimary = BuildWeaponInfo(unitDef, best.weaponDef, best.weaponNum)
		local infoSecondary

		if
			longestRange.weaponDef
			and longestRange.weaponNum ~= best.weaponNum
			and longestRange.weaponDef.range > best.weaponDef.range
		then
			infoSecondary = BuildWeaponInfo(unitDef, longestRange.weaponDef, longestRange.weaponNum)
		end

		---@class WeaponInfos
		Cache.weaponInfos[unitDefID] = {
			primary = infoPrimary,
			secondary = infoSecondary,
		}
	end
	if bestManual.weaponDef then
		local info = BuildWeaponInfo(unitDef, bestManual.weaponDef, bestManual.weaponNum)
		Cache.manualWeaponInfos[unitDefID] = { primary = info }
	end
end

local function SetupDisplayLists()
	State.circleList = glCreateList(function()
		glBeginEnd(GL_LINE_LOOP, function()
			local divs = Config.Render.circleDivs
			local circles = Cache.Calculated.unitCircles
			for i = 1, divs do
				local uc = circles[i]
				glVertex(uc[1], 0, uc[2])
			end
		end)
	end)

	State.unitDiskList = glCreateList(function()
		glBeginEnd(GL_TRIANGLE_FAN, function()
			glVertex(0, 0, 0)
			for i = 0, Config.Render.circleDivs do
				local v = Cache.Calculated.unitCircles[i]
				glVertex(v[1], 0, v[2])
			end
		end)
	end)
end

local function DeleteDisplayLists()
	glDeleteList(State.circleList)
	glDeleteList(State.unitDiskList)
	for _, prediction in pairs(State.starburstPredictions) do
		local trajectoryList = prediction.trajectoryList
		if trajectoryList and trajectoryList ~= 0 then
			glDeleteList(trajectoryList)
		end
	end
end

--------------------------------------------------------------------------------
-- UPDATE LOGIC
--------------------------------------------------------------------------------
local function GetUnitWithBestStockpile(unitIDs)
	local bestUnit = unitIDs[1]
	local maxProgress = 0
	for _, unitId in ipairs(unitIDs) do
		local numStockpiled, numStockpileQued, buildPercent = spGetUnitStockpile(unitId)
		-- these can be nil when switching teams as spectator
		if numStockpiled and numStockpiled > 0 then
			return unitId
		elseif buildPercent and buildPercent > maxProgress then
			maxProgress = buildPercent
			bestUnit = unitId
		end
	end
	return bestUnit
end

local function GetBestUnitID(unitIDs, info, isManual)
	local bestUnit = unitIDs[1]
	if info.hasStockpile then
		State.isStockpileForManualFire = isManual
		State.isMonitoringStockpile = true
		State.unitsToMonitorStockpile = unitIDs
		bestUnit = GetUnitWithBestStockpile(unitIDs)
	end
	return bestUnit
end

local function ClearStarburstPredictions()
	for _, prediction in pairs(State.starburstPredictions) do
		local trajectoryList = prediction.trajectoryList
		if trajectoryList and trajectoryList ~= 0 then
			glDeleteList(trajectoryList)
		end
	end
	State.starburstPredictions = {}
end

local function UpdateSelection()
	local maxCost = 0
	local maxCostManual = 0
	State.manualFireUnitDefID = nil
	State.attackUnitDefID = nil
	State.attackUnitID = nil
	State.manualFireUnitID = nil
	State.hasSelection = false
	State.isMonitoringStockpile = false
	State.unitsToMonitorStockpile = {}
	State.attackAimUnits = {}
	State.manualAimUnits = {}
	State.orderUnits = {}
	State.orderScanPending = false
	State.groundTargets = nil
	State.orderScanIndex = 1
	State.orderScanCycle = State.orderScanCycle + 1
	State.orderCatchUp = true
	ClearStarburstPredictions()

	local sel = spGetSelectedUnitsSorted()
	for unitDefID, unitIDs in pairs(sel) do
		local currCost = Cache.UnitProperties.cost[unitDefID] * #unitIDs
		local manualWeaponInfos = Cache.manualWeaponInfos[unitDefID]
		if manualWeaponInfos then
			if currCost > maxCostManual then
				maxCostManual = currCost
				State.manualFireUnitDefID = unitDefID
				State.manualFireUnitID = GetBestUnitID(unitIDs, manualWeaponInfos.primary, true)
				State.hasSelection = true
			end
			for i = 1, #unitIDs do
				State.manualAimUnits[#State.manualAimUnits + 1] =
					{ unitID = unitIDs[i], weaponInfos = manualWeaponInfos }
			end
		end
		local attackWeaponInfos = Cache.weaponInfos[unitDefID]
		local attack = attackWeaponInfos or (Cache.markerUnitDefs[unitDefID] and Cache.markerWeaponInfos)
		if Config.Order.enabled and (attack or manualWeaponInfos) then
			for i = 1, #unitIDs do
				State.orderUnits[#State.orderUnits + 1] = {
					unitID = unitIDs[i],
					attack = attack,
					manual = manualWeaponInfos,
				}
			end
		end
		if attackWeaponInfos then
			if currCost > maxCost then
				maxCost = currCost
				State.attackUnitDefID = unitDefID
				State.attackUnitID = GetBestUnitID(unitIDs, attackWeaponInfos.primary)
				State.hasSelection = true
			end
			for i = 1, #unitIDs do
				State.attackAimUnits[#State.attackAimUnits + 1] =
					{ unitID = unitIDs[i], weaponInfos = attackWeaponInfos }
			end
		end
	end
end

---@return WeaponInfos, number
local function GetActiveUnitInfo()
	if not State.hasSelection then
		return nil, nil
	end

	local _, cmd, _ = spGetActiveCommand()

	if (cmd == CMD_MANUALFIRE or cmd == CMD_MANUAL_LAUNCH) and State.manualFireUnitDefID then
		return Cache.manualWeaponInfos[State.manualFireUnitDefID], State.manualFireUnitID, State.manualAimUnits, cmd
	elseif
		(cmd == CMD_ATTACK or cmd == CMD_UNIT_SET_TARGET or cmd == CMD_UNIT_SET_TARGET_NO_GROUND)
		and State.attackUnitDefID
	then
		return Cache.weaponInfos[State.attackUnitDefID], State.attackUnitID, State.attackAimUnits, cmd
	else
		return nil, nil
	end
end

local function GetCustomFormationTargets(activeCommand)
	local customFormations = WG.customformations
	if
		not customFormations
		or not customFormations.IsFormationActive
		or not customFormations.GetFormationCommand
		or not customFormations.GetFormationOrders
		or not customFormations.IsFormationActive()
	then
		return nil
	end

	if customFormations.GetFormationCommand() ~= activeCommand then
		return nil
	end

	return customFormations.GetFormationOrders()
end

--------------------------------------------------------------------------------
-- WEAPON TYPE HANDLERS
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- AOE
--------------------------------------------------------------------------------
-- Every blast area is one instance of a grid that the vertex shader lays over the terrain. The fragment shader draws
-- the shape by the distance to the explosion, height included as in the engine's damage.
local BLAST = { falloff = 0, solid = 1, juno = 2, nuke = 3, fire = 4, progress = 5, outline = 6 }
local BLAST_FLOATS = 20
local MAX_BLASTS = 512
local MAX_GRID_CELLS = 128
local MAX_GRID_VERTICES = 120000 -- of all blast areas together

local blastVertexSource = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout(location = 0) in vec4 centerRadius;
layout(location = 1) in vec4 color;
layout(location = 2) in vec4 shape; // style, edge effectiveness or inner radius, phase of the pulse, strength
layout(location = 3) in vec4 surface; // on the sea floor, flat in the air, stockpile progress and its alpha
layout(location = 4) in vec4 progressColor;

uniform sampler2D heightmapTex;
uniform float gridCells = 32.0;

out vec3 v_offset;
flat out float v_radius;
flat out vec4 v_color;
flat out vec4 v_shape;
flat out vec4 v_progress; // color, alpha
flat out float v_turn; // stockpile progress

//__ENGINEUNIFORMBUFFERDEFS__

const ivec2 CORNERS[6] = ivec2[6](
	ivec2(0, 0), ivec2(0, 1), ivec2(1, 0), ivec2(1, 0), ivec2(0, 1), ivec2(1, 1));

void main() {
	v_radius = centerRadius.w;
	v_color = color;
	v_shape = shape;
	v_progress = vec4(progressColor.rgb, surface.w);
	v_offset = vec3(0.0);
	v_turn = surface.z;
	gl_Position = vec4(2.0, 2.0, 2.0, 1.0); // outside the view

	// The grid stays on the heightmap's own points, so the shape does not swim over the ground while it moves
	int cells = int(gridCells);
	float reach = centerRadius.w * 1.04 + 4.0;
	float spacing = 8.0 * exp2(max(0.0, ceil(log2(2.0 * reach / (8.0 * (gridCells - 1.0))))));
	int cell = gl_VertexID / 6;
	vec2 origin = floor((centerRadius.xz - reach) / spacing);
	vec2 cellStart = origin + vec2(cell % cells, cell / cells);
	vec2 cellCenter = (cellStart + 0.5) * spacing;
	if (distance(cellCenter, centerRadius.xz) > reach + 0.71 * spacing) return;

	vec3 position;
	position.xz = (cellStart + vec2(CORNERS[gl_VertexID % 6])) * spacing;
	position.y = centerRadius.y;
	if (surface.y < 0.5) {
		position.y = textureLod(heightmapTex, heightmapUVatWorldPos(position.xz), 0.0).x;
		if (surface.x < 0.5) position.y = max(position.y, 0.0);
	}
	v_offset = position - centerRadius.xyz;

	// Lifted straight towards the camera: the ground's own, coarser triangles cannot cut into it, and it does not shift
	vec3 toCamera = cameraViewInv[3].xyz - position;
	float cameraDistance = length(toCamera);
	float lift = min(8.0 + spacing + 0.004 * cameraDistance, 0.5 * cameraDistance);
	gl_Position = cameraViewProj * vec4(position + toCamera * (lift / cameraDistance), 1.0);
}
]]

local blastFragmentSource = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

uniform float pixelScale = 1.0;
uniform float time = 0.0;

in vec3 v_offset;
flat in float v_radius;
flat in vec4 v_color;
flat in vec4 v_shape;
flat in vec4 v_progress; // color, alpha
flat in float v_turn; // stockpile progress

out vec4 fragColor;

//__DEFINES__

const float TAU = 6.2831853;

float dist; // elmos from the center, over the ground's height too as damage does
float pixel; // elmos per pixel

// Coverage of a ring, its width in pixels
float ring(float radius, float width) {
	return clamp(0.5 * width * pixelScale + 0.5 - abs(dist - radius) / pixel, 0.0, 1.0);
}

float random(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(random(i), random(i + vec2(1.0, 0.0)), f.x),
		mix(random(i + vec2(0.0, 1.0)), random(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Three blades around a hub, 1 inside
float trefoil(vec2 p, float blur) {
	float r = length(p);
	float angle = abs(mod(atan(p.y, p.x) + time * 0.5, TAU / 3.0) - TAU / 6.0);
	float sides = (TAU / 12.0 - angle) * r;
	float blades = min(sides, min(r - 0.27, 0.95 - r));
	return smoothstep(-blur, blur, max(blades, 0.15 - r));
}

void main() {
	float radius = v_radius;
	int style = int(v_shape.x + 0.5);
	float edge = v_shape.y;
	float strength = v_shape.w;

	dist = length(v_offset);
	pixel = max(length(vec2(dFdx(dist), dFdy(dist))), 0.0001);
	float r = dist / radius;
	if (r > 1.0 + 3.0 * pixelScale * pixel / radius) discard;
	float inside = clamp((radius - dist) / pixel + 0.5, 0.0, 1.0);

	// A blast wave runs out from the center and fades behind its front
	float phase = v_shape.z;
	float front = 1.15 * (1.0 - (1.0 - phase) * (1.0 - phase));
	float start = style == JUNO ? edge : 0.0;
	float behind = front - (r - start) / (1.0 - start);
	float wave = smoothstep(-0.02, 0.02, behind) * exp(-5.0 * max(behind, 0.0)) * (1.0 - phase * phase);
	if (r < start) wave = 0.0;

	vec3 rgb = v_color.rgb;
	float fill;
	float lines = 0.0;
	float glow = exp((r - 1.0) * radius / max(0.10 * radius, 4.0 * pixel));

	if (style == FALLOFF || style == NUKE) {
		// the share of the damage dealt at this distance
		float damage = clamp((1.0 - r) / (1.0 - edge * r), 0.0, 1.0);
		fill = 0.06 + 0.3 * damage + 0.3 * wave;
		for (int i = style == NUKE ? 3 : 4; i > 0; --i) {
			float level = 0.2 * float(i);
			float levelRadius = radius * (1.0 - level) / (1.0 - level * edge);
			float room = smoothstep(3.0, 9.0, levelRadius / (pixel * pixelScale)); // no clutter when tiny on screen
			lines = max(lines, ring(levelRadius, 1.2) * (0.35 + 0.4 * level + 0.5 * wave) * room);
		}
		if (style == NUKE) {
			fill += 0.3 * trefoil(v_offset.xz / (0.52 * radius), 1.0 * pixel / (0.52 * radius));
		}
	} else if (style == JUNO) {
		fill = r < edge ? 0.3 : 0.12 + 0.32 * wave;
		lines = 0.6 * ring(edge * radius, 1.2);
	} else if (style == FIRE) {
		vec2 uv = v_offset.xz * 0.005;
		vec2 flow = time * vec2(0.1, -0.1) + 0.1 * vec2(sin(time * 0.5), cos(time));
		float clouds = 0.5 * noise(uv - flow) + 0.3 * noise(uv * 2.0 + flow * 1.5) + 0.4 * noise(uv * 4.0 + flow * 3.0);
		float density = smoothstep(0.48, 0.72, clouds);
		rgb = mix(rgb, vec3(1.0, 0.91, 0.29), 0.1 * density);
		fill = mix(0.35, 0.5, density);
	} else {
		fill = 0.18 + 0.32 * wave;
	}
	fill = (fill + 0.22 * glow) * inside;
	if (style == PROGRESS || style == OUTLINE) fill = 0.0;

	float rim = ring(radius - pixelScale * pixel, 2.0);
	lines = style == PROGRESS ? 0.0 : max(lines, 0.9 * rim);

	// thin dark edge, keeps the lines readable on bright ground
	float shade = style == PROGRESS ? 0.0 : 0.4 * clamp(ring(radius - pixelScale * pixel, 4.0) - rim, 0.0, 1.0);

	vec4 result = vec4(mix(rgb, vec3(0.0), shade / max(shade + fill, 0.001)), max(fill, shade));
	vec3 lineColor = mix(rgb, vec3(1.0), 0.12 + 0.35 * wave);
	float alpha = result.a + lines - result.a * lines;
	result = vec4(mix(result.rgb, lineColor, lines / max(alpha, 0.001)), alpha);

	// stockpile progress, clockwise from the north
	if (v_progress.a > 0.0) {
		float width = clamp(0.05 * radius / (pixel * pixelScale), 3.0, 8.0);
		float bar = ring(radius - (2.5 + 0.5 * width) * pixelScale * pixel, width) * v_progress.a;
		float turn = fract(atan(v_offset.x, -v_offset.z) / TAU);
		vec3 barColor = turn < v_turn ? v_progress.rgb : vec3(0.35);
		result = vec4(mix(result.rgb, barColor, bar), max(result.a, bar * 0.9));
	}

	fragColor = vec4(result.rgb, result.a * v_color.a * strength);
}
]]

local blastShader, blastVBO, blastVAO
local blastData = {}
local blastCount = 0
local largestBlast = 0

local function CreateBlastRenderer()
	local styles = {}
	for name, style in pairs(BLAST) do
		styles[#styles + 1] = "#define " .. name:upper() .. " " .. style
	end
	local parts = {
		["//__ENGINEUNIFORMBUFFERDEFS__"] = LuaShader.GetEngineUniformBufferDefs(),
		["//__DEFINES__"] = table.concat(styles, "\n"),
	}
	local shader = LuaShader({
		vertex = blastVertexSource:gsub("//__%u+__", parts),
		fragment = blastFragmentSource:gsub("//__%u+__", parts),
		uniformInt = { heightmapTex = 0 },
		uniformFloat = { gridCells = 32, pixelScale = 1, time = 0 },
	}, "Attack AoE blast area")
	if not shader:Initialize() then
		return
	end
	blastVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	blastVAO = gl.GetVAO()
	if not blastVBO or not blastVAO then
		shader:Finalize()
		return
	end
	blastVBO:Define(MAX_BLASTS, {
		{ id = 0, name = "centerRadius", size = 4 },
		{ id = 1, name = "color", size = 4 },
		{ id = 2, name = "shape", size = 4 },
		{ id = 3, name = "surface", size = 4 },
		{ id = 4, name = "progressColor", size = 4 },
	})
	blastVAO:AttachInstanceBuffer(blastVBO)
	blastShader = shader
end

local function DeleteBlastRenderer()
	if blastShader then
		blastShader:Finalize()
	end
	if blastVBO then
		blastVBO:Delete()
	end
	if blastVAO then
		blastVAO:Delete()
	end
end

---@param data IndicatorDrawData
---@param falloff number edge effectiveness, or for a Juno the share of the radius that stays denied
local function QueueBlast(data, target, style, falloff, strength, phase, progress, progressAlpha, progressColor)
	local x, z = target.x, target.z
	local radius = target.radius or data.weaponInfo.aoe
	local color = data.colors.base
	if radius <= 0 or blastCount >= MAX_BLASTS then
		return
	end
	local inWater = data.weaponInfo.waterWeapon
	local groundY = spGetGroundHeight(x, z)
	if not inWater then
		groundY = max(groundY, 0)
	end
	local y = target.y or groundY
	if not blastShader then -- old hardware
		SetGlColor(strength or 1, color)
		glDrawGroundCircle(x, y, z, radius, Config.Render.circleDivs)
		glColor(1, 1, 1, 1)
		return
	end

	phase = phase or State.pulsePhase
	progressColor = progressColor or color

	local offset = blastCount * BLAST_FLOATS
	local out = blastData
	out[offset + 1], out[offset + 2], out[offset + 3], out[offset + 4] = x, y, z, radius
	out[offset + 5], out[offset + 6], out[offset + 7], out[offset + 8] = color[1], color[2], color[3], color[4]
	out[offset + 9], out[offset + 10], out[offset + 11] = style, falloff, phase
	out[offset + 12] = strength or 1
	out[offset + 13] = inWater and 1 or 0
	out[offset + 14] = y - groundY > radius * 0.8 and 1 or 0 -- too high above the ground to show on it
	out[offset + 15], out[offset + 16] = progress or 0, progressAlpha or 0
	out[offset + 17], out[offset + 18], out[offset + 19] = progressColor[1], progressColor[2], progressColor[3]
	out[offset + 20] = 1
	largestBlast = blastCount == 0 and radius or max(largestBlast, radius)
	blastCount = blastCount + 1
end

local function DrawBlasts()
	if blastCount == 0 then
		return
	end
	local _, viewHeight = spGetViewGeometry()
	local neededCells = ceil(2 * (largestBlast * 1.04 + 4) / 8) + 2
	local affordableCells = floor(sqrt(MAX_GRID_VERTICES / (6 * blastCount)))
	local gridCells = min(neededCells, max(affordableCells, 8), MAX_GRID_CELLS)

	blastVBO:Upload(blastData, nil, 0, 1, blastCount * BLAST_FLOATS)
	glDepthTest(true)
	gl.Culling(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Texture(0, "$heightmap")
	blastShader:Activate()
	blastShader:SetUniform("gridCells", gridCells)
	blastShader:SetUniform("pixelScale", max(1, viewHeight / 1440))
	blastShader:SetUniform("time", osClock() % (400 * pi)) -- where the shader's motions repeat
	blastVAO:DrawArrays(GL.TRIANGLES, 6 * gridCells * gridCells, 0, blastCount)
	blastShader:Deactivate()
	gl.Texture(0, false)
end

---@param weaponInfo WeaponInfo
local function GetBlastStyle(weaponInfo)
	return weaponInfo.type == "nuke" and BLAST.nuke
		or weaponInfo.shader and BLAST.fire
		or weaponInfo.ee == 1 and BLAST.solid
		or BLAST.falloff
end

---@param data IndicatorDrawData
local function DrawAoe(data, targetOverride, strength, phaseOffset)
	local weaponInfo = data.weaponInfo
	local phase = State.pulsePhase + (phaseOffset or 0)
	local style = GetBlastStyle(weaponInfo)
	QueueBlast(data, targetOverride or data.target, style, weaponInfo.ee, strength, phase - floor(phase))
end

---@param data IndicatorDrawData
local function DrawStockpileProgress(data, buildPercent, barColor)
	local alpha = StockpileStatus.progressBarAlpha
	if alpha > 0 and blastShader then
		QueueBlast(data, data.target, BLAST.progress, 0, 1, 0, buildPercent, alpha, barColor)
	end
end

--------------------------------------------------------------------------------
-- DGUN / NO EXPLODE
--------------------------------------------------------------------------------
---@param data IndicatorDrawData
local function DrawNoExplode(data, overrideSource)
	local source = overrideSource or data.source
	local ux, uy, uz = source.x, source.y, source.z
	local tx, ty, tz = data.target.x, data.target.y, data.target.z
	local aoe = data.weaponInfo.aoe
	local range = data.weaponInfo.range
	local requiredEnergy = data.weaponInfo.requiredEnergy

	local dx = tx - ux
	local dy = ty - uy
	local dz = tz - uz

	local bx, by, bz = normalize(dx, dy, dz)

	local br = diag(bx, bz)

	-- do not try to draw indicator when aiming at yourself
	if br == 0 then
		return
	end

	local wx = -aoe * bz / br
	local wz = aoe * bx / br

	local ex = range * bx / br
	local ez = range * bz / br

	local color
	local alpha

	if requiredEnergy and select(1, spGetTeamResources(spGetMyTeamID(), "energy")) < requiredEnergy then
		color = Config.Colors.noEnergy
		alpha = lerp(0, 1, State.pulsePhase)
	else
		alpha = lerp(0.5, 1, State.pulsePhase)
		color = data.colors.base
	end

	SetGlColor(alpha, color)
	glLineWidth(1 + (Config.Render.scatterLineWidthMult / data.distanceFromCamera))
	glDepthTest(false)

	glBeginEnd(GL_LINES, function()
		glVertex(ux + wx, uy, uz + wz)
		glVertex(ux + ex + wx, ty, uz + ez + wz)

		glVertex(ux - wx, uy, uz - wz)
		glVertex(ux + ex - wx, ty, uz + ez - wz)
	end)

	glDepthTest(true)
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

---@param data IndicatorDrawData
local function DrawDGun(data)
	local ux, uy, uz = data.source.x, data.source.y, data.source.z
	local tx, tz = data.target.x, data.target.z
	local range = data.weaponInfo.range
	local sideOffset = data.weaponInfo.sideOffset
	local divs = Config.Render.circleDivs

	local angle = atan2(ux - tx, uz - tz) + (pi / 2.1)
	local dx = ux + sin(angle) * sideOffset
	local dz = uz + cos(angle) * sideOffset
	glDepthTest(false)
	DrawNoExplode(data, { x = dx, y = uy, z = dz })
	glDepthTest(true)
	glColor(1, 0, 0, 0.75)
	glLineWidth(1.5)
	glDrawGroundCircle(ux, uy, uz, range, divs)
	glColor(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- BALLISTIC
--------------------------------------------------------------------------------
--- Calculates the launch vector to hit a target (dx, dy, dz) with speed v
--- @param trajectoryMode number low (-1) or high (1) trajectory
local function GetBallisticVector(initialSpeed, dx, dy, dz, trajectoryMode)
	local horizontalDistSq = distance2dSquared(dx, dz, 0, 0)
	local horizontalDist = sqrt(horizontalDistSq)

	local totalDistSq = horizontalDistSq + dy * dy

	if totalDistSq == 0 then
		return 0, initialSpeed * trajectoryMode, 0
	end

	local speedSq = pow(initialSpeed, 2)
	local speedQuad = pow(speedSq, 2)
	local gravitySq = pow(g, 2)

	local discriminant = speedQuad - 2 * speedSq * g * dy - gravitySq * horizontalDistSq

	-- Check if the target is reachable
	if discriminant < 0 then
		return nil
	end

	local rootValue = sqrt(discriminant)

	local horizontalSpeedSqNumerator = 2
		* horizontalDistSq
		* totalDistSq
		* (speedSq - g * dy - trajectoryMode * rootValue)

	if horizontalSpeedSqNumerator < 0 then
		return nil
	end

	local horizontalSpeed = sqrt(horizontalSpeedSqNumerator) / (2 * totalDistSq)

	local verticalSpeed

	if horizontalSpeed == 0 then
		verticalSpeed = initialSpeed
	else
		verticalSpeed = horizontalSpeed * dy / horizontalDist + horizontalDist * g / (2 * horizontalSpeed)
	end

	local launchVecX = dx * horizontalSpeed / horizontalDist
	local launchVecZ = dz * horizontalSpeed / horizontalDist
	local launchVecY = verticalSpeed

	return normalize(launchVecX, launchVecY, launchVecZ)
end

--- Calculates where a projectile with specific velocity vector will intersect the target plane
local function GetScatterImpact(ux, uz, calc_tx, calc_tz, v_f, gravity_f, heightDiff, dirX, dirY, dirZ)
	local velY = dirY * v_f
	local a = gravity_f
	local b = velY
	local discriminant = b * b - 4 * a * heightDiff

	if discriminant >= 0 then
		local sqrtDisc = sqrt(discriminant)
		local t1 = (-b - sqrtDisc) / (2 * a)
		local t2 = (-b + sqrtDisc) / (2 * a)

		local x1 = ux + (dirX * v_f * t1)
		local z1 = uz + (dirZ * v_f * t1)
		local x2 = ux + (dirX * v_f * t2)
		local z2 = uz + (dirZ * v_f * t2)

		local d1 = distance2dSquared(x1, z1, calc_tx, calc_tz)
		local d2 = distance2dSquared(x2, z2, calc_tx, calc_tz)

		if t1 < 0 then
			return x2, z2
		end
		if t2 < 0 then
			return x1, z1
		end

		if d1 < d2 then
			return x1, z1
		else
			return x2, z2
		end
	else
		local flatDist = distance2d(calc_tx, calc_tz, ux, uz)
		local dirFlat = distance2d(dirX, dirZ, 0, 0)
		if dirFlat > 0.0001 then
			local scale = flatDist / dirFlat
			return ux + (dirX * scale), uz + (dirZ * scale)
		end
		return calc_tx, calc_tz
	end
end

---@param data IndicatorDrawData
local function DrawBallisticScatter(data)
	local gameSpeed = Config.General.gameSpeed

	local weaponInfo = data.weaponInfo
	local ux, uy, uz = data.source.x, data.source.y, data.source.z
	local tx, ty, tz = data.target.x, data.target.y, data.target.z
	local aimingUnitID = data.unitID
	local trajectory = select(7, spGetUnitStates(aimingUnitID, false, true)) and 1 or -1
	local aoe = weaponInfo.aoe

	local scatter = weaponInfo.scatter
	if scatter < 0.01 then
		return 0
	end

	local v = weaponInfo.v

	-- 1. Math Setup
	-- We calculate the physical spread at the gun's max effective range (or current target if closer).
	local calc_tx, calc_ty, calc_tz, calc_dist = GetClampedTarget(data)
	local dx, dy, dz = calc_tx - ux, calc_ty - uy, calc_tz - uz
	local bx, by, bz, _ = GetBallisticVector(v, dx, dy, dz, trajectory)
	if not bx then
		return 0
	end

	-- 2. Create Orthonormal Basis
	local rx, ry, rz
	if abs(bx) < 0.001 and abs(bz) < 0.001 then
		rx, ry, rz = 1, 0, 0
	else
		local inv_len = 1 / diag(bx, bz)
		rx = -bz * inv_len
		ry = 0
		rz = bx * inv_len
	end

	local v_f = v / gameSpeed
	local gravity_f = -0.5 * gravityPerFrame
	local heightDiff = uy - calc_ty
	local cosScatter = sqrt(max(0, 1 - scatter * scatter))

	----------------------------------------------------------------------------
	-- AXIS CALCULATION
	----------------------------------------------------------------------------
	local naturalRadius = calc_dist * (tan(scatter) + 0.01)
	local maxAxisLen = naturalRadius * 2.5

	-- Width
	local vx_right = bx * cosScatter + rx * scatter
	local vy_right = by * cosScatter + ry * scatter
	local vz_right = bz * cosScatter + rz * scatter
	local hx_right, hz_right =
		GetScatterImpact(ux, uz, calc_tx, calc_tz, v_f, gravity_f, heightDiff, vx_right, vy_right, vz_right)

	local axisRightX = hx_right - calc_tx
	local axisRightZ = hz_right - calc_tz
	-- to avoid situation when scatter is visible but is narrower than aoe
	local lenRight = max(diag(axisRightX, axisRightZ), aoe)

	-- Length
	local up_x = ry * bz - rz * by
	local up_y = rz * bx - rx * bz
	local up_z = rx * by - ry * bx

	local vx_up = bx * cosScatter + up_x * scatter
	local vy_up = by * cosScatter + up_y * scatter
	local vz_up = bz * cosScatter + up_z * scatter
	local hx_up, hz_up = GetScatterImpact(ux, uz, calc_tx, calc_tz, v_f, gravity_f, heightDiff, vx_up, vy_up, vz_up)

	local axisUpX = hx_up - calc_tx
	local axisUpZ = hz_up - calc_tz
	local lenUp = diag(axisUpX, axisUpZ)

	if lenRight > maxAxisLen then
		lenRight = maxAxisLen
	end
	if lenUp > maxAxisLen then
		lenUp = maxAxisLen
	end

	----------------------------------------------------------------------------
	-- VISIBILITY
	----------------------------------------------------------------------------
	local scatterSize = max(naturalRadius, lenUp)
	local minScatterRadius = max(weaponInfo.aoe, 15) * 1.4
	local scatterAlphaFactor = GetSizeBasedAlpha(scatterSize, minScatterRadius)

	if scatterAlphaFactor <= 0 then
		return 0
	end

	----------------------------------------------------------------------------
	-- SHAPE GENERATION
	----------------------------------------------------------------------------

	-- Actual Cursor Distance
	local dist = distance2d(ux, uz, tx, tz)

	-- Map ballistic dimensions to Sector parameters centered on cursor
	local rMax = dist + lenUp
	local rMin = dist - lenUp

	-- Prevent drawing behind the unit
	if rMin < 50 then
		rMin = 50
	end

	-- Calculate Draw Angle:
	-- We want the visual cone width to match the physical width (lenRight).
	-- atan2(opposite, adjacent) -> atan2(width, distance)
	local spreadAngle = atan2(lenRight, dist)

	local aimAngle = atan2(tx - ux, tz - uz)

	DrawScatterShape(data, ux, uz, aimAngle, spreadAngle, rMin, rMax, scatterAlphaFactor)

	return scatterAlphaFactor
end

--------------------------------------------------------------------------------
-- SECTOR
--------------------------------------------------------------------------------
---@param data IndicatorDrawData
local function DrawSectorScatter(data)
	local ux, uz = data.source.x, data.source.z
	local tx, ty, tz = data.target.x, data.target.y, data.target.z
	local weaponInfo = data.weaponInfo

	local cx, cy, cz, clampedDistance = GetClampedTarget(data)

	local dist = distance2d(ux, uz, tx, tz)

	local angleDeg = weaponInfo.sector_angle
	local shortfall = weaponInfo.sector_shortfall
	local defaultSpreadAngle = rad(angleDeg / 2)

	local rMax = dist
	local spreadAngle = defaultSpreadAngle

	-- Preserve angle if aiming past max range
	if dist > clampedDistance then
		local maxSpreadRadius = clampedDistance * tan(defaultSpreadAngle)
		spreadAngle = atan2(maxSpreadRadius, dist)
	end

	local impactDepth = clampedDistance * shortfall
	local rMin = rMax - impactDepth

	local aimAngle = atan2(tx - ux, tz - uz)

	DrawScatterShape(data, ux, uz, aimAngle, spreadAngle, rMin, rMax, 1)
end

--------------------------------------------------------------------------------
-- WOBBLE
--------------------------------------------------------------------------------
--- At the moment used only by Catapult (0 path correction) and Thanatos (some path correction) and it's tweaked
--- to work well for both of them. It's very likely that it will have to be tweaked if their weapondefs change or
--- new unit will be introduced
--- @param data IndicatorDrawData
local function DrawWobbleScatter(data)
	local ux, uy, uz = data.source.x, data.source.y, data.source.z
	local tx, ty, tz = data.target.x, data.target.y, data.target.z

	local range = data.weaponInfo.range
	local wobble = data.weaponInfo.wobble or 0
	local turnRate = data.weaponInfo.turnRate or 0
	local projSpeed = data.weaponInfo.v or 500
	local trajectoryHeight = data.weaponInfo.trajectoryHeight or 0

	--------------------------------------------------------------------------------
	-- CALIBRATION (aka magic numbers)
	--------------------------------------------------------------------------------
	-- Constant that converts engine wobble units (e.g. 0.006).
	-- Calibrated so the drawing matches observed in-game spread
	local SPREAD_CALIBRATION = 12.0
	-- We are only interested in flight time which increases spread so I scaled it down until it felt right
	local TIME_EXPONENT = 0.20
	-- A multiplier applied to the TurnRate when fighting Wobble.
	-- A value of 2.0 means active guidance is twice as effective at reducing
	-- spread as the raw numbers suggest.
	local GUIDANCE_EFFICIENCY = 2.0
	-- Controls how much height advantage reduces the forward spread.
	-- Higher = height advantage tightens the shape more aggressively.
	local ELEVATION_IMPACT_FACTOR = 8
	--------------------------------------------------------------------------------

	local dist = distance2d(ux, uz, tx, tz)
	local clampedDist = min(dist, range)

	local arcFactor = 1.0 + (trajectoryHeight * 0.5)
	local flightFrames = (clampedDist * arcFactor) / projSpeed
	if flightFrames < 1 then
		flightFrames = 1
	end

	-- Range factor (% of max possible distance) for bias interpolation
	local maxFlightFrames = (range * arcFactor) / projSpeed
	local rangeFactor = maxFlightFrames > 0 and (flightFrames / maxFlightFrames) or 0

	local netWobble = max(0, wobble - (turnRate * GUIDANCE_EFFICIENCY))

	if netWobble <= 0.0001 then
		return 0
	end

	local timeFactor = pow(flightFrames, TIME_EXPONENT)
	local spreadAngle = netWobble * SPREAD_CALIBRATION * timeFactor

	if spreadAngle > 1.2 then
		spreadAngle = 1.2
	end
	if spreadAngle < 0.02 then
		spreadAngle = 0.02
	end

	local spreadRadius = clampedDist * tan(spreadAngle)

	local guidance = wobble > 0 and turnRate / wobble or 0

	-- FORWARD BIAS (Overshoot)
	-- Projectiles go up before turning towards the ground which always makes them overshoot at close distance
	local closeRangeBias = (trajectoryHeight - guidance) * 3.0

	local maxRangeBias = trajectoryHeight * (1.0 - guidance)
	if guidance > 0 then
		maxRangeBias = maxRangeBias * 0.5
	end

	local forwardBias = lerp(closeRangeBias, maxRangeBias, rangeFactor)

	-- If we are above the target, the impact angle is steeper, reducing overshoot.
	if uy > ty then
		local heightDiff = uy - ty
		local slope = heightDiff / max(1, clampedDist)
		local trajectoryDamping = 1.0 + trajectoryHeight
		local elevationCorrection = (slope * ELEVATION_IMPACT_FACTOR) / trajectoryDamping
		forwardBias = max(0, forwardBias - elevationCorrection)
	end

	-- BACKWARD BIAS (Undershoot)
	local backwardBias = ((trajectoryHeight + guidance) * rangeFactor) * 0.5

	local rMax = dist + (spreadRadius * forwardBias)
	local rMin = dist - (spreadRadius * backwardBias)

	if rMin < 50 then
		rMin = 50
	end

	-- Using lower overrangeDistance because projectiles won't reach it most of the time
	-- but ensure it's actually larger than the range
	local overrange = max(data.weaponInfo.overrangeDistance * 0.9, range * 1.05)

	-- If we are aiming past the clamp limit, we scale the overrange accordingly
	-- This keeps the indicator shaped exactly as it is at max range
	if dist > clampedDist then
		overrange = overrange + (dist - clampedDist)
	end

	if rMax > overrange then
		rMax = overrange
	end
	if rMin >= rMax then
		rMin = rMax - 10
	end

	-- 7. Recalculate Draw Angle for overrange
	-- This keeps the indicator shaped exactly as it is at max range
	if dist > clampedDist then
		spreadAngle = atan2(spreadRadius, dist)
	end

	local dx = tx - ux
	local dz = tz - uz
	local aimAngle = atan2(dx, dz)

	local visualSpreadRadius = max(spreadRadius, spreadRadius * forwardBias)
	local minSpreadRadius = max(data.weaponInfo.aoe, 25)
	local spreadAlphaFactor = GetSizeBasedAlpha(visualSpreadRadius, minSpreadRadius)

	DrawScatterShape(data, ux, uz, aimAngle, spreadAngle, rMin, rMax, spreadAlphaFactor)

	return spreadAlphaFactor
end

--------------------------------------------------------------------------------
-- DIRECT
--------------------------------------------------------------------------------
---@param data IndicatorDrawData
local function DrawDirectScatter(data)
	local scatter = data.weaponInfo.scatter
	if scatter < 0.01 then
		return
	end
	local ux, uy, uz = data.source.x, data.source.y, data.source.z
	local unitRadius = spGetUnitRadius(data.unitID)

	local ctx, cty, ctz = GetClampedTarget(data)

	local dx = ctx - ux
	local dy = cty - uy
	local dz = ctz - uz

	local aimDirX, aimDirY, aimDirZ, len = GetNormalizedAndMagnitude(dx, dy, dz)

	if len == 0 or not aimDirX then
		return
	end

	-- We need to ignore the height difference
	local groundVectorMag = sqrt(1 - aimDirY * aimDirY)

	-- do not try to draw indicator when aiming at yourself
	if groundVectorMag == 0 then
		return
	end

	-- Push the start point from the center of the unit to the perimeter
	local edgeOffsetX = (aimDirX / groundVectorMag) * unitRadius
	local edgeOffsetZ = (aimDirZ / groundVectorMag) * unitRadius

	local startSpreadX = -scatter * edgeOffsetZ
	local startSpreadZ = scatter * edgeOffsetX

	local targetSpreadX = -scatter * (dz / groundVectorMag)
	local targetSpreadZ = scatter * (dx / groundVectorMag)

	glColor(Config.Colors.scatter)
	glLineWidth(Config.Render.scatterLineWidthMult / data.distanceFromCamera)

	glBeginEnd(GL_LINES, function()
		glVertex(ux + edgeOffsetX + startSpreadX, uy, uz + edgeOffsetZ + startSpreadZ)
		glVertex(ctx + targetSpreadX, cty, ctz + targetSpreadZ)

		glVertex(ux + edgeOffsetX - startSpreadX, uy, uz + edgeOffsetZ - startSpreadZ)
		glVertex(ctx - targetSpreadX, cty, ctz - targetSpreadZ)
	end)

	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

--------------------------------------------------------------------------------
-- DROPPED
--------------------------------------------------------------------------------
local bombTarget = {}

---@param data IndicatorDrawData
local function DrawDropped(data)
	local weaponInfo = data.weaponInfo

	local ux, uz = data.source.x, data.source.z
	local tx, tz = data.target.x, data.target.z

	local dx = tx - ux
	local dz = tz - uz

	local bx, _, bz = normalize(dx, 0, dz)

	if not bx then
		return
	end

	local ringAlphaMult = weaponInfo.v * weaponInfo.salvoDelay / weaponInfo.aoe
	if ringAlphaMult > 1 then
		ringAlphaMult = 1
	end

	local salvoAnimationSpeed = Config.Animation.salvoSpeed

	for i = 1, weaponInfo.salvoSize do
		local delay = weaponInfo.salvoDelay * (i - (weaponInfo.salvoSize + 1) / 2)
		local dist = weaponInfo.v * delay
		local x = dist * bx + tx
		local z = dist * bz + tz
		local y = spGetGroundHeight(x, z)
		if y < 0 then
			y = 0
		end
		bombTarget.x, bombTarget.y, bombTarget.z = x, y, z
		DrawAoe(data, bombTarget, ringAlphaMult, -salvoAnimationSpeed * i)
	end
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

--------------------------------------------------------------------------------
-- DRAWING DISPATCH
--------------------------------------------------------------------------------
---@param data IndicatorDrawData
local function DrawBallistic(data)
	local scatterAlphaFactor = DrawBallisticScatter(data)
	FadeByScatter(data.colors.base, scatterAlphaFactor)
	DrawAoe(data)
end

---@param data IndicatorDrawData
local function DrawDirect(data)
	DrawAoe(data)
	DrawDirectScatter(data)
end

---@param data IndicatorDrawData
local function DrawWobble(data)
	local scatterAlphaFactor = DrawWobbleScatter(data)
	FadeByScatter(data.colors.base, scatterAlphaFactor)
	DrawAoe(data)
end

---@param data IndicatorDrawData
local function DrawJuno(data)
	if not data.weaponInfo.isMiniJuno then
		-- published by unit_juno_damage.lua
		local areaDenialRadius = Spring.GetGameRulesParam("juno_area_denial_radius") or 450
		QueueBlast(data, data.target, BLAST.juno, areaDenialRadius / data.weaponInfo.aoe)
	else
		DrawAoe(data)
	end
end

local WeaponTypeHandlers = {
	sector = DrawSectorScatter,
	ballistic = DrawBallistic,
	noexplode = DrawNoExplode,
	direct = DrawDirect,
	dropped = DrawDropped,
	wobble = DrawWobble,
	dgun = DrawDGun,
	juno = DrawJuno,
}

-- Drawn from the aiming unit, so never shared between units; all other types draw the same AoE for the same target
local UnitBoundTypes = {
	sector = true,
	noexplode = true,
	dropped = true,
	dgun = true,
}

-- Weapons whose AoE fades out as their scatter grows: these draw the scatter and return that fade
local FadingScatterHandlers = {
	ballistic = DrawBallisticScatter,
	wobble = DrawWobbleScatter,
}

--------------------------------------------------------------------------------
-- ORDER INDICATORS
--------------------------------------------------------------------------------
---@class (private) OrderTarget
---@field x number
---@field z number
---@field weaponInfo WeaponInfo
---@field unitID integer a unit holding the order, the one executing it while active
---@field active boolean
---@field seenCycle integer scan cycle that last found an order at this position
---@field activeCycle integer? scan cycle that last found it as the order being executed
---@field radius number
---@field footprint string
---@field positions table<number, table<number, OrderTarget>>

---@class (private) OrderUnit
---@field unitID integer
---@field attack WeaponInfos?
---@field manual WeaponInfos?

-- Ground footprint of an order by weapon type, keyed like WeaponTypeHandlers. Other
-- types show their area of effect; weapons without one always get the marker.
local OrderFootprints = {
	sector = "sector",
	dgun = "marker",
	noexplode = "marker",
	juno = "marker",
}

-- Cache one position index per distinct footprint, including weapon colour.
local function GetOrderPositions(weaponInfo)
	if not weaponInfo.orderPositions then
		local footprint = OrderFootprints[weaponInfo.type] or "aoe"
		if not weaponInfo.aoe or weaponInfo.aoe < Config.Order.minAoe then
			footprint = "marker"
		end
		local key = footprint
		if footprint ~= "marker" then
			local color = weaponInfo.color or Config.Colors.aoe
			key = table.concat({
				footprint,
				GetBlastStyle(weaponInfo),
				weaponInfo.aoe,
				weaponInfo.ee,
				color[1],
				color[2],
				color[3],
				weaponInfo.waterWeapon and 1 or 0,
			}, ":")
		end
		local positions = State.orderClasses[key] or {}
		State.orderClasses[key] = positions
		weaponInfo.orderPositions = positions
		weaponInfo.orderFootprint = footprint
	end
	return weaponInfo.orderPositions
end

local function GetOrderWeaponInfo(weaponInfos, unitID, tx, tz)
	local weaponInfo = weaponInfos.primary
	if weaponInfos.secondary and weaponInfo.range then
		local ux, uy, uz = spGetUnitPosition(unitID)
		if ux and distance3d(ux, uy, uz, tx, spGetGroundHeight(tx, tz), tz) > weaponInfo.range then
			weaponInfo = weaponInfos.secondary
		end
	end
	return weaponInfo
end

local function AddOrderTarget(weaponInfos, unitID, tx, tz, active)
	local weaponInfo = GetOrderWeaponInfo(weaponInfos, unitID, tx, tz)
	local positions = GetOrderPositions(weaponInfo)
	-- Separate keys keep one-elmo precision on maps too large for a packed float32 index.
	local x, z = floor(tx), floor(tz)
	local column = positions[x]
	local cycle = State.orderScanCycle
	local entry = column and column[z]
	if not entry then
		local targets = State.orderTargets
		if #targets >= Config.Order.maxIndicators then
			return
		end
		column = column or {}
		positions[x] = column
		entry = {
			x = tx,
			z = tz,
			weaponInfo = weaponInfo,
			unitID = unitID,
			active = false,
			seenCycle = cycle,
			positions = positions,
			footprint = weaponInfo.orderFootprint,
			radius = weaponInfo.orderFootprint == "marker" and Config.Order.markerRadius or weaponInfo.aoe,
		}
		column[z] = entry
		targets[#targets + 1] = entry
	end
	entry.seenCycle = cycle
	if active then
		entry.active = true
		entry.activeCycle = cycle
		entry.unitID = unitID
	end
end

---@param orderUnit OrderUnit
---@return integer reads engine and list reads spent on the unit
local function ScanOrderUnit(orderUnit)
	local unitID = orderUnit.unitID
	local queueDepth = Config.Order.queueDepth

	local reads = min(spGetUnitCommandCount(unitID) or 0, queueDepth)
	for c = 1, reads do
		local id, _, _, px, _, pz, radius = spGetUnitCurrentCommand(unitID, c)
		-- Ground clicks may include a fourth parameter with zero radius.
		if pz and (not radius or radius == 0) then
			if id == CMD_ATTACK and orderUnit.attack then
				AddOrderTarget(orderUnit.attack, unitID, px, pz, c == 1)
			elseif (id == CMD_MANUALFIRE or id == CMD_MANUAL_LAUNCH) and orderUnit.manual then
				AddOrderTarget(orderUnit.manual, unitID, px, pz, c == 1)
			end
		end
	end

	local targets = State.groundTargets and State.groundTargets[unitID]
	if targets and orderUnit.attack then
		local active = targets.active
		if active then
			AddOrderTarget(orderUnit.attack, unitID, active[1], active[3], true)
		end
		for _, position in ipairs(targets) do
			AddOrderTarget(orderUnit.attack, unitID, position[1], position[3], false)
		end
		reads = reads + #targets
	end
	return reads + 1
end

local function FinishOrderScanCycle()
	local cycle = State.orderScanCycle
	local targets = State.orderTargets
	local kept = 0
	for i = 1, #targets do
		local entry = targets[i]
		targets[i] = nil
		if entry.seenCycle == cycle then
			entry.active = entry.activeCycle == cycle
			kept = kept + 1
			targets[kept] = entry
		else
			local x = floor(entry.x)
			local column = entry.positions[x]
			column[floor(entry.z)] = nil
			if not next(column) then
				entry.positions[x] = nil
			end
		end
	end
	State.orderScanCycle = cycle + 1
	State.orderScanIndex = 1
	State.orderCatchUp = false
end

---Scans the orders of as many selected units as the read budget allows and
---continues with the next unit on the following call. Targets that a complete
---pass over the selection did not find again are dropped at its end.
local function ScanOrderTargets()
	local orderUnits = State.orderUnits
	local index = State.orderScanIndex
	local budget = Config.Order.readsPerRefresh
	local unit = orderUnits[index]
	while unit and budget > 0 do
		budget = budget - ScanOrderUnit(unit)
		index = index + 1
		unit = orderUnits[index]
	end
	if not unit then
		FinishOrderScanCycle()
	else
		State.orderScanIndex = index
	end
end

---@class (private) GroundTargets
---@field active number[]?
---@field [integer] number[]

-- Each unit costs at least one read. Only request units the next scan can reach.
local function GroundTargetRequest()
	if not State.orderScanPending then
		return
	end
	local units = {}
	local first = State.orderScanIndex
	for i = first, min(#State.orderUnits, first + Config.Order.readsPerRefresh - 1) do
		local unit = State.orderUnits[i]
		if unit and unit.attack then
			units[#units + 1] = unit.unitID
		end
	end
	return units, Config.Order.queueDepth
end

---@param snapshot table<integer, GroundTargets>
local function GroundTargetSnapshot(snapshot)
	State.groundTargets = snapshot
end

---@param entry OrderTarget
local function DrawOrderTarget(entry, showDetails)
	local info = entry.weaponInfo
	local data = State.aimData
	data.weaponInfo = info
	data.unitID = entry.unitID
	local marker = entry.footprint == "marker"
	CopyColor(not marker and info.color or Config.Colors.aoe, data.colors.base)
	if showDetails and entry.active and entry.footprint == "sector" then
		local ux, uy, uz = spGetUnitPosition(entry.unitID)
		if ux then
			local cx, cy, cz = spGetCameraPosition()
			local x, y, z = ProjectImpactToSurface(entry.x, 0, entry.z, info.waterWeapon)
			data.distanceFromCamera = max(distance3d(cx, cy, cz, x, y, z), 1)
			data.source.x, data.source.y, data.source.z = ux, uy, uz
			data.target.x, data.target.y, data.target.z = x, y, z
			CopyColor(info.color or Config.Colors.none, data.colors.fill)
			CopyColor(Config.Colors.scatter, data.colors.scatter)
			DrawSectorScatter(data)
			return
		end
	end

	-- Phase 1 leaves the wave fully faded. Queued orders also omit animated fire and nuclear effects.
	local style, phase = BLAST.outline, 1
	if showDetails and entry.footprint == "aoe" then
		if entry.active then
			style, phase = GetBlastStyle(info), State.orderPulsePhase
		elseif info.ee < 1 then
			style = BLAST.falloff
		end
	end
	local strength = marker and not entry.active and Config.Order.markerQueuedAlpha or 1
	QueueBlast(data, entry, style, info.ee or 0, strength, phase)
end

--------------------------------------------------------------------------------
-- CALLINS
--------------------------------------------------------------------------------
function widget:Initialize()
	-- shader has to be created before setting up unit defs
	napalmShader = LuaShader.CheckShaderUpdates(shaderSourceCache, 0)
	for unitDefID, unitDef in pairs(UnitDefs) do
		SetupUnitDef(unitDefID, unitDef)
	end
	SetupDisplayLists()
	CreateBlastRenderer()
	UpdateScreenScale()
	UpdateSelection()
	widgetHandler:RegisterGlobal("GroundTargetRequest", GroundTargetRequest)
	widgetHandler:RegisterGlobal("GroundTargetSnapshot", GroundTargetSnapshot)

	widgetHandler:RemoveCallIn("DrawInMiniMap") -- only registered while aiming
	WG.attackAoe = {
		-- For PIPs that do not draw other widgets' minimap overlays: x, z, radius and color, nil while nothing is aimed
		GetAimRing = function()
			local ring = State.aimRing
			if State.isAiming and ring.radius > 0 then
				return ring.x, ring.z, ring.radius, ring.color
			end
		end,
	}
end

function widget:ViewResize()
	UpdateScreenScale()
end

function widget:Shutdown()
	widgetHandler:DeregisterGlobal("GroundTargetRequest")
	widgetHandler:DeregisterGlobal("GroundTargetSnapshot")
	WG.attackAoe = nil
	DeleteDisplayLists()
	DeleteBlastRenderer()
	if type(napalmShader) == "table" then
		napalmShader:Finalize()
		napalmShader = nil
	end
end

local function SetAimColors(aimData, weaponInfo)
	local baseColor = weaponInfo.color or Config.Colors.aoe
	local baseFillColor = weaponInfo.color or Config.Colors.none
	local noStockpileColor = Config.Colors.noStockpile
	local scatterColor = Config.Colors.scatter
	if weaponInfo.hasStockpile then
		local alpha = 1 - StockpileStatus.progressBarAlpha
		LerpColor(noStockpileColor, baseColor, alpha, aimData.colors.base)
		LerpColor(noStockpileColor, scatterColor, alpha, aimData.colors.scatter)
		LerpColor(noStockpileColor, baseFillColor, alpha, aimData.colors.fill)
	else
		CopyColor(baseColor, aimData.colors.base)
		CopyColor(baseFillColor, aimData.colors.fill)
		CopyColor(scatterColor, aimData.colors.scatter)
	end
end

local function DrawIndicator(aimData, sharedAoe, isAtCursor)
	local weaponInfo = aimData.weaponInfo
	local weaponType = weaponInfo.type
	local handleWeaponType = WeaponTypeHandlers[weaponType] or DrawAoe
	if not sharedAoe or not isAtCursor or UnitBoundTypes[weaponType] then
		handleWeaponType(aimData)
		return
	end

	local handleScatter = FadingScatterHandlers[weaponType]
	if handleScatter then
		sharedAoe.scatterFade[weaponInfo] = min(sharedAoe.scatterFade[weaponInfo] or 1, handleScatter(aimData))
	elseif not sharedAoe.drawn[weaponInfo] then
		sharedAoe.drawn[weaponInfo] = true
		handleWeaponType(aimData)
	elseif weaponType == "direct" then
		DrawDirectScatter(aimData)
	end
end

-- The AoE of ballistic and wobble weapons, once the scatter fade of all their units is known
local function DrawSharedFadingAoe(sharedAoe, tx, ty, tz, distanceFromCamera)
	local aimData = State.aimData
	aimData.distanceFromCamera = distanceFromCamera
	for weaponInfo, scatterFade in pairs(sharedAoe.scatterFade) do
		aimData.weaponInfo = weaponInfo
		aimData.target.x, aimData.target.z = tx, tz
		aimData.target.y = weaponInfo.waterWeapon and ty or max(ty, 0)
		SetAimColors(aimData, weaponInfo)
		FadeByScatter(aimData.colors.base, scatterFade)
		DrawAoe(aimData)
	end
end

local function ClearSharedAoe(sharedAoe)
	for weaponInfo in pairs(sharedAoe.drawn) do
		sharedAoe.drawn[weaponInfo] = nil
	end
	for weaponInfo in pairs(sharedAoe.scatterFade) do
		sharedAoe.scatterFade[weaponInfo] = nil
	end
end

--------------------------------------------------------------------------------
-- STARBURST TRAJECTORIES
--------------------------------------------------------------------------------
local function QueueTrajectory(prediction, weaponInfo)
	local list = prediction.trajectoryList
	if not list or list == 0 then
		return
	end
	local drawColor = prediction.drawColor or {}
	prediction.drawColor = drawColor
	local emptiness = weaponInfo.hasStockpile and StockpileStatus.progressBarAlpha or 0
	LerpColor(prediction.color, Config.Trajectory.colors.outOfRange, emptiness, drawColor)
	State.trajectoryCount = State.trajectoryCount + 1
	State.trajectories[State.trajectoryCount] = prediction
end

local function DrawTrajectoryPass(edgeColor, extraWidth, pixelScale, elmosPerPixel, cx, cy, cz)
	local config = Config.Trajectory
	local trajectories = State.trajectories
	glLineWidth((config.lineWidth + extraWidth) * pixelScale)
	for i = 1, State.trajectoryCount do
		local prediction = trajectories[i]
		SetGlColor(1, edgeColor or prediction.drawColor)
		glCallList(prediction.trajectoryList)
	end

	glLineWidth((config.ringWidth + extraWidth) * pixelScale)
	local dotScale = (config.dotRadius + extraWidth * 0.5) / config.ringRadius
	local lastX, lastY, lastZ, lastColor
	for i = 1, State.trajectoryCount do
		local prediction = trajectories[i]
		local last = prediction.pathCount
		local x, y, z = prediction.pathX[last], prediction.pathY[last], prediction.pathZ[last]
		-- units with one target share the ring
		if x ~= lastX or y ~= lastY or z ~= lastZ or prediction.color ~= lastColor then
			lastX, lastY, lastZ, lastColor = x, y, z, prediction.color
			local radius = config.ringRadius * pixelScale * elmosPerPixel * distance3d(cx, cy, cz, x, y, z)
			SetGlColor(1, edgeColor or prediction.drawColor)
			glPushMatrix()
			glTranslate(x, y, z)
			glBillboard()
			glRotate(90, 1, 0, 0) -- the lists lie flat on the ground
			glScale(radius, radius, radius)
			glCallList(State.circleList)
			glScale(dotScale, dotScale, dotScale)
			glCallList(State.unitDiskList)
			glPopMatrix()
		end
	end
end

local function DrawTrajectories()
	local _, viewHeight = spGetViewGeometry()
	local pixelScale = max(1, viewHeight / 1440)
	local elmosPerPixel = 2 * tan(rad(spGetCameraFOV()) * 0.5) / viewHeight -- one elmo away from the camera
	local cx, cy, cz = spGetCameraPosition()
	local config = Config.Trajectory

	glDepthTest(false)
	DrawTrajectoryPass(config.colors.edge, 2 * config.edgeWidth, pixelScale, elmosPerPixel, cx, cy, cz)
	DrawTrajectoryPass(nil, 0, pixelScale, elmosPerPixel, cx, cy, cz)
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

local function DrawUnitAoe(
	weaponInfos,
	aimingUnitID,
	tx,
	ty,
	tz,
	targetVelocityX,
	targetVelocityY,
	targetVelocityZ,
	distanceFromCamera,
	drawStockpile,
	sharedAoe
)
	local ux, uy, uz = spGetUnitPosition(aimingUnitID)
	if not ux then
		return
	end

	local weaponInfo = weaponInfos.primary
	local dist = distance3d(ux, uy, uz, tx, ty, tz)
	if weaponInfos.secondary and dist > weaponInfo.range then
		weaponInfo = weaponInfos.secondary
	end
	if
		not weaponInfo.mobile
		and not weaponInfo.isStarburst -- shows its flight path up to where it reaches
		and not spGetUnitWeaponTestRange(aimingUnitID, weaponInfo.weaponNum, tx, ty, tz)
	then
		return
	end

	local aimData = State.aimData
	aimData.weaponInfo = weaponInfo
	aimData.unitID = aimingUnitID
	aimData.distanceFromCamera = distanceFromCamera
	if not weaponInfo.mobile then
		uy = uy + spGetUnitRadius(aimingUnitID)
	end
	aimData.source.x, aimData.source.y, aimData.source.z = ux, uy, uz

	if not weaponInfo.waterWeapon and ty < 0 then
		ty = 0
	end
	local cursorX, cursorZ = tx, tz
	if weaponInfo.isStarburst then
		local inRange
		tx, ty, tz, inRange = GetCachedStarburstTarget(
			weaponInfo,
			aimingUnitID,
			tx,
			ty,
			tz,
			targetVelocityX,
			targetVelocityY,
			targetVelocityZ
		)
		QueueTrajectory(State.starburstPredictions[aimingUnitID], weaponInfo)
		if not inRange and not weaponInfo.mobile then
			return
		end
		tx, ty, tz = ProjectImpactToSurface(tx, ty, tz, weaponInfo.waterWeapon)
	end
	aimData.target.x, aimData.target.y, aimData.target.z = tx, ty, tz
	SetAimColors(aimData, weaponInfo)

	-- Units spread over a formation have a target each: the ring is for the one the stockpile is shown of
	local aimRing = State.aimRing
	if (sharedAoe or drawStockpile) and weaponInfo.aoe > aimRing.radius then
		aimRing.x, aimRing.z, aimRing.radius = tx, tz, weaponInfo.aoe
		CopyColor(aimData.colors.base, aimRing.color)
	end

	DrawIndicator(aimData, sharedAoe, abs(tx - cursorX) < 1 and abs(tz - cursorZ) < 1)

	if drawStockpile and weaponInfo.hasStockpile then
		local numStockpiled, _, buildPercent = spGetUnitStockpile(aimingUnitID)
		if numStockpiled > 0 then
			buildPercent = 1
		end
		DrawStockpileProgress(aimData, buildPercent, weaponInfo.color or Config.Colors.aoe)
	end
end

-- After the units, which would cover the missiles' paths
function widget:DrawWorld()
	if State.trajectoryCount > 0 then
		DrawTrajectories()
	end
end

-- Only registered while aiming
function widget:DrawInMiniMap(sx, sy)
	local ring = State.aimRing
	if ring.radius == 0 then
		return
	end

	local rotation = getCurrentMiniMapRotationOption()
	local alongX, alongZ = ring.x / mapSizeX, ring.z / mapSizeZ
	local x, y
	if rotation == ROTATION.DEG_90 then
		x, y = alongZ, alongX
	elseif rotation == ROTATION.DEG_180 then
		x, y = 1 - alongX, alongZ
	elseif rotation == ROTATION.DEG_270 then
		x, y = 1 - alongZ, 1 - alongX
	else
		x, y = alongX, 1 - alongZ
	end
	-- A PIP of another shape than the map stretches this space, so the ring has a radius for each direction
	local isSideways = rotation == ROTATION.DEG_90 or rotation == ROTATION.DEG_270
	local radiusX = ring.radius * sx / (isSideways and mapSizeZ or mapSizeX)
	local radiusY = ring.radius * sy / (isSideways and mapSizeX or mapSizeZ)
	local minimap = WG.minimap
	local zoom = minimap and minimap.isDrawingInPip and minimap.getZoomLevel() or 1
	local config = Config.MinimapRing
	local enlarge = max(1, config.minRadius / (min(radiusX, radiusY) * zoom))

	local _, viewHeight = spGetViewGeometry()
	glLineWidth(config.lineWidth * max(1, viewHeight / 1440))
	glColor(ring.color[1], ring.color[2], ring.color[3], config.alpha)
	glPushMatrix()
	glTranslate(x * sx, y * sy, 0)
	glScale(radiusX * enlarge, radiusY * enlarge, 1)
	glRotate(90, 1, 0, 0) -- the list lies flat on the ground
	glCallList(State.circleList)
	glPopMatrix()
	glColor(1, 1, 1, 1)
	glLineWidth(1)
end

local function DrawCursorPreview()
	local weaponInfos, aimingUnitID, aimUnits, activeCommand = GetActiveUnitInfo()
	if not weaponInfos then
		ResetPulseAnimation()
		return
	end

	local formationTargets = GetCustomFormationTargets(activeCommand)
	local tx, ty, tz, targetVelocityX, targetVelocityY, targetVelocityZ
	if formationTargets then
		local target = formationTargets[aimingUnitID]
		if not target then
			ResetPulseAnimation()
			return
		end
		tx, ty, tz = target[1], target[2], target[3]
	else
		tx, ty, tz, targetVelocityX, targetVelocityY, targetVelocityZ =
			GetMouseTargetPosition(weaponInfos.primary.type, aimingUnitID)
		if not tx then
			ResetPulseAnimation()
			return
		end
	end

	local cx, cy, cz = spGetCameraPosition()
	local distanceFromCamera = distance3d(cx, cy, cz, tx, ty, tz)
	if Config.General.drawAoeForAllSelectedUnits then
		local sharedAoe = State.sharedAoe
		ClearSharedAoe(sharedAoe)
		for i = 1, #aimUnits do
			local aimUnit = aimUnits[i]
			local target = formationTargets and formationTargets[aimUnit.unitID]
			if target then
				DrawUnitAoe(
					aimUnit.weaponInfos,
					aimUnit.unitID,
					target[1],
					target[2],
					target[3],
					nil,
					nil,
					nil,
					distanceFromCamera,
					aimUnit.unitID == aimingUnitID
				)
			elseif not formationTargets then
				DrawUnitAoe(
					aimUnit.weaponInfos,
					aimUnit.unitID,
					tx,
					ty,
					tz,
					targetVelocityX,
					targetVelocityY,
					targetVelocityZ,
					distanceFromCamera,
					aimUnit.unitID == aimingUnitID,
					sharedAoe
				)
			end
		end
		DrawSharedFadingAoe(sharedAoe, tx, ty, tz, distanceFromCamera)
	else
		DrawUnitAoe(
			weaponInfos,
			aimingUnitID,
			tx,
			ty,
			tz,
			targetVelocityX,
			targetVelocityY,
			targetVelocityZ,
			distanceFromCamera,
			true
		)
	end
end

function widget:DrawWorldPreUnit()
	State.aimRing.radius = 0
	State.trajectoryCount = 0
	blastCount = 0
	DrawCursorPreview()
	local targets = State.orderTargets
	if #targets > 0 and not spIsGUIHidden() then
		local showDetails = #targets <= Config.Order.maxDetailedIndicators
		for i = 1, #targets do
			DrawOrderTarget(targets[i], showDetails)
		end
	end
	DrawBlasts()
end

function widget:SelectionChanged(sel)
	State.selectionChanged = true
end

function widget:Update(dt)
	local orderPhase = State.orderPulsePhase + dt
	State.orderPulsePhase = orderPhase - floor(orderPhase)
	local pulsePhase = State.pulsePhase + dt
	State.pulsePhase = pulsePhase - floor(pulsePhase)

	if State.isMonitoringStockpile then
		if State.isStockpileForManualFire then
			State.manualFireUnitID = GetUnitWithBestStockpile(State.unitsToMonitorStockpile)
		else
			State.attackUnitID = GetUnitWithBestStockpile(State.unitsToMonitorStockpile)
		end
	end

	State.selChangedSec = State.selChangedSec + dt
	if State.selectionChanged and State.selChangedSec > 0.15 then
		State.selChangedSec = 0
		State.selectionChanged = nil
		UpdateSelection()
	end

	-- Allow one update for the unsynced gadget to supply Set Target positions, if any.
	if State.orderScanPending then
		ScanOrderTargets()
		State.groundTargets = nil
		State.orderScanPending = false
	end
	State.orderRefreshSec = State.orderRefreshSec + dt
	if State.orderCatchUp or State.orderRefreshSec >= Config.Order.refreshInterval then
		State.orderRefreshSec = 0
		State.orderScanPending = #State.orderUnits > 0
		if not State.orderScanPending then
			FinishOrderScanCycle()
		end
	end

	local weaponInfos, aimingUnitID = GetActiveUnitInfo()
	local isAiming = weaponInfos ~= nil
	if isAiming ~= State.isAiming then
		State.isAiming = isAiming
		if isAiming then
			widgetHandler:UpdateCallIn("DrawInMiniMap")
		else
			widgetHandler:RemoveCallIn("DrawInMiniMap")
		end
	end
	local weaponInfo = weaponInfos and weaponInfos.primary or nil
	StockpileStatus:Update(dt, aimingUnitID, weaponInfo and weaponInfo.hasStockpile)
end

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Artillery Arc Preview",
		desc = "Dotted shell trajectories for units that can fire both low and high (optionally all artillery).",
		author = "OpenAI + Claude",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- Configurable parts
local SHOW_ARTILLERY = true -- also show arcs for artillery that fires only low or only high
local MIN_ARTILLERY_RANGE = 3000 -- elmos
local MIN_ARTILLERY_FLIGHT = 1.5 -- seconds at full range, flak, gauss and sniper shots are faster

-- Sizes in pixels, scaled up on views taller than 1440
local DOT_SPACING = 7 -- closest spacing, dots are at most twice this apart
local DOT_RADIUS = 1.35
local RING_RADIUS = 4.5
local RING_WIDTH = 1.2
local EDGE_WIDTH = 0.5 -- dark edge that keeps the dots visible on snow and sand
local EDGE_ALPHA = 0.55
local COLOR_CLEAR = "vec4(1.0, 0.33, 0.25, 0.95)"
local COLOR_BLOCKED = "vec4(1.0, 0.72, 0.1, 0.95)"
local COLOR_OUT_OF_RANGE = "vec4(0.72, 0.72, 0.72, 0.8)"

local MAX_POLLS = 8 -- arcs checked per update, larger selections take turns
local MAX_ARCS = 256
local MAX_DOTS = 4096 -- per arc
local BASE_STEP = 2 -- elmos between the finest dots
local REFRESH_FRAMES = 8 -- unchanged arcs still pick up new obstacles, terrain and states
local POSE_FRAMES = 15 -- between measurements of a turret's barrel
local PAUSED_UPDATES = 15 -- between checks while the game frame stands still
local ISSUED_FRAMES = 30 -- how long an order may take to reach the unit
local OBJECT_CLEARANCE = 300 -- elmos above ground where shells can no longer hit units or features
local MAX_SEGMENTS = 160

-- unit_weapon_smart_select_helper decides between low and high once a second, but not shortly before the shot it
-- expects. A turret that is ready sooner still fires in the mode it was in. These follow that gadget.
local SWITCH_FRAMES = 15 -- average wait for the decision
local SWITCH_LOCKED_FRAMES = 60 -- before the expected shot
local MIN_MISFIRE_FRAMES = 210 -- how old the expected shot gets before the gadget updates it
local TURN_SPEED = math.rad(30) / Game.gameSpeed -- of the turrets with two modes
local PITCH_SPEED = math.rad(45) / Game.gameSpeed

local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetGameFrame = Spring.GetGameFrame
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPiecePosDir = Spring.GetUnitPiecePosDir
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitVelocity = Spring.GetUnitVelocity
local spGetUnitWeaponHaveFreeLineOfFire = Spring.GetUnitWeaponHaveFreeLineOfFire
local spGetUnitWeaponState = Spring.GetUnitWeaponState
local spGetUnitWeaponTarget = Spring.GetUnitWeaponTarget
local spGetUnitWeaponTestRange = Spring.GetUnitWeaponTestRange
local spGetUnitWeaponVectors = Spring.GetUnitWeaponVectors
local spTraceRayBetweenPositions = Spring.TraceRayBetweenPositions
local spTraceRayGroundBetweenPositions = Spring.TraceRayGroundBetweenPositions
local spTraceScreenRay = Spring.TraceScreenRay
local spValidUnitID = Spring.ValidUnitID

local mathAbs = math.abs
local mathAtan2 = math.atan2
local mathCeil = math.ceil
local mathFloor = math.floor
local mathLog = math.log
local mathMax = math.max
local mathMin = math.min
local mathSqrt = math.sqrt

local CMD_ATTACK = CMD.ATTACK
local CMD_STOP = CMD.STOP
local CMD_SMART_TOGGLE = GameCMD.SMART_TOGGLE
local CMD_SET_TARGET = GameCMD.UNIT_SET_TARGET
local CMD_SET_TARGET_NO_GROUND = GameCMD.UNIT_SET_TARGET_NO_GROUND
local CMD_CANCEL_TARGET = GameCMD.UNIT_CANCEL_TARGET

local isTargetCommand = {
	[CMD_ATTACK] = true,
	[CMD_SET_TARGET] = true,
	[CMD_SET_TARGET_NO_GROUND] = true,
}

local MODE_HIGH = 1
local MODE_AUTO = 2
local STATE_CLEAR = 0
local STATE_BLOCKED = 1
local STATE_OUT_OF_RANGE = 2
local TARGET_UNIT = 1
local TARGET_GROUND = 2

local FLOATS_PER_ARC = 16
local MAP_GRAVITY = mathAbs(Game.gravity) / Game.gameSpeed ^ 2 -- elmos per frame^2

local pipCursor = VFS.Include("luaui/Include/pip_cursor.lua")

local LuaShader = gl.LuaShader
local arcShader
local arcVBO
local arcVAO

local selected = {} -- unitIDs that show arcs
local arcs = {} -- unitID -> arc state, shown when arc.shown
local cannons = {} -- unitDefID -> usable cannons, or false
local issued = {} -- unitID -> order given by the player that the unit may not have yet
local pollIndex = 0
local maxGroundHeight = 0

local instanceData = {}
local shownArcs = 0
local arcsChanged = false
local longestArc = 0
local boundsMinX, boundsMinY, boundsMinZ = 0, 0, 0
local boundsMaxX, boundsMaxY, boundsMaxZ = 0, 0, 0

--------------------------------------------------------------------------------
-- Weapon data

local isBuildingDef = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	isBuildingDef[unitDefID] = unitDef.isBuilding or unitDef.isFactory
end

local function newCannon(index, weaponDef, mount, static)
	local objects
	if not weaponDef.noFeatureCollide then
		objects = "both"
	elseif not (weaponDef.noFriendlyCollide and weaponDef.noEnemyCollide) then
		objects = "unit"
	end
	-- mobile units turn towards targets outside the weapon's firing angle
	local turnsBody = not static and mount.maxAngleDif > -0.999
	local mainX, mainZ = mount.mainDirX, mount.mainDirZ
	if mathAbs(mainX) + mathAbs(mainZ) < 0.01 then
		mainX, mainZ = 0, 1
	end
	return {
		index = index,
		turnsBody = turnsBody,
		mainAngle = mathAtan2(-mainX, mainZ),
		range = weaponDef.range,
		speed = weaponDef.projectilespeed, -- elmos per frame
		gravity = weaponDef.myGravity ~= 0 and mathAbs(weaponDef.myGravity) or MAP_GRAVITY,
		trajectory = weaponDef.highTrajectory, -- 0 low, 1 high, 2 unit state
		inWater = weaponDef.waterWeapon,
		aimsAtHull = weaponDef.targetBorder > 0.99,
		leadLimit = weaponDef.leadLimit,
		leadBonus = weaponDef.leadBonus,
		splash = weaponDef.damageAreaOfEffect,
		reload = weaponDef.reload * Game.gameSpeed,
		misfireFrames = tonumber(weaponDef.customParams.smart_misfire_frames) or 0,
		hitsGround = not weaponDef.noGroundCollide,
		hitsFriendly = not weaponDef.noFriendlyCollide,
		hitsEnemy = not weaponDef.noEnemyCollide,
		objects = objects,
		muzzlePieces = {},
		poseFrame = 0,
		-- pose of a static turret's barrel, set once measured:
		-- reach (horizontal, longest seen), length (along the barrel), height (of the pivot)
	}
end

-- Whether a weapon lobs shells over a long distance.
local function isArtillery(cannon)
	if cannon.range < MIN_ARTILLERY_RANGE then
		return false
	end
	local angle = 0.5 * math.asin(mathMin(1, cannon.gravity * cannon.range / cannon.speed ^ 2))
	if cannon.trajectory == 1 then
		angle = 0.5 * math.pi - angle
	end
	return cannon.range / (cannon.speed * math.cos(angle)) >= MIN_ARTILLERY_FLIGHT * Game.gameSpeed
end

local function getCannons(unitDefID)
	if not unitDefID then
		return
	end
	local entry = cannons[unitDefID]
	if entry ~= nil then
		return entry
	end
	entry = false
	local unitDef = UnitDefs[unitDefID]
	local low, high, checker, primary
	for index, mount in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[mount.weaponDef]
		if weaponDef.type == "Cannon" and weaponDef.canAttackGround and weaponDef.projectilespeed > 0 then
			local params = weaponDef.customParams
			if params.smart_trajectory_checker then
				checker = index
			elseif not (params.bogus or params.carried_unit or params.speceffect == "sector_fire") then
				-- left out: the dummy weapon of drone carriers, and shells that get spread over a sector
				local cannon = newCannon(index, weaponDef, mount, unitDef.isImmobile)
				if params.smart_priority then
					low = cannon
				elseif params.smart_backup then
					high = cannon
				end
				if not primary or cannon.range > primary.range then
					primary = cannon
				end
			end
		end
	end
	-- units that can fire both low and high have a weapon for each, or the engine's trajectory button
	local canSwitch = (low and high) or (primary and primary.trajectory == 2 and unitDef.highTrajectoryType == 2)
	local isCommander = unitDef.customParams.iscommander or unitDef.customParams.isdecoycommander
	local showArtillery = SHOW_ARTILLERY and primary and not isCommander and isArtillery(primary)
	if canSwitch or showArtillery then
		entry = { low = low or primary, high = high, checker = checker, static = unitDef.isImmobile }
	end
	cannons[unitDefID] = entry
	return entry
end

--------------------------------------------------------------------------------
-- Ballistics, following the engine's CCannon and CWeapon

-- Horizontal speed, vertical speed and flight time (frames) of a shot at an offset, nil when out of reach.
local function launch(flat, dy, speed, gravity, high)
	local speedSq = speed * speed
	local gravityFlat = gravity * flat
	local discriminant = speedSq * speedSq - gravity * (gravityFlat * flat + 2 * dy * speedSq)
	if discriminant < 0 then
		return
	end
	local root = mathSqrt(discriminant)
	local slope
	if high then
		slope = (speedSq + root) / gravityFlat
	else
		slope = (gravityFlat * flat + 2 * dy * speedSq) / (flat * (speedSq + root))
	end
	local horizontal = speed / mathSqrt(1 + slope * slope)
	return horizontal, horizontal * slope, flat / horizontal
end

-- Antiderivative for the arc length, the shader inverts the same function.
local function arcIntegral(horizontal, vertical)
	local ratio = mathAbs(vertical) / horizontal
	local root = mathSqrt(ratio * ratio + 1)
	local integral = 0.5 * horizontal * horizontal * (ratio * root + mathLog(ratio + root))
	return vertical < 0 and -integral or integral
end

local function arcLength(horizontal, vertical, gravity, time)
	return (arcIntegral(horizontal, vertical) - arcIntegral(horizontal, vertical - gravity * time)) / gravity
end

-- The muzzle moves with aiming, recoil and alternating barrels, but the shell leaves from the aimed barrel. Turrets
-- of buildings turn around the unit's center, so their aimed muzzle follows from the barrel's length and height.
-- Also finds the muzzle's piece, which tells where the barrel points now.
local function measurePose(unitID, cannon)
	local muzzleX, muzzleY, muzzleZ = spGetUnitWeaponVectors(unitID, cannon.index)
	local unitX, unitY, unitZ = spGetUnitPosition(unitID)
	if not muzzleX or not unitX then
		return
	end

	local function measure(piece)
		local x, y, z, dirX, dirY, dirZ = spGetUnitPiecePosDir(unitID, piece)
		if not x or mathAbs(x - muzzleX) + mathAbs(y - muzzleY) + mathAbs(z - muzzleZ) > 0.1 then
			return false
		end
		local flatDir = mathSqrt(dirX * dirX + dirZ * dirZ)
		if flatDir > 0.2 * mathAbs(dirY) then
			local offsetX, offsetZ = x - unitX, z - unitZ
			local reach = (offsetX * dirX + offsetZ * dirZ) / flatDir
			local sideways = mathAbs(offsetX * dirZ - offsetZ * dirX) / flatDir
			-- the longest reach is the level, extended barrel
			if reach > 4 and sideways < 0.5 * reach and reach > (cannon.reach or 0) + 0.05 then
				cannon.reach = reach
				cannon.length = reach * mathSqrt(1 + (dirY / flatDir) ^ 2)
				cannon.height = y - unitY - reach * dirY / flatDir
			end
		end
		return true
	end

	local muzzlePieces = cannon.muzzlePieces
	for i = 1, #muzzlePieces do
		if measure(muzzlePieces[i]) then
			return
		end
	end
	for piece = 1, #(Spring.GetUnitPieceList(unitID) or muzzlePieces) do
		if measure(piece) then
			muzzlePieces[#muzzlePieces + 1] = piece
			return
		end
	end
end

local function unitAimPosition(unitID)
	local x, y, z, _, _, _, aimX, aimY, aimZ = spGetUnitPosition(unitID, true, true)
	return aimX or x, aimY or y, aimZ or z
end

-- Where the weapon aims for a target: moving units are led, and hit on the near side of their hull.
local function aimPoint(unitID, cannon, speed, fromX, fromY, fromZ, x, y, z, targetID)
	if targetID then
		local velX, velY, velZ = spGetUnitVelocity(targetID)
		if velX and (velX ~= 0 or velY ~= 0 or velZ ~= 0) then
			local time = mathSqrt((x - fromX) ^ 2 + (y - fromY) ^ 2 + (z - fromZ) ^ 2) / speed
			if cannon.leadLimit >= 0 then
				local limit = cannon.leadLimit + cannon.leadBonus * (Spring.GetUnitExperience(unitID) or 0)
				time = mathMin(time, limit / mathSqrt(velX * velX + velY * velY + velZ * velZ))
			end
			x, y, z = x + velX * time, y + velY * time, z + velZ * time
		end
		if cannon.aimsAtHull then
			local hits = spTraceRayBetweenPositions(fromX, fromY, fromZ, x, y, z, "unit")
			for i = 1, #hits do
				if hits[i][2] == targetID then
					local dx, dy, dz = x - fromX, y - fromY, z - fromZ
					local part = mathMax(0, hits[i][1]) / mathMax(1, mathSqrt(dx * dx + dy * dy + dz * dz))
					x, y, z = fromX + dx * part, fromY + dy * part, fromZ + dz * part
					break
				end
			end
		end
		y = mathMax(y, spGetGroundHeight(x, z) + 2)
	else
		y = mathMax(y, spGetGroundHeight(x, z))
	end
	if not cannon.inWater then
		y = mathMax(y, 0)
	end
	return x, y, z
end

local function stopsShell(cannon, objectID, objectType, shooterID, shooterAllyTeam)
	if objectType == "feature" then
		return true
	end
	-- mobile units will have moved on
	if objectID == shooterID or not isBuildingDef[spGetUnitDefID(objectID)] then
		return false
	end
	if spGetUnitAllyTeam(objectID) == shooterAllyTeam then
		return cannon.hitsFriendly
	end
	return cannon.hitsEnemy
end

-- Follows the shell to the first thing it hits. Returns the time of impact and whether that is the target unit.
local function findImpact(unitID, cannon, x, y, z, velX, velY, velZ, gravity, time, targetID)
	-- whole frames per segment, so the ends are real shell positions and the chord stays within half an elmo
	local step = mathMax(1, mathFloor(mathSqrt(4 / gravity)), mathCeil(time / MAX_SEGMENTS))
	local fineUntil = 0 -- a segment that touches ground is repeated frame by frame, chords clip shallow slopes early
	local allyTeam = spGetUnitAllyTeam(unitID)
	local objects = cannon.objects
	local fromTime, fromX, fromY, fromZ = 0, x, y, z
	local fromGround = mathMax(0, spGetGroundHeight(x, z))
	while fromTime < time do
		local toTime = mathMin(fromTime + (fromTime < fineUntil and 1 or step), time)
		local toX, toZ = x + velX * toTime, z + velZ * toTime
		local toY = y + (velY - 0.5 * gravity * toTime) * toTime
		local lowest = mathMin(fromY, toY)
		local distance
		if cannon.hitsGround and lowest <= maxGroundHeight then
			distance = spTraceRayGroundBetweenPositions(fromX, fromY, fromZ, toX, toY, toZ, not cannon.inWater)
			if distance and distance < 0 then
				distance = nil
			end
		end
		if distance and toTime - fromTime > 1 and fromTime >= fineUntil then
			fineUntil = toTime
		else
			local toGround = mathMax(0, spGetGroundHeight(toX, toZ))
			local hitTarget = false
			if objects and lowest - mathMax(fromGround, toGround) < OBJECT_CLEARANCE then
				local hits = spTraceRayBetweenPositions(fromX, fromY, fromZ, toX, toY, toZ, objects)
				for i = 1, #hits do
					local hit = hits[i]
					if distance and hit[1] > distance then
						break
					end
					local isTarget = hit[2] == targetID and hit[3] == "unit"
					if isTarget or stopsShell(cannon, hit[2], hit[3], unitID, allyTeam) then
						distance = mathMax(0, hit[1])
						hitTarget = isTarget
						break
					end
				end
			end
			if distance then
				local length = mathSqrt((toX - fromX) ^ 2 + (toY - fromY) ^ 2 + (toZ - fromZ) ^ 2)
				local part = length > 0 and mathMin(1, distance / length) or 0
				return fromTime + part * (toTime - fromTime), hitTarget
			end
			fromTime, fromX, fromY, fromZ, fromGround = toTime, toX, toY, toZ, toGround
		end
	end
	return time, targetID ~= nil
end

-- Whether a position is in range, for mobile units after turning towards it.
local function inRange(unitID, cannon, x, y, z)
	if cannon.turnsBody then
		local unitX, _, unitZ = spGetUnitPosition(unitID)
		local dirX, _, dirZ = Spring.GetUnitDirection(unitID)
		if not unitX or not dirX then
			return false
		end
		local distance = mathSqrt((x - unitX) ^ 2 + (z - unitZ) ^ 2)
		local angle = mathAtan2(dirX, dirZ) + cannon.mainAngle
		x, z = unitX + distance * math.sin(angle), unitZ + distance * math.cos(angle)
	end
	return spGetUnitWeaponTestRange(unitID, cannon.index, x, y, z)
end

-- The furthest point towards a position that the weapon can reach, nil when there is none.
local function rangeLimit(unitID, cannon, startX, startZ, x, z)
	local limitX, limitY, limitZ
	local near, far = 0, 1
	for _ = 1, 14 do
		local part = 0.5 * (near + far)
		local testX, testZ = startX + (x - startX) * part, startZ + (z - startZ) * part
		local testY = spGetGroundHeight(testX, testZ)
		if not cannon.inWater then
			testY = mathMax(testY, 0)
		end
		if inRange(unitID, cannon, testX, testY, testZ) then
			near = part
			limitX, limitY, limitZ = testX, testY, testZ
		else
			far = part
		end
	end
	return limitX, limitY, limitZ
end

-- Fills shot with the trajectory of a weapon at a target. Returns false when there is none.
local function solve(shot, unitID, cannon, static, high, targetX, targetY, targetZ, targetID)
	local index = cannon.index
	local gravity = cannon.gravity
	local speed = spGetUnitWeaponState(unitID, index, "projectileSpeed") or cannon.speed
	if speed <= 0 or gravity <= 0 then
		return false
	end

	local startX, startY, startZ
	local posed = static and cannon.reach
	if posed then
		startX, startY, startZ = spGetUnitPosition(unitID)
		startY = startY and startY + cannon.height
	else
		startX, startY, startZ = spGetUnitWeaponVectors(unitID, index)
		startY = startY and mathMax(startY, spGetGroundHeight(startX, startZ) + 2)
	end
	if not startX then
		return false
	end

	local aimX, aimY, aimZ =
		aimPoint(unitID, cannon, speed, startX, startY, startZ, targetX, targetY, targetZ, targetID)
	local reachable
	if targetID and not cannon.turnsBody then
		reachable = spGetUnitWeaponTestRange(unitID, index, targetID)
	else
		reachable = inRange(unitID, cannon, aimX, aimY, aimZ)
	end
	if not reachable then
		aimX, aimY, aimZ = rangeLimit(unitID, cannon, startX, startZ, aimX, aimZ)
		if not aimX then
			return false
		end
		targetID = nil
	elseif targetID then
		reachable = Spring.GetUnitWeaponTestTarget(unitID, index, targetID)
	end
	local dx, dz = aimX - startX, aimZ - startZ
	local flat = mathSqrt(dx * dx + dz * dz)
	if flat < 1 then
		return false
	end
	local dirX, dirZ = dx / flat, dz / flat
	local horizontal, vertical, time = launch(flat, aimY - startY, speed, gravity, high)
	if horizontal and posed and flat > 2 * cannon.length then
		-- the muzzle depends on the launch angle and the other way around
		local pivotX, pivotY, pivotZ, pivotFlat = startX, startY, startZ, flat
		for _ = 1, 3 do
			local reach = cannon.length * horizontal / speed
			startX, startZ = pivotX + dirX * reach, pivotZ + dirZ * reach
			startY = pivotY + cannon.length * vertical / speed
			flat = pivotFlat - reach
			horizontal, vertical, time = launch(flat, aimY - startY, speed, gravity, high)
			if not horizontal then
				break
			end
		end
	end
	if not horizontal then
		return false
	end

	-- The engine adds gravity before it moves the shell, so shells fly slightly below the parabola they are aimed
	-- with and land short of the target.
	local drop = 0.5 * gravity * time
	local descent = mathMax(0.05, mathAbs(vertical - gravity * time) / horizontal)
	vertical = vertical - 0.5 * gravity

	local velX, velZ = dirX * horizontal, dirZ * horizontal
	local impact, hitTarget =
		findImpact(unitID, cannon, startX, startY, startZ, velX, vertical, velZ, gravity, time, targetID)
	local blocked = false
	if not hitTarget then
		local missedBy = (time - impact) * horizontal
		blocked = missedBy > mathMax(cannon.splash, 1.5 * drop / descent) + 8
	end
	-- the engine's own check, which also refuses shots through allies
	local refused
	if targetID then
		refused = spGetUnitWeaponHaveFreeLineOfFire(unitID, index, startX, startY, startZ, targetID) == false
	else
		refused = spGetUnitWeaponHaveFreeLineOfFire(unitID, index, startX, startY, startZ, aimX, aimY, aimZ) == false
	end
	blocked = blocked or refused

	shot.blocked = blocked
	shot.fires = reachable and not refused
	shot[1], shot[2], shot[3], shot[4] = startX, startY, startZ, impact
	shot[5], shot[6], shot[7], shot[8] = velX, vertical, velZ, gravity
	shot[12] = not reachable and STATE_OUT_OF_RANGE or blocked and STATE_BLOCKED or STATE_CLEAR
	shot[16] = arcLength(horizontal, vertical, gravity, impact)
	return true
end

local lowShot, highShot = {}, {}

-- Whether the unit fires this shot, of the mode it is in, before it can switch to the other mode.
local function firesBeforeSwitch(unitID, entry, shot, backupUntil, frame)
	local piece = entry.low.muzzlePieces[1]
	if not piece then
		return false
	end
	local _, _, _, dirX, dirY, dirZ = spGetUnitPiecePosDir(unitID, piece)
	if not dirX then
		return false
	end
	local turn = mathAbs(mathAtan2(dirX, dirZ) - mathAtan2(shot[5], shot[7]))
	turn = mathMin(turn, 2 * math.pi - turn)
	local pitch = mathAbs(
		mathAtan2(dirY, mathSqrt(dirX * dirX + dirZ * dirZ))
			- mathAtan2(shot[6], mathSqrt(shot[5] * shot[5] + shot[7] * shot[7]))
	)
	local low = entry.low
	local loadedFrame = mathMax(
		spGetUnitWeaponState(unitID, low.index, "reloadFrame") or 0,
		spGetUnitWeaponState(unitID, entry.high.index, "reloadFrame") or 0
	)
	local fireFrame = mathMax(loadedFrame, frame + mathMax(turn / TURN_SPEED, pitch / PITCH_SPEED))
	local switchFrame = mathMax(frame, backupUntil or 0) + SWITCH_FRAMES
	if fireFrame <= switchFrame then
		return true
	end
	local expectedFrame = spGetUnitRulesParam(unitID, "smartShotFrame") or 0
	if expectedFrame < switchFrame - mathMax(MIN_MISFIRE_FRAMES, 1.5 * low.reload, low.misfireFrames) then
		expectedFrame = loadedFrame
	end
	local untilShot = expectedFrame - switchFrame
	if untilShot < 0 or untilShot > mathMin(SWITCH_LOCKED_FRAMES, 0.75 * low.reload) then
		return false
	end
	-- the switch now waits until shortly after the expected shot
	return fireFrame <= expectedFrame + 0.25 * low.reload
end

local function solveUnit(unitID, entry, x, y, z, targetID, frame)
	local low, high, static = entry.low, entry.high, entry.static
	if not high then
		local isHigh = low.trajectory == 1
		if low.trajectory == 2 then
			local _, _, _, _, _, _, highState = Spring.GetUnitStates(unitID, false, true)
			isHigh = highState
		end
		return solve(lowShot, unitID, low, static, isHigh, x, y, z, targetID) and lowShot
	end

	local mode = MODE_AUTO
	local descIndex = Spring.FindUnitCmdDesc(unitID, CMD_SMART_TOGGLE)
	if descIndex then
		local desc = Spring.GetUnitCmdDescs(unitID, descIndex, descIndex)
		mode = desc and desc[1] and tonumber(desc[1].params[1]) or MODE_AUTO
	end
	if mode == MODE_HIGH then
		return solve(highShot, unitID, high, static, true, x, y, z, targetID) and highShot
	end
	local shot = solve(lowShot, unitID, low, static, false, x, y, z, targetID) and lowShot
	if mode ~= MODE_AUTO then
		return shot
	end

	-- unit_weapon_smart_select_helper picks the trajectory with a separate weapon
	local clear = shot and not shot.blocked
	if clear and entry.checker then
		if targetID then
			clear = spGetUnitWeaponHaveFreeLineOfFire(unitID, entry.checker, targetID) ~= false
		else
			local groundY = mathMax(y, spGetGroundHeight(x, z), 0)
			clear = spGetUnitWeaponHaveFreeLineOfFire(unitID, entry.checker, nil, nil, nil, x, groundY, z) ~= false
		end
	end
	local backupUntil = spGetUnitRulesParam(unitID, "smartBackupUntil")
	if clear and not backupUntil then
		return shot
	end
	if not solve(highShot, unitID, high, static, true, x, y, z, targetID) then
		return shot
	end
	local wanted = clear and shot or highShot
	local current = backupUntil and highShot or shot
	if
		current
		and current ~= wanted
		and current.fires
		and firesBeforeSwitch(unitID, entry, current, backupUntil, frame)
	then
		return current
	end
	return wanted
end

--------------------------------------------------------------------------------
-- Targets

local function cursorTarget()
	local mouseX, mouseY, _, _, _, offscreen = Spring.GetMouseState()
	if offscreen then
		return
	end
	local pip, pipX, pipY, pipZ = pipCursor.worldPos(mouseX, mouseY)
	if pip then
		local enemyID = pipX and pipCursor.enemyAt(pip, pipX, pipZ)
		if enemyID then
			local x, y, z = unitAimPosition(enemyID)
			return x, y, z, enemyID
		end
		return pipX, pipY, pipZ
	end
	local kind, target = spTraceScreenRay(mouseX, mouseY, false, true)
	if kind == "unit" and WG.attacknoally and Spring.IsUnitAllied(target) then
		kind, target = spTraceScreenRay(mouseX, mouseY, true, true)
	end
	if kind == "unit" then
		local x, y, z = unitAimPosition(target)
		return x, y, z, target
	elseif kind == "feature" then
		-- the order goes to the point under the cursor on the feature
		local _, ground = spTraceScreenRay(mouseX, mouseY, true)
		if ground then
			local camX, camY, camZ = Spring.GetCameraPosition()
			local dx, dy, dz = ground[1] - camX, ground[2] - camY, ground[3] - camZ
			local hits = spTraceRayBetweenPositions(camX, camY, camZ, ground[1], ground[2], ground[3], "feature")
			for i = 1, #hits do
				if hits[i][2] == target then
					local part = hits[i][1] / mathSqrt(dx * dx + dy * dy + dz * dz)
					return camX + dx * part, camY + dy * part, camZ + dz * part
				end
			end
		end
		return spGetFeaturePosition(target)
	elseif kind == "ground" then
		return target[1], target[2], target[3]
	end
end

local function unitTarget(unitID)
	if not unitID or not spValidUnitID(unitID) then
		return
	end
	local x, y, z = unitAimPosition(unitID)
	return x, y, z, unitID
end

local function orderTarget(order)
	if order.c then
		return order.a, order.b, order.c
	end
	return unitTarget(order.a)
end

local function weaponTarget(unitID, cannon)
	local kind, isUserTarget, target = spGetUnitWeaponTarget(unitID, cannon.index)
	if not isUserTarget then
		return
	end
	if kind == TARGET_GROUND then
		return target[1], target[2], target[3]
	elseif kind == TARGET_UNIT then
		return unitTarget(target)
	end
end

local function assignedTarget(unitID, entry, frame)
	local hasSetTarget = spGetUnitRulesParam(unitID, "hasPriorityTarget") == 1

	-- a new order goes first, until it arrives the unit still has its previous target
	local order = issued[unitID]
	if order and frame - order.frame > ISSUED_FRAMES and (order.command == CMD_ATTACK or not hasSetTarget) then
		order = nil
		issued[unitID] = nil
	end
	if order and frame - order.frame <= ISSUED_FRAMES then
		return orderTarget(order)
	end

	local x, y, z, targetID
	if hasSetTarget then
		x, y, z, targetID = unitTarget(spGetUnitRulesParam(unitID, "unitTargetID"))
	end
	if not x then
		x, y, z, targetID = weaponTarget(unitID, entry.low)
	end
	if not x and entry.high then
		x, y, z, targetID = weaponTarget(unitID, entry.high)
	end
	if x then
		return x, y, z, targetID
	end

	local command, _, _, a, b, c = Spring.GetUnitCurrentCommand(unitID)
	if command == CMD_ATTACK then
		if c then
			return a, b, c
		end
		return unitTarget(a)
	end
	-- a set target outside the range is not in the weapons
	if order then
		return orderTarget(order)
	end
end

--------------------------------------------------------------------------------
-- Arc states

local function copyVelocity(arc, offset, unitID)
	local x, y, z
	if unitID then
		x, y, z = spGetUnitVelocity(unitID)
	end
	arc[offset + 1], arc[offset + 2], arc[offset + 3] = x or 0, y or 0, z or 0
end

local function pollUnit(unitID, frame, aiming, x, y, z, targetID)
	local arc = arcs[unitID]
	-- an assigned target only moves with the simulation, while paused only new orders change it
	if not aiming and arc.frame == frame and not arc.aiming and arc.skipped < PAUSED_UPDATES then
		arc.skipped = arc.skipped + 1
		return
	end
	arc.skipped = 0
	arc.frame = frame
	arc.aiming = aiming

	local entry = arc.entry
	if not aiming then
		x, y, z, targetID = assignedTarget(unitID, entry, frame)
	end
	if not x then
		if arc.shown then
			arc.shown = false
			arcsChanged = true
		end
		arc.x = nil
		return
	end

	local low, high = entry.low, entry.high
	if (entry.static or high) and frame >= low.poseFrame then
		low.poseFrame = frame + POSE_FRAMES
		measurePose(unitID, low)
		if high then
			measurePose(unitID, high)
		end
	end
	local muzzleX, muzzleY, muzzleZ
	if entry.static and low.reach then
		muzzleX, muzzleY, muzzleZ = low.reach, low.length, low.height
	else
		muzzleX, muzzleY, muzzleZ = spGetUnitWeaponVectors(unitID, low.index)
	end
	if
		arc.x == x
		and arc.y == y
		and arc.z == z
		and arc.targetID == targetID
		and arc.muzzleX == muzzleX
		and arc.muzzleY == muzzleY
		and arc.muzzleZ == muzzleZ
		and frame < arc.refreshFrame
	then
		return
	end
	arc.x, arc.y, arc.z, arc.targetID = x, y, z, targetID
	arc.muzzleX, arc.muzzleY, arc.muzzleZ = muzzleX, muzzleY, muzzleZ
	arc.refreshFrame = frame + REFRESH_FRAMES

	local shot = solveUnit(unitID, entry, x, y, z, targetID, frame)
	arc.shown = shot and true or false
	if shot then
		for i = 1, FLOATS_PER_ARC do
			arc[i] = shot[i]
		end
		copyVelocity(arc, 8, not entry.static and unitID)
		copyVelocity(arc, 12, shot[12] ~= STATE_OUT_OF_RANGE and targetID)
	end
	arcsChanged = true
end

local function refreshSelection(selection)
	local previous = arcs
	selected = {}
	arcs = {}
	for i = 1, #selection do
		local unitID = selection[i]
		local entry = getCannons(spGetUnitDefID(unitID))
		if entry then
			selected[#selected + 1] = unitID
			arcs[unitID] = previous[unitID] or { entry = entry, refreshFrame = 0 }
			if #selected == MAX_ARCS then
				break
			end
		end
	end
	pollIndex = 0
	arcsChanged = true
	if selected[1] then
		widgetHandler:UpdateCallIn("Update")
		widgetHandler:UpdateCallIn("DrawScreenEffects")
	else
		shownArcs = 0
		widgetHandler:RemoveCallIn("Update")
		widgetHandler:RemoveCallIn("DrawScreenEffects")
	end
end

-- only registered while such a unit is selected
function widget:Update()
	local count = #selected
	local frame = spGetGameFrame()
	local _, command = Spring.GetActiveCommand()
	local aiming = command and isTargetCommand[command] or false
	local x, y, z, targetID
	if aiming then
		x, y, z, targetID = cursorTarget()
	end
	local _, _, _, currentMaxHeight = Spring.GetGroundExtremes()
	maxGroundHeight = mathMax(0, currentMaxHeight)
	for _ = 1, mathMin(count, MAX_POLLS) do
		pollIndex = pollIndex % count + 1
		pollUnit(selected[pollIndex], frame, aiming, x, y, z, targetID)
	end
end

function widget:SelectionChanged(selection)
	refreshSelection(selection)
end

function widget:CommandNotify(command, params, options)
	local order
	if isTargetCommand[command] and (#params == 1 or #params == 3) then
		order = { command = command, a = params[1], b = params[2], c = params[3], frame = spGetGameFrame() }
	end
	if options.shift then
		return false
	end
	local clearsTarget = command == CMD_STOP or command == CMD_CANCEL_TARGET
	for i = 1, #selected do
		local unitID = selected[i]
		local previous = issued[unitID]
		-- other orders replace an attack, but not a set target
		if clearsTarget or isTargetCommand[command] or (previous and previous.command == CMD_ATTACK) then
			issued[unitID] = order
		end
		arcs[unitID].frame = nil -- also show orders given while paused
	end
	return false
end

function widget:UnitDestroyed(unitID)
	issued[unitID] = nil
end

function widget:TextCommand(command)
	if command ~= "artilleryarc" and command ~= "gauntletarc" then
		return
	end
	local details = {}
	for i = 1, mathMin(4, #selected) do
		local unitDef = UnitDefs[spGetUnitDefID(selected[i])]
		details[i] = unitDef and unitDef.name or "?"
	end
	Spring.Echo(
		string.format(
			"Artillery Arc Preview: %d unit(s) selected (%s), drawing %d arc(s).",
			#selected,
			table.concat(details, ", "),
			shownArcs
		)
	)
	return true
end

--------------------------------------------------------------------------------
-- Drawing
-- Every arc is an instance, its dots and ring are quads placed by the vertex shader. Dots sit at fixed lengths along
-- the arc, so they do not slide when the camera moves. Zooming out fades every other dot out.

local vertexSource = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout(location = 0) in vec4 startImpact; // muzzle position, time of impact
layout(location = 1) in vec4 launchGravity; // velocity, gravity
layout(location = 2) in vec4 shooterState; // velocity of the shooter, 0 clear, 1 blocked, 2 out of range
layout(location = 3) in vec4 targetLength; // velocity of the target, length of the arc

uniform float dotStep = 1.0; // in BASE_STEPs
uniform float pixelScale = 1.0;

flat out vec4 v_color;
flat out vec3 v_centerRadius;
flat out float v_isRing;

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

const vec2 CORNERS[6] = vec2[6](
	vec2(-1, -1), vec2(1, -1), vec2(1, 1), vec2(-1, -1), vec2(1, 1), vec2(-1, 1));

float arcIntegral(float horizontal, float vertical) {
	float ratio = abs(vertical) / horizontal;
	float root = sqrt(ratio * ratio + 1.0);
	return sign(vertical) * 0.5 * horizontal * horizontal * (ratio * root + log(ratio + root));
}

// Vertical speed at a length along the arc. The first guess overshoots, from there Newton's method only gets closer.
float verticalSpeedAt(float horizontal, float len) {
	float goal = arcIntegral(horizontal, launchGravity.y) - launchGravity.w * len;
	float vertical = sign(goal) * min(sqrt(2.0 * abs(goal)), abs(goal) / horizontal);
	for (int i = 0; i < 4; ++i) {
		vertical -= (arcIntegral(horizontal, vertical) - goal) / sqrt(horizontal * horizontal + vertical * vertical);
	}
	return vertical;
}

vec4 clipPosition(float time) {
	vec3 position = startImpact.xyz + launchGravity.xyz * time;
	position.y -= 0.5 * launchGravity.w * time * time;
	// units are drawn between their last two positions
	float behind = timeInfo.w - 1.0;
	position += mix(shooterState.xyz, targetLength.xyz, time / max(startImpact.w, 0.001)) * behind;
	return cameraViewProj * vec4(position, 1.0);
}

vec2 toPixels(vec4 clip) {
	return (clip.xy / clip.w * 0.5 + 0.5) * viewGeometry.xy;
}

void main() {
	gl_Position = vec4(2.0, 2.0, 2.0, 1.0); // outside the view
	v_color = shooterState.w > 1.5 ? COLOR_OUT_OF_RANGE : shooterState.w > 0.5 ? COLOR_BLOCKED : COLOR_CLEAR;
	v_centerRadius = vec3(0.0);
	v_isRing = 0.0;

	int dotIndex = gl_VertexID / 6 - 1; // the first quad is the ring
	vec4 impactClip = clipPosition(startImpact.w);
	vec4 clip = impactClip;
	float radius = DOT_RADIUS * pixelScale;

	if (dotIndex < 0) {
		v_isRing = 1.0;
		radius = (RING_RADIUS + 0.5 * RING_WIDTH) * pixelScale;
		if (clip.w <= 0.0) return;
	} else {
		int baseIndex = dotIndex * int(dotStep + 0.5);
		float len = float(baseIndex) * BASE_STEP;
		if (len > targetLength.w) return;

		float horizontal = max(length(launchGravity.xz), 0.001);
		float vertical = verticalSpeedAt(horizontal, len);
		clip = clipPosition((launchGravity.y - vertical) / launchGravity.w);
		if (clip.w <= 0.0) return;

		// Pixels between the finest dots here, and from that how many times this dot's spacing has to double.
		vec3 tangent = normalize(vec3(launchGravity.x, vertical, launchGravity.z));
		vec4 clipTangent = cameraViewProj * vec4(tangent, 0.0);
		vec2 pixelTangent = (clipTangent.xy * clip.w - clip.xy * clipTangent.w) / (clip.w * clip.w);
		float finestSpacing = length(pixelTangent * 0.5 * viewGeometry.xy) * BASE_STEP;
		float wantedLevel = log2(DOT_SPACING * pixelScale / max(finestSpacing, 0.0001));
		float level = baseIndex == 0 ? 31.0 : float(findLSB(baseIndex));
		float visible = smoothstep(0.0, 1.0, level - wantedLevel + 1.0);

		// keep the ring clear
		if (impactClip.w > 0.0) {
			float gap = distance(toPixels(clip), toPixels(impactClip)) / pixelScale;
			visible *= smoothstep(RING_RADIUS + 1.0, RING_RADIUS + 5.0, gap);
		}
		if (visible <= 0.0) return;
		v_color.a *= visible;
	}

	vec2 center = toPixels(clip);
	vec2 corner = center + CORNERS[gl_VertexID % 6] * (radius + EDGE_WIDTH * pixelScale + 1.0);
	v_centerRadius = vec3(center + viewGeometry.zw, radius);
	gl_Position = vec4(corner / viewGeometry.xy * 2.0 - 1.0, 0.5, 1.0);
}
]]

local fragmentSource = [[
#version 420

uniform float pixelScale = 1.0;

flat in vec4 v_color;
flat in vec3 v_centerRadius;
flat in float v_isRing;

out vec4 fragColor;

//__DEFINES__

void main() {
	// distance outside the drawn shape, in pixels
	float fromCenter = distance(gl_FragCoord.xy, v_centerRadius.xy);
	float outside = fromCenter - DOT_RADIUS * pixelScale;
	if (v_isRing > 0.5) {
		outside = min(outside, abs(fromCenter - RING_RADIUS * pixelScale) - 0.5 * RING_WIDTH * pixelScale);
	}
	float coverage = clamp(0.5 - outside, 0.0, 1.0);
	float edge = clamp(0.5 - outside + EDGE_WIDTH * pixelScale, 0.0, 1.0) * EDGE_ALPHA;
	float alpha = mix(edge, 1.0, coverage);
	fragColor = vec4(v_color.rgb * coverage / max(alpha, 0.001), v_color.a * alpha);
}
]]

local function createRenderer()
	local defines = LuaShader.CreateShaderDefinesString({
		DOT_SPACING = string.format("%.3f", DOT_SPACING),
		DOT_RADIUS = string.format("%.3f", DOT_RADIUS),
		RING_RADIUS = string.format("%.3f", RING_RADIUS),
		RING_WIDTH = string.format("%.3f", RING_WIDTH),
		BASE_STEP = string.format("%.3f", BASE_STEP),
		EDGE_WIDTH = string.format("%.3f", EDGE_WIDTH),
		EDGE_ALPHA = string.format("%.3f", EDGE_ALPHA),
		COLOR_CLEAR = COLOR_CLEAR,
		COLOR_BLOCKED = COLOR_BLOCKED,
		COLOR_OUT_OF_RANGE = COLOR_OUT_OF_RANGE,
	})
	local function assemble(source)
		local parts = {
			["//__ENGINEUNIFORMBUFFERDEFS__"] = LuaShader.GetEngineUniformBufferDefs(),
			["//__DEFINES__"] = defines,
		}
		return (source:gsub("//__%u+__", parts))
	end
	arcShader = LuaShader({
		vertex = assemble(vertexSource),
		fragment = assemble(fragmentSource),
		uniformFloat = { dotStep = 1, pixelScale = 1 },
	}, "Artillery Arc Preview")
	if not arcShader:Initialize() then
		return false
	end

	arcVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	arcVAO = gl.GetVAO()
	if not arcVBO or not arcVAO then
		return false
	end
	arcVBO:Define(MAX_ARCS, {
		{ id = 0, name = "startImpact", size = 4 },
		{ id = 1, name = "launchGravity", size = 4 },
		{ id = 2, name = "shooterState", size = 4 },
		{ id = 3, name = "targetLength", size = 4 },
	})
	arcVAO:AttachInstanceBuffer(arcVBO)
	return true
end

local function uploadArcs()
	arcsChanged = false
	shownArcs = 0
	longestArc = 0
	boundsMinX, boundsMinY, boundsMinZ = math.huge, math.huge, math.huge
	boundsMaxX, boundsMaxY, boundsMaxZ = -math.huge, -math.huge, -math.huge
	local size = 0
	for i = 1, #selected do
		local arc = arcs[selected[i]]
		if arc.shown then
			for j = 1, FLOATS_PER_ARC do
				instanceData[size + j] = arc[j]
			end
			size = size + FLOATS_PER_ARC
			shownArcs = shownArcs + 1
			longestArc = mathMax(longestArc, arc[16])

			local x, y, z, time, vertical, gravity = arc[1], arc[2], arc[3], arc[4], arc[6], arc[8]
			local endX, endZ = x + arc[5] * time, z + arc[7] * time
			local endY = y + (vertical - 0.5 * gravity * time) * time
			local topTime = mathMin(time, mathMax(0, vertical / gravity))
			local topY = y + (vertical - 0.5 * gravity * topTime) * topTime
			boundsMinX, boundsMaxX = mathMin(boundsMinX, x, endX), mathMax(boundsMaxX, x, endX)
			boundsMinY, boundsMaxY = mathMin(boundsMinY, y, endY), mathMax(boundsMaxY, topY)
			boundsMinZ, boundsMaxZ = mathMin(boundsMinZ, z, endZ), mathMax(boundsMaxZ, z, endZ)
		end
	end
	if shownArcs > 0 then
		arcVBO:Upload(instanceData, nil, 0, 1, size)
	end
end

-- The coarsest step that still has every dot the shader can show, from the nearest an arc can be to the camera.
local function getDotStep(viewHeight, pixelScale)
	local camX, camY, camZ = Spring.GetCameraPosition()
	local dx = mathMax(0, boundsMinX - camX, camX - boundsMaxX)
	local dy = mathMax(0, boundsMinY - camY, camY - boundsMaxY)
	local dz = mathMax(0, boundsMinZ - camZ, camZ - boundsMaxZ)
	local distance = mathMax(50, mathSqrt(dx * dx + dy * dy + dz * dz))
	local tangent = math.tan(math.rad((Spring.GetCameraFOV())) * 0.5)
	-- off-center lines are magnified, by at most about 2 at the corners of a wide view
	local pixelsPerElmo = 2 * viewHeight / (2 * tangent * distance)
	local wantedStep = DOT_SPACING * pixelScale / pixelsPerElmo
	local step = 1
	while step * 2 * BASE_STEP <= wantedStep or longestArc / (step * BASE_STEP) > MAX_DOTS do
		step = step * 2
	end
	return step
end

-- only registered while such a unit is selected
function widget:DrawScreenEffects(viewWidth, viewHeight)
	if arcsChanged then
		uploadArcs()
	end
	if shownArcs == 0 or Spring.IsGUIHidden() then
		return
	end
	local pixelScale = mathMax(1, viewHeight / 1440)
	local dotStep = getDotStep(viewHeight, pixelScale)
	local dots = mathFloor(longestArc / (dotStep * BASE_STEP)) + 1

	gl.DepthTest(false)
	gl.Culling(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	arcShader:Activate()
	arcShader:SetUniform("dotStep", dotStep)
	arcShader:SetUniform("pixelScale", pixelScale)
	arcVAO:DrawArrays(GL.TRIANGLES, 6 * (dots + 1), 0, shownArcs)
	arcShader:Deactivate()
end

function widget:Initialize()
	if not createRenderer() then
		Spring.Echo("Artillery Arc Preview: shaders or buffers are not available, removing the widget")
		widgetHandler:RemoveWidget()
		return
	end
	refreshSelection(Spring.GetSelectedUnits())
end

function widget:Shutdown()
	if arcShader then
		arcShader:Finalize()
	end
	if arcVBO then
		arcVBO:Delete()
	end
	if arcVAO then
		arcVAO:Delete()
	end
end

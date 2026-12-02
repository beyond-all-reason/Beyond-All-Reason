local base = piece("base")
local head = piece("head")
local ringFlare = piece("toroidFireFlare")
local sweepRay = piece("sweepingray")
local rings = { piece("torus1"), piece("torus2"), piece("torus3") }

include("dmg_smoke.lua")

local abs, asin, atan2, cos, sin, sqrt = math.abs, math.asin, math.atan2, math.cos, math.sin, math.sqrt
local clamp, clampRadians, max, min, pi, rad, random =
	math.clamp, math.clampRadians, math.max, math.min, math.pi, math.rad, math.random
local GetGameFrame = Spring.GetGameFrame

local unitDef = UnitDefs[unitDefID]
local FRAMES_PER_SECOND = Game.gameSpeed
local FRAME_TIME = 1000 / FRAMES_PER_SECOND
local BUILD_CHECK_TIME = 250

local WEAPON_TARGETING = 1
local WEAPON_RINGS = 2
local FIRST_LASER = 3
local FIRST_CANNON = 5

local HEAD_SPEED = rad(40)
local ARM_PITCH_SPEED = rad(60)
local ARM_SWING_SPEED = rad(60)
local ARM_PITCH_LIMIT = rad(90)
local ARM_SWING_LIMIT = rad(35)
local HINGE_TILT = rad(25)
local FIRE_ANGLE = rad(8)
local RESTORE_FRAMES = 4 * FRAMES_PER_SECOND
local LASER_KEEPS_ARM_FRAMES = 2 * tonumber(unitDef.customParams.reaimtime)
local LASER_WARMUP_FRAMES = 2 * FRAMES_PER_SECOND

local CANNON_RELOAD_FRAMES = WeaponDefs[unitDef.weapons[FIRST_CANNON].weaponDef].reload * FRAMES_PER_SECOND
local CANNON_SKIP_TURN_FRAMES = FRAMES_PER_SECOND
local CANNON_RECOIL = 13
local CANNON_RECOIL_SPEED = 150
local FIRING_PIN_TRAVEL = 13
local FIRING_PIN_SPEED = 260
local CANNON_RETURN_SPEED = 13
local CANNON_HOLD_TIME = 150

local RING_HEATUP_FRAMES = 2 * FRAMES_PER_SECOND
local RING_HEATUP_SOUND = "starfallchargup"
local RING_FIRE_FRAMES = 6 * FRAMES_PER_SECOND
local RING_RELOAD_FRAMES = 4 * FRAMES_PER_SECOND
local RING_CYCLE_FRAMES = RING_FIRE_FRAMES + RING_RELOAD_FRAMES
local RING_CALM_FRAMES = 1.5 * FRAMES_PER_SECOND
local SWEEP_AFTER_SHOT_FRAMES = 2.5 * FRAMES_PER_SECOND

local RING_IDLE, RING_TARGETING, RING_FIRING = 1, 2, 3
local RING_SPIN_AXES = { y_axis, x_axis, z_axis }
local RING_SPIN_ACCELERATION = rad(200)
local RING_WOBBLERS = { { ring = 2, axis = z_axis }, { ring = 3, axis = x_axis } }
local RING_WOBBLE_CHANCE = 0.5
local RING_WOBBLE_SPEED = rad(60)
local RING_COLLAPSE = { size = 0.2, speed = 6, holdTime = { 60, 150 }, recoverSpeed = 4, restTime = { 100, 300 } }
local RING_STATES = {
	[RING_IDLE] = {
		spin = { rad(80), rad(60), rad(40) },
		minSize = 0.72,
		resizeSpeed = 0.6,
		resizeSpeedSpread = 1,
		resizeTime = { 200, 900 },
		collapseChance = 0,
		shove = 2.75,
		shoveSpeed = 15,
		shoveSpeedSpread = 25,
		shoveTime = { 120, 500 },
		wobble = rad(8),
	},
	[RING_TARGETING] = {
		spin = { rad(180), rad(120), rad(90) },
		minSize = 0.3,
		resizeSpeed = 1.5,
		resizeSpeedSpread = 2.5,
		resizeTime = { 80, 400 },
		collapseChance = 0.25,
		shove = 4.4,
		shoveSpeed = 15,
		shoveSpeedSpread = 25,
		shoveTime = { 120, 500 },
		wobble = rad(18),
	},
	[RING_FIRING] = {
		spin = { rad(40), rad(30), rad(20) },
		minSize = 0.9,
		resizeSpeed = 3,
		resizeSpeedSpread = 3,
		resizeTime = { 100, 250 },
		collapseChance = 0,
		shove = 3.3,
		shoveSpeed = 40,
		shoveSpeedSpread = 30,
		shoveTime = { 40, 140 },
		wobble = 0,
	},
}

local UNARMED_TARGET_VALUE = 50
local RADAR_TARGET_VALUE = 1000
local RADAR_TARGET_HEALTH = 10000
local CURRENT_TARGET_WEIGHT = 1e-12
local TARGET_TYPE_UNIT = 1

local SHOCK_RADIUS = 600
local SHOCK_PUSH = 17.5
local SHOCK_LIFT = 0.12
local SHOCK_FULL_PUSH_COST = 300
local SHOCK_MIN_PUSH_SHARE = 0.5
local SHOCK_CROWD = 6
local SHOCK_CROWD_RANGE = 350
local SHOCK_COOLDOWN_FRAMES = 15 * FRAMES_PER_SECOND
local SHOCK_CHECK_TIME = 1000
local SHOCK_SOUND = "xplolrg2"
local SHOCK_RIPPLE = 1
local GAIA_TEAM = Spring.GetGaiaTeamID()
-- effect configs are keyed by the base unit, which a scavenger copy names in fromunit
local baseUnitName = unitDef.customParams.fromunit
local RIPPLE_DEF_ID = baseUnitName and UnitDefNames[baseUnitName].id or unitDefID

local WRECK, HEAP, NO_WRECK = 1, 2, 3
local HEAP_SEVERITY = 0.25
local NO_WRECK_SEVERITY = 0.5

local HINGE_SIN = sin(HINGE_TILT)
local HINGE_COS = cos(HINGE_TILT)
local SIN_SWING_LIMIT = sin(ARM_SWING_LIMIT)
local REACH_SLACK = sin(FIRE_ANGLE)

local headYaw = 0
local headGoal = 0
local ringMode = RING_IDLE
local ringAimFrame = -RESTORE_FRAMES
local ringShotFrame = -RESTORE_FRAMES
local ringHeatStart = 0
local ringWindowStart = -RING_CYCLE_FRAMES
local ringPitch = 0
local ringPitchGoal = 0
local laserAimFrame = -RESTORE_FRAMES
local laserWarmupStart = 0
local cannonReadyFrame = 0
local cannonShotFrame = -RESTORE_FRAMES
local stunned = false
local controllerRunning = false
local targetWeights = {}
local lockedTargetWeights = {}
local pushShares = {}
local lockFrame, lockedTargetID = -1, nil

local function NewArm(index, side, hingeX)
	return {
		index = index,
		plate = piece(side .. "plate"),
		gun = piece(side .. "armgun"),
		cannon = piece(side .. "cannon"),
		firingPin = piece(side .. "FiringPin"),
		laserFlare = piece(side .. "lasergunflare"),
		cannonFlare = piece(side .. "RiotFlare"),
		cooling = { piece(side .. "cooling1"), piece(side .. "cooling2") },
		hingeX = hingeX,
		heading = 0,
		pitch = 0,
		aimFrame = -RESTORE_FRAMES,
		laserFrame = -RESTORE_FRAMES,
		swing = 0,
		platePitch = 0,
		gunAngles = { 0, 0, 0 },
	}
end

local arms = { NewArm(1, "l", -HINGE_SIN), NewArm(2, "r", HINGE_SIN) }
local cannonNextArm = arms[1]
local CANNON_SHOT_GAP = CANNON_RELOAD_FRAMES / #arms

local function ArmOf(weaponNum)
	return arms[(weaponNum - FIRST_LASER) % #arms + 1]
end

local function StepToward(current, goal, step)
	local delta = goal - current
	if delta > step then
		return current + step
	elseif delta < -step then
		return current - step
	end
	return goal
end

local function SolveArm(arm, yaw, pitch)
	local sinSwingWanted = sin(clamp(yaw, -pi / 2, pi / 2)) * cos(pitch) / HINGE_COS
	local sinSwing = clamp(sinSwingWanted, -SIN_SWING_LIMIT, SIN_SWING_LIMIT)
	local lift = -arm.hingeX * sinSwing
	local forward = sqrt(1 - sinSwing * sinSwing)
	local platePitch = asin(clamp(sin(pitch) / sqrt(lift * lift + forward * forward), -1, 1)) - atan2(lift, forward)
	local reachable = abs(yaw) < pi / 2 and abs(sinSwingWanted - sinSwing) < REACH_SLACK
	return asin(sinSwing), clamp(platePitch, -ARM_PITCH_LIMIT, ARM_PITCH_LIMIT), reachable
end

-- the engine composes a piece's three angles as Ry * Rx * Rz
local function HingeAngles(arm, swing)
	local halfSin, halfCos = sin(swing * 0.5), cos(swing * 0.5)
	local axisX, axisY = arm.hingeX * halfSin, HINGE_COS * halfSin
	local angleX = asin(clamp(2 * halfCos * axisX, -1, 1))
	local angleY = atan2(2 * halfCos * axisY, halfCos * halfCos - axisX * axisX - axisY * axisY)
	local angleZ = atan2(2 * axisX * axisY, halfCos * halfCos - axisX * axisX + axisY * axisY)
	return angleX, angleY, angleZ
end

local function ArmPointsAt(arm, heading, pitch)
	local swing, platePitch, reachable = SolveArm(arm, clampRadians(heading - headYaw), pitch)
	return reachable and abs(swing - arm.swing) <= FIRE_ANGLE and abs(platePitch - arm.platePitch) <= FIRE_ANGLE
end

local function RingBlocked(frame)
	if frame - ringHeatStart < RING_HEATUP_FRAMES then
		return true
	end
	local sinceWindowStart = frame - ringWindowStart
	return sinceWindowStart >= RING_FIRE_FRAMES and sinceWindowStart < RING_CYCLE_FRAMES
end

local function TurnIfChanged(pieceID, axis, angle, previous, speed)
	if angle ~= previous then
		Turn(pieceID, axis, angle, speed)
	end
end

local function SetRingMode(mode)
	ringMode = mode
	local spin = RING_STATES[mode].spin
	for i = 1, #rings do
		Spin(rings[i], RING_SPIN_AXES[i], spin[i], RING_SPIN_ACCELERATION)
	end
end

local function ScaleRings(size, speed)
	for i = 1, #rings do
		Scale(rings[i], size, speed)
	end
end

local function MoveRings(axis, offset, speed)
	for i = 1, #rings do
		Move(rings[i], axis, offset, speed)
	end
end

local function PulseRings()
	while true do
		local state = RING_STATES[ringMode]
		ScaleRings(
			state.minSize + random() * (1 - state.minSize),
			state.resizeSpeed + random() * state.resizeSpeedSpread
		)
		Sleep(random(state.resizeTime[1], state.resizeTime[2]))
		if random() < state.collapseChance then
			ScaleRings(RING_COLLAPSE.size, RING_COLLAPSE.speed)
			Sleep(random(RING_COLLAPSE.holdTime[1], RING_COLLAPSE.holdTime[2]))
			ScaleRings(1, RING_COLLAPSE.recoverSpeed)
			Sleep(random(RING_COLLAPSE.restTime[1], RING_COLLAPSE.restTime[2]))
		end
	end
end

local function JitterRings()
	local axes = { x_axis, y_axis, z_axis }
	while true do
		local state = RING_STATES[ringMode]
		MoveRings(
			axes[random(1, #axes)],
			(random() * 2 - 1) * state.shove,
			state.shoveSpeed + random(0, state.shoveSpeedSpread)
		)
		if state.wobble > 0 and random() < RING_WOBBLE_CHANCE then
			local wobbler = RING_WOBBLERS[random(1, #RING_WOBBLERS)]
			Turn(rings[wobbler.ring], wobbler.axis, (random() * 2 - 1) * state.wobble, RING_WOBBLE_SPEED)
		end
		Sleep(random(state.shoveTime[1], state.shoveTime[2]))
	end
end

local function AimController()
	local headStep = HEAD_SPEED / FRAMES_PER_SECOND
	local pitchStep = ARM_PITCH_SPEED / FRAMES_PER_SECOND
	local swingStep = ARM_SWING_SPEED / FRAMES_PER_SECOND
	while not stunned do
		local frame = GetGameFrame()

		local previousYaw = headYaw
		headYaw = clampRadians(headYaw + clamp(clampRadians(headGoal - headYaw), -headStep, headStep))
		TurnIfChanged(head, y_axis, headYaw, previousYaw, HEAD_SPEED)

		local armsAtRest = true
		for i = 1, #arms do
			local arm = arms[i]
			local swingGoal, pitchGoal = 0, 0
			if frame - arm.aimFrame < RESTORE_FRAMES then
				swingGoal, pitchGoal = SolveArm(arm, clampRadians(arm.heading - headYaw), arm.pitch)
			end

			local previousPitch = arm.platePitch
			arm.platePitch = StepToward(arm.platePitch, pitchGoal, pitchStep)
			arm.swing = StepToward(arm.swing, swingGoal, swingStep)
			TurnIfChanged(arm.plate, x_axis, -arm.platePitch, -previousPitch, ARM_PITCH_SPEED)

			local angles = arm.gunAngles
			local angleX, angleY, angleZ = HingeAngles(arm, arm.swing)
			TurnIfChanged(arm.gun, x_axis, angleX, angles[1], ARM_SWING_SPEED)
			TurnIfChanged(arm.gun, y_axis, angleY, angles[2], ARM_SWING_SPEED)
			TurnIfChanged(arm.gun, z_axis, angleZ, angles[3], ARM_SWING_SPEED)
			angles[1], angles[2], angles[3] = angleX, angleY, angleZ
			armsAtRest = armsAtRest
				and frame - arm.aimFrame >= RESTORE_FRAMES
				and arm.swing == 0
				and arm.platePitch == 0
		end

		local previousRingPitch = ringPitch
		ringPitch = StepToward(ringPitch, frame - ringAimFrame < RESTORE_FRAMES and ringPitchGoal or 0, pitchStep)
		TurnIfChanged(sweepRay, x_axis, -ringPitch, -previousRingPitch, ARM_PITCH_SPEED)
		if
			abs(clampRadians(headGoal - headYaw)) > FIRE_ANGLE
			and frame - ringShotFrame < SWEEP_AFTER_SHOT_FRAMES
			and not RingBlocked(frame)
		then
			EmitSfx(sweepRay, SFX.FIRE_WEAPON + WEAPON_RINGS - 1)
		end

		if ringMode ~= RING_IDLE and frame - ringAimFrame >= RESTORE_FRAMES then
			SetRingMode(RING_IDLE)
		elseif ringMode == RING_FIRING and frame - ringShotFrame > RING_CALM_FRAMES then
			SetRingMode(RING_TARGETING)
		end

		if armsAtRest and headYaw == headGoal and ringPitch == 0 and ringMode == RING_IDLE then
			break
		end
		Sleep(FRAME_TIME)
	end
	controllerRunning = false
end

local function WakeController()
	if not controllerRunning and not stunned then
		controllerRunning = true
		StartThread(AimController)
	end
end

local function PushShare(otherDefID)
	local share = pushShares[otherDefID]
	if not share then
		local def = UnitDefs[otherDefID]
		if def.canFly or def.isImmobile then
			share = 0
		else
			share = max(SHOCK_MIN_PUSH_SHARE, min(1, sqrt(SHOCK_FULL_PUSH_COST / max(1, def.metalCost))))
		end
		pushShares[otherDefID] = share
	end
	return share
end

local function EnemiesInFront(radius)
	local x, y, z = Spring.GetUnitPosition(unitID)
	local frontX, _, frontZ = Spring.GetUnitDirection(unitID)
	local myTeam = Spring.GetUnitTeam(unitID)
	local nearby = Spring.GetUnitsInCylinder(x, z, radius)
	local found, count = {}, 0
	for i = 1, #nearby do
		local otherID = nearby[i]
		local team = Spring.GetUnitTeam(otherID)
		local otherX, _, otherZ = Spring.GetUnitPosition(otherID)
		if
			team ~= GAIA_TEAM
			and not Spring.AreTeamsAllied(team, myTeam)
			and (otherX - x) * frontX + (otherZ - z) * frontZ > 0
			and PushShare(Spring.GetUnitDefID(otherID)) > 0
		then
			count = count + 1
			found[count] = otherID
		end
	end
	return found, x, y, z
end

local function Shockwave()
	local targets, x, y, z = EnemiesInFront(SHOCK_RADIUS)
	Spring.PlaySoundFile(SHOCK_SOUND, 1, x, y, z)
	GG.UnitScriptDistortion(unitID, RIPPLE_DEF_ID, nil, SHOCK_RIPPLE, GetGameFrame())
	for i = 1, #targets do
		local otherID = targets[i]
		local otherX, _, otherZ = Spring.GetUnitPosition(otherID)
		local dirX, dirZ = otherX - x, otherZ - z
		local distance = max(1, sqrt(dirX * dirX + dirZ * dirZ))
		local speed = SHOCK_PUSH * max(0, 1 - distance / SHOCK_RADIUS) * PushShare(Spring.GetUnitDefID(otherID))
		Spring.AddUnitImpulse(otherID, dirX / distance * speed, speed * SHOCK_LIFT, dirZ / distance * speed)
	end
end

local function ShockWatch()
	local readyFrame = 0
	while true do
		Sleep(SHOCK_CHECK_TIME)
		local frame = GetGameFrame()
		if not stunned and frame >= readyFrame and #EnemiesInFront(SHOCK_CROWD_RANGE) >= SHOCK_CROWD then
			readyFrame = frame + SHOCK_COOLDOWN_FRAMES
			Shockwave()
		end
	end
end

local function CannonRecoil(arm)
	for i = 1, #arm.cooling do
		EmitSfx(arm.cooling[i], SFX.WHITE_SMOKE)
	end
	Move(arm.firingPin, z_axis, FIRING_PIN_TRAVEL, FIRING_PIN_SPEED)
	Move(arm.cannon, z_axis, -CANNON_RECOIL, CANNON_RECOIL_SPEED)
	Sleep(CANNON_HOLD_TIME)
	Move(arm.firingPin, z_axis, 0, CANNON_RETURN_SPEED)
	Move(arm.cannon, z_axis, 0, CANNON_RETURN_SPEED)
end

function script.Create()
	while GetUnitValue(COB.BUILD_PERCENT_LEFT) ~= 0 do
		Sleep(BUILD_CHECK_TIME)
	end
	SetRingMode(RING_IDLE)
	StartThread(PulseRings)
	StartThread(JitterRings)
	StartThread(ShockWatch)
	StartThread(dmgsmoke, { base })
end

function script.AimFromWeapon(weaponNum)
	if weaponNum < FIRST_LASER then
		return ringFlare
	end
	return ArmOf(weaponNum).plate
end

function script.QueryWeapon(weaponNum)
	if weaponNum < FIRST_LASER then
		return ringFlare
	end
	local arm = ArmOf(weaponNum)
	return weaponNum < FIRST_CANNON and arm.laserFlare or arm.cannonFlare
end

local function SetAimGoal(weaponNum, heading, pitch)
	local frame = GetGameFrame()
	if weaponNum == WEAPON_TARGETING then
		headGoal = heading
		return abs(clampRadians(heading - headYaw)) <= FIRE_ANGLE
	elseif weaponNum == WEAPON_RINGS then
		if frame - ringAimFrame >= RESTORE_FRAMES then
			ringHeatStart = frame
			ringWindowStart = -RING_CYCLE_FRAMES
			local x, y, z = Spring.GetUnitPosition(unitID)
			Spring.PlaySoundFile(RING_HEATUP_SOUND, 1, x, y, z)
		end
		ringAimFrame = frame
		ringPitchGoal = pitch
		if ringMode == RING_IDLE then
			SetRingMode(RING_TARGETING)
		end
		return abs(clampRadians(heading - headYaw)) <= FIRE_ANGLE
	end

	local arm = ArmOf(weaponNum)
	local isLaser = weaponNum < FIRST_CANNON
	if isLaser then
		if frame - laserAimFrame >= RESTORE_FRAMES then
			laserWarmupStart = frame
		end
		laserAimFrame = frame
		arm.laserFrame = frame
	end
	-- the laser owns the arm; the cannon steers it only when the laser is not aiming
	if isLaser or frame - arm.laserFrame > LASER_KEEPS_ARM_FRAMES then
		arm.heading, arm.pitch = heading, pitch
	end
	arm.aimFrame = frame
	if isLaser and frame - laserWarmupStart < LASER_WARMUP_FRAMES then
		return false
	end
	return ArmPointsAt(arm, heading, pitch)
end

function script.AimWeapon(weaponNum, heading, pitch)
	local onTarget = SetAimGoal(weaponNum, heading, pitch)
	WakeController()
	return onTarget
end

-- lower wins; the engine multiplies it by distance and current health, radar-only targets get a fixed health instead
function script.TargetWeight(weaponNum, targetID)
	if weaponNum ~= WEAPON_TARGETING then
		return 1
	end
	local frame = GetGameFrame()
	if frame ~= lockFrame then
		local targetType, _, currentID = Spring.GetUnitWeaponTarget(unitID, WEAPON_TARGETING)
		lockFrame, lockedTargetID = frame, targetType == TARGET_TYPE_UNIT and currentID or nil
	end
	local targetDefID = Spring.GetUnitDefID(targetID)
	local weight = targetWeights[targetDefID]
	if not weight then
		local def = UnitDefs[targetDefID]
		local armed = #def.weapons > 0
		local value = armed and def.metalCost or UNARMED_TARGET_VALUE
		weight = RADAR_TARGET_HEALTH * RADAR_TARGET_VALUE / (max(1, def.health) * max(1, value))
		targetWeights[targetDefID] = weight
		lockedTargetWeights[targetDefID] = armed and weight * CURRENT_TARGET_WEIGHT or weight
	end
	if targetID == lockedTargetID then
		return lockedTargetWeights[targetDefID]
	end
	return weight
end

function script.BlockShot(weaponNum, targetID, userTarget)
	local frame = GetGameFrame()
	if weaponNum == WEAPON_RINGS then
		return RingBlocked(frame)
	elseif weaponNum < FIRST_CANNON then
		return false
	end
	if frame - cannonShotFrame >= RESTORE_FRAMES then
		cannonNextArm = arms[1]
	end
	if frame < cannonReadyFrame then
		return true
	end
	return ArmOf(weaponNum) ~= cannonNextArm and frame < cannonReadyFrame + CANNON_SKIP_TURN_FRAMES
end

function script.FireWeapon(weaponNum)
	local frame = GetGameFrame()
	if weaponNum == WEAPON_RINGS then
		ringShotFrame = frame
		if frame - ringWindowStart >= RING_CYCLE_FRAMES then
			ringWindowStart = frame
		end
		if ringMode ~= RING_FIRING then
			SetRingMode(RING_FIRING)
		end
	elseif weaponNum >= FIRST_CANNON then
		local arm = ArmOf(weaponNum)
		cannonShotFrame = frame
		cannonNextArm = arms[arm.index % #arms + 1]
		cannonReadyFrame = frame + CANNON_SHOT_GAP
		StartThread(CannonRecoil, arm)
	end
end

-- unit_stun_script calls this as a global of the script environment, not as a script callin
function SetStunned(isStunned)
	stunned = isStunned
	WakeController()
end

function script.Killed(recentDamage, maxHealth)
	local debris = SFX.FIRE + SFX.SMOKE + SFX.FALL
	for i = 1, #rings do
		Explode(rings[i], debris)
	end
	for i = 1, #arms do
		Explode(arms[i].gun, SFX.EXPLODE_ON_HIT + debris)
	end
	Explode(head, SFX.EXPLODE_ON_HIT + debris)
	local severity = recentDamage / maxHealth
	if severity <= HEAP_SEVERITY then
		return WRECK
	elseif severity <= NO_WRECK_SEVERITY then
		return HEAP
	end
	return NO_WRECK
end

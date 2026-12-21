local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Area Attack",
		desc = "Give ground area attack commands to all attack-capable units",
		author = "uBdead",
		date = "2008-01-20",
		license = "Public domain",
		-- Run before unit_areaattack_limiter (-999999) so Alt-on-ground forced area attacks are not split first.
		layer = -1000000,
		enabled = true,
	}
end

-- Custom counterpart to the engine's `CMD.AREA_ATTACK`, used by air units.
-- FIXME: See https://github.com/beyond-all-reason/RecoilEngine/issues/1032
local CMD_AREA_ATTACK_GROUND = GameCMD.AREA_ATTACK_GROUND
local CMD_ATTACK = CMD.ATTACK

local function isNonAttackWeapon(unitDef, weaponDef)
	if not weaponDef then
		return true
	end
	if weaponDef.type == "Shield" then
		return true
	end
	if weaponDef.interceptor and weaponDef.interceptor > 0 then
		return true
	end
	if weaponDef.stockpile then
		return true
	end
	if unitDef.canManualFire and weaponDef.manualFire then
		return true
	end
	if (weaponDef.range or 0) <= 10 then
		return true
	end
	return false
end

local function weaponTargetsOnlyVtol(weapon)
	local onlyTargets = weapon.onlyTargets
	if not onlyTargets then
		return false
	end
	local hasAny = false
	for category in pairs(onlyTargets) do
		hasAny = true
		if category ~= "vtol" then
			return false
		end
	end
	return hasAny
end

local function isGroundAttackWeapon(unitDef, weapon)
	local weaponDef = WeaponDefs[weapon.weaponDef]
	if isNonAttackWeapon(unitDef, weaponDef) then
		return false
	end
	if weaponDef.canAttackGround == false then
		return false
	end
	if weaponTargetsOnlyVtol(weapon) then
		return false
	end
	return true
end

local canAreaAttack = {} ---@type table<UnitDefID, number> max ground-attack weapon range per unitDefID
local bufferedRange = {} ---@type table<UnitDefID, number> standoff range for mobile units outside the circle
local unitWeapons = {} ---@type table<UnitDefID, integer[]> tracked 1-based weapon indices per unitDefID
local isImmobile = {} ---@type table<UnitDefID, boolean>
local waterOnly = {} ---@type table<UnitDefID, boolean>
local hasEngineAreaAttack = {} ---@type table<UnitDefID, boolean>

for unitDefID, unitDef in pairs(UnitDefs) do
	local weapons = unitDef.weapons
	local canAttack = unitDef.canAttack ~= false or (unitDef.customParams and unitDef.customParams.canareaattack)
	if weapons and #weapons > 0 and canAttack then
		local tracked = {}
		local maxRange = 0
		local allWater = true
		for weaponNum = 1, #weapons do
			local weapon = weapons[weaponNum]
			if isGroundAttackWeapon(unitDef, weapon) then
				tracked[#tracked + 1] = weaponNum
				local weaponDef = WeaponDefs[weapon.weaponDef]
				local weaponRange = weaponDef.range or 0
				if weaponRange > maxRange then
					maxRange = weaponRange
				end
				if not weaponDef.waterWeapon then
					allWater = false
				end
			end
		end
		if #tracked > 0 then
			local immobile = unitDef.isImmobile
				or unitDef.isBuilding
				or unitDef.canMove == false
				or (unitDef.speed ~= nil and unitDef.speed <= 0)
			canAreaAttack[unitDefID] = maxRange
			unitWeapons[unitDefID] = tracked
			isImmobile[unitDefID] = immobile
			if not immobile then
				local unitRadius = unitDef.radius or 0
				local standoffMargin = math.min(maxRange * 0.2, math.max(unitRadius, math.min(maxRange * 0.1, 48)))
				bufferedRange[unitDefID] = math.max(1, maxRange - standoffMargin)
			end
			if allWater then
				waterOnly[unitDefID] = true
			end
			if unitDef.canFly and not unitDef.hoverAttack and not unitDef.isBuilder then
				hasEngineAreaAttack[unitDefID] = true
			end
		end
	end
end

if gadgetHandler:IsSyncedCode() then
	local gameSpeed = Game.gameSpeed or 30
	local mapSizeX = Game.mapSizeX
	local mapSizeZ = Game.mapSizeZ

	local MIN_FIRE_DURATION = gameSpeed -- ~1 second of firing per spot for rapid-fire weapons
	local STALL_CHECK_INTERVAL = gameSpeed
	local AIM_STALL_TIMEOUT = 8 * gameSpeed
	local STALL_MOVE_DIST_SQ = 64 -- 8 elmos
	local MAX_SAMPLE_ATTEMPTS = 24
	local MAX_QUEUED_AREAS = 4

	local math_random = math.random
	local math_pi = math.pi
	local math_tau = 2 * math_pi
	local math_sqrt = math.sqrt
	local math_cos = math.cos
	local math_sin = math.sin
	local math_max = math.max
	local math_min = math.min
	local math_bit_and = math.bit_and

	local CMD_INSERT = CMD.INSERT
	local CMD_REMOVE = CMD.REMOVE
	local CMD_OPT_INTERNAL = CMD.OPT_INTERNAL
	local reissueOrder = Game.Commands.ReissueOrder

	local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
	local spGetAllUnits = Spring.GetAllUnits
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitIsStunned = Spring.GetUnitIsStunned
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitWeaponState = Spring.GetUnitWeaponState
	local spGetUnitWeaponTestRange = Spring.GetUnitWeaponTestRange
	local spGetUnitWeaponTryTarget = Spring.GetUnitWeaponTryTarget
	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spInsertUnitCmdDesc = Spring.InsertUnitCmdDesc
	local spUnitFinishCommand = Spring.UnitFinishCommand

	local pendingAttacks = {}
	local activeAttacks = {}

	-- Reused scratch arrays for sampling across consecutive queued area commands without per-call allocations.
	local areaX = {}
	local areaY = {}
	local areaZ = {}
	local areaR = {}
	local areaW = {}

	local aadesc = {
		name = "Area Attack",
		action = "areaattack",
		id = CMD_AREA_ATTACK_GROUND,
		type = CMDTYPE.ICON_AREA,
		tooltip = "attack an area randomly",
		cursor = "cursorattack",
	}

	local function clampToMap(x, z)
		if mapSizeX and mapSizeX > 0 then
			if x < 0 then
				x = 0
			elseif x > mapSizeX then
				x = mapSizeX
			end
		end
		if mapSizeZ and mapSizeZ > 0 then
			if z < 0 then
				z = 0
			elseif z > mapSizeZ then
				z = mapSizeZ
			end
		end
		return x, z
	end

	local function randomPointInDisk(cx, cy, cz, radius)
		local angle = math_random() * math_tau
		local dist = math_sqrt(math_random()) * radius
		local tx, tz = clampToMap(cx + math_cos(angle) * dist, cz + math_sin(angle) * dist)
		local ty = spGetGroundHeight and spGetGroundHeight(tx, tz) or cy
		return tx, ty, tz
	end

	local function canWeaponTargetPoint(unitID, weapons, tx, ty, tz, checkLineOfFire)
		local tester = checkLineOfFire and spGetUnitWeaponTryTarget or spGetUnitWeaponTestRange
		if not tester then
			return nil
		end
		for i = 1, #weapons do
			if tester(unitID, weapons[i], tx, ty, tz) then
				return true
			end
		end
		return false
	end

	local function isPointInRange(unitID, unitDefID, weapons, ux, uz, tx, ty, tz)
		local engineResult = canWeaponTargetPoint(unitID, weapons, tx, ty, tz, false)
		if engineResult ~= nil then
			return engineResult
		end
		local dx = tx - ux
		local dz = tz - uz
		local maxRange = canAreaAttack[unitDefID]
		return (dx * dx + dz * dz) <= (maxRange * maxRange)
	end

	local function evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, checkImmobile)
		if needWater and ty >= 0 then
			return false, false
		end
		if not checkImmobile then
			return true, false
		end
		local tryResult = canWeaponTargetPoint(unitID, weapons, tx, ty, tz, true)
		if tryResult == true then
			return true, false
		elseif tryResult == nil then
			return isPointInRange(unitID, unitDefID, weapons, ux, uz, tx, ty, tz), false
		elseif isPointInRange(unitID, unitDefID, weapons, ux, uz, tx, ty, tz) then
			return false, true
		end
		return false, false
	end

	local function sampleInIntersection(
		unitID,
		unitDefID,
		weapons,
		ux,
		uz,
		cx,
		cy,
		cz,
		radius,
		ax,
		az,
		anchorRange,
		needWater,
		checkImmobile
	)
		local radiusSq = radius * radius
		local anchorRangeSq = anchorRange * anchorRange
		local sCx, sCz, sR = cx, cz, radius
		local oCx, oCz, oRSq = ax, az, anchorRangeSq
		if anchorRange < radius then
			sCx, sCz, sR = ax, az, anchorRange
			oCx, oCz, oRSq = cx, cz, radiusSq
		end

		local fallbackX, fallbackY, fallbackZ
		for _ = 1, MAX_SAMPLE_ATTEMPTS do
			local tx, ty, tz = randomPointInDisk(sCx, cy, sCz, sR)
			local odx = tx - oCx
			local odz = tz - oCz
			if (odx * odx + odz * odz) <= oRSq then
				local accepted, isFallback =
					evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, checkImmobile)
				if accepted then
					return tx, ty, tz
				elseif isFallback and not fallbackX then
					fallbackX, fallbackY, fallbackZ = tx, ty, tz
				end
			end
		end

		if fallbackX then
			return fallbackX, fallbackY, fallbackZ
		end

		-- Centerline fallback for thin overlaps between (cx, cz, radius) and (ax, az, anchorRange).
		local dx = cx - ax
		local dz = cz - az
		local dist = math_sqrt(dx * dx + dz * dz)
		if dist > 0 then
			local tMin = math_max(0, dist - radius)
			local tMax = math_min(anchorRange, dist + radius)
			if tMin <= tMax then
				local t = tMin + math_random() * (tMax - tMin)
				local scale = t / dist
				local tx, tz = clampToMap(ax + dx * scale, az + dz * scale)
				local ty = spGetGroundHeight and spGetGroundHeight(tx, tz) or cy
				local accepted, isFallback =
					evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, checkImmobile)
				if accepted or isFallback then
					return tx, ty, tz
				end
			end
		end

		return nil
	end

	local function sampleReachableInCircle(
		unitID,
		unitDefID,
		weapons,
		ux,
		uz,
		cx,
		cy,
		cz,
		radius,
		needWater,
		dx,
		dz,
		distToCenter
	)
		local fallbackX, fallbackY, fallbackZ
		for _ = 1, MAX_SAMPLE_ATTEMPTS do
			local tx, ty, tz = randomPointInDisk(cx, cy, cz, radius)
			local accepted, isFallback = evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, true)
			if accepted then
				return tx, ty, tz
			elseif isFallback and not fallbackX then
				fallbackX, fallbackY, fallbackZ = tx, ty, tz
			end
		end
		if fallbackX then
			return fallbackX, fallbackY, fallbackZ
		end

		-- Thin overlap fallback: locate the reachable depth from the near edge along the centerline.
		if distToCenter > radius and distToCenter > 0 then
			local invDist = 1 / distToCenter
			local nearX, nearZ = clampToMap(cx + dx * (radius * invDist), cz + dz * (radius * invDist))
			local nearY = spGetGroundHeight and spGetGroundHeight(nearX, nearZ) or cy
			local nearAccepted, nearFallback =
				evaluatePoint(unitID, unitDefID, weapons, ux, uz, nearX, nearY, nearZ, needWater, true)
			if nearAccepted or nearFallback then
				local dirX = -dx * invDist
				local dirZ = -dz * invDist
				local lo = 0
				local hi = 2 * radius
				for _ = 1, 6 do
					local mid = (lo + hi) * 0.5
					local mx, mz = clampToMap(nearX + dirX * mid, nearZ + dirZ * mid)
					local my = spGetGroundHeight and spGetGroundHeight(mx, mz) or cy
					local ok, fb = evaluatePoint(unitID, unitDefID, weapons, ux, uz, mx, my, mz, needWater, true)
					if ok or fb then
						lo = mid
					else
						hi = mid
					end
				end
				if lo > 0 then
					local tx, ty, tz = sampleInIntersection(
						unitID,
						unitDefID,
						weapons,
						ux,
						uz,
						cx,
						cy,
						cz,
						radius,
						nearX,
						nearZ,
						lo,
						needWater,
						true
					)
					if tx then
						return tx, ty, tz
					end
				end
				return nearX, nearY, nearZ
			end
		end

		-- Also check circle center in case raised terrain at the near edge is out of range while the center is not.
		local centerY = spGetGroundHeight and spGetGroundHeight(cx, cz) or cy
		local centerAccepted, centerFallback =
			evaluatePoint(unitID, unitDefID, weapons, ux, uz, cx, centerY, cz, needWater, true)
		if centerAccepted or centerFallback then
			return cx, centerY, cz
		end

		return nil
	end

	local function sampleTargetPosition(unitID, unitDefID, ux, uz, cx, cy, cz, radius)
		local weapons = unitWeapons[unitDefID]
		local needWater = waterOnly[unitDefID] and spGetGroundHeight ~= nil
		local dx = ux - cx
		local dz = uz - cz
		local distToCenter = math_sqrt(dx * dx + dz * dz)

		if isImmobile[unitDefID] then
			if spGetUnitWeaponTestRange then
				return sampleReachableInCircle(
					unitID,
					unitDefID,
					weapons,
					ux,
					uz,
					cx,
					cy,
					cz,
					radius,
					needWater,
					dx,
					dz,
					distToCenter
				)
			end
			local maxRange = canAreaAttack[unitDefID]
			if distToCenter <= radius + maxRange then
				return sampleInIntersection(
					unitID,
					unitDefID,
					weapons,
					ux,
					uz,
					cx,
					cy,
					cz,
					radius,
					ux,
					uz,
					maxRange,
					needWater,
					true
				)
			end
			if not spGetUnitWeaponTestRange then
				return nil
			end
			-- Ballistic units on high ground can outrange flat weaponDef.range; test full circle via engine.
			local fallbackX, fallbackY, fallbackZ
			for _ = 1, MAX_SAMPLE_ATTEMPTS do
				local tx, ty, tz = randomPointInDisk(cx, cy, cz, radius)
				local accepted, isFallback =
					evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, true)
				if accepted then
					return tx, ty, tz
				elseif isFallback and not fallbackX then
					fallbackX, fallbackY, fallbackZ = tx, ty, tz
				end
			end
			if fallbackX then
				return fallbackX, fallbackY, fallbackZ
			end
			local scale = radius / distToCenter
			local tx, tz = clampToMap(cx + dx * scale, cz + dz * scale)
			local ty = spGetGroundHeight and spGetGroundHeight(tx, tz) or cy
			local accepted, isFallback = evaluatePoint(unitID, unitDefID, weapons, ux, uz, tx, ty, tz, needWater, true)
			if accepted or isFallback then
				return tx, ty, tz
			end
			return nil
		end

		-- Bombers overfly the area, and units already inside the circle can target anywhere in it.
		if hasEngineAreaAttack[unitDefID] or distToCenter <= radius then
			if not needWater then
				return randomPointInDisk(cx, cy, cz, radius)
			end
			for _ = 1, MAX_SAMPLE_ATTEMPTS do
				local tx, ty, tz = randomPointInDisk(cx, cy, cz, radius)
				if ty < 0 then
					return tx, ty, tz
				end
			end
			return nil
		end

		-- Keep mobile units outside the circle: stay in place if already in reach,
		-- otherwise aim from the near edge.
		-- Keep mobile units outside the circle: stay in place if already in reach (including height bonus),
		-- otherwise aim from the near edge with a standoff buffer.
		local scale = radius / distToCenter
		local nearX, nearZ = clampToMap(cx + dx * scale, cz + dz * scale)
		if spGetUnitWeaponTestRange then
			local nearY = spGetGroundHeight and spGetGroundHeight(nearX, nearZ) or cy
			local centerY = spGetGroundHeight and spGetGroundHeight(cx, cz) or cy
			if
				isPointInRange(unitID, unitDefID, weapons, ux, uz, nearX, nearY, nearZ)
				or isPointInRange(unitID, unitDefID, weapons, ux, uz, cx, centerY, cz)
			then
				return sampleReachableInCircle(
					unitID,
					unitDefID,
					weapons,
					ux,
					uz,
					cx,
					cy,
					cz,
					radius,
					needWater,
					dx,
					dz,
					distToCenter
				)
			end
			return sampleInIntersection(
				unitID,
				unitDefID,
				weapons,
				ux,
				uz,
				cx,
				cy,
				cz,
				radius,
				nearX,
				nearZ,
				bufferedRange[unitDefID],
				needWater,
				false
			)
		end

		local maxRange = canAreaAttack[unitDefID]
		local standRange = bufferedRange[unitDefID]
		local anchorX, anchorZ, anchorRange
		if distToCenter < radius + maxRange then
			anchorX, anchorZ = ux, uz
			anchorRange = distToCenter <= radius + standRange and standRange or math_max(1, maxRange - 1)
		else
			local scale = radius / distToCenter
			anchorX, anchorZ = cx + dx * scale, cz + dz * scale
			anchorX, anchorZ = nearX, nearZ
			anchorRange = standRange
		end

		return sampleInIntersection(
			unitID,
			unitDefID,
			weapons,
			ux,
			uz,
			cx,
			cy,
			cz,
			radius,
			anchorX,
			anchorZ,
			anchorRange,
			needWater,
			false
		)
	end

	local function createActiveAttack(unitID, unitDefID, frame, ux, uz)
		local weapons = unitWeapons[unitDefID]
		local lastReloadFrames = {}
		for i = 1, #weapons do
			local weaponNum = weapons[i]
			lastReloadFrames[weaponNum] = spGetUnitWeaponState(unitID, weaponNum, "reloadFrame") or 0
		end

		local commandTag
		local commandID, commandOptions, currentTag, _, _, targetZ = spGetUnitCurrentCommand(unitID)
		if
			commandID == CMD_ATTACK
			and targetZ ~= nil
			and math_bit_and(commandOptions, CMD_OPT_INTERNAL) ~= 0
			and spGetUnitCurrentCommand(unitID, 2) == CMD_AREA_ATTACK_GROUND
		then
			commandTag = currentTag
		end

		return {
			unitDefID = unitDefID,
			commandTag = commandTag,
			lastReloadFrames = lastReloadFrames,
			firedWeapons = {},
			fireStartFrame = nil,
			checkFrame = frame,
			lastProgressFrame = frame,
			nextStallCheckFrame = frame + STALL_CHECK_INTERVAL,
			lastX = ux,
			lastZ = uz,
		}
	end

	local function hasFollowingOrder(unitID, startIndex)
		for index = startIndex, startIndex + MAX_QUEUED_AREAS do
			local cmdID = spGetUnitCurrentCommand(unitID, index)
			if not cmdID then
				return false
			end
			if cmdID ~= CMD_AREA_ATTACK_GROUND then
				return true
			end
		end
		return false
	end

	local function finishGeneratedAttack(unitID, attack, currentCommandID, currentCommandTag, finishAreaIfQueued)
		activeAttacks[unitID] = nil
		if currentCommandID == CMD_ATTACK and currentCommandTag == attack.commandTag then
			local shouldFinishArea = finishAreaIfQueued and hasFollowingOrder(unitID, 2)
			-- Internal commands are not requeued by normal command completion.
			spUnitFinishCommand(unitID)
			if shouldFinishArea then
				-- Finishing CMD_ATTACK can trigger CommandFallback for the area command synchronously.
				pendingAttacks[unitID] = nil
				if spGetUnitCurrentCommand(unitID) == CMD_AREA_ATTACK_GROUND then
					spUnitFinishCommand(unitID)
				end
			end
		elseif attack.commandTag then
			-- A command can move ahead while the burst is active. Remove only
			-- the generated attack in that case.
			spGiveOrderToUnit(unitID, CMD_REMOVE, { attack.commandTag }, 0)
		end
	end

	local function sampleFromQueuedAreas(unitID, order, ux, uz)
		local count = 0
		local totalWeight = 0
		local hasFollowing = false
		for index = 1, MAX_QUEUED_AREAS do
			local cmdID, _, _, p1, p2, p3, p4 = spGetUnitCurrentCommand(unitID, index)
			if cmdID ~= CMD_AREA_ATTACK_GROUND then
				hasFollowing = (cmdID ~= nil)
				break
			end
			if p4 and p4 > 0 then
				count = count + 1
				areaX[count] = p1
				areaY[count] = p2
				areaZ[count] = p3
				areaR[count] = p4
				local weight = p4 * p4
				areaW[count] = weight
				totalWeight = totalWeight + weight
			end
		end

		if count == 0 then
			if order.radius > 0 then
				return sampleTargetPosition(unitID, order.unitDefID, ux, uz, order.x, order.y, order.z, order.radius)
			end
			return nil
		end

		if count == 1 or hasFollowing then
			return sampleTargetPosition(unitID, order.unitDefID, ux, uz, areaX[1], areaY[1], areaZ[1], areaR[1])
		end

		while count > 0 and totalWeight > 0 do
			local pick = math_random() * totalWeight
			local chosen = count
			local cumulative = 0
			for i = 1, count do
				cumulative = cumulative + areaW[i]
				if pick <= cumulative then
					chosen = i
					break
				end
			end

			local tx, ty, tz = sampleTargetPosition(
				unitID,
				order.unitDefID,
				ux,
				uz,
				areaX[chosen],
				areaY[chosen],
				areaZ[chosen],
				areaR[chosen]
			)
			if tx then
				return tx, ty, tz
			end

			totalWeight = totalWeight - areaW[chosen]
			if chosen ~= count then
				areaX[chosen] = areaX[count]
				areaY[chosen] = areaY[count]
				areaZ[chosen] = areaZ[count]
				areaR[chosen] = areaR[count]
				areaW[chosen] = areaW[count]
			end
			count = count - 1
		end

		return nil
	end

	function gadget:GameFrame(frame)
		for unitID, order in pairs(pendingAttacks) do
			pendingAttacks[unitID] = nil
			local ux, _, uz = spGetUnitPosition(unitID)
			if ux then
				local tx, ty, tz = sampleFromQueuedAreas(unitID, order, ux, uz)
				if tx then
					spGiveOrderToUnit(unitID, CMD_INSERT, {
						0,
						CMD_ATTACK,
						CMD_OPT_INTERNAL,
						tx,
						ty,
						tz,
					}, { "alt" })
					activeAttacks[unitID] = createActiveAttack(unitID, order.unitDefID, frame, ux, uz)
				end
			end
		end
	end

	function gadget:GameFramePost(frame)
		for unitID, attack in pairs(activeAttacks) do
			if frame >= attack.checkFrame then
				local commandID, commandOptions, commandTag, _, _, targetZ = spGetUnitCurrentCommand(unitID)
				if not commandID then
					activeAttacks[unitID] = nil
				else
					if not attack.commandTag then
						if
							commandID == CMD_ATTACK
							and targetZ ~= nil
							and math_bit_and(commandOptions, CMD_OPT_INTERNAL) ~= 0
							and spGetUnitCurrentCommand(unitID, 2) == CMD_AREA_ATTACK_GROUND
						then
							attack.commandTag = commandTag
						else
							activeAttacks[unitID] = nil
						end
					end

					if activeAttacks[unitID] then
						local isCurrent = (commandID == CMD_ATTACK and commandTag == attack.commandTag)
						if isCurrent and spGetUnitCurrentCommand(unitID, 2) ~= CMD_AREA_ATTACK_GROUND then
							activeAttacks[unitID] = nil
						elseif not isCurrent and not attack.fireStartFrame then
							-- Another command moved ahead before firing started; drop the temporary shot.
							finishGeneratedAttack(unitID, attack, commandID, commandTag)
						else
							local weapons = unitWeapons[attack.unitDefID]
							local anySalvoActive = false
							local minNextSalvo
							local anyReadyWeapon = false
							local minPendingReload
							local canFireAgainWithinWindow = false
							local earliestNextReload
							local unitValid = true

							for i = 1, #weapons do
								local weaponNum = weapons[i]
								local salvoLeft = spGetUnitWeaponState(unitID, weaponNum, "salvoLeft")
								if salvoLeft == nil then
									unitValid = false
									break
								end

								local reloadFrame = spGetUnitWeaponState(unitID, weaponNum, "reloadFrame") or 0
								local prevReload = attack.lastReloadFrames[weaponNum] or 0

								if reloadFrame > prevReload or salvoLeft > 0 then
									attack.lastReloadFrames[weaponNum] = reloadFrame
									if not attack.fireStartFrame then
										attack.fireStartFrame = frame
									end
									attack.firedWeapons[weaponNum] = true
								end

								if reloadFrame <= frame then
									anyReadyWeapon = true
								elseif not minPendingReload or reloadFrame < minPendingReload then
									minPendingReload = reloadFrame
								end

								if salvoLeft > 0 then
									anySalvoActive = true
									local nextSalvo = spGetUnitWeaponState(unitID, weaponNum, "nextSalvo") or 0
									if not minNextSalvo or nextSalvo < minNextSalvo then
										minNextSalvo = nextSalvo
									end
								elseif attack.firedWeapons[weaponNum] and attack.fireStartFrame then
									local fireEndFrame = attack.fireStartFrame + MIN_FIRE_DURATION
									if frame < fireEndFrame and reloadFrame <= fireEndFrame then
										canFireAgainWithinWindow = true
										if not earliestNextReload or reloadFrame < earliestNextReload then
											earliestNextReload = reloadFrame
										end
									end
								end
							end

							if not unitValid then
								activeAttacks[unitID] = nil
							elseif attack.fireStartFrame then
								if anySalvoActive then
									attack.checkFrame = math_max(minNextSalvo or 0, frame + 1)
								elseif canFireAgainWithinWindow then
									local fireEndFrame = attack.fireStartFrame + MIN_FIRE_DURATION
									attack.checkFrame = math_max(
										math_min(earliestNextReload or fireEndFrame, fireEndFrame),
										frame + 1
									)
								else
									finishGeneratedAttack(unitID, attack, commandID, commandTag, true)
								end
							else
								-- Still maneuvering or aiming toward the chosen random spot.
								local stunned = spGetUnitIsStunned and spGetUnitIsStunned(unitID)
								if stunned or not anyReadyWeapon then
									attack.lastProgressFrame = frame
									if not stunned and minPendingReload and minPendingReload > frame then
										attack.checkFrame = minPendingReload
									else
										attack.checkFrame = frame + 1
									end
								else
									if frame >= attack.nextStallCheckFrame then
										attack.nextStallCheckFrame = frame + STALL_CHECK_INTERVAL
										if not isImmobile[attack.unitDefID] then
											local ux, _, uz = spGetUnitPosition(unitID)
											if ux then
												local dx = ux - attack.lastX
												local dz = uz - attack.lastZ
												if (dx * dx + dz * dz) >= STALL_MOVE_DIST_SQ then
													attack.lastX = ux
													attack.lastZ = uz
													attack.lastProgressFrame = frame
												end
											end
										end
									end

									if (frame - attack.lastProgressFrame) >= AIM_STALL_TIMEOUT then
										finishGeneratedAttack(unitID, attack, commandID, commandTag)
									else
										attack.checkFrame = frame + 1
									end
								end
							end
						end
					end
				end
			end
		end
	end

	function gadget:AllowCommand(
		unitID,
		unitDefID,
		teamID,
		cmdID,
		cmdParams,
		cmdOptions,
		cmdTag,
		playerID,
		fromSynced,
		fromLua,
		fromInsert
	)
		-- accepts: CMD_AREA_ATTACK_GROUND
		if canAreaAttack[unitDefID] and #cmdParams == 4 then
			if cmdParams[4] > 1 then
				return true
			end
			cmdParams[4] = nil
			reissueOrder(unitID, CMD_ATTACK, cmdParams, cmdOptions, cmdTag, fromInsert)
		end
		return false
	end

	function gadget:CommandFallback(unitID, unitDefID, teamID, cmdID, cmdParams)
		if cmdID == CMD_AREA_ATTACK_GROUND then
			if not canAreaAttack[unitDefID] then
				return true, true
			end
			activeAttacks[unitID] = nil
			local ux = spGetUnitPosition(unitID)
			if not ux then
				return true, true
			end
			pendingAttacks[unitID] = {
				unitDefID = unitDefID,
				x = cmdParams[1],
				y = cmdParams[2],
				z = cmdParams[3],
				radius = cmdParams[4],
			}
			return true, false
		end
		return false
	end

	function gadget:UnitCreated(unitID, unitDefID)
		if canAreaAttack[unitDefID] and not hasEngineAreaAttack[unitDefID] then
			spInsertUnitCmdDesc(unitID, aadesc)
		end
	end

	function gadget:UnitDestroyed(unitID)
		pendingAttacks[unitID] = nil
		activeAttacks[unitID] = nil
	end

	function gadget:Initialize()
		gadgetHandler:RegisterCMDID(CMD_AREA_ATTACK_GROUND)
		gadgetHandler:RegisterAllowCommand(CMD_AREA_ATTACK_GROUND)
		local units = spGetAllUnits and spGetAllUnits()
		if units then
			for i = 1, #units do
				local unitID = units[i]
				local unitDefID = spGetUnitDefID(unitID)
				if
					unitDefID
					and canAreaAttack[unitDefID]
					and not hasEngineAreaAttack[unitDefID]
					and not (spFindUnitCmdDesc and spFindUnitCmdDesc(unitID, CMD_AREA_ATTACK_GROUND))
				then
					spInsertUnitCmdDesc(unitID, aadesc)
				end
			end
		end
	end
else -- UNSYNCED
	local ENEMY_UNITS = Spring.ENEMY_UNITS
	local CMD_OPT_SHIFT = CMD.OPT_SHIFT

	local spGetActiveCommand = Spring.GetActiveCommand
	local spGetLocalTeamID = Spring.GetLocalTeamID
	local spGetMouseState = Spring.GetMouseState
	local spGetSelectedUnits = Spring.GetSelectedUnits
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
	local spSetCustomCommandDrawData = Spring.SetCustomCommandDrawData
	local spTraceScreenRay = Spring.TraceScreenRay
	local spWorldToScreenCoords = Spring.WorldToScreenCoords

	local unitCategories = {} ---@type table<UnitDefID, table<string, boolean>>
	local unitTargetCategories = {} ---@type table<UnitDefID, boolean|table<string, boolean>>

	for unitDefID, unitDef in pairs(UnitDefs) do
		if unitDef.modCategories then
			unitCategories[unitDefID] = unitDef.modCategories
		end
		local weapons = unitDef.weapons
		if weapons and #weapons > 0 and unitDef.canAttack ~= false then
			local allowed
			for weaponNum = 1, #weapons do
				local weapon = weapons[weaponNum]
				local weaponDef = WeaponDefs[weapon.weaponDef]
				if not isNonAttackWeapon(unitDef, weaponDef) then
					local onlyTargets = weapon.onlyTargets
					if not onlyTargets or next(onlyTargets) == nil then
						allowed = true
						break
					end
					if not allowed then
						allowed = {}
					end
					for category in pairs(onlyTargets) do
						allowed[category] = true
					end
				end
			end
			if allowed then
				unitTargetCategories[unitDefID] = allowed
			end
		end
	end

	-- Keep the target under the cursor when the drag starts so Alt-on-ground is distinct from Alt-on-unit filtering.
	local areaStart

	local function hasValidTarget(selectedUnits, enemies)
		if not enemies or #enemies == 0 then
			return false
		end
		for i = 1, #enemies do
			local enemyDefID = spGetUnitDefID(enemies[i])
			if not enemyDefID then
				-- Radar blip outside LOS: unknown unitDef, keep normal attack behavior.
				return true
			end
			local enemyCats = unitCategories[enemyDefID]
			if not enemyCats then
				return true
			end
			for j = 1, #selectedUnits do
				local unitDefID = spGetUnitDefID(selectedUnits[j])
				local allowed = unitDefID and unitTargetCategories[unitDefID]
				if allowed == true then
					return true
				elseif allowed then
					for category in pairs(allowed) do
						if enemyCats[category] then
							return true
						end
					end
				end
			end
		end
		return false
	end

	local function getCapableSelectedUnits(selectedUnits)
		local capable = {}
		for i = 1, #selectedUnits do
			local unitID = selectedUnits[i]
			local unitDefID = spGetUnitDefID(unitID)
			if unitDefID and canAreaAttack[unitDefID] then
				capable[#capable + 1] = unitID
			end
		end
		return capable
	end

	function gadget:MousePress(x, y, button)
		areaStart = nil
		if button ~= 1 and button ~= 3 then
			return false
		end
		local _, activeCmdID = spGetActiveCommand()
		if activeCmdID == CMD_ATTACK then
			local targetType = spTraceScreenRay(x, y)
			areaStart = { button = button, targetType = targetType }
		end
		return false
	end

	function gadget:Update()
		if not areaStart then
			return
		end
		local _, _, leftPressed, _, rightPressed = spGetMouseState()
		if not ((areaStart.button == 1 and leftPressed) or (areaStart.button == 3 and rightPressed)) then
			areaStart = nil
		end
	end

	function gadget:CommandNotify(cmdID, cmdParams, cmdOpts)
		local start = areaStart
		areaStart = nil

		if cmdID ~= CMD_ATTACK or #cmdParams ~= 4 or cmdParams[4] <= 0 then
			return false
		end

		-- Ctrl + area Attack removes matching queued attacks in the engine.
		if cmdOpts.ctrl then
			return false
		end

		local forceAreaAttack = false
		if cmdOpts.alt then
			local targetType
			if start and start.button == (cmdOpts.right and 3 or 1) then
				targetType = start.targetType
			else
				local mouseX, mouseY = spWorldToScreenCoords(cmdParams[1], cmdParams[2], cmdParams[3])
				if mouseX and mouseY then
					targetType = spTraceScreenRay(mouseX, mouseY)
				end
			end
			if targetType ~= "ground" and targetType ~= "feature" then
				return false
			end
			forceAreaAttack = true
		end

		local selectedUnits = spGetSelectedUnits()
		if not selectedUnits or #selectedUnits == 0 then
			return false
		end

		local capableUnits = getCapableSelectedUnits(selectedUnits)
		if #capableUnits == 0 then
			return false
		end

		local cmdX, cmdY, cmdZ, cmdRadius = cmdParams[1], cmdParams[2], cmdParams[3], cmdParams[4]
		if not forceAreaAttack then
			local enemies
			CallAsTeam(spGetLocalTeamID(), function()
				enemies = spGetUnitsInCylinder(cmdX, cmdZ, cmdRadius, ENEMY_UNITS)
			end)
			if hasValidTarget(selectedUnits, enemies) then
				return false
			end
		end

		local opts = cmdOpts.shift and CMD_OPT_SHIFT or 0
		spGiveOrderToUnitArray(capableUnits, CMD_AREA_ATTACK_GROUND, { cmdX, cmdY, cmdZ, cmdRadius }, opts)
		return true
	end

	function gadget:Initialize()
		spSetCustomCommandDrawData(CMD_AREA_ATTACK_GROUND, CMD_ATTACK, { 1, 0, 0, 0.8 }, true)
	end
end

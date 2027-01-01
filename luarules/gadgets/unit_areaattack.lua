local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Area Attack",
		desc = "Give area attack commands to ground units",
		author = "KDR_11k (David Becker)",
		date = "2008-01-20",
		license = "Public domain",
		layer = 1,
		enabled = true,
	}
end

-- Custom counterpart to the engine's `CMD.AREA_ATTACK`, used by air units.
-- FIXME: See https://github.com/beyond-all-reason/RecoilEngine/issues/1032
local CMD_AREA_ATTACK_GROUND = GameCMD.AREA_ATTACK_GROUND

if gadgetHandler:IsSyncedCode() then
	local attackList = {}
	local closeList = {}
	local activeAttacks = {}
	local finishedAttacks = {}
	local pendingShots = {} -- generated shots of immobile units that have not fired yet

	local math_random = math.random
	local math_pi = math.pi
	local math_sqrt = math.sqrt
	local math_cos = math.cos
	local math_sin = math.sin
	local math_max = math.max
	local math_min = math.min
	local math_acos = math.acos
	local math_atan2 = math.atan2
	local math_bit_and = math.bit_and

	local CMD_ATTACK = CMD.ATTACK
	local reissueOrder = Game.Commands.ReissueOrder
	local giveInsertOrderToUnit = Game.Commands.GiveInsertOrderToUnit

	local SAMPLE_TRIES = 4
	local RETEST_FRAMES = 15

	local canAreaAttack = {}
	local areaAttackWeapons = {}
	local areaAttackWeaponByUnitDef = {}
	local groundAttackAfterSalvos = {}
	local isImmobile = {}
	local CMD_OPT_INTERNAL = CMD.OPT_INTERNAL
	for unitDefID, unitDef in pairs(UnitDefs) do
		local advanceAfterSalvos = math.max(tonumber(unitDef.customParams.groundattackaftersalvos) or 0, 0)
		if #unitDef.weapons > 0 and (unitDef.customParams.canareaattack or advanceAfterSalvos > 0) then
			local weaponDefID = unitDef.weapons[1].weaponDef
			local weaponDef = WeaponDefs[weaponDefID]
			if weaponDef then
				areaAttackWeapons[weaponDefID] = true
				areaAttackWeaponByUnitDef[unitDefID] = weaponDefID
				groundAttackAfterSalvos[unitDefID] = advanceAfterSalvos
				if unitDef.customParams.canareaattack then
					canAreaAttack[unitDefID] = weaponDef.range
					isImmobile[unitDefID] = unitDef.isImmobile
				end
			end
		end
	end
	local range = canAreaAttack -- range per unitDefID, same data

	local aadesc = {
		name = "Area Attack",
		action = "areaattack",
		id = CMD_AREA_ATTACK_GROUND,
		type = CMDTYPE.ICON_AREA,
		tooltip = "attack an area randomly",
		cursor = "cursorattack",
	}

	local function randomPointInArea(o)
		local phase = math_random(200 * math_pi) / 100.0
		local amp = math_random(o.radius)
		return o.x + math_cos(phase) * amp, o.z + math_sin(phase) * amp
	end

	-- The height the weapon would aim at, when it can fire at the point from where the unit stands.
	local function getFireableHeight(unitID, x, z)
		local y = math_max(Spring.GetGroundHeight(x, z), 0)
		if
			Spring.GetUnitWeaponTestRange(unitID, 1, x, y, z)
			and Spring.GetUnitWeaponHaveFreeLineOfFire(unitID, 1, nil, nil, nil, x, y, z)
		then
			return y
		end
	end

	-- A random point of the area that a unit which cannot move closer can fire at, or nil.
	local function randomFireablePoint(o)
		for _ = 1, SAMPLE_TRIES do
			local x, z = randomPointInArea(o)
			local y = getFireableHeight(o.unit, x, z)
			if y then
				return x, y, z
			end
		end
		-- The part in range can be a sliver of the area: pick a distance from the unit, then a direction inside the area.
		local dx, dz = o.x - o.unitX, o.z - o.unitZ
		local dist = math_sqrt(dx * dx + dz * dz)
		local near, far = math_max(dist - o.radius, 0), math_min(o.range, dist + o.radius)
		if near >= far then
			return
		end
		local heading = math_atan2(dz, dx)
		for _ = 1, SAMPLE_TRIES do
			local d = near + (far - near) * math_random()
			local cosine = (d * d + dist * dist - o.radius * o.radius) / math_max(2 * d * dist, 0.001)
			local spread = math_acos(math_max(-1, math_min(1, cosine)))
			local angle = heading + spread * (2 * math_random() - 1)
			local x, z = o.unitX + math_cos(angle) * d, o.unitZ + math_sin(angle) * d
			local y = getFireableHeight(o.unit, x, z)
			if y then
				return x, y, z
			end
		end
	end

	function gadget:GameFrame(f)
		-- UnitWeaponBurstEnd runs during weapon simulation. Defer command-queue
		-- mutations so they cannot re-enter weapon or command-AI update code.
		for unitID, attack in pairs(finishedAttacks) do
			finishedAttacks[unitID] = nil
			local commandID, _, commandTag = Spring.GetUnitCurrentCommand(unitID)
			if commandID == CMD_ATTACK and commandTag == attack.commandTag then
				-- Preserve the engine's normal Repeat and UnitCmdDone handling. Generated
				-- area-attack shots are internal, so the engine will not repeat them.
				Spring.UnitFinishCommand(unitID)
			else
				-- A command can be inserted ahead of the completed attack before the
				-- deferred mutation runs. Remove only that attack in this case.
				local states = Spring.GetUnitStates(unitID)
				if states and states["repeat"] and not attack.options.internal then
					giveInsertOrderToUnit(unitID, CMD_ATTACK, attack.params, attack.options, -1, CMD.OPT_ALT)
				end
				Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { attack.commandTag }, 0)
			end
		end

		for i, o in pairs(attackList) do
			attackList[i] = nil
			if o.radius >= 1 then
				local x, y, z
				if o.range then
					x, y, z = randomFireablePoint(o)
				else
					x, z = randomPointInArea(o)
					y = o.y
				end
				if x then
					Spring.GiveOrderToUnit(o.unit, CMD.INSERT, { 0, CMD.ATTACK, CMD_OPT_INTERNAL, x, y, z }, { "alt" })
					if o.range then
						local commandID, _, commandTag = Spring.GetUnitCurrentCommand(o.unit)
						if commandID == CMD_ATTACK then
							pendingShots[o.unit] =
								{ commandTag = commandTag, x = x, z = z, checkFrame = f + RETEST_FRAMES }
						end
					end
				end
			end
		end
		for i, o in pairs(closeList) do
			closeList[i] = nil
			Spring.SetUnitMoveGoal(o.unit, o.x, o.y, o.z, o.radius)
		end
	end

	function gadget:GameFramePost(frame)
		for unitID, shot in pairs(pendingShots) do
			if frame >= shot.checkFrame then
				local commandID, _, commandTag = Spring.GetUnitCurrentCommand(unitID)
				if
					commandID ~= CMD_ATTACK
					or commandTag ~= shot.commandTag
					or activeAttacks[unitID]
					or finishedAttacks[unitID]
				then
					pendingShots[unitID] = nil
				elseif getFireableHeight(unitID, shot.x, shot.z) then
					shot.checkFrame = frame + RETEST_FRAMES
				else
					-- Range and line of fire shift as the turret turns: let the area order pick another point.
					pendingShots[unitID] = nil
					Spring.UnitFinishCommand(unitID)
				end
			end
		end
		if Script.SetWatchWeaponBurst then
			return
		end
		for unitID, attack in pairs(activeAttacks) do
			if frame >= attack.checkFrame then
				local salvoLeft = Spring.GetUnitWeaponState(unitID, 1, "salvoLeft")
				if not salvoLeft then
					activeAttacks[unitID] = nil
				elseif salvoLeft > 0 then
					local nextSalvo = Spring.GetUnitWeaponState(unitID, 1, "nextSalvo")
					attack.checkFrame = math_max(nextSalvo or 0, frame + 1)
				else
					activeAttacks[unitID] = nil
					local commandID, _, commandTag = Spring.GetUnitCurrentCommand(unitID)
					if commandID == CMD_ATTACK and commandTag == attack.commandTag then
						-- Internal commands are not requeued by normal command completion.
						Spring.UnitFinishCommand(unitID)
					else
						-- A command can move ahead while the burst is active. Remove only
						-- the generated attack in that case.
						Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { attack.commandTag }, 0)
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

	function gadget:CommandFallback(u, ud, team, cmd, param, opt)
		if cmd == CMD_AREA_ATTACK_GROUND then
			local x, _, z = Spring.GetUnitPosition(u)
			if not x then
				return true, true
			end
			local dist = math_sqrt((x - param[1]) * (x - param[1]) + (z - param[3]) * (z - param[3]))
			local radius, maxRange = param[4], range[ud]
			if isImmobile[ud] then
				-- Height changes the real range, so the weapon decides per point.
				attackList[#attackList + 1] = {
					unit = u,
					x = param[1],
					z = param[3],
					radius = radius,
					range = maxRange,
					unitX = x,
					unitZ = z,
				}
			elseif dist <= maxRange - radius then
				attackList[#attackList + 1] = {
					unit = u,
					x = param[1],
					y = param[2],
					z = param[3],
					radius = radius,
				}
			elseif radius >= maxRange and dist <= radius then
				-- The area cannot fit within range, so attack the largest circle that is inside both.
				local inset = math_max(dist + maxRange - radius, 0) / 2
				local toCenter = inset / math_max(dist, 1)
				attackList[#attackList + 1] = {
					unit = u,
					x = x + (param[1] - x) * toCenter,
					y = param[2],
					z = z + (param[3] - z) * toCenter,
					radius = maxRange - inset,
				}
			else
				closeList[#closeList + 1] = {
					unit = u,
					x = param[1],
					y = param[2],
					z = param[3],
					radius = radius >= maxRange and radius or maxRange - radius,
				}
			end
			return true, false
		end
		return false
	end

	function gadget:UnitWeaponBurstEnd(unitID, unitDefID, unitTeam, weaponNum)
		local unitDefWeapon = UnitDefs[unitDefID].weapons[weaponNum]
		local weaponDefID = unitDefWeapon and unitDefWeapon.weaponDef
		if not weaponDefID or areaAttackWeaponByUnitDef[unitDefID] ~= weaponDefID then
			return
		end

		local commands = Spring.GetUnitCommands(unitID, 2)
		local attackCommand = commands and commands[1]
		if not attackCommand or not attackCommand.params or #attackCommand.params < 3 or not attackCommand.options then
			return
		end
		local commandTag = attackCommand.tag
		if attackCommand.id ~= CMD_ATTACK or not commandTag then
			return
		end

		local pendingAttack = finishedAttacks[unitID]
		if pendingAttack and pendingAttack.commandTag == commandTag then
			return
		end

		pendingShots[unitID] = nil
		local advanceAfterSalvos = groundAttackAfterSalvos[unitDefID]
		if attackCommand.options.internal then
			if not canAreaAttack[unitDefID] or not commands[2] or commands[2].id ~= CMD_AREA_ATTACK_GROUND then
				return
			end
		elseif advanceAfterSalvos <= 0 then
			return
		end

		local attack = activeAttacks[unitID]
		if not attack or attack.commandTag ~= commandTag then
			if not commands[2] then
				return
			end
			attack = {
				commandTag = commandTag,
				weaponDefID = weaponDefID,
				salvosLeft = math.max(advanceAfterSalvos, 1),
				params = attackCommand.params,
				options = attackCommand.options,
			}
			activeAttacks[unitID] = attack
		elseif attack.weaponDefID ~= weaponDefID then
			return
		end

		attack.salvosLeft = attack.salvosLeft - 1
		if attack.salvosLeft > 0 then
			return
		end

		activeAttacks[unitID] = nil
		-- Ground attacks are persistent when they are the last command. If
		-- another command follows, advance after the configured number of salvos.
		if not commands[2] then
			return
		end
		finishedAttacks[unitID] = attack
	end

	if not Script.SetWatchWeaponBurst then
		function gadget:ProjectileCreated(projectileID, ownerID, weaponDefID)
			if activeAttacks[ownerID] then
				return
			end

			local commandID, commandOptions, commandTag, _, _, targetZ = Spring.GetUnitCurrentCommand(ownerID)
			if commandID ~= CMD_ATTACK or targetZ == nil or math_bit_and(commandOptions, CMD_OPT_INTERNAL) == 0 then
				return
			end
			if Spring.GetUnitCurrentCommand(ownerID, 2) ~= CMD_AREA_ATTACK_GROUND then
				return
			end

			-- Poll weapon state after simulation instead of counting every projectile.
			activeAttacks[ownerID] = {
				commandTag = commandTag,
				checkFrame = Spring.GetGameFrame(),
			}
		end

	end

	function gadget:UnitCreated(u, ud, team)
		if canAreaAttack[ud] then
			Spring.InsertUnitCmdDesc(u, aadesc)
		end
	end

	function gadget:UnitDestroyed(unitID)
		activeAttacks[unitID] = nil
		finishedAttacks[unitID] = nil
		pendingShots[unitID] = nil
	end

	function gadget:Initialize()
		gadgetHandler:RegisterCMDID(CMD_AREA_ATTACK_GROUND)
		gadgetHandler:RegisterAllowCommand(CMD_AREA_ATTACK_GROUND)
		if Script.SetWatchWeaponBurst then
			for weaponDefID in pairs(areaAttackWeapons) do
				Script.SetWatchWeaponBurst(weaponDefID, true)
			end
		else
			local watched = {}
			for unitDefID in pairs(canAreaAttack) do
				local weaponDefID = areaAttackWeaponByUnitDef[unitDefID]
				if not watched[weaponDefID] then
					gadgetHandler:RegisterProjectile(weaponDefID)
					watched[weaponDefID] = true
				end
			end
			if not next(watched) then
				gadgetHandler:RemoveCallIn("ProjectileCreated")
			end
		end
	end
else -- UNSYNCED
	function gadget:Initialize()
		Spring.SetCustomCommandDrawData(CMD_AREA_ATTACK_GROUND, CMDTYPE.ICON_UNIT_OR_AREA, { 1, 0, 0, 0.8 }, true)
	end
end

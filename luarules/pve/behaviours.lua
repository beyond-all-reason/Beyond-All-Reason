-- behaviours.lua --------------------------------------------------------------
-- What a fight does to a unit of the PvE team: how much damage it deals and takes, and how it reacts to a hit.
-- A new reaction is a table in the behaviours of the spawn_defs file, and a function like retreat or charge.

local PveFormulas = require("luarules/pve/formulas")
local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

---@class PveReaction a row of behaviours.BERSERK
---@field chance number of each hit, 0 to 1
---@field distance number|nil elmos: from how far it charges
---@field teleport boolean|nil
---@field teleportcooldown number|nil seconds

---@class PveRetreat : PveReaction a row of behaviours.SKIRMISH or COWARD
---@field distance number elmos: how far it retreats

---@param pve PveContext
return function(pve)
	local GetUnitHealth = Spring.GetUnitHealth
	local GetUnitPosition = Spring.GetUnitPosition
	local GetUnitSeparation = Spring.GetUnitSeparation
	local SetUnitPosition = Spring.SetUnitPosition

	local mRandom = math.random
	local mathAtan2 = math.atan2
	local mathCeil = math.ceil
	local mathCos = math.cos
	local mathFloor = math.floor
	local mathSin = math.sin

	local CMD_MOVE = CMD.MOVE
	local CMD_STOP = CMD.STOP

	local REACTION_TIMEOUT = 2 -- seconds after a reaction in which hits on the same unit cause no other one
	local KEEPS_ORDER = 900 -- frames in which a unit that reacted gets no order from its squad
	local COWARD_HEALTH = 0.8 -- of its full health, it stays above that
	local DEFAULT_CHARGE_DISTANCE = 10000

	local config, behaviours = pve.config, pve.config.behaviours
	local mode = pve.mode
	local pveTeamID = pve.pveTeamID
	local bossIDs, isStatic = pve.bossIDs, pve.isStatic
	local unitReactionsTimeout = pve.unitReactionsTimeout
	local unitTeleportCooldown = pve.unitTeleportCooldown
	local unitCowardCooldown = pve.unitCowardCooldown

	---@type table<UnitDefID, PveRetreat?>
	local SKIRMISH = behaviours.SKIRMISH or {} -- retreats from a unit it has hit
	---@type table<UnitDefID, PveRetreat?>
	local COWARD = behaviours.COWARD or {} -- retreats from a unit that has hit it
	---@type table<UnitDefID, PveReaction?>
	local BERSERK = behaviours.BERSERK or {} -- goes to either of them
	local ALLOWFRIENDLYFIRE = behaviours.ALLOWFRIENDLYFIRE or {}

	--------------------------------------------------------------------------------
	-- Damage
	--------------------------------------------------------------------------------

	function pve.modifyDamage(unitID, unitDefID, unitTeam, damage, weaponDefID, attackerID, attackerDefID, attackerTeam)
		if unitTeam == pveTeamID then
			if attackerTeam == pveTeamID and not config.friendlyFire and not ALLOWFRIENDLYFIRE[attackerDefID] then
				return 0
			end
			damage = damage / config.healthMod
		end
		if attackerTeam == pveTeamID then
			damage = damage * config.damageMod
		end

		if bossIDs[unitID] then
			return pve.resistDamage(unitID, damage, weaponDefID, attackerDefID)
		elseif bossIDs[attackerID] then
			damage = damage * PveFormulas.damageByBossMult(pve.bossHealthPercentage)
		end
		return damage, 1
	end

	--------------------------------------------------------------------------------
	-- Reactions
	--------------------------------------------------------------------------------

	-- The unit jumps to x, z when it can and there is room for it, else it walks.
	local function moveOrTeleport(unitID, unitDefID, reaction, x, y, z, flatRadius)
		if
			reaction.teleport
			and (unitTeleportCooldown[unitID] or 0) < pve.frame
			and positionCheckLibrary.FlatAreaCheck(x, y, z, flatRadius, 30, false)
			and positionCheckLibrary.MapEdgeCheck(x, y, z, flatRadius)
			and positionCheckLibrary.OccupancyCheck(x, y, z, 64)
		then
			local fromX, fromY, fromZ = GetUnitPosition(unitID)
			GG.ScavengersSpawnEffectUnitDefID(unitDefID, fromX, fromY, fromZ)
			SetUnitPosition(unitID, x, z)
			pve.giveOrder(unitID, CMD_STOP)
			GG.ScavengersSpawnEffectUnitDefID(unitDefID, x, y, z)
			unitTeleportCooldown[unitID] = pve.frame + reaction.teleportcooldown * 30
		else
			pve.giveOrder(unitID, CMD_MOVE, x, y, z)
		end
		unitCowardCooldown[unitID] = pve.frame + KEEPS_ORDER
	end

	---@param reaction PveRetreat
	local function retreat(unitID, unitDefID, reaction, enemyID)
		local x, y, z = GetUnitPosition(unitID)
		local enemyX, _, enemyZ = GetUnitPosition(enemyID)
		if x and enemyX then
			local angle = mathAtan2(enemyX - x, enemyZ - z)
			local distance = mRandom(mathCeil(reaction.distance * 0.75), mathFloor(reaction.distance * 1.25))
			moveOrTeleport(
				unitID,
				unitDefID,
				reaction,
				x - mathSin(angle) * distance,
				y,
				z - mathCos(angle) * distance,
				64
			)
		end
	end

	---@param reaction PveReaction
	local function charge(unitID, unitDefID, reaction, enemyID)
		local x, y, z = GetUnitPosition(enemyID)
		local separation = GetUnitSeparation(unitID, enemyID)
		if x and separation and separation < (reaction.distance or DEFAULT_CHARGE_DISTANCE) then
			local spread = config.berserkSpread
			moveOrTeleport(
				unitID,
				unitDefID,
				reaction,
				x + mRandom(-spread, spread),
				y,
				z + mRandom(-spread, spread),
				128
			)
		end
	end

	function pve.onUnitDamaged(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
		if not attackerID or unitTeam == attackerTeam then
			return
		end
		local seconds = pve.gameSeconds
		if (unitReactionsTimeout[unitID] or 0) >= seconds - REACTION_TIMEOUT then
			return
		end

		if unitTeam == pveTeamID then
			if isStatic[unitDefID] then
				return
			end
			local coward, berserk = COWARD[unitDefID], BERSERK[unitDefID]
			if coward and mRandom() < coward.chance then
				unitReactionsTimeout[unitID] = seconds
				local health, maxHealth = GetUnitHealth(unitID)
				local isHurt = health and health < maxHealth * COWARD_HEALTH
				if isHurt and not (mode.isBusy and mode.isBusy(unitID)) then
					retreat(unitID, unitDefID, coward, attackerID)
				end
			elseif berserk and mRandom() < berserk.chance then
				unitReactionsTimeout[unitID] = seconds
				charge(unitID, unitDefID, berserk, attackerID)
			end
		elseif attackerTeam == pveTeamID then
			---@cast attackerDefID UnitDefID
			if isStatic[attackerDefID] then
				return
			end
			local skirmish, berserk = SKIRMISH[attackerDefID], BERSERK[attackerDefID]
			if skirmish and mRandom() < skirmish.chance then
				unitReactionsTimeout[unitID] = seconds
				retreat(attackerID, attackerDefID, skirmish, unitID)
			elseif berserk and mRandom() < berserk.chance then
				unitReactionsTimeout[unitID] = seconds
				charge(attackerID, attackerDefID, berserk, unitID)
			end
		end
	end
end

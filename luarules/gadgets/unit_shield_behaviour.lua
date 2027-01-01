local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Shield Behaviour",
		desc = "Overrides default shield engine behavior.",
		author = "SethDGamre",
		layer = -10, -- provides GG.Shields interface for scripted weapon types
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

---@alias ShieldPreDamagedCallback fun(projectileID:ProjectileID, attackerID:UnitID, shieldWeaponIndex:integer, shieldUnitID:UnitID, bounceProjectile:boolean, beamWeaponIndex:integer?, beamUnitID:UnitID?, startX:number?, startY:number?, startZ:number?, hitX:number, hitY:number, hitZ:number): boolean? (default := `false`)

local mathMax = math.max
local mathMin = math.min
local pairs = pairs
local next = next
local ipairs = ipairs

local spGetUnitShieldState = Spring.GetUnitShieldState
local spSetUnitShieldState = Spring.SetUnitShieldState

local SHIELDSTATE_DISABLED = 0
local SHIELDSTATE_ENABLED = 1

local armorTypeShields = Game.armorTypes.shields

local originalShieldDamages = table.new(#WeaponDefs, 1) -- [0] goes into hash part
local scriptedShieldEntries = {} ---@type [table, function][]

local function registerScriptedShieldEntry(projectileTbl, callback)
	local index
	for i = 1, #scriptedShieldEntries do
		if scriptedShieldEntries[i][1] == projectileTbl then
			index = i
			break
		end
	end
	if index then
		if callback then
			scriptedShieldEntries[index][2] = callback
		else
			table.remove(scriptedShieldEntries, index)
		end
	elseif callback then
		scriptedShieldEntries[#scriptedShieldEntries + 1] = { projectileTbl, callback }
	end
end

-- Shield attributes

local SHIELD_STATS_INTERVAL = math.round(0.5 * Game.gameSpeed, 0)

local unitShieldWeapon = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	for index, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		if weaponDef and (weaponDef.shieldPower or 0) > 0 then
			unitShieldWeapon[unitDefID] = { number = index, power = weaponDef.shieldPower }
			break
		end
	end
end

local unitShieldLimits = {} ---@type table<UnitID, { number: integer, cap: number }?>

---@param unitID UnitID
---@param maxPower number? A nil restores the weapondef's own shield power.
local function setShieldMaxPower(unitID, maxPower)
	local shield = unitShieldWeapon[Spring.GetUnitDefID(unitID)]
	if not shield or not maxPower or maxPower >= shield.power then
		unitShieldLimits[unitID] = nil
		return
	end
	unitShieldLimits[unitID] = { number = shield.number, cap = maxPower }
end

local function limitShieldStats()
	for unitID, capped in pairs(unitShieldLimits) do
		local enabled, power = Spring.GetUnitShieldState(unitID, capped.number)
		if power and power > capped.cap then
			Spring.SetUnitShieldState(unitID, capped.number, capped.cap)
		end
	end
end

-- Some modoptions require engine shield behaviors (namely their bounce/repulsion effects):

if Spring.GetModOptions().experimentalshields:find("bounce") then
	for weaponDefID = 0, #WeaponDefs do
		local weaponDef = WeaponDefs[weaponDefID]
		originalShieldDamages[weaponDefID] = weaponDef.damages and weaponDef.damages[armorTypeShields] or 0
	end

	---Pass a `weaponDefID` instead of a `damage` for shield damage to be determined for you.
	---@param shieldUnitID UnitID
	---@param damage number
	---@param weaponDefID nil
	---@return boolean exhausted The damage was mitigated, in full, by the shield.
	---@return number damageDone The amount of damage done to the targeted shield.
	---@overload fun(shieldUnitID: UnitID, damage: nil, weaponDefID: WeaponDefID): boolean, number
	local function addEngineShieldDamage(shieldUnitID, damage, weaponDefID)
		local state, power = spGetUnitShieldState(shieldUnitID)

		if state == SHIELDSTATE_ENABLED and power > 0 then
			if not damage then
				damage = originalShieldDamages[weaponDefID] or 0 -- to handle envDamageTypes
			end

			spSetUnitShieldState(shieldUnitID, mathMax(0, power - damage))

			if power >= damage then
				return true, damage
			else
				return false, power
			end
		else
			return false, 0
		end
	end

	local function doShieldPreDamaged(
		self,
		projectileID,
		attackerID,
		shieldWeaponIndex,
		shieldUnitID,
		bounceProjectile,
		beamWeaponIndex,
		beamUnitID,
		startX,
		startY,
		startZ,
		hitX,
		hitY,
		hitZ
	)
		for i = 1, #scriptedShieldEntries do
			local entry = scriptedShieldEntries[i]
			local lookup = entry[1]
			local callback = entry[2]
			if lookup[projectileID] then
				if
					callback(
						projectileID,
						attackerID,
						shieldWeaponIndex,
						shieldUnitID,
						bounceProjectile,
						beamWeaponIndex,
						beamUnitID,
						startX,
						startY,
						startZ,
						hitX,
						hitY,
						hitZ
					)
				then
					return true
				end
			end
		end
	end

	---Add a scripted weapon type to be handled by the shield behaviour gadget.
	---@param projectileTbl table [projectileID] := true
	---@param callback ShieldPreDamagedCallback? accepting the ShieldPreDamaged args (excluding self-ref), returning `true` when consuming the event
	local function registerShieldPreDamaged(projectileTbl, callback)
		if #scriptedShieldEntries == 0 then
			gadget.ShieldPreDamaged = doShieldPreDamaged
			gadgetHandler:UpdateCallIn("ShieldPreDamaged")
		end
		registerScriptedShieldEntry(projectileTbl, callback)
	end

	---Stand-in for the sphere queries, which engine shields do not support.
	---@return UnitID[] shieldUnits Always empty.
	---@return integer count Always `0`.
	local function getEmptyResultSet()
		return {}, 0
	end

	function gadget:GameFrame(frame)
		if frame % SHIELD_STATS_INTERVAL == 0 then
			limitShieldStats()
		end
	end

	function gadget:UnitDestroyed(unitID)
		unitShieldLimits[unitID] = nil
	end

	function gadget:Initialize()
		GG.Shields = {}
		GG.Shields.SetUnitShieldMaxPower = setShieldMaxPower
		GG.Shields.AddShieldDamage = addEngineShieldDamage
		GG.Shields.DamageToShields = originalShieldDamages
		GG.Shields.RegisterShieldPreDamaged = registerShieldPreDamaged
		GG.Shields.GetUnitShieldState = spGetUnitShieldState
		-- FIXME: The shields api does not have full coverage for engine/bounce shields.
		---Not supported for engine shields; always returns nothing.
		---@type fun(shieldUnitID: UnitID): number?, number?, number?, number?
		GG.Shields.GetUnitShieldPosition = function() end
		GG.Shields.GetShieldUnitsInSphere = getEmptyResultSet
		GG.Shields.GetBlockingShieldUnits = getEmptyResultSet
		GG.Shields.GetCoveringShieldUnits = getEmptyResultSet
		---Not supported for engine shields; always returns `false`.
		---@type fun(x: number, y: number, z: number, shieldUnitID: UnitID): boolean
		GG.Shields.IsInShield = function()
			return false
		end -- unfortunate
	end

	return -- do not load custom shields gadget
end

-- Otherwise, this gadget overrides all shield behaviors with game-side shields:

---- Optional weapon customParam ----
-- shield_aoe_penetration = bool, when true, the weapon damages units covered by shields

-- this defines what amount of the total damage a unit deals qualifies as a direct hit for units that are in the vague areas between covered and not covered by shields (typically on edges or sticking out partially)
local directHitQualifyingMultiplier = 0.95

-- the minimum number of frames before the shield is allowed to turn back on. Extra regenerated shield charge is applied to the shield when it comes back online.
local minDownTime = 1 * Game.gameSpeed

-- The maximum number of frames a shield is allowed to be offline from overkill. This is to handle very, very high single-attack damage which would otherwise cripple the shield for multiple minutes.
local maxDownTime = 20 * Game.gameSpeed

-- Arbitrary large value used to ensure shield does not reactivate before we want it to, but using math.huge causes shield to instantly reactivate.
local engineRechargeDelayToDisable = 60 * Game.gameSpeed

local shieldOnUnitRulesParamIndex = 531313
local INLOS = { inlos = true }

local mathCeil = math.ceil
local distanceSquared = math.distance3dSquared

local spSetUnitShieldRechargeDelay = Spring.SetUnitShieldRechargeDelay
local spDeleteProjectile = Spring.DeleteProjectile
local spGetProjectileDefID = Spring.GetProjectileDefID
local spGetProjectileTeamID = Spring.GetProjectileTeamID
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitWeaponVectors = Spring.GetUnitWeaponVectors
local spGetUnitsInSphere = Spring.GetUnitsInSphere
local spGetProjectilesInSphere = Spring.GetProjectilesInSphere
local spAreTeamsAllied = Spring.AreTeamsAllied
local spGetUnitIsActive = Spring.GetUnitIsActive
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitIsStunned = Spring.GetUnitIsStunned
local spUseUnitResource = Spring.UseUnitResource
local spSetUnitRulesParam = Spring.SetUnitRulesParam
local spGetUnitArmored = Spring.GetUnitArmored

local unitDefWeaponDefs = {}
local shieldUnitDefs = {}
local shieldUnitsData = {}
local armoredUnitDefs = {}
local explosionLatency = {} -- [weaponDefID] = frames until its last delayed damage
local forceDeleteWeapons = {}
local highestWeapDefDamages = {}
local weaponIgnoreCoverage = {}
local destroyedUnitData = {}
local unitDefIDCache = {}
local unitCoverages = {} -- [unitID] = {[shieldUnitID] = true, ...}
local shieldCoverages = {} -- [shieldUnitID] = {[unitID] = true, ...}
local shieldsNeedingUpdate = {} -- shields that are disabled or recovering from overkill
local projectileIgnoreCoverage = {}
local projectileExplosions = {} -- [projectileID] = { x, y, z, team, weaponDefID, frame, wasStopped }
local projectileStoppedByShield = {} -- [projectileID] = gameFrame
local expiredExplosions = {}

local gameFrame = 0
local hasDestroyedData = false

for weaponDefID = 0, #WeaponDefs do
	local weaponDef = WeaponDefs[weaponDefID] ---@type table

	if weaponDef.type == "Flame" then -- flame projectiles aren't deleted when striking the shield. For compatibility with shield blocking type overrides.
		forceDeleteWeapons[weaponDefID] = weaponDef
	end

	if weaponDef.customParams.shield_aoe_penetration then
		weaponIgnoreCoverage[weaponDefID] = true
	end

	if weaponDef.customParams.beamtime_damage_reduction_multiplier then
		local base = weaponDef.customParams.shield_damage or 0
		local multiplier = weaponDef.customParams.beamtime_damage_reduction_multiplier
		originalShieldDamages[weaponDefID] = mathCeil(base * multiplier)
	else
		originalShieldDamages[weaponDefID] = tonumber(weaponDef.customParams.shield_damage or 0) or 0
	end

	local highestDamage = 0
	if weaponDef.damages then
		for type, damage in ipairs(weaponDef.damages) do
			if damage > highestDamage then
				highestDamage = damage
			end
		end
	end

	--this section calculates the rough amount of damage required to be considered a "direct hit", which assumes it didn't happen from AOE reaching inside shield.
	local beamtimeReductionMultiplier = 1
	local minIntensity = 1
	if weaponDef.beamtime and weaponDef.beamtime < 1 then
		local minimumMinIntensity = 0.5
		local minIntensity = weaponDef.minIntensity or minimumMinIntensity
		minIntensity = mathMax(minIntensity, minimumMinIntensity)
		-- This splits up the damage of hitscan weapons over the duration of beamtime, as each frame counts as a hit in ShieldPreDamaged() callin
		-- Math.floor is used to sheer off the extra digits of the number of frames that the hits occur
		beamtimeReductionMultiplier = 1 / math.floor(weaponDef.beamtime * Game.gameSpeed)
	end

	local minimumMinIntensity = 0.65 --impirically tested to work the majority of the time with normal damage falloff.
	local hasDamageFalloff = false
	local damageFalloffUnitTypes = {
		BeamLaser = true,
		Flame = true,
		LaserCannon = true,
		LightningCannon = true,
	}
	if damageFalloffUnitTypes[weaponDef.type] then
		hasDamageFalloff = true
	end

	if weaponDef.minIntensity and hasDamageFalloff then
		minIntensity = mathMax(minimumMinIntensity, weaponDef.minIntensity)
	end

	highestWeapDefDamages[weaponDefID] = highestDamage
		* beamtimeReductionMultiplier
		* minIntensity
		* directHitQualifyingMultiplier

	-- See DIRECT_EXPLOSION_DAMAGE_SPEED_SCALE
	explosionLatency[weaponDefID] = mathMax(math.floor(weaponDef.damageAreaOfEffect / weaponDef.explosionSpeed) - 3, 0)
end

for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.shield_radius then
		local data = {}
		data.shieldRadius = tonumber(unitDef.customParams.shield_radius)

		for i, weaponsData in pairs(unitDef.weapons) do
			local wDefData = WeaponDefs[weaponsData.weaponDef]
			if wDefData.shieldPowerRegen and wDefData.shieldPowerRegen > 0 then
				data.shieldWeaponNumber = i
				data.shieldPowerRegen = wDefData.shieldPowerRegen
				data.shieldPowerRegenEnergy = wDefData.shieldPowerRegenEnergy
			end
		end
		shieldUnitDefs[unitDefID] = data
	end

	if unitDef.armoredMultiple and unitDef.armoredMultiple < 1 and unitDef.armoredMultiple > 0 then
		armoredUnitDefs[unitDefID] = unitDef.armoredMultiple
	end

	-- Pre-cache weapon slot -> weaponDefID for beam weapon lookups in ShieldPreDamaged
	local weapons = unitDef.weapons
	if weapons then
		local wCache = {}
		local hasWeapons = false
		for i, weaponsData in pairs(weapons) do
			wCache[i] = weaponsData.weaponDef
			hasWeapons = true
		end
		if hasWeapons then
			unitDefWeaponDefs[unitDefID] = wCache
		end
	end
end

----local functions----

local function getUnitShieldWeaponPosition(shieldUnitID, unitData)
	if unitData.x then
		return unitData.x, unitData.y, unitData.z, unitData.radius -- from dead unit
	elseif unitData.shieldWeaponNumber then
		local x, y, z = spGetUnitWeaponVectors(shieldUnitID, unitData.shieldWeaponNumber)
		return x, y, z, unitData.radius
	else
		-- The unit may have died without ever receiving shield damage, so has no weapon number.
		-- TODO: But why is that even a thing? This is not a significant obstacle to overcome.
		local x, y, z = spGetUnitPosition(shieldUnitID, true)
		return x, y, z, unitData.radius
	end
end

-- A stunned shield has shieldEnabled = false; one that was switched off can keep it until the next full scan.
local function isShieldUp(shieldUnitID, unitData)
	return unitData.shieldEnabled and (unitData.x ~= nil or spGetUnitIsActive(shieldUnitID)) -- x is set on dead units
end

local function removeCoveredUnits(shieldUnitID)
	local covered = shieldCoverages[shieldUnitID]
	if covered then
		for unitID in pairs(covered) do
			local shieldSet = unitCoverages[unitID]
			if shieldSet then
				shieldSet[shieldUnitID] = nil
				if not next(shieldSet) then
					unitCoverages[unitID] = nil
				end
			end
			covered[unitID] = nil -- clear for table reuse
		end
		shieldCoverages[shieldUnitID] = nil
	end
end

local function setCoveredUnits(shieldUnitID)
	local oldCovered = shieldCoverages[shieldUnitID]
	removeCoveredUnits(shieldUnitID)

	local shieldData = shieldUnitsData[shieldUnitID]
	if not shieldData then
		return
	end

	local x, y, z, radius = getUnitShieldWeaponPosition(shieldUnitID, shieldData)
	if not x then
		return
	end

	local unitsTable = spGetUnitsInSphere(x, y, z, radius)
	local covered = oldCovered or {} -- reuse cleared table to reduce GC
	for i = 1, #unitsTable do
		local unitID = unitsTable[i]
		local shieldSet = unitCoverages[unitID]
		if not shieldSet then
			shieldSet = {}
			unitCoverages[unitID] = shieldSet
		end
		shieldSet[shieldUnitID] = true
		covered[unitID] = true
	end
	shieldCoverages[shieldUnitID] = covered

	shieldData.shieldCoverageChecked = true
end

function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	if shieldUnitsData[unitID] then
		shieldUnitsData[unitID].team = unitTeam
	end
end

----main logic----

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	local data = shieldUnitDefs[unitDefID]
	if data then
		shieldUnitsData[unitID] = {
			shieldPowerRegen = data.shieldPowerRegen,
			shieldPowerRegenEnergy = data.shieldPowerRegenEnergy,
			shieldWeaponNumber = data.shieldWeaponNumber, -- This is replaced with the real shieldWeaponNumber as soon as the shield is damaged
			radius = data.shieldRadius,
			shieldEnabled = false, -- Virtualized enabled/disabled state until engine equivalent is changed
			shieldDamage = 0, -- This stores the value of damages populated in ShieldPreDamaged(), then applied in GameFrame() all at once
			shieldCoverageChecked = false, -- Used to prevent expensive unit coverage checks being performed more than once per cycle
			overKillDamage = 0,
			shieldDownTime = 0,
			maxDownTime = 0,
		}
		destroyedUnitData[unitID] = nil -- Handle (maybe) units being recreated and reusing their original ID
		shieldsNeedingUpdate[unitID] = true -- starts disabled, needs activation on next 30-frame tick
	end

	-- Increases performance by reducing global unitDefID lookups
	unitDefIDCache[unitID] = unitDefID
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	local unitData = shieldUnitsData[unitID]
	if unitData then
		unitShieldLimits[unitID] = nil
		shieldUnitsData[unitID] = nil
		shieldsNeedingUpdate[unitID] = nil
		removeCoveredUnits(unitID)
		-- Keep shield data for one frame, since the shieldsrework delays updates until then.
		destroyedUnitData[unitID] = unitData
		hasDestroyedData = true
		unitData.shieldEnabled = isShieldUp(unitID, unitData)
		unitData.x, unitData.y, unitData.z = getUnitShieldWeaponPosition(unitID, unitData)
		-- ! Prevent a possible error here, it seems shields are cleaned up faster than unit weapons:
		local success, state, power = pcall(spGetUnitShieldState, unitID, unitData.shieldWeaponNumber)
		unitData.power = (success and state == 1 and power) or unitData.power or 0
	end
	-- Clean up coverage tracking for any destroyed unit (shield or not)
	unitCoverages[unitID] = nil
	unitDefIDCache[unitID] = nil
end

-- ProjectileCreated/ProjectileDestroyed intentionally not used.
-- Maintaining a cache for every projectile in the game is more expensive
-- than calling spGetProjectileDefID only when a projectile actually hits a shield.

local function takeShieldDown(unitID, unitData)
	unitData.shieldEnabled = false
	unitData.shieldCoverageChecked = false
	spSetUnitRulesParam(unitID, shieldOnUnitRulesParamIndex, 0, INLOS)
	removeCoveredUnits(unitID)
	shieldsNeedingUpdate[unitID] = true
end

local function suspendShield(unitID, unitData)
	-- Dummy shield disable via recharge delay. The engine does not support our "downtime" approach.
	spSetUnitShieldRechargeDelay(unitID, unitData.shieldWeaponNumber, engineRechargeDelayToDisable)

	spSetUnitShieldState(unitID, unitData.shieldWeaponNumber, false)
	unitData.shieldDownTime = gameFrame + minDownTime
	unitData.maxDownTime = gameFrame + maxDownTime
	takeShieldDown(unitID, unitData)
end

local function activateShield(unitID, unitData)
	unitData.shieldEnabled = true
	shieldsNeedingUpdate[unitID] = nil
	spSetUnitRulesParam(unitID, shieldOnUnitRulesParamIndex, 1, INLOS)
	spSetUnitShieldRechargeDelay(unitID, unitData.shieldWeaponNumber, 0)

	-- Allow projectiles already in the shield to damage units within the radius.
	local x, y, z, radius = getUnitShieldWeaponPosition(unitID, unitData)
	local projectiles = spGetProjectilesInSphere(x, y, z, radius)
	for i = 1, #projectiles do
		projectileIgnoreCoverage[projectiles[i]] = true
	end

	setCoveredUnits(unitID)
end

local function tryActivateShield(unitID, unitData)
	if not spGetUnitIsActive(unitID) or spGetUnitIsStunned(unitID) then
		return
	end

	if unitData.shieldDownTime < gameFrame and unitData.overKillDamage >= 0 then
		if unitData.overKillDamage > 0 then
			spSetUnitShieldState(unitID, unitData.shieldWeaponNumber, unitData.overKillDamage)
			unitData.overKillDamage = 0
		end
		activateShield(unitID, unitData)
	elseif unitData.maxDownTime < gameFrame then
		activateShield(unitID, unitData)
		unitData.overKillDamage = 0
	end
end

function gadget:UnitStunned(unitID, unitDefID, unitTeam, stunned)
	local shieldData = shieldUnitsData[unitID]
	if not shieldData or shieldData.shieldEnabled ~= stunned then
		return
	end

	if stunned then
		takeShieldDown(unitID, shieldData)
	else
		tryActivateShield(unitID, shieldData)
	end
end

-- Projectile IDs are reused, so most explosion records can belong to an earlier projectile.
-- This is more frequent than you might expect, though the engine recycles IDs slowly, mostly.
-- Explosion speeds in current BAR can take at most 24 frames to deal delayed damages.
local function getExplosionFromSource(weaponDefID, projectileID)
	local explosion = projectileExplosions[projectileID]
	if
		explosion
		and (explosion.weaponDefID == weaponDefID and gameFrame - explosion.frame <= explosionLatency[weaponDefID])
	then
		return explosion
	end
end

local function isExplosionInShield(explosion, shieldUnitID)
	local x, y, z, radius = getUnitShieldWeaponPosition(shieldUnitID, shieldUnitsData[shieldUnitID])
	return x and distanceSquared(explosion.x, explosion.y, explosion.z, x, y, z) < radius * radius
end

local function shieldNegatesDamageCheck(unitID, unitTeam, attackerID, attackerTeam, weaponDefID, projectileID)
	local explosion = getExplosionFromSource(weaponDefID, projectileID)
	local sourceTeam = explosion ~= nil and explosion.team or attackerTeam
	-- Empty shield lists are nil'd out, so existence implies non-empty
	if sourceTeam and not spAreTeamsAllied(unitTeam, sourceTeam) then
		local unitShields = unitCoverages[unitID]
		local attackerShields = unitCoverages[attackerID]
		local wasStopped = explosion ~= nil and explosion.wasStopped
		for shieldUnitID in pairs(unitShields) do
			local isSourceInShield
			if wasStopped then
				isSourceInShield = false
			elseif explosion then
				isSourceInShield = isExplosionInShield(explosion, shieldUnitID)
			else
				isSourceInShield = attackerShields and attackerShields[shieldUnitID]
			end
			-- Shields are smart and stop only non-allied projectiles. This stops only non-allied explosions, too.
			if
				not isSourceInShield
				and not spAreTeamsAllied(sourceTeam, spGetUnitTeam(shieldUnitID))
				and spGetUnitIsActive(shieldUnitID)
			then
				return true
			end
		end
	end

	return false
end

-- Repeating areas have the unusual distinction of being blocked only in the initial explosion,
-- and then being repeatably-blocked only by the same shields (iff active) from that point on.

GG.EnvAreaWeapons = GG.EnvAreaWeapons or {}
GG.InTimedDamageArea = GG.InTimedDamageArea or {}

local areaWeaponDefID = GG.EnvAreaWeapons -- the repeating parts of damaging area weapons
local currentArea = GG.InTimedDamageArea -- has only a current entry, where [1] := area|nil

local function isAreaBlocked(unitID)
	local areaCoverage = currentArea[1].suppressed -- unlikely
	if areaCoverage then
		local unitCoverage = unitCoverages[unitID] -- guaranteed
		for i = 1, #areaCoverage do
			if unitCoverage[areaCoverage[i]] and spGetUnitIsActive(areaCoverage[i]) then
				return true
			end
		end
	end
	return false
end

local shieldUnitsTotalCount = 0
local shieldUnitIndex = {}
local shieldCheckFlags = {}
local lastShieldCheckedIndex = 1
local shieldCheckChunkSize = 10
local shieldCheckEndIndex = 1

function gadget:GameFrame(frame)
	gameFrame = frame

	if frame % SHIELD_STATS_INTERVAL == 0 then
		limitShieldStats()
	end

	for shieldUnitID, _ in pairs(shieldCheckFlags) do
		local shieldData = shieldUnitsData[shieldUnitID] --zzz for some reason the shield orb isn't disappearing sometimes when big damage

		--apply shield damages
		if shieldData then
			if shieldData.shieldDamage > 0 then
				local enabledState, shieldPower = spGetUnitShieldState(shieldUnitID)
				shieldPower = shieldPower - shieldData.shieldDamage

				if shieldPower < 0 then
					shieldData.overKillDamage = shieldPower --stored as a negative value
					shieldPower = 0
				end

				spSetUnitShieldState(shieldUnitID, shieldData.shieldWeaponNumber, shieldPower)
				shieldData.shieldDamage = 0

				if shieldPower <= 0 then
					suspendShield(shieldUnitID, shieldData)
				end
			else
				shieldData.shieldDamage = 0
			end
			shieldCheckFlags[shieldUnitID] = nil
		end
	end

	-- Process only shields needing attention (disabled / recovering) every 30 frames
	if frame % 30 == 0 and next(shieldsNeedingUpdate) then
		for shieldUnitID in pairs(shieldsNeedingUpdate) do
			local shieldData = shieldUnitsData[shieldUnitID]
			if shieldData then
				local shieldActive = spGetUnitIsActive(shieldUnitID)

				if shieldActive then
					-- A stunned shield still works off its overkill, but gains no charge beyond that.
					local overKillDamage = shieldData.overKillDamage
					if overKillDamage < 0 or (overKillDamage > 0 and not spGetUnitIsStunned(shieldUnitID)) then
						local usedEnergy = spUseUnitResource(shieldUnitID, "e", shieldData.shieldPowerRegenEnergy)
						if usedEnergy then
							shieldData.overKillDamage = shieldData.overKillDamage + shieldData.shieldPowerRegen
						end
					end
				else
					--if shield is manually turned off, set shield charge to 0
					spSetUnitShieldState(shieldUnitID, shieldData.shieldWeaponNumber, 0)
				end

				tryActivateShield(shieldUnitID, shieldData)
			else
				shieldsNeedingUpdate[shieldUnitID] = nil
			end
		end
	end

	-- Infrequent full scan: catch manually-toggled shields
	if frame % 90 == 15 then
		for shieldUnitID, shieldData in pairs(shieldUnitsData) do
			if not spGetUnitIsActive(shieldUnitID) then
				spSetUnitShieldState(shieldUnitID, shieldData.shieldWeaponNumber, 0)
				if shieldData.shieldEnabled then
					takeShieldDown(shieldUnitID, shieldData)
				end
			end
		end
	end

	if frame % 90 == 0 then
		local count = 0
		for shieldUnitID in pairs(shieldUnitsData) do
			count = count + 1
			shieldUnitIndex[count] = shieldUnitID
		end
		-- Clear stale entries from previous rebuild if the list shrank
		for i = count + 1, shieldUnitsTotalCount do
			shieldUnitIndex[i] = nil
		end
		shieldUnitsTotalCount = count

		shieldCheckChunkSize = mathMax(mathCeil(count / 4), 1)

		-- Periodic cleanup of projectile coverages (projectiles are short-lived)
		for proID in pairs(projectileIgnoreCoverage) do
			projectileIgnoreCoverage[proID] = nil
		end
		for proID, explosion in pairs(projectileExplosions) do
			if gameFrame - explosion.frame > explosionLatency[explosion.weaponDefID] then
				projectileExplosions[proID] = nil
				expiredExplosions[#expiredExplosions + 1] = explosion -- reuse tables
			end
		end
		for proID in pairs(projectileStoppedByShield) do
			projectileStoppedByShield[proID] = nil
		end
	end

	if frame % 11 == 7 then
		for i = lastShieldCheckedIndex, shieldCheckEndIndex do
			local shieldUnitID = shieldUnitIndex[i]
			local shieldData = shieldUnitsData[shieldUnitID]

			if shieldData then
				if not shieldData.shieldCoverageChecked then
					if shieldData.shieldEnabled then
						setCoveredUnits(shieldUnitID)
					else
						removeCoveredUnits(shieldUnitID)
					end
				end

				shieldData.shieldCoverageChecked = false
			end
		end

		lastShieldCheckedIndex = shieldCheckEndIndex + 1

		if lastShieldCheckedIndex > shieldUnitsTotalCount then
			lastShieldCheckedIndex = 1
		end
		shieldCheckEndIndex = mathMin(lastShieldCheckedIndex + shieldCheckChunkSize - 1, shieldUnitsTotalCount)
	end

	if hasDestroyedData then
		local dud = destroyedUnitData
		for unitID in pairs(dud) do
			dud[unitID] = nil
		end
		hasDestroyedData = false
	end
end

function gadget:UnitPreDamaged(
	unitID,
	unitDefID,
	unitTeam,
	damage,
	paralyzer,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	if not unitCoverages[unitID] or weaponIgnoreCoverage[weaponDefID] or projectileIgnoreCoverage[projectileID] then
		return
	end

	local directHitThreshold = highestWeapDefDamages[weaponDefID]
	if directHitThreshold then
		local armoredMultiple = armoredUnitDefs[unitDefID]
		if armoredMultiple and spGetUnitArmored(unitID) then
			directHitThreshold = directHitThreshold * armoredMultiple
		end
		if damage >= directHitThreshold then
			return
		end
	end

	if weaponDefID < 0 and areaWeaponDefID[weaponDefID] then
		if isAreaBlocked(unitID) then
			return 0, 0
		end
		return
	end

	if shieldNegatesDamageCheck(unitID, unitTeam, attackerID, attackerTeam, weaponDefID, projectileID) then
		return 0, 0
	end
end

function gadget:Explosion(weaponDefID, x, y, z, attackerID, projectileID)
	if projectileID > -1 and next(shieldUnitsData) then
		local explosion = projectileExplosions[projectileID]
		if not explosion then
			local expiredCount = #expiredExplosions
			explosion = expiredExplosions[expiredCount] or {}
			expiredExplosions[expiredCount] = nil
			projectileExplosions[projectileID] = explosion
		end
		explosion.x = x
		explosion.y = y
		explosion.z = z
		explosion.team = spGetProjectileTeamID(projectileID)
		explosion.weaponDefID = weaponDefID
		explosion.frame = gameFrame
		explosion.wasStopped = projectileStoppedByShield[projectileID] == gameFrame
	end
end

function gadget:ShieldPreDamaged(
	proID,
	proOwnerID,
	shieldWeaponNum,
	shieldUnitID,
	bounceProjectile,
	beamEmitterWeaponNum,
	beamEmitterUnitID,
	startX,
	startY,
	startZ,
	hitX,
	hitY,
	hitZ
)
	local weaponDefID
	local shieldData = shieldUnitsData[shieldUnitID]
	if not shieldData or not isShieldUp(shieldUnitID, shieldData) then
		return true
	end

	if shieldWeaponNum and not shieldData.shieldWeaponNumber then
		shieldData.shieldWeaponNumber = shieldWeaponNum
	end

	-- Process scripted weapon types first (dgun, cluster, overpen, area timed). These can override any behaviors, potentially.
	for i = 1, #scriptedShieldEntries do
		local entry = scriptedShieldEntries[i]
		local lookup = entry[1]
		local callback = entry[2]
		if lookup[proID] then -- TODO: filtering for beam weapons (projectileID == -1) is not especially effective here.
			if
				callback(
					proID,
					proOwnerID,
					shieldWeaponNum,
					shieldUnitID,
					bounceProjectile,
					beamEmitterWeaponNum,
					beamEmitterUnitID,
					startX,
					startY,
					startZ,
					hitX,
					hitY,
					hitZ
				)
			then
				return true
			end
		end
	end

	-- proID isn't nil if hitscan weapons are used, it's actually -1.
	if proID > -1 then
		weaponDefID = spGetProjectileDefID(proID)
		projectileStoppedByShield[proID] = gameFrame
		local newShieldDamage = originalShieldDamages[weaponDefID] or 0
		shieldData.shieldDamage = shieldData.shieldDamage + newShieldDamage
		if forceDeleteWeapons[weaponDefID] then
			-- Flame projectiles aren't destroyed when they hit shields, so need to delete manually
			spDeleteProjectile(proID)
		end
	elseif beamEmitterUnitID then
		local beamEmitterUnitDefID = unitDefIDCache[beamEmitterUnitID]

		if not beamEmitterUnitDefID then
			return false
		end

		local weapons = unitDefWeaponDefs[beamEmitterUnitDefID]
		if not weapons then
			return false
		end
		weaponDefID = weapons[beamEmitterWeaponNum]
		if not weaponDefID then
			return false
		end
		shieldData.shieldDamage = (shieldData.shieldDamage + originalShieldDamages[weaponDefID])
	end

	shieldCheckFlags[shieldUnitID] = true

	if shieldData.shieldEnabled then
		if not shieldData.shieldCoverageChecked and not weaponIgnoreCoverage[weaponDefID] then
			setCoveredUnits(shieldUnitID)
		end
	else
		removeCoveredUnits(shieldUnitID)
	end
end

-- Gadget interface methods ----------------------------------------------------

---@param shieldUnitID UnitID
---@return integer state 0 := DISABLED, 1 := ENABLED
---@return number shieldHealthRemaining including the (hidden) damage done this frame so far
local function getUnitShieldState(shieldUnitID)
	local unitData = shieldUnitsData[shieldUnitID] or destroyedUnitData[shieldUnitID]
	if unitData and isShieldUp(shieldUnitID, unitData) then
		local power
		if spGetUnitIsDead(shieldUnitID) == false then
			_, power = spGetUnitShieldState(shieldUnitID, unitData.shieldWeaponNumber)
		else
			power = unitData.power
		end
		-- Damage is applied late in the rework, effectively giving infinite HP for one frame.
		-- Still, we report that the shield is enabled (1), and its "actual" power remaining.
		return SHIELDSTATE_ENABLED, power and mathMax(power - unitData.shieldDamage, 0) or -1
	else
		return SHIELDSTATE_DISABLED, 0
	end
end

---Pass a `weaponDefID` instead of a `damage` for shield damage to be determined for you.
---@param shieldUnitID UnitID
---@param damage number
---@param weaponDefID nil
---@return boolean exhausted The damage was mitigated, in full, by the shield.
---@return number damageDone The amount of damage done to the targeted shield.
---@overload fun(shieldUnitID: UnitID, damage: nil, weaponDefID: WeaponDefID): boolean, number
local function addCustomShieldDamage(shieldUnitID, damage, weaponDefID)
	local state, power = getUnitShieldState(shieldUnitID) -- because the unit can be dead

	if state == SHIELDSTATE_ENABLED and power > 0 then
		local shieldData = shieldUnitsData[shieldUnitID] or destroyedUnitData[shieldUnitID]

		if not damage then
			damage = originalShieldDamages[weaponDefID] or 0
		end

		shieldData.shieldDamage = shieldData.shieldDamage + damage
		shieldCheckFlags[shieldUnitID] = true

		-- NB: The decision to delete the projectile is left up to the calling gadget.
		if power >= damage then
			return true, damage
		else
			return false, power
		end
	end

	return false, 0
end

---@param shieldUnitID UnitID
---@return number? x xyz, emitter point of the shield weapon
---@return number? y
---@return number? z
---@return number? shieldRadius though the shield may be inactive
local function getUnitShieldPosition(shieldUnitID)
	local unitData = shieldUnitsData[shieldUnitID] or destroyedUnitData[shieldUnitID]
	if unitData then
		return getUnitShieldWeaponPosition(shieldUnitID, unitData)
	end
end

local function isBallShellIntersection(dx, dy, dz, ballRadius, shellRadius)
	local distanceSq = dx * dx + dy * dy + dz * dz
	return distanceSq >= (shellRadius - ballRadius) * (shellRadius - ballRadius)
		and distanceSq <= (shellRadius + ballRadius) * (shellRadius + ballRadius)
end

local function isExternalBallShellIntersection(dx, dy, dz, ballRadius, shellRadius)
	local distanceSq = dx * dx + dy * dy + dz * dz
	return distanceSq >= shellRadius * shellRadius -- Must be outside the shield.
		and distanceSq <= (shellRadius + ballRadius) * (shellRadius + ballRadius)
end

local function isBallInsideShell(dx, dy, dz, ballRadius, shellRadius)
	local distanceSq = dx * dx + dy * dy + dz * dz
	return distanceSq <= (shellRadius - ballRadius) * (shellRadius - ballRadius)
end

---Get all shield spheres that intersect a search sphere.
---@param x number
---@param y number
---@param z number
---@param radius number? Additive with the radius of the target shield (default := `0.01`)
---@param onlyAlive boolean? Navigate the rework's one-frame delay on shield effects by excluding recently-dead units (default := `false`)
---@return integer[] shieldUnits
---@return integer count
local function getShieldUnitsInSphere(x, y, z, radius, onlyAlive)
	radius = mathMax(radius or 0, 0.001)

	local units, count = {}, 0
	local position, intersect = getUnitShieldWeaponPosition, isBallShellIntersection

	for unitID, unitData in pairs(shieldUnitsData) do
		if isShieldUp(unitID, unitData) then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if sx and intersect(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	if onlyAlive then
		return units, count
	end

	for unitID, unitData in pairs(destroyedUnitData) do
		if unitData.shieldEnabled then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if intersect(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	return units, count
end

---Shield blocking only works on external, non-allied projectiles and explosions.
---Shield coverage applies to internal ally units and internal enemy projectiles.
---@param x number
---@param y number
---@param z number
---@param radius number? Additive with the radius of the target shield (default := `0.01`)
---@param allyTeam AllyTeamID? The ally team for the incoming damage source.
---@param onlyAlive boolean? Navigate the rework's one-frame delay on shield effects by excluding recently-dead units (default := `false`)
---@return integer[] shieldUnits
---@return integer count
local function getBlockingShieldUnits(x, y, z, radius, allyTeam, onlyAlive)
	radius = mathMax(radius or 0, 0.001)

	local units, count = {}, 0
	local position, blocking = getUnitShieldWeaponPosition, isExternalBallShellIntersection

	for unitID, unitData in pairs(shieldUnitsData) do
		if isShieldUp(unitID, unitData) and allyTeam ~= spGetUnitAllyTeam(unitID) then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if sx and blocking(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	if onlyAlive then
		return units, count
	end

	for unitID, unitData in pairs(destroyedUnitData) do
		if unitData.shieldEnabled and allyTeam ~= spGetUnitAllyTeam(unitID) then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if blocking(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	return units, count
end

---Find all shields that contain a point, without checking shield unit ally team.
---Your code should filter any results based on team or ally team as appropriate.
---Shield coverage applies to internal ally units and internal enemy projectiles.
---@param x number
---@param y number
---@param z number
---@param radius number? Additive with the radius of the target shield (default := `0.01`)
---@param onlyAlive boolean? Navigate the rework's one-frame delay on shield effects by excluding recently-dead units (default := `false`)
---@return integer[] shieldUnits
---@return integer count
local function getCoveringShieldUnits(x, y, z, radius, onlyAlive)
	radius = mathMax(radius or 0, 0.001)

	local units, count = {}, 0
	local position, contained = getUnitShieldWeaponPosition, isBallInsideShell

	for unitID, unitData in pairs(shieldUnitsData) do
		if isShieldUp(unitID, unitData) then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if sx and contained(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	if onlyAlive then
		return units, count
	end

	for unitID, unitData in pairs(destroyedUnitData) do
		if unitData.shieldEnabled then
			local sx, sy, sz, shieldRadius = position(unitID, unitData)
			if contained(x - sx, y - sy, z - sz, radius, shieldRadius) then
				count = count + 1
				units[count] = unitID
			end
		end
	end

	return units, count
end

---Check that a position is inside a shield's bubble.
---@param x number
---@param y number
---@param z number
---@param shieldUnitID UnitID
---@return boolean?
local function isInShield(x, y, z, shieldUnitID)
	local sx, sy, sz, sr = getUnitShieldPosition(shieldUnitID)
	return sx and distanceSquared(x, y, z, sx, sy, sz) < sr * sr
end

---Add a scripted weapon type to be handled by the shield behaviour gadget.
---@param projectileTbl table [projectileID] := true
---@param callback ShieldPreDamagedCallback? accepting the ShieldPreDamaged args (excluding self-ref), returning `true` when consuming the event
local function registerShieldPreDamaged(projectileTbl, callback)
	registerScriptedShieldEntry(projectileTbl, callback)
end

function gadget:Initialize()
	GG.Shields = {}
	GG.Shields.SetUnitShieldMaxPower = setShieldMaxPower
	GG.Shields.AddShieldDamage = addCustomShieldDamage
	GG.Shields.DamageToShields = originalShieldDamages
	GG.Shields.GetUnitShieldPosition = getUnitShieldPosition
	GG.Shields.GetShieldUnitsInSphere = getShieldUnitsInSphere
	GG.Shields.GetBlockingShieldUnits = getBlockingShieldUnits
	GG.Shields.GetCoveringShieldUnits = getCoveringShieldUnits
	GG.Shields.GetUnitShieldState = getUnitShieldState
	GG.Shields.IsInShield = isInShield
	GG.Shields.RegisterShieldPreDamaged = registerShieldPreDamaged

	for weaponDefID = 0, #WeaponDefs do
		local weaponType = WeaponDefs[weaponDefID].type
		if not weaponIgnoreCoverage[weaponDefID] and weaponType ~= "BeamLaser" and weaponType ~= "LightningCannon" then
			gadgetHandler:RegisterExplosion(weaponDefID)
		end
	end

	for _, unitID in ipairs(Spring.GetAllUnits()) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitTeam = Spring.GetUnitTeam(unitID)
		gadget:UnitFinished(unitID, unitDefID, unitTeam)
	end
end

function gadget:Shutdown()
	GG.Shields = nil
end

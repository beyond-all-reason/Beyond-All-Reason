local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Precision Damage",
		desc = "Adds precision damage to projectile hits against units",
		author = "efrec",
		date = "2026-12",
		license = "GNU GPL, v2 or later",
		layer = -2, -- before unit_collision_damage_behavior
		enabled = true, -- auto-disables
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local spGetProjectileAllyTeamID = Spring.GetProjectileAllyTeamID
local spGetProjectileTarget = Spring.GetProjectileTarget
local spGetRadarErrorParams = Spring.GetRadarErrorParams
local spGetUnitLosState = Spring.GetUnitLosState

local targetedUnit = string.byte("u")
local pinpointerCount = 3 -- 4 is too many

local precisionMults = {}
local preciseTargets = {}

for weaponDefID, weaponDef in pairs(WeaponDefs) do
	local default = Game.armorTypes.default
	local vtol = Game.armorTypes.vtol or default
	if weaponDef.customParams.precision_damage ~= nil then
		local precisionDamage = tonumber(weaponDef.customParams.precision_damage) or 0.0
		local baseDamage = math.max(weaponDef.damages[default], weaponDef.damages[vtol])
		precisionMults[weaponDefID] = 1.0 + precisionDamage / baseDamage
	end
end

local function hasPreciseRadar(allyTeamID)
	local radarError, baseRadarError, radarErrorMult = spGetRadarErrorParams(allyTeamID)
	return radarError * radarErrorMult ^ pinpointerCount <= baseRadarError
end

local function isPreciseTarget(targetID, allyTeamID)
	local losState = spGetUnitLosState(targetID, allyTeamID, true) --[[@as integer]]
	local inVision = losState % 2 >= 1
	local inRadar = losState % 4 >= 2
	return inVision or (inRadar and hasPreciseRadar(allyTeamID))
end

function gadget:ProjectileCreated(projectileID, ownerID, weaponDefID)
	local targetType, targetID = spGetProjectileTarget(projectileID)
	if targetType ~= targetedUnit then
		return
	end

	local allyTeamID = spGetProjectileAllyTeamID(projectileID)
	if allyTeamID and isPreciseTarget(targetID, allyTeamID) then
		preciseTargets[projectileID] = targetID
	end
end

function gadget:ProjectileDestroyed(projectileID)
	preciseTargets[projectileID] = nil
end

function gadget:UnitPreDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID, projectileID)
	if preciseTargets[projectileID] == unitID then
		local multiplier = precisionMults[weaponDefID] -- has to be a multiplier for flanking etc.
		return damage * multiplier, multiplier
	end
end

function gadget:Initialize()
	if not next(precisionMults) then
		gadgetHandler:RemoveGadget(self)
		return
	end
	for weaponDefID in pairs(precisionMults) do
		gadgetHandler:RegisterProjectile(weaponDefID)
		gadgetHandler:RegisterUnitPreDamagedWeapon(weaponDefID)
	end
end

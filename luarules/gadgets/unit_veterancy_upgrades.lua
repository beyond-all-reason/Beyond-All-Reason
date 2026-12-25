local gadget = gadget ---@type Gadget

if not gadgetHandler:IsSyncedCode() then
	return false
end

function gadget:GetInfo()
	return {
		name = "Unit Veterancy Upgrades",
		desc = "Applies unit and weapon bonuses as units gain XP",
		author = "efrec",
		version = "1.0",
		date = "2026-03",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = Spring.GetModOptions().veterancy_upgrades,
	}
end

-- Unit experience rework
--
-- The engine's base XP system produces granular bonuses when units deal damage to enemies.
--
-- The "veterancies" system instead uses fixed ranks with fixed upgrades at rank increase.
-- Different unit types (to be determined) will have different default ranks and upgrades.
-- Custom ranks and upgrades will be configurable via unitdefs so also supports tweakdefs.

-- Veterancy effect names
--
-- Replacements for engine scaling:
-- - power
-- - health
-- - reload
-- - acc_weight
--
-- Custom veterancy upgrades:
-- - autoheal
-- - damages
-- - range
-- - reload_then_burst
-- - reload_then_damages

-- customparams[prefix .. name] = number|"default", where "default" refers to some XP scale.
local customParamPrefix = "veterancy_" -- e.g. `veterancy_health = "default"`
local weaponParamIgnore = "no_veterancy_" -- e.g. `no_veterancy_reload = true`.

local defaultVeterancyUpgrades = {
	"health",
	"reload",
}

local ATTRIBUTE_SOURCE = "veterancy"

local math_floor = math.floor
local math_round = math.round
local math_max = math.max
local math_min = math.min

local spGetUnitExperience = Spring.GetUnitExperience
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitIsDead = Spring.GetUnitIsDead

local spSetUnitHealth = Spring.SetUnitHealth
local spSetUnitRulesParam = Spring.SetUnitRulesParam

local setUnitModifier ---@type function see api_unit_attributes
local setUnitWeaponModifier ---@type function

local gameSpeed = Game.gameSpeed
local gameSpeedInverse = 1 / gameSpeed

local autoHealInterval = math_round(Game.gameSpeed * 0.5) -- match engine interval
local autoHealFraction = autoHealInterval / Game.gameSpeed

local healthScale = Spring.GetModOptions().veterancy_health_scale
local reloadScale = Spring.GetModOptions().veterancy_reload_scale
local damageScale = Spring.GetModOptions().veterancy_damage_scale

-- Unit statistics -------------------------------------------------------------

-- The engine will cast to int, which truncates. We prefer rounding, on net, and
-- we want to enforce a one-frame floor for reloading, stockpiling, bursts, etc.
local function toFrameTime(seconds)
	return math_max(math_round(seconds * gameSpeed), 1) * gameSpeedInverse
end

---@return VeterancyReloadStats
local function getReloadStats(weaponDef)
	---@class VeterancyReloadStats
	---@field reloadTime number
	---@field salvoSize integer?
	---@field salvoDelay number?
	---@field salvoTime number?
	local stats = { reloadTime = weaponDef.reload }
	-- BeamLaser weapons cannot scale in burst duration; not really, anyway.
	-- They have an internal `salvoDamageMult` so would need damage scaling.
	local isContinuousBeam = weaponDef.type == "BeamLaser" and not weaponDef.beamburst
	if weaponDef.salvoSize > 1 and not isContinuousBeam then
		stats.salvoSize = weaponDef.salvoSize
		stats.salvoDelay = math_max(math_floor(weaponDef.salvoDelay * gameSpeed), 1) * gameSpeedInverse
		stats.salvoTime = stats.salvoSize * stats.salvoDelay
	end
	return stats
end

-- Weapon stat collectors

local function ignoreWeapon(weaponDef, key)
	return weaponDef.customParams[weaponParamIgnore .. key]
end

local function collectReload(weaponDef)
	return not ignoreWeapon(weaponDef, "reload")
end

local function collectAccWeight(weaponDef)
	-- FIXME: We cannot modify: predictSpeedMod, leadLimit, targetMoveError, movingAccuracy, wobble.
	return not ignoreWeapon(weaponDef, "acc_weight")
end

local function collectDamages(weaponDef)
	return not ignoreWeapon(weaponDef, "damages") and weaponDef.customParams.bogus ~= "1"
end

local function collectRange(weaponDef)
	return not ignoreWeapon(weaponDef, "range")
end

local function collectReloadBurst(weaponDef)
	return not ignoreWeapon(weaponDef, "reload") and not ignoreWeapon(weaponDef, "burst") and getReloadStats(weaponDef)
end

local function collectReloadDamages(weaponDef)
	return not ignoreWeapon(weaponDef, "reload")
		and not ignoreWeapon(weaponDef, "damages")
		and getReloadStats(weaponDef)
end

-- Unit veterancies ------------------------------------------------------------

---@class VeterancyDefinition
---@field add fun(self:VeterancyDefinition, unitDef:table, upgrades:VeterancyUpgrade[]):boolean
---@field effect fun(self:VeterancyUpgrade, unitID:integer, experience:number) Applied on experience gain.

---@class VeterancyUpgrade
---@field effect fun(self:VeterancyUpgrade, unitID:integer, experience:number) Applied on experience gain.
---@field factor number The scaling factor for the upgrade against unit XP.
---@field weapons? (VeterancyReloadStats|boolean)[] By weapon number, `false` for weapons that are not upgraded.

local veterancyDefinitions = {} ---@type table<string, VeterancyDefinition>

local unitVeterancyUpgrades = table.new(#UnitDefs, 0) ---@type (VeterancyUpgrade[]|false)[]

local unitAutoHeal = {}

---@return VeterancyUpgrade[]|false
local function addVeterancyUpgrades(unitDef, veterancyList)
	local upgrades = {}
	for _, name in ipairs(veterancyList) do
		if veterancyDefinitions[name] then
			veterancyDefinitions[name]:add(unitDef, upgrades)
		end
	end
	return upgrades[1] and upgrades or false
end

---@return boolean hasWeapon
local function collectWeaponUpgrades(unitDef, upgradeList, upgrade, collect)
	local hasWeapon = false
	local weapons = table.ensureTable(upgrade, "weapons")

	for index, weapon in ipairs(unitDef.weapons) do
		local value = collect(WeaponDefs[weapon.weaponDef])
		weapons[index] = value or false
		hasWeapon = hasWeapon or weapons[index] ~= false
	end

	if hasWeapon then
		upgradeList[#upgradeList + 1] = upgrade
	end

	return hasWeapon
end

local function getScaleFactor(unitDef, key, default)
	default = default or 0
	return tonumber(unitDef.customParams[customParamPrefix .. key] or default) or default
end

local function scaleWeapons(unitID, weapons, attribute, multiplier)
	for weaponNum = 1, #weapons do
		if weapons[weaponNum] then
			setUnitWeaponModifier(unitID, weaponNum, attribute, multiplier, ATTRIBUTE_SOURCE)
		end
	end
end

local function applyVeterancyUpgrades(unitID, experience, upgrades)
	local limExperience = experience / (experience + 1) -- (0.0, 1.0)
	for _, upgrade in ipairs(upgrades) do
		upgrade:effect(unitID, limExperience)
	end
end

-- Definitions -----------------------------------------------------------------

-- Some effects are duplicated in-engine so are conditional on our modrules:

-- FIXME: We cannot script unit power, and power determines many unit behaviors.
veterancyDefinitions.power = {
	add = function(self, unitDef, upgrades)
		return false
	end,
	effect = function(self, unitID, experience) end,
}

veterancyDefinitions.health = {
	-- NB: This `self` refers to the definition while effect's `self` is the per-unit upgrade.
	add = function(self, unitDef, upgrades)
		local scaleFactor = getScaleFactor(unitDef, "health", healthScale)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		upgrades[#upgrades + 1] = upgrade
		return true
	end,

	effect = function(self, unitID, experience)
		setUnitModifier(unitID, "maxHealth", 1 + experience * self.factor, ATTRIBUTE_SOURCE)
	end,
}

veterancyDefinitions.reload = {
	add = function(self, unitDef, upgrades)
		-- Dynamic reloads per-weapon are scaled at the unit-level for consistency.
		local scaleFactor = getScaleFactor(unitDef, "reload", reloadScale)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectReload)
	end,

	effect = function(self, unitID, experience)
		scaleWeapons(unitID, self.weapons, "reloadTime", 1 / (1 + experience * self.factor))
	end,
}

-- This is not "accuracy" but "ownerExpAccWeight", which is a catch-all for scaling multiple stats.
-- NOTE: This is included for something like "completeness" but is barely functional as-advertised.
veterancyDefinitions.acc_weight = {
	add = function(self, unitDef, upgrades)
		-- Dynamic accuracies per-weapon are scaled at the unit-level for consistency.
		local scaleFactor = getScaleFactor(unitDef, "acc_weight", 0)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectAccWeight)
	end,

	effect = function(self, unitID, experience)
		local errorMult = 1 / (1 + experience * self.factor)
		scaleWeapons(unitID, self.weapons, "accuracy", errorMult)
		scaleWeapons(unitID, self.weapons, "sprayAngle", errorMult)
	end,
}

-- The rest of the veterancy effects have no equivalent function in the engine:

veterancyDefinitions.autoheal = {
	add = function(self, unitDef, upgrades)
		-- Autoheal can start at zero, and we'd rather not scale against health.
		local autoHealMax = getScaleFactor(unitDef, "autoheal", 0)
		if autoHealMax <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = autoHealMax,
		}

		upgrades[#upgrades + 1] = upgrade
		return true
	end,

	effect = function(self, unitID, experience)
		local autoHeal = experience * self.factor
		unitAutoHeal[unitID] = autoHeal
		spSetUnitRulesParam(unitID, "veterancy_autoheal", autoHeal)
	end,
}

-- TODO: We can scale damages without increased impulse by reducing the impulse factor proprtionately.
-- TODO: Other effects scale with damage, too, like cratering strength. Some do not, like firestarter.
veterancyDefinitions.damages = {
	add = function(self, unitDef, upgrades)
		-- Dynamic damages per-weapon are scaled at the unit-level for consistency.
		local scaleFactor = getScaleFactor(unitDef, "damage", damageScale)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectDamages)
	end,

	effect = function(self, unitID, experience)
		scaleWeapons(unitID, self.weapons, "damage", 1 + experience * self.factor)
	end,
}

-- TODO: Compensation for TTL, projectile speed, etc., depending on the weaponDef.
veterancyDefinitions.range = {
	add = function(self, unitDef, upgrades)
		-- Dynamic ranges per-weapon are scaled at the unit-level for consistency.
		local scaleFactor = getScaleFactor(unitDef, "range", 0)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectRange)
	end,

	effect = function(self, unitID, experience)
		local experienceCurved = (3 * experience) / (2 * experience + 1) -- limExperience = (3 * xp) / (3 * xp + 1).
		scaleWeapons(unitID, self.weapons, "maxWeaponRange", 1 + experienceCurved * self.factor)
	end,
}

-- When a weapon's reload time equals its burst duration, faster reloads provide no benefit.
-- This XP upgrade continues to scale the burst rate with faster reloads (up to 1/30th sec).
-- NOTE: Weapon sounds usually trigger only once per burst and play the sound of many shots.
veterancyDefinitions.reload_then_burst = {
	add = function(self, unitDef, upgrades)
		local scaleFactor = getScaleFactor(unitDef, "reload_then_burst", reloadScale)
		if scaleFactor <= 0 then
			return false
		end

		local upgrade = {
			effect = self.effect,
			factor = scaleFactor,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectReloadBurst)
	end,

	effect = function(self, unitID, experience)
		local reloadDiv = 1 + experience * self.factor
		for weaponNum = 1, #self.weapons do
			local stats = self.weapons[weaponNum] --[[@as VeterancyReloadStats|false]]
			if stats then
				local reloadTime = stats.reloadTime
				local salvoDuration = stats.salvoTime
				local reloadWanted = toFrameTime(reloadTime / reloadDiv)

				if salvoDuration then
					local salvoSize = stats.salvoSize --[[@as integer]]
					local salvoDelay = stats.salvoDelay --[[@as number]]
					local salvoDelayWanted = salvoDelay
					if reloadWanted < salvoDuration then
						if reloadTime <= salvoDuration then
							-- When reload and burst are the same, each scales with full unit XP.
							salvoDelayWanted = toFrameTime(reloadWanted / salvoSize)
						else
							-- Else, the burst and the reload-below-burst split the full unit XP.
							local difference = (salvoDuration - reloadWanted) * 0.5
							reloadWanted = toFrameTime(reloadWanted - difference)
							salvoDelayWanted = toFrameTime((salvoDuration - difference) / salvoSize)
						end
					end
					local burstMult = salvoDelayWanted / salvoDelay
					setUnitWeaponModifier(unitID, weaponNum, "burstRate", burstMult, ATTRIBUTE_SOURCE)
				end

				setUnitWeaponModifier(unitID, weaponNum, "reloadTime", reloadWanted / reloadTime, ATTRIBUTE_SOURCE)
			end
		end
	end,
}

-- When a weapon's reload time equals its burst duration, faster reloads provide no benefit.
-- This XP upgrade continues to scale the weapon's DPS output by directly increasing damage.
-- NOTE: Preferable to reload_then_burst usually but we have no scaling damage vfx just yet.
veterancyDefinitions.reload_then_damages = {
	add = function(self, unitDef, upgrades)
		-- Shares its scaling customparams with `reload`/`damage`, but does not check `damageScale`:
		local unitReloadScale = getScaleFactor(unitDef, "reload", reloadScale)
		local unitDamageScale = getScaleFactor(unitDef, "damage", unitReloadScale)
		if unitReloadScale <= 0 and unitDamageScale <= 0 then
			return false
		elseif unitDamageScale <= 0 then
			return veterancyDefinitions.reload:add(unitDef, upgrades)
		elseif unitReloadScale <= 0 then
			return veterancyDefinitions.damages:add(unitDef, upgrades)
		end

		---@class VeterancyReloadDamagesUpgrade : VeterancyUpgrade
		local upgrade = {
			effect = self.effect,
			reloadFactor = unitReloadScale,
			damageFactor = unitDamageScale,
		}

		return collectWeaponUpgrades(unitDef, upgrades, upgrade, collectReloadDamages)
	end,

	---@param self VeterancyReloadDamagesUpgrade
	effect = function(self, unitID, experience)
		local reloadDiv = 1 + experience * self.reloadFactor
		local damageMult = 1 + experience * self.damageFactor
		for weaponNum = 1, #self.weapons do
			local stats = self.weapons[weaponNum] --[[@as VeterancyReloadStats|false]]
			if stats then
				local reloadTime = stats.reloadTime
				local salvoTime = stats.salvoTime

				local reloadWanted = toFrameTime(reloadTime / reloadDiv)
				local weaponDamageMult = 1.0

				if salvoTime then
					if reloadTime > salvoTime then
						if reloadWanted < salvoTime then
							reloadWanted = salvoTime
							-- Get the remaining XP after the reload time and burst time are equal:
							local weaponReloadXP = (reloadTime / salvoTime - 1) / self.reloadFactor
							local weaponDamageXP = (experience - weaponReloadXP)
							weaponDamageMult = 1 + weaponDamageXP * self.damageFactor
						end
					else
						weaponDamageMult = damageMult
					end
				end

				setUnitWeaponModifier(unitID, weaponNum, "reloadTime", reloadWanted / reloadTime, ATTRIBUTE_SOURCE)
				setUnitWeaponModifier(unitID, weaponNum, "damage", weaponDamageMult, ATTRIBUTE_SOURCE)
			end
		end
	end,
}

-- Engine callins --------------------------------------------------------------

function gadget:UnitExperience(unitID, unitDefID, unitTeam, experience, oldExperience)
	local upgrades = unitVeterancyUpgrades[unitDefID]
	if upgrades and spGetUnitIsDead(unitID) == false then
		applyVeterancyUpgrades(unitID, experience, upgrades)
	end
end

function gadget:GameFramePost(frame)
	if frame % autoHealInterval == 0 then
		for unitID, autoHeal in pairs(unitAutoHeal) do
			if spGetUnitIsDead(unitID) == false then
				local health, healthMax = spGetUnitHealth(unitID)
				if health < healthMax then
					spSetUnitHealth(unitID, math_min(health + autoHeal * autoHealFraction, healthMax))
				end
			else
				unitAutoHeal[unitID] = nil
			end
		end
	end
end

function gadget:Initialize()
	-- Without this, many XP gains may be too small to reach g:UnitExperience.
	-- We still do not capture some updates, e.g. nuclear explosions vs walls.
	-- TODO: Move this into the game setup? Or something? Why in a gadget?
	Spring.SetExperienceGrade(0.01)

	setUnitModifier = GG.UnitAttributes.SetUnitModifier
	setUnitWeaponModifier = GG.UnitAttributes.SetUnitWeaponModifier

	local customKeyMap = table.map(veterancyDefinitions, function(_, key)
		return key, customParamPrefix .. key
	end)
	for unitDefID, unitDef in ipairs(UnitDefs) do
		local veterancyList = {}
		local customParams = unitDef.customParams
		for customKey, veterancyKey in pairs(customKeyMap) do
			if customParams[customKey] ~= nil then
				veterancyList[#veterancyList + 1] = veterancyKey
			end
		end
		if not veterancyList[1] then
			veterancyList = defaultVeterancyUpgrades
		end
		unitVeterancyUpgrades[unitDefID] = addVeterancyUpgrades(unitDef, veterancyList)
	end

	if not table.any(unitVeterancyUpgrades, function(v)
		return v ~= false
	end) then
		gadgetHandler:RemoveGadget()
		return
	end

	for _, unitID in pairs(Spring.GetAllUnits()) do
		local unitDefID = Spring.GetUnitDefID(unitID) --[[@as UnitDefID]]
		local upgrades = unitVeterancyUpgrades[unitDefID]
		local experience = spGetUnitExperience(unitID)
		if upgrades and experience > 0 and spGetUnitIsDead(unitID) == false then
			applyVeterancyUpgrades(unitID, experience, upgrades)
		end
	end
end

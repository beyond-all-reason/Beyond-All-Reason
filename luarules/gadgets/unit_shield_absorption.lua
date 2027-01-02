local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Shield Damage Absorption",
		desc = "Redirects hits on Cortex Evo Commanders to their personal shields",
		author = "eun-ice",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 1001, -- Absorb only the damage left after other UnitPreDamaged modifiers.
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local commanderDefs = {}
local commanders = {}

function gadget:UnitCreated(unitID, unitDefID)
	if commanderDefs[unitDefID] then
		if not next(commanders) then
			gadgetHandler:UpdateCallIn("UnitPreDamaged")
		end
		commanders[unitID] = true
	end
end

function gadget:UnitDestroyed(unitID)
	if commanders[unitID] then
		commanders[unitID] = nil
		if not next(commanders) then
			gadgetHandler:RemoveCallIn("UnitPreDamaged")
		end
	end
end

function gadget:Initialize()
	for unitDefID, unitDef in pairs(UnitDefs) do
		if unitDef.customParams.shield_absorbs_damage then
			commanderDefs[unitDefID] = true
		end
	end
	if not next(commanderDefs) or not GG.Shields then
		gadgetHandler:RemoveGadget(self)
		return
	end

	for _, unitID in ipairs(Spring.GetAllUnits()) do
		if commanderDefs[Spring.GetUnitDefID(unitID)] then
			commanders[unitID] = true
		end
	end
	if not next(commanders) then
		gadgetHandler:RemoveCallIn("UnitPreDamaged")
	end
end

local SHIELDSTATE_ENABLED = 1

-- Preserve the HitByWeaponId threshold and cost per hundredth of damage in shield power units.
local ABSORPTION_THRESHOLD = 40000000 / COBSCALE
local DRAIN_PER_HUNDREDTH = 635 / COBSCALE

function gadget:UnitPreDamaged(unitID, _unitDefID, _unitTeam, damage)
	if not commanders[unitID] or damage <= 0 or not GG.Shields then
		return damage, 1
	end

	local state, power = GG.Shields.GetUnitShieldState(unitID)
	if state ~= SHIELDSTATE_ENABLED or not power or power <= ABSORPTION_THRESHOLD then
		return damage, 1
	end

	local damageHundredths = math.modf(damage * 100)
	-- Cap the drain at the available charge to avoid adding overkill to the recharge delay.
	GG.Shields.AddShieldDamage(unitID, math.min(power, damageHundredths * DRAIN_PER_HUNDREDTH))
	return 0, 1
end

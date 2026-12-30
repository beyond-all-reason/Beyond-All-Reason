local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Paralyze Damage Multiplier",
		desc = "Applies Paralyze damage resistance",
		author = "Niobium",
		version = "v1.0",
		date = "April 2011",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local paralyzeMultipliers = {} -- paralyzeMultipliers[uDefID] = uDef.customParams.paralyzemultiplier or 1
for uDefID, uDef in pairs(UnitDefs) do
	paralyzeMultipliers[uDefID] = uDef.customParams.paralyzemultiplier or 1
end

function gadget:Initialize()
	local junoRework = Spring.GetModOptions().junorework -- its stuns use the non-paralyzer juno_pulse weapons
	for weaponDefID, weaponDef in pairs(WeaponDefs) do
		if weaponDef.paralyzer or (junoRework and weaponDef.name:find("juno_pulse", 1, true)) then
			gadgetHandler:RegisterUnitPreDamagedWeapon(weaponDefID)
		end
	end
	gadgetHandler:RegisterUnitPreDamagedWeapon(-1) -- stuns applied from Lua without a weapon
end

function gadget:UnitPreDamaged(uID, uDefID, uTeam, damage, paralyzer, weaponID, projID, aID, aDefID, aTeam)
	if paralyzer then
		-- apply customParams paralyse multiplier
		local paralyzeMultiplier = paralyzeMultipliers[uDefID]
		return damage * paralyzeMultiplier, paralyzeMultiplier
	end
	return damage, 1
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Scav Spawn Effect",
		desc = "Handles picking Scav spawn effects so we don't need to figure that out everywhere",
		author = "Damgam",
		date = "2023",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then -- Synced
	local function getEffect(def)
		local size = math.ceil((def.xsize / 2 + def.zsize / 2) / 2)
		if size > 4.5 then
			return "scav-spawnexplo-huge"
		elseif size > 3.5 then
			return "scav-spawnexplo-large"
		elseif size > 2.5 then
			return "scav-spawnexplo-medium"
		elseif size > 1.5 then
			return "scav-spawnexplo-small"
		else
			return "scav-spawnexplo-tiny"
		end
	end

	local effectWithoutDef = "scav-spawnexplo-small"
	local unitEffects = {}
	for unitDefID, unitDef in pairs(UnitDefs) do
		unitEffects[unitDefID] = getEffect(unitDef)
	end
	local featureEffects = {}
	for featureDefID, featureDef in pairs(FeatureDefs) do
		featureEffects[featureDefID] = getEffect(featureDef)
	end

	---Plays the scavenger spawn explosion at a unit, sized from its unit definition.
	---@param unitID UnitID
	function ScavengersSpawnEffectUnitID(unitID)
		local posx, posy, posz = Spring.GetUnitPosition(unitID)
		local unitDefID = Spring.GetUnitDefID(unitID)
		Spring.SpawnCEG(unitEffects[unitDefID] or effectWithoutDef, posx, posy, posz, 0, 0, 0)
	end
	GG.ScavengersSpawnEffectUnitID = ScavengersSpawnEffectUnitID

	---Plays the scavenger spawn explosion at a position, sized from a unit definition.
	---@param unitDefID UnitDefID
	---@param posx number
	---@param posy number
	---@param posz number
	function ScavengersSpawnEffectUnitDefID(unitDefID, posx, posy, posz)
		Spring.SpawnCEG(unitEffects[unitDefID] or effectWithoutDef, posx, posy, posz, 0, 0, 0)
	end
	GG.ScavengersSpawnEffectUnitDefID = ScavengersSpawnEffectUnitDefID

	---Plays the scavenger spawn explosion at a feature, sized from its feature definition.
	---@param featureID FeatureID
	function ScavengersSpawnEffectFeatureID(featureID)
		local posx, posy, posz = Spring.GetFeaturePosition(featureID)
		local featureDefID = Spring.GetFeatureDefID(featureID)
		Spring.SpawnCEG(featureEffects[featureDefID] or effectWithoutDef, posx, posy, posz, 0, 0, 0)
	end
	GG.ScavengersSpawnEffectFeatureID = ScavengersSpawnEffectFeatureID

	---Plays the scavenger spawn explosion at a position, sized from a feature definition.
	---@param featureDefID FeatureDefID
	---@param posx number
	---@param posy number
	---@param posz number
	function ScavengersSpawnEffectFeatureDefID(featureDefID, posx, posy, posz)
		Spring.SpawnCEG(featureEffects[featureDefID] or effectWithoutDef, posx, posy, posz, 0, 0, 0)
	end
	GG.ScavengersSpawnEffectFeatureDefID = ScavengersSpawnEffectFeatureDefID
end

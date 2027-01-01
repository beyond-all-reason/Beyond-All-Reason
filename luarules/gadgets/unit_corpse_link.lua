local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Corpse link",
		desc = "Links corpses to their previous owner",
		author = "SethDGamre",
		date = "4 November 2025",
		license = "GNU GPL, v2 or later",
		layer = 0,
		handler = true,
		enabled = not Engine.FeatureSupport.FeatureCreatedPassesSourceUnitID,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local CORPSE_LINK_TIMEOUT = Game.gameSpeed * 3 -- for a mobile unit, counted from the end of its death animation
local UPDATE_INTERVAL = Game.gameSpeed
local SPOT_SEARCH_RADIUS = 1

-- unitDefID -> { [unitID] = { x, y, z, timeout } }
local corpseRegistryByDefID = {}
-- unitID -> corpse link of a mobile unit in its death animation; it keeps moving until its wreck appears
local dyingUnitLinks = {}
local distance3dSquared = math.distance3dSquared
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitPosition = Spring.GetUnitPosition

local isMobileUnitDef = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.speed > 0 then
		isMobileUnitDef[unitDefID] = true
	end
end

local sourceUnitDefIDByFeatureDefID = {}
for featureDefID, featureDef in pairs(FeatureDefs) do
	local fromUnitName = featureDef.customParams and featureDef.customParams.fromunit
	local fromUnitDef = fromUnitName and UnitDefNames[fromUnitName]
	if fromUnitDef then
		sourceUnitDefIDByFeatureDefID[featureDefID] = fromUnitDef.id
	end
end

local function GetFeatureResurrectDefID(featureID)
	local resurrectUnitName = Spring.GetFeatureResurrect(featureID)
	if not resurrectUnitName then
		return
	end

	local unitDef = UnitDefNames[resurrectUnitName]
	if not unitDef then
		return
	end

	return unitDef.id
end

local function GetFeatureSourceUnitDefID(featureID)
	return GetFeatureResurrectDefID(featureID) or sourceUnitDefIDByFeatureDefID[Spring.GetFeatureDefID(featureID)]
end

-- A heap or wreck that replaces another feature is created on its exact spot while that feature still exists.
local function ReplacesAnotherCorpse(featureID, sourceUnitDefID, x, z)
	local featuresOnSpot = Spring.GetFeaturesInCylinder(x, z, SPOT_SEARCH_RADIUS)
	for index = 1, #featuresOnSpot do
		local otherFeatureID = featuresOnSpot[index]
		if otherFeatureID ~= featureID and GetFeatureSourceUnitDefID(otherFeatureID) == sourceUnitDefID then
			local otherX, _, otherZ = Spring.GetFeaturePosition(otherFeatureID)
			if otherX == x and otherZ == z then
				return true
			end
		end
	end
	return false
end

---Returns the unitID the corpse feature was created from, consuming the link so
---each corpse resolves at most once.
---@param featureID FeatureID
---@return UnitID? unitID `nil` when no unit is linked to this corpse.
local function GetCorpsePriorUnitID(featureID)
	-- Technically features can rez into something else than they died as,
	-- or even be rezzable without ever dying, but let's assume they don't
	local sourceUnitDefID = GetFeatureSourceUnitDefID(featureID)

	local unitDefLink = corpseRegistryByDefID[sourceUnitDefID]
	if not unitDefLink then
		return
	end

	local x, y, z = Spring.GetFeaturePosition(featureID)
	if not x then
		return
	end

	if ReplacesAnotherCorpse(featureID, sourceUnitDefID, x, z) then
		return
	end

	-- Snap to the closest pending death of this unitDef. Exact-position matching
	-- breaks when death animations carry the wreck away from UnitDestroyed coords.
	local bestUnitID
	local bestDistSq
	for unitID, corpseLink in pairs(unitDefLink) do
		local distSq = distance3dSquared(corpseLink.x, corpseLink.y, corpseLink.z, x, y, z)
		if bestDistSq == nil or distSq < bestDistSq then
			bestDistSq = distSq
			bestUnitID = unitID
		end
	end

	if not bestUnitID then
		return
	end

	unitDefLink[bestUnitID] = nil
	return bestUnitID
end

local function ConsumeCorpseLink(unitID)
	for _, unitDefLink in pairs(corpseRegistryByDefID) do
		if unitDefLink[unitID] then
			unitDefLink[unitID] = nil
			return
		end
	end
end

function gadget:UnitDestroyed(unitID, unitDefID)
	local unitDefLink = corpseRegistryByDefID[unitDefID]
	if not unitDefLink then
		unitDefLink = {}
		corpseRegistryByDefID[unitDefID] = unitDefLink
	end
	local x, y, z = spGetUnitPosition(unitID)
	if not x then
		return
	end

	local corpseLink = {
		x = x,
		y = y,
		z = z,
		timeout = Spring.GetGameFrame() + CORPSE_LINK_TIMEOUT,
	}
	unitDefLink[unitID] = corpseLink

	if isMobileUnitDef[unitDefID] then
		dyingUnitLinks[unitID] = corpseLink
	end
end

function gadget:GameFrame(frame)
	for unitID, corpseLink in pairs(dyingUnitLinks) do
		if spGetUnitIsDead(unitID) then
			corpseLink.x, corpseLink.y, corpseLink.z = spGetUnitPosition(unitID)
			corpseLink.timeout = frame + CORPSE_LINK_TIMEOUT
		else
			dyingUnitLinks[unitID] = nil
		end
	end

	if frame % UPDATE_INTERVAL ~= 0 then
		return
	end

	-- FIXME: could be sorted by timeout, so that we wouldn't have to iterate them all
	for _, unitDefLink in pairs(corpseRegistryByDefID) do
		for unitID, corpseLink in pairs(unitDefLink) do
			if corpseLink.timeout < frame then
				unitDefLink[unitID] = nil
			end
		end
	end
end

local originalFeatureCreated

function gadget:Initialize()
	-- Expose GetPriorUnitID globally for other gadgets/widgets to use
	GG.GetCorpsePriorUnitID = GetCorpsePriorUnitID

	originalFeatureCreated = gadgetHandler.FeatureCreated
	gadgetHandler.FeatureCreated = function(self, featureID, allyTeam, sourceID)
		if sourceID then
			-- Engine already linked this wreck; drop our fallback entry so it
			-- cannot be snapped to by a later feature.
			ConsumeCorpseLink(sourceID)
		else
			sourceID = GG.GetCorpsePriorUnitID(featureID)
		end
		originalFeatureCreated(self, featureID, allyTeam, sourceID)
	end
end

function gadget:Shutdown()
	gadgetHandler.FeatureCreated = originalFeatureCreated
end

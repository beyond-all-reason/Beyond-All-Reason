local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Reclaim Fix",
		desc = "Implements Old Style Reclaim.",
		author = "TheFatController", -- lots of help from Lurker
		date = "May 24th, 2009",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local SetFeatureReclaim = Spring.SetFeatureReclaim
local GetFeaturePosition = Spring.GetFeaturePosition
local GetUnitDefID = Spring.GetUnitDefID
local GetFeatureResources = Spring.GetFeatureResources
local mathMax = math.max

local accumulateFeatureBuildStep = GG.AccumulateFeatureBuildStep

local GetFeatureRulesParam = Spring.GetFeatureRulesParam
local SetFeatureRulesParam = Spring.SetFeatureRulesParam

local featureListReclaimTime = {}
local unitListReclaimSpeed = {}
---@type table<integer, boolean> features reclaimed by their own resources and reclaim time
local ownResources = {}

for unitDefID, defs in pairs(UnitDefs) do
	if defs.reclaimSpeed > 0 then
		unitListReclaimSpeed[unitDefID] = defs.reclaimSpeed / Game.gameSpeed
	end
end

for featureDefID, fdefs in pairs(FeatureDefs) do
	if mathMax(fdefs.metal, fdefs.energy) > 0 then
		featureListReclaimTime[featureDefID] = fdefs.reclaimTime
	end
end

local function getStep(reclaimTime, unitDefID)
	local reclaimSpeed = unitListReclaimSpeed[unitDefID]
	if reclaimSpeed == nil then
		return nil
	end
	return ((0.05 * reclaimSpeed + 4.5) / reclaimTime) --there's [reclaimSpeed / reclaimTime] amount of reclaim, added on top of this from engine
end

local function getStepWithUnitReworks(reclaimTime, unitDefID)
	local reclaimSpeed = unitListReclaimSpeed[unitDefID]
	if reclaimSpeed == nil then
		return nil
	end
	return ((4.4 - 0.2 * reclaimSpeed) / reclaimTime) --there's [reclaimSpeed / reclaimTime] amount of reclaim, added on top of this from engine
end

if Spring.GetModOptions().proposed_unit_reworks == true then
	getStep = getStepWithUnitReworks
end

---Reclaim this feature by its own resources and reclaim time, not its def's.
---@param featureID integer
function GG.UseFeatureOwnResources(featureID)
	ownResources[featureID] = true
	-- Kept for a luarules reload
	SetFeatureRulesParam(featureID, "ownResources", 1)
end

function gadget:Initialize()
	if Spring.GetGameFrame() > 0 then
		for _, featureID in ipairs(Spring.GetAllFeatures()) do
			if GetFeatureRulesParam(featureID, "ownResources") == 1 then
				ownResources[featureID] = true
			end
		end
	end
end

function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, step)
	if step > 0 then
		return true
	end
	local reclaimTime = featureListReclaimTime[featureDefID]
	local reclaimLeft
	if ownResources[featureID] then
		local _, maxMetal, _, maxEnergy, left, ownTime = GetFeatureResources(featureID)
		reclaimTime = (mathMax(maxMetal, maxEnergy) > 0 and ownTime > 0) and ownTime or nil
		reclaimLeft = left
	end
	if reclaimTime == nil then
		return true
	end

	local newstep = getStep(reclaimTime, GetUnitDefID(builderID))
	if newstep == nil then
		return true
	end

	reclaimLeft = reclaimLeft or select(5, GetFeatureResources(featureID))
	SetFeatureReclaim(featureID, reclaimLeft - newstep)
	accumulateFeatureBuildStep(featureID, -newstep)
	return true
end

-- when a wreck dies and becomes a heap, we need to set the reclaim % of the heap to be equal to its 'parent' wreck
-- order of callins below: featurecreated (for heap), feature destroyed (for wreck), gameframe
-- two features should not be able to occupy the same pos on the same frame
-- so; keep track of features created on that frame, then when a feature dies in coord matching the feature created, transfer reclaim % onto it
-- no need to transfer rez % since heaps are not rezzable
local featuresCreatedThisFrame = {}

function gadget:FeatureCreated(featureID, allyTeamID)
	--record feature creation
	--Spring.Echo("created:",featureID)
	featuresCreatedThisFrame[#featuresCreatedThisFrame + 1] = featureID
end

function gadget:FeatureDestroyed(featureID, allyTeamID)
	ownResources[featureID] = nil
	local bpx, bpy, bpz = GetFeaturePosition(featureID)
	local _, _, _, _, reclaimLeft = GetFeatureResources(featureID)
	--Spring.Echo("died:", featureID, bpx,bpy,bpz,reclaimLeft, heap)

	--seek out heap, if one exists
	local replaceFID
	for i = 1, #featuresCreatedThisFrame do
		local nbpx, nbpy, nbpz = GetFeaturePosition(featuresCreatedThisFrame[i])
		--Spring.Echo("possible", featuresCreatedThisFrame[i], bpx,bpy,bpz,nbpx,nbpy,nbpz)
		if bpx == nbpx and bpy == nbpy and bpz == nbpz then --floating point errors
			replaceFID = featuresCreatedThisFrame[i]
		end
	end

	--set heap reclaim %
	if replaceFID and reclaimLeft then
		--Spring.Echo("set:", replaceFID, reclaimLeft)
		SetFeatureReclaim(replaceFID, reclaimLeft)
	end
end

function gadget:GameFrame()
	--flush featuresCreatedThisFrame
	if #featuresCreatedThisFrame > 0 then
		for i = #featuresCreatedThisFrame, 1, -1 do
			featuresCreatedThisFrame[i] = nil
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

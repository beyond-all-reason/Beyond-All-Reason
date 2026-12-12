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

local unitListReclaimSpeed = {}

for unitDefID, defs in pairs(UnitDefs) do
	if defs.reclaimSpeed > 0 then
		unitListReclaimSpeed[unitDefID] = defs.reclaimSpeed / Game.gameSpeed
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

function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, step)
	if step > 0 then
		return true
	end
	local _, maxMetal, _, maxEnergy, reclaimLeft, reclaimTime = GetFeatureResources(featureID)
	if mathMax(maxMetal, maxEnergy) <= 0 or reclaimTime <= 0 then
		return true
	end

	local newstep = getStep(reclaimTime, GetUnitDefID(builderID))
	if newstep == nil then
		return true
	end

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

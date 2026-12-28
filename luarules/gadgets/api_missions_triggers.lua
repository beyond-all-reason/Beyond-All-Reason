local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission API triggers",
		desc = "Monitor and activate triggers, and invoke actions",
		date = "2023.03.16",
		layer = 1, -- MUST be loaded after api_missions
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local table_ensure = table.ensureTable

local INCOME_ON_FULL_UNIT_RECLAIM = Game.reclaimUnitMethod == 1 and Game.reclaimUnitDrainHealth
local RECLAIM_UNIT_EFFICIENCY = Game.reclaimUnitEfficiency

local triggers, conditionTypes, conditionsByType, conditionContext ---@type table<string, table>, table, table, table

local callins ---@type table
local needsBuildOwnerMap = false
local needsBuildStartSet = false
local inFrameEnd = true

local scheduler ---@type table
local handleEvent ---@type function
local prerequisites ---@type table
local actionInvoker
local statistics ---@type table
local countdowns
local camera ---@type table
local interface ---@type table
local aiSignals ---@type table
local cameraAreas ---@type table
local cameraAreasIntervalFrames ---@type integer
local detectionLevels
local seismicContacts ---@type table
local seismicIntervalFrames ---@type integer

local trackedUnitNames
local doesUnitHaveName
local isUnitMatch ---@type function
local isUnitIncluded ---@type function
local untrackUnitID ---@type function
local doesFeatureHaveName
local trackFeature ---@type function
local untrackFeatureID

-- Shared condition state, read by handlers through conditionContext:
local constructionState = {}
local stockpileState = {}
local dwellingUnitsInAreas = {}
local revealedLocations = {}
local gatheredUnitsInAreas = {}
local occupiedAreas = {}
local wasUnderConstruction = {}

-- Local bookkeeping for various concerns: build, reclaim, detection, transfer.
local teamReclaimIncome = {}
local teamReclaimIncomeSnapshot = {}
local metalBeforeReclaimStep = {} ---@type table<FeatureID, number?>
local energyBeforeReclaimStep = {} ---@type table<FeatureID, number?>
local featureReclaimTeam = {}
local buildPlacements = {}
local buildFrameOwners = {}
local constructionStarts = {}
local detections = {} ---@type table<UnitID, table<AllyTeamID, true?>?>
local detectionCount = 0
local undetectedUnits, contactAllyTeams = {}, {}
local capturedUnits = {}

local pendingConditions = {}
local inPendingConditions = {}
local deferPendingConditions

----------------------------------------------------------------
--- Trigger Functions:
----------------------------------------------------------------

-- Iterates only the conditions of the given type, using the load-time index so
-- that per-frame call-ins do not scan every condition in the mission.
local function processConditionsOfType(conditionType, func)
	local ofType = conditionsByType[conditionType]
	if not ofType then
		return
	end
	for i = 1, #ofType do
		func(ofType[i])
	end
end

local function isTriggerExhausted(trigger)
	local settings = trigger.settings
	if not settings.repeating then
		return trigger.repeatCount > 0
	end
	return settings.maxRepeats ~= nil and trigger.repeatCount > settings.maxRepeats
end

local function isTriggerActiveInStage(trigger)
	if not trigger.settings.active then
		return false
	end

	local stageSet = trigger.stageSet
	return not stageSet or stageSet[GG.MissionAPI.Modules.Stages.GetCurrentStageID()] ~= nil
end

local function isTriggerValid(trigger)
	if not isTriggerActiveInStage(trigger) or isTriggerExhausted(trigger) then
		return false
	end

	if not prerequisites.ArePrerequisitesMet(trigger) then
		return false
	end

	--[[
	--TODO: co-op check
	if trigger.coop and not ??? then return false end
	]]

	return true
end

-- Event conditions tally occurrences and fire once per `count` of them, so
-- `count = 4` fires on the 4th, then the 8th when repeating. `count` is nil
-- or 1 for the common "every occurrence" case.
local function isTallied(condition)
	return condition.count ~= nil and condition.count > 1
end

local function tallyOccurrence(condition)
	if isTallied(condition) then
		condition.occurrenceCount = condition.occurrenceCount + 1
	end
end

local function tryActivate(condition)
	local trigger = condition.trigger
	if isTallied(condition) then
		condition.triedOccurrenceCount = math.min(condition.triedOccurrenceCount + 1, condition.occurrenceCount)
	end

	if not isTriggerValid(trigger) then
		return false
	end

	if isTallied(condition) and condition.occurrenceCount < (trigger.repeatCount + 1) * condition.count then
		if trigger.onProgress then
			trigger.onProgress(condition.triedOccurrenceCount)
		end
		return false
	end

	trigger.repeatCount = trigger.repeatCount + 1

	-- Objective conditions carry onActivate instead of actions: activation
	-- completes the objective rather than invoking mission actions.
	-- An objective completes here, before a trigger's actions can cancel it.
	if trigger.onActivate then
		trigger.onActivate()
	end

	return true
end

local function runTrigger(condition)
	local trigger = condition.trigger
	trigger.triggered = true
	deferPendingConditions()
	if not trigger.onActivate then
		for _, actionID in ipairs(trigger.actions) do
			actionInvoker.Invoke(actionID)
		end
	end
end

local function isMetricSatisfied(condition)
	local value = condition.lastValue
	return (condition.atLeast == nil or value >= condition.atLeast)
		and (condition.atMost == nil or value <= condition.atMost)
end

-- Metric conditions compare a sampled value against `atLeast`/`atMost`. They are
-- edge triggered: firing once when the value enters the satisfied range, and
-- re-arming only once it leaves again, so a condition that stays true does not
-- fire every sample.
--
-- The edge is only consumed once the condition actually fires. A trigger that is
-- satisfied but currently blocked -- by an unmet prerequisite or the wrong stage --
-- keeps its edge and fires as soon as it becomes valid. Otherwise
-- "energy >= 3500 once metal >= 1800" would silently never fire when energy
-- happened to arrive first.
local function tryActivateMetric(condition)
	local trigger = condition.trigger

	if not isMetricSatisfied(condition) then
		condition.metricSatisfied = false
		if trigger.onProgress and isTriggerValid(trigger) then
			trigger.onProgress(condition.lastValue)
		end
		return false
	end

	if condition.metricSatisfied then
		return false
	end

	local activated = tryActivate(condition)
	condition.metricSatisfied = activated
	if not activated and not inPendingConditions[condition] then
		inPendingConditions[condition] = true
		pendingConditions[#pendingConditions + 1] = condition
	end
	return activated
end

deferPendingConditions = function()
	for i = 1, #pendingConditions do
		local condition = pendingConditions[i]
		pendingConditions[i] = nil
		inPendingConditions[condition] = nil
		scheduler.DeferActivationOncePerRound(tryActivateMetric, runTrigger, condition)
	end
end

local function tryActivateAndNotify(condition, onTryActivate)
	local activated = tryActivate(condition)
	onTryActivate(condition, conditionContext, activated)
	return activated
end

---Activates the condition's trigger in the next round, and returns nothing.
---A condition that needs the outcome passes onTryActivate(condition, context, activated),
---which is called before the trigger's actions run.
local function deferActivation(condition, onTryActivate)
	tallyOccurrence(condition)
	if onTryActivate then
		scheduler.DeferActivation(tryActivateAndNotify, runTrigger, condition, onTryActivate)
	else
		scheduler.DeferActivation(tryActivate, runTrigger, condition)
	end
end

local function tryActivateForOccurrence(condition, occurrence)
	local result = occurrence[condition]
	if result.activated then
		return false
	end
	local cache = scheduler.GetRoundCache("occurrences") ---@as table
	local roundResult = table_ensure(cache, condition)
	result.roundResult = roundResult
	result.activated = tryActivate(condition)
	roundResult.activated = roundResult.activated or result.activated
	return result.activated
end

local function deferActivationForOccurrence(condition, occurrence)
	local result = occurrence[condition]
	if not result then
		result = {}
		occurrence[condition] = result
		tallyOccurrence(condition)
	end
	local activatedInRound = result.roundResult and result.roundResult.activated
	if activatedInRound then
		return
	end
	result.isRetried = result.roundResult ~= nil
	scheduler.DeferActivationForOccurrence(tryActivateForOccurrence, runTrigger, condition, occurrence)
end

local function isOccurrenceRetried(condition, occurrence)
	return occurrence[condition].isRetried
end

---Compares the metric's net value with its range in the next round.
local function deferEvaluation(condition, value)
	condition.lastValue = value
	local satisfied = isMetricSatisfied(condition)
	if satisfied ~= condition.metricSatisfied or (not satisfied and condition.trigger.onProgress) then
		scheduler.DeferActivationOncePerRound(tryActivateMetric, runTrigger, condition)
	end
end

local function deferActivationByTriggerID(triggerID)
	deferActivation(triggers[triggerID].condition)
end

local function deferEvaluationByTriggerID(triggerID, value)
	deferEvaluation(triggers[triggerID].condition, value)
end

----------------------------------------------------------------
--- Callin Dispatch:
----------------------------------------------------------------

local function dispatchToHandlers(handlersByType, ...)
	for conditionType, handler in pairs(handlersByType) do
		local conditions = conditionsByType[conditionType]
		if conditions then
			for i = 1, #conditions do
				handler(conditions[i], conditionContext, ...)
			end
		end
	end
end

-- Dispatches a callin to the handler of every condition that listens for it.
-- Each handler receives (condition, conditionContext, ...callin args).
local function dispatchCallin(callinName, ...)
	local handlersByType = callins[callinName]
	if not handlersByType then
		return
	end
	handleEvent(dispatchToHandlers, handlersByType, ...)
end

local function dispatchToCondition(callinName, eventKey, condition, ...)
	local handlersByType = callins[callinName]
	local handler = handlersByType and handlersByType[condition.type]
	if handler then
		scheduler.HandleKeyedEvent(eventKey, handler, condition, conditionContext, ...)
	end
end

local function getEventKey(prefix, unitID, eventKeySuffix)
	return prefix .. " " .. unitID .. " " .. eventKeySuffix
end

-- Location triggers share area tracking's per-frame poll, one per distinct area and team,
-- and handlers receive only the units that crossed a tracking boundary.

local function dispatchAreaCrossings(callinName, unitIDs, condition)
	local areaKey = GG["MissionAPI"].Modules.AreaTracking.GetCurrentAreaKey(condition.parameters.area)
	for _, unitID in ipairs(unitIDs) do
		dispatchToCondition(callinName, getEventKey(callinName, unitID, areaKey), condition, { unitID })
	end
end

local function onUnitsEnteredArea(unitIDs, condition)
	dispatchAreaCrossings("UnitsEnteredArea", unitIDs, condition)
end

local function onUnitsLeftArea(unitIDs, condition)
	dispatchAreaCrossings("UnitsLeftArea", unitIDs, condition)
end

local function trackUnitsInAreas()
	local enteredHandlers, leftHandlers = callins.UnitsEnteredArea or {}, callins.UnitsLeftArea or {}
	local areaTracking = GG["MissionAPI"].Modules.AreaTracking
	for _, trigger in pairs(triggers) do
		local condition = trigger.condition
		if enteredHandlers[condition.type] or leftHandlers[condition.type] then
			local parameters = condition.parameters
			areaTracking.TrackUnitsInArea(
				parameters.area,
				parameters.includeUnit.teamName,
				condition,
				onUnitsEnteredArea,
				onUnitsLeftArea
			)
		end
	end
end

local function onVariableWritten(key)
	dispatchCallin("VariableWritten", key)
end

local function markDetectionDirty(unitID, allyTeamID)
	if Spring.GetUnitIsDead(unitID) ~= false then
		return
	end
	if not detections[unitID] then
		detections[unitID] = {}
		detectionCount = detectionCount + 1
	end
	detections[unitID][allyTeamID] = true
end

local function updateUnitDetection(unitID)
	local changedAllyTeams = detections[unitID]
	if changedAllyTeams then
		detections[unitID] = nil
		detectionCount = detectionCount - 1
		detectionLevels.Update({ [unitID] = changedAllyTeams }, dispatchCallin)
	end
end

local function onCameraControlChanged(started)
	dispatchCallin("CameraControlChanged", started)
end

local function onCameraActionChanged(started)
	dispatchCallin("CameraActionChanged", started)
end

local function onCutsceneChanged(cutsceneID, started)
	dispatchCallin("CutsceneChanged", cutsceneID, started)
end

local function dispatchAiSignal(callinName, ...)
	if callinName then
		dispatchCallin(callinName, ...)
		return true
	end
end

----------------------------------------------------------------
--- Utility Functions:
----------------------------------------------------------------

local function removeUnit(unitID)
	buildFrameOwners[unitID] = nil
	constructionStarts[unitID] = nil
	wasUnderConstruction[unitID] = nil
	untrackUnitID(unitID)
end

local function isFeatureInArea(featureID, area)
	-- FIXME: shape tables are replaced, not updated, so have to be re-resolved like this.
	-- FIXME: pre-resolve them without making the mission save/load harder to do?
	area = GG["MissionAPI"].Modules.Areas.ResolveArea(area)
	if area == nil then
		return false
	end
	local featureX, _, featureZ = Spring.GetFeaturePosition(featureID)
	return math.isPointInArea(featureX, featureZ, area)
end

-- The owner is the builder that created the frame. Assisting builders never own it.
local function isBuildFrameOwner(buildeeID, builderName, builderDefName)
	if not builderName and not builderDefName then
		return true
	end
	local builder = buildFrameOwners[buildeeID] ---@as table?
	return builder ~= nil and isUnitMatch(builder.id, builderName, builderDefName)
end

local function inFactory(buildeeID)
	local builder = buildFrameOwners[buildeeID]
	return builder and builder.isFactory
end

local function deferActivationForConstructionStart(condition, buildeeID)
	deferActivationForOccurrence(condition, table_ensure(constructionStarts, buildeeID))
end

local function addIncomeFromReclaimStep(featureID)
	local metalBefore = metalBeforeReclaimStep[featureID]
	if not metalBefore then
		return
	end
	metalBeforeReclaimStep[featureID] = nil

	local energyBefore = energyBeforeReclaimStep[featureID] ---@as number
	energyBeforeReclaimStep[featureID] = nil

	local metal, _, energy = Spring.GetFeatureResources(featureID) ---@type number, number, number
	local t = table_ensure(teamReclaimIncome, featureReclaimTeam[featureID])
	t.metal = (t.metal or 0) + metalBefore - metal
	t.energy = (t.energy or 0) + energyBefore - energy
end

local function advance()
	scheduler.Run()
	if Spring.GetGameRulesParam("gamePaused") ~= 1 then
		scheduler.Wait()
	end
end

local function endIdleCameraControl()
	if not camera.IsCameraActionPlaying() then
		camera.EndCameraControl()
	end
end

----------------------------------------------------------------
--- Call-ins:
----------------------------------------------------------------

function gadget:GameStart()
	dispatchCallin("VariablesInitialized")
	dispatchCallin("GameStart")
	advance()
end

function gadget:GameFrame(frameNumber)
	if not inFrameEnd then
		scheduler.Run()
	end
	inFrameEnd = false
	scheduler.Wait()

	-- Displayed countdowns tick together on whole seconds, non-displayed ones
	-- relative to their creation frame (see Decrement() in countdowns.lua):
	local endedCountdownIDs, countdownTicks = countdowns.Decrement(frameNumber)
	for i = 1, #countdownTicks do
		dispatchCallin("CountdownTick", countdownTicks[i].id, countdownTicks[i].timeRemaining)
	end
	for i = 1, #endedCountdownIDs do
		dispatchCallin("CountdownEnded", endedCountdownIDs[i])
	end

	if frameNumber % cameraAreasIntervalFrames == 0 then
		cameraAreas.Update()
	end

	if frameNumber % seismicIntervalFrames == 0 then
		local n = seismicContacts.UpdateContacts(undetectedUnits, contactAllyTeams)
		for i = 1, n do
			markDetectionDirty(undetectedUnits[i], contactAllyTeams[i])
		end
	end
end

function gadget:GameFramePost(frameNumber)
	if frameNumber % Game.gameSpeed == 0 then
		teamReclaimIncomeSnapshot = teamReclaimIncome
		teamReclaimIncome = {}
	end

	cameraAreas.EndLostViews()
	dispatchCallin("GameFramePost", frameNumber)

	if detectionCount > 0 then
		detectionLevels.Update(detections, dispatchCallin)
		for unitID in pairs(detections) do
			detections[unitID] = nil
		end
		detectionCount = 0
	end

	if next(buildPlacements) ~= nil then
		for builderID, unitDefID in pairs(buildPlacements) do
			local buildeeID = Spring.GetUnitIsBuilding(builderID)
			if buildeeID and Spring.GetUnitIsBeingBuilt(buildeeID) and Spring.GetUnitDefID(buildeeID) == unitDefID then
				dispatchCallin("BuildAssisted", buildeeID, unitDefID, Spring.GetUnitTeam(buildeeID), builderID)
			end
		end
		buildPlacements = {}
	end

	advance()
	inFrameEnd = true
end

function gadget:TeamDied(teamID)
	dispatchCallin("TeamDied", teamID)
end

local function onMetaUnitAdded(unitID, unitDefID, unitTeam)
	-- Other gadgets may create units within a spawn action. Assign loadout names only to loadout units.
	local mapi = GG.MissionAPI
	if mapi.nameOfUnitBeingSpawned and mapi.unitIDBeingSpawned == nil then
		mapi.unitIDBeingSpawned = unitID
	end

	dispatchCallin("MetaUnitAdded", unitID, unitDefID, unitTeam)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = table.copy(trackedUnitNames[unitID] or {})

	if mapi.unitIDBeingSpawned == unitID then
		unitNames[mapi.nameOfUnitBeingSpawned] = true
	end
	statistics.Increment(conditionTypes.UnitsOwned, unitTeam, unitDefName, unitNames)
end
function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	handleEvent(onMetaUnitAdded, unitID, unitDefID, unitTeam)
end

local function onMetaUnitRemoved(unitID, unitDefID, unitTeam)
	dispatchCallin("MetaUnitRemoved", unitID, unitDefID, unitTeam)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}
	statistics.Decrement(conditionTypes.UnitsOwned, unitTeam, unitDefName, unitNames)

	-- Don't untrack unit here, as other call-ins run after this one (UnitDestroyed, UnitTaken, ...)
end
function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	handleEvent(onMetaUnitRemoved, unitID, unitDefID, unitTeam)
end

-- AllowUnitTransfer can tell captured units from shared ones; UnitGiven, UnitTaken cannot.
function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	capturedUnits[unitID] = capture or nil
	return true
end

local function onUnitTaken(unitID, unitDefID, oldTeam, newTeam)
	updateUnitDetection(unitID)
	dispatchCallin("UnitTaken", unitID, unitDefID, oldTeam, newTeam, capturedUnits[unitID] == true)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}
	statistics.Increment(conditionTypes.TotalUnitsCaptured, newTeam, unitDefName, unitNames)
end
function gadget:UnitTaken(unitID, unitDefID, oldTeam, newTeam)
	handleEvent(onUnitTaken, unitID, unitDefID, oldTeam, newTeam)
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	dispatchCallin("UnitGiven", unitID, unitDefID, newTeam, oldTeam, capturedUnits[unitID] == true)
	capturedUnits[unitID] = nil
end

function gadget:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z, facing)
	if x then
		buildPlacements[builderID] = unitDefID
	end
	return true
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	dispatchCallin("UnitCreated", unitID, unitDefID, unitTeam, builderID)

	if builderID then
		buildPlacements[builderID] = nil
	end

	local beingBuilt = Spring.GetUnitIsBeingBuilt(unitID)
	if beingBuilt then
		if needsBuildStartSet then
			wasUnderConstruction[unitID] = true
		end
		if needsBuildOwnerMap and builderID then
			local builderDefID = Spring.GetUnitDefID(builderID)
			buildFrameOwners[unitID] = {
				id = builderID,
				defID = builderDefID,
				isFactory = UnitDefs[builderDefID].isFactory,
			}
		end
	end
end

function gadget:UnitBuildStepPost(unitID)
	dispatchCallin("UnitBuildStepPost", unitID)
end

local function onUnitFinished(unitID, unitDefID, unitTeam)
	dispatchCallin("UnitFinished", unitID, unitDefID, unitTeam)

	buildFrameOwners[unitID] = nil
	constructionStarts[unitID] = nil
	wasUnderConstruction[unitID] = nil

	-- Don't count units spawned by SpawnUnits action, nor starting commanders, initial loadout, wildlife, etc.
	if not GG["MissionAPI"].spawningUnit and Spring.GetGameFrame() > 0 then
		local unitDefName = UnitDefs[unitDefID].name
		statistics.Increment(conditionTypes.TotalUnitsBuilt, unitTeam, unitDefName)
	end
end
function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	handleEvent(onUnitFinished, unitID, unitDefID, unitTeam)
end

local function onUnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	updateUnitDetection(unitID)
	dispatchCallin("UnitDestroyed", unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	detectionLevels.RemoveUnitLevels(unitID)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}

	-- The unit's team lost a unit:
	statistics.Increment(conditionTypes.TotalUnitsLost, unitTeam, unitDefName, unitNames)

	-- The attacker's team kills an enemy unit:
	if attackerTeam and Spring.GetTeamAllyTeamID(attackerTeam) ~= Spring.GetTeamAllyTeamID(unitTeam) then
		statistics.Increment(conditionTypes.TotalUnitsKilled, attackerTeam, unitDefName, unitNames)
	end

	-- TODO: Will become a general method for informing presentation layer that a unit is gone.
	GG["MissionAPI"].Modules.UnitMarkers.RemoveUnitMarkers(unitID)
	-- Conditions in the same frame still test the dead unit's names.
	scheduler.DeferFirst(removeUnit, unitID)
end
function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	handleEvent(onUnitDestroyed, unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
end

function gadget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag, _, _, _, fromInsert)
	dispatchCallin("UnitCommand", unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag, fromInsert)
end

function gadget:UnitIdlePost(unitID, idled)
	dispatchCallin("UnitIdlePost", unitID, idled)
end

function gadget:AllowUnitBuildStep(builderID, builderTeamID, unitID, unitDefID, buildStep)
	if buildStep < 0 then
		local health, maxHealth, _, _, buildProgress = Spring.GetUnitHealth(unitID)
		if health and maxHealth and (health + maxHealth * buildStep) <= 0 then
			local _, metalCost = Spring.GetUnitCosts(unitID) ---@as number, number
			local reclaimMetal = metalCost * (buildProgress or 1) * RECLAIM_UNIT_EFFICIENCY

			local t = table_ensure(teamReclaimIncome, builderTeamID)
			t.metal = (t.metal or 0) + reclaimMetal
		end
	end
	return true
end

function gadget:AllowFeatureBuildStep(builderID, builderTeamID, featureID, featureDefID, buildStep)
	addIncomeFromReclaimStep(featureID)

	-- Negative buildStep means reclaim
	if buildStep < 0 then
		featureReclaimTeam[featureID] = builderTeamID

		-- Reclaim Fix enlarges the step, so the team receives more than buildStep's fraction.
		local metal, _, energy = Spring.GetFeatureResources(featureID)
		metalBeforeReclaimStep[featureID] = metal
		energyBeforeReclaimStep[featureID] = energy
	end
	return true
end

function gadget:FeatureBuildStepPost(featureID)
	addIncomeFromReclaimStep(featureID)
end

function gadget:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	local transportDefID = Spring.GetUnitDefID(transportID)
	dispatchCallin("UnitLoaded", unitID, unitDefID, unitTeam, transportID, transportDefID, transportTeam)
end

function gadget:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	local transportDefID = Spring.GetUnitDefID(transportID)
	dispatchCallin("UnitUnloaded", unitID, unitDefID, unitTeam, transportID, transportDefID, transportTeam)
end

function gadget:UnitDamaged(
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
	dispatchCallin(
		"UnitDamaged",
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
end

function gadget:StockpileChanged(unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
	dispatchCallin("StockpileChanged", unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
end

function gadget:UnitEnteredLos(unitID, unitTeam, losAllyTeamID, unitDefID)
	markDetectionDirty(unitID, losAllyTeamID)
end

function gadget:UnitLeftLos(unitID, unitTeam, losAllyTeamID, unitDefID)
	markDetectionDirty(unitID, losAllyTeamID)
end

function gadget:UnitEnteredRadar(unitID, unitTeam, radarAllyTeamID, unitDefID)
	markDetectionDirty(unitID, radarAllyTeamID)
end

function gadget:UnitLeftRadar(unitID, unitTeam, radarAllyTeamID, unitDefID)
	markDetectionDirty(unitID, radarAllyTeamID)
end

function gadget:UnitSeismicPing(x, y, z, strength, seismicAllyTeamID, unitID, unitDefID)
	seismicContacts.RecordPing(seismicAllyTeamID, unitID)
	markDetectionDirty(unitID, seismicAllyTeamID)
end

function gadget:FeatureCreated(featureID, allyTeamID)
	local featureDefID = Spring.GetFeatureDefID(featureID)

	-- Other gadgets may create features within a spawn action. Assign loadout names only to loadout features.
	local mapi = GG.MissionAPI
	if mapi.defIDOfFeatureBeingSpawned == featureDefID then
		trackFeature(mapi.nameOfFeatureBeingSpawned, featureID)
		mapi.defIDOfFeatureBeingSpawned = nil
	end

	dispatchCallin("FeatureCreated", featureID, featureDefID)
end

function gadget:FeatureDestroyed(featureID, attackerAllyTeamID)
	addIncomeFromReclaimStep(featureID)

	local featureDefID = Spring.GetFeatureDefID(featureID)
	local _, _, _, _, reclaimLeft = Spring.GetFeatureResources(featureID)
	local reclaimerTeamID = featureReclaimTeam[featureID]

	-- FeatureReclaimed / FeatureDestroyed handlers self-guard on reclaimerTeamID + reclaimLeft.
	dispatchCallin("FeatureDestroyed", featureID, featureDefID, attackerAllyTeamID, reclaimerTeamID, reclaimLeft)

	featureReclaimTeam[featureID] = nil
	scheduler.DeferFirst(untrackFeatureID, featureID)
end

function gadget:RecvLuaMsg(message, playerID)
	local interfaceEventCallin, eventID = interface.ReadEvent(message, playerID)
	if interfaceEventCallin then
		dispatchCallin(interfaceEventCallin, eventID, playerID)
		return true
	end

	local cameraActionID = camera.ReadCameraActionEnded(message, playerID)
	if cameraActionID then
		handleEvent(camera.OnCameraActionEnded, cameraActionID)
		-- A trigger can start another camera action when this one ends.
		scheduler.DeferLast(endIdleCameraControl)
		return true
	end

	if cameraAreas.Receive(message, playerID) then
		return true
	end

	return dispatchAiSignal(aiSignals.ReadSignal(message, playerID))
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end

	conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
	triggers = GG["MissionAPI"].Triggers
	conditionsByType = VFS.Include("luarules/mission_api/conditions_loader.lua").IndexConditionsByType(triggers)
	trackedUnitNames = GG["MissionAPI"].trackedUnitNames
	callins = {}
	for callinName, handlersByType in pairs(GG["MissionAPI"].ConditionDefinitions.Callins) do
		local handlersWithConditions = {}
		for conditionType, handler in pairs(handlersByType) do
			if conditionsByType[conditionType] then
				handlersWithConditions[conditionType] = handler
			end
		end
		if next(handlersWithConditions) then
			callins[callinName] = handlersWithConditions
		end
	end

	actionInvoker = VFS.Include("luarules/mission_api/action_invoker.lua")

	scheduler = GG["MissionAPI"].Modules.Scheduler
	handleEvent = scheduler.HandleEvent

	seismicContacts = GG["MissionAPI"].Modules.SeismicContacts
	seismicIntervalFrames = seismicContacts.UpdateInterval
	detectionLevels = GG["MissionAPI"].Modules.DetectionLevels
	countdowns = GG["MissionAPI"].Modules.Countdowns
	camera = GG["MissionAPI"].Modules.Camera
	interface = GG["MissionAPI"].Modules.Interface
	aiSignals = GG["MissionAPI"].Modules.AiSignals
	cameraAreas = GG["MissionAPI"].Modules.CameraAreas
	cameraAreasIntervalFrames = cameraAreas.UpdateIntervalFrames

	prerequisites = VFS.Include("luarules/mission_api/prerequisites.lua")
	prerequisites.Init({
		triggers = triggers,
		conditionKinds = GG["MissionAPI"].ConditionDefinitions.Kinds,
		isTriggerActiveInStage = isTriggerActiveInStage,
		isMetricSatisfied = isMetricSatisfied,
		isOccurrenceRetried = isOccurrenceRetried,
	})

	statistics = VFS.Include("luarules/mission_api/statistics.lua")
	statistics.Init({
		processConditionsOfType = processConditionsOfType,
		deferActivation = deferActivation,
		deferEvaluation = deferEvaluation,
		conditionKinds = GG["MissionAPI"].ConditionDefinitions.Kinds,
	})
	-- TODO: Resolve flat globals vs imports vs the DI pattern (above).
	GG["MissionAPI"].ActivateTrigger = deferActivationByTriggerID
	GG["MissionAPI"].EvaluateMetric = deferEvaluationByTriggerID

	local tracking = GG["MissionAPI"].Modules.Tracking
	doesUnitHaveName = tracking.DoesUnitHaveName
	untrackUnitID = tracking.UntrackUnitID
	doesFeatureHaveName = tracking.DoesFeatureHaveName
	trackFeature = tracking.TrackFeature
	untrackFeatureID = tracking.UntrackFeatureID

	isUnitMatch = GG["MissionAPI"].Modules.UnitQuery.IsUnitMatch
	isUnitIncluded = GG["MissionAPI"].Modules.UnitQuery.IsUnitIncluded

	GG["MissionAPI"].Modules.Variables.VariableWritten(onVariableWritten)
	GG["MissionAPI"].Modules.Stages.StageChanged(deferPendingConditions)
	scheduler.RoundStarted(deferPendingConditions)

	camera.CameraControlChanged(onCameraControlChanged)
	camera.CameraActionChanged(onCameraActionChanged)
	GG["MissionAPI"].Modules.Cutscenes.CutsceneChanged(onCutsceneChanged)
	interface.PublishAwaitedKinds(callins)

	conditionContext = {
		ActivateTrigger = deferActivation,
		---Each unit is a separate event. Events that share an occurrence must pass the same table for it.
		ActivateTriggerForUnit = function(condition, unitID, eventKeySuffix, occurrence)
			local eventKey = getEventKey(condition.type, unitID, eventKeySuffix or "")
			scheduler.HandleKeyedEvent(
				eventKey,
				occurrence and deferActivationForOccurrence or deferActivation,
				condition,
				occurrence
			)
		end,
		EvaluateMetric = deferEvaluation,
		IsTriggerExhausted = function(condition)
			return isTriggerExhausted(condition.trigger)
		end,
		IsTriggerValid = function(condition)
			return isTriggerValid(condition.trigger)
		end,
		DoesUnitHaveName = doesUnitHaveName,
		IsUnitIncluded = isUnitIncluded,
		DoesFeatureHaveName = doesFeatureHaveName,
		IsBuildFrameOwner = isBuildFrameOwner,
		InFactory = inFactory,
		ActivateTriggerOncePerBuildee = deferActivationForConstructionStart,
		WasUnderConstruction = wasUnderConstruction,
		IsFeatureInArea = isFeatureInArea,
		ConstructionState = constructionState,
		StockpileState = stockpileState,
		DwellingUnitsInAreas = dwellingUnitsInAreas,
		RevealedLocations = revealedLocations,
		GatheredUnitsInAreas = gatheredUnitsInAreas,
		OccupiedAreas = occupiedAreas,
		GetReclaimIncomeSnapshot = function(teamID)
			return teamReclaimIncomeSnapshot[teamID]
		end,
	}

	trackUnitsInAreas()

	processConditionsOfType(conditionTypes.CameraShowsArea, function(condition)
		cameraAreas.Watch(condition, condition.parameters.area)
	end)
	cameraAreas.Update()

	local hasConditionType = {}
	for _, typeID in pairs(conditionTypes) do
		hasConditionType[typeID] = false
	end
	for _, trigger in pairs(triggers) do
		local condition = trigger.condition
		hasConditionType[condition.type] = true
		local parameters = condition.parameters
		if
			parameters ~= nil
			and (
				parameters.builderName
				or parameters.builderDefName
				or parameters.factoryName
				or parameters.factoryDefName
			)
		then
			needsBuildOwnerMap = true
		end
	end

	needsBuildOwnerMap = needsBuildOwnerMap
		or hasConditionType[conditionTypes.ConstructionCanceled]
		or hasConditionType[conditionTypes.ProductionCanceled]
	needsBuildStartSet = hasConditionType[conditionTypes.ConstructionFinished]

	-- Check support for hot callins. These tend to be heavy in bursts not on average.
	-- Only remain subscribed to these when the loaded mission actually requires them.
	for callinName, needed in pairs({
		AllowUnitCreation = hasConditionType[conditionTypes.ConstructionStarted],
		AllowUnitBuildStep = hasConditionType[conditionTypes.ResourceIncome] and INCOME_ON_FULL_UNIT_RECLAIM,
		AllowFeatureBuildStep = hasConditionType[conditionTypes.ResourceIncome]
			or hasConditionType[conditionTypes.FeatureReclaimed]
			or hasConditionType[conditionTypes.FeatureDestroyed],
		FeatureBuildStepPost = hasConditionType[conditionTypes.ResourceIncome],
		UnitBuildStepPost = hasConditionType[conditionTypes.ConstructionProgress],
		UnitDamaged = hasConditionType[conditionTypes.UnitAttacked],
		StockpileChanged = hasConditionType[conditionTypes.StockpileCount]
			or hasConditionType[conditionTypes.StockpileProgress],
	}) do
		if not needed then
			gadgetHandler:RemoveCallIn(callinName)
		end
	end
end

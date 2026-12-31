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

local CHAT_ACTION_EDITOR_MODE = "editormode"
local RULESPARAM_EDITOR_MODE = "missionEditorMode"

local INCOME_ON_FULL_UNIT_RECLAIM = Game.reclaimUnitMethod == 1 and Game.reclaimUnitDrainHealth
local RECLAIM_UNIT_EFFICIENCY = Game.reclaimUnitEfficiency

local triggers, conditionTypes, conditionsByType, conditionContext ---@type table<string, table>, table, table, table

local callins ---@type table
local needsBuildOwnerMap = false
local needsBuildStartSet = false

local actionInvoker
local scheduler ---@type table
local handleEvent ---@type function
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
local untrackUnitID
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
local detections = {}
local detectionCount = 0
local undetectedUnits = {}
local capturedUnits = {}

-- In editor mode, what the mission listens with once it starts.
local unpluggedCallins, unpluggedConditionsByType ---@type table?, table?
local gamePreloaded, gameStarted, gameOver = false, false, false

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

	for _, prerequisiteTriggerID in pairs(trigger.settings.prerequisites) do
		if not triggers[prerequisiteTriggerID].triggered then
			return false
		end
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

-- The tally runs even while the trigger is blocked by its stage or
-- prerequisites, so what the player already did still counts once it is valid.
local function tallyOccurrence(condition)
	if isTallied(condition) then
		condition.occurrenceCount = condition.occurrenceCount + 1
	end
end

local function tryActivate(condition)
	local trigger = condition.trigger
	tallyOccurrence(condition)

	if not isTriggerValid(trigger) then
		return false
	end

	if isTallied(condition) and condition.occurrenceCount < (trigger.repeatCount + 1) * condition.count then
		if trigger.onProgress then
			trigger.onProgress(condition.occurrenceCount)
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
	if not trigger.triggered then
		trigger.triggered = true
		deferPendingConditions()
	end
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

local function tryActivateAndNotify(condition, onTryActivate, argument)
	local activated = tryActivate(condition)
	onTryActivate(condition, conditionContext, argument, activated)
	return activated
end

---Activates the condition's trigger in the next round, and returns nothing.
---A condition that needs the outcome passes onTryActivate(condition, context, argument, activated),
---which is called before the trigger's actions run.
local function deferActivation(condition, onTryActivate, argument)
	if onTryActivate then
		scheduler.DeferActivation(tryActivateAndNotify, runTrigger, condition, onTryActivate, argument)
	else
		scheduler.DeferActivation(tryActivate, runTrigger, condition)
	end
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

local function dispatchToCondition(callinName, condition, ...)
	local handlersByType = callins[callinName]
	local handler = handlersByType and handlersByType[condition.type]
	if handler then
		handleEvent(handler, condition, conditionContext, ...)
	end
end

-- Location triggers share area tracking's per-frame poll, one per distinct area and team,
-- and handlers receive only the units that crossed a tracking boundary.

local function onUnitsEnteredArea(unitIDs, condition)
	dispatchToCondition("UnitsEnteredArea", condition, unitIDs)
end

local function onUnitsLeftArea(unitIDs, condition)
	dispatchToCondition("UnitsLeftArea", condition, unitIDs)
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

local function markDetectionDirty(unitID)
	if not detections[unitID] then
		detections[unitID] = true
		detectionCount = detectionCount + 1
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

local function onCutsceneTick(cutsceneID, framesElapsed)
	dispatchCallin("CutsceneTick", cutsceneID, framesElapsed)
end

local function listenToCutscenes(cutscenes)
	cutscenes.CutsceneChanged(onCutsceneChanged)
	cutscenes.CutsceneTicked(onCutsceneTick)
end

local function registerMessageTypes()
	local function onCameraActionEnded(payload, playerID)
		local cameraActionID = camera.ReadCameraActionEnded(payload, playerID)
		if cameraActionID then
			handleEvent(camera.OnCameraActionEnded, cameraActionID)
			if not camera.IsCameraActionPlaying() then
				handleEvent(camera.EndCameraControl)
			end
		end
	end

	local function onInterfaceEvent(payload, playerID)
		local callinName, eventID = interface.ReadEvent(payload, playerID)
		if callinName then
			dispatchCallin(callinName, eventID, playerID)
		end
	end

	local function dispatchAiSignal(callinName, ...)
		if callinName then
			dispatchCallin(callinName, ...)
		end
	end

	local function onAiSignal(payload, playerID)
		dispatchAiSignal(aiSignals.ReadSignal(payload, playerID))
	end

	gadgetHandler:RegisterLuaMsg(camera.MessageType, onCameraActionEnded)
	gadgetHandler:RegisterLuaMsg(cameraAreas.MessageType, cameraAreas.Receive)
	gadgetHandler:RegisterLuaMsg(interface.MessageType, onInterfaceEvent)
	gadgetHandler:RegisterLuaMsg(aiSignals.MessageType, onAiSignal)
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

-- ConstructionStarted sees a buildee from both UnitCreated and BuildAssisted.
-- Each condition activates its trigger once per buildee, from the callin whose activation goes through first.
local function claimConstructionStart(buildeeID, condition)
	local claims = constructionStarts[buildeeID]
	if claims then
		claims[condition] = true
		return
	end
	constructionStarts[buildeeID] = { [condition] = true }
end

local function hasConstructionStarted(buildeeID, condition)
	local claims = constructionStarts[buildeeID]
	return claims and claims[condition]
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

----------------------------------------------------------------
--- Call-ins:
----------------------------------------------------------------

function gadget:GamePreload()
	gamePreloaded = true
end

function gadget:GameStart()
	gameStarted = true
	dispatchCallin("VariablesInitialized")
	dispatchCallin("GameStart")
end

function gadget:GameOver()
	gameOver = true
end

function gadget:GameFrame(frameNumber)
	-- Displayed countdowns tick together on whole seconds, non-displayed ones
	-- relative to their creation frame (see Decrement() in countdowns.lua):
	local endedCountdownIDs, countdownTicks = countdowns.Decrement(frameNumber)
	for i = 1, #countdownTicks do
		dispatchCallin("CountdownTick", countdownTicks[i].id, countdownTicks[i].timeRemaining)
	end
	for i = 1, #endedCountdownIDs do
		dispatchCallin("CountdownEnded", endedCountdownIDs[i])
	end

	dispatchCallin("GameFrame", frameNumber)

	if frameNumber % cameraAreasIntervalFrames == 0 then
		cameraAreas.Update()
	end

	if frameNumber % seismicIntervalFrames == 0 then
		local n = seismicContacts.UpdateContacts(undetectedUnits)
		for i = 1, n do
			markDetectionDirty(undetectedUnits[i])
		end
	end
end

function gadget:GameFramePost(frameNumber)
	if frameNumber % Game.gameSpeed == 0 then
		teamReclaimIncomeSnapshot = teamReclaimIncome
		teamReclaimIncome = {}
	end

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
	dispatchCallin("UnitDestroyed", unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)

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
	removeUnit(unitID)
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
	markDetectionDirty(unitID)
end

function gadget:UnitLeftLos(unitID, unitTeam, losAllyTeamID, unitDefID)
	markDetectionDirty(unitID)
end

function gadget:UnitEnteredRadar(unitID, unitTeam, radarAllyTeamID, unitDefID)
	markDetectionDirty(unitID)
end

function gadget:UnitLeftRadar(unitID, unitTeam, radarAllyTeamID, unitDefID)
	markDetectionDirty(unitID)
end

function gadget:UnitSeismicPing(x, y, z, strength, seismicAllyTeamID, unitID, unitDefID)
	seismicContacts.RecordPing(seismicAllyTeamID, unitID)
	markDetectionDirty(unitID)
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
	untrackFeatureID(featureID)
end

--- Starts the mission as a new game would, with the units already on the map as its first units.
local function leaveEditorMode()
	callins, conditionsByType = unpluggedCallins, unpluggedConditionsByType ---@as table, table
	unpluggedCallins, unpluggedConditionsByType = nil, nil
	GG["MissionAPI"].EditorMode = false
	Spring.SetGameRulesParam(RULESPARAM_EDITOR_MODE, 0)

	-- In one event, so the initial stage is active before any trigger reacts to the units.
	handleEvent(function()
		for _, unitID in ipairs(Spring.GetAllUnits()) do
			if Spring.GetUnitIsDead(unitID) == false then
				local unitDefID, teamID = Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID)
				onMetaUnitAdded(unitID, unitDefID, teamID)
				for _, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
					gadget:UnitEnteredLos(unitID, teamID, allyTeamID, unitDefID)
				end
			end
		end
		if gamePreloaded then
			GG["MissionAPI"].StartMission()
		end
	end)
	if gameStarted then
		gadget:GameStart()
	end
	trackUnitsInAreas()
end

local function editorModeCommand(_, _, words, playerID)
	local isSpectator = select(3, Spring.GetPlayerInfo(playerID, false))
	if words[1] == "off" and unpluggedCallins and not isSpectator and not gameOver then
		leaveEditorMode()
	end
end

-- The rules param outlasts a reload, and tells whether the mission had started by then.
local function isInEditorMode()
	return GG["MissionAPI"].EditorMode
		and (Spring.GetGameFrame() <= 0 or Spring.GetGameRulesParam(RULESPARAM_EDITOR_MODE) == 1)
end

-- Without conditions to dispatch to, no trigger can activate and nothing is counted.
local function enterEditorMode()
	unpluggedCallins, unpluggedConditionsByType = callins, conditionsByType
	callins, conditionsByType = {}, {}
	gamePreloaded = Spring.GetGameFrame() > 0
	gameStarted = gamePreloaded
	Spring.SetGameRulesParam(RULESPARAM_EDITOR_MODE, 1)
	gadgetHandler:AddChatAction(CHAT_ACTION_EDITOR_MODE, editorModeCommand, "off: start the mission")
end

local function startListening()
	if isInEditorMode() then
		enterEditorMode()
	else
		trackUnitsInAreas()
	end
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

	camera.CameraControlChanged(onCameraControlChanged)
	camera.CameraActionChanged(onCameraActionChanged)
	listenToCutscenes(GG["MissionAPI"].Modules.Cutscenes)
	interface.PublishAwaitedKinds(callins)
	registerMessageTypes()

	conditionContext = {
		ActivateTrigger = deferActivation,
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
		ClaimConstructionStart = claimConstructionStart,
		HasConstructionStarted = hasConstructionStarted,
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

	startListening()
end

function gadget:Shutdown()
	gadgetHandler:RemoveChatAction(CHAT_ACTION_EDITOR_MODE)
end

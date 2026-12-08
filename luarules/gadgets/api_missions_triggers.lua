local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission API triggers",
		desc = "Monitor and activate triggers, and dispatch actions",
		date = "2023.03.16",
		layer = 1, -- MUST be loaded after api_missions
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local table_remove = table.remove
local table_pack = table.pack

local INCOME_ON_FULL_UNIT_RECLAIM = Game.reclaimUnitMethod == 1 and Game.reclaimUnitDrainHealth
local RECLAIM_UNIT_EFFICIENCY = Game.reclaimUnitEfficiency

local ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua")
local InterfaceEvents = VFS.Include("luarules/mission_api/interface_events.lua")
local interfaceEventCallins = { click = "ElementClicked", hotkey = "HotkeyUsed" }

local triggers ---@type table<string, table>
local conditionKinds, conditionTypes, conditionsByType, conditionContext ---@type table, table, table, table

local callins ---@type table
local unitsEnteredAreaHandlers ---@type table<string, function?>
local unitsLeftAreaHandlers ---@type table<string, function?>
local needsBuildOwnerMap = false
local needsBuildStartSet = false

local actionsDispatcher
local batch ---@type table
local runBatch, deferBatch ---@type function, function
local statistics ---@type table
local countdowns
local camera ---@type table
local squads, aiRegions, aiSignals ---@type table, table, table
local unknownAISignals = {}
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
local reclaimedFeatures = {}
local buildPlacements = {}
local buildFrameOwners = {}
local constructionStarts = {}
local detections = {}
local detectionCount = 0
local undetectedUnits = {}
local capturedUnits = {}

local pendingConditions, inPendingConditions = {}, {}
local evaluatePendingConditions
local pendingCompoundTriggers, inPendingCompoundTriggers = {}, {}
local evaluatePendingCompoundTriggers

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
		return trigger.triggered
	end
	return settings.maxRepeats ~= nil and trigger.repeatCount > settings.maxRepeats
end

local function hasDifficulty(trigger)
	local difficulties = trigger.settings.difficulties
	return difficulties == nil or next(difficulties) == nil or table.contains(difficulties, GG["MissionAPI"].Difficulty)
end

local function isTriggerValid(trigger)
	local settings = trigger.settings

	if not settings.active then
		return false
	end

	for _, prerequisiteTriggerID in pairs(settings.prerequisites) do
		if not triggers[prerequisiteTriggerID].triggered then
			return false
		end
	end

	if
		next(settings.stages)
		and not table.contains(settings.stages, GG["MissionAPI"].Modules.Stages.GetCurrentStageID())
	then
		return false
	end

	if isTriggerExhausted(trigger) or not hasDifficulty(trigger) then
		return false
	end

	--[[
	--TODO: co-op check
	if trigger.coop and not ??? then return false end
	]]

	return true
end

local function activate(trigger)
	trigger.triggered = true
	trigger.repeatCount = trigger.repeatCount + 1

	if trigger.onActivate then
		-- Objectives do not have an action list. They have an onActivate event.
		-- Activating an objective completes it rather than running any actions.
		trigger.onActivate(trigger)
	else
		for _, actionID in ipairs(trigger.actions) do
			actionsDispatcher.Invoke(actionID)
		end
	end
	if pendingConditions[1] ~= nil then
		batch.DeferNetValue(evaluatePendingConditions, pendingConditions)
	end
	if pendingCompoundTriggers[1] ~= nil then
		batch.DeferNetValue(evaluatePendingCompoundTriggers, pendingCompoundTriggers)
	end
end

-- A compound trigger activates when all of its conditions are satisfied at the end of a batch.
-- They are edge-triggered like metrics, and re-armed once any condition stops being satisfied.
-- When activated, their event conditions are restarted but metric conditions keep their state.
local function evaluateCompoundTrigger(trigger)
	local conditions = trigger.conditions
	for i = 1, #conditions do
		if not conditions[i].satisfied then
			trigger.armed = true
			return
		end
	end
	if not trigger.armed or isTriggerExhausted(trigger) or not hasDifficulty(trigger) then
		return
	end
	if not isTriggerValid(trigger) then
		if not inPendingCompoundTriggers[trigger] then
			inPendingCompoundTriggers[trigger] = true
			pendingCompoundTriggers[#pendingCompoundTriggers + 1] = trigger
		end
		return
	end

	trigger.armed = false
	for i = 1, #conditions do
		local condition = conditions[i]
		if conditionKinds[condition.type] == ConditionKinds.Event then
			local count = condition.count or 1
			condition.occurrences = condition.occurrences - count
			condition.satisfied = condition.occurrences >= count
			trigger.armed = true
		end
	end
	activate(trigger)
end

evaluatePendingCompoundTriggers = function()
	for _ = 1, #pendingCompoundTriggers do
		local trigger = table_remove(pendingCompoundTriggers, 1)
		inPendingCompoundTriggers[trigger] = nil
		evaluateCompoundTrigger(trigger)
	end
end

local function activateTrigger(condition)
	local trigger = condition.trigger
	if trigger.isCompound then
		condition.occurrences = condition.occurrences + 1
		if condition.occurrences >= (condition.count or 1) then
			condition.satisfied = true
			batch.DeferNetValue(evaluateCompoundTrigger, trigger)
		end
		return true
	end

	-- Event conditions tally occurrences and fire once per `count` of them, so
	-- `count = 4` fires on the 4th, then the 8th when repeating. `count` is nil
	-- or 1 for the common "every occurrence" case.
	-- The tally runs even while the trigger is blocked by its stage or
	-- prerequisites, so what the player already did still counts once it opens.
	local count = condition.count
	local isTallied = count and count > 1
	if isTallied then
		condition.occurrences = condition.occurrences + 1
	end

	if not isTriggerValid(trigger) then
		return false
	end

	if isTallied then
		if condition.occurrences < (trigger.repeatCount + 1) * count then
			if trigger.onProgress then
				trigger.onProgress(condition.occurrences)
			end
			return false
		end
	end

	activate(trigger)
	return true
end

local function isMetricSatisfied(condition, value)
	return (condition.atLeast == nil or value >= condition.atLeast)
		and (condition.atMost == nil or value <= condition.atMost)
end

-- Metric conditions compare a sampled value against `atLeast`/`atMost`. They are
-- edge triggered: firing once when the value enters the satisfied range, and
-- re-arming only once it leaves again, so a condition that stays true does not
-- fire every sample.
--
-- The edge is only consumed once the condition actually fires. A trigger that is
-- satisfied but currently blocked -- by an unmet prerequisite, the wrong stage or
-- difficulty -- keeps its edge and fires as soon as it becomes valid. Otherwise
-- "energy >= 3500 once metal >= 1800" would silently never fire when energy
-- happened to arrive first.
local function evaluateMetric(condition, value)
	condition.lastValue = value
	local trigger = condition.trigger
	local satisfied = isMetricSatisfied(condition, value)

	if trigger.isCompound then
		if satisfied ~= condition.satisfied then
			condition.satisfied = satisfied
			batch.DeferNetValue(evaluateCompoundTrigger, trigger)
		end
	elseif not satisfied then
		trigger.armed = true
		if trigger.onProgress and isTriggerValid(trigger) then
			trigger.onProgress(value)
		end
	elseif trigger.armed then
		-- Disarmed first, so that the trigger's actions cannot activate it again.
		trigger.armed = false
		if not activateTrigger(condition) then
			trigger.armed = true
			if not inPendingConditions[condition] then
				inPendingConditions[condition] = true
				pendingConditions[#pendingConditions + 1] = condition
			end
		end
	end
end

evaluatePendingConditions = function()
	for _ = 1, #pendingConditions do
		local condition = table_remove(pendingConditions, 1)
		inPendingConditions[condition] = nil
		evaluateMetric(condition, condition.lastValue)
	end
end

local function activateTriggerAndReport(condition, onTryActivate, argument)
	local activated = activateTrigger(condition)
	onTryActivate(condition, conditionContext, argument, activated)
end

---Activates the condition's trigger when the batch ends, and returns nothing.
---A condition that needs the outcome passes onTryActivate(condition, context, argument, activated).
local function deferActivation(condition, onTryActivate, argument)
	if onTryActivate then
		deferBatch(activateTriggerAndReport, condition, onTryActivate, argument)
	else
		deferBatch(activateTrigger, condition)
	end
end

local function evaluateLastValue(condition)
	evaluateMetric(condition, condition.lastValue)
end

---Evaluates the metric against its net value when the batch ends.
local function deferEvaluation(condition, value)
	if condition.trigger.isCompound then
		condition.lastValue = value
		batch.DeferNetValue(evaluateLastValue, condition)
		return
	end
	local satisfied = isMetricSatisfied(condition, value)
	local armed = condition.trigger.armed
	if not satisfied and armed then
		evaluateMetric(condition, value)
	else
		condition.lastValue = value
		if satisfied == armed then
			batch.DeferNetValue(evaluateLastValue, condition)
		end
	end
end

local function deferActivationByTriggerID(triggerID)
	deferActivation(triggers[triggerID].conditions[1])
end

local function deferEvaluationByTriggerID(triggerID, value)
	deferEvaluation(triggers[triggerID].conditions[1], value)
end

----------------------------------------------------------------
--- Trigger Call-in Dispatch:
----------------------------------------------------------------

-- unpack() does not handle optional parameters, as it cannot pass a value as nil
local function unpackCallinArgs(args, i)
	i = i or 1

	if i <= args.n then
		return args[i], unpackCallinArgs(args, i + 1)
	end
end

local function dispatchToHandlers(handlersByType, args)
	for conditionType, handler in pairs(handlersByType) do
		processConditionsOfType(conditionType, function(condition)
			handler(condition, conditionContext, unpackCallinArgs(args))
		end)
	end
end

-- Dispatches a logical call-in to every per-condition handler registered for it.
-- Each handler receives (condition, conditionContext, ...call-in args).
local function dispatchConditionCallin(callinName, ...)
	local handlersByType = callins[callinName]
	if not handlersByType then
		return
	end
	runBatch(dispatchToHandlers, handlersByType, table_pack(...))
end

-- Location triggers share area tracking's per-frame poll, one per distinct area and team,
-- and handlers receive only the units that crossed a tracking boundary.

local function onUnitsEnteredArea(unitIDs, condition)
	local handler = unitsEnteredAreaHandlers[condition.type]
	if handler then
		runBatch(handler, condition, conditionContext, unitIDs)
	end
end

local function onUnitsLeftArea(unitIDs, condition)
	local handler = unitsLeftAreaHandlers[condition.type]
	if handler then
		runBatch(handler, condition, conditionContext, unitIDs)
	end
end

local function dispatchVariableWritten(key)
	dispatchConditionCallin("VariableWritten", key)
end

local function onVariableWritten(key)
	batch.DeferNetValue(dispatchVariableWritten, key)
end

local function markDetectionDirty(unitID)
	if not detections[unitID] then
		detections[unitID] = true
		detectionCount = detectionCount + 1
	end
end

local function onCameraControlChanged(started)
	dispatchConditionCallin("CameraControlChanged", started)
end

local function onCameraActionChanged(started)
	dispatchConditionCallin("CameraActionChanged", started)
end

local function onCutsceneChanged(cutsceneID, started)
	dispatchConditionCallin("CutsceneChanged", cutsceneID, started)
end

----------------------------------------------------------------
--- Utility Functions:
----------------------------------------------------------------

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

----------------------------------------------------------------
--- Call-ins:
----------------------------------------------------------------

function gadget:GameStart()
	dispatchConditionCallin("VariablesInitialized")
	dispatchConditionCallin("GameStart")
end

function gadget:GameFrame(frameNumber)
	if frameNumber % Game.gameSpeed == 0 then
		-- Reset reclaim income counters (read by ResourceIncome handlers):
		teamReclaimIncomeSnapshot = teamReclaimIncome
		teamReclaimIncome = {}
	end

	-- Displayed countdowns tick together on whole seconds, non-displayed ones
	-- relative to their creation frame (see Decrement() in countdowns.lua):
	local endedCountdownIDs, countdownTicks = countdowns.Decrement(frameNumber)
	for i = 1, #countdownTicks do
		dispatchConditionCallin("CountdownTick", countdownTicks[i].id, countdownTicks[i].timeRemaining)
	end
	for i = 1, #endedCountdownIDs do
		dispatchConditionCallin("CountdownEnded", endedCountdownIDs[i])
	end

	dispatchConditionCallin("GameFrame", frameNumber)

	if frameNumber % seismicIntervalFrames == 0 then
		local n = seismicContacts.UpdateContacts(undetectedUnits)
		for i = 1, n do
			markDetectionDirty(undetectedUnits[i])
		end
	end
end

function gadget:GameFramePost(frameNumber)
	if detectionCount > 0 then
		detectionLevels.BeginUpdate()
		dispatchConditionCallin("DetectionUpdate", detections)
		for unitID in pairs(detections) do
			detections[unitID] = nil
		end
		detectionCount = 0
	end

	if next(buildPlacements) ~= nil then
		for builderID, unitDefID in pairs(buildPlacements) do
			local buildeeID = Spring.GetUnitIsBuilding(builderID)
			if buildeeID and Spring.GetUnitIsBeingBuilt(buildeeID) and Spring.GetUnitDefID(buildeeID) == unitDefID then
				dispatchConditionCallin("BuildAssisted", buildeeID, unitDefID, Spring.GetUnitTeam(buildeeID), builderID)
			end
		end
		buildPlacements = {}
	end
end

function gadget:TeamDied(teamID)
	dispatchConditionCallin("TeamDied", teamID)
end

local function onMetaUnitAdded(unitID, unitDefID, unitTeam)
	-- Other gadgets may create units within a spawn action. Assign loadout names only to loadout units.
	local mapi = GG.MissionAPI
	if mapi.nameOfUnitBeingSpawned and mapi.unitIDBeingSpawned == nil then
		mapi.unitIDBeingSpawned = unitID
	end

	dispatchConditionCallin("MetaUnitAdded", unitID, unitDefID, unitTeam)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = table.copy(trackedUnitNames[unitID] or {})

	if mapi.unitIDBeingSpawned == unitID then
		unitNames[mapi.nameOfUnitBeingSpawned] = true
	end
	statistics.Increment(conditionTypes.UnitsOwned, unitTeam, unitDefName, unitNames)
end
function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	runBatch(onMetaUnitAdded, unitID, unitDefID, unitTeam)
end

local function onMetaUnitRemoved(unitID, unitDefID, unitTeam)
	dispatchConditionCallin("MetaUnitRemoved", unitID, unitDefID, unitTeam)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}
	statistics.Decrement(conditionTypes.UnitsOwned, unitTeam, unitDefName, unitNames)

	-- Don't untrack unit here, as other call-ins run after this one (UnitDestroyed, UnitTaken, ...)
end
function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	runBatch(onMetaUnitRemoved, unitID, unitDefID, unitTeam)
end

-- AllowUnitTransfer can tell captured units from shared ones; UnitGiven, UnitTaken cannot.
function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	capturedUnits[unitID] = capture or nil
	return true
end

local function onUnitTaken(unitID, unitDefID, oldTeam, newTeam)
	dispatchConditionCallin("UnitTaken", unitID, unitDefID, oldTeam, newTeam, capturedUnits[unitID] == true)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}
	statistics.Increment(conditionTypes.TotalUnitsCaptured, newTeam, unitDefName, unitNames)
end
function gadget:UnitTaken(unitID, unitDefID, oldTeam, newTeam)
	runBatch(onUnitTaken, unitID, unitDefID, oldTeam, newTeam)
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	dispatchConditionCallin("UnitGiven", unitID, unitDefID, newTeam, oldTeam, capturedUnits[unitID] == true)
	capturedUnits[unitID] = nil
end

function gadget:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z, facing)
	if x then
		buildPlacements[builderID] = unitDefID
	end
	return true
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	dispatchConditionCallin("UnitCreated", unitID, unitDefID, unitTeam, builderID)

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
	dispatchConditionCallin("UnitBuildStepPost", unitID)
end

local function onUnitFinished(unitID, unitDefID, unitTeam)
	dispatchConditionCallin("UnitFinished", unitID, unitDefID, unitTeam)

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
	runBatch(onUnitFinished, unitID, unitDefID, unitTeam)
end

local function onUnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	dispatchConditionCallin(
		"UnitDestroyed",
		unitID,
		unitDefID,
		unitTeam,
		attackerID,
		attackerDefID,
		attackerTeam,
		weaponDefID
	)

	local unitDefName = UnitDefs[unitDefID].name
	local unitNames = trackedUnitNames[unitID] or {}

	-- The unit's team lost a unit:
	statistics.Increment(conditionTypes.TotalUnitsLost, unitTeam, unitDefName, unitNames)

	-- The attacker's team kills an enemy unit:
	if attackerTeam and not Spring.AreTeamsAllied(attackerTeam, unitTeam) then
		statistics.Increment(conditionTypes.TotalUnitsKilled, attackerTeam, unitDefName, unitNames)
	end

	buildFrameOwners[unitID] = nil
	constructionStarts[unitID] = nil
	wasUnderConstruction[unitID] = nil

	-- TODO: Will become a general method for informing presentation layer that a unit is gone.
	GG["MissionAPI"].Modules.UnitMarkers.RemoveUnitMarkers(unitID)
	untrackUnitID(unitID)
end
function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	runBatch(onUnitDestroyed, unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
end

function gadget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag)
	dispatchConditionCallin("UnitCommand", unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag)
end

function gadget:UnitIdlePost(unitID, idled)
	dispatchConditionCallin("UnitIdlePost", unitID, idled)
end

function gadget:AllowUnitBuildStep(builderID, builderTeamID, unitID, unitDefID, buildStep)
	if buildStep < 0 then
		local health, maxHealth, _, _, buildProgress = Spring.GetUnitHealth(unitID)
		if health and maxHealth and (health + maxHealth * buildStep) <= 0 then
			local unitDef = UnitDefs[unitDefID] ---@as table
			local reclaimMetal = unitDef.metalCost * (buildProgress or 1) * RECLAIM_UNIT_EFFICIENCY

			local t = table.ensureTable(teamReclaimIncome, builderTeamID)
			t.metal = (t.metal or 0) + reclaimMetal
		end
	end
	return true
end

function gadget:AllowFeatureBuildStep(builderID, builderTeamID, featureID, featureDefID, buildStep)
	-- Negative buildStep means reclaim
	if buildStep < 0 then
		local featureDef = FeatureDefs[featureDefID] ---@as table
		reclaimedFeatures[featureID] = builderTeamID

		-- Accumulate reclaim incomes - buildStep is fraction of feature's total reclaim
		local t = table.ensureTable(teamReclaimIncome, builderTeamID)
		t.metal = (t.metal or 0) + math.abs(buildStep) * featureDef.metal
		t.energy = (t.energy or 0) + math.abs(buildStep) * featureDef.energy
	end
	return true
end

function gadget:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	local transportDefID = Spring.GetUnitDefID(transportID)
	dispatchConditionCallin("UnitLoaded", unitID, unitDefID, unitTeam, transportID, transportDefID, transportTeam)
end

function gadget:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	local transportDefID = Spring.GetUnitDefID(transportID)
	dispatchConditionCallin("UnitUnloaded", unitID, unitDefID, unitTeam, transportID, transportDefID, transportTeam)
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
	dispatchConditionCallin(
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
	dispatchConditionCallin("StockpileChanged", unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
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

	dispatchConditionCallin("FeatureCreated", featureID, featureDefID)
end

function gadget:FeatureDestroyed(featureID, attackerAllyTeamID)
	local featureDefID = Spring.GetFeatureDefID(featureID)
	local _, _, _, _, reclaimLeft = Spring.GetFeatureResources(featureID)
	local reclaimerTeamID = reclaimedFeatures[featureID]

	-- FeatureReclaimed / FeatureDestroyed handlers self-guard on reclaimerTeamID + reclaimLeft.
	dispatchConditionCallin(
		"FeatureDestroyed",
		featureID,
		featureDefID,
		attackerAllyTeamID,
		reclaimerTeamID,
		reclaimLeft
	)

	reclaimedFeatures[featureID] = nil
	untrackFeatureID(featureID)
end

function gadget:RecvLuaMsg(message, playerID)
	local eventKind, eventID = InterfaceEvents.Read(message)
	if eventKind then
		local isSpectator = select(3, Spring.GetPlayerInfo(playerID, false))
		if not isSpectator and interfaceEventCallins[eventKind] then
			dispatchConditionCallin(interfaceEventCallins[eventKind], eventID, playerID)
		end
		return true
	end

	local cameraActionID = camera.ReadCameraActionEnded(message, playerID)
	if cameraActionID then
		runBatch(camera.OnCameraActionEnded, cameraActionID)
		if not camera.IsCameraActionPlaying() then
			runBatch(camera.EndCameraControl)
		end
		return true
	end

	local teamID, signal, id, detail = GG.CampaignAI.ReadSignal(message, playerID)
	if not teamID then
		return
	end

	if signal == aiSignals.SQUAD_FINISHED then
		local squadName = squads.Assemble(teamID, id)
		if squadName then
			dispatchConditionCallin("SquadAssembled", squadName, teamID)
		end
	elseif signal == aiSignals.SQUAD_DISBANDED then
		-- The AI says whether the squad gathers again, 1 or 0. The AI of engine 2026.11.02 does not say yet.
		local squadName = squads.End(teamID, id, detail and detail == 1)
		if squadName then
			dispatchConditionCallin("SquadDisbanded", squadName, teamID)
		end
	elseif signal == aiSignals.REGION_ENTER or signal == aiSignals.REGION_EXIT then
		local regionName = aiRegions.GetName(teamID, id)
		local squadName = squads.GetName(teamID, detail)
		if regionName and squadName then
			local callin = signal == aiSignals.REGION_ENTER and "SquadEnteredRegion" or "SquadLeftRegion"
			dispatchConditionCallin(callin, regionName, squadName, teamID)
		end
	elseif not unknownAISignals[signal] then
		unknownAISignals[signal] = true
		Spring.Log("Mission API triggers", LOG.WARNING, "Unknown campaign AI signal: " .. signal)
	end

	return true
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end

	conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
	conditionKinds = GG["MissionAPI"].ConditionDefinitions.Kinds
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

	actionsDispatcher = VFS.Include("luarules/mission_api/actions_dispatcher.lua")

	batch = GG["MissionAPI"].Modules.Batch
	runBatch, deferBatch = batch.Run, batch.Defer

	seismicContacts = GG["MissionAPI"].Modules.SeismicContacts
	seismicIntervalFrames = seismicContacts.UpdateInterval
	detectionLevels = GG["MissionAPI"].Modules.DetectionLevels
	countdowns = GG["MissionAPI"].Modules.Countdowns
	camera = GG["MissionAPI"].Modules.Camera
	squads = GG["MissionAPI"].Modules.Squads
	aiRegions = GG["MissionAPI"].Modules.AiRegions
	aiSignals = VFS.Include("luarules/Utilities/campaign_ai_msg.lua").Signal

	statistics = VFS.Include("luarules/mission_api/statistics.lua")
	statistics.Init({
		processConditionsOfType = processConditionsOfType,
		activateTrigger = activateTrigger,
		evaluateLastValue = evaluateLastValue,
		conditionKinds = conditionKinds,
		batch = batch,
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

	camera.CameraControlChanged(onCameraControlChanged)
	camera.CameraActionChanged(onCameraActionChanged)
	GG["MissionAPI"].Modules.Cutscenes.CutsceneChanged(onCutsceneChanged)

	conditionContext = {
		ActivateTrigger = deferActivation,
		EvaluateMetric = deferEvaluation,
		IsTriggerExhausted = function(condition)
			return isTriggerExhausted(condition.trigger)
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

	unitsEnteredAreaHandlers = callins.UnitsEnteredArea or {}
	unitsLeftAreaHandlers = callins.UnitsLeftArea or {}
	local areaTracking = GG["MissionAPI"].Modules.AreaTracking
	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
			if unitsEnteredAreaHandlers[condition.type] or unitsLeftAreaHandlers[condition.type] then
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

	local hasConditionType = {}
	for _, typeID in pairs(conditionTypes) do
		hasConditionType[typeID] = false
	end
	for _, trigger in pairs(triggers) do
		for _, condition in ipairs(trigger.conditions) do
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
		UnitBuildStepPost = hasConditionType[conditionTypes.ConstructionProgress],
		UnitDamaged = hasConditionType[conditionTypes.UnitAttacked],
		StockpileChanged = hasConditionType[conditionTypes.StockpileCount]
			or hasConditionType[conditionTypes.StockpileProgress],
	}) do
		if not needed then
			gadgetHandler:RemoveCallIn(callinName)
		end
	end

	local interfaceEventKinds = {}
	if hasConditionType[conditionTypes.ElementClicked] then
		interfaceEventKinds[#interfaceEventKinds + 1] = "click"
	end
	if hasConditionType[conditionTypes.HotkeyUsed] then
		interfaceEventKinds[#interfaceEventKinds + 1] = "hotkey"
	end
	if interfaceEventKinds[1] then
		Spring.SetGameRulesParam(InterfaceEvents.KindsParam, table.concat(interfaceEventKinds, ","))
	end
end

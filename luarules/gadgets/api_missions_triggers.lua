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

local INCOME_ON_FULL_UNIT_RECLAIM = Game.reclaimUnitMethod == 1 and Game.reclaimUnitDrainHealth
local RECLAIM_UNIT_EFFICIENCY = Game.reclaimUnitEfficiency

local InterfaceEvents = VFS.Include("luarules/mission_api/interface_events.lua")
local interfaceEventCallins = { click = "ElementClicked", hotkey = "HotkeyUsed" }
local CameraAreas = VFS.Include("luarules/mission_api/camera_areas.lua")

local conditionTypes, triggers, triggersByType, conditionContext ---@type table, table<string, table>, table, table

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

-- Shared trigger state (exposed to per-trigger handlers via conditionContext):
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

-- The areas CameraShowsArea waits for, in the order the players' clients number them, and their views.
local cameraAreas = {} ---@type (string|table)[]
local viewsByAreaIndex = {} ---@type { players: table<integer, true>, since: integer? }[]
local publishedCameraAreas
local cameraAreaViews = {}
local cameraAreaWaits = {}

local pendingTriggers = {}
local triggersToEvaluate = {}
local evaluatePendingTriggers

----------------------------------------------------------------
--- Trigger Functions:
----------------------------------------------------------------

-- Iterates only the triggers of the given type, using the load-time index so
-- that per-frame call-ins do not scan every trigger in the mission.
local function processTriggersOfType(conditionType, func)
	local ofType = triggersByType[conditionType]
	if not ofType then
		return
	end
	for i = 1, #ofType do
		local entry = ofType[i]
		func(entry.trigger, entry.id)
	end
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

	if trigger.triggered and not settings.repeating then
		return false
	end
	if settings.repeating and settings.maxRepeats ~= nil and trigger.repeatCount > settings.maxRepeats then
		return false
	end
	if
		settings.difficulties ~= nil
		and next(settings.difficulties)
		and not table.contains(settings.difficulties, GG["MissionAPI"].Difficulty)
	then
		return false
	end

	--[[
	--TODO: co-op check
	if trigger.coop and not ??? then return false end
	]]

	return true
end

local function activateTrigger(trigger)
	-- Event conditions tally occurrences and fire once per `count` of them, so
	-- `count = 4` fires on the 4th, then the 8th when repeating. `count` is nil
	-- or 1 for the common "every occurrence" case.
	-- The tally runs even while the trigger is blocked by its stage or
	-- prerequisites, so what the player already did still counts once it opens.
	local count = trigger.count
	local isTallied = count and count > 1
	if isTallied then
		trigger.occurrences = (trigger.occurrences or 0) + 1
	end

	if not isTriggerValid(trigger) then
		return false
	end

	if isTallied then
		if trigger.occurrences < (trigger.repeatCount + 1) * count then
			if trigger.onProgress then
				trigger.onProgress(trigger.occurrences)
			end
			return false
		end
	end

	trigger.triggered = true
	trigger.repeatCount = trigger.repeatCount + 1

	-- Objective conditions carry onActivate instead of actions: activation
	-- completes the objective rather than invoking mission actions.
	if trigger.onActivate then
		trigger.onActivate(trigger)
	else
		for _, actionID in ipairs(trigger.actions) do
			actionsDispatcher.Invoke(actionID)
		end
	end
	if next(pendingTriggers) then
		batch.DeferNetValue(evaluatePendingTriggers, pendingTriggers)
	end

	return true
end

local function isMetricSatisfied(trigger, value)
	return (trigger.atLeast == nil or value >= trigger.atLeast) and (trigger.atMost == nil or value <= trigger.atMost)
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
local function evaluateMetric(trigger, value)
	trigger.lastValue = value

	if not isMetricSatisfied(trigger, value) then
		trigger.metricSatisfied = false
		if trigger.onProgress and isTriggerValid(trigger) then
			trigger.onProgress(value)
		end
		return false
	end

	if trigger.metricSatisfied then
		return false
	end

	-- Marked first, so that the trigger's actions cannot activate it again.
	trigger.metricSatisfied = true
	local activated = activateTrigger(trigger)
	if not activated then
		trigger.metricSatisfied = false
		pendingTriggers[trigger] = true
	end
	return activated
end

evaluatePendingTriggers = function()
	local count = 0
	for trigger in pairs(pendingTriggers) do
		count = count + 1
		triggersToEvaluate[count] = trigger
	end
	for i = 1, count do
		local trigger = triggersToEvaluate[i]
		triggersToEvaluate[i] = nil
		pendingTriggers[trigger] = nil
		evaluateMetric(trigger, trigger.lastValue)
	end
end

local function activateTriggerAndReport(trigger, onTryActivate, triggerID, argument)
	local activated = activateTrigger(trigger)
	onTryActivate(trigger, triggerID, conditionContext, argument, activated)
end

---Activates the trigger when the batch ends, and returns nothing.
---A condition that needs the outcome passes onTryActivate(trigger, triggerID, context, argument, activated).
local function deferActivation(trigger, onTryActivate, triggerID, argument)
	if onTryActivate then
		deferBatch(activateTriggerAndReport, trigger, onTryActivate, triggerID, argument)
	else
		deferBatch(activateTrigger, trigger)
	end
end

local function evaluateLastValue(trigger)
	evaluateMetric(trigger, trigger.lastValue)
end

---Evaluates the metric against its net value when the batch ends.
local function deferEvaluation(trigger, value)
	local satisfied = isMetricSatisfied(trigger, value)
	if not satisfied and not trigger.metricSatisfied then
		evaluateMetric(trigger, value)
	else
		trigger.lastValue = value
		if satisfied ~= trigger.metricSatisfied then
			batch.DeferNetValue(evaluateLastValue, trigger)
		end
	end
end

----------------------------------------------------------------
--- Trigger Call-in Dispatch:
----------------------------------------------------------------

local table_pack = table.pack

-- unpack() does not handle optional parameters, as it cannot pass a value as nil
local function unpackCallinArgs(args, i)
	i = i or 1

	if i <= args.n then
		return args[i], unpackCallinArgs(args, i + 1)
	end
end

local function dispatchToHandlers(handlersByType, args)
	for conditionType, handler in pairs(handlersByType) do
		processTriggersOfType(conditionType, function(trigger, triggerID)
			handler(trigger, triggerID, conditionContext, unpackCallinArgs(args))
		end)
	end
end

-- Dispatches a logical call-in to every per-trigger handler registered for it.
-- Each handler receives (trigger, triggerID, conditionContext, ...call-in args).
local function dispatchConditionCallin(callinName, ...)
	local handlersByType = callins[callinName]
	if not handlersByType then
		return
	end
	runBatch(dispatchToHandlers, handlersByType, table_pack(...))
end

-- Location triggers share area tracking's per-frame poll, one per distinct area and team,
-- and handlers receive only the units that crossed a tracking boundary.

---@param triggerID string
local function onUnitsEnteredArea(unitIDs, triggerID)
	local trigger = triggers[triggerID]
	local handler = unitsEnteredAreaHandlers[trigger.type]
	if handler then
		runBatch(handler, trigger, triggerID, conditionContext, unitIDs)
	end
end

---@param triggerID string
local function onUnitsLeftArea(unitIDs, triggerID)
	local trigger = triggers[triggerID]
	local handler = unitsLeftAreaHandlers[trigger.type]
	if handler then
		runBatch(handler, trigger, triggerID, conditionContext, unitIDs)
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
-- Each trigger fires once per buildee from the callin that first activates it.
local function claimConstructionStart(buildeeID, triggerID)
	local claims = constructionStarts[buildeeID]
	if claims then
		claims[triggerID] = true
		return
	end
	constructionStarts[buildeeID] = { [triggerID] = true }
end

local function hasConstructionStarted(buildeeID, triggerID)
	local claims = constructionStarts[buildeeID]
	return claims and claims[triggerID]
end

local function isSpectator(playerID)
	return select(3, Spring.GetPlayerInfo(playerID, false))
end

-- Named areas change shape, so their current shapes are published again whenever they differ.
local function publishCameraAreas()
	local resolveArea = GG["MissionAPI"].Modules.Areas.ResolveArea
	local shapes = {}
	for areaIndex, area in ipairs(cameraAreas) do
		shapes[areaIndex] = resolveArea(area) or false
	end
	local published = Json.encode(shapes)
	if published ~= publishedCameraAreas then
		publishedCameraAreas = published
		Spring.SetGameRulesParam(CameraAreas.AreasParam, published)
	end
end

-- Numbers the CameraShowsArea triggers' areas; triggers on the same area share its view.
local function watchCameraAreas()
	local viewOfArea = {}
	processTriggersOfType(conditionTypes.CameraShowsArea, function(trigger, triggerID)
		local area = trigger.parameters.area
		if not viewOfArea[area] then
			cameraAreas[#cameraAreas + 1] = area
			viewsByAreaIndex[#viewsByAreaIndex + 1] = { players = {} }
			viewOfArea[area] = viewsByAreaIndex[#viewsByAreaIndex]
		end
		cameraAreaViews[triggerID] = viewOfArea[area]
	end)
	if cameraAreas[1] then
		publishCameraAreas()
	end
end

-- An area is in view from the frame one player's camera shows it until no player's does.
local function setCameraAreaShown(view, playerID, shown)
	local players = view.players
	if shown then
		if next(players) == nil then
			view.since = Spring.GetGameFrame()
		end
		players[playerID] = true
	else
		players[playerID] = nil
		if next(players) == nil then
			view.since = nil
		end
	end
end

local function hideCameraAreasOf(playerID)
	for _, view in ipairs(viewsByAreaIndex) do
		setCameraAreaShown(view, playerID, false)
	end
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

	if cameraAreas[1] and frameNumber % CameraAreas.CheckIntervalFrames == 0 then
		publishCameraAreas()
	end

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
		if not isSpectator(playerID) and interfaceEventCallins[eventKind] then
			dispatchConditionCallin(interfaceEventCallins[eventKind], eventID, playerID)
		end
		return true
	end

	local cameraAreaIndex, isShown = CameraAreas.Read(message) ---@type integer?, boolean?
	if cameraAreaIndex then
		local view = viewsByAreaIndex[cameraAreaIndex]
		if view and not isSpectator(playerID) then
			setCameraAreaShown(view, playerID, isShown)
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

-- A player who stops playing shows no area any more, though their client says no change.
function gadget:PlayerChanged(playerID)
	if isSpectator(playerID) then
		hideCameraAreasOf(playerID)
	end
end

function gadget:PlayerRemoved(playerID)
	hideCameraAreasOf(playerID)
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end

	conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
	triggers = GG["MissionAPI"].Triggers
	triggersByType = VFS.Include("luarules/mission_api/conditions_loader.lua").IndexTriggersByType(triggers)
	trackedUnitNames = GG["MissionAPI"].trackedUnitNames
	callins = {}
	for callinName, handlersByType in pairs(GG["MissionAPI"].ConditionDefinitions.Callins) do
		local handlersWithTriggers = {}
		for conditionType, handler in pairs(handlersByType) do
			if triggersByType[conditionType] then
				handlersWithTriggers[conditionType] = handler
			end
		end
		if next(handlersWithTriggers) then
			callins[callinName] = handlersWithTriggers
		end
	end

	actionsDispatcher = VFS.Include("luarules/mission_api/actions_dispatcher.lua")

	batch = GG["MissionAPI"].Modules.Batch
	runBatch, deferBatch = batch.Run, batch.Defer

	seismicContacts = GG["MissionAPI"].Modules.SeismicContacts
	seismicIntervalFrames = seismicContacts.UpdateInterval
	detectionLevels = GG["MissionAPI"].Modules.DetectionLevels
	countdowns = GG["MissionAPI"].Modules.Countdowns
	squads = GG["MissionAPI"].Modules.Squads
	aiRegions = GG["MissionAPI"].Modules.AiRegions
	aiSignals = VFS.Include("luarules/Utilities/campaign_ai_msg.lua").Signal

	statistics = VFS.Include("luarules/mission_api/statistics.lua")
	statistics.Init({
		processTriggersOfType = processTriggersOfType,
		activateTrigger = activateTrigger,
		evaluateLastValue = evaluateLastValue,
		conditionKinds = GG["MissionAPI"].ConditionDefinitions.Kinds,
		batch = batch,
	})
	-- TODO: Resolve flat globals vs imports vs the DI pattern (above).
	GG["MissionAPI"].ActivateTrigger = deferActivation
	GG["MissionAPI"].EvaluateMetric = deferEvaluation

	local tracking = GG["MissionAPI"].Modules.Tracking
	doesUnitHaveName = tracking.DoesUnitHaveName
	untrackUnitID = tracking.UntrackUnitID
	doesFeatureHaveName = tracking.DoesFeatureHaveName
	trackFeature = tracking.TrackFeature
	untrackFeatureID = tracking.UntrackFeatureID

	isUnitMatch = GG["MissionAPI"].Modules.UnitQuery.IsUnitMatch
	isUnitIncluded = GG["MissionAPI"].Modules.UnitQuery.IsUnitIncluded

	GG["MissionAPI"].Modules.Variables.VariableWritten(onVariableWritten)

	conditionContext = {
		ActivateTrigger = deferActivation,
		EvaluateMetric = deferEvaluation,
		IsTriggerValid = isTriggerValid,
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
		CameraAreaViews = cameraAreaViews,
		CameraAreaWaits = cameraAreaWaits,
		GetReclaimIncomeSnapshot = function(teamID)
			return teamReclaimIncomeSnapshot[teamID]
		end,
	}

	unitsEnteredAreaHandlers = callins.UnitsEnteredArea or {}
	unitsLeftAreaHandlers = callins.UnitsLeftArea or {}
	local areaTracking = GG["MissionAPI"].Modules.AreaTracking
	for triggerID, trigger in pairs(triggers) do
		if unitsEnteredAreaHandlers[trigger.type] or unitsLeftAreaHandlers[trigger.type] then
			local parameters = trigger.parameters
			areaTracking.TrackUnitsInArea(
				parameters.area,
				parameters.includeUnit.teamName,
				triggerID,
				onUnitsEnteredArea,
				onUnitsLeftArea
			)
		end
	end

	local hasConditionType = {}
	for _, typeID in pairs(conditionTypes) do
		hasConditionType[typeID] = false
	end
	for _, trigger in pairs(triggers) do
		hasConditionType[trigger.type] = true
		local parameters = trigger.parameters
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

	watchCameraAreas()
end

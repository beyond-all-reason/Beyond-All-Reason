local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission API loader",
		desc = "Load and populate global mission table",
		date = "2023.03.14",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

-- Included outside the guarded load, so a Lua error in any other Mission API file can still be reported.
local validationReport = VFS.Include("luarules/mission_api/validation/report.lua")
local loadReport = validationReport.Create()

local missionLoaded = true
-- Marching units get their own speed back within half a second of their march order going.
local MARCH_UPDATE_FRAMES = math.floor(Game.gameSpeed / 2)
local missionLoadError
local missionLoadStep
local isGamePaused = false
local isGameOver = false

local function failMission(reason)
	GG["MissionAPI"] = nil
	missionLoaded = false
	missionLoadError = "[Mission API] Mission not loaded: " .. reason .. " (see infolog)"
end

local objectivesController, stagesController, conditionsController, actionsController

local function setUpMissionAPI(gameSetup)
	missionLoadStep = "loading the Mission API"

	GG["MissionAPI"] = {}
	GG["MissionAPI"].Options = gameSetup.options
	GG["MissionAPI"].SavedVariables = gameSetup.savedVariables
	GG["MissionAPI"].Teams = gameSetup.teams
	GG["MissionAPI"].Alliances = gameSetup.alliances
	GG["MissionAPI"].DummyTeams = gameSetup.dummyTeams
	GG["MissionAPI"].GameSetupErrors = gameSetup.errors
	GG["MissionAPI"].trackedUnitIDs = {}
	GG["MissionAPI"].trackedUnitNames = {}
	GG["MissionAPI"].trackedFeatureIDs = {}
	GG["MissionAPI"].trackedFeatureNames = {}
	GG["MissionAPI"].areaNames = {}
	GG["MissionAPI"].areaReshapes = {}
	GG["MissionAPI"].effectNames = {}
	GG["MissionAPI"].revealNames = {}
	GG["MissionAPI"].markerNames = {}
	GG["MissionAPI"].lineNames = {}
	GG["MissionAPI"].unitMarkers = {}
	GG["MissionAPI"].soundFiles = {}
	GG["MissionAPI"].soundQueue = {}
	GG["MissionAPI"].ObjectiveTriggers = {}
	GG["MissionAPI"].ObjectiveStages = {}
	GG["MissionAPI"].Countdowns = {}
	GG["MissionAPI"].BattleLogRaw = {}
	GG["MissionAPI"].Modules = {}
	GG["MissionAPI"].Modules.ParameterTypes = VFS.Include("luarules/mission_api/parameter_types.lua")
	GG["MissionAPI"].Modules.ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua")
	GG["MissionAPI"].Modules.Scheduler = VFS.Include("luarules/mission_api/scheduler.lua")
	GG["MissionAPI"].Modules.Difficulty = VFS.Include("luarules/mission_api/difficulty.lua")
	GG["MissionAPI"].Modules.Variables = VFS.Include("luarules/mission_api/variables.lua")
	GG["MissionAPI"].Modules.PersistentVariables = VFS.Include("luarules/mission_api/persistent_variables.lua")
	GG["MissionAPI"].Modules.Tracking = VFS.Include("luarules/mission_api/tracking.lua")
	GG["MissionAPI"].Modules.UnitQuery = VFS.Include("luarules/mission_api/unit_query.lua")
	GG["MissionAPI"].Modules.Orders = VFS.Include("luarules/mission_api/orders.lua")
	GG["MissionAPI"].Modules.Loadout = VFS.Include("luarules/mission_api/loadout.lua")
	GG["MissionAPI"].Modules.Marching = VFS.Include("luarules/mission_api/marching.lua")
	GG["MissionAPI"].Modules.Sounds = VFS.Include("luarules/mission_api/sounds.lua")
	GG["MissionAPI"].Modules.Stages = VFS.Include("luarules/mission_api/stages.lua")
	GG["MissionAPI"].Modules.Objectives = VFS.Include("luarules/mission_api/objectives.lua")
	GG["MissionAPI"].Modules.Countdowns = VFS.Include("luarules/mission_api/countdowns.lua")
	GG["MissionAPI"].Modules.Squads = VFS.Include("luarules/mission_api/squads.lua")
	GG["MissionAPI"].Modules.AreaPolygons = VFS.Include("luarules/mission_api/area_polygons.lua")
	GG["MissionAPI"].Modules.AiRegions = VFS.Include("luarules/mission_api/ai_regions.lua")
	GG["MissionAPI"].Modules.BuildAreas = VFS.Include("luarules/mission_api/build_areas.lua")
	GG["MissionAPI"].Modules.BasePlans = VFS.Include("luarules/mission_api/base_plans.lua")
	GG["MissionAPI"].Modules.AiSignals = VFS.Include("luarules/mission_api/ai_signals.lua")
	GG["MissionAPI"].Modules.BattleLog = VFS.Include("luarules/mission_api/battle_log.lua")
	GG["MissionAPI"].Modules.InputLock = VFS.Include("luarules/mission_api/input_lock.lua")
	GG["MissionAPI"].Modules.Cutscenes = VFS.Include("luarules/mission_api/cutscenes.lua")
	GG["MissionAPI"].Modules.Camera = VFS.Include("luarules/mission_api/camera.lua")
	GG["MissionAPI"].Modules.Interface = VFS.Include("luarules/mission_api/interface.lua")
	GG["MissionAPI"].Modules.MapLines = VFS.Include("luarules/mission_api/map_lines.lua")
	GG["MissionAPI"].Modules.UnitMarkers = VFS.Include("luarules/mission_api/unit_markers.lua")
	GG["MissionAPI"].Modules.SeismicContacts = VFS.Include("luarules/mission_api/seismic_contacts.lua")
	GG["MissionAPI"].Modules.DetectionLevels = VFS.Include("luarules/mission_api/detection_levels.lua")
	GG["MissionAPI"].Modules.Areas = VFS.Include("luarules/mission_api/areas.lua")
	GG["MissionAPI"].Modules.CameraAreas = VFS.Include("luarules/mission_api/camera_areas.lua")
	GG["MissionAPI"].Modules.AreaTracking = VFS.Include("luarules/mission_api/area_tracking.lua")
	GG["MissionAPI"].Modules.Effects = VFS.Include("luarules/mission_api/effects.lua")

	objectivesController = VFS.Include("luarules/mission_api/objectives_loader.lua")
	stagesController = VFS.Include("luarules/mission_api/stages_loader.lua")

	actionsController = VFS.Include("luarules/mission_api/actions_loader.lua")
	GG["MissionAPI"].ActionDefinitions = actionsController.LoadActionDefinitions()

	conditionsController = VFS.Include("luarules/mission_api/conditions_loader.lua")
	GG["MissionAPI"].ConditionDefinitions = conditionsController.LoadConditionDefinitions()

	GG["MissionAPI"].EffectDefinitions = VFS.Include("luarules/mission_api/effects_loader.lua").LoadEffectDefinitions()
	local parameterTypes = GG["MissionAPI"].Modules.ParameterTypes
	parameterTypes.Enums[parameterTypes.Types.EffectType] = GG["MissionAPI"].EffectDefinitions.Types

	GG["MissionAPI"].CollateSchemas = VFS.Include("luarules/mission_api/schema_utils.lua").CollateSchemas
end

-- Runs on the raw mission data
local function validateMission(mission)
	local validation = VFS.Include("luarules/mission_api/validation.lua")
	local result = validation.ValidateMission(mission)
	validation.LogResult(result)

	return result
end

local function loadMission(gameSetup)
	missionLoadStep = "loading " .. gameSetup.entryPoint
	local mission = VFS.Include(gameSetup.entryPoint)
	if not mission then
		local reason = gameSetup.entryPoint .. " returned no mission table"
		loadReport.Error(validationReport.Sections.Loading, nil, nil, reason)
		failMission(reason)
		return
	end

	local variables = GG["MissionAPI"].Modules.Variables
	GG["MissionAPI"].Variables =
		variables.GetStartingValues(mission.Variables, mission.PersistentVariables, GG["MissionAPI"].SavedVariables)
	GG["MissionAPI"].PersistentVariableKeys = variables.GetPersistentKeys(mission.PersistentVariables)

	missionLoadStep = "validating " .. gameSetup.entryPoint
	local validationResult = validateMission(mission)
	if not validationResult.ok then
		failMission(#validationResult.errors .. " validation errors in " .. gameSetup.entryPoint)
		return
	end

	missionLoadStep = "processing " .. gameSetup.entryPoint

	local initialStage = mission.InitialStage
	local stages = mission.Stages or {}
	local rawObjectives = mission.Objectives or {}
	local rawTriggers = mission.Triggers or {}
	local rawActions = mission.Actions or {}

	GG["MissionAPI"].Stages = stagesController.ProcessRawStages(stages)
	GG["MissionAPI"].Modules.Stages.SetInitialStage(initialStage)
	GG["MissionAPI"].Objectives =
		objectivesController.ProcessRawObjectives(rawObjectives, rawTriggers, rawActions, stages)
	GG["MissionAPI"].Triggers = conditionsController.ProcessRawTriggers(rawTriggers)
	GG["MissionAPI"].Actions = actionsController.ProcessRawActions(rawActions)
	GG["MissionAPI"].UnitLoadout = mission.UnitLoadout
	GG["MissionAPI"].FeatureLoadout = mission.FeatureLoadout
	GG["MissionAPI"].Cutscenes = mission.Cutscenes or {}

	-- Difficulties tables stay unresolved through validation so every difficulty's value is checked.
	local difficultyController = GG["MissionAPI"].Modules.Difficulty
	GG["MissionAPI"].Difficulty = difficultyController.FromName(gameSetup.difficulty)
	difficultyController.ResolveTriggers(GG["MissionAPI"].Triggers)
	difficultyController.ResolveActions(GG["MissionAPI"].Actions)
	difficultyController.ResolveObjectives(GG["MissionAPI"].Objectives)
	difficultyController.ResolveCutscenes(GG["MissionAPI"].Cutscenes)

	-- TODO: refactor loaders after merging loadouts
	local parameterProcessing = VFS.Include("luarules/mission_api/parameter_processing.lua")
	GG["MissionAPI"].Modules.Variables.ResolveReferences(
		GG["MissionAPI"].Triggers,
		GG["MissionAPI"].Actions,
		GG["MissionAPI"].Objectives,
		parameterProcessing.ProcessValue
	)
	parameterProcessing.ProcessActionParameters(GG["MissionAPI"].Actions)
	parameterProcessing.ProcessTriggerParameters(GG["MissionAPI"].Triggers)
	if GG["MissionAPI"].UnitLoadout then
		parameterProcessing.ProcessValue(
			GG["MissionAPI"].Modules.ParameterTypes.Types.UnitLoadout,
			GG["MissionAPI"].UnitLoadout
		)
	end

	Spring.SetGameRulesParam("inMission", true)
end

-- Outside dev mode synced Lua's debug table is empty, so there is no traceback. VFS.Include runs each file in its own
-- pcall, so for an error raised while a file loads the stack ends at the include; the message still names the file.
local function withTraceback(err)
	if debug.traceback then
		return debug.traceback(tostring(err), 2)
	end
	return tostring(err)
end

local function sendPersistentVariables()
	SendToUnsynced("MissionPersistentVariables", GG["MissionAPI"].Modules.PersistentVariables.Encode())
end

local function runAfterGameOver()
	-- A player can leave a finished game while it is paused, and then no other frame ends.
	if isGameOver and isGamePaused then
		GG["MissionAPI"].Modules.Scheduler.Run()
	end
end

function gadget:Initialize()
	local gameSetup = VFS.Include("luarules/mission_api/game_setup.lua")
	if not gameSetup then
		gadgetHandler:RemoveGadget()
		return
	end

	-- gadgets.lua calls Initialize unprotected: an error escaping it kills the whole LuaRules handle.
	local loaded, loadError = xpcall(function()
		setUpMissionAPI(gameSetup)
		loadMission(gameSetup)
	end, withTraceback)

	if not loaded then
		local failedPath
		for path in tostring(loadError):gmatch("file=(.-) %a+=") do
			failedPath = path
		end
		local step = failedPath and ("loading " .. failedPath) or missionLoadStep
		local message = "Lua error while " .. step .. ": " .. tostring(loadError)
		loadReport.Error(validationReport.Sections.Loading, nil, nil, message)
		failMission(message:match("^[^\n]*"))
	end

	validationReport.Log(loadReport.GetResult())
	loadReport = nil
end

function gadget:GamePreload()
	if not missionLoaded then
		return
	end

	GG["MissionAPI"].Modules.Scheduler.HandleEvent(function()
		local loadoutModule = GG["MissionAPI"].Modules.Loadout
		loadoutModule.SpawnUnitLoadout(GG["MissionAPI"].UnitLoadout)
		loadoutModule.SpawnFeatureLoadout(GG["MissionAPI"].FeatureLoadout)

		local stages = GG["MissionAPI"].Modules.Stages
		stages.ActivateStage(stages.GetCurrentStageID())
	end)
end

function gadget:GameFrame(frameNumber)
	if not missionLoaded then
		Spring.GameOver({}) -- This logs 2 lines and UI shows only 2 lines, so we Echo missionLoadError after this
		Spring.Echo(missionLoadError)
		gadgetHandler:RemoveGadget()
		return
	end

	GG["MissionAPI"].Modules.Sounds.ProcessSoundQueue(frameNumber)
	GG["MissionAPI"].Modules.Effects.ClearExpiredEffects(frameNumber)
	GG["MissionAPI"].Modules.Orders.UpdateWaits(frameNumber)
	GG["MissionAPI"].Modules.Cutscenes.Update(frameNumber)
	if frameNumber % MARCH_UPDATE_FRAMES == 0 then
		GG["MissionAPI"].Modules.Marching.UpdateSpeeds()
	end
end

function gadget:GameFramePost(frameNumber)
	GG["MissionAPI"].Modules.Areas.UpdateReshapes(frameNumber)
	GG["MissionAPI"].Modules.AreaTracking.UpdateTrackedAreas()
end

function gadget:UnitFromFactory(unitID, unitDefID, unitTeam, factoryID)
	GG["MissionAPI"].Modules.Orders.OnUnitFromFactory(unitID, factoryID)
end

function gadget:GamePaused(playerID, isPaused)
	isGamePaused = isPaused
	runAfterGameOver()
end

function gadget:GameOver()
	if not missionLoaded then
		return
	end

	-- Triggers that activate in the same frame can still write persistent variables.
	GG["MissionAPI"].Modules.Scheduler.DeferLast(sendPersistentVariables)
	isGameOver = true
	runAfterGameOver()
end

function gadget:Shutdown()
	GG["MissionAPI"] = nil
end

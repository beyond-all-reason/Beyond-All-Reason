-- Mocks GG['MissionAPI'] using the shape from api_missions.lua:Initialize().
-- Install() must be called on the result.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local conditionsLoader = VFS.Include("luarules/mission_api/conditions_loader.lua")

local PARAMETER_TYPES_PATH = "luarules/mission_api/parameter_types.lua"
local TRACKING_PATH = "luarules/mission_api/tracking.lua"
local UNIT_QUERY_PATH = "luarules/mission_api/unit_query.lua"
local AREAS_PATH = "luarules/mission_api/areas.lua"
local CAMERA_AREAS_PATH = "luarules/mission_api/camera_areas.lua"
local DIFFICULTIES_PATH = "luarules/mission_api/difficulties.json"

local LOWEST_DIFFICULTY = table.reduce(Json.decode(VFS.LoadFile(DIFFICULTIES_PATH)), function(lowest, difficulty)
	return math.min(lowest, difficulty) -- defaults to lowest
end, math.huge)

--- Only a name for readers: .emmyrc.json keeps spec/builders out of the
--- workspace, so emmylua cannot resolve this class from a spec. A spec that
--- wants its mock typed spells out the slice it reads, e.g.
--- ---@type { Countdowns: table<string, MissionCountdown> }
---@class MissionApiMock
---@field Difficulty number
---@field Teams table<integer|string, string|integer>
---@field trackedUnitIDs table<string, table<number, boolean>>
---@field trackedUnitNames table<number, table<string, boolean>>
---@field trackedFeatureIDs table<string, table<number, boolean>>
---@field trackedFeatureNames table<number, table<string, boolean>>
---@field markerNames table
---@field revealNames table<string, integer>
---@field DummyTeams table<integer, integer>
---@field lineNames table<string, table[]>
---@field areaNames table<string, table>
---@field areaReshapes table<string, table>
---@field soundFiles table<string, number>
---@field soundQueue table
---@field Countdowns table<string, MissionCountdown>
---@field Objectives table
---@field Stages table
---@field Triggers table
---@field Actions table
---@field CurrentStageID string?
---@field ObjectiveTriggers table
---@field ObjectiveStages table
---@field UnitLoadout table
---@field FeatureLoadout table
---@field ActionDefinitions table
---@field ConditionDefinitions table
---@field Modules table
---@field ActivateTrigger fun(condition: table)
---@field calls MissionApiMockCalls
---@field clearCalls fun()

--- Recorded calls, keyed by the module stub that produced them.
---@class MissionApiMockCalls
---@field spawnUnitLoadout table
---@field spawnUnitGroup table
---@field spawnFeatureLoadout table
---@field giveOrders table
---@field playSound table
---@field enqueueSound table
---@field stopSound table
---@field processSoundQueue table
---@field activateStage table
---@field changeStage table
---@field tryAdvanceStage table
---@field activateObjective table
---@field cancelObjective table
---@field updateObjective table
---@field completeObjective table
---@field failObjective table
---@field hideObjective table
---@field showObjective table
---@field reportProgress table
---@field setObjectiveActive table
---@field echoObjectiveUpdate table
---@field activateTrigger table

---@class MissionApiBuilder
local MB = {}
MB.__index = MB

local function ensureTable(tbl, key)
	local value = tbl[key]
	if value == nil then
		value = {}
		tbl[key] = value
	end
	return value
end

---Refill an installed table rather than replace it, down through its nested tables, so that a
---module which captured one at load keeps reading this install's data.
---@generic T
---@param previous T?
---@param contents T
---@return T
local function refill(previous, contents)
	if previous == contents or type(previous) ~= "table" or type(contents) ~= "table" then
		return contents
	end

	for key, value in pairs(contents) do
		previous[key] = refill(previous[key], value)
	end
	for key in pairs(previous) do
		if contents[key] == nil then
			previous[key] = nil
		end
	end
	return previous
end

---@return MissionApiBuilder
function MB.new()
	return setmetatable({
		difficulty = LOWEST_DIFFICULTY,
		teams = {}, -- team ID to name, and name to team ID
		dummyTeams = {}, -- allyteam ID to team ID
		trackedUnits = {}, -- array of { name, id }
		trackedFeatures = {}, -- array of { name, id }
		markerNames = {},
		lineNames = {},
		soundFiles = {},
		soundQueue = {},
		countdowns = {},
		objectives = {},
		stages = {},
		triggers = {},
		actions = {},
		unitLoadout = {},
		featureLoadout = {},
		actionDefinitions = {},
		conditionDefinitions = {},
		objectiveTriggers = {},
		currentStageID = nil,
		moduleOverrides = {},
		realParameterTypes = true,
	}, MB)
end

---@param difficulty number
---@return MissionApiBuilder
function MB:WithDifficulty(difficulty)
	self.difficulty = difficulty
	return self
end

---Name a team, both ways round as game_setup.lua does.
---@param name string
---@param teamID number
---@return MissionApiBuilder
function MB:WithTeam(name, teamID)
	self.teams[name] = teamID
	self.teams[teamID] = name
	return self
end

---@param allyTeamID number
---@param teamID number
---@return MissionApiBuilder
function MB:WithDummyTeam(allyTeamID, teamID)
	self.dummyTeams[allyTeamID] = teamID
	return self
end

---Seed a tracked unit; bidirectional maps are built for you.
---@param name string
---@param unitID number
---@return MissionApiBuilder
function MB:WithTrackedUnit(name, unitID)
	self.trackedUnits[#self.trackedUnits + 1] = { name = name, id = unitID }
	return self
end

---@param name string
---@param featureID number
---@return MissionApiBuilder
function MB:WithTrackedFeature(name, featureID)
	self.trackedFeatures[#self.trackedFeatures + 1] = { name = name, id = featureID }
	return self
end

---@param name string
---@param position table
---@return MissionApiBuilder
function MB:WithMarker(name, position)
	self.markerNames[name] = position or true
	return self
end

---@param name string
---@param starts table[] start position of each drawn segment
---@return MissionApiBuilder
function MB:WithLine(name, starts)
	self.lineNames[name] = starts
	return self
end

---@param objectiveID string
---@param objective table
---@return MissionApiBuilder
function MB:WithObjective(objectiveID, objective)
	self.objectives[objectiveID] = objective or {}
	return self
end

---@param stageID string
---@param stage table
---@return MissionApiBuilder
function MB:WithStage(stageID, stage)
	self.stages[stageID] = stage or { objectives = {} }
	return self
end

---@param stageID string
---@return MissionApiBuilder
function MB:WithCurrentStage(stageID)
	self.currentStageID = stageID
	return self
end

local function loadTrigger(triggerID, rawTrigger)
	return conditionsLoader.ProcessRawTriggers({ [triggerID] = rawTrigger })[triggerID]
end

---@param triggerID string
---@param rawTrigger table?
---@return MissionApiBuilder
function MB:WithTrigger(triggerID, rawTrigger)
	self.triggers[triggerID] = loadTrigger(triggerID, rawTrigger or {})
	return self
end

---Seed an objective's synthesized trigger, named and related as objectives_loader.lua does.
---@param objectiveID string
---@param rawTrigger table?
---@return MissionApiBuilder
function MB:WithObjectiveTrigger(objectiveID, rawTrigger)
	local triggerID = "__objective_" .. objectiveID
	self.triggers[triggerID] = loadTrigger(triggerID, rawTrigger or { settings = { active = false } })
	self.objectiveTriggers[objectiveID] = triggerID
	return self
end

---@param actionID string
---@param action table
---@return MissionApiBuilder
function MB:WithAction(actionID, action)
	self.actions[actionID] = action or {}
	return self
end

---Seed a countdown, shaped as countdowns.lua AddCountdown() creates them.
---@param countdownID string
---@param countdown MissionCountdown?
---@return MissionApiBuilder
function MB:WithCountdown(countdownID, countdown)
	self.countdowns[countdownID] = countdown
		or { id = countdownID, timeRemaining = 0, paused = false, displayed = true }
	return self
end

---@param soundfile string
---@param duration number
---@return MissionApiBuilder
function MB:WithSoundFile(soundfile, duration)
	self.soundFiles[soundfile] = duration or 0
	return self
end

---@param loadout table
---@return MissionApiBuilder
function MB:WithUnitLoadout(loadout)
	self.unitLoadout = loadout or {}
	return self
end

---@param loadout table
---@return MissionApiBuilder
function MB:WithFeatureLoadout(loadout)
	self.featureLoadout = loadout or {}
	return self
end

---@param definitions table
---@return MissionApiBuilder
function MB:WithActionDefinitions(definitions)
	self.actionDefinitions = definitions or {}
	return self
end

---@param definitions table
---@return MissionApiBuilder
function MB:WithConditionDefinitions(definitions)
	self.conditionDefinitions = definitions or {}
	return self
end

---Replace a whole module, or merge individual functions into it.
---@param moduleName string e.g. 'Loadout', 'Sounds', 'Objectives', 'Tracking'
---@param moduleTable table
---@return MissionApiBuilder
function MB:WithModule(moduleName, moduleTable)
	local override = ensureTable(self.moduleOverrides, moduleName)
	for key, value in pairs(moduleTable or {}) do
		override[key] = value
	end
	return self
end

---Leave Modules.ParameterTypes unset instead of loading the real module.
---@return MissionApiBuilder
function MB:WithoutParameterTypes()
	self.realParameterTypes = false
	return self
end

---@param installed MissionApiMock? The table Install() writes into, whose tracking tables the
---stubs then share with any module already holding them.
---@return MissionApiMock
function MB:Build(installed)
	-- Stage stubs read and write the table the modules will see: the installed one, or the mock itself.
	local stateTable = installed
	installed = installed or {}

	local trackedUnitIDs = refill(installed.trackedUnitIDs, {})
	local trackedUnitNames = refill(installed.trackedUnitNames, {})
	local trackedFeatureIDs = refill(installed.trackedFeatureIDs, {})
	local trackedFeatureNames = refill(installed.trackedFeatureNames, {})

	-- tracking.lua binds these four tables when it loads, so each build loads its own onto them.
	local tracking = SpecEnv.include(
		SpecEnv.new({
			GG = {
				MissionAPI = setmetatable({
					trackedUnitIDs = trackedUnitIDs,
					trackedUnitNames = trackedUnitNames,
					trackedFeatureIDs = trackedFeatureIDs,
					trackedFeatureNames = trackedFeatureNames,
				}, { __index = installed }),
			},
		}),
		TRACKING_PATH
	)
	for _, entry in ipairs(self.trackedUnits) do
		tracking.TrackUnit(entry.name, entry.id)
	end
	for _, entry in ipairs(self.trackedFeatures) do
		tracking.TrackFeature(entry.name, entry.id)
	end

	-- A copy of the objective-to-stages mapping in objectives_loader.lua, so stages list their objectives.
	-- processRawObjectives builds it inline, so we cannot call the real one; keep both of them in step.
	local objectiveStages = {}
	for stageID, stage in pairs(self.stages) do
		for _, objectiveID in ipairs(stage.objectives or {}) do
			local sequence = ensureTable(objectiveStages, objectiveID)
			sequence[#sequence + 1] = stageID
		end
	end

	local spawnUnitCalls = {}
	local spawnUnitGroupCalls = {}
	local spawnFeatureCalls = {}
	local giveOrdersCalls = {}
	local playSoundCalls = {}
	local enqueueSoundCalls = {}
	local stopSoundCalls = {}
	local processSoundQueueCalls = {}
	local activateStageCalls = {}
	local changeStageCalls = {}
	local tryAdvanceCalls = {}
	local activateObjectiveCalls = {}
	local reportProgressCalls = {}
	local setObjectiveActiveCalls = {}
	local cancelObjectiveCalls = {}
	local updateObjectiveCalls = {}
	local completeObjectiveCalls = {}
	local failObjectiveCalls = {}
	local hideObjectiveCalls = {}
	local showObjectiveCalls = {}
	local echoCalls = {}
	local activateTriggerCalls = {}

	local loadout = {
		SpawnUnitLoadout = function(unitLoadout)
			spawnUnitCalls[#spawnUnitCalls + 1] = { loadout = unitLoadout }
		end,
		SpawnUnitGroup = function(unitDefCounts, position, teamID, orientation, unitName)
			spawnUnitGroupCalls[#spawnUnitGroupCalls + 1] = {
				unitDefCounts = unitDefCounts,
				position = position,
				teamID = teamID,
				orientation = orientation,
				unitName = unitName,
			}
			local unitIDs = {}
			for _, count in pairs(unitDefCounts) do
				for _ = 1, count do
					unitIDs[#unitIDs + 1] = #unitIDs + 1
				end
			end
			return unitIDs
		end,
		SpawnFeatureLoadout = function(featureLoadout)
			spawnFeatureCalls[#spawnFeatureCalls + 1] = { loadout = featureLoadout }
		end,
	}

	local missionOrders = {
		GiveOrders = function(unitIDs, orders)
			giveOrdersCalls[#giveOrdersCalls + 1] = { unitIDs = unitIDs, orders = orders }
		end,
		GiveUnitOrders = function(unitOrders)
			giveOrdersCalls[#giveOrdersCalls + 1] = { unitOrders = unitOrders }
		end,
	}

	local sounds = {
		PlaySound = function(soundfile, volume, position)
			playSoundCalls[#playSoundCalls + 1] = { soundfile = soundfile, volume = volume, position = position }
		end,
		EnqueueSound = function(soundfile, volume, position)
			enqueueSoundCalls[#enqueueSoundCalls + 1] = { soundfile = soundfile, volume = volume, position = position }
		end,
		StopSound = function(soundfile)
			stopSoundCalls[#stopSoundCalls + 1] = { soundfile = soundfile }
		end,
		ProcessSoundQueue = function(frameNumber)
			processSoundQueueCalls[#processSoundQueueCalls + 1] = { frame = frameNumber }
		end,
	}

	-- Mirrors stages.lua, keeping CurrentStageID up to date so a spec can read where a change left it.
	local stages = {
		GetCurrentStageID = function()
			return stateTable.CurrentStageID
		end,
		GetChangeCount = function()
			return #changeStageCalls
		end,
		SetInitialStage = function(stageID)
			stateTable.CurrentStageID = stageID
		end,
		GetStage = function(stageID)
			return stateTable.Stages[stageID]
		end,
		ActivateStage = function(stageID)
			activateStageCalls[#activateStageCalls + 1] = { stageID = stageID }
			stateTable.CurrentStageID = stageID
		end,
		ChangeStage = function(stageID)
			changeStageCalls[#changeStageCalls + 1] = { stageID = stageID }
			stateTable.CurrentStageID = stageID
		end,
		StageChanged = function() end,
	}

	local objectives = {
		SetObjectiveActive = function(objectiveID, active)
			setObjectiveActiveCalls[#setObjectiveActiveCalls + 1] = { objectiveID = objectiveID, active = active }
		end,
		TryAdvanceStage = function(objective)
			tryAdvanceCalls[#tryAdvanceCalls + 1] = { objective = objective }
		end,
		ActivateObjective = function(objectiveID)
			activateObjectiveCalls[#activateObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		CancelObjective = function(objectiveID)
			cancelObjectiveCalls[#cancelObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		UpdateObjective = function(objectiveID)
			updateObjectiveCalls[#updateObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		ReportProgress = function(objectiveID, progress)
			reportProgressCalls[#reportProgressCalls + 1] = { objectiveID = objectiveID, progress = progress }
		end,
		CompleteObjective = function(objectiveID)
			completeObjectiveCalls[#completeObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		FailObjective = function(objectiveID)
			failObjectiveCalls[#failObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		HideObjective = function(objectiveID)
			hideObjectiveCalls[#hideObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		ShowObjective = function(objectiveID)
			showObjectiveCalls[#showObjectiveCalls + 1] = { objectiveID = objectiveID }
		end,
		EchoObjectiveUpdate = function(objectiveID, objective)
			echoCalls[#echoCalls + 1] = { objectiveID = objectiveID, objective = objective }
		end,
	}

	local modules = {
		AreaTracking = {
			GetCurrentAreaKey = function()
				return "area"
			end,
			TrackUnitsInArea = function() end,
		},
		Tracking = tracking,
		Loadout = loadout,
		Orders = missionOrders,
		Sounds = sounds,
		Stages = stages,
		Objectives = objectives,
		ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua"),
		Scheduler = VFS.Include("luarules/mission_api/scheduler.lua"),
		Variables = VFS.Include("luarules/mission_api/variables.lua"),
	}

	if self.realParameterTypes then
		modules.ParameterTypes = VFS.Include(PARAMETER_TYPES_PATH)
	end

	for moduleName, override in pairs(self.moduleOverrides) do
		local target = ensureTable(modules, moduleName)
		for key, value in pairs(override) do
			target[key] = value
		end
	end

	---@type MissionApiMock
	local mock = {
		Difficulty = self.difficulty,
		Teams = self.teams,
		DummyTeams = self.dummyTeams,
		trackedUnitIDs = trackedUnitIDs,
		trackedUnitNames = trackedUnitNames,
		trackedFeatureIDs = trackedFeatureIDs,
		trackedFeatureNames = trackedFeatureNames,
		markerNames = self.markerNames,
		revealNames = {},
		lineNames = self.lineNames,
		areaNames = {},
		areaReshapes = {},
		soundFiles = self.soundFiles,
		soundQueue = self.soundQueue,
		Countdowns = self.countdowns,
		Objectives = self.objectives,
		Stages = self.stages,
		Triggers = self.triggers,
		Actions = self.actions,
		CurrentStageID = self.currentStageID,
		UnitLoadout = self.unitLoadout,
		FeatureLoadout = self.featureLoadout,
		ObjectiveTriggers = self.objectiveTriggers,
		ObjectiveStages = objectiveStages,
		ActionDefinitions = self.actionDefinitions,
		ConditionDefinitions = self.conditionDefinitions,
		Modules = modules,
		-- Activates in the first round, as the triggers gadget's ActivateTrigger does.
		ActivateTrigger = function(triggerID)
			GG["MissionAPI"].Modules.Scheduler.Defer({ triggerID = triggerID }, function()
				activateTriggerCalls[#activateTriggerCalls + 1] =
					{ triggerID = triggerID, stageID = GG["MissionAPI"].CurrentStageID }
			end)
		end,
		--- Recorded module calls, keyed by the stub they came from:
		--- `calls.playSound` records `Modules.Sounds.PlaySound`.
		calls = {
			spawnUnitLoadout = spawnUnitCalls,
			spawnUnitGroup = spawnUnitGroupCalls,
			spawnFeatureLoadout = spawnFeatureCalls,
			giveOrders = giveOrdersCalls,
			playSound = playSoundCalls,
			enqueueSound = enqueueSoundCalls,
			stopSound = stopSoundCalls,
			processSoundQueue = processSoundQueueCalls,
			activateStage = activateStageCalls,
			changeStage = changeStageCalls,
			tryAdvanceStage = tryAdvanceCalls,
			activateObjective = activateObjectiveCalls,
			cancelObjective = cancelObjectiveCalls,
			updateObjective = updateObjectiveCalls,
			completeObjective = completeObjectiveCalls,
			failObjective = failObjectiveCalls,
			hideObjective = hideObjectiveCalls,
			showObjective = showObjectiveCalls,
			reportProgress = reportProgressCalls,
			setObjectiveActive = setObjectiveActiveCalls,
			echoObjectiveUpdate = echoCalls,
			activateTrigger = activateTriggerCalls,
		},
		clearCalls = function()
			local tracked = {
				spawnUnitCalls,
				spawnUnitGroupCalls,
				spawnFeatureCalls,
				playSoundCalls,
				enqueueSoundCalls,
				stopSoundCalls,
				processSoundQueueCalls,
				activateStageCalls,
				changeStageCalls,
				tryAdvanceCalls,
				activateObjectiveCalls,
				reportProgressCalls,
				setObjectiveActiveCalls,
				updateObjectiveCalls,
				cancelObjectiveCalls,
				completeObjectiveCalls,
				failObjectiveCalls,
				hideObjectiveCalls,
				showObjectiveCalls,
				echoCalls,
				activateTriggerCalls,
			}
			for i = 1, #tracked do
				local list = tracked[i]
				for j = #list, 1, -1 do
					list[j] = nil
				end
			end
		end,
	}

	stateTable = stateTable or mock
	return mock
end

---The single table Install() writes into, so references captured once stay
---valid even if another spec replaces GG['MissionAPI'] with its own table.
local installedTable = nil

---The real modules, included once per env and kept, as the gadget includes them once.
local unitQueryModules = {}
local areasModules = {}
local cameraAreasModules = {}

---Build the mock and install it as GG['MissionAPI'].
---@param env table? A SpecEnv to load the real modules into, so they read its globals.
---@return MissionApiMock
function MB:Install(env)
	_G.GG = _G.GG or {}
	_G.GG.Sight = _G.GG.Sight or { UnitDefID = require("mission_api.spec_helper").SIGHT_UNIT_DEF_ID }

	local target = installedTable
	if type(target) ~= "table" then
		target = {}
		installedTable = target
	end

	local mock = self:Build(target)

	local recorded = mock.calls
	mock.calls = nil

	refill(target, mock)
	target.calls = recorded

	_G.GG["MissionAPI"] = target

	-- The mission_api modules read GG at load, so the real ones are included once the mock stands,
	-- and kept, since what they captured is refilled by every install after this one.
	if not self.moduleOverrides.UnitQuery then
		local scope = env or _G
		unitQueryModules[scope] = unitQueryModules[scope] or scope.VFS.Include(UNIT_QUERY_PATH)
		target.Modules.UnitQuery = unitQueryModules[scope]
	end
	if not self.moduleOverrides.Areas then
		local scope = env or _G
		areasModules[scope] = areasModules[scope] or scope.VFS.Include(AREAS_PATH)
		target.Modules.Areas = areasModules[scope]
	end
	if not self.moduleOverrides.CameraAreas then
		local scope = env or _G
		cameraAreasModules[scope] = cameraAreasModules[scope] or scope.VFS.Include(CAMERA_AREAS_PATH)
		target.Modules.CameraAreas = cameraAreasModules[scope]
	end

	return target
end

-- Bootstrap a default, so action/trigger files can be included with no setup.
if type(_G.GG) ~= "table" or type(_G.GG["MissionAPI"]) ~= "table" then
	MB.new():Install()
end

return MB

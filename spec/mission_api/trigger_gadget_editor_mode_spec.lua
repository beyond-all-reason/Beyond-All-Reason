--- Covers editor mode as a mission sees it: loaded, and started by /luarules editormode off.
---
--- The scheduler, conditions, statistics, area tracking, and trigger gadget are the real files.

local MissionSpecEnv = require("mission_api.spec_helper")

local PLAYER_ID, SPECTATOR_ID = 0, 5
local PAWN = 1

local gadget ---@type Gadget
local ran ---@type string[] the mission actions that ran, in order
local units ---@type table<integer, integer> team by unit ID
local editorModeAction ---@type fun(cmd: string, line: string, words: string[], playerID: integer)?
local rulesParams ---@type table<string, any>
local frame ---@type integer
local deadUnits ---@type table<integer, true>

local function loadMission(editorMode, reloadedParams)
	ran, units, deadUnits, editorModeAction = {}, {}, {}, nil
	rulesParams = reloadedParams or { inMission = 1 }
	frame = reloadedParams and 300 or 0

	local env = MissionSpecEnv.new({
		Spring = {
			GetGameRulesParam = function(name)
				return rulesParams[name]
			end,
			SetGameRulesParam = function(name, value)
				rulesParams[name] = value
			end,
			GetGameFrame = function()
				return frame
			end,
			GetPlayerInfo = function(playerID)
				return "player", true, playerID == SPECTATOR_ID
			end,
			GetAllUnits = function()
				return table.keys(units)
			end,
			GetUnitDefID = function()
				return PAWN
			end,
			GetUnitTeam = function(unitID)
				return units[unitID]
			end,
			GetUnitIsDead = function(unitID)
				return deadUnits[unitID] == true
			end,
			GetUnitsInCylinder = function()
				return table.keys(units)
			end,
		},
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
			RemoveCallIn = function() end,
			AddChatAction = function(_, _, action)
				editorModeAction = action
			end,
			RemoveChatAction = function() end,
			RegisterLuaMsg = function() end,
		},
		includes = {
			["luarules/mission_api/action_invoker.lua"] = {
				Invoke = function(actionID)
					ran[#ran + 1] = actionID
				end,
			},
		},
	})
	env.UnitDefs = { [PAWN] = { id = PAWN, name = "pawn", weapons = {} } }

	GG["MissionAPI"] = {
		Difficulty = 0,
		Objectives = {},
		EditorMode = editorMode,
		trackedUnitIDs = {},
		trackedUnitNames = {},
		areaNames = {},
		StartMission = function()
			ran[#ran + 1] = "loadout"
			GG["MissionAPI"].Triggers.firstStage.settings.active = true
		end,
	}

	local modules = MissionSpecEnv.registerModules(env)
	modules.UnitQuery = {
		RemoveSightUnits = function(unitIDs)
			return unitIDs
		end,
		IsUnitIncluded = function()
			return true
		end,
	}
	modules.Stages = { GetCurrentStageID = function() end, StageChanged = function() end }
	modules.Tracking = {}
	modules.AiSignals = {}
	modules.Camera = { CameraControlChanged = function() end, CameraActionChanged = function() end }
	modules.Cutscenes = MissionSpecEnv.include(env, "luarules/mission_api/cutscenes.lua")
	modules.AreaTracking = MissionSpecEnv.include(env, "luarules/mission_api/area_tracking.lua")
	modules.CameraAreas = MissionSpecEnv.include(env, "luarules/mission_api/camera_areas.lua")

	local conditionsLoader = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	local definitions = conditionsLoader.LoadConditionDefinitions()
	GG["MissionAPI"].ConditionDefinitions = definitions
	local types = definitions.Types

	GG["MissionAPI"].Triggers = conditionsLoader.ProcessRawTriggers({
		started = { type = types.MissionStarted, actions = { "started" } },
		twoOwned = { type = types.UnitsOwned, parameters = { teamName = 0 }, atLeast = 2, actions = { "twoOwned" } },
		built = {
			type = types.TotalUnitsBuilt,
			parameters = { teamName = 0 },
			settings = { repeating = true },
			actions = { "built" },
		},
		entered = {
			type = types.UnitEnteredLocation,
			parameters = { area = { x = 0, z = 0, radius = 10 }, includeUnit = { teamName = 0 } },
			actions = { "entered" },
			settings = { prerequisites = { "started" } },
		},
		firstStage = {
			type = types.UnitExists,
			parameters = { includeUnit = { teamName = 0 } },
			settings = { active = false },
			actions = { "firstStage" },
		},
	})

	MissionSpecEnv.include(env, "luarules/gadgets/api_missions_triggers.lua")
	gadget = env.gadget ---@as Gadget
	gadget:Initialize()
end

local function addUnit(unitID)
	units[unitID] = 0
	gadget:MetaUnitAdded(unitID, PAWN, 0)
end

local function sendEditorMode(word, playerID)
	editorModeAction("editormode", "editormode " .. word, { word }, playerID or PLAYER_ID)
	gadget:GameFramePost(1)
end

-- The mission's units and stage come first; what they activate has no order of its own.
local function assertStartedWith(expected)
	assert.are.equal("loadout", table.remove(ran, 1))
	table.sort(ran)
	assert.are.same(expected, ran)
end

local function startGame()
	gadget:GamePreload()
	gadget:GameStart()
end

describe("mission_api trigger gadget editor mode", function()
	it("runs no trigger until the mission starts", function()
		loadMission(true)
		startGame()
		addUnit(1)
		addUnit(2)
		GG["MissionAPI"].Modules.AreaTracking.UpdateTrackedAreas()

		assert.are.same({}, ran)
		assert.are.equal(1, rulesParams.missionEditorMode)
	end)

	it("starts the mission with the units already on the map", function()
		loadMission(true)
		startGame()
		addUnit(1)
		addUnit(2)
		sendEditorMode("off")

		assertStartedWith({ "entered", "firstStage", "started", "twoOwned" })
		assert.are.equal(0, rulesParams.missionEditorMode)
	end)

	it("does not count units that are dying", function()
		loadMission(true)
		startGame()
		addUnit(1)
		addUnit(2)
		deadUnits[2] = true
		sendEditorMode("off")

		assert.is_false(table.contains(ran, "twoOwned"))
	end)

	it("stays in editor mode over a reload, and starts the mission after it", function()
		loadMission(true, { inMission = 1, missionEditorMode = 1 })
		addUnit(1)
		assert.are.same({}, ran)

		sendEditorMode("off")
		assertStartedWith({ "entered", "firstStage", "started" })
	end)

	it("keeps a started mission running over a reload", function()
		loadMission(true, { inMission = 1, missionEditorMode = 0 })
		addUnit(1)
		addUnit(2)

		assert.is_nil(editorModeAction)
		assert.are.same({ "twoOwned" }, ran)
	end)

	it("starts it once", function()
		loadMission(true)
		startGame()
		sendEditorMode("off")
		sendEditorMode("off")

		assert.are.same({ "loadout", "started" }, ran)
	end)

	it("leaves the start to the game when switched off before it", function()
		loadMission(true)
		sendEditorMode("off")
		assert.are.same({}, ran)

		startGame()
		assert.are.same({ "started" }, ran)
	end)

	it("ignores spectators, other words, and a game that is over", function()
		loadMission(true)
		startGame()
		sendEditorMode("off", SPECTATOR_ID)
		sendEditorMode("on")
		gadget:GameOver({})
		sendEditorMode("off")

		assert.are.same({}, ran)
	end)

	it("is not there for a mission that plays", function()
		loadMission(false)
		startGame()

		assert.is_nil(editorModeAction)
		assert.are.same({ "started" }, ran)
	end)
end)

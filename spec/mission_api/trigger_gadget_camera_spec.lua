---
--- Covers the camera control and camera action events as a mission sees them.
---
--- The camera module, scheduler, conditions, and trigger gadget are the real files.
--- Each test plays one mission pattern and asserts the order its triggers activate in.
---

local MissionSpecEnv = require("mission_api.spec_helper")

local PLAYER_ID = 0
local SPECTATOR_ID = 5
local CAMERA_CONDITIONS = { "CameraControlStarted", "CameraControlEnded", "CameraActionStarted", "CameraActionEnded" }

local gadget ---@type Gadget
local camera ---@type table
local activated ---@type string[] the camera conditions whose triggers ran, in order
local actions ---@type table<string, fun()> what each mission action does, by action ID

local function loadMission()
	activated, actions = {}, {}

	local env = MissionSpecEnv.new({
		Spring = {
			-- The gadget removes itself outside a mission.
			GetGameRulesParam = function(name)
				return name == "inMission"
			end,
			GetPlayerInfo = function(playerID)
				return "player", true, playerID == SPECTATOR_ID
			end,
		},
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
			RemoveCallIn = function() end,
			UpdateCallIn = function() end,
		},
		includes = {
			["luarules/mission_api/action_invoker.lua"] = {
				Invoke = function(actionID)
					actions[actionID]()
				end,
			},
			["luarules/mission_api/statistics.lua"] = {
				Init = function() end,
				Increment = function() end,
				Decrement = function() end,
			},
		},
	})

	GG["MissionAPI"] = { Difficulty = 0, Objectives = {}, trackedUnitNames = {} }

	camera = MissionSpecEnv.include(env, "luarules/mission_api/camera.lua")

	local modules = MissionSpecEnv.registerModules(env)
	modules.AreaTracking = { TrackUnitsInArea = function() end }
	modules.Stages = { GetCurrentStageID = function() end, StageChanged = function() end }
	modules.Tracking = {}
	modules.Camera = camera
	modules.Cutscenes = { CutsceneChanged = function() end }
	modules.CameraAreas = MissionSpecEnv.include(env, "luarules/mission_api/camera_areas.lua")

	local conditionsLoader = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	local definitions = conditionsLoader.LoadConditionDefinitions()
	GG["MissionAPI"].ConditionDefinitions = definitions

	-- One repeating trigger per camera condition, and one a test activates to run a mission action.
	local rawTriggers = {
		mission = { type = definitions.Types.Event, settings = { repeating = true }, actions = { "mission" } },
	}
	for _, conditionType in ipairs(CAMERA_CONDITIONS) do
		rawTriggers[conditionType] = {
			type = definitions.Types[conditionType],
			settings = { repeating = true },
			actions = { conditionType },
		}
		actions[conditionType] = function()
			activated[#activated + 1] = conditionType
		end
	end
	GG["MissionAPI"].Triggers = conditionsLoader.ProcessRawTriggers(rawTriggers)

	MissionSpecEnv.include(env, "luarules/gadgets/api_missions_triggers.lua")
	gadget = env.gadget ---@as Gadget
	gadget:Initialize()
end

---Runs a step as the action of a trigger, so it runs in a round as every mission action does.
local function runMissionAction(step)
	actions.mission = step
	GG["MissionAPI"].ActivateTrigger("mission")
end

---@return integer cameraActionID
local function playCameraAction()
	local cameraActionID ---@type integer
	runMissionAction(function()
		cameraActionID = camera.StartCameraAction()
	end)
	return cameraActionID
end

---The message a player's camera widget sends when the action is over.
local function endCameraAction(cameraActionID, playerID)
	return gadget:RecvLuaMsg("MissionCameraActionEnded:" .. cameraActionID, playerID or PLAYER_ID)
end

---Makes the mission react to the next activation of a camera condition, once.
local function onNext(conditionType, reaction)
	local recordActivation = actions[conditionType]
	actions[conditionType] = function()
		actions[conditionType] = recordActivation
		recordActivation()
		reaction()
	end
end

describe("mission_api trigger gadget camera events", function()
	before_each(loadMission)

	it("brackets one action that ends by itself", function()
		local first = playCameraAction()
		endCameraAction(first)

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraControlEnded" },
			activated
		)
	end)

	it("keeps control when a trigger on the end plays the next action", function()
		local first = playCameraAction()
		onNext("CameraActionEnded", function()
			camera.StartCameraAction()
		end)
		endCameraAction(first)

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraActionStarted" },
			activated
		)
		assert.is_true(camera.IsCameraActionPlaying())
	end)

	it("keeps control when the next action is played a trigger later", function()
		local first = playCameraAction()
		onNext("CameraActionEnded", function()
			runMissionAction(camera.StartCameraAction)
		end)
		endCameraAction(first)

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraActionStarted" },
			activated
		)
	end)

	it("activates triggers at the end of the frame after a message, and ends control after them", function()
		local first = playCameraAction()
		gadget:GameStart()
		endCameraAction(first)
		assert.are.same({ "CameraControlStarted", "CameraActionStarted" }, activated)

		gadget:GameFramePost(1)
		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraControlEnded" },
			activated
		)
	end)

	it("keeps control when a trigger on the end of an action plays the next one at the end of the frame", function()
		local first = playCameraAction()
		onNext("CameraActionEnded", camera.StartCameraAction)
		gadget:GameStart()
		endCameraAction(first)
		gadget:GameFramePost(1)

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraActionStarted" },
			activated
		)
	end)

	it("ends control after the last action of a chain", function()
		local first = playCameraAction()
		local second
		onNext("CameraActionEnded", function()
			second = camera.StartCameraAction()
		end)
		endCameraAction(first)
		endCameraAction(second)

		assert.are.same({
			"CameraControlStarted",
			"CameraActionStarted",
			"CameraActionEnded",
			"CameraActionStarted",
			"CameraActionEnded",
			"CameraControlEnded",
		}, activated)
	end)

	it("ends the playing action when another replaces it, inside one control", function()
		playCameraAction()
		playCameraAction()

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraActionStarted" },
			activated
		)
	end)

	it("ends the action and control on StopCamera", function()
		playCameraAction()
		runMissionAction(camera.EndCameraControl)

		assert.are.same(
			{ "CameraControlStarted", "CameraActionStarted", "CameraActionEnded", "CameraControlEnded" },
			activated
		)
	end)

	it("raises nothing on StopCamera with no action playing", function()
		runMissionAction(camera.EndCameraControl)

		assert.are.same({}, activated)
	end)

	it("ignores a message about an action that is no longer playing", function()
		local first = playCameraAction()
		playCameraAction()
		activated = {}
		endCameraAction(first)

		assert.are.same({}, activated)
		assert.is_true(camera.IsCameraActionPlaying())
	end)

	it("ignores a spectator's message", function()
		GG.CampaignAI = { ReadSignal = function() end }
		local first = playCameraAction()
		activated = {}
		endCameraAction(first, SPECTATOR_ID)

		assert.are.same({}, activated)
	end)

	it("reads only the exact message", function()
		GG.CampaignAI = { ReadSignal = function() end }
		playCameraAction()
		activated = {}
		for _, text in ipairs({ "1.0", "01", "0x1", " 1", "1 ", "1:1", "" }) do
			gadget:RecvLuaMsg("MissionCameraActionEnded:" .. text, PLAYER_ID)
		end

		assert.are.same({}, activated)
	end)
end)

--- Covers a scripted cutscene's steps as a mission sees them.
---
--- The cutscenes module and its loader, the scheduler, conditions, and trigger gadget are the real files.

local MissionSpecEnv = require("mission_api.spec_helper")

local invoked ---@type string[] the mission actions that ran, in order
local cutscenes ---@type table
local frame ---@type integer
local skipID ---@type integer?

local function loadMission()
	invoked, frame = {}, 100

	local env = MissionSpecEnv.new({
		Spring = {
			-- The gadget removes itself outside a mission.
			GetGameRulesParam = function(name)
				return name == "inMission"
			end,
			GetGameFrame = function()
				return frame
			end,
			SetGameRulesParam = function() end,
		},
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
			RemoveCallIn = function() end,
			UpdateCallIn = function() end,
			RegisterLuaMsg = function() end,
		},
		includes = {
			["luarules/mission_api/action_invoker.lua"] = {
				Invoke = function(actionID)
					invoked[#invoked + 1] = actionID
					if actionID == "playNext" then
						cutscenes.StartCutscene("next")
					end
				end,
			},
			["luarules/mission_api/statistics.lua"] = {
				Init = function() end,
				Increment = function() end,
				Decrement = function() end,
			},
		},
	})
	env.SendToUnsynced = function(_, playID)
		skipID = playID
	end
	GG.MissionRadar = { Hide = function() end, Show = function() end }

	GG["MissionAPI"] = {
		Difficulty = 0,
		Objectives = {},
		trackedUnitNames = {},
		Cutscenes = {
			scene = {
				script = {
					duration = 3,
					steps = {
						{ timeElapsed = 1, actions = { "second", "third" } },
						{ timeElapsed = 0, actions = { "first" } },
						{ timeElapsed = 1, actions = { "fourth" } },
						{ timeElapsed = 2, actions = { "playNext", "fifth" } },
						{ timeElapsed = 3, actions = { "atEnd" } },
					},
				},
			},
			next = { script = { duration = 1, steps = { { timeElapsed = 1, actions = { "last" } } } } },
		},
	}

	local modules = MissionSpecEnv.registerModules(env)
	modules.AreaTracking = { TrackUnitsInArea = function() end }
	modules.Stages = { GetCurrentStageID = function() end, StageChanged = function() end }
	modules.Tracking = {}
	modules.Camera = { CameraControlChanged = function() end, CameraActionChanged = function() end }
	modules.InputLock = { Lock = function() end, Unlock = function() end }
	modules.AiSignals = {}
	modules.CameraAreas = MissionSpecEnv.include(env, "luarules/mission_api/camera_areas.lua")
	cutscenes = MissionSpecEnv.include(env, "luarules/mission_api/cutscenes.lua")
	modules.Cutscenes = cutscenes

	local conditionsLoader = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	GG["MissionAPI"].ConditionDefinitions = conditionsLoader.LoadConditionDefinitions()

	local rawTriggers = {}
	MissionSpecEnv.include(env, "luarules/mission_api/cutscenes_loader.lua")
		.AddStepTriggers(GG["MissionAPI"].Cutscenes, rawTriggers)
	GG["MissionAPI"].Triggers = conditionsLoader.ProcessRawTriggers(rawTriggers)

	MissionSpecEnv.include(env, "luarules/gadgets/api_missions_triggers.lua")
	env.gadget:Initialize()
end

local function playUntil(lastFrame)
	while frame < lastFrame do
		frame = frame + 1
		cutscenes.Update(frame)
	end
end

describe("mission_api trigger gadget cutscene steps", function()
	before_each(loadMission)

	it("runs each step on its frame, in list order", function()
		cutscenes.StartCutscene("scene")
		assert.are.same({ "first" }, invoked)

		playUntil(129)
		assert.are.same({ "first" }, invoked)

		playUntil(130)
		assert.are.same({ "first", "second", "third", "fourth" }, invoked)
	end)

	it("plays a cutscene that a step starts once the scene is over", function()
		cutscenes.StartCutscene("scene")
		playUntil(300)

		local expected = { "first", "second", "third", "fourth", "playNext", "fifth", "atEnd", "last" }
		assert.are.same(expected, invoked)
	end)

	it("drops the steps left when skipped, and runs them all again on the next start", function()
		cutscenes.StartCutscene("scene", true)
		cutscenes.SkipCutscene(skipID)
		playUntil(200)
		assert.are.same({ "first" }, invoked)

		cutscenes.StartCutscene("scene")
		playUntil(230)
		assert.are.same({ "first", "first", "second", "third", "fourth" }, invoked)
	end)
end)

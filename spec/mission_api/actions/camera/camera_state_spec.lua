local Builders = VFS.Include("spec/builders/index.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

Builders.MissionApi.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/camera/camera_state.lua")
local saveAction, restoreAction, stopAction = actions[1], actions[2], actions[3]
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.actions.camera_state", function()
	---@type table[]
	local sent
	local controlEnds ---@type integer

	before_each(function()
		sent = {}
		controlEnds = 0
		Builders.MissionApi
			.new()
			:WithModule("Camera", {
				StartCameraAction = function()
					return 1
				end,
				EndCameraControl = function()
					controlEnds = controlEnds + 1
				end,
			})
			:Install()
		env.SendToUnsynced = function(...)
			sent[#sent + 1] = { ... }
		end
	end)

	it("declares the three actions", function()
		assert.are.same({ type = "SaveCamera", slot = "String" }, summarizeSchema(saveAction))
		assert.are.same({
			type = "RestoreCamera",
			slot = "String",
			duration = "Quantity",
			easing = "CameraEasing",
			clock = "CameraClock",
		}, summarizeSchema(restoreAction))
		assert.are.same({ type = "StopCamera" }, summarizeSchema(stopAction))
	end)

	it("saves under a slot", function()
		saveAction.actionFunction("intro")
		assert.are.same({ { "MissionCameraSave", { slot = "intro" } } }, sent)
	end)

	it("restores a slot with a blend", function()
		restoreAction.actionFunction("intro", 2, "linear", "game")
		assert.are.same({
			{
				"MissionCameraRestore",
				{ cameraActionID = 1, slot = "intro", duration = 2, easing = "linear", clock = "game" },
			},
		}, sent)
	end)

	it("stops", function()
		stopAction.actionFunction()
		assert.are.same({ { "MissionCameraStop" } }, sent)
		assert.are.equal(1, controlEnds)
	end)
end)

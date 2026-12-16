local Builders = VFS.Include("spec/builders/index.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

Builders.MissionApi.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/camera/orbit_camera.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.actions.orbit_camera", function()
	---@type table[]
	local sent

	before_each(function()
		sent = {}
		Builders.MissionApi
			.new()
			:WithModule("Camera", {
				StartCameraAction = function()
					return 1
				end,
				BuildTarget = function(unitName, position)
					return { unitName = unitName, position = position }
				end,
			})
			:Install()
		env.SendToUnsynced = function(...)
			sent[#sent + 1] = { ... }
		end
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "OrbitCamera",
			unitName = "UnitName",
			position = "Position",
			distance = "Quantity",
			pitch = "Number",
			startYaw = "Number",
			degrees = "Number",
			fov = "Number",
			duration = "Quantity",
			transitionDuration = "Quantity",
			easing = "CameraEasing",
			ending = "CameraSequenceEnd",
			restoreSlot = "String",
			restoreDuration = "Quantity",
			restoreEasing = "CameraEasing",
			releaseDuration = "Quantity",
			releaseEasing = "CameraEasing",
			clock = "CameraClock",
			requiresOneOf = { "unitName", "position" },
		}, summarizeSchema(action))
	end)

	it("sends the target, the orbit settings and the ending", function()
		action.actionFunction(
			"hero",
			nil,
			400,
			35,
			90,
			-180,
			50,
			6,
			2,
			"inOutSine",
			"release",
			"intro",
			2,
			"linear",
			0.5,
			"inOutCubic",
			"game"
		)

		assert.are.same({
			{
				"MissionCameraOrbit",
				{
					cameraActionID = 1,
					target = { unitName = "hero" },
					distance = 400,
					pitch = 35,
					startYaw = 90,
					degrees = -180,
					fov = 50,
					duration = 6,
					transitionDuration = 2,
					easing = "inOutSine",
					ending = "release",
					restoreSlot = "intro",
					restoreDuration = 2,
					restoreEasing = "linear",
					releaseDuration = 0.5,
					releaseEasing = "inOutCubic",
					clock = "game",
				},
			},
		}, sent)
	end)
end)

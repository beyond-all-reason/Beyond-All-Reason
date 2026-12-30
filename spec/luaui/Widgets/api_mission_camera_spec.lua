local SpringUnsyncedBuilder = VFS.Include("spec/builders/spring_unsynced_builder.lua")

local WIDGET_PATH = "luaui/Widgets/api_mission_camera.lua"

describe("luaui.Widgets.api_mission_camera", function()
	---@type table[]
	local calls

	local function spy(name)
		return function(...)
			calls[#calls + 1] = { name, ... }
			return true -- same as the Cinematic Camera API returns
		end
	end

	local function loadWidget()
		local loaded = SpringUnsyncedBuilder.new():LoadWidget(WIDGET_PATH)
		loaded.WG.cinematicCamera = {
			Play = spy("Play"),
			Follow = spy("Follow"),
			Orbit = spy("Orbit"),
			Shake = spy("Shake"),
			Save = spy("Save"),
			Restore = spy("Restore"),
			Stop = spy("Stop"),
		}
		return loaded
	end

	before_each(function()
		calls = {}
	end)

	it("passes each camera action to the Cinematic Camera API", function()
		local env = loadWidget().env
		local keyframes = { { position = { x = 0, y = 0, z = 0 } } }

		env.MissionCameraPlay({ cameraActionID = 1, keyframes = keyframes, ending = "hold" })
		env.MissionCameraFollow({ cameraActionID = 2, target = { unitIDs = { 1 } } })
		env.MissionCameraOrbit({ cameraActionID = 3, target = { x = 0, y = 0, z = 0 } })
		env.MissionCameraShake({ magnitude = 10 })
		env.MissionCameraSave({ slot = "intro" })
		env.MissionCameraRestore({ cameraActionID = 4, slot = "intro", duration = 2, easing = "linear", clock = "game" })
		env.MissionCameraStop()

		for _, call in ipairs(calls) do
			local name, params = call[1], call[2]
			if name == "Play" or name == "Follow" or name == "Orbit" or name == "Restore" then
				assert.is_function(params.onEnd)
				params.onEnd = nil
			end
		end
		assert.are.same({
			{ "Play", { cameraActionID = 1, keyframes = keyframes, ending = "hold" } },
			{ "Follow", { cameraActionID = 2, target = { unitIDs = { 1 } } } },
			{ "Orbit", { cameraActionID = 3, target = { x = 0, y = 0, z = 0 } } },
			{ "Shake", { magnitude = 10 } },
			{ "Save", "intro" },
			{ "Restore", { cameraActionID = 4, slot = "intro", duration = 2, easing = "linear", clock = "game" } },
			{ "Stop" },
		}, calls)
	end)

	it("does nothing without the Cinematic Camera API", function()
		local loaded = loadWidget()
		loaded.WG.cinematicCamera = nil
		loaded.env.MissionCameraPlay({})
		loaded.env.MissionCameraStop()
		assert.are.same({}, calls)
	end)

	it("removes its globals on shutdown", function()
		local loaded = loadWidget()
		loaded.env.widget:Shutdown()
		assert.is_nil(loaded.env.MissionCameraPlay)
		assert.is_nil(loaded.env.MissionCameraStop)
	end)
end)

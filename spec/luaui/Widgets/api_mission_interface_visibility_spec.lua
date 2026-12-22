local SpringUnsyncedBuilder = VFS.Include("spec/builders/spring_unsynced_builder.lua")

local WIDGET_PATH = "luaui/Widgets/api_mission_interface_visibility.lua"
local REASON = "missionInterfaceVisibility"

describe("luaui.Widgets.api_mission_interface_visibility", function()
	local handlerCalls ---@type table<integer, any[]>
	local rulesParams ---@type table<string, any>
	local gameOver = false

	local function loadWidget()
		local loaded = SpringUnsyncedBuilder.new()
			:WithSpringFn("GetGameRulesParam", function(name)
				return rulesParams[name]
			end)
			:WithSpringFn("IsGameOver", function()
				return gameOver
			end)
			:LoadWidget(WIDGET_PATH)
		local handler = loaded.env.widgetHandler
		for _, name in ipairs({ "HideComponents", "ShowComponents" }) do
			handler[name] = function(_, ...)
				handlerCalls[#handlerCalls + 1] = { name, ... }
				return true
			end
		end
		return loaded
	end

	local function publish(loaded, visibility)
		rulesParams.missionInterfaceVisibility = visibility and Json.encode(visibility) or nil
		loaded.env.MissionInterfaceVisibilityChanged()
	end

	before_each(function()
		handlerCalls = {}
		rulesParams = { inMission = true }
		gameOver = false
	end)

	it("hides the components a mission names", function()
		local loaded = loadWidget()

		publish(loaded, { hidden = { "buildmenu", "minimap" } })

		assert.are.same({ { "HideComponents", REASON, { "buildmenu", "minimap" } } }, handlerCalls)
	end)

	it("hides every component but the mission's own and the shown ones", function()
		local loaded = loadWidget()

		publish(loaded, { all = true, shown = { "minimap" } })

		assert.are.same({ { "HideComponents", REASON, { "minimap", "intel", "objectives" }, true } }, handlerCalls)
	end)

	it("hides one of the mission's own components that the mission names", function()
		local loaded = loadWidget()

		publish(loaded, { all = true, hidden = { "intel" } })

		assert.are.same({ { "HideComponents", REASON, { "objectives" }, true } }, handlerCalls)
	end)

	it("shows everything again once the mission hides nothing", function()
		local loaded = loadWidget()
		publish(loaded, { all = true })
		handlerCalls = {}

		publish(loaded, nil)
		publish(loaded, nil)

		assert.are.same({ { "ShowComponents", REASON } }, handlerCalls)
	end)

	it("asks for nothing while the mission hides nothing", function()
		local loaded = loadWidget()

		publish(loaded, nil)

		assert.are.same({}, handlerCalls)
	end)

	it("picks up what is hidden on Initialize, as after a /luaui reload", function()
		local loaded = loadWidget()
		rulesParams.missionInterfaceVisibility = Json.encode({ hidden = { "minimap" } })

		loaded.env.widget:Initialize()

		assert.are.same({ { "HideComponents", REASON, { "minimap" } } }, handlerCalls)
	end)

	it("shows everything at game over and ignores the mission from then on", function()
		local loaded = loadWidget()
		publish(loaded, { all = true })
		handlerCalls = {}

		loaded.env.widget:GameOver()
		publish(loaded, { all = true })

		assert.are.same({ { "ShowComponents", REASON } }, handlerCalls)
	end)

	it("hides nothing on Initialize after game over", function()
		local loaded = loadWidget()
		rulesParams.missionInterfaceVisibility = Json.encode({ all = true })
		gameOver = true

		loaded.env.widget:Initialize()

		assert.are.same({}, handlerCalls)
	end)
end)

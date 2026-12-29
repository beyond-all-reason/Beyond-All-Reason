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
		for _, name in ipairs({ "HideComponents", "HideAllComponents", "ShowComponents" }) do
			handler[name] = function(_, ...)
				handlerCalls[#handlerCalls + 1] = { name, ... }
				return true
			end
		end
		return loaded
	end

	---@param hidden string[]?
	---@param shown string[]? set when all but these are hidden
	local function encode(hidden, shown)
		return Json.encode({ all = shown ~= nil, shown = shown or {}, hidden = hidden or {} })
	end

	local function publish(loaded, encoded)
		rulesParams.missionInterfaceVisibility = encoded
		loaded.env.widget:Update()
	end

	before_each(function()
		handlerCalls = {}
		rulesParams = { inMission = true }
		gameOver = false
	end)

	it("hides the components a mission names", function()
		local loaded = loadWidget()

		publish(loaded, encode({ "buildmenu", "minimap" }))

		assert.are.same({ { "HideComponents", REASON, { "buildmenu", "minimap" } } }, handlerCalls)
	end)

	it("hides every component but the mission's own and the shown ones", function()
		local loaded = loadWidget()

		publish(loaded, encode({}, { "minimap" }))

		assert.are.same({ { "HideAllComponents", REASON, { "minimap", "intel", "objectives" } } }, handlerCalls)
	end)

	it("hides one of the mission's own components that the mission names", function()
		local loaded = loadWidget()

		publish(loaded, encode({ "intel" }, {}))

		assert.are.same({ { "HideAllComponents", REASON, { "objectives" } } }, handlerCalls)
	end)

	it("shows everything again once the mission hides nothing", function()
		local loaded = loadWidget()
		publish(loaded, encode({}, {}))
		handlerCalls = {}

		publish(loaded, nil)
		publish(loaded, nil)

		assert.are.same({ { "ShowComponents", REASON } }, handlerCalls)
	end)

	it("asks once while what the mission hides stays the same", function()
		local loaded = loadWidget()
		publish(loaded, encode({ "minimap" }))

		loaded.env.widget:Update()

		assert.are.equal(1, #handlerCalls)
	end)

	it("asks for nothing while the mission hides nothing", function()
		local loaded = loadWidget()

		publish(loaded, nil)

		assert.are.same({}, handlerCalls)
	end)

	it("picks up what is hidden on Initialize, as after a /luaui reload", function()
		local loaded = loadWidget()
		rulesParams.missionInterfaceVisibility = encode({ "minimap" })

		loaded.env.widget:Initialize()

		assert.are.same({ { "HideComponents", REASON, { "minimap" } } }, handlerCalls)
	end)

	it("shows everything at game over and ignores the mission from then on", function()
		local loaded = loadWidget()
		publish(loaded, encode({}, {}))
		handlerCalls = {}

		loaded.env.widget:GameOver()
		publish(loaded, encode({}, {}))

		assert.are.same({ { "ShowComponents", REASON } }, handlerCalls)
	end)

	it("hides nothing on Initialize after game over", function()
		local loaded = loadWidget()
		rulesParams.missionInterfaceVisibility = encode({}, {})
		gameOver = true

		loaded.env.widget:Initialize()

		assert.are.same({}, handlerCalls)
	end)
end)

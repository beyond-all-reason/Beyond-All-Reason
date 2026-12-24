local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Top bar buttons", function()
	---@type any, any, any, any
	local widget, WG, hidden, commands

	local noop = function() end
	local function returns(...)
		local values = { ... }
		return function()
			return unpack(values)
		end
	end

	before_each(function()
		widget, hidden, commands = {}, false, {}
		local font = setmetatable({ GetTextWidth = returns(5) }, { __index = returns(noop) })
		WG = {
			fonts = { getFont = returns(font) },
			FlowUI = { elementPadding = 4, Draw = setmetatable({}, { __index = returns(noop) }) },
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RegisterModalWindow = noop },
			WG = WG,
			BAR = {
				I18N = function(key)
					return key
				end,
				Utilities = {
					GetPlayerCount = returns(4),
					ShowDevUI = returns(false),
					Gametype = { IsSinglePlayer = returns(false) },
				},
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
			},
			GL = {},
			gl = setmetatable({
				CreateList = function(draw)
					draw()
					return 1
				end,
				GetViewSizes = returns(1920, 1080),
			}, { __index = returns(noop) }),
			Spring = {
				GetConfigFloat = returns(1),
				GetGameFrame = returns(100),
				GetKeyCode = returns(1),
				GetLocalAllyTeamID = returns(0),
				GetLocalTeamID = returns(0),
				GetMenuName = returns(""),
				GetModOptions = returns({}),
				GetMouseState = returns(0, 0),
				GetSpectatingState = returns(false),
				GetTeamList = returns({ 0 }),
				GetViewGeometry = returns(1920, 1080),
				IsGUIHidden = function()
					return hidden
				end,
				PlaySoundFile = noop,
				SendCommands = function(command)
					commands[#commands + 1] = command
				end,
				SetMouseCursor = noop,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_top_bar_buttons.lua")
		widget:Initialize()
	end)

	local function quitButton()
		for x = 1919, 1400, -3 do
			if WG.topbar.buttonAt(x, 1070) == "quit" then
				return x, 1070
			end
		end
		error("no quit button")
	end

	it("opens the quit dialog from its button", function()
		local x, y = quitButton()
		assert.is_true(widget:MousePress(x, y, 1))
		assert.is_truthy(WG.topbar.showingQuit())
	end)

	it("ignores clicks on the buttons while the interface is hidden", function()
		local x, y = quitButton()
		hidden = true
		assert.is_false(widget:MousePress(x, y, 1))
		assert.is_falsy(WG.topbar.showingQuit())
	end)

	it("ignores clicks on an open quit dialog while the interface is hidden, and keeps it", function()
		local x, y = quitButton()
		widget:MousePress(x, y, 1)
		widget:DrawScreen()
		hidden = true
		for px = 0, 1920, 20 do
			for py = 0, 1080, 20 do
				for button = 1, 3 do
					assert.is_falsy(widget:MousePress(px, py, button))
				end
			end
		end
		assert.are.same({}, commands)
		assert.is_truthy(WG.topbar.showingQuit())
		hidden = false
		assert.is_true(widget:MousePress(5, 5, 1))
		assert.is_falsy(WG.topbar.showingQuit())
	end)
end)

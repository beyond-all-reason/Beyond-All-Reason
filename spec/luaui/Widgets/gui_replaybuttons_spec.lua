local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Replay buttons", function()
	---@type any, any, any, any
	local widget, state, commands, texts

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load(overrides)
		state = { frame = 1000, paused = false, hidden = false }
		for key, value in pairs(overrides or {}) do
			state[key] = value
		end
		widget, commands, texts = {}, {}, {}
		local font = setmetatable({
			Print = function(_, text)
				texts[#texts + 1] = text
			end,
		}, { __index = nilOr(noop) })
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				RemoveWidget = noop,
				IsComponentHidden = function(_, component)
					return state.hiddenComponent == component
				end,
			},
			WG = {
				buildmenu = {
					getIsShowing = function()
						return state.buildmenu ~= nil
					end,
					getBottomPosition = function()
						return state.buildmenu == "bottom"
					end,
					getAlwaysShow = function()
						return state.alwaysShow == true
					end,
				},
				ordermenu = {
					getIsShowing = function()
						return state.ordermenuTop ~= nil
					end,
					getPosition = function()
						return 0, state.ordermenuTop, 0.2, 0.14
					end,
				},
				fonts = { getFont = nilOr(font) },
				FlowUI = {
					elementPadding = 4,
					elementCorner = 4,
					Draw = { RectRound = noop, Button = noop },
				},
			},
			GL = {},
			gl = setmetatable({
				CreateList = function(draw, ...)
					draw(...)
					return 1
				end,
			}, { __index = nilOr(noop) }),
			Spring = {
				IsReplay = nilOr(true),
				GetGameFrame = function()
					return state.frame
				end,
				GetGameState = function()
					return true, false, state.paused, false
				end,
				GetViewGeometry = function()
					return 1000, 1000
				end,
				GetConfigFloat = nilOr(1),
				-- on the pause button, the bottom one
				GetMouseState = function()
					return 10, 150, true
				end,
				GetSelectedUnitsCount = function()
					return state.selected or 0
				end,
				IsGUIHidden = function()
					return state.hidden
				end,
				SendCommands = function(command)
					commands[#commands + 1] = command
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_replaybuttons.lua")
		widget:Initialize()
	end

	local function pauseLabel()
		texts = {}
		widget:Update(0.1)
		widget:DrawScreen()
		return texts[11] -- the 10 speeds come first
	end

	it("shows a pause made with the keyboard", function()
		load()
		assert.are.equal("  ||", pauseLabel())
		state.paused = true
		assert.are.equal("  >>", pauseLabel())
		state.paused = false
		assert.are.equal("  ||", pauseLabel())
	end)

	it("starts from the game's pause state after a reload", function()
		load({ paused = true })
		assert.are.equal("  >>", pauseLabel())
	end)

	it("toggles rather than sets the pause", function()
		load({ paused = true })
		pauseLabel()
		assert.is_true(widget:MousePress(10, 150, 1))
		assert.are.same({ "pause" }, commands)
	end)

	it("skips to the start before the game runs", function()
		load({ frame = 0 })
		assert.are.equal("  skip", pauseLabel())
		assert.is_true(widget:MousePress(10, 150, 1))
		assert.are.same({ "skip 1" }, commands)
	end)

	it("makes room only for a menu standing on the same spot", function()
		load()
		for _, case in ipairs({
			{ shown = true },
			{ buildmenu = "bottom", shown = true },
			{ buildmenu = "side", shown = false },
			{ buildmenu = "side", hiddenComponent = "buildmenu", shown = true },
			{ buildmenu = "side", alwaysShow = true, shown = true },
			{ buildmenu = "side", alwaysShow = true, selected = 1, shown = false },
			{ ordermenuTop = 0.14, shown = true },
			{ ordermenuTop = 0.29, shown = false },
			{ ordermenuTop = 0.29, hiddenComponent = "ordermenu", shown = true },
			{ ordermenuTop = 0.7, shown = true },
		}) do
			state.buildmenu, state.ordermenuTop = case.buildmenu, case.ordermenuTop
			state.alwaysShow, state.selected = case.alwaysShow, case.selected
			state.hiddenComponent = case.hiddenComponent
			widget:Update(0.1)
			assert.are.equal(case.shown, widget:MousePress(10, 150, 1) == true)
		end
	end)

	it("takes no clicks while the interface is hidden", function()
		load({ hidden = true })
		widget:Update(0.1)
		assert.is_nil(widget:MousePress(10, 150, 1))
		assert.are.same({}, commands)
	end)
end)

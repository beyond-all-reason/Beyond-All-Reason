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
			widgetHandler = { RemoveWidget = noop },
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
			{ buildmenu = "side", alwaysShow = true, shown = true },
			{ buildmenu = "side", alwaysShow = true, selected = 1, shown = false },
			{ ordermenuTop = 0.14, shown = true },
			{ ordermenuTop = 0.29, shown = false },
			{ ordermenuTop = 0.7, shown = true },
		}) do
			state.buildmenu, state.ordermenuTop = case.buildmenu, case.ordermenuTop
			state.alwaysShow, state.selected = case.alwaysShow, case.selected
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

describe("Replay restart", function()
	local function playback(path, pending, frame)
		local state = { frame = frame or 90, pending = pending }
		local env = SpecEnv.new({
			widget = {},
			widgetHandler = {
				RegisterModalWindow = function(_, isOpen)
					state.modal = isOpen
				end,
				DeregisterModalWindow = function()
					state.modal = nil
				end,
			},
			gl = {},
			GL = {},
			WG = { FlowUI = { Draw = {} }, fonts = { getFont = function() end } },
			Spring = {
				GetGameState = function()
					return true, false, false
				end,
				IsGUIHidden = function()
					return false
				end,
				GetViewGeometry = function()
					return 1000, 1000
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetConfigString = function(key, default)
					if key == "name" then
						return "Local"
					end
					return state.pending or default
				end,
				SetConfigString = function(_, value, overlay)
					assert.is_true(overlay)
					state.pending = value
				end,
				Reload = function(script)
					state.script = script
				end,
				GetSelectedUnits = function()
					return {}
				end,
				IsReplay = function()
					return true
				end,
				GetReplayFilePath = function()
					return path
				end,
				GetGameFrame = function()
					return state.frame
				end,
				SendCommands = function(command)
					state.command = command
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_replaybuttons.lua")
		env.widget:Initialize()
		env.widget:Update(0)
		return env.widget, state
	end

	it("adds restart below pause only after the pregame skip ends", function()
		local buttons, state = playback("demos/test.sdfz", nil, 0)
		assert.is_false(buttons:MousePress(15, 128, 1))
		buttons:MousePress(15, 160, 1)
		assert.are.equal("skip 1", state.command)
		assert.is_false(buttons:MousePress(15, 128, 1))
		state.frame = 2
		buttons:GameStart()
		buttons:MousePress(15, 160, 1)
		assert.are.equal("pause", state.command)
		buttons:MousePress(15, 490, 1)
		assert.are.equal("setspeed 20", state.command)
		assert.is_false(buttons:MousePress(15, 525, 1))
		assert.is_true(buttons:MousePress(15, 128, 1))
		assert.is_true(state.modal())
	end)

	it("reopens the local demo only after confirmation", function()
		local buttons, state = playback("demos/My Replay.sdfz")
		assert.is_false(buttons:MousePress(15, 128, 3))
		assert.is_nil(state.modal)
		assert.is_true(buttons:MousePress(15, 128, 1))
		assert.is_nil(state.script)
		assert.is_nil(state.pending)
		buttons:MousePress(590, 475, 1)
		assert.is_nil(state.modal)
		assert.are.equal("demos/My Replay.sdfz", state.pending)
		assert.are.equal("[GAME]{IsHost=1;MyPlayerName=Local;DemoFile=demos/My Replay.sdfz;}", state.script)
	end)

	it("dismisses the dialog on Cancel, Escape or an outside click without reloading", function()
		local buttons, state = playback("demos/test.sdfz")
		buttons:MousePress(15, 128, 1)
		buttons:MousePress(410, 475, 1)
		assert.is_nil(state.modal)
		buttons:MousePress(15, 128, 1)
		assert.is_true(buttons:KeyPress(27))
		assert.is_nil(state.modal)
		buttons:MousePress(15, 128, 1)
		buttons:MousePress(15, 160, 1)
		assert.is_nil(state.modal)
		assert.is_nil(state.command)
		assert.is_nil(state.script)
		assert.is_nil(state.pending)
	end)

	it("skips the recorded wait only for the restarted demo", function()
		local buttons, state = playback("same.sdfz", "same.sdfz")
		assert.are.equal("skip f1", state.command)
		assert.are.equal("", state.pending)
		state.command = nil
		buttons:Update(0)
		assert.is_nil(state.command)
		local _, other = playback("other.sdfz", "same.sdfz")
		assert.is_nil(other.command)
		assert.are.equal("", other.pending)
	end)

	it("leaves the extra area free for remote or invalid paths", function()
		local invalid = playback("demos/bad;path.sdfz")
		local remote = playback(nil)
		assert.is_false(invalid:MousePress(15, 128, 1))
		assert.is_false(remote:MousePress(15, 128, 1))
	end)
end)

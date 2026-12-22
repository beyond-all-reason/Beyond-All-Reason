local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Replay buttons", function()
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
		assert.are.equal("pause 1", state.command)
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

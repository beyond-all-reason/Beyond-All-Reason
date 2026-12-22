local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Replay buttons", function()
	local function playback(path, pending)
		local state = { frame = 90, pending = pending }
		local env = SpecEnv.new({
			widget = {},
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

	it("keeps pause and 20x in place and restarts only on left click above them", function()
		local buttons, state = playback("demos/test.sdfz")
		buttons:MousePress(15, 160, 1)
		assert.are.equal("pause 1", state.command)
		buttons:MousePress(15, 490, 1)
		assert.are.equal("setspeed 20", state.command)
		buttons:MousePress(15, 525, 3)
		assert.is_nil(state.script)
		assert.is_true(buttons:MousePress(15, 525, 1))
		assert.are.equal("demos/test.sdfz", state.pending)
	end)

	it("reopens the local demo on stock Recoil", function()
		local buttons, state = playback("demos/My Replay.sdfz")
		assert.is_true(buttons:MousePress(15, 525, 1))
		assert.are.equal("[GAME]{IsHost=1;MyPlayerName=Local;DemoFile=demos/My Replay.sdfz;}", state.script)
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
		assert.is_false(invalid:MousePress(15, 525, 1))
		assert.is_false(remote:MousePress(15, 525, 1))
	end)
end)

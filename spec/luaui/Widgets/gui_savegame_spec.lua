local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function noop() end

local function start(minutes, devMode)
	local files = {} ---@type table<string, string?>
	local state = { frame = 500, time = 0, selection = { 7, 9 }, files = files, messages = {} }
	local env = SpecEnv.new({
		widget = {},
		WG = {
			topbar = {
				showingQuit = function()
					return state.dialog
				end,
			},
		},
		widgetHandler = {
			AddAction = function(_, _, action)
				state.manual = action
			end,
		},
		BAR = {
			I18N = function(key)
				return key
			end,
			Utilities = {
				IsDevMode = function()
					return devMode
				end,
				Gametype = {
					IsSinglePlayer = function()
						return not state.multiplayer
					end,
				},
			},
		},
		Game = { gameID = "abc123", gameSpeed = 30 },
		Spring = {
			GetConfigInt = function()
				return minutes
			end,
			SetConfigInt = noop,
			GetGameFrame = function()
				return state.frame
			end,
			GetTimer = function()
				return state.time
			end,
			DiffTimers = function(now, thenTime)
				return now - thenTime
			end,
			GetMouseState = function()
				return 0, 0, state.dragging
			end,
			GetActiveCommand = function()
				return nil, state.command
			end,
			GetGameSpeed = function()
				return 1, 1, state.paused
			end,
			IsReplay = function()
				return state.replay
			end,
			GetSpectatingState = function()
				return state.spectator
			end,
			GetGaiaTeamID = function()
				return 2
			end,
			GetTeamList = function()
				return { 0, 1, 2 }
			end,
			GetTeamInfo = function(team)
				return team, 0, false, team == 2 or (team == 1 and not state.noAI)
			end,
			GetGameRulesParam = noop,
			GetSelectedUnits = function()
				return state.selection
			end,
			GetSelectedUnitsCount = function()
				return #state.selection
			end,
			SelectUnitArray = function(units)
				state.selection = units
			end,
			GetPlayerInfo = function()
				return "Tester"
			end,
			GetLocalPlayerID = function()
				return 0
			end,
			CreateDir = noop,
			SendCommands = function(command)
				state.commandSent = command
			end,
			Echo = function(message)
				table.insert(state.messages, message)
			end,
		},
		os = {
			date = function()
				return "20261215_" .. string.format("%06d", state.frame)
			end,
			remove = function(path)
				state.files[path] = nil
				return true
			end,
		},
		VFS = {
			FileExists = function(path)
				return state.files[path] ~= nil
			end,
			DirList = function()
				local paths = {}
				for path in pairs(state.files) do
					paths[#paths + 1] = path
				end
				return paths
			end,
		},
		io = {
			open = function(path)
				if state.files[path] then
					return {
						seek = function()
							return 100
						end,
						read = function()
							return state.files[path]
						end,
						close = noop,
					}
				end
			end,
		},
		table = {
			save = function(_, path, header)
				state.files[path] = header or "manual"
			end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/gui_savegame.lua")
	state.widget = env.widget
	state.widget:Initialize()
	state.setInterval = env.WG.savegame.setInterval
	return state
end

describe("Single-player autosave", function()
	it("waits a full interval after loading and changing settings, then waits for input to finish", function()
		local state = start(5, false)
		state.frame = 9000
		state.widget:Update()
		assert.is_nil(state.commandSent)
		state.setInterval(10)
		state.frame = 26999
		state.widget:Update()
		assert.is_nil(state.commandSent)
		state.frame = 27000
		for _, key in ipairs({ "paused", "dragging", "command", "dialog" }) do
			state[key] = true
			state.widget:Update()
			assert.is_nil(state.commandSent)
			state[key] = nil
		end
		state.widget:Update()
		assert.equal("ui.topbar.save.preparing", state.messages[1])
		assert.is_nil(state.commandSent)
		state.widget:Update()
		assert.equal("save Autosave_20261215_027000", state.commandSent)
	end)

	it("excludes spectators, replays, multiplayer, games without AI and ended games", function()
		for _, key in ipairs({ "spectator", "replay", "multiplayer", "noAI", "ended" }) do
			local state = start(5, false)
			state[key] = true
			if key == "ended" then
				state.widget:GameOver()
			end
			state.frame = 9500
			state.widget:Update()
			assert.is_nil(state.commandSent, key)
		end
	end)

	it("allows two minutes for everyone and keeps zero switched off", function()
		for _, interval in ipairs({ 0, 1 }) do
			local state = start(interval, false)
			state.frame = 9500
			state.widget:Update()
			assert.is_nil(state.commandSent)
		end
		local state = start(2, false)
		state.frame = 4100
		state.widget:Update()
		assert.equal("ui.topbar.save.preparing", state.messages[1])
		assert.is_nil(state.commandSent)
		state.widget:Update()
		assert.equal("save Autosave_20261215_004100", state.commandSent)
	end)

	it("caps a previously saved thirty-minute interval at fifteen minutes", function()
		local state = start(30, false)
		state.frame = 27499
		state.widget:Update()
		assert.is_nil(state.messages[1])
		state.frame = 27500
		state.widget:Update()
		assert.equal("ui.topbar.save.preparing", state.messages[1])
	end)

	it("keeps the newest five autosaves across matches", function()
		local state = start(5, false)
		local prefix = "Saves/Autosave_20261215_"
		local oldest = prefix .. "000001"
		state.files[oldest .. ".lua"] = "-- BAR autosave def456"
		state.files[oldest .. ".ssf"] = "previous"
		local older = prefix .. "000002"
		state.files[older .. ".lua"] = "-- BAR autosave def456"
		state.files[older .. ".ssf"] = "previous"
		for index = 3, 5 do
			local path = prefix .. string.format("%06d", index)
			state.files[path .. ".lua"] = "-- BAR autosave abc123"
			state.files[path .. ".ssf"] = "previous"
		end
		state.files[prefix .. "000000.lua"] = "manual"
		state.files[prefix .. "000000.ssf"] = "manual"
		state.frame = 9500
		state.widget:Update()
		state.widget:Update()
		state.selection = {}
		assert.same({ 7, 9 }, state.widget:SelectionChanged({}))
		assert.is_nil(state.widget:SelectionChanged({ 11 }))
		state.files[prefix .. "009500.ssf"] = "incomplete"
		state.widget:Update()
		assert.same({ 7, 9 }, state.selection)
		assert.is_nil(state.files[prefix .. "009500.lua"])
		assert.equal("previous", state.files[oldest .. ".ssf"])
		state.time = 200
		state.files[prefix .. "009500.ssf"] = "\31\139\8\0\0\0\0\0\0\10\3\0\0\0\0\0\0\0\0\0"
		state.widget:Update()
		assert.equal("-- BAR autosave abc123", state.files[prefix .. "009500.lua"])
		assert.is_nil(state.files[oldest .. ".ssf"])
		assert.is_nil(state.files[oldest .. ".lua"])
		assert.equal("previous", state.files[older .. ".ssf"])
		assert.equal("manual", state.files[prefix .. "000000.lua"])
		assert.equal("manual", state.files[prefix .. "000000.ssf"])

		state.frame = 18500
		state.widget:Update()
		assert.equal("ui.topbar.save.preparing", state.messages[2])
	end)

	it("keeps the previous save when writing times out and never replaces a newer selection", function()
		local state = start(5, false)
		state.files["Saves/Autosave_20261215_1.ssf"] = "previous"
		state.frame = 9500
		state.widget:Update()
		state.widget:Update()
		state.selection = { 11, 12 }
		state.time = 61000
		state.widget:Update()
		assert.same({ 11, 12 }, state.selection)
		assert.equal("ui.topbar.save.failed", state.messages[2])
		assert.is_nil(state.files["Saves/Autosave_20261215_009500.lua"])
		assert.equal("previous", state.files["Saves/Autosave_20261215_1.ssf"])
	end)

	it("gives a manual save priority over a due autosave", function()
		local state = start(5, false)
		state.frame = 9500
		state.manual(nil, nil, { "mine" })
		state.widget:Update()
		assert.equal("save mine -y", state.commandSent)
		assert.equal("manual", state.files["Saves/mine.lua"])
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Awards", function()
	---@type any, any, any, any, any, any, any, any, any, any, any, any
	local widget, WG, players, leaders, aiTeams, hidden, viewX, printed, liveLists, boxes, commands, language

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load(config)
		widget, liveLists, commands = {}, {}, {}
		local font = setmetatable({
			GetTextWidth = nilOr(1),
			Print = function(_, text, x)
				printed[#printed + 1] = { text = text, x = x }
			end,
		}, { __index = nilOr(noop) })
		WG.fonts = { getFont = nilOr(font) }
		WG.FlowUI = {
			clampedOpacity = 1,
			Draw = {
				Element = function(left, bottom, right, top)
					boxes[#boxes + 1] = { left, bottom, right, top }
				end,
			},
		}
		local lists = 0
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			Game = { gameID = "game1" },
			BAR = {
				I18N = function(key, params)
					return language .. ":" .. key .. (params and params.player or "")
				end,
				Utilities = { Color = { ToString = nilOr("") } },
			},
			gl = setmetatable({
				CreateList = function(draw)
					draw()
					lists = lists + 1
					liveLists[lists] = true
					return lists
				end,
				DeleteList = function(list)
					if list then
						assert.is_true(liveLists[list])
						liveLists[list] = nil
					end
				end,
				CallList = function(list)
					assert.is_true(liveLists[list])
				end,
			}, { __index = nilOr(noop) }),
			Spring = {
				GetViewGeometry = function()
					return viewX, 1080
				end,
				GetMouseState = function()
					return 0, 0
				end,
				GetTeamColor = function()
					return 1, 1, 1
				end,
				GetTeamList = nilOr({ 0, 1, 2 }),
				GetPlayerList = function(teamID)
					return players[teamID] and not players[teamID].spec and { teamID } or {}
				end,
				GetPlayerInfo = function(playerID)
					local player = players[playerID]
					if player then
						return player.name, true, player.spec
					end
				end,
				GetTeamInfo = function(teamID)
					return teamID, leaders[teamID], false, aiTeams[teamID] or false
				end,
				IsGUIHidden = function()
					return hidden
				end,
				SendCommands = function(command)
					commands[command] = true
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_awards.lua")
		if config then
			widget:SetConfigData(config)
		end
		widget:Initialize()
	end

	local function ranking(teamID, score)
		return {
			{ teamID = teamID, score = score or 0 },
			{ teamID = -1, score = 0 },
			{ teamID = -1, score = 0 },
		}
	end

	local function awards()
		return {
			eco = ranking(-1),
			damageReceived = ranking(-1),
			sleep = ranking(-1),
			ecoKill = ranking(0, 10),
			fightKill = ranking(1, 10),
			efficiency = ranking(2, 1),
			traitor = ranking(0, 200000),
			goldenCow = ranking(1),
		}
	end

	local function draw()
		printed = {}
		widget:DrawScreen()
		return printed
	end

	local function shows(text)
		for _, print in ipairs(printed) do
			if print.text:find(text, 1, true) then
				return print
			end
		end
	end

	before_each(function()
		WG, hidden, viewX, printed, boxes, language = {}, false, 1920, {}, {}, "en"
		players = { [0] = { name = "Ann" }, [1] = { name = "Bob" }, [2] = { name = "Cid" } }
		leaders = { [0] = 0, [1] = 1, [2] = 2 }
		aiTeams = {}
	end)

	local function boxHeight()
		local box = boxes[#boxes]
		return box[4] - box[2]
	end

	it("moves the award texts along on a resize", function()
		load()
		widget:GadgetReceiveAwards(awards())
		draw()
		local before = shows("Bob").x
		viewX = 1280
		widget:ViewResize()
		draw()
		assert.are_not.equal(before, shows("Bob").x)
		assert.are.equal(3, #draw()) -- built once: only the three buttons are printed again
	end)

	it("follows a language change without growing or reopening", function()
		load()
		widget:GadgetReceiveAwards(awards())
		draw()
		local height = boxHeight()
		language = "fr"
		widget:LanguageChanged()
		draw()
		assert.is_truthy(shows("fr:ui.awards.traitor"))
		assert.are.equal(height, boxHeight())

		local closeX, closeY = boxes[#boxes][3] - 15, boxes[#boxes][4] - 15
		widget:MousePress(closeX, closeY, 1)
		assert.are.equal(0, #draw())
		widget:LanguageChanged()
		assert.are.equal(0, #draw())
	end)

	it("ignores clicks while the interface is hidden", function()
		load()
		widget:GadgetReceiveAwards(awards())
		draw()
		hidden = true
		for x = 0, 1920, 10 do
			for y = 0, 1080, 10 do
				widget:MousePress(x, y, 1)
			end
		end
		assert.is_nil(commands.quitforce)
		assert.is_true(#draw() > 0)
	end)

	it("knows players that were out before a reload", function()
		load()
		local config = widget:GetConfigData()
		widget:Shutdown()
		players[0].spec, leaders[0] = true, -1 -- resigned
		players[1].spec = true -- died: still the leader
		aiTeams[2], players[2], leaders[2] = true, nil, 1 -- an AI hosted by Bob

		WG.awards = awards()
		load(config)
		draw()
		assert.is_truthy(shows("Ann"))
		assert.is_truthy(shows("Bob"))

		config.gameID = "another game"
		WG.awards = awards()
		load(config)
		draw()
		assert.is_nil(shows("Ann"))
		assert.is_truthy(shows("Bob"))
		assert.is_truthy(shows("en:ui.awards.unknown"))
	end)

	it("deletes its lists on shutdown", function()
		load()
		widget:GadgetReceiveAwards(awards())
		draw()
		widget:Shutdown()
		assert.is_nil(next(liveLists))
	end)
end)

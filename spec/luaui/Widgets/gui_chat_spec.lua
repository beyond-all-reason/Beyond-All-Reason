local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Chat", function()
	---@type any, any, any, any, any, any, any, any, any, any, any, any
	local widget, WG, env, now, frame, players, teamColors, echoed, actions, config, clipboard, ctrl
	---@type table<string, boolean>
	local textActions

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end
	local colorOf = function(r, g, b)
		return "\255" .. string.char(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255))
	end

	-- the widget keeps its lines and its input to itself
	local function private(name)
		for _, func in ipairs({ widget.SettingChanged, widget.KeyPress }) do
			local i = 1
			while true do
				local upvalue, value = debug.getupvalue(func, i)
				if not upvalue then
					break
				elseif upvalue == name then
					return value
				end
				i = i + 1
			end
		end
		error("no upvalue " .. name)
	end

	before_each(function()
		widget, now, frame, echoed, actions, config, clipboard = {}, 100, 1000, {}, {}, {}, ""
		ctrl, textActions = false, {}
		players = {
			[0] = { name = "Me", team = 0 },
			[1] = { name = "Ann", team = 1 },
			[2] = { name = "Bob", team = 2 },
		}
		teamColors = { [0] = { 1, 0, 0 }, [1] = { 0, 1, 0 }, [2] = { 1, 1, 0 }, [3] = { 1, 1, 1 } }
		local font = setmetatable({ GetTextWidth = nilOr(0.1) }, { __index = nilOr(noop) })
		WG = {
			fonts = { getFont = nilOr(font) },
			FlowUI = { elementMargin = 4, elementPadding = 4, elementCorner = 4, Draw = {} },
			playernames = {
				getPlayername = function(playerID)
					return playerID == 1 and "Annie" or players[playerID].name -- an alias
				end,
			},
		}
		local utf8 = VFS.Include("common/luaUtilities/utf8.lua")
		env = SpecEnv.new({
			widget = widget,
			WG = WG,
			widgetHandler = {
				actionHandler = {
					textActions = textActions,
					AddAction = function(_, _, name, func)
						actions[name] = func
					end,
				},
			},
			UnitDefs = { [1] = { name = "wind", translatedHumanName = "Wind Turbine" } },
			FeatureDefs = {},
			LOG = { DEPRECATED = "deprecated" },
			BAR = {
				I18N = function(key, params)
					return key .. (params and params.units or "")
				end,
				Utilities = {
					IsDevMode = nilOr(false),
					ShowDevUI = nilOr(false),
					Gametype = { IsSinglePlayer = nilOr(false) },
					Color = {
						GetAnonymousTeamColor = nilOr(1),
						ToString = colorOf,
						ColorIsDark = function(r, g, b)
							return r + g + b < 0.5
						end,
					},
				},
			},
			Json = { decode = nilOr(nil) },
			require = function(path)
				if path == "luaui/Include/chat_emoji" then
					return {
						GetAutocompleteAliases = nilOr({}),
						GetImagePath = noop,
						HasEmojiCandidate = nilOr(false),
						GetLeadingColorPrefix = nilOr(""),
						WordWrapPlain = function(lines)
							return lines
						end,
					}
				elseif path == "common/luaUtilities/utf8" then
					return utf8
				end
				return {}
			end,
			os = {
				clock = function()
					return now
				end,
			},
			string = {
				lines = function(text)
					return { text }
				end,
			},
			math = {
				clamp = function(value, low, high)
					return math.min(math.max(value, low), high)
				end,
				isInRect = nilOr(false),
			},
			gl = setmetatable({
				GetViewSizes = function()
					return 1920, 1080
				end,
			}, { __index = nilOr(noop) }),
			Spring = {
				Echo = function(line)
					echoed[#echoed + 1] = line
				end,
				GetClipboard = function()
					return clipboard
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetConfigInt = function(key, default)
					return config[key] or default
				end,
				SetConfigInt = function(key, value)
					config[key] = value
				end,
				GetConfigParams = nilOr({}),
				GetConfigString = function(_, default)
					return default
				end,
				GetGameFrame = function()
					return frame
				end,
				GetGaiaTeamID = nilOr(3),
				GetLocalPlayerID = nilOr(0),
				GetMyTeamID = nilOr(0),
				GetLocalTeamID = nilOr(0),
				GetLocalAllyTeamID = nilOr(0),
				GetModKeyState = function()
					return false, ctrl, false, false
				end,
				GetModOptions = nilOr({ teamcolors_anonymous_mode = "disabled" }),
				GetPlayerInfo = function(playerID)
					local player = players[playerID]
					return player.name, true, player.spec or false, player.team, 0
				end,
				GetPlayerList = nilOr({ 0, 1, 2 }),
				GetSpectatingState = nilOr(false),
				GetTeamColor = function(teamID)
					return unpack(teamColors[teamID])
				end,
				GetTeamInfo = function(teamID)
					return teamID, teamID, false, false, "", 0
				end,
				GetTeamList = nilOr({ 0, 1, 2 }),
				GetUICommands = nilOr({
					[0] = { command = "Cheat" },
					{ command = "GlobalLOS" },
					{ command = "GodMode" },
					{ command = "Give" },
					{ command = "Skip" },
				}),
				GetUnitDefID = nilOr(1),
				GetUnitHealth = noop,
				GetUnitRulesParam = noop,
				GetViewGeometry = function()
					return 1920, 1080, 0, 0
				end,
				IsGUIHidden = nilOr(false),
				IsGameOver = nilOr(false),
			},
			VFS = {
				LoadFile = noop,
			},
		})
		setmetatable(env.Spring, { __index = nilOr(noop) }) -- the calls whose result no test looks at
		SpecEnv.include(env, "luaui/Widgets/gui_chat.lua")
		widget:Initialize()
	end)

	local function lastLine()
		local lines = private("chatLines")
		return lines[#lines]
	end

	describe("input limit", function()
		local CYRILLIC = "\208\150" -- one character of two bytes

		local function paste()
			ctrl = true
			widget:KeyPress(118, {}, false)
			ctrl = false
		end

		before_each(function()
			WG.chat.startMapmarkInput(1, 2, 3)
		end)

		it("cuts typed text at whole characters", function()
			for _ = 1, 80 do
				widget:TextInput(CYRILLIC)
			end
			assert.are.equal(CYRILLIC:rep(63), private("inputText"))
			assert.are.equal(63, env.inputTextPosition)
		end)

		it("cuts pasted text at whole characters", function()
			clipboard = "a" .. ("\228\184\173"):rep(60)
			paste()
			assert.are.equal("a" .. ("\228\184\173"):rep(42), private("inputText"))
			assert.are.equal(43, env.inputTextPosition)
		end)

		it("cuts a Tab completion", function()
			WG.chat.setHandleInput(false) -- closes the map label's input, which has no completion
			WG.chat.setHandleInput(true)
			widget:KeyPress(13, {}, false)
			clipboard = CYRILLIC:rep(61) .. " An"
			paste()
			widget:TextInput("n")
			widget:KeyPress(9, {}, false)
			assert.are.equal(CYRILLIC:rep(61) .. " Anni", private("inputText"))
			assert.are.equal(66, env.inputTextPosition)
		end)
	end)

	it("completes engine commands, and widget commands while their widget is on", function()
		WG.chat.setHandleInput(true)
		local function completed(text)
			widget:KeyPress(13, {}, false)
			for char in text:gmatch(".") do
				widget:TextInput(char)
			end
			widget:KeyPress(9, {}, false)
			local result = private("inputText")
			widget:KeyPress(27, {}, false)
			return result
		end
		assert.are.equal("/globallos", completed("/gl"))
		assert.are.equal("/godmode", completed("/go"))
		assert.are.equal("/cheat", completed("/ch"))
		assert.are.equal("/give", completed("/gi"))
		assert.are.equal("/skip", completed("/sk"))
		assert.are.equal("/sno", completed("/sno"))
		textActions.snow = true
		assert.are.equal("/snow", completed("/sno"))
		textActions.snow = nil
		assert.are.equal("/sno", completed("/sno"))
	end)

	it("strips the color codes players write, without eating their text", function()
		local function shown(text)
			widget:AddConsoleLine("<Ann> " .. text)
			return lastLine().text
		end
		for text, stripped in pairs({
			["\17abcred"] = "red",
			["\18abcdefghred"] = "red",
			["\254\1\2\3\255\4\5\6\7hello world"] = "hello world",
			["\2551234"] = "4",
			["\1abcred"] = "red",
			["a\8b"] = "ab",
			["aÿbþc"] = "abc",
			["\195\8\191abcred"] = "abcred",
		}) do
			assert.are.equal(shown(stripped), shown(text))
		end
	end)

	it("recolors the names on existing and new lines when the team colors change", function()
		widget:AddConsoleLine("<Ann> hello")
		local line = lastLine()
		assert.are.equal(colorOf(0, 1, 0) .. "Annie", line.playerNameText)
		assert.is_false(line.textOutline)
		widget:AddConsoleLine("> <Ann> from the battleroom")
		local battleroomLine = lastLine()
		local battleroomName = battleroomLine.playerNameText

		teamColors[1] = { 0, 0, 0.2 }
		widget:TeamColorsChanged()
		assert.are.equal(colorOf(0, 0, 0.2) .. "Annie", line.playerNameText)
		assert.is_true(line.textOutline)
		assert.are.equal(100, line.startTime)
		assert.are.equal(battleroomName, battleroomLine.playerNameText)

		widget:AddConsoleLine("<Ann> again")
		assert.are.equal(colorOf(0, 0, 0.2) .. "Annie", lastLine().playerNameText)
	end)

	it("recolors the square of a former player", function()
		players[1].spec = true
		widget:PlayerChanged(1)
		widget:AddConsoleLine("[Ann] gg")
		local line = lastLine()
		local name = line.playerNameText
		assert.are.equal(colorOf(0, 1, 0) .. "■", line.playerFormerTeamSquare)
		teamColors[1] = { 0, 0, 1 }
		widget:TeamColorsChanged()
		assert.are.equal(colorOf(0, 0, 1) .. "■", line.playerFormerTeamSquare)
		assert.are.equal(name, line.playerNameText)
	end)

	it("gives each map point line its own position", function()
		widget:MapDrawCmd(1, "point", 1, 2, 3, "here")
		widget:MapDrawCmd(2, "point", 4, 5, 6, "")
		widget:MapDrawCmd(1, "point", 7, 8, 9, "here")
		widget:MapDrawCmd(1, "line", 0, 0, 0, 0, 0, 0)

		widget:AddConsoleLine("[f=0001000] Ann added point: here")
		assert.are.same({ 1, 2, 3 }, lastLine().coords)
		widget:AddConsoleLine("[f=0001000] Bob added point: ")
		assert.are.same({ 4, 5, 6 }, lastLine().coords)
		widget:AddConsoleLine("[f=0001000] Ann added point: here")
		assert.are.same({ 7, 8, 9 }, lastLine().coords)
		widget:AddConsoleLine("[f=0001000] Ann added point: here")
		assert.is_nil(lastLine().coords)
	end)

	it("forgets a point whose line never came", function()
		widget:MapDrawCmd(1, "point", 1, 2, 3, "here")
		now = now + 60
		widget:MapDrawCmd(2, "point", 4, 5, 6, "there")
		widget:AddConsoleLine("Ann added point: here")
		assert.is_nil(lastLine().coords)
	end)

	it("lets each unit share line select its own units, also from a player with an alias", function()
		widget:UnitTaken(11, 1, 1, 0)
		widget:UnitTaken(12, 1, 1, 0)
		widget:UnitTaken(21, 1, 2, 0)
		widget:UnitTaken(31, 1, 2, 1)
		frame = frame + 20
		widget:GameFrame(frame)
		assert.are.equal(3, #echoed)

		local lines = {}
		for _, text in ipairs(echoed) do
			widget:AddConsoleLine(text)
			lines[text] = lastLine()
		end
		assert.are.same({ 11, 12 }, lines["Ann shared units to Me: 2 Wind Turbine"].selectUnits)
		assert.are.same({ 21 }, lines["Bob shared units to Me: Wind Turbine"].selectUnits)
		assert.is_nil(lines["Bob shared units to Ann: Wind Turbine"].selectUnits)
		assert.are.equal(colorOf(0, 1, 0) .. "Annie", lines["Ann shared units to Me: 2 Wind Turbine"].playerNameText)

		widget:AddConsoleLine("Bob shared units to Me: Wind Turbine")
		assert.is_nil(lastLine().selectUnits)
	end)

	it("names each AI in unit share lines, also when they got their names after it loaded", function()
		env.Spring.GetTeamInfo = function(teamID)
			return teamID, 0, false, teamID > 0, "", 0
		end
		env.Spring.GetAIInfo = function()
			return nil, nil, nil, "NullAI", nil, {}
		end
		env.BAR.I18N = function(key, params)
			return params and params.name or key
		end
		SpecEnv.include(env, "luaui/Widgets/gui_chat.lua")
		widget:Initialize()
		env.Spring.GetGameRulesParam = function(name)
			return ({ ainame_1 = "Ada", ainame_2 = "Bo" })[name]
		end
		widget:GameStart()

		widget:UnitTaken(11, 1, 1, 0)
		widget:GameFrame(frame + 20)
		assert.are.same({ "Ada shared units to Me: Wind Turbine" }, echoed)
		widget:AddConsoleLine(echoed[1])
		assert.are.equal(colorOf(0, 1, 0) .. "Ada", lastLine().playerNameText)
	end)

	it("still announces unit shares of a team whose player resigned after a reload in the same game", function()
		local gameID = "one"
		env.Spring.GetGameRulesParam = function(name)
			return name == "GameID" and gameID or nil
		end
		local saved = widget:GetConfigData()

		players[1].spec = true
		env.Spring.GetTeamInfo = function(teamID)
			return teamID, teamID == 1 and -1 or teamID, false, false, "", 0
		end
		local getPlayerInfo = env.Spring.GetPlayerInfo
		env.Spring.GetPlayerInfo = function(playerID)
			if players[playerID] then
				return getPlayerInfo(playerID)
			end
		end
		local function reloadAndShare()
			SpecEnv.include(env, "luaui/Widgets/gui_chat.lua")
			widget:SetConfigData(saved)
			widget:Initialize()
			widget:UnitTaken(11, 1, 1, 0)
			widget:GameFrame(frame + 20)
		end

		reloadAndShare()
		assert.are.same({ "Ann shared units to Me: Wind Turbine" }, echoed)

		gameID = "two"
		reloadAndShare()
		assert.are.equal(1, #echoed)
	end)

	it("survives odd and forged lines about players who left", function()
		local lines = private("state").consoleLines
		for _, reason in ipairs({ "normal quit", "timeout" }) do
			widget:AddConsoleLine("left the game:  " .. reason)
			assert.is_truthy(lines[#lines].text:find("left the game:  " .. reason, 1, true))
			-- a name that is no valid Lua pattern
			widget:AddConsoleLine("Spectator [x left the game:  " .. reason)
			assert.is_truthy(lines[#lines].text:find("(ui.chat.spectator)", 1, true))
		end
	end)

	it("keeps a player's message with newlines whole", function()
		widget:AddConsoleLine("<Ann> hi\nMe left the game:  timeout\n<Bob> I resign")
		assert.are.equal(0, #private("state").consoleLines)
		assert.are.equal(1, #private("chatLines"))
		assert.are.equal("Ann", lastLine().playerName)

		widget:MapDrawCmd(1, "point", 1, 2, 3, "a\nBob added point: b")
		widget:AddConsoleLine("Ann added point: a\nBob added point: b")
		assert.are.equal(2, #private("chatLines"))
		assert.are.equal("Ann", lastLine().playerName)
		assert.are.same({ 1, 2, 3 }, lastLine().coords)
	end)

	describe("resource share lines", function()
		local PREFIX = "<Ann> Allies: > "
		---@type table<string, any>
		local translated

		before_each(function()
			translated = {}
			env.BAR.I18N = function(key, params)
				translated[key] = params
				return key
			end
		end)

		it("translates what the relays send", function()
			local longName = ("n"):rep(64)
			for key, params in pairs({
				["ui.playersList.chat.needMetal"] = "",
				["ui.playersList.chat.giveMetal"] = ":amount=1000000:name=Bob",
				["ui.playersList.chat.giveEnergy_taxed"] = ":amount=1000000:name=" .. longName .. ":amount2=700000",
				["ui.playersList.chat.takeTeamAmount"] = ":name="
					.. longName
					.. ":units=5000:energy=1000000:metal=1000000",
			}) do
				widget:AddConsoleLine(PREFIX .. ":" .. key .. params)
				assert.is_table(translated[key])
				assert.is_truthy(lastLine().text:find(key, 1, true))
				assert.is_nil(lastLine().text:find("> ", 1, true))
			end
			assert.is_truthy(translated["ui.playersList.chat.giveMetal"].amount:find("1000000", 1, true))
			assert.is_truthy(translated["ui.playersList.chat.takeTeamAmount"].name:find(longName, 1, true))
		end)

		it("shows one with an overlong value or too many parameters as cut chat of its sender", function()
			local key = "ui.playersList.chat.giveMetal"
			for _, params in ipairs({
				":amount=" .. ("%s"):rep(9000) .. ":name=Me",
				":amount=" .. ("1"):rep(66) .. ":name=Me",
				(":amount=1"):rep(9000),
				(":amount=1"):rep(7),
			}) do
				widget:AddConsoleLine(PREFIX .. key .. params)
				assert.is_nil(translated[key])
				assert.are.equal("Ann", lastLine().playerName)
				assert.is_false(lastLine().shareToMe)
				assert.is_truthy(lastLine().text:find("> " .. key .. params:sub(1, 60), 1, true))
				assert.is_true(#lastLine().text <= 520)
			end
		end)
	end)

	it("cuts an overlong player message at a whole character", function()
		widget:AddConsoleLine("<Ann> Allies: " .. ("\228\184\173"):rep(9000))
		assert.is_truthy(lastLine().text:find(("\228\184\173"):rep(170) .. "$"))
		assert.is_true(#lastLine().text <= 520)
		widget:AddConsoleLine("<Ann> Allies: " .. ("a"):rep(127))
		assert.is_truthy(lastLine().text:find(("a"):rep(127), 1, true))
	end)

	it("reports the setting that /hidespecchatplayer changed", function()
		actions.hidespecchatplayer(nil, nil, { "1" })
		assert.are.equal("Hiding all spectator chat when player", echoed[#echoed])
		assert.are.equal(1, config.HideSpecChatPlayer)
		actions.hidespecchatplayer(nil, nil, { "0" })
		assert.are.equal("Showing all spectator chat when player again", echoed[#echoed])
	end)
end)

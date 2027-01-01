local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TEAM_COLORS = { [0] = { 0, 0, 1 }, { 0, 1, 0 }, { 1, 1, 0 }, { 1, 1, 1 } }
local ANONYMOUS = { 1, 0, 0 }

describe("Player list", function()
	---@type any, any, any, any, any, any, any, any, any, any
	local widget, players, my, anonymous, hidden, frame, now, printed, textures, cameraTargets

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end
	local function anything(fields)
		return setmetatable(fields or {}, { __index = nilOr(noop) })
	end

	-- one player, one team and one allyteam per ID; the gaia team comes last
	local function load(playerCount)
		widget, players, my, anonymous = {}, {}, { spec = false, team = 0 }, anonymous or "disabled"
		hidden, frame, now, printed, textures, cameraTargets = false, 0, 100, {}, {}, {}
		for i = 0, playerCount - 1 do
			players[i] = { name = "player" .. i, team = i }
		end
		local gaia = playerCount
		local font = anything({
			GetTextWidth = nilOr(5),
			Print = function(_, text)
				printed[#printed + 1] = text
			end,
		})
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { AddAction = noop },
			LUAUI_DIRNAME = "LuaUI/",
			UnitDefNames = {},
			GL = {},
			WG = {
				fonts = { getFont = nilOr(font) },
				FlowUI = {
					elementPadding = 4,
					elementCorner = 4,
					Draw = { RectRound = noop, Element = noop, SelectHighlight = noop },
				},
			},
			BAR = {
				I18N = function(key)
					return key
				end,
				Utilities = {
					GetTeamRealResources = function()
						return 500, 1000, 0, 10
					end,
					Color = {
						ToString = nilOr(""),
						ToIntArray = function(r, g, b)
							return r, g, b
						end,
						ColorIsDark = nilOr(false),
					},
					Gametype = { IsSinglePlayer = nilOr(false), IsPvE = nilOr(false) },
				},
			},
			os = {
				clock = function()
					return now
				end,
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
				clamp = function(value, low, high)
					return math.max(low, math.min(high, value))
				end,
			},
			gl = anything({
				CreateTexture = nilOr("texture"),
				DeleteTexture = noop,
				CreateList = function(draw)
					draw()
					return 1
				end,
				DeleteList = noop,
				Texture = function(name)
					textures[name] = true
				end,
				R2tHelper = {
					BlendTexRect = noop,
					RenderToTexture = function(_, draw)
						draw()
					end,
				},
			}),
			Spring = {
				GetGameRulesParam = noop,
				GetMapDrawMode = noop,
				SendCommands = noop,
				SetMouseCursor = noop,
				GetGameFrame = function()
					return frame
				end,
				GetGameSeconds = function()
					return frame / 30
				end,
				GetMouseState = function()
					return 0, 0
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				CanSpectateAllTeams = function()
					return my.spec
				end,
				GetSpectatingState = function()
					return my.spec, my.spec, my.spec
				end,
				GetModOptions = nilOr({ teamcolors_anonymous_mode = anonymous, fixedallies = true }),
				GetConfigInt = function(_, default)
					return default
				end,
				GetConfigFloat = nilOr(1),
				GetLocalPlayerID = nilOr(0),
				GetLocalTeamID = function()
					return my.team
				end,
				GetLocalAllyTeamID = function()
					return my.team
				end,
				GetGaiaTeamID = nilOr(gaia),
				GetTeamList = function(allyTeamID)
					if allyTeamID then
						return { allyTeamID }
					end
					local list = {}
					for i = 0, gaia do
						list[i + 1] = i
					end
					return list
				end,
				GetAllyTeamList = function()
					local list = {}
					for i = 0, gaia do
						list[i + 1] = i
					end
					return list
				end,
				GetTeamInfo = function(teamID)
					local player = players[teamID]
					return teamID, teamID, player ~= nil and player.spec == true, false, "", teamID, 1
				end,
				GetPlayerList = function(teamID)
					local list = {}
					for i = 0, gaia - 1 do
						local spec = players[i].spec == true
						if type(teamID) ~= "number" or (teamID == -1 and spec) or (teamID == i and not spec) then
							list[#list + 1] = i
						end
					end
					return list
				end,
				GetPlayerInfo = function(playerID)
					local player = players[playerID]
					if player then
						local spec = player.spec == true
						return player.name, true, spec, player.team, player.team, 0, 0, "", 1, false, {}, false
					end
				end,
				GetTeamColor = function(teamID)
					return unpack(TEAM_COLORS[teamID] or { 0, 0, 0 })
				end,
				GetTeamResources = function()
					return 500, 1000, 0, 10, 0, 1
				end,
				GetTeamRulesParam = nilOr(1),
				GetTeamUnitCount = nilOr(1),
				AreTeamsAllied = nilOr(false),
				IsGUIHidden = function()
					return hidden
				end,
				GetModKeyState = function()
					return false, false, false, false
				end,
				SetCameraTarget = function(x, y, z)
					cameraTargets[#cameraTargets + 1] = { x, y, z }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_advplayerslist.lua")
		widget:Initialize()
	end

	local function draw()
		for _ = 1, 3 do
			now = now + 1
			widget:ViewResize() -- redraws all of it
			widget:Update(1)
			printed, textures = {}, {}
			widget:DrawScreen()
		end
	end

	local function startGame()
		draw()
		frame = 1
		widget:GameFrame(1)
		draw()
	end

	local function becomeSpectator(playerID)
		players[playerID].spec = true
		if playerID == 0 then
			my.spec = true
		end
		widget:PlayerChanged(playerID)
	end

	local function isPrinted(text)
		for _, line in ipairs(printed) do
			if line:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	local function click(x, y)
		now = now + 10 -- no double clicks
		return widget:MousePress(x, y, 1)
	end

	-- clicks up the middle of the panel until the list opens or closes
	local function clickToggles()
		local wasOpen = widget:GetConfigData().enemyListShow
		for y = 0, 400 do
			click(1800, y)
			if widget:GetConfigData().enemyListShow ~= wasOpen then
				draw()
				return true
			end
		end
		return false
	end

	before_each(function()
		anonymous = nil
	end)

	it("collapses and reopens the list from the leaderboard label", function()
		load(4)
		startGame()
		assert.is_true(isPrinted("ui.playersList.enemies"))
		widget:RankingEvent({ 2, 1, 0, 3 })
		draw()
		assert.is_true(isPrinted("ui.playersList.leaderboard"))
		assert.is_true(clickToggles())
		assert.is_true(isPrinted("ui.playersList.enemies"))
		assert.is_false(isPrinted("player2"))
		assert.is_true(clickToggles())
		assert.is_true(isPrinted("player2"))
	end)

	it("has no invisible label to click once the local allyteam is dead", function()
		load(4)
		startGame()
		becomeSpectator(0)
		draw()
		assert.is_false(isPrinted("ui.playersList.enemies"))
		assert.is_false(clickToggles())
	end)

	it("can reopen a ranked list that was collapsed after the local allyteam died", function()
		load(4)
		startGame()
		becomeSpectator(0)
		widget:RankingEvent({ 2, 1, 3, 0 })
		draw()
		assert.is_true(clickToggles())
		assert.is_false(isPrinted("player2"))
		assert.is_true(clickToggles())
		assert.is_true(isPrinted("ui.playersList.leaderboard"))
	end)

	it("shows resource bars to a lone player who starts spectating", function()
		load(4)
		startGame()
		local bar = ":lc:LuaUI/Images/advplayerslist/resbar.png"
		assert.is_nil(textures[bar])
		becomeSpectator(0)
		draw()
		assert.is_true(textures[bar])
	end)

	it("keeps a ping's arrow when the players are read again", function()
		load(4)
		startGame()
		becomeSpectator(0)
		draw()
		widget:MapDrawCmd(2, "point", 10, 20, 30)
		widget:PlayerAdded(3)
		draw()
		local function clickArrows()
			for y = 0, 400, 2 do
				for x = 1500, 1900, 4 do
					click(x, y)
					if cameraTargets[1] then
						return
					end
				end
			end
		end
		clickArrows()
		assert.are.same({ { 10, 20, 30 } }, cameraTargets)
		cameraTargets = {}
		now = now + 100
		draw()
		clickArrows()
		assert.are.same({}, cameraTargets)
	end)

	it("ignores clicks while the interface is hidden", function()
		load(4)
		startGame()
		hidden = true
		assert.is_false(clickToggles())
		hidden = false
		assert.is_true(clickToggles())
	end)

	it("gives ex-players their team color once the local player spectates in anonymous mode", function()
		anonymous = "allred"
		load(4)
		startGame()
		becomeSpectator(2)
		local function stored(playerID)
			local color = widget:GetConfigData().originalColourNames[playerID]
			return { color[1], color[2], color[3] }
		end
		assert.are.same(ANONYMOUS, stored(1))
		assert.are.same(ANONYMOUS, stored(2))
		becomeSpectator(0)
		for playerID = 0, 3 do
			assert.are.same(TEAM_COLORS[playerID], stored(playerID))
		end
	end)

	it("follows changed team colors", function()
		load(4)
		startGame()
		becomeSpectator(2)
		local old = TEAM_COLORS[2]
		TEAM_COLORS[2] = { 0, 1, 1 }
		widget:TeamColorsChanged()
		TEAM_COLORS[2] = old
		assert.are.same({ 0, 1, 1, 2 }, widget:GetConfigData().originalColourNames[2])
	end)
end)

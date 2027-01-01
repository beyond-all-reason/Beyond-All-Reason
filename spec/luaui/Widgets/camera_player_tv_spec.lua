local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Player-TV", function()
	---@type any, any, any, any, any, any
	local widget, WG, state, clock, tracked, blur
	---@type any, any, any, any, any, any
	local lists, nextList, compiling, inTexture, screenText, textureDraws

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	-- players: that many humans on teams 0, 1, ...; an extra AI team follows them
	local function load(players, overrides)
		state = { spec = true, team = 0, hidden = false, random = 0, locked = nil, frame = 1000 }
		for key, value in pairs(overrides or {}) do
			state[key] = value
		end
		widget, clock, tracked, blur = {}, 1000, {}, {}
		lists, nextList, compiling, screenText, textureDraws = {}, 0, nil, {}, 0

		local playerIDs, teamIDs = {}, {}
		for i = 1, players do
			playerIDs[i] = i - 1
			teamIDs[i] = i - 1
		end
		teamIDs[players + 1] = players

		local font = setmetatable({
			GetTextWidth = nilOr(5),
			Print = function(_, text)
				local target = compiling or (inTexture and {} or screenText)
				target[#target + 1] = text
			end,
		}, { __index = nilOr(noop) })
		WG = {
			fonts = { getFont = nilOr(font) },
			FlowUI = {
				elementPadding = 4,
				elementCorner = 4,
				Draw = { RectRound = noop },
				guishaderRemoveDlist = function(list, name)
					blur[name] = nil
					if list then
						lists[list] = nil
					end
				end,
			},
			guishader = {
				InsertDlist = function(list, name)
					blur[name] = list
				end,
				RemoveDlist = function(name)
					blur[name] = nil
				end,
				DeleteDlist = noop,
			},
			advplayerlist_api = { GetPosition = nilOr({ 100, 1000, 0, 1400, 1 }) },
			lockcamera = {
				GetPlayerID = function()
					return state.locked
				end,
				SetPlayerID = function(playerID)
					if playerID == state.locked then
						playerID = nil
					end
					state.locked = playerID
					tracked[#tracked + 1] = playerID or "none"
				end,
				SetLosMode = noop,
			},
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveWidget = noop, AddAction = noop, RemoveAction = noop },
			WG = WG,
			BAR = {
				I18N = function(key)
					return key
				end,
				Utilities = {
					Color = {
						ColorIsDark = nilOr(false),
						GetAnonymousTeamColor = function()
							return 1, 0, 0
						end,
					},
				},
			},
			GL = {},
			os = {
				clock = function()
					return clock
				end,
			},
			math = {
				random = function(low)
					return low or state.random
				end,
				clamp = function(value, low, high)
					return math.min(math.max(value, low), high)
				end,
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
			},
			gl = setmetatable({
				CreateList = function(draw)
					local outer = compiling
					nextList = nextList + 1
					compiling = {}
					lists[nextList] = compiling
					draw()
					compiling = outer
					return nextList
				end,
				DeleteList = function(list)
					lists[list] = nil
				end,
				CallList = function(list)
					if not inTexture then
						for _, text in ipairs(lists[list]) do
							screenText[#screenText + 1] = text
						end
					end
				end,
				CreateTexture = nilOr("tex"),
				R2tHelper = {
					RenderToTexture = function(_, draw)
						textureDraws = textureDraws + 1
						inTexture = true
						draw()
						inTexture = false
					end,
					BlendTexRect = noop,
				},
			}, { __index = nilOr(noop) }),
			Spring = {
				GetGameFrame = function()
					return state.frame
				end,
				GetLocalTeamID = function()
					return state.team
				end,
				GetMouseState = function()
					return -1, -1
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				CanSpectateAllTeams = function()
					return state.spec and not state.restricted
				end,
				GetSpectatingState = function()
					return state.spec, state.spec
				end,
				GetMyAllyTeamID = nilOr(0),
				GetPlayerList = function()
					return { unpack(playerIDs) }
				end,
				GetTeamList = nilOr(teamIDs),
				GetTeamInfo = function(teamID)
					return teamID, teamID, false, teamID == players
				end,
				GetAIInfo = function()
					return 1, "AI", 0, "AI"
				end,
				GetGameRulesParam = noop,
				GetTeamColor = function()
					return 1, 1, 1, 1
				end,
				GetPlayerInfo = function(playerID)
					return "player" .. playerID,
						true,
						false,
						playerID,
						state.restricted and playerID % 2 or 0,
						0,
						0,
						"",
						0,
						false,
						{
							skill = tostring(50 - playerID),
						}
				end,
				GetModOptions = nilOr({ teamcolors_anonymous_mode = "disabled" }),
				GetConfigInt = nilOr(0),
				GetConfigFloat = nilOr(1),
				GetMapDrawMode = nilOr("normal"),
				SendCommands = noop,
				SetMouseCursor = noop,
				IsGUIHidden = function()
					return state.hidden
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/camera_player_tv.lua")
		widget:Initialize()
	end

	local function frame()
		screenText = {}
		widget:Update(0.1)
		widget:DrawScreen()
	end

	-- the TV button is the rightmost one
	local function clickTvButton()
		return widget:MousePress(1399, 110, 1)
	end

	local function countLists()
		local count = 0
		for _ in pairs(lists) do
			count = count + 1
		end
		return count
	end

	it("counts the seconds down without drawing the panel again", function()
		load(4)
		frame()
		clickTvButton()
		frame()
		frame()
		local draws = textureDraws
		clock = clock + 0.5
		frame()
		assert.are.equal(39, screenText[1])
		clock = clock + 10
		frame()
		assert.are.equal(29, screenText[1])
		assert.are.equal(draws, textureDraws)
	end)

	it("takes no clicks while the interface is hidden", function()
		load(4, { hidden = true })
		frame()
		assert.is_nil(clickTvButton())
		assert.are.same({}, tracked)
		state.hidden = false
		assert.is_true(clickTvButton())
		assert.are.equal(1, #tracked)
	end)

	it("only picks players there are", function()
		for players = 1, 8 do
			for _, random in ipairs({ 0, 0.5, 0.999 }) do
				load(players, { random = random })
				frame()
				clickTvButton()
				assert.are.equal(1, #tracked, players .. " players, random " .. random)
				assert.is_true(tracked[1] < players)
			end
		end
	end)

	it("only follows allies when spectator vision is restricted", function()
		for _, random in ipairs({ 0, 0.5, 0.999 }) do
			load(4, { restricted = true, random = random })
			frame()
			clickTvButton()
			assert.are.equal(1, #tracked)
			assert.is_true(tracked[1] == 0 or tracked[1] == 2)
		end
	end)

	it("lets a player cancel the camera they follow", function()
		load(3, { spec = false })
		frame()
		assert.is_nil(clickTvButton())
		assert.is_nil(blur.playertv)

		state.locked = 1
		frame()
		assert.is_not_nil(blur.playertv)
		assert.is_true(clickTvButton())
		assert.is_nil(state.locked)
		frame()
		assert.is_nil(blur.playertv)
		assert.is_nil(clickTvButton())
	end)

	it("drops the cancel button when the lock ends elsewhere", function()
		load(3, { spec = false, locked = 1 })
		frame()
		assert.is_not_nil(blur.playertv)
		state.locked = nil
		frame()
		assert.is_nil(blur.playertv)
		assert.is_nil(clickTvButton())
		assert.are.same({}, tracked)
	end)

	it("follows its next pick whatever happened to the lock", function()
		for players = 1, 2 do
			for _, locked in ipairs({ false, players - 1 }) do
				load(players)
				frame()
				clickTvButton()
				state.locked = locked or nil -- dropped, or already on the player the next switch picks
				clock, state.frame = clock + 41, 1100
				frame()
				assert.are.equal(players - 1, state.locked)
			end
		end
	end)

	it("draws the panel again when the name option changes", function()
		load(3)
		frame()
		frame()
		local draws = textureDraws
		WG.playertv.SetAlwaysDisplayName(false)
		frame()
		assert.are.equal(draws + 1, textureDraws)
	end)

	it("leaves no display list behind", function()
		load(2, { team = 2 }) -- the AI's team: the panel has no TV or camera button
		frame()
		frame()
		local before = countLists()
		for _ = 1, 5 do
			widget:ViewResize()
			frame()
			frame()
		end
		assert.are.equal(before, countLists())
	end)
end)

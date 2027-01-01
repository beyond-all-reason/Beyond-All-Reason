local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Top Bar", function()
	---@type any, any, any, any, any, any, any
	local widget, WG, state, clock, tooltips, notifications, messages
	---@type any, any, any, any, any
	local knobs, listText, drawnText, compiling, listCount

	local noop = function() end
	local BANNER = "   ui.topbar.resources.wastingMetal   "

	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load(overrides)
		state = {
			spec = false,
			team = 0,
			frame = 1000,
			mmLevel = { [0] = 0.75, [1] = 0.4 },
			metal = 100,
			teams = { 0 },
		}
		for key, value in pairs(overrides or {}) do
			state[key] = value
		end
		widget, clock, tooltips, notifications, messages = {}, 100, {}, {}, {}
		knobs, listText, drawnText, listCount, compiling = 0, {}, {}, 0, nil

		local font = setmetatable({
			GetTextWidth = nilOr(1),
			Print = function(_, text)
				if compiling then
					listText[compiling] = text
				end
			end,
		}, { __index = nilOr(noop) })
		local Draw = setmetatable({
			SliderKnob = function()
				knobs = knobs + 1
			end,
		}, { __index = nilOr(noop) })
		WG = {
			fonts = { getFont = nilOr(font) },
			FlowUI = { elementMargin = 4, elementPadding = 4, Draw = Draw },
			tooltip = {
				AddTooltip = function(name, area)
					tooltips[name] = area
				end,
				RemoveTooltip = function(name)
					tooltips[name] = nil
				end,
			},
			notifications = {
				queueNotification = function(name)
					notifications[#notifications + 1] = name
				end,
			},
			resource_spot_finder = state.finder,
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { ModalAllows = nilOr(true) },
			WG = WG,
			BAR = {
				I18N = function(key)
					return key
				end,
				Lava = { isLavaMap = false },
				Utilities = {
					GetTeamRealResources = function(_, res)
						return res == "metal" and state.metal or 500, 1000, 5, 5, 5, 0.9, 0, 0
					end,
					IsPvETeam = function()
						return false
					end,
				},
			},
			UnitDefs = {},
			Game = { spawnWarpInFrame = 90, windMin = 5, windMax = 15, gameSpeed = 30 },
			GL = {},
			os = {
				clock = function()
					return clock
				end,
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
			},
			gl = setmetatable({
				GetViewSizes = function()
					return 1920, 1080
				end,
				CreateList = function(draw, ...)
					listCount = listCount + 1
					local outer = compiling
					compiling = listCount
					draw(...)
					compiling = outer
					return listCount
				end,
				CallList = function(list)
					if not compiling and listText[list] then
						drawnText[listText[list]] = true
					end
				end,
				CreateTexture = nilOr("tex"),
				R2tHelper = {
					RenderToTexture = function(_, draw)
						draw()
					end,
				},
			}, { __index = nilOr(noop) }),
			Spring = {
				GetGameFrame = function()
					return state.frame
				end,
				GetTeamRulesParam = function(team, name)
					return name == "mmLevel" and state.mmLevel[team] or nil
				end,
				GetTeamList = function()
					return state.teams
				end,
				GetLocalAllyTeamID = nilOr(0),
				GetLocalTeamID = function()
					return state.team
				end,
				GetSpectatingState = function()
					return state.spec, state.spec
				end,
				GetTeamResources = function(_, res)
					return res == "metal" and state.metal or 500, 1000, 5, 5, 5, 0.9, 0, 0
				end,
				GetGaiaTeamID = nilOr(9),
				GetMouseState = function()
					return 0, 0
				end,
				GetWind = function()
					return 0, 0, 0, 10
				end,
				GetGameSpeed = function()
					return 1, 1, false
				end,
				GetTidal = nilOr(20),
				GetGroundExtremes = function()
					return 0, 0, -100
				end,
				GetModOptions = nilOr({ debugcommands = "" }),
				GetConfigFloat = nilOr(1),
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetTeamInfo = noop,
				SendCommands = noop,
				SetMouseCursor = noop,
				IsGUIHidden = function()
					return state.guiHidden == true
				end,
				PlaySoundFile = noop,
				SetShareLevel = noop,
				SendLuaRulesMsg = function(msg)
					messages[#messages + 1] = msg
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_top_bar.lua")
		widget:Initialize()
	end

	local function run(seconds)
		for _ = 1, math.ceil(seconds / 0.1) do
			clock = clock + 0.1
			widget:Update(0.1)
			drawnText = {}
			widget:DrawScreen()
		end
	end

	-- a rebuild of a bar draws its knobs again
	local function knobsDrawnIn(seconds)
		knobs = 0
		run(seconds)
		return knobs
	end

	local function becomeSpectator()
		state.spec = true
		state.frame = state.frame + 1
		widget:GameFrame(state.frame)
		widget:PlayerChanged(0)
	end

	local function center(area)
		return (area[1] + area[3]) / 2, (area[2] + area[4]) / 2
	end

	-- the conversion level its slider shows, by where its tooltip sits between the share tooltip's ends
	local function shownConversion()
		local knob, from, to =
			center(tooltips.energy_metalmaker_slider), tooltips.energy_share_slider[1], tooltips.energy_share_slider2[3]
		return math.floor((knob - from) / (to - from) * 100 + 0.5)
	end

	it("drops the wasting banner when the player becomes a spectator", function()
		load({ metal = 1000, teams = { 0, 1 } })
		run(2)
		assert.is_true(drawnText[BANNER])
		becomeSpectator()
		run(0.5)
		assert.is_nil(drawnText[BANNER])
	end)

	it("shows the watched team's conversion level after a drag", function()
		load({ teams = { 0, 1 } })
		run(0.2)
		assert.are.equal(75, shownConversion())
		local x, y = center(tooltips.energy_metalmaker_slider)
		assert.is_true(widget:MousePress(x, y, 1))
		widget:MouseMove(x - 100, y)
		widget:MouseRelease(x - 100, y, 1)
		local dragged = tonumber(messages[#messages]:sub(2))
		run(0.5) -- not answered yet: the knob stays where it was put
		assert.are.equal(dragged, shownConversion())
		state.mmLevel[0] = dragged / 100
		run(0.5)
		assert.are.equal(dragged, shownConversion())
		state.mmLevel[0] = 0.5 -- a partner on the same team moves it
		run(0.5)
		assert.are.equal(50, shownConversion())
		state.team = 1
		becomeSpectator()
		run(0.2)
		assert.are.equal(40, shownConversion())
	end)

	it("gives up on a conversion level the game never reports", function()
		load({ teams = { 0, 1 } })
		run(0.2)
		local x, y = center(tooltips.energy_metalmaker_slider)
		widget:MousePress(x, y, 1)
		widget:MouseRelease(x - 100, y, 1)
		run(4)
		assert.are.equal(75, shownConversion())
	end)

	it("gives a lone player no share sliders, and brings them for a spectator without rebuilding", function()
		load()
		run(0.5)
		assert.are.equal(0, knobsDrawnIn(1))
		becomeSpectator()
		assert.is_truthy(tooltips.metal_share_slider[2])
		run(0.5)
		assert.are.equal(0, knobsDrawnIn(1))
	end)

	it("takes no slider drags and shows no bar tooltips while the bars are hidden", function()
		load({ teams = { 0, 1 } })
		run(0.2)
		local x, y = center(tooltips.energy_metalmaker_slider)
		WG.topbar.setResourceBarsVisible(false)
		run(0.2)
		assert.is_nil(tooltips.energy_metalmaker_slider)
		assert.is_nil(tooltips.metal_storage)
		widget:MousePress(x, y, 1)
		widget:MouseRelease(x - 50, y, 1)
		assert.are.equal(0, #messages)
		WG.topbar.setResourceBarsVisible(true)
		assert.is_truthy(tooltips.energy_metalmaker_slider)
		assert.is_truthy(tooltips.metal_storage)
	end)

	it("takes no slider drags while the interface is hidden", function()
		load({ teams = { 0, 1 } })
		run(0.2)
		local x, y = center(tooltips.energy_metalmaker_slider)
		state.guiHidden = true
		assert.is_falsy(widget:MousePress(x, y, 1))
		widget:MouseRelease(x - 50, y, 1)
		assert.are.equal(0, #messages)
	end)

	it("keeps wasting metal quiet on a metal map only", function()
		load({ metal = 1000, teams = { 0, 1 }, finder = { allMetalSpots = false, isMetalMap = true } })
		run(2)
		assert.are.equal(0, #notifications)
		load({ metal = 1000, teams = { 0, 1 }, finder = { allMetalSpots = { {}, {}, {} }, isMetalMap = false } })
		run(2)
		assert.are.equal("WholeTeamWastingMetal", notifications[1])
	end)

	it("leaves no tooltip behind", function()
		load({ teams = { 0, 1 } })
		run(0.2)
		assert.is_truthy(tooltips.tidal)
		widget:Shutdown()
		assert.is_nil(next(tooltips))
	end)
end)

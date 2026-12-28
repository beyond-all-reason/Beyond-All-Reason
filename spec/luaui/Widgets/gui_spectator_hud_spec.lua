local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Spectator HUD", function()
	---@type any, any, any, any, any, any, any
	local widget, WG, state, tooltips, textures, knobColors, blits

	local noop = function() end
	local CUSTOM = 4
	local BASIC = { "metalIncome", "energyIncome", "metalProduced", "energyProduced", "armyValue" }

	local function nilOr(value)
		return function()
			return value
		end
	end

	local function count(t)
		local n = 0
		for _ in pairs(t) do
			n = n + 1
		end
		return n
	end

	local function load(overrides, config)
		state = {
			spec = true,
			allyTeams = { 0, 1, 2 }, -- (2 is Gaia's)
			colors = { [0] = { 1, 0, 0 }, [1] = { 0, 0, 1 }, [2] = { 0, 1, 0 }, [9] = { 0, 0, 0 } },
		}
		for key, value in pairs(overrides or {}) do
			state[key] = value
		end
		widget, tooltips, textures, knobColors, blits = {}, {}, {}, {}, 0

		local font = setmetatable({ GetTextWidth = nilOr(1) }, { __index = nilOr(noop) })
		WG = {
			fonts = { getFont = nilOr(font) },
			FlowUI = { Draw = { Element = noop } },
			tooltip = {
				AddTooltip = function(name)
					tooltips[name] = true
				end,
				RemoveTooltip = function(name)
					tooltips[name] = nil
				end,
			},
		}
		local textureCount = 0
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				configData = { ["Spectator HUD"] = config },
				IsWidgetKnown = nilOr(false),
				RemoveWidget = function()
					error("widget removed itself")
				end,
			},
			WG = WG,
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			UnitDefs = {},
			Game = { gameSpeed = 30 },
			GL = {},
			math = {
				round = function(value)
					return math.floor(value + 0.5)
				end,
			},
			table = {
				copy = function(t)
					local copy = {}
					for key, value in pairs(t) do
						copy[key] = value
					end
					return copy
				end,
			},
			gl = setmetatable({
				LuaShader = setmetatable({ GetEngineUniformBufferDefs = nilOr("") }, {
					__call = function()
						return { Initialize = nilOr(true), Activate = noop, Deactivate = noop, Finalize = noop }
					end,
				}),
				CreateShader = noop,
				-- the engine's own refusal
				CreateTexture = function(width, height)
					assert(width > 0 and height > 0, "Texture Size must be greater than zero!")
					textureCount = textureCount + 1
					textures[textureCount] = true
					return textureCount
				end,
				DeleteTexture = function(texture)
					textures[texture] = nil
				end,
				CreateList = function(draw)
					draw()
					return 1
				end,
				ActiveTexture = function(_, draw)
					draw()
				end,
				GetVAO = function()
					return setmetatable({}, { __index = nilOr(noop) })
				end,
				GetVBO = function(_, _)
					return {
						Define = noop,
						-- the instances' uploads: position, then color
						Upload = function(_, data, _, instance)
							if instance then
								knobColors[instance] = { data[5], data[6], data[7] }
							end
						end,
					}
				end,
				R2tHelper = {
					RenderToTexture = function(_, draw)
						draw()
					end,
					BlendTexRect = function(texture)
						assert(texture, "no texture to draw")
						blits = blits + 1
					end,
				},
			}, { __index = nilOr(noop) }),
			Spring = {
				GetGaiaTeamID = nilOr(9),
				GetTeamInfo = function()
					return 9, 0, false, false, "", 2
				end,
				GetAllyTeamList = function()
					return state.allyTeams
				end,
				GetTeamList = function(allyTeam)
					return { allyTeam }
				end,
				GetPlayerList = nilOr({}),
				GetGameRulesParam = noop,
				GetTeamColor = function(team)
					local color = state.colors[team]
					return color[1], color[2], color[3], 1
				end,
				GetSpectatingState = function()
					return state.spec, state.spec
				end,
				GetConfigFloat = nilOr(1),
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetTeamUnits = nilOr({}),
				GetTeamResources = function(team)
					return 0, 0, 0, team == 0 and 10 or 5
				end,
				GetTeamResourceStats = function()
					return 0, 5, 0, 0, 0
				end,
				GetTeamStartPosition = function(team)
					return team * 100, 0, 0
				end,
				GetCameraRotation = function()
					return 0, 0, 0
				end,
				GetMouseState = function()
					return 0, 0
				end,
				GetGameFrame = nilOr(1),
				GetUnitIsBeingBuilt = nilOr(false),
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_spectator_hud.lua")
		if config then
			widget:SetConfigData(config)
		end
		widget:Initialize()
	end

	local frameNum = 0
	local function frame()
		frameNum = frameNum + 1
		widget:Update(0.03)
		widget:GameFrame(frameNum)
		blits = 0
		widget:DrawScreen()
	end

	before_each(function()
		frameNum = 0
	end)

	local function allOff()
		local config = { widgetConfig = CUSTOM, metricsEnabled = {} }
		for _, metric in ipairs(BASIC) do
			config.metricsEnabled[metric] = false
		end
		return config
	end

	it("keeps a metric that was switched off", function()
		load(nil, { widgetConfig = CUSTOM, metricsEnabled = { metalIncome = false, energyIncome = true } })
		assert.is_false(WG.spectator_hud.getMetricEnabled("metalIncome"))
		assert.is_true(WG.spectator_hud.getMetricEnabled("energyIncome"))
		assert.is_true(WG.spectator_hud.getMetricEnabled("armyValue")) -- not in the saved data
		assert.is_false(widget:GetConfigData().metricsEnabled.metalIncome)
		assert.are.equal(4, count(tooltips))
	end)

	it("shows nothing without a metric, and comes back with one", function()
		load(nil, allOff())
		frame()
		widget:UnitFinished(1, 1, 0)
		widget:TeamColorsChanged()
		assert.are.equal(0, blits + count(tooltips) + count(textures))
		WG.spectator_hud.setMetricEnabled({ "metalIncome", true })
		frame()
		assert.are.equal(2, blits)
		assert.are.equal(1, count(tooltips))
		WG.spectator_hud.setMetricEnabled({ "metalIncome", false })
		frame()
		assert.are.equal(0, blits + count(tooltips) + count(textures))
	end)

	it("leaves a player nothing to hover, until they spectate", function()
		load({ spec = false })
		widget:ViewResize()
		frame()
		assert.are.equal(0, count(tooltips) + count(textures))
		state.spec = true
		frame()
		assert.are.equal(#BASIC, count(tooltips))
		assert.are.equal(2, count(textures))
		state.spec = false
		frame()
		assert.are.equal(0, count(tooltips) + count(textures))
	end)

	it("stays out of games without exactly two sides", function()
		for _, allyTeams in ipairs({ { 0, 2 }, { 0, 1, 3, 2 } }) do
			load({ allyTeams = allyTeams })
			widget:ViewResize()
			frame()
			widget:TeamColorsChanged()
			assert.are.equal(0, blits + count(tooltips) + count(textures))
		end
	end)

	it("keeps what the options store in a game without exactly two sides", function()
		local config = { widgetConfig = CUSTOM, metricsEnabled = { metalIncome = true } }
		load({ allyTeams = { 0, 1, 3, 2 } }, config)
		config.widgetScale, config.metricsEnabled.metalIncome = 1.5, false
		local saved = widget:GetConfigData()
		assert.are.equal(1.5, saved.widgetScale)
		assert.is_false(saved.metricsEnabled.metalIncome)
	end)

	it("recolors its knobs with the teams", function()
		load()
		frame()
		local instances = count(knobColors)
		assert.is_true(knobColors[0][1] > 0 and knobColors[0][3] == 0)
		state.colors[0], state.colors[1] = state.colors[1], state.colors[0]
		widget:TeamColorsChanged()
		assert.is_true(knobColors[0][1] == 0 and knobColors[0][3] > 0)
		assert.is_true(knobColors[1][1] > 0 and knobColors[1][3] == 0)
		assert.are.equal(instances, count(knobColors))
		assert.is_true(knobColors[2 * #BASIC][3] > 0) -- the first middle knob: the leading side's
		frame()
		assert.are.equal(2, blits)
	end)
end)

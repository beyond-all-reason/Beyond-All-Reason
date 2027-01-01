local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Metal and geothermal spots", function()
	---@type any, any, any, any, any
	local frame, drawMode, draws, uniforms, WG

	local noop = function() end

	local function load(path, config, lava)
		local widget = {}
		local shader = setmetatable({
			Activate = noop,
			Deactivate = noop,
			Finalize = noop,
			Initialize = function()
				return true
			end,
			SetUniformFloat = function(_, name, ...)
				uniforms[name] = { ... }
			end,
		}, {})
		local instanceTables = {
			makeInstanceVBOTable = function()
				return { instanceIDtoIndex = {}, instanceData = {}, instanceStep = 12 }
			end,
			drawInstanceVBO = function()
				draws = draws + 1
			end,
		}
		local vbo = { Define = noop, Upload = noop }
		local env = SpecEnv.new({
			widget = widget,
			BAR = { Lava = lava or { isLavaMap = false } },
			widgetHandler = {
				RemoveWidget = function()
					error("widget removed itself")
				end,
			},
			WG = WG,
			math = {
				round = function(x, decimals)
					return math.floor(x * 10 ^ decimals + 0.5) / 10 ^ decimals
				end,
			},
			GL = {},
			Game = { extractorRadius = 80, mapSizeX = 4096, mapSizeZ = 4096 },
			UnitDefs = {},
			FeatureDefs = { { geoThermal = true } },
			require = function()
				return function()
					return {
						textureID = 1,
						AddText = function()
							return { w = 1, h = 1, x = 0, X = 1, y = 0, Y = 1 }
						end,
					}
				end
			end,
			gl = setmetatable({
				LuaShader = setmetatable({
					CheckShaderUpdates = function()
						return shader
					end,
					GetEngineUniformBufferDefs = function()
						return ""
					end,
				}, {
					__call = function()
						return shader
					end,
				}),
				InstanceVBOTable = setmetatable(instanceTables, {
					__index = function()
						return noop
					end,
				}),
				GetVBO = function()
					return vbo
				end,
			}, {
				__index = function()
					return noop
				end,
			}),
			Spring = {
				GetModOptions = function()
					return {}
				end,
				GetGameFrame = function()
					return frame
				end,
				GetMapDrawMode = function()
					return drawMode
				end,
				GetSpectatingState = function()
					return false, false
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetLocalAllyTeamID = function()
					return 0
				end,
				GetTeamInfo = function()
					return 0, 0, false, false, "", 0, 1
				end,
				GetTeamList = function()
					return { 0 }
				end,
				GetConfigString = function(_, default)
					return default
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetGroundHeight = function()
					return 100
				end,
				GetUnitsInSphere = function()
					return {}
				end,
				GetGameRulesParam = noop,
				IsGUIHidden = function()
					return false
				end,
				GetAllFeatures = function()
					return { 5 }
				end,
				GetFeatureDefID = function()
					return 1
				end,
				GetFeaturePosition = function()
					return 100, 100, 100
				end,
			},
		})
		SpecEnv.include(env, path)
		if config then
			widget:SetConfigData(config)
		end
		widget:Initialize()
		return widget
	end

	before_each(function()
		frame, drawMode, draws, uniforms = 0, "normal", 0, {}
		local function spot(x)
			return { x = x, z = 100, minX = x - 16, maxX = x + 16, minZ = 84, maxZ = 116, worth = 2000 }
		end
		WG = { resource_spot_finder = { allMetalSpots = { spot(100), spot(900) } } }
	end)

	it("shows the metal values by default, also to who has the dead option saved as off", function()
		frame = 100
		local widget = load("luaui/Widgets/gui_metalspots.lua", { showValue = false, opacity = 1 })
		widget:DrawWorldPreUnit()
		assert.are.same({ 1, 1, 0, 0 }, uniforms.visibilitycontrols)
	end)

	it("hides the metal values during the game when switched off", function()
		local widget = load("luaui/Widgets/gui_metalspots.lua")
		WG.metalspots.setShowValue(false)
		widget:DrawWorldPreUnit()
		assert.are.equal(1, uniforms.visibilitycontrols[1])
		widget:GameStart()
		widget:DrawWorldPreUnit()
		assert.are.equal(0, uniforms.visibilitycontrols[1])
		drawMode = "metal"
		widget:DrawWorldPreUnit()
		assert.are.equal(1, uniforms.visibilitycontrols[1])

		frame = 100
		load("luaui/Widgets/gui_metalspots.lua", widget:GetConfigData()):DrawWorldPreUnit()
		assert.is_false(WG.metalspots.getShowValue())
	end)

	it("moves rings to the late pass when the rising lava reaches them", function()
		local level = 10
		local widget = load("luaui/Widgets/gui_metalspots.lua", nil, {
			isLavaMap = true,
			tideAmplitude = 3,
			getLevel = function()
				return level
			end,
		})
		widget:DrawWorldPreUnit()
		assert.are.same({ 13 }, uniforms.waterLevel)
		assert.are.same({ 0 }, uniforms.drawPass)
		level = 200
		widget:DrawWorldPreUnit()
		assert.are.equal(1, draws)
		widget:DrawWorld()
		assert.are.same({ 203 }, uniforms.waterLevel)
		assert.are.same({ 1 }, uniforms.drawPass)
	end)

	it("scales the rings with the opacity setting", function()
		local widget = load("luaui/Widgets/gui_metalspots.lua")
		WG.metalspots.setOpacity(0.25)
		widget:DrawWorldPreUnit()
		assert.are.equal(0.5, uniforms.visibilitycontrols[2])

		local geos = load("luaui/Widgets/gui_geothermalspots.lua", { opacity = 1 })
		geos:DrawWorld()
		assert.are.same({ 0.5 }, uniforms.ringOpacity)
		WG.geothermalspots.setOpacity(0.75)
		geos:DrawWorld()
		assert.are.same({ 0.75 }, uniforms.ringOpacity)
		assert.are.equal(0.75, geos:GetConfigData().ringOpacity)
	end)

	for path, draw in pairs({
		["luaui/Widgets/gui_metalspots.lua"] = "DrawWorldPreUnit",
		["luaui/Widgets/gui_geothermalspots.lua"] = "DrawWorld",
	}) do
		it("limits to the metal view only once the game has started: " .. path, function()
			local widget = load(path, { metalViewOnly = true })
			widget[draw](widget)
			assert.are.equal(1, draws)
			widget:GameStart()
			widget[draw](widget)
			assert.are.equal(1, draws)
			drawMode = "metal"
			widget[draw](widget)
			assert.are.equal(2, draws)
		end)
	end
end)

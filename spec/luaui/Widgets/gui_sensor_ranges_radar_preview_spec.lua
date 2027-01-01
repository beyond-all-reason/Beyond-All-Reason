local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_sensor_ranges_radar_preview.lua"
local TOWER, BOT, CARRIER, PLANE = 1, 2, 3, 4

describe("luaui.Widgets.gui_sensor_ranges_radar_preview", function()
	---@type any, any, any, any, any
	local widget, config, selection, activeCommand, sheetCenter

	-- x, z and range the sheet is drawn with, nil when it is not
	local function draw()
		sheetCenter = nil
		widget:Update()
		widget:DrawWorld()
		return sheetCenter
	end

	local function select(unitDefID)
		selection = unitDefID
		widget:SelectionChanged({ unitDefID })
	end

	before_each(function()
		config, selection, activeCommand, sheetCenter = {}, nil, nil, nil
		local noop = function() end
		local object = setmetatable({}, {
			__index = function()
				return noop
			end,
		})
		local shader = {
			Activate = noop,
			Deactivate = noop,
			SetUniform = function(_, name, x, _, z)
				if name == "radarcenter_range" then
					sheetCenter = { x, z }
				end
			end,
		}
		local function radar(name, fields)
			fields.name, fields.radarDistance, fields.weapons = name, 2200, fields.weapons or {}
			return fields
		end
		local unitDefs = {
			[TOWER] = radar("tower", { isBuilding = true }),
			[BOT] = radar("bot", { canMove = true }),
			[CARRIER] = radar("carrier", { canMove = true, weapons = { { weaponDef = 1 } } }),
			[PLANE] = radar("plane", { canMove = true, canFly = true }),
		}
		local env = SpecEnv.new({
			Game = { mapSizeX = 8192, mapSizeZ = 8192 },
			UnitDefs = unitDefs,
			UnitDefNames = {},
			GL = {},
			WG = {},
			Spring = {
				Echo = noop,
				GetConfigString = function()
					return "1"
				end,
				GetConfigInt = function(name, default)
					return config[name] or (name == "RadarPreviewAlliedCoverage" and 0) or default
				end,
				GetUnitDefDimensions = function()
					return { midx = 0, midy = 20, midz = 0 }
				end,
				-- the units have the IDs of their defs
				GetUnitDefID = function(unitID)
					return unitID
				end,
				IsUnitSelected = function(unitID)
					return unitID == selection
				end,
				GetActiveCommand = function()
					return 1, activeCommand
				end,
				GetGameFrame = function()
					return 1
				end,
				IsGUIHidden = function()
					return false
				end,
				GetUnitPosition = function()
					return 1000, 0, 2000, 1000, 20, 2000
				end,
				GetUnitViewPosition = function()
					return 1004, 0, 2004
				end,
				GetUnitHeading = function()
					return 0
				end,
				GetUnitSensorRadius = function()
					return 2200
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetGroundExtremes = function()
					return 0, 100
				end,
				GetCameraPosition = function()
					return 0, 1000, 0
				end,
				GetCameraDirection = function()
					return 0, -1, 0
				end,
				GetViewGeometry = function()
					return 1920, 1080, 0, 0
				end,
				GetDrawFrame = function()
					return 1
				end,
				WorldToScreenCoords = function(x, _, z)
					return x, z
				end,
				GetMouseState = function()
					return 1, 2
				end,
				TraceScreenRay = function()
					return "ground", { 3000, 0, 2500 }
				end,
				GetBuildFacing = function()
					return 0
				end,
				Pos2BuildPos = function(_, x, y, z)
					return x, y, z
				end,
			},
			widget = {},
			widgetHandler = { RemoveWidget = noop },
			gl = setmetatable({
				CreateTexture = function()
					return 1
				end,
				GetVBO = function()
					return object
				end,
				LuaShader = {
					CheckShaderUpdates = function()
						return shader
					end,
				},
				InstanceVBOTable = {
					MakeTexRectVAO = noop,
					fillVAOSlots = function()
						return object
					end,
				},
			}, {
				__index = function()
					return noop
				end,
			}),
			includes = {
				["luaui/Include/minimap_utils.lua"] = {},
			},
		})
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("previews a selected radar tower and one being placed", function()
		select(TOWER)
		assert.same({ 1000, 2000 }, draw())
		select(nil)
		activeCommand = -TOWER
		assert.same({ 3000, 2500 }, draw())
	end)

	it("previews a selected mobile radar around the drawn unit", function()
		select(BOT)
		assert.same({ 1004, 2004 }, draw())
	end)

	it("leaves out armed ships, aircraft and mobile radars that are not selected", function()
		select(CARRIER)
		assert.is_nil(draw())
		select(PLANE)
		assert.is_nil(draw())
		select(nil)
		activeCommand = -BOT
		assert.is_nil(draw())
	end)

	it("leaves out mobile radars when RadarPreviewMobile is off", function()
		config.RadarPreviewMobile = 0
		widget:Initialize()
		select(BOT)
		assert.is_nil(draw())
	end)
end)

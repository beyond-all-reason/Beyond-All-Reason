local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Info panel", function()
	---@type any, any, any, any, any, any, any, any
	local widget, WG, printed, hover, features, language, groundReads, selected
	local unitDefIDs, mouse

	local noop = function() end

	before_each(function()
		widget, printed, features, language, groundReads = {}, {}, { [5] = 1 }, "en", 0
		hover = { "ground", { 100, 0, 100 } }
		selected, unitDefIDs, mouse = {}, {}, { 1000, 500 }

		local font = setmetatable({
			GetTextWidth = function(_, text)
				return #text
			end,
			WrapText = function(_, text)
				return text, 1
			end,
			Print = function(_, text)
				printed[#printed + 1] = text
			end,
		}, {
			__index = function()
				return noop
			end,
		})
		WG = {
			fonts = {
				getFont = function()
					return font, 16
				end,
			},
			FlowUI = {
				elementPadding = 6,
				elementCorner = 6,
				guishaderCheckDlist = noop,
				Draw = setmetatable({}, {
					__index = function()
						return noop
					end,
				}),
			},
			buildmenu = {
				getOrder = function()
					return { 3, 2 }
				end,
			},
		}

		local unitDefs = {}
		for id = 1, 3 do
			unitDefs[id] = setmetatable({
				name = "unit" .. id,
				translatedHumanName = "unit" .. id,
				customParams = {},
				modCategories = {},
				weapons = {},
				buildOptions = {},
			}, {
				__index = function(_, key)
					return not key:find("^is") and not key:find("^can") and key ~= "iconType" and 0 or nil
				end,
			})
		end
		unitDefs[1].buildOptions = { 2, 3 }

		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveCallIn = noop },
			WG = WG,
			includes = { ["gamedata/icontypes.lua"] = {} },
			UnitDefs = unitDefs,
			UnitDefNames = {},
			WeaponDefs = {},
			WeaponDefNames = {},
			FeatureDefs = { { tooltip = "wreck", translatedDescription = "wreck", reclaimable = true } },
			Game = { gameSpeed = 30, armorTypes = { [0] = "default", "vtol", default = 0, vtol = 1 } },
			GL = {},
			tracy = { ZoneBeginN = noop, ZoneEnd = noop },
			gl = setmetatable({
				CreateList = noop,
				CreateTexture = function()
					return {}
				end,
				R2tHelper = {
					RenderToTexture = function(_, draw)
						draw()
					end,
					BlendTexRect = noop,
				},
			}, {
				__index = function()
					return noop
				end,
			}),
			BAR = {
				I18N = function(key)
					return language .. key
				end,
				Utilities = { Color = { ToString = noop } },
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
			},
			string = {
				formatSI = tostring,
				lines = function(text)
					return { text }
				end,
			},
			Spring = {
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetSelectedUnits = function()
					return selected
				end,
				GetSelectedUnitsCount = function()
					return #selected
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetSpectatingState = noop,
				GetGroundExtremes = function()
					return 0, 0, 0, 0
				end,
				GetAllFeatures = function()
					return {}
				end,
				GetGameFrame = function()
					return 100
				end,
				GetMouseState = function()
					return mouse[1], mouse[2], false, false, false, false, false
				end,
				GetCurrentTooltip = function()
					return ""
				end,
				GetActiveCommand = noop,
				TraceScreenRay = function(_, _, onlyCoords)
					if onlyCoords then
						return "ground", { 100, 0, 100 }
					end
					return hover[1], hover[2]
				end,
				GetGroundInfo = function()
					groundReads = groundReads + 1
					return "dirt", "dirt", 0, 1, 0.5, 1, 1, 1, true
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetFeatureDefID = function(id)
					return features[id]
				end,
				GetFeatureResources = function(id)
					if features[id] then
						return 10, 10, 20, 20
					end
				end,
				GetUnitDefID = function(id)
					return unitDefIDs[id]
				end,
				GetUnitIsTransporting = noop,
				ValidUnitID = function()
					return true
				end,
				SetDrawSelectionInfo = noop,
				SendCommands = noop,
				SetMouseCursor = noop,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_info.lua")
		widget:Initialize()
	end)

	local function draw()
		printed = {}
		widget:Update(1)
		widget:DrawScreen()
		return table.concat(printed, "\n")
	end

	it("survives a wreck that is gone while the PIP still points at it", function()
		WG.guiPip = {
			IsAbove = function()
				return true
			end,
		}
		WG.info.setCustomHover("feature", 5)
		assert.truthy(draw():find("wreck", 1, true))

		features[5] = nil
		widget:ViewResize() -- draws again
		widget:DrawScreen()
		assert.equal("", draw())
	end)

	it("shows the ground below the cursor, but not from behind a PIP", function()
		assert.truthy(draw():find("speedmultipliers", 1, true))
		assert.equal(1, groundReads)

		WG.guiPip = {}
		widget:ViewResize()
		assert.truthy(draw():find("speedmultipliers", 1, true))

		WG.guiPip.IsAbove = function()
			return true
		end
		widget:ViewResize()
		groundReads = 0
		assert.equal("", draw())
		assert.equal(0, groundReads)
	end)

	it("moves from a radar blip onto the panel without an error", function()
		WG.info.setAlwaysShow(true)
		hover = { "unit", 9 }
		draw()
		mouse = { 10, 10 }
		widget:Update(0.001) -- before the next check of what is hovered
		widget:DrawScreen()
	end)

	it("keeps the build menu's order after a language change", function()
		local function shownBuildOptions()
			local i, name, value = 0, nil, nil
			repeat
				i = i + 1
				name, value = debug.getupvalue(widget.DrawScreen, i)
			until name == "unitDefInfo" or not name
			return value[1].buildOptions
		end
		assert.same({ 3, 2 }, shownBuildOptions())
		widget:LanguageChanged()
		assert.same({ 3, 2 }, shownBuildOptions())
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Info panel", function()
	---@type any, any, any, any, any, any, any, any
	local widget, WG, printed, hover, features, language, groundReads, selected
	local unitDefIDs, mouse, unitDefs, weaponDefs, weaponDefNames
	---@type any[], any[], any[] the arguments of each font:Print, gl.TexRect and Draw.Unit
	local prints, texRects, icons
	local gameRules, teamRules, localTeamID
	---@type (fun(text: string, width: number): string, integer)?
	local wrapText

	local noop = function() end

	before_each(function()
		widget, printed, features, language, groundReads = {}, {}, { [5] = 1 }, "en", 0
		hover = { "ground", { 100, 0, 100 } }
		selected, unitDefIDs, mouse = {}, {}, { 1000, 500 }
		prints, texRects, icons = {}, {}, {}
		gameRules, teamRules, localTeamID = {}, { [0] = {}, [1] = {} }, 0
		wrapText = nil

		local font = setmetatable({
			GetTextWidth = function(_, text)
				return #text
			end,
			WrapText = function(_, text, width)
				if wrapText then
					return wrapText(text, width)
				end
				return text, 1
			end,
			Print = function(_, text, ...)
				printed[#printed + 1] = text
				prints[#prints + 1] = { text, ... }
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
				Draw = setmetatable({
					Unit = function(...)
						icons[#icons + 1] = { ... }
					end,
				}, {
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

		unitDefs, weaponDefs, weaponDefNames = {}, {}, {}
		for id = 1, 3 do
			unitDefs[id] = setmetatable({
				name = "unit" .. id,
				translatedHumanName = "unit" .. id,
				customParams = {},
				maxThisUnit = 1,
				modCategories = {},
				weapons = {},
			}, {
				__index = function(_, key)
					if key == "buildOptions" then
						return id == 1 and { 2, 3 } or {}
					end
					return not key:find("^is") and not key:find("^can") and key ~= "iconType" and 0 or nil
				end,
			})
		end

		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveCallIn = noop },
			WG = WG,
			includes = { ["gamedata/icontypes.lua"] = {} },
			UnitDefs = unitDefs,
			UnitDefNames = {},
			WeaponDefs = weaponDefs,
			WeaponDefNames = weaponDefNames,
			FeatureDefs = { { tooltip = "wreck", translatedDescription = "wreck", reclaimable = true } },
			Game = { gameSpeed = 30, armorTypes = { [0] = "default", "vtol", default = 0, vtol = 1 } },
			GL = {},
			tracy = { ZoneBeginN = noop, ZoneEnd = noop },
			gl = setmetatable({
				CreateList = noop,
				TexRect = function(...)
					texRects[#texRects + 1] = { ... }
				end,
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
				Utilities = {
					ConvertColor = function()
						return ""
					end,
					Color = { ToString = noop },
				},
			},
			math = {
				round = function(value, decimals)
					local scale = 10 ^ (decimals or 0)
					return math.floor(value * scale + 0.5) / scale
				end,
				clamp = function(value, min, max)
					return math.max(min, math.min(max, value))
				end,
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
					return localTeamID
				end,
				GetSpectatingState = noop,
				GetGameRulesParam = function(name)
					return gameRules[name]
				end,
				GetTeamRulesParam = function(teamID, name)
					return teamRules[teamID][name]
				end,
				GetTeamRulesParams = function(teamID)
					return teamRules[teamID]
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
				GetSelectedUnitsSorted = function()
					local sorted = {}
					for _, unitID in ipairs(selected) do
						sorted[unitDefIDs[unitID]] = sorted[unitDefIDs[unitID]] or {}
						table.insert(sorted[unitDefIDs[unitID]], unitID)
					end
					return sorted
				end,
				GetSelectedUnitsCounts = function()
					local counts = {}
					for _, unitID in ipairs(selected) do
						counts[unitDefIDs[unitID]] = (counts[unitDefIDs[unitID]] or 0) + 1
					end
					return counts
				end,
				GetUnitIsTransporting = noop,
				GetUnitRulesParam = noop,
				GetUnitWeaponDamages = noop,
				GetUnitResources = noop,
				GetUnitTeam = function()
					return 0
				end,
				GetUnitHealth = function()
					return 100, 100, 0, 0, 1
				end,
				GetUnitExperience = function()
					return 1
				end,
				GetUnitWeaponState = function(_, weaponNum, key)
					local weaponDef = weaponDefs[unitDefs[1].weapons[weaponNum].weaponDef]
					return key == "reloadTimeXP" and weaponDef.reload * 0.8 or weaponDef.range
				end,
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
		printed, prints, texRects, icons = {}, {}, {}, {}
		widget:Update(1)
		widget:DrawScreen()
		return table.concat(printed, "\n")
	end

	local function unitInfo(unitDefID)
		local i, name, value = 0, nil, nil
		repeat
			i = i + 1
			name, value = debug.getupvalue(widget.DrawScreen, i)
		until name == "unitDefInfo" or not name
		return value[unitDefID]
	end

	local function weaponDef(reload, paralyzer, customParams)
		customParams.weapons_group = "1"
		return {
			type = "Cannon",
			reload = reload,
			paralyzer = paralyzer,
			customParams = customParams,
			range = 300,
			damages = { [0] = 100 },
			salvoSize = 1,
			salvoDelay = 0.1,
			projectiles = 1,
			interceptor = 0,
			energyCost = 0,
			metalCost = 0,
			stockpileTime = 300,
		}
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
		assert.same({ 3, 2 }, unitInfo(1).buildOptions)
		widget:LanguageChanged()
		assert.same({ 3, 2 }, unitInfo(1).buildOptions)
	end)

	it("shows the build options changed at runtime for the local team", function()
		gameRules.dynamic_build_options = "1:3:0"
		widget:Initialize()
		assert.same({ 2 }, unitInfo(1).buildOptions)
		widget:LanguageChanged()
		assert.same({ 2 }, unitInfo(1).buildOptions)

		widget:BuildOptionsChanged(1, 3, true, 1)
		assert.same({ 2 }, unitInfo(1).buildOptions)
		widget:BuildOptionsChanged(1, 3, true)
		assert.same({ 3, 2 }, unitInfo(1).buildOptions)
		widget:BuildOptionsChanged(1, 2, false, 0)
		assert.same({ 3 }, unitInfo(1).buildOptions)
		widget:BuildOptionsChanged(2, 3, true) -- no builder
		assert.is_nil(unitInfo(2).buildOptions)

		gameRules.dynamic_build_options = nil
		teamRules[1].dynamic_build_options = "1:1:1,1:2:0"
		localTeamID = 1
		widget:PlayerChanged(0)
		assert.same({ 3 }, unitInfo(1).buildOptions)
		localTeamID = 0
		widget:PlayerChanged(0)
		assert.same({ 3, 2 }, unitInfo(1).buildOptions)
	end)

	it("draws the build options again after a runtime change", function()
		unitDefs[1].buildPic = false
		widget:LanguageChanged()
		WG.info.displayUnitDefID(1)
		draw()
		assert.equal(2, #icons)
		widget:BuildOptionsChanged(1, 3, false)
		draw()
		assert.equal(1, #icons)
		assert.equal("#2", icons[1][13])
	end)

	it("greys the build options that are blocked for the team or the builder", function()
		local function greyed()
			draw()
			local options = {}
			for _, icon in ipairs(icons) do
				options[icon[13]] = icon[12] == 0
			end
			return options["#2"], options["#3"]
		end
		unitDefs[1].buildPic = false
		widget:LanguageChanged()
		WG.info.displayUnitDefID(1)
		assert.same({ false, false }, { greyed() })

		teamRules[0].unitdef_blocked_2 = "terrain_water"
		widget:Initialize()
		WG.info.displayUnitDefID(1)
		assert.same({ true, false }, { greyed() })

		teamRules[1] =
			{ unitdef_blocked_2 = "terrain_water", builder_blocked_1_3 = "tech", builder_blocked_2_3 = "tech" }
		localTeamID = 1
		widget:PlayerChanged(0)
		assert.same({ true, true }, { greyed() })

		widget:UnitBlocked(2, {})
		assert.same({ false, true }, { greyed() })
		widget:UnitBlocked(3, {}, 1)
		assert.same({ false, false }, { greyed() })
		widget:UnitBlocked(3, { mission = true }, 2)
		assert.same({ false, false }, { greyed() })
		widget:UnitBlocked(3, { mission = true })
		assert.same({ false, true }, { greyed() })
	end)

	it("counts a burst that lasts longer than the reload in the damage per second", function()
		local function damagePerSecond(def)
			weaponDefs[1] = def
			unitDefs[1].weapons = { { weaponDef = 1, onlyTargets = {} } }
			widget:LanguageChanged()
			local info = unitInfo(1)
			return { info.mindps, info.maxdps, info.maxemp }
		end
		assert.same({ 50, 50 }, damagePerSecond(weaponDef(2, false, {})))

		local flamer = weaponDef(1 / 30, false, {})
		flamer.salvoSize, flamer.salvoDelay, flamer.damages = 12, 1 / 30, { [0] = 16 }
		assert.same({ 480, 480 }, damagePerSecond(flamer))
		flamer.customParams.area_onhit_damage, flamer.customParams.area_onhit_time = 20, 5
		assert.same({ 480, 3000 }, damagePerSecond(flamer))

		weaponDefNames.munition = { damages = { [0] = 10 } }
		flamer.customParams = { weapons_group = "1", cluster_def = "munition", cluster_number = 5 }
		assert.same({ 480, 1980 }, damagePerSecond(flamer))

		local silo = weaponDef(2, false, {})
		silo.stockpile = true
		assert.same({ 10, 50 }, damagePerSecond(silo))

		local emp = weaponDef(0.5, true, {})
		emp.salvoSize, emp.salvoDelay, emp.damages = 4, 8.5 / 30, { [0] = 101 }
		assert.same({ 0, 0, 378 }, damagePerSecond(emp))
	end)

	it("shows the reload time and range of the same weapon", function()
		weaponDefs[1] = weaponDef(2, false, {})
		weaponDefs[2] = weaponDef(8, true, {})
		weaponDefs[3] = weaponDef(4, true, {})
		weaponDefs[2].range = 700
		hover, unitDefIDs = { "unit", 9 }, { [9] = 1 }
		unitDefs[1].health = 100
		unitDefs[1].buildOptions = {}
		unitDefs[1].buildPic = false

		local function reloadInfo(mainWeapon)
			unitDefs[1].weapons = {
				{ weaponDef = mainWeapon, onlyTargets = {} },
				{ weaponDef = 2, onlyTargets = {} },
			}
			widget:LanguageChanged()
			local text = draw()
			return text:match("nui%.info%.reload%A+(%-%d+%%)"),
				tonumber(text:match("nui%.info%.reloadtime%A-([%d%.]+)")),
				tonumber(text:match("nui%.info%.weaponrange%A-([%d%.]+)"))
		end
		assert.same({ "-20%", 1.6, 300 }, { reloadInfo(1) }) -- of the weapon that does the damage
		assert.same({ "-20%", 6.4, 700 }, { reloadInfo(3) }) -- only EMP weapons: of the last one
	end)

	it("shrinks a description that does not fit on two lines", function()
		hover, unitDefIDs = { "unit", 9 }, { [9] = 1 }
		unitDefs[1].health = 100
		unitDefs[1].buildOptions = {}
		unitDefs[1].buildPic = false
		unitDefs[1].translatedTooltip = "description"
		widget:LanguageChanged()

		local lines, widths
		wrapText = function(text, width)
			if text ~= "description" then
				return text, 1
			end
			widths[#widths + 1] = width
			return text, #widths == 1 and lines or 2
		end
		local function descriptionSize(lineCount)
			lines, widths = lineCount, {}
			widget:ViewResize()
			draw()
			for _, print in ipairs(prints) do
				if print[1]:find("description", 1, true) then
					return print[4]
				end
			end
		end

		local size = descriptionSize(2)
		assert.equal(1, #widths)
		local smallerSize = descriptionSize(3)
		assert.is_true(smallerSize < size)
		assert.near(size / smallerSize, widths[2] / widths[1], 0.001) -- as much wider as the text is smaller
	end)

	it("keeps the description clear of the rank icon", function()
		WG.rankicons = {
			getRankTextures = function()
				return { "rank" }
			end,
			getRank = function()
				return 1
			end,
		}
		hover, unitDefIDs = { "unit", 9 }, { [9] = 1 }
		unitDefs[1].health = 100
		unitDefs[1].buildOptions = {}
		unitDefs[1].buildPic = false
		local description = ("x"):rep(100)
		unitDefs[1].translatedTooltip = description
		widget:LanguageChanged()
		draw()
		local iconLeft = texRects[1][1]
		local x, size
		for _, print in ipairs(prints) do
			if print[1]:find(description, 1, true) then
				x, size = print[2], print[4]
			end
		end
		assert.is_true(x + #description * size <= iconLeft + 0.01)
	end)

	it("names the unit type below the cursor in a selection", function()
		local tooltip, wraps = nil, 0
		WG.tooltip = {
			ShowTooltip = function(_, text, _, _, title)
				tooltip = { title = title and title:gsub("\255...", ""), text = text }
			end,
		}
		wrapText = function(text)
			wraps = wraps + 1
			return text, 1
		end
		for id = 1, 3 do
			unitDefs[id].translatedTooltip = "about unit" .. id
		end
		widget:LanguageChanged()

		local function select(...)
			selected = { ... }
			mouse = { 1000, 500 }
			widget:SelectionChanged(selected)
			widget:ViewResize() -- draws again
			draw()
			for _ = 1, 3 do -- loads the unit pictures first, one a frame
				widget:DrawScreen()
			end
			widget:Update(0) -- the panel shows something now
		end
		local function hoverIcon(unitDefID)
			for _, icon in ipairs(icons) do
				if icon[13] == "#" .. unitDefID then
					mouse = { math.floor((icon[1] + icon[3]) / 2), math.floor((icon[2] + icon[4]) / 2) }
				end
			end
			tooltip = nil
			widget:DrawScreen()
			return tooltip
		end

		unitDefIDs = { [7] = 2, [8] = 2, [9] = 3 }
		select(7, 8, 9)
		assert.same({ title = "unit2 x 2", text = "about unit2" }, hoverIcon(2))
		assert.same({ title = "unit3", text = "about unit3" }, hoverIcon(3))
		assert.equal(2, wraps)
		widget:DrawScreen()
		assert.equal(2, wraps) -- the same type again: nothing to wrap

		mouse = { 2, 2 } -- on the panel, off the icons
		widget:DrawScreen()
		assert.is_nil(tooltip.title)
		assert.truthy(tooltip.text:find("Left click", 1, true))

		select(7, 8)
		assert.same({ title = "unit2 x 2", text = "about unit2" }, hoverIcon(2))
		tooltip, mouse = nil, { 1000, 500 }
		widget:DrawScreen()
		assert.is_nil(tooltip)
	end)
end)

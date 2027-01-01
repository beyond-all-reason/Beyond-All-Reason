local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Grid menu", function()
	---@type any, any, any, any, any, any, any
	local widget, WG, language, categoryKey, printed, teamRules, blurs
	---@type any, any, any, any, any
	local selection, unitDefs, activeCmdID, teamID, isSpec, hidden, mouse

	local noop = function() end
	local returns = function(...)
		local values = { ... }
		return function()
			return unpack(values)
		end
	end

	local CONSTRUCTOR, VEHICLE, LAB, TANK, COMMANDER = 1, 2, 3, 4, 5
	local FIRST_OPTION, OPTIONS = 10, 14 -- two pages: 10 to 21, then 22 and 23
	local RECLAIM = 90
	local LEFT_SHIFT = 304

	local function pageShown()
		return ({ [10] = 1, [22] = 2 })[WG.gridmenu.getUnitDefIDByRowCol(1, 1)]
	end

	-- the grid is laid out by gridmenu_config; here every page simply lists the options in order
	local function allOptions()
		local options = {}
		for i = 1, OPTIONS do
			options[i] = { id = -(FIRST_OPTION + i - 1), params = {}, action = "buildunit_x" }
		end
		return options
	end

	local function select(...)
		selection = { ... }
		widget:SelectionChanged(selection)
	end

	local function releaseShift()
		widget:KeyRelease(LEFT_SHIFT)
	end

	local function draw()
		printed = {}
		widget:Update(0.5)
		for _ = 1, OPTIONS do -- unit pictures are loaded two a frame before the menu is drawn
			widget:DrawScreen()
		end
		return table.concat(printed, "\n")
	end

	-- clicks along the row of builder icons above the menu until one changes the active builder
	local function clickThroughBuilderRow(expected)
		local _, top = WG.buildmenu.getSize()
		for x = 1, 600, 4 do
			widget:MousePress(x, top + 20, 1)
			if WG.gridmenu.getActiveBuilder() == expected then
				return true
			end
		end
		return false
	end

	local function load(options)
		options = options or {}
		widget, printed, teamRules, blurs = {}, {}, options.teamRules or {}, {}
		selection, activeCmdID, teamID, isSpec = {}, nil, 0, false
		hidden, mouse = false, { -1, -1 }
		language, categoryKey = "en", "z"
		unitDefs = { [11] = CONSTRUCTOR, [12] = CONSTRUCTOR, [21] = VEHICLE, [31] = LAB, [32] = LAB, [41] = TANK }

		local buildOptions = {}
		for i = 1, OPTIONS do
			buildOptions[i] = FIRST_OPTION + i - 1
		end
		local defs = {}
		local function define(unitDefID, def)
			def.name = "unit" .. unitDefID
			def.customParams, def.maxWeaponRange, def.extractsMetal = {}, 0, 0
			def.energyCost, def.metalCost = 1, 1
			def.buildSpeed = def.buildOptions and 100 or 0
			def.buildOptions = def.buildOptions or {}
			def.translatedHumanName, def.translatedTooltip = def.name, def.name
			defs[unitDefID] = def
		end
		define(CONSTRUCTOR, { buildOptions = buildOptions })
		define(VEHICLE, { buildOptions = buildOptions })
		define(LAB, { buildOptions = buildOptions, isFactory = true })
		define(COMMANDER, { buildOptions = buildOptions })
		define(TANK, {})
		for _, unitDefID in ipairs(buildOptions) do
			define(unitDefID, {})
		end

		local font = setmetatable({
			GetTextWidth = returns(1),
			GetTextHeight = returns(1),
			Print = function(_, text)
				printed[#printed + 1] = text
			end,
		}, { __index = returns(noop) })

		WG = {
			fonts = { getFont = returns(font) },
			FlowUI = {
				opacity = 1,
				scale = 1,
				elementMargin = 5,
				elementPadding = 4,
				elementCorner = 4,
				Draw = setmetatable({}, { __index = returns(noop) }),
			},
			guishader = {
				InsertDlist = function(list, name)
					blurs[name] = list
				end,
				RemoveDlist = noop,
				DeleteDlist = noop,
			},
		}

		local lists = 0
		local stubs = {
			["gamedata/icontypes"] = {},
			["luaui/configs/gridmenu_config"] = {
				getSortedGridForBuilder = allOptions,
				getSortedGridForLab = allOptions,
			},
			["luaui/configs/buildmenu_sorting"] = {},
			["luaui/Include/mission_options"] = { IsStartUnitSpawnDisabled = returns(false) },
		}
		local env ---@type table<string, any>
		env = SpecEnv.new({
			widget = widget,
			WG = WG,
			UnitDefs = defs,
			BAR = {
				I18N = function(key)
					return language .. ":" .. key
				end,
			},
			tracy = { ZoneBeginN = noop, ZoneEnd = noop },
			CMD = { BUILD = 0, INSERT = 1 },
			GameCMD = { STOP_PRODUCTION = 2, AREA_MEX = 30100 },
			GL = {},
			Game = { gameID = "game" },
			math = {
				clamp = function(value, low, high)
					return math.min(math.max(value, low), high)
				end,
				round = function(value)
					return math.floor(value + 0.5)
				end,
			},
			widgetHandler = {
				RegisterUnitCommand = noop,
				IsWidgetKnown = returns(false),
				ModalAllows = function()
					return not hidden
				end,
				IsComponentHidden = function()
					return hidden
				end,
				actionHandler = {
					AddAction = function(_, _, action, handler)
						widget[action] = handler
					end,
				},
			},
			require = function(path)
				return stubs[path] or env.VFS.Include(path .. ".lua")
			end,
			gl = setmetatable({
				CreateList = function(fill)
					fill()
					lists = lists + 1
					return lists
				end,
				DeleteList = noop,
				CreateTexture = returns("tex"),
				Texture = returns(true),
				R2tHelper = {
					RenderToTexture = function(_, fill)
						fill()
					end,
					BlendTexRect = noop,
				},
			}, { __index = returns(noop) }),
			Spring = {
				GetViewGeometry = returns(1920, 1080),
				GetConfigString = returns("qwerty"),
				GetKeyCode = function(name)
					return name == "shift" and LEFT_SHIFT or 27
				end,
				GetActionHotKeys = function(action)
					return { action:find("gridmenu_category 1", 1, true) and categoryKey or "q" }
				end,
				GetModKeyState = returns(false, false, false, false),
				GetMouseState = function()
					return mouse[1], mouse[2], false, false, false
				end,
				GetGameFrame = returns(options.gameFrame or 100),
				GetGameSeconds = returns(10),
				GetLocalTeamID = function()
					return teamID
				end,
				GetSpectatingState = function()
					return isSpec
				end,
				GetTeamRulesParam = function(_, name)
					return name == "startUnit" and COMMANDER or nil
				end,
				GetTeamRulesParams = function(team)
					return teamRules[team] or {}
				end,
				GetGameRulesParam = noop,
				GetSelectedUnits = function()
					return selection
				end,
				GetSelectedUnitsSorted = function()
					local sorted = {}
					for _, unitID in ipairs(selection) do
						table.ensureTable(sorted, unitDefs[unitID])
						table.insert(sorted[unitDefs[unitID]], unitID)
					end
					return sorted
				end,
				GetUnitCmdDescs = allOptions,
				GetUnitIsBuilding = noop,
				GetUnitIsBeingBuilt = returns(false, 1),
				GetUnitStates = returns(0, 0, 0, false),
				GetCmdDescIndex = function(cmdID)
					return cmdID
				end,
				SetActiveCommand = function(cmd)
					activeCmdID = cmd ~= 0 and cmd or nil
					return true
				end,
				GetActiveCommand = function()
					return 1, activeCmdID
				end,
				IsGodModeEnabled = returns(false),
				IsGUIHidden = returns(false),
				PlaySoundFile = noop,
				SetMouseCursor = noop,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_gridmenu.lua")
		widget:SetConfigData({ useLabBuildMode = options.labBuildMode })
		widget:Initialize()
	end

	describe("when the selection changes", function()
		it("keeps the page while the same builder stays active", function()
			load()
			select(11)
			widget.gridmenu_next_page()
			assert.are.equal(2, pageShown())
			select(11, 41)
			widget:Update(0.01)
			assert.are.equal(2, pageShown())
			widget.gridmenu_next_page()
			assert.are.equal(1, pageShown())
		end)

		it("goes back to the first page for another builder", function()
			load()
			select(11)
			widget.gridmenu_next_page()
			select(21)
			assert.are.equal(1, pageShown())
		end)

		it("keeps lab build mode for the same lab and leaves it for another one", function()
			load({ labBuildMode = true })
			local function inBuildMode()
				return draw():find("Build Mode", 1, true) and not draw():find("Enable Build Mode", 1, true)
			end
			select(31)
			widget.gridmenu_category(nil, nil, { "1" })
			assert.is_truthy(inBuildMode())
			select(31, 41)
			assert.is_truthy(inBuildMode())
			select(32)
			assert.is_falsy(inBuildMode())
		end)
	end)

	describe("while the mouse is over a unit", function()
		local function hoverUnit()
			load()
			WG.buildmenu.setAlwaysShow(true)
			select(11)
			widget.gridmenu_category(nil, nil, { "1" })
			local width, top = WG.buildmenu.getSize()
			for x = 1, 400, 8 do
				for y = 1, top, 8 do
					mouse = { x, y }
					widget:Update(0.01)
					if WG.buildmenu.hoverID then
						return
					end
				end
			end
			error("no unit to hover in " .. tostring(width) .. " x " .. tostring(top))
		end

		it("forgets the unit when the builder is no longer selected", function()
			hoverUnit()
			select(41)
			assert.is_nil(WG.buildmenu.hoverID)
		end)

		it("forgets the unit when the menu is hidden", function()
			hoverUnit()
			hidden = true
			widget:Update(0.01)
			assert.is_nil(WG.buildmenu.hoverID)
		end)
	end)

	it("takes no keys while hidden", function()
		load()
		select(11)
		hidden = true
		assert.is_nil(widget.gridmenu_category(nil, nil, { "1" }))
		widget.gridmenu_next_page()
		assert.are.equal(1, pageShown())
		hidden = false
		assert.is_true(widget.gridmenu_category(nil, nil, { "1" }))
		hidden, activeCmdID = true, nil
		assert.is_nil(widget.gridmenu_key(nil, nil, { "1", "1" }))
		assert.is_nil(activeCmdID)
	end)

	describe("on a left shift release", function()
		it("leaves the active command alone when there is nothing to go back from", function()
			load()
			select(41)
			activeCmdID = RECLAIM
			releaseShift()
			assert.are.equal(RECLAIM, activeCmdID)
		end)

		it("closes the category but keeps a command picked elsewhere", function()
			load()
			select(11)
			widget.gridmenu_category(nil, nil, { "1" })
			activeCmdID = RECLAIM
			releaseShift()
			assert.are.equal(RECLAIM, activeCmdID)
			assert.is_truthy(draw():find("en:ui.buildMenu.category_combat", 1, true))
		end)
	end)

	it("shows the new team's blocks after a team change", function()
		load({
			teamRules = {
				[0] = { unitdef_blocked_10 = "max_limit", unitdef_blocked_11 = "hidden" },
				[1] = { unitdef_blocked_12 = "max_limit" },
			},
		})
		select(11)
		local function key(col)
			activeCmdID = nil
			widget.gridmenu_category(nil, nil, { "1" })
			widget.gridmenu_key(nil, nil, { "1", tostring(col) })
			widget:Update(0.01)
			return activeCmdID
		end
		assert.are_not.equal(-10, key(1))
		assert.is_nil(WG.gridmenu.getUnitDefIDByRowCol(1, 2))

		teamID = 1
		widget:PlayerChanged(0)
		widget:Update(0.01)
		assert.are.equal(11, WG.gridmenu.getUnitDefIDByRowCol(1, 2))
		assert.are.equal(-10, key(1))
		assert.are_not.equal(-12, key(3))
	end)

	it("shows new category keys after the keybinds change", function()
		load()
		select(11)
		assert.is_truthy(draw():find("\255\215\255\215Z", 1, true))
		categoryKey = "k"
		WG.buildmenu.reloadBindings()
		local text = draw()
		assert.is_truthy(text:find("\255\215\255\215K", 1, true))
		assert.is_falsy(text:find("\255\215\255\215Z", 1, true))
	end)

	it("shows the category names in the new language", function()
		load()
		select(11)
		language = "de"
		widget:LanguageChanged()
		local text = draw()
		assert.is_truthy(text:find("de:ui.buildMenu.category_econ", 1, true))
		assert.is_falsy(text:find("en:ui.buildMenu.category_econ", 1, true))
	end)

	it("closes for a player who turns spectator before the start", function()
		load({ gameFrame = 0 })
		widget:Update(0.01)
		assert.is_true(WG.buildmenu.getIsShowing())
		isSpec = true
		widget:PlayerChanged(0)
		widget:Update(0.01)
		assert.is_false(WG.buildmenu.getIsShowing())
		assert.is_nil(WG.gridmenu.getActiveBuilder())
	end)

	it("keeps the builder row clickable and its blur in place after a resize", function()
		load()
		select(11, 21)
		select(11, 21, 41) -- the same builder types once more
		draw()
		local blur = blurs.buildmenubuilders
		widget:ViewResize()
		draw()
		assert.are_not.equal(blur, blurs.buildmenubuilders)
		assert.is_true(clickThroughBuilderRow(VEHICLE))
	end)

	it("moves its blur on a resize while it shows without a builder", function()
		load()
		WG.buildmenu.setAlwaysShow(true)
		widget:Update(0.01)
		local blur = blurs.buildmenu
		widget:ViewResize()
		assert.are_not.equal(blur, blurs.buildmenu)
	end)
end)

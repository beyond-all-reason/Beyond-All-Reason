local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local FACTORY, TANK, SCOUT, SHIP = 1, 2, 3, 4

describe("Build bar", function()
	local widget, gameRules, teamRules, myTeamID, guiHidden

	local function returns(...)
		local values = { ... }
		return function()
			return unpack(values)
		end
	end
	local noop = function() end

	before_each(function()
		widget, gameRules, teamRules, myTeamID, guiHidden = {}, {}, { [0] = {}, [1] = {} }, 0, false
		local unitDefs = {}
		for id = FACTORY, SHIP do
			unitDefs[id] = setmetatable({ isFactory = id == FACTORY }, {
				__index = function(_, key)
					return key == "buildOptions" and (id == FACTORY and { TANK, SCOUT } or {}) or nil
				end,
			})
		end
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveWidget = noop },
			WG = {
				FlowUI = { elementPadding = 4, elementCorner = 4, Draw = {} },
				fonts = { getFont = noop },
				buildmenu = { getOrder = returns({ SHIP, SCOUT, TANK }) },
				topbar = { showingQuit = returns(true) },
			},
			BAR = { Utilities = { Color = { GetAnonymousTeamColor = returns(1, 0, 0) } } },
			UnitDefs = unitDefs,
			Game = { mapX = 8, mapY = 8 },
			GL = {},
			gl = setmetatable({ R2tHelper = {} }, { __index = returns(noop) }),
			includes = { ["gamedata/icontypes.lua"] = {}, ["luaui/Include/minimap_utils.lua"] = {} },
			Spring = {
				GetConfigFloat = returns(1),
				GetGameFrame = returns(0),
				GetGameRulesParam = function(name)
					return gameRules[name]
				end,
				GetModOptions = returns({}),
				GetLocalTeamID = function()
					return myTeamID
				end,
				GetTeamRulesParam = function(teamID, name)
					return teamRules[teamID][name]
				end,
				GetTeamUnits = returns({ 7 }),
				GetUnitDefID = returns(FACTORY),
				GetViewGeometry = returns(1920, 1080),
				IsGUIHidden = function()
					return guiHidden
				end,
			},
		})
		setmetatable(env.Spring, { __index = returns(noop) }) -- the calls whose result no test looks at
		SpecEnv.include(env, "luaui/Widgets/gui_buildbar.lua")
	end)

	local function shownOptions()
		local i, name, value = 0, nil, nil
		repeat
			i = i + 1
			name, value = debug.getupvalue(widget.MetaUnitAdded, i)
		until name == "facs" or not name
		return value[1].buildList
	end

	it("lists a factory's build options in the build menu's order, as changed for the player's team", function()
		teamRules[1].dynamic_build_options = "1:2:0"
		widget:Initialize()
		assert.are.same({ SCOUT, TANK }, shownOptions())

		widget:BuildOptionsChanged(FACTORY, SHIP, true)
		assert.are.same({ SHIP, SCOUT, TANK }, shownOptions())
		widget:BuildOptionsChanged(FACTORY, SCOUT, false, 0)
		assert.are.same({ SHIP, TANK }, shownOptions())
		widget:BuildOptionsChanged(FACTORY, TANK, false, 1)
		widget:BuildOptionsChanged(TANK, SHIP, true)
		assert.are.same({ SHIP, TANK }, shownOptions())

		gameRules.dynamic_build_options = "1:4:1"
		myTeamID = 1
		widget:Update(0)
		assert.are.same({ SHIP, SCOUT }, shownOptions())
	end)

	it("takes no clicks while the interface is hidden", function()
		widget:Initialize()
		local i, name = 0, nil
		repeat
			i = i + 1
			name = debug.getupvalue(widget.MousePress, i)
		until name == "hoveredFac" or not name
		debug.setupvalue(widget.MousePress, i, 0)
		assert.is_true(widget:MousePress(5, 5, 1))
		guiHidden = true
		assert.is_false(widget:MousePress(5, 5, 1))
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Build menu", function()
	---@type any, any, any, any, any, any, any, any
	local env, widget, WG, printed, clock, selection, queued, isSpec

	local noop = function() end
	local returns = function(...)
		local values = { ... }
		return function()
			return unpack(values)
		end
	end

	local LAB, TANK, SCOUT = 1, 2, 3
	local LAB_A, LAB_B = 11, 12

	local function draw(frames)
		printed = {}
		for _ = 1, frames or 5 do -- unit pictures are loaded before the menu is drawn
			widget:Update(0.01)
			widget:DrawScreen()
		end
		return table.concat(printed, "\n")
	end

	local function select(unitID)
		selection = { unitID }
		widget:SelectionChanged(selection)
		clock = clock + 1
	end

	before_each(function()
		widget, printed, clock, selection, isSpec = {}, {}, 100, {}, false
		queued = { [LAB_A] = 3, [LAB_B] = 7 }

		local defs = {}
		for unitDefID, buildOptions in pairs({ [LAB] = { TANK, SCOUT }, [TANK] = {}, [SCOUT] = {} }) do
			defs[unitDefID] = {
				name = "unit" .. unitDefID,
				customParams = {},
				maxWeaponRange = 0,
				extractsMetal = 0,
				energyCost = 1,
				metalCost = 1,
				buildSpeed = buildOptions[1] and 100 or 0,
				buildOptions = buildOptions,
				isFactory = buildOptions[1] ~= nil,
				translatedHumanName = "unit" .. unitDefID,
				translatedTooltip = "unit" .. unitDefID,
			}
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
			minimap = { getHeight = returns(100) },
			FlowUI = {
				elementMargin = 5,
				elementPadding = 4,
				elementCorner = 4,
				Draw = setmetatable({}, { __index = returns(noop) }),
			},
		}

		local stubs = { ["gamedata/icontypes"] = {}, ["luaui/configs/buildmenu_sorting"] = {} }
		env = SpecEnv.new({
			widget = widget,
			WG = WG,
			UnitDefs = defs,
			tracy = { ZoneBeginN = noop, ZoneEnd = noop },
			CMD = { BUILD = 0 },
			GameCMD = { STOP_PRODUCTION = 2 },
			GL = {},
			Game = { gameID = "game" },
			math = {
				clamp = function(value, low, high)
					return math.min(math.max(value, low), high)
				end,
			},
			os = {
				clock = function()
					return clock
				end,
			},
			widgetHandler = { RegisterUnitCommand = noop, IsWidgetKnown = returns(false) },
			require = function(path)
				return stubs[path] or env.VFS.Include(path .. ".lua")
			end,
			gl = setmetatable({
				CreateTexture = returns("tex"),
				Texture = returns(true),
				R2tHelper = {
					RenderInRect = function(_, _, _, _, _, fill)
						fill()
					end,
					BlendTexRect = noop,
				},
			}, { __index = returns(noop) }),
			Spring = {
				GetViewGeometry = returns(1920, 1080),
				GetConfigFloat = returns(1),
				GetModKeyState = returns(false, false, false, false),
				GetMouseState = returns(-1, -1, false, false, false),
				GetGameFrame = returns(100),
				GetGameSeconds = returns(10),
				GetLocalTeamID = returns(0),
				GetSpectatingState = function()
					return isSpec
				end,
				GetTeamRulesParam = noop,
				GetTeamRulesParams = returns({}),
				GetGameRulesParam = returns(""),
				GetModOptions = returns({}),
				GetSelectedUnits = function()
					return selection
				end,
				GetSelectedUnitsCount = function()
					return #selection
				end,
				IsUnitSelected = returns(true),
				GetUnitDefID = returns(LAB),
				GetUnitIsBuilding = noop,
				GetUnitIsBeingBuilt = returns(false, 1),
				GetActiveCommand = returns(0),
				GetActiveCmdDescs = function()
					local count = queued[selection[1]]
					return {
						{ id = -TANK, name = "tank", action = "buildunit_tank", params = { tostring(count) } },
						{ id = -SCOUT, name = "scout", action = "buildunit_scout", params = {} },
					}
				end,
				IsGodModeEnabled = returns(false),
				SetMouseCursor = noop,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_buildmenu.lua")
		widget:Initialize()
	end)

	local function queueNumber(count)
		return "\255\190\255\190" .. count
	end

	it("shows the queue of the lab that is selected, also after one of the same type", function()
		select(LAB_A)
		assert.is_truthy(draw():find(queueNumber(3), 1, true))
		select(LAB_B)
		assert.is_truthy(draw():find(queueNumber(7), 1, true))
	end)

	it("shows the queue number an order left, right after a refresh", function()
		select(LAB_A)
		draw()
		widget:UnitCommand(LAB_A, LAB, 0, -TANK) -- the click refreshes before the order went through
		clock = clock + 1
		draw()
		queued[LAB_A] = 4
		clock = clock + 0.02
		widget:UnitCommand(LAB_A, LAB, 0, -TANK)
		assert.is_truthy(draw():find(queueNumber(4), 1, true))
	end)

	it("follows the max height setting right away", function()
		WG.buildmenu.setMaxPosY(0.66)
		local low = WG.buildmenu.getSize()
		WG.buildmenu.setMaxPosY(0.8)
		local high = WG.buildmenu.getSize()
		assert.is_true(math.abs(low - 0.66) < 0.002)
		assert.is_true(math.abs(high - 0.8) < 0.002)
	end)

	it("closes for a player who turns spectator before the start", function()
		env.Spring.GetGameFrame = returns(0)
		env.widgetHandler.actionHandler = { AddAction = noop }
		SpecEnv.include(env, "luaui/Widgets/gui_buildmenu.lua")
		widget:Initialize()
		select(LAB_A)
		widget:Update(0.01)
		assert.is_true(WG.buildmenu.getIsShowing())
		isSpec = true
		widget:PlayerChanged(0)
		select() -- the pregame selection widget releases the builder
		widget:Update(0.01)
		assert.is_false(WG.buildmenu.getIsShowing())
	end)
end)

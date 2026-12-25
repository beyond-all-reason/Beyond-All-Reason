local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MOVE, FIGHT, GUARD, ATTACK = 10, 16, 25, 20

describe("Custom Formations", function()
	local widget ---@type table<string, any>
	local env ---@type table<string, any>
	local given ---@type table[]
	local formation ---@type table[]
	---@type any, any, any, any, any, any
	local selection, active, default, target, shift, queues

	local function select(units)
		selection = units
		widget:SelectionChanged(units)
	end

	before_each(function()
		given, formation, queues = {}, {}, {}
		selection, active, default, target, shift = { 1 }, nil, MOVE, nil, false
		widget = {}
		env = SpecEnv.new({
			widget = widget,
			WG = {},
			gl = {},
			GL = {},
			CMD = {
				INSERT = 1,
				MOVE = MOVE,
				PATROL = 15,
				FIGHT = FIGHT,
				ATTACK = ATTACK,
				AREA_ATTACK = 21,
				GUARD = GUARD,
				LOAD_UNITS = 75,
				UNLOAD_UNITS = 80,
				UNLOAD_UNIT = 81,
				RECLAIM = 90,
				MANUALFIRE = 105,
				RESTORE = 110,
				RESURRECT = 125,
				CAPTURE = 130,
				OPT_ALT = 128,
				OPT_CTRL = 64,
				OPT_META = 4,
				OPT_SHIFT = 32,
				OPT_RIGHT = 16,
			},
			GameCMD = { UNIT_SET_TARGET = 34923, MANUAL_LAUNCH = 32102 },
			Game = { maxUnits = 32000, mapSizeX = 8000, mapSizeZ = 8000 },
			widgetHandler = {
				widgets = {},
				UpdateWidgetCallIn = function() end,
				CommandNotify = function(_, id, params)
					given[#given + 1] = { id, params }
					return true
				end,
			},
			Spring = {
				GetConfigInt = function()
					return 1
				end,
				GetSelectedUnits = function()
					return selection
				end,
				GetSelectedUnitsCount = function()
					return #selection
				end,
				GetActiveCommand = function()
					return active and 1 or nil, active
				end,
				SetActiveCommand = function() end,
				GetDefaultCommand = function()
					return 1, default
				end,
				FindUnitCmdDesc = function()
					return 1
				end,
				GetModKeyState = function()
					return false, false, false, shift
				end,
				GetInvertQueueKey = function()
					return false
				end,
				IsAboveMiniMap = function()
					return false
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetUnitPosition = function(unitID)
					return unitID * 100, 0, 0
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local queue = queues[unitID] or {}
					local cmd = queue[index > 0 and index or #queue + 1 + index]
					if cmd then
						return cmd[1], 0, index, unpack(cmd, 2)
					end
				end,
				TraceScreenRay = function(x, y, onlyCoords)
					if target and not onlyCoords then
						return "unit", target
					end
					return "ground", { x, 0, y }
				end,
				GiveOrderArrayToUnitArray = function(units, orders)
					for i = 1, #units do
						formation[#formation + 1] = { units[i], orders[i][1], orders[i][2] }
					end
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_customformations2.lua")
		widget:Initialize()
	end)

	local function rightClickEnemy()
		default, target = ATTACK, 50
		assert.is_true(widget:MousePress(100, 100, 3))
		widget:MouseRelease(100, 100, 3)
		assert.same({ { ATTACK, { 50 } } }, given)
		given = {}
	end

	it("draws a fight path after a right click on an enemy", function()
		rightClickEnemy()
		active, target = FIGHT, nil
		assert.is_true(widget:MousePress(100, 100, 3))
		widget:MouseMove(200, 100, 100, 0, 3)
		widget:MouseMove(300, 100, 100, 0, 3)
		assert.equal(2, #given)
		assert.equal(FIGHT, given[1][1])
	end)

	it("gives the fight formation when it is released over that enemy", function()
		select({ 1, 2 })
		rightClickEnemy()
		active, target = FIGHT, nil
		assert.is_true(widget:MousePress(100, 100, 3))
		widget:MouseMove(300, 100, 200, 0, 3)
		target = 50
		widget:MouseRelease(400, 100, 3)
		assert.same({}, given)
		assert.equal(2, #formation)
		assert.equal(FIGHT, formation[1][2])
	end)

	it("gives a formation after a path was cancelled with the left button", function()
		assert.is_true(widget:MousePress(100, 100, 3))
		widget:MouseMove(200, 100, 100, 0, 3)
		assert.equal(1, #given)
		widget:MousePress(200, 100, 1)
		widget:MouseRelease(200, 100, 1)
		widget:MouseRelease(200, 100, 3)
		given = {}
		select({ 1, 2 })
		assert.is_true(widget:MousePress(100, 100, 3))
		widget:MouseMove(200, 100, 100, 0, 3)
		widget:MouseMove(300, 100, 100, 0, 3)
		widget:MouseRelease(300, 100, 3)
		assert.same({}, given)
		assert.equal(2, #formation)
	end)

	it("starts a shifted line from where each queue ends", function()
		select({ 1, 2 })
		shift = true
		-- crossed: unit 1 ends on the right through a target, unit 2 on the left with a wait behind it
		queues[1] = { { MOVE, 0, 0, 0 }, { GUARD, 40 } }
		queues[2] = { { MOVE, 0, 0, 0 }, { 5 } }
		assert.is_true(widget:MousePress(0, 0, 3))
		widget:MouseMove(4000, 0, 4000, 0, 3)
		assert.same({ [1] = { 4000, 0, 0 }, [2] = { 0, 0, 0 } }, env.WG.customformations.GetFormationOrders())
	end)
end)

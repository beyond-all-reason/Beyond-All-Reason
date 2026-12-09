---@diagnostic disable: undefined-field
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local widgetPath = "luaui/Widgets/cmd_customformations2.lua"

describe("CustomFormations2 water height handling", function()
	---@type table<string, any>
	local widget
	---@type table<string, any>
	local env
	---@type fun(x: number, z: number): number
	local groundHeight
	---@type integer
	local activeCmd
	---@type integer[]
	local selectedUnits
	---@type fun(mx: number, my: number): number[]
	local tracePos
	---@type { cmdID: integer, params: number[], opts: integer }[]
	local singleOrders
	---@type { unitID: integer, cmdID: integer, params: number[], opts: integer }[]
	local batchOrders

	local function loadWidget()
		singleOrders = {}
		batchOrders = {}
		widget = {}
		local wg = {}

		local cmdTable = {
			MOVE = 10,
			FIGHT = 16,
			ATTACK = 20,
			PATROL = 15,
			UNLOAD_UNIT = 80,
			UNLOAD_UNITS = 81,
			RECLAIM = 90,
			RESTORE = 110,
			RESURRECT = 125,
			CAPTURE = 130,
			MANUALFIRE = 105,
			LOAD_UNITS = 75,
			GUARD = 25,
			AREA_ATTACK = 21,
			INSERT = 1,
			OPT_ALT = 128,
			OPT_CTRL = 64,
			OPT_META = 4,
			OPT_SHIFT = 32,
			OPT_RIGHT = 16,
		}

		local noop = function() end

		env = SpecEnv.new({
			widget = widget,
			WG = wg,
			widgetHandler = {
				widgets = {},
				UpdateWidgetCallIn = noop,
				RemoveWidgetCallIn = noop,
				CommandNotify = function()
					return false
				end,
			},
			CMD = cmdTable,
			GameCMD = {
				UNIT_SET_TARGET = 34923,
				MANUAL_LAUNCH = 34925,
			},
			Game = {
				mapSizeX = 4096,
				mapSizeZ = 4096,
				maxUnits = 32000,
			},
			GL = {},
			gl = {},
			Spring = {
				GetSelectedUnits = function()
					return selectedUnits
				end,
				GetSelectedUnitsCount = function()
					return #selectedUnits
				end,
				GetConfigInt = function()
					return 0
				end,
				GetActiveCommand = function()
					return 1, activeCmd
				end,
				SetActiveCommand = noop,
				GetDefaultCommand = function()
					return 1, cmdTable.MOVE
				end,
				FindUnitCmdDesc = function()
					return 1
				end,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetInvertQueueKey = function()
					return false
				end,
				IsAboveMiniMap = function()
					return false
				end,
				GiveOrder = function(cmdID, cmdParams, cmdOpts)
					singleOrders[#singleOrders + 1] = {
						cmdID = cmdID,
						params = cmdParams,
						opts = cmdOpts,
					}
				end,
				GiveOrderArrayToUnitArray = function(unitArr, orderArr)
					for i = 1, #unitArr do
						batchOrders[#batchOrders + 1] = {
							unitID = unitArr[i],
							cmdID = orderArr[i][1],
							params = orderArr[i][2],
							opts = orderArr[i][3],
						}
					end
				end,
				GetUnitPosition = function(uID)
					return uID * 100, 0, 100
				end,
				GetGroundHeight = function(x, z)
					return groundHeight(x, z)
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				TraceScreenRay = function(mx, my)
					return "ground", tracePos(mx, my)
				end,
				SendLuaRulesMsg = noop,
			},
			includes = {
				["luaui/Include/minimap_utils.lua"] = {
					getCurrentMiniMapRotationOption = function()
						return 0
					end,
					ROTATION = { DEG_0 = 0, DEG_90 = 1, DEG_180 = 2, DEG_270 = 3 },
				},
			},
		})

		SpecEnv.include(env, widgetPath)
		widget:Initialize()
	end

	before_each(function()
		groundHeight = function()
			return -42
		end
		tracePos = function(mx, my)
			return { mx, 0, my }
		end
		selectedUnits = { 1, 2, 3 }
		loadWidget()
		activeCmd = env.CMD.ATTACK
	end)

	it("uses sea floor height for multi-unit line attack over water", function()
		assert.is_true(widget:MousePress(100, 200, 3))
		widget:MouseMove(250, 200, 150, 0, 3)
		assert.is_true(widget:MouseRelease(400, 200, 3))

		assert.equal(3, #batchOrders)
		for i = 1, #batchOrders do
			assert.equal(env.CMD.ATTACK, batchOrders[i].cmdID)
			assert.equal(-42, batchOrders[i].params[2])
		end
	end)

	it("keeps water surface height for multi-unit line move over water", function()
		activeCmd = env.CMD.MOVE
		assert.is_true(widget:MousePress(100, 200, 3))
		widget:MouseMove(250, 200, 150, 0, 3)
		assert.is_true(widget:MouseRelease(400, 200, 3))

		assert.equal(3, #batchOrders)
		for i = 1, #batchOrders do
			assert.equal(env.CMD.MOVE, batchOrders[i].cmdID)
			assert.equal(0, batchOrders[i].params[2])
		end
	end)

	it("uses sea floor height for single-unit drag line attack over water", function()
		selectedUnits = { 1 }
		widget:SelectionChanged(selectedUnits)

		assert.is_true(widget:MousePress(100, 200, 3))
		widget:MouseMove(200, 200, 100, 0, 3)
		widget:MouseMove(300, 200, 100, 0, 3)
		assert.is_true(widget:MouseRelease(300, 200, 3))

		assert.equal(2, #singleOrders)
		for i = 1, #singleOrders do
			assert.equal(env.CMD.ATTACK, singleOrders[i].cmdID)
			assert.equal(-42, singleOrders[i].params[2])
		end
	end)

	it("keeps water surface height for single-unit drag line move over water", function()
		selectedUnits = { 1 }
		widget:SelectionChanged(selectedUnits)
		activeCmd = env.CMD.MOVE

		assert.is_true(widget:MousePress(100, 200, 3))
		widget:MouseMove(200, 200, 100, 0, 3)
		assert.is_true(widget:MouseRelease(200, 200, 3))

		assert.equal(1, #singleOrders)
		local order = assert(singleOrders[1])
		assert.equal(env.CMD.MOVE, order.cmdID)
		assert.equal(0, order.params[2])
	end)

	it("uses sea floor height for external single-unit attack path nodes over water", function()
		selectedUnits = { 1 }
		widget:SelectionChanged(selectedUnits)

		assert.is_true(env.WG.customformations.StartFormation({ 100, 0, 200 }, env.CMD.ATTACK, false))
		env.WG.customformations.AddFormationNode({ 200, 0, 200 })
		env.WG.customformations.AddFormationNode({ 300, 0, 200 })

		assert.equal(1, #singleOrders)
		local order = assert(singleOrders[1])
		assert.equal(env.CMD.ATTACK, order.cmdID)
		assert.equal(-42, order.params[2])
	end)

	it("returns sea floor height from GetFormationOrders for attack over water", function()
		assert.is_true(widget:MousePress(100, 200, 3))
		widget:MouseMove(400, 200, 300, 0, 3)

		local orders = env.WG.customformations.GetFormationOrders()
		assert.is_table(orders)
		for _, uID in ipairs(selectedUnits) do
			assert.equal(-42, orders[uID][2])
		end
	end)
end)

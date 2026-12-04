local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Default Target Click", function()
	local circleKey, boxKey = "MouseDragCircleCommandThreshold", "MouseDragBoxCommandThreshold"
	local env ---@type table<string, any>
	local config ---@type table<string, integer>
	local configReads, kind, order, command
	local cursor, scale

	before_each(function()
		config = { [circleKey] = 4, [boxKey] = 16, MouseDragFrontCommandThreshold = 30 }
		configReads, command = 0, 40
		cursor, scale = "Move", 0.75
		local function noop() end
		env = SpecEnv.new({
			widget = {},
			widgetHandler = { IsAbove = noop, CommandNotify = noop },
			CMD = { OPT_RIGHT = 16, MOVE = 10 },
			CMDTYPE = {
				ICON_UNIT_OR_AREA = 1,
				ICON_UNIT_FEATURE_OR_AREA = 2,
				ICON_AREA = 3,
				ICON_UNIT_OR_RECTANGLE = 4,
				ICON_FRONT = 5,
			},
			Spring = {
				GetConfigInt = function(key)
					configReads = configReads + 1
					return config[key]
				end,
				GetSelectedUnitsCount = function()
					return 1
				end,
				GetSpectatingState = noop,
				GetActiveCommand = noop,
				IsAboveMiniMap = noop,
				GetActiveCmdDesc = function()
					return { cursor = "Repair", params = {} }
				end,
				GetMouseCursor = function()
					return cursor, scale
				end,
				SetMouseCursor = function(name, size)
					cursor, scale = name, size
				end,
				GetModKeyState = noop,
				GetInvertQueueKey = noop,
				GetDefaultCommand = function()
					return 1, command, kind
				end,
				TraceScreenRay = function(x, y, ground)
					if ground then
						return "ground", { x, 0, y }
					end
					return "unit", 32
				end,
				GetGroundHeight = function(x, z)
					return x - z
				end,
				GetUnitIsDead = function()
					return false
				end,
				GiveOrder = function(_, params)
					order = params
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_default_target_click.lua")
	end)

	it("uses the current circle or box setting at the start of each gesture", function()
		local function press(commandType)
			kind, order = commandType, nil
			assert.is_true(env.widget:MousePress(0, 0, 3))
		end
		local function release(expected)
			env.widget:MouseRelease(10, 0, 3)
			assert.same(expected, order)
		end
		local circle, box = env.CMDTYPE.ICON_UNIT_OR_AREA, env.CMDTYPE.ICON_UNIT_OR_RECTANGLE
		press(box)
		release({ 32 })
		press(circle)
		config[circleKey], config[boxKey] = 20, 8
		env.widget:SettingChanged(circleKey)
		env.widget:SettingChanged(boxKey)
		release({ 0, 0, 0, 10 })
		press(circle)
		release({ 32 })
		press(box)
		release({ 0, 0, 0, 10, 0, 0 })
		assert.equal(5, configReads)
	end)

	it("anchors a short move at press and uses the two endpoints of a front in drag order", function()
		kind, command = env.CMDTYPE.ICON_FRONT, env.CMD.MOVE
		assert.is_true(env.widget:MousePress(10, 20, 3))
		env.widget:MouseRelease(40, 20, 3)
		assert.same({ 10, 0, 20 }, order)

		config.MouseDragFrontCommandThreshold = 8
		env.widget:SettingChanged("MouseDragFrontCommandThreshold")
		assert.is_true(env.widget:MousePress(10, 20, 3))
		env.widget:MouseRelease(30, 10, 3)
		assert.same({ 20, 5, 15, 30, 0, 10 }, order)

		assert.is_true(env.widget:MousePress(30, 10, 3))
		env.widget:MouseMove(45, 30)
		env.widget:MouseRelease(10, 20, 3)
		assert.same({ 20, 5, 15, 10, 0, 20 }, order)
	end)

	it("projects a front ending beyond the terrain onto the press height", function()
		kind, command = env.CMDTYPE.ICON_FRONT, env.CMD.MOVE
		assert.is_true(env.widget:MousePress(10, 20, 3))
		env.Spring.TraceScreenRay = function(_, _, _, _, includeSky, ignoreWater, planeHeight)
			assert.is_true(includeSky)
			assert.is_true(ignoreWater)
			assert.equal(0, planeHeight)
			return "sky", { -1, -1, -1, 90, 0, 40 }
		end
		env.widget:MouseRelease(90, 40, 3)
		assert.same({ 50, 20, 30, 90, 0, 40 }, order)
	end)

	it("shows the pressed command until release even when the hover cursor changes", function()
		kind = env.CMDTYPE.ICON_UNIT_OR_AREA
		assert.is_true(env.widget:MousePress(0, 0, 3))
		env.widgetHandler.mouseOwner = env.widget
		cursor, scale = "Reclaim", 1
		env.widget:DrawScreen()
		assert.equal("Repair", cursor)
		assert.equal(0.75, scale)
		env.widget:MouseRelease(0, 0, 3)
		cursor = "Reclaim"
		env.widget:DrawScreen()
		assert.equal("Reclaim", cursor)
	end)
end)

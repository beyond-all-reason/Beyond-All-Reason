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
		kind, order = nil, nil
		cursor, scale = "Move", 0.75
		local function noop() end
		env = SpecEnv.new({
			widget = {},
			WG = {},
			widgetHandler = { IsAbove = noop, CommandNotify = noop },
			CMD = { OPT_RIGHT = 16, OPT_ALT = 128, OPT_CTRL = 64, OPT_META = 4, OPT_SHIFT = 32, MOVE = 10 },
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
				GetMouseState = function()
					return 10, 20, false, false, false, false, false
				end,
				GetGatherMode = function()
					return 0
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
		env.widget:Initialize()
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
		assert.equal(6, configReads)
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

	it("restores engine hover when only the setter is available", function()
		env.widget:Shutdown()
		local engineHover = true
		env.Spring.SetDefaultCommandCursorEnabled = function(enabled)
			engineHover = enabled
		end
		env.widget:Initialize()
		assert.is_false(engineHover)
		env.WG.defaultCommandMouse.UpdateHover()
		assert.equal("Repair", cursor)
		env.widget:Shutdown()
		assert.is_true(engineHover)
	end)

	it("restores the previous engine hover setting on shutdown", function()
		env.widget:Shutdown()
		local engineHover
		env.Spring.GetDefaultCommandCursorEnabled = function()
			return engineHover
		end
		env.Spring.SetDefaultCommandCursorEnabled = function(enabled)
			engineHover = enabled
		end
		for _, initial in ipairs({ false, true }) do
			engineHover = initial
			env.widget:Initialize()
			assert.is_false(engineHover)
			env.widget:Shutdown()
			assert.equal(initial, engineHover)
		end
	end)

	it("updates the world cursor under a stationary pointer without issuing an order", function()
		local reads = 0
		env.Spring.GetActiveCmdDesc = function()
			reads = reads + 1
			return command == 20 and { cursor = "Attack" } or { cursor = "", name = "Move" }
		end
		for _, sample in ipairs({ { 10, "Move" }, { 20, "Attack" }, { 20, "Attack" }, { 10, "Move" } }) do
			command, cursor = sample[1], "Wait"
			env.WG.defaultCommandMouse.UpdateHover()
			assert.equal(sample[2], cursor)
			assert.equal(0.75, scale)
		end
		assert.is_nil(order)
		assert.equal(3, reads)
		env.Spring.GetGatherMode = function()
			return 1
		end
		env.WG.defaultCommandMouse.UpdateHover()
		assert.equal("GatherWait", cursor)
		env.Spring.GetDefaultCommand = function()
			return 0
		end
		cursor = "UI"
		env.WG.defaultCommandMouse.UpdateHover()
		assert.equal("UI", cursor)
	end)

	it("keeps the click target when formations accept a gesture and cancels a drag on selection change", function()
		local moves, cancels, releases = 0, 0, 0
		env.WG.customformations = {
			BeginWorldFormation = function()
				return true, 32
			end,
			UpdateWorldFormation = function()
				moves = moves + 1
			end,
			EndWorldFormation = function()
				releases = releases + 1
			end,
			CancelFormation = function()
				cancels = cancels + 1
			end,
		}
		kind, command = env.CMDTYPE.ICON_UNIT_OR_AREA, 20
		assert.is_true(env.widget:MousePress(0, 0, 3))
		env.widget:MouseMove(2, 0, 2, 0)
		env.widget:MouseRelease(2, 0, 3)
		assert.same({ 32 }, order)
		assert.same({ 0, 1, 0 }, { moves, cancels, releases })

		order = nil
		assert.is_true(env.widget:MousePress(0, 0, 3))
		env.widget:MouseMove(60, 0, 60, 0)
		env.widget:SelectionChanged()
		assert.is_false(env.widget:MouseRelease(60, 0, 3))
		assert.is_nil(order)
		assert.same({ 1, 2, 0 }, { moves, cancels, releases })
	end)

	it("issues the pressed target with the modifiers held at release", function()
		local keys = { alt = true, meta = true } ---@type table<string, boolean?>
		env.Spring.GetModKeyState = function()
			return keys.alt == true, keys.ctrl == true, keys.meta == true, keys.shift == true
		end
		local notified, issued
		env.widgetHandler.CommandNotify = function(_, _, _, options)
			notified = options
		end
		env.Spring.GiveOrder = function(id, params, coded)
			issued = { id, params, coded }
		end
		kind = env.CMDTYPE.ICON_UNIT_OR_AREA
		local function releaseWith(releaseKeys, queued, mask)
			assert.is_true(env.widget:MousePress(10, 20, 3))
			keys = releaseKeys
			env.widget:MouseRelease(10, 20, 3)
			assert.same({
				right = true,
				alt = keys.alt == true,
				ctrl = keys.ctrl == true,
				meta = keys.meta == true,
				shift = queued,
				coded = mask,
			}, notified)
			assert.same({ command, { 32 }, mask }, issued)
		end
		local cmd = env.CMD
		releaseWith({ ctrl = true, shift = true }, true, cmd.OPT_RIGHT + cmd.OPT_CTRL + cmd.OPT_SHIFT)
		releaseWith({ alt = true, meta = true }, false, cmd.OPT_RIGHT + cmd.OPT_ALT + cmd.OPT_META)
		env.Spring.GetInvertQueueKey = function()
			return true
		end
		releaseWith({ shift = true }, false, cmd.OPT_RIGHT)
		releaseWith({}, true, cmd.OPT_RIGHT + cmd.OPT_SHIFT)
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

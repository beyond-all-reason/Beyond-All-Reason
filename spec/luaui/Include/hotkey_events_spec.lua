-- Which bound action a key press invoked (luaui/Include/hotkey_events.lua), against a stand-in for the
-- engine's active command, command descriptions and own actions.

local HotkeyEvents = require("luaui/Include/hotkey_events")

local ATTACK, STOP, FIRESTATE, BUILD_MEX = 20, 0, 45, -162

describe("hotkey_events", function()
	local hotkeys ---@type HotkeyEvents
	local said ---@type string[]
	local active ---@type integer? the active command's id
	local spectating ---@type boolean
	local descs = {
		[ATTACK] = { action = "attack" },
		[STOP] = { action = "stop" },
		[FIRESTATE] = { action = "firestate" },
		[BUILD_MEX] = { action = "buildunit_armmex" },
	}

	local function bound(...)
		local actions = {}
		for i, line in ipairs({ ... }) do
			local command, extra = line:match("^(%S+)%s*(.*)$")
			actions[i] = { command = command, extra = extra }
		end
		return actions
	end

	-- a press nothing in LuaUI took, or one a widget's handler took (taken: its place in the list)
	local function press(actions, taken)
		hotkeys.keyDown()
		hotkeys.pressed(actions, taken and actions[taken])
	end

	before_each(function()
		said, active, spectating = {}, nil, false
		hotkeys = HotkeyEvents.new(function(action)
			said[#said + 1] = action
		end, {
			GetActiveCommand = function()
				return active or 0, active
			end,
			-- (the stand-in's index is the command's id)
			GetActiveCmdDesc = function(index)
				return descs[index]
			end,
			GetCmdDescIndex = function(cmdID)
				return descs[cmdID] and cmdID
			end,
			GetSpectatingState = function()
				return spectating
			end,
			-- (as the engine lists them: from 0, in its own spelling)
			GetUICommands = function()
				return { [0] = { command = "Group" }, { command = "SpecTeam" }, { command = "Select" } }
			end,
		})
	end)

	it("says the action a widget's handler took, at once, and none of the others bound", function()
		press(bound("gridmenu_key 2 1", "attack"), 1)
		assert.are.same({ "gridmenu_key 2 1" }, said)
		hotkeys.update()
		assert.are.same({ "gridmenu_key 2 1" }, said)
	end)

	it("says the command that became active by the next Update", function()
		press(bound("gridmenu_key 2 1", "attack"))
		active = ATTACK
		assert.are.same({}, said)
		hotkeys.update()
		assert.are.same({ "attack" }, said)
	end)

	it("says a command a widget's handler made active, by its own name", function()
		hotkeys.keyDown()
		active = BUILD_MEX -- (the grid menu sets it inside its handler)
		hotkeys.pressed(bound("gridmenu_key 1 1"), { command = "gridmenu_key", extra = "1 1" })
		hotkeys.update()
		assert.are.same({ "gridmenu_key 1 1", "buildunit_armmex" }, said)
	end)

	it("says the one of several commands on a key that the engine picked", function()
		press(bound("buildunit_armmex", "buildunit_armsolar", "buildunit_armwin"))
		active = BUILD_MEX
		hotkeys.update()
		assert.are.same({ "buildunit_armmex" }, said)
	end)

	it("says a command given at once, as the press bound it", function()
		press(bound("stopproduction", "stop"))
		hotkeys.commandGiven(STOP)
		hotkeys.update()
		assert.are.same({ "stop" }, said)
		press(bound("firestate 2"))
		hotkeys.commandGiven(FIRESTATE)
		hotkeys.update()
		assert.are.same({ "stop", "firestate 2" }, said)
	end)

	it("takes a command the press has no binding for as some other input's", function()
		press(bound("group select 1"))
		hotkeys.commandGiven(STOP)
		active = ATTACK
		hotkeys.update()
		assert.are.same({ "group select 1" }, said)
	end)

	it("says the one action of the engine's own that it ran: the first bound", function()
		press(bound("gridmenu_key 2 1", "group select 1", "select AllMap++_ClearSelection_SelectAll+"))
		hotkeys.update()
		assert.are.same({ "group select 1" }, said)
	end)

	it("passes over an action the engine runs for a spectator only, unless the player is one", function()
		press(bound("specteam 0", "group select 1"))
		hotkeys.update()
		assert.are.same({ "group select 1" }, said)
		spectating = true
		press(bound("specteam 0", "group select 1"))
		hotkeys.update()
		assert.are.same({ "group select 1", "specteam 0" }, said)
	end)

	it("says an action of the engine's command panel before one of its action list", function()
		press(bound("group select 1", "buildspacing inc"))
		hotkeys.update()
		assert.are.same({ "buildspacing inc" }, said)
	end)

	it("says nothing for a press that left no trace and holds no action of the engine's", function()
		press(bound("gridmenu_key 2 1", "attack"))
		hotkeys.update()
		assert.are.same({}, said)
	end)

	it("says nothing when the engine found no taker and neither did LuaUI", function()
		press(bound("group select 1", "attack"))
		hotkeys.actionFallback("group select 1", false)
		hotkeys.actionFallback("attack", false)
		hotkeys.update()
		assert.are.same({}, said)
	end)

	it("says the action LuaUI ran as a text command when the engine found no taker", function()
		press(bound("gridmenu_key 2 1", "selector"))
		hotkeys.actionFallback("gridmenu_key 2 1", false)
		hotkeys.actionFallback("Selector", true)
		hotkeys.update()
		assert.are.same({ "selector" }, said)
	end)

	it("takes a line of another press's actions for no fallback", function()
		press(bound("group select 1"))
		hotkeys.actionFallback("luaui selector", true)
		hotkeys.update()
		assert.are.same({ "group select 1" }, said)
	end)

	it("says a command that is active already when its key is pressed again", function()
		active = ATTACK
		press(bound("group select 1", "attack"))
		hotkeys.update()
		assert.are.same({ "attack" }, said)
	end)

	it("says each action once for a press", function()
		press(bound("stop"))
		hotkeys.commandGiven(STOP)
		hotkeys.commandGiven(STOP)
		hotkeys.update()
		hotkeys.update()
		assert.are.same({ "stop" }, said)
	end)

	it("leaves a command to the click that came after the key", function()
		press(bound("stop", "buildunit_armmex"))
		hotkeys.mouse()
		active = BUILD_MEX
		hotkeys.commandGiven(STOP)
		hotkeys.update()
		assert.are.same({}, said)
	end)

	it("ends a press's turn when the next key goes down before an Update", function()
		press(bound("group select 1"))
		press(bound("attack"))
		active = ATTACK
		hotkeys.update()
		assert.are.same({ "group select 1", "attack" }, said)
	end)

	it("takes no command for a press a widget's handler took", function()
		press(bound("gridmenu_key 1 1", "stop"), 1)
		hotkeys.commandGiven(STOP)
		hotkeys.update()
		assert.are.same({ "gridmenu_key 1 1" }, said)
	end)

	it("says a held action the press started, though nothing else took the key", function()
		local actions = bound("buildsplit", "unit_stats", "commandinsert prepend_between")
		hotkeys.keyDown()
		hotkeys.shared[1] = actions[2]
		hotkeys.pressed(actions)
		assert.are.same({ "unit_stats" }, said)
		hotkeys.actionFallback("buildsplit", false)
		hotkeys.update()
		assert.are.same({ "unit_stats" }, said)
	end)

	it("says a held action beside the command the key picked, and forgets it for the next press", function()
		local actions = bound("selectbox_same", "buildunit_armmex")
		hotkeys.keyDown()
		hotkeys.shared[1] = actions[1]
		hotkeys.pressed(actions)
		active = BUILD_MEX
		hotkeys.update()
		assert.are.same({ "selectbox_same", "buildunit_armmex" }, said)
		active = nil
		press(bound("attack"))
		hotkeys.actionFallback("attack", false)
		hotkeys.update()
		assert.are.same({ "selectbox_same", "buildunit_armmex" }, said)
	end)

	it("says nothing without a press", function()
		active = ATTACK
		hotkeys.commandGiven(STOP)
		hotkeys.actionFallback("attack", true)
		hotkeys.update()
		assert.are.same({}, said)
	end)
end)

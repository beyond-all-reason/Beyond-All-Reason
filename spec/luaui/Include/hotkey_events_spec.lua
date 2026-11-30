-- Which bound action a key press invoked (luaui/Include/hotkey_events.lua), against a stand-in for the
-- engine's active command and command descriptions.

local HotkeyEvents = require("luaui/Include/hotkey_events")

local ATTACK, STOP, FIRESTATE, BUILD_MEX = 20, 0, 45, -162

describe("hotkey_events", function()
	local hotkeys, said
	local active ---@type integer? the active command's id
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
		said, active = {}, nil
		hotkeys = HotkeyEvents.new(function(action)
			said[#said + 1] = action
		end, {
			GetActiveCommand = function()
				if active then
					return active, active
				end
				return 0
			end,
			-- (the stand-in's index is the command's id)
			GetActiveCmdDesc = function(index)
				return descs[index]
			end,
			GetCmdDescIndex = function(cmdID)
				return descs[cmdID] and cmdID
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

	it("says every bound action when the engine ran one and no command came of it", function()
		press(bound("group select 1", "specteam 0"))
		hotkeys.update()
		assert.are.same({ "group select 1", "specteam 0" }, said)
	end)

	it("says nothing when the engine hands the actions back unused", function()
		press(bound("gridmenu_key 2 1", "attack"))
		hotkeys.handedBack("gridmenu_key 2 1")
		hotkeys.handedBack("attack")
		hotkeys.update()
		assert.are.same({}, said)
	end)

	it("takes a line of another press's actions for no hand-back", function()
		press(bound("group select 1"))
		hotkeys.handedBack("luaui selector")
		hotkeys.update()
		assert.are.same({ "group select 1" }, said)
	end)

	it("says a command that is active already when its key is pressed again", function()
		active = ATTACK
		press(bound("attack"))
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
		press(bound("gridmenu_key 2 1"))
		hotkeys.handedBack("gridmenu_key 2 1")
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

	it("says a held action the press started, though the engine got its actions back unused", function()
		local actions = bound("buildsplit", "unit_stats", "commandinsert prepend_between")
		hotkeys.keyDown()
		hotkeys.held[1] = actions[2]
		hotkeys.pressed(actions)
		assert.are.same({ "unit_stats" }, said)
		hotkeys.handedBack("buildsplit")
		hotkeys.update()
		assert.are.same({ "unit_stats" }, said)
	end)

	it("says a held action beside the command the key picked, and forgets it for the next press", function()
		local actions = bound("selectbox_same", "buildunit_armmex")
		hotkeys.keyDown()
		hotkeys.held[1] = actions[1]
		hotkeys.pressed(actions)
		active = BUILD_MEX
		hotkeys.update()
		assert.are.same({ "selectbox_same", "buildunit_armmex" }, said)
		active = nil
		press(bound("attack"))
		hotkeys.handedBack("attack")
		hotkeys.update()
		assert.are.same({ "selectbox_same", "buildunit_armmex" }, said)
	end)

	it("says nothing without a press", function()
		active = ATTACK
		hotkeys.commandGiven(STOP)
		hotkeys.handedBack("attack")
		hotkeys.update()
		assert.are.same({}, said)
	end)
end)

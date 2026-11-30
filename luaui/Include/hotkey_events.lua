-- Which bound action a key press invoked, for the "hotkey" interface events (barwidgets.lua "Interface events").
--
-- The engine names every action bound to the pressed keys, never the one it ran, so a press is explained by
-- the trace it leaves:
--   a widget's action handler took the key                              -> that action, at once
--   a widget's held action (one a key release ends) started             -> that action too, at once
--   a command became the active command by the next Update              -> that command
--   a command was given at once (CommandNotify)                         -> that command
--   none of these, and the engine did not hand the actions back unused  -> an engine action ran: all bound ones
--   the engine handed them back (its fallback through ConfigureLayout)  -> nothing ran: nothing said
-- A command is said as the press bound it ("firestate 2"), else by its own name ("buildunit_armmex" after a
-- grid key). Each action once per press.

local HotkeyEvents = {}

---@param say fun(action: string) told each invoked action, as bound: the command, a space, its extra text
---@param spring table Spring's GetActiveCommand, GetActiveCmdDesc and GetCmdDescIndex
function HotkeyEvents.new(say, spring)
	local hotkeys = {}
	local activeBefore = 0 -- the active command's id when the key went down (0: none)
	local bound ---@type table[]? the actions of the press being explained
	local explained = false -- a widget took it, a command came of it, or the engine handed it back
	local taken = false -- a widget's handler took it: the engine never saw the key
	local said = {} ---@type table<string, boolean>
	hotkeys.held = {} ---@type table[] filled by the action handler: the held actions the press started

	local function sayOnce(action)
		if not said[action] then
			said[action] = true
			say(action)
		end
	end

	local function asBound(action)
		local extra = action.extra
		return extra and extra ~= "" and (action.command .. " " .. extra) or action.command
	end

	local function sayCommand(desc)
		local name = desc and desc.action
		if not name or name == "" then
			return
		end
		explained = true
		for i = 1, #bound do
			if bound[i].command == name then
				sayOnce(asBound(bound[i]))
				return
			end
		end
		sayOnce(name)
	end

	---Each Update: what came of the press is known by now.
	function hotkeys.update()
		if not bound then
			return
		end
		local index, cmdID = spring.GetActiveCommand()
		if cmdID and cmdID ~= activeBefore then
			sayCommand(spring.GetActiveCmdDesc(index))
		end
		if not explained then
			for i = 1, #bound do
				sayOnce(asBound(bound[i]))
			end
		end
		bound = nil
	end

	---A key going down, before any handler runs: a widget's handler may set the active command itself.
	function hotkeys.keyDown()
		hotkeys.update() -- (a second key within one frame: the first one's turn ends here)
		local _, cmdID = spring.GetActiveCommand()
		activeBefore = cmdID or 0
		for i = #hotkeys.held, 1, -1 do
			hotkeys.held[i] = nil
		end
	end

	---The press went to the keybinds: a widget's handler took it, or nothing in LuaUI did.
	---@param actions table[] KeyPress's actions: { command, extra } each
	---@param takenAction table? the one a widget's handler took
	function hotkeys.pressed(actions, takenAction)
		bound, taken, explained = actions, takenAction ~= nil, takenAction ~= nil
		for action in pairs(said) do
			said[action] = nil
		end
		for i = 1, #hotkeys.held do
			sayOnce(asBound(hotkeys.held[i]))
		end
		if takenAction then
			sayOnce(asBound(takenAction))
		end
	end

	---CommandNotify: a command the engine gives at once (stop, on/off, a factory's build).
	---@param cmdID integer
	function hotkeys.commandGiven(cmdID)
		if bound and not taken then
			local index = spring.GetCmdDescIndex(cmdID)
			sayCommand(index and spring.GetActiveCmdDesc(index))
		end
	end

	---ConfigureLayout: the engine hands a press's action lines to LuaUI when nothing ran one of them.
	---@param line string
	function hotkeys.handedBack(line)
		if bound and not explained then
			local command = line:match("^%s*(%S+)")
			command = command and command:lower()
			for i = 1, #bound do
				if bound[i].command == command then
					explained = true
					return
				end
			end
		end
	end

	---A mouse button going down or up: a command that follows is the click's doing.
	function hotkeys.mouse()
		bound = nil
	end

	return hotkeys
end

return HotkeyEvents

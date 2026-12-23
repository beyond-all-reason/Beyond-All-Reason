-- Which bound action a key press invoked, for the "hotkey" interface events (barwidgets.lua "Interface events").
--
-- The engine names every action bound to the pressed keys, never the one it ran, so a press is explained by
-- the trace it leaves:
--   a widget's action ran and left the key to the others                -> that action, at once
--   a widget's action handler took the key                              -> that action, at once
--   a bound command became the active command by the next Update        -> that command
--   a bound command was given at once (CommandNotify)                   -> that command
--   the engine found no taker, and LuaUI ran one as a text command      -> that action
--   the engine found no taker, and neither did LuaUI                    -> nothing ran: nothing said
--   none of these: the engine took the press itself                     -> the first bound action it knows
-- So a press says the one action that ran. Only actions that share the key come on top of it: held ones (a key
-- release ends them, and one key can start several) and those whose handler says it ran without taking the key.
-- A command is said as the press bound it ("firestate 2"); one a widget's handler made active goes by its own
-- name ("buildunit_armmex" after a grid key).

local HotkeyEvents = {}

-- The engine's command panel runs these itself; Spring.GetUICommands does not list them.
local PANEL_ACTIONS = {
	buildspacing = true,
	buildfacing = true,
	buildiconsfirst = true,
	firstmenu = true,
	showcommands = true,
	invqueuekey = true,
}

-- The engine runs these for a spectator only: a player's press goes on to the next bound action.
local SPECTATOR_ACTIONS = { specteam = true, specfullview = true }

---@param say fun(action: string) told each invoked action, as bound: the command, a space, its extra text
---@param spring table Spring's GetActiveCommand, GetActiveCmdDesc, GetCmdDescIndex, GetUICommands and
---GetSpectatingState
---@return HotkeyEvents
function HotkeyEvents.new(say, spring)
	---@class HotkeyEvents
	local hotkeys = {}
	local activeBefore = 0 -- the active command's id when the key went down (0: none)
	local bound = {} ---@type table[] the press's actions
	local pending = false -- the press is still being explained
	local explained = false -- what it ran is known, or that it ran nothing
	local taken = false -- a widget's handler took it: the engine never saw the key
	local said = {} ---@type table<string, boolean>
	local engineActions ---@type table<string, boolean>? the engine's own actions, by command
	hotkeys.shared = {} ---@type table[] filled by the action handler: the actions that ran and left the key

	local function sayOnce(name)
		if not said[name] then
			said[name] = true
			say(name)
		end
	end

	local function sayBound(action)
		local extra = action.extra
		sayOnce(extra and extra ~= "" and (action.command .. " " .. extra) or action.command)
	end

	local function boundTo(command)
		for i = 1, #bound do
			if bound[i].command == command then
				return bound[i]
			end
		end
	end

	-- A command that came of the press is one of its bound actions, unless a widget's handler chose it.
	local function sayCommand(desc)
		local name = desc and desc.action
		local action = name and boundTo(name)
		if action then
			explained = true
			sayBound(action)
		elseif taken and name and name ~= "" then
			sayOnce(name)
		end
	end

	-- The engine took the press without a trace. Its command panel goes first, for an action of its own or
	-- the active command picked again, then its action list. Each runs the first bound action it knows.
	local function engineAction(activeAction)
		for i = 1, #bound do
			local command = bound[i].command
			if PANEL_ACTIONS[command] or command == activeAction then
				return bound[i]
			end
		end
		if not engineActions then
			engineActions = {}
			for _, uiCommand in pairs(spring.GetUICommands()) do
				engineActions[uiCommand.command:lower()] = true
			end
		end
		local spectating = spring.GetSpectatingState()
		for i = 1, #bound do
			local command = bound[i].command
			if engineActions[command] and (spectating or not SPECTATOR_ACTIONS[command]) then
				return bound[i]
			end
		end
	end

	---Each Update: what came of the press is known by now.
	function hotkeys.update()
		if not pending then
			return
		end
		pending = false
		local index, cmdID = spring.GetActiveCommand()
		local desc = cmdID and spring.GetActiveCmdDesc(index)
		if cmdID and cmdID ~= activeBefore then
			sayCommand(desc)
		end
		if not explained then
			local action = engineAction(desc and desc.action)
			if action then
				sayBound(action)
			end
		end
	end

	---A key going down, before any handler runs: a widget's handler may set the active command itself.
	function hotkeys.keyDown()
		hotkeys.update() -- (a second key within one frame: the first one's turn ends here)
		local _, cmdID = spring.GetActiveCommand()
		activeBefore = cmdID or 0
		for i = #hotkeys.shared, 1, -1 do
			hotkeys.shared[i] = nil
		end
	end

	---The press went to the keybinds: a widget's handler took it, or nothing in LuaUI did.
	---@param actions table[] KeyPress's actions: { command, extra } each
	---@param takenAction table? the one a widget's handler took
	function hotkeys.pressed(actions, takenAction)
		bound, pending = actions, true
		taken, explained = takenAction ~= nil, takenAction ~= nil
		for name in pairs(said) do
			said[name] = nil
		end
		for i = 1, #hotkeys.shared do
			sayBound(hotkeys.shared[i])
		end
		if takenAction then
			sayBound(takenAction)
		end
	end

	---CommandNotify: a command the engine gives at once (stop, on/off, a factory's build).
	---@param cmdID integer
	function hotkeys.commandGiven(cmdID)
		if pending and not taken then
			local index = spring.GetCmdDescIndex(cmdID)
			sayCommand(index and spring.GetActiveCmdDesc(index))
		end
	end

	---ConfigureLayout: the engine found no taker for the press and hands each of its action lines to LuaUI.
	---@param line string
	---@param ran boolean LuaUI ran it as a text command
	function hotkeys.actionFallback(line, ran)
		if not pending or taken then
			return
		end
		local command = line:match("^%s*(%S+)")
		local action = command and boundTo(command:lower())
		if action then
			explained = true
			if ran then
				sayBound(action)
			end
		end
	end

	---A mouse button going down or up: a command that follows is the click's doing.
	function hotkeys.mouse()
		pending = false
	end

	return hotkeys
end

return HotkeyEvents

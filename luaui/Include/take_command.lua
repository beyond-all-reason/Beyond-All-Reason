-- The engine's /take, and /giveback, as the Take Manager's chat actions.
-- Shared by typed chat commands and by commands sent from user widgets.

---@param command any
---@param redirectTake boolean
---@param redirectGiveBack boolean
---@return any
return function(command, redirectTake, redirectGiveBack)
	if type(command) ~= "string" then
		return command
	end

	-- Keep the engine's optional @modifier@ prefix and any target-team argument.
	local prefix, action, args = command:match("^(@[^@]*@%s*)(%S+)(.*)$")
	if not prefix then
		prefix, action, args = command:match("^(%s*)(%S+)(.*)$")
	end
	action = action and action:lower()
	if redirectTake and action == "take" then
		return prefix .. "luarules take2" .. args
	end
	if redirectGiveBack and action == "giveback" then
		return prefix .. "luarules giveback" .. args
	end
	return command
end

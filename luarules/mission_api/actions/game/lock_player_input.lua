-- Hides the interface but for the menu buttons and blocks all input but Esc, until UnlockPlayerInput.
local function lockPlayerInput()
	GG['MissionAPI'].Modules.InputLock.Lock('mission')
end

return {
	{
		type = 'LockPlayerInput',
		parameters = {},
		actionFunction = lockPlayerInput,
	}
}

local function unlockPlayerInput()
	GG['MissionAPI'].Modules.InputLock.Unlock('mission')
end

return {
	{
		type = 'UnlockPlayerInput',
		parameters = {},
		actionFunction = unlockPlayerInput,
	}
}

local KEY_UP = Spring.GetKeyCode("up")
local KEY_DOWN = Spring.GetKeyCode("down")
local KEY_LEFT = Spring.GetKeyCode("left")
local KEY_RIGHT = Spring.GetKeyCode("right")

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Line-Build Hotkey Ignore",
		desc = "Ignores keypresses when building lines",
		author = "[teh]Teddy",
		date = "May 2021",
		layer = 0,
		enabled = true,
	}
end

-- The key that places a grid is also the one that makes scrolling reset the camera
local function skipCameraReset(_, _, _, _, isRepeat, _, actions)
	local _, cmdID = Spring.GetActiveCommand()
	local pregameBuild = WG["pregame-build"]
	local isPlacing = cmdID and (cmdID < 0 or cmdID == GameCMD.BLUEPRINT_PLACE)
		or pregameBuild and pregameBuild.getPreGameDefID()
	if not isPlacing then
		return false
	end
	if not isRepeat then
		for _, action in ipairs(actions) do
			-- on the same key by default, and taking the press keeps it from the engine
			if action.command == "moverotate" then
				Spring.SendCommands("moverotate")
			end
		end
	end
	return true
end

function widget:Initialize()
	widgetHandler:AddAction("movereset", skipCameraReset, nil, "pR")
end

function widget:KeyPress(key, mods, isRepeat)
	if not mods.alt and mods.shift then
		if key ~= KEY_UP and key ~= KEY_DOWN and key ~= KEY_LEFT and key ~= KEY_RIGHT then -- Don't ignore arrow keys
			local _, _, leftPressed, _, _, _ = Spring.GetMouseState()
			if leftPressed then
				local _, cmd_id, _, _ = Spring.GetActiveCommand()
				if cmd_id and cmd_id < 0 then
					return true
				end
			end
		end
	end
end

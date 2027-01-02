local function skip()
	local pip = WG.pip0 ---@type table?
	return not pip or not pip.getHistoryEnabled() or pip.IsMinimized() or pip.historyGetState()
end

local wasShown
local function test()
	local pip, minimap = WG.pip0, WG.minimap ---@type table, table
	local store = pip.historyGetView().store
	wasShown = minimap.getStripHeight() > 0
	Test.waitUntil(function()
		local first, last = store:GetRange()
		return first and last > first
	end, 300)
	local frame = store:GetRange()
	pip.historySeek(frame)
	assert(minimap.getStripHeight() > 0)
	pip.historyPlay(false)
	pip.historySeek(frame + 1, false)
	local active, position, playing = pip.historyGetState()
	assert(active and position == frame + 1 and not playing)
	assert(minimap.getStripHeight() == 0)
	pip.historyExit()
	pip.historySeek(frame, false)
	assert(pip.historyGetState() and minimap.getStripHeight() == 0)
	pip.historyShowStrip(true)
	pip.historyShowStrip(false)
	assert(not pip.historyGetState())
end

local function cleanup()
	if wasShown ~= nil then
		local pip = WG.pip0 ---@type table
		pip.historyExit()
		pip.historyShowStrip(wasShown)
	end
end

return { skip = skip, test = test, cleanup = cleanup }

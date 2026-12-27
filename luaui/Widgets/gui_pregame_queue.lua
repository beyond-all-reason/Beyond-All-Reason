local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Pregame builder selection",
		desc = "Selects the engine builder used for the pregame command queue",
		author = "BAR contributors",
		layer = 0,
		enabled = true,
	}
end

local playerID ---@type PlayerID
local proxyID ---@type UnitID?
local previews, previewFrame = {}, -1
local substitution = VFS.Include("luaui/Include/blueprint_substitution/logic.lua")
local started = false
local retryTime = 0
local replacedCommand, lastActiveCommand, pendingCommand ---@type integer?, integer?, integer?
local removeAfterSelection = false

local function acknowledgeBuilder(unitID)
	if not unitID or not Spring.ValidUnitID(unitID) then
		return
	end
	local generation = Spring.GetUnitRulesParam(unitID, "pregame_generation")
	if generation then
		Spring.SendLuaRulesMsg("pregameQueueAck:" .. unitID .. ":" .. generation)
	end
end

function widget:Initialize()
	playerID = Spring.GetMyPlayerID()
	if Spring.GetGameFrame() > 0 then
		-- Reconnecting clients also need to acknowledge the queue they just loaded.
		acknowledgeBuilder(Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "pregameQueueTarget_" .. playerID))
		widgetHandler:RemoveWidget()
		return
	end
	if
		Spring.GetSpectatingState()
		or VFS.Include("luaui/Include/mission_options.lua").IsStartUnitSpawnDisabled()
		or tostring(Spring.GetModOptions().editor_sandbox) == "1"
	then
		widgetHandler:RemoveWidget()
		return
	end
	-- Quick Start needs build tuples; commands are always read from the engine.
	WG.pregameQueue = {
		-- In coop each player has a separate position and faction on the same team.
		getStart = function()
			local id = proxyID
			if id and Spring.GetUnitRulesParam(id, "pregame_placed") == 1 then
				local x, _, z = Spring.GetUnitPosition(id)
				return x, z, Spring.GetUnitDefID(id)
			end
		end,
		getBuildQueue = function()
			local result = {}
			local id = proxyID
			if not id then
				return result
			end
			for _, command in ipairs(Spring.GetUnitCommands(id, -1) or {}) do
				local params = command.params
				if command.id < 0 and params[1] and params[3] then
					local item = { -command.id, unpack(params) } ---@type table
					item[5] = item[5] or 0
					item.quickStartGenerated = command.options.internal == true
					result[#result + 1] = item
				end
			end
			return result
		end,
		setSuggestions = function(queue)
			if not proxyID then
				return
			end
			-- Only these builds carry the internal flag in the opening queue.
			local orders = {}
			local options = CMD.OPT_SHIFT + CMD.OPT_INTERNAL
			for _, item in ipairs(queue) do
				if item.quickStartGenerated then
					local insert = { -1, -item[1], options, item[2], item[3], item[4], item[5] }
					orders[#orders + 1] = { CMD.INSERT, insert, CMD.OPT_ALT }
				end
			end
			Spring.SendLuaRulesMsg("pregameClearSuggestions")
			if #orders > 0 then
				Spring.GiveOrderArrayToUnit(proxyID, orders)
			end
		end,
		getBuildPositions = function()
			return Spring.GetDrawFrame() - previewFrame <= 1 and previews or {}
		end,
	}
end

local function selectBuilder(unitID)
	local _, command = Spring.GetActiveCommand()
	command = command or replacedCommand
	replacedCommand = nil
	Spring.SelectUnitArray({ unitID })
	proxyID = unitID
	if command and command < 0 then
		local side = substitution.getSideFromUnitName(UnitDefs[Spring.GetUnitDefID(unitID)].name)
		pendingCommand = -substitution.getEquivalentUnitDefID(-command, side)
	end
	acknowledgeBuilder(unitID)
end

function widget:Update(dt)
	-- Selection changes rebuild command descriptions later in the frame.
	if pendingCommand then
		local index = Spring.GetCmdDescIndex(pendingCommand)
		if index then
			Spring.SetActiveCommand(index)
		end
		pendingCommand = nil
	end
	if removeAfterSelection or Spring.GetSpectatingState() then
		if not removeAfterSelection and proxyID then
			Spring.SelectUnitArray({})
		end
		widgetHandler:RemoveWidget()
		return
	end
	local prefix = started and "pregameQueueTarget_" or "pregameQueue_"
	local id = Spring.GetTeamRulesParam(Spring.GetMyTeamID(), prefix .. playerID) ---@type UnitID?
	if id and id >= 0 and Spring.ValidUnitID(id) then
		if started or proxyID ~= id then
			selectBuilder(id)
			removeAfterSelection = started
		elseif Spring.GetSelectedUnitsCount() == 0 then
			Spring.SelectUnitArray({ id })
		end
	elseif started then
		if Spring.GetGameFrame() > 2 then
			widgetHandler:RemoveWidget()
		end
	else
		-- A player can become active after GamePreload without a synced PlayerChanged.
		retryTime = retryTime - dt
		if retryTime <= 0 then
			Spring.SendLuaRulesMsg("pregameQueueRefresh")
			retryTime = 1
		end
	end
end

function widget:ActiveCommandChanged(command)
	if command or (proxyID and Spring.ValidUnitID(proxyID) and not Spring.GetUnitIsDead(proxyID)) then
		lastActiveCommand = command
	end
end

function widget:UnitDestroyed(unitID)
	if unitID == proxyID then
		local _, command = Spring.GetActiveCommand()
		replacedCommand = command or lastActiveCommand
		proxyID = nil
	end
end

function widget:GameStart()
	started = true
end

function widget:DrawBuildSquare(unitDefID, x, z, facing)
	local frame = Spring.GetDrawFrame()
	if previewFrame ~= frame then
		previews, previewFrame = {}, frame
	end
	previews[#previews + 1] = { x = x, y = Spring.GetGroundHeight(x, z), z = z, facing = facing }
end

function widget:Shutdown()
	WG.pregameQueue = nil
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Pregame command queues",
		desc = "Keep opening orders on a hidden starting builder",
		author = "BAR contributors",
		layer = 2, -- Coop II spawns extra commanders on layer 1 of frame 0.
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local substitution = VFS.Include("luaui/Include/blueprint_substitution/logic.lua")
local PARKED = -32768
local allied = { allied = true }
local started, loaded = false, false
local generation = 0

-- One queue per team, or per player with Coop II. The ID survives replacement,
-- but command tags are local to one generation of the builder.
---@class (private) OpeningQueue
---@field team TeamID
---@field id UnitID?
---@field players table<PlayerID, boolean> True until the player acknowledges the new tags.
---@field generation integer?
---@field x number?
---@field z number?

---@type table<number, OpeningQueue>
local queues = {}
local players = {} ---@type table<PlayerID, OpeningQueue>
local builders = {} ---@type table<UnitID, OpeningQueue>

local function activeTeam(player)
	local _, active, spectator, team = Spring.GetPlayerInfo(player, false)
	if active and not spectator then
		return team
	end
end

local function key(player, team)
	if GG.coopMode then
		return player
	end
	return team
end

local function publish(q, player)
	Spring.SetTeamRulesParam(q.team, "pregameQueue_" .. player, not started and q.id or -1, allied)
	if started and q.id then
		Spring.SetTeamRulesParam(q.team, "pregameQueueTarget_" .. player, q.id, allied)
	end
end

-- All proxies are gone before the engine's first stats sample.
local function discount(team, field)
	Spring.SetTeamRulesParam(team, field, (Spring.GetTeamRulesParam(team, field) or 0) - 1, { public = true })
end

local function destroy(q)
	local id = q.id
	if id then
		builders[id], q.id = nil, nil
		Spring.DestroyUnit(id, false, true, nil, true)
		discount(q.team, "pregameUnitsDied")
	end
end

local function translate(id, cmd)
	if cmd >= 0 then
		return cmd
	end
	if not UnitDefs[-cmd] then
		return
	end
	local builder = UnitDefs[Spring.GetUnitDefID(id)] ---@type UnitDef
	local side = substitution.getSideFromUnitName(builder.name)
	local equivalent = substitution.getEquivalentUnitDefID(-cmd, side)
	if table.contains(builder.buildOptions, equivalent) then
		return -equivalent
	end
end

-- Recoil prepends the builder's position to a new patrol. Resolve only the
-- off-map origin, never an actual waypoint left behind after repositioning.
local function parkedPatrol(c)
	return c.id == CMD.PATROL and c.params[1] == PARKED and c.params[3] == PARKED
end

local function position(q)
	local id, x, z = q.id, q.x or PARKED, q.z or PARKED
	local y = q.x and Spring.GetGroundHeight(x, z) or 0
	Spring.SetUnitPosition(id, x, y, z)
	if q.x and Spring.GetUnitRulesParam(id, "pregame_placed") == 0 then
		for i, c in ipairs(Spring.GetUnitCommands(id, -1)) do
			if parkedPatrol(c) then
				Spring.GiveOrderToUnit(id, CMD.REMOVE, { c.tag }, 0)
				Game.Commands.GiveInsertOrderToUnit(id, CMD.PATROL, { x, y, z }, c.options, i - 1, CMD.OPT_ALT)
			end
		end
	end
	if Spring.SetUnitDrawCommandQueueOrigin then
		Spring.SetUnitDrawCommandQueueOrigin(id, q.x ~= nil)
	end
	Spring.SetUnitRulesParam(id, "pregame_placed", q.x and 1 or 0, allied)
end

local function restore(id, orders, x, y, z)
	local needOrigin = false
	for _, c in ipairs(orders) do
		local cmd = translate(id, c.id)
		if parkedPatrol(c) then
			if not x then
				-- A faction change before placement needs another implicit waypoint.
				needOrigin, cmd = true, nil
			else
				c.params = { x, y, z }
			end
		end
		if needOrigin and cmd == CMD.PATROL then
			Spring.GiveOrderToUnit(id, cmd, c.params, math.bit_or(c.options.coded, CMD.OPT_SHIFT))
			needOrigin = false
		elseif cmd then
			-- Shift would cancel repeated waypoints and expand patrols again.
			Game.Commands.GiveInsertOrderToUnit(id, cmd, c.params, c.options, -1, CMD.OPT_ALT)
		end
	end
end

-- Reuse the ID so orders already in transit still reach the new builder.
local function replace(q, player, def, x, y, z, facing)
	local old = q.id
	local orders = old and Spring.GetUnitCommands(old, -1)
	destroy(q)
	if started then
		q.id = Spring.CreateUnit(def, x, y, z, facing, q.team, false, true, old)
	else
		q.id = gadgetHandler:CreatePregameUnit(def, q.team, old)
	end
	local id = q.id
	if id then
		if not started then
			discount(q.team, "pregameUnitsProduced")
			-- GameStart resets storage. Removal must not subtract storage a second time.
			Spring.SetUnitStorage(id, { metal = 0, energy = 0 })
			Spring.SetUnitRulesParam(id, "startingOwner", player, allied)
			Spring.SetUnitRulesParam(id, "remove_decorations", 1)
			Spring.SetUnitBlocking(id, false, false, false, false, false, false, false)
			Spring.SetUnitNoDraw(id, true)
			Spring.SetUnitNoMinimap(id, true)
			position(q)
		end
		generation = generation + 1
		q.generation, builders[id] = generation, q
		Spring.SetUnitRulesParam(id, "pregame_generation", generation, allied)
		if orders then
			restore(id, orders, x, y, z)
		end
	end
	for member in pairs(q.players) do
		q.players[member] = true
		publish(q, member)
	end
	return id
end

local function spawn(player, def, x, y, z, facing, team)
	started = true -- Initial Spawn runs before this gadget receives GameStart.
	local k = key(player, team)
	local q = queues[k]
	if not q or q.team ~= team or not q.id then
		return Spring.CreateUnit(def, x, y, z, facing, team)
	end
	queues[k] = nil
	return replace(q, player, def, x, y, z, facing)
end

local function refresh(player, x, z)
	if started then
		return
	end
	local team = activeTeam(player)
	local old = players[player]
	if old and old.team ~= team then
		players[player], old.players[player] = nil, nil
		Spring.SetTeamRulesParam(old.team, "pregameQueue_" .. player, -1, allied)
		if not next(old.players) then
			queues[key(player, old.team)] = nil
			destroy(old)
		end
	end
	if not team then
		return
	end
	local k = key(player, team)
	local q = queues[k] or { team = team, players = {} } ---@type OpeningQueue
	queues[k], players[player] = q, q
	if q.players[player] == nil then
		q.players[player] = true
	end
	local point = GG.coopStartPoints and GG.coopStartPoints[player]
	if not x and not q.x and point then
		x, z = point[1], point[3]
	end
	if x and x > 0 and z > 0 then
		q.x, q.z = x, z
	end
	local def = GG.coopMode and GG.playerStartingUnits and GG.playerStartingUnits[player]
		or Spring.GetTeamRulesParam(team, "startUnit")
	local current = q.id and Spring.GetUnitDefID(q.id)
	if not def or def == (UnitDefNames.dummycom and UnitDefNames.dummycom.id) then
		def = current or UnitDefNames.armcom.id
	end
	if current ~= def then
		replace(q, player, def)
	else
		if x then
			position(q)
		end
		publish(q, player)
	end
end

function gadget:Initialize()
	if
		Spring.GetGameFrame() > 0
		or VFS.Include("luaui/Include/mission_options.lua").IsStartUnitSpawnDisabled()
		or tostring(Spring.GetModOptions().editor_sandbox) == "1"
	then
		gadgetHandler:RemoveGadget(self)
		return
	end
	GG.CreatePregameStartUnit, GG.RefreshPregameQueue = spawn, refresh
	gadgetHandler:RegisterAllowCommand(CMD.ANY)
end

function gadget:GamePreload()
	loaded = true
	for _, player in ipairs(Spring.GetPlayerList()) do
		refresh(player)
	end
end

function gadget:PlayerChanged(player)
	if loaded then
		refresh(player)
	end
end

-- Resolve tags here so a second request can replace suggestions still in flight.
local function clearSuggestions(id)
	local tags = {}
	for _, c in ipairs(Spring.GetUnitCommands(id, -1)) do
		if c.id < 0 and c.options.internal then
			tags[#tags + 1] = c.tag
		end
	end
	if #tags > 0 then
		Spring.GiveOrderToUnit(id, CMD.REMOVE, tags, 0)
	end
end

function gadget:RecvLuaMsg(msg, player)
	local q = players[player]
	if msg == "pregameQueueRefresh" and not started then
		if not q or not q.id then
			refresh(player)
		end
	elseif q and q.id and msg == "pregameQueueAck:" .. q.id .. ":" .. q.generation then
		q.players[player] = false
		if started and not table.contains(q.players, true) then
			builders[q.id] = nil
		end
	elseif not started and q and q.id and msg == "pregameClearSuggestions" then
		if activeTeam(player) == q.team then
			clearSuggestions(q.id)
		end
	else
		return
	end
	return true
end

function gadget:AllowCommand(id, def, team, cmd, params, opts, tag, player, synced, lua, insert)
	local q = builders[id]
	if not q or (synced and lua) then
		return true
	end
	if not started and (players[player] ~= q or activeTeam(player) ~= team) then
		return false
	end
	-- Old tags may point at unrelated orders until this client sees the replacement.
	if q.players[player] and ((cmd == CMD.REMOVE and not opts.alt) or (insert and not insert.alt)) then
		return false
	end
	if cmd < 0 and not table.contains(UnitDefs[def].buildOptions, -cmd) then
		local translated = translate(id, cmd)
		if translated then
			Game.Commands.ReissueOrder(id, translated, params, opts, tag, insert)
		end
		return false
	end
	return true
end

function gadget:UnitDestroyed(id)
	builders[id] = nil
end

function gadget:GameStart()
	started = true
end

function gadget:GameFrame(frame)
	if frame == 0 then
		for _, q in pairs(queues) do
			destroy(q)
		end
	elseif not next(builders) then
		gadgetHandler:RemoveGadget(self)
	end
end

function gadget:Shutdown()
	GG.CreatePregameStartUnit, GG.RefreshPregameQueue = nil, nil
end

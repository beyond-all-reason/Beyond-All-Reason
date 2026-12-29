local enabled = false
local allyTeamOf = {} ---@type table<integer, integer> teamID -> allyTeamID, of every team
local playedTeams = {} -- those that SimpleAI plays from the start, in the order of their turns

for _, teamID in ipairs(Spring.GetTeamList() or {}) do
	local luaAI = Spring.GetTeamLuaAI(teamID)
	allyTeamOf[teamID] = Spring.GetTeamAllyTeamID(teamID)
	if luaAI and luaAI ~= "" then
		if
			string.sub(luaAI, 1, 8) == "SimpleAI"
			or string.sub(luaAI, 1, 15) == "SimpleCheaterAI"
			or string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
			or string.sub(luaAI, 1, 19) == "SimpleConstructorAI"
		then
			enabled = true
			local isDefender = string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
			local isConstructor = string.sub(luaAI, 1, 19) == "SimpleConstructorAI"
			playedTeams[#playedTeams + 1] = { teamID = teamID, isDefender = isDefender, isConstructor = isConstructor }
		end
	elseif select(4, Spring.GetTeamInfo(teamID, false)) then
		enabled = true -- an AI that runs on a player's machine, whose team can lose it
	end
end
-- for the dev command
enabled = enabled or BAR.Utilities.Gametype.IsSinglePlayer()

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "SimpleAI",
		desc = "123",
		author = "Damgam",
		date = "2020",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = enabled,
	}
end

if not enabled then
	return
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

-- Each team's turn lasts this many frames, in which every one of its units is visited once.
local SLOT_FRAMES = 15

-- What a frame may cost over all teams, counted in the engine queries that builders make to find a place.
local BUDGET = {
	QUERIES = 100, -- a project that has begun is finished, so a frame can go over it by one project
	FIRST_ORDER = 20,
	PROJECT = 10, -- besides its queries
	ARMY_ORDERS = 8,
	FAR_SEARCH = 25, -- of an army unit for the nearest enemy on the whole map
}

-- The free resources of a cheating team, which it gets while it has less than FILLED of its storage.
local GIFT = {
	FILLED = 0.25,
	RATE = 0.006, -- of the storage per second
	SAVED_SECONDS = 60, -- what it does not need is kept for later, up to this much
	PARAMS = { metal = "simpleaiGiftMetal", energy = "simpleaiGiftEnergy" }, -- team rules params: all that it got so far
}

local CMD_STOP = CMD.STOP
local CMD_FIRE_STATE = CMD.FIRE_STATE
local CMD_MOVE_STATE = CMD.MOVE_STATE
local CMD_REPEAT = CMD.REPEAT
local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK

local min = math.min

local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetTeamResources = Spring.GetTeamResources
local spGetTeamUnits = Spring.GetTeamUnits
local spSetTeamResource = Spring.SetTeamResource

local workQueue = require("luarules/gadgets/include/work_queue")
local newSweep, sweep, push, drain = workQueue.newSweep, workQueue.sweep, workQueue.push, workQueue.drain

local ai = require("luarules/simpleai/context")(allyTeamOf) ---@type SimpleAIContext
for _, team in ipairs(playedTeams) do
	ai.AddTeam(team.teamID, team.isDefender, team.isConstructor)
end

-- Without a team to play, the gadget sleeps. GameOver stays.
local function SetCallIns(isAwake)
	ai.spotUnit = {} -- extractors come and go unnoticed while it sleeps
	local callIns = {
		"GameFrame",
		"UnitCreated",
		"UnitFinished",
		"UnitGiven",
		"UnitDestroyed",
		"MetaUnitAdded",
		"MetaUnitRemoved",
	}
	for i = 1, #callIns do
		if isAwake then
			gadgetHandler:UpdateCallIn(callIns[i])
		else
			gadgetHandler:RemoveCallIn(callIns[i])
		end
	end
end
ai.SetCallIns = SetCallIns

-- Here and not at the first adoption: defs.lua reads every unit def, which takes too long for a frame of the game.
require("luarules/simpleai/levels")(ai)
require("luarules/simpleai/defs")(ai)
require("luarules/simpleai/orders")(ai)
require("luarules/simpleai/army")(ai)
require("luarules/simpleai/commander")(ai)
require("luarules/simpleai/builders")(ai)
require("luarules/simpleai/economy")(ai)
require("luarules/simpleai/adoption")(ai)

local SimpleAITeamIDs, isAdopted, needsCount = ai.SimpleAITeamIDs, ai.isAdopted, ai.needsCount
local teams, cheatsOf, giftScale, DescribeLevel = ai.teams, ai.cheatsOf, ai.giftScale, ai.DescribeLevel
local SimpleFactories, firstOrders = ai.SimpleFactories, ai.firstOrders
local aiCommanders, interruptedBuild, areaWorkEnds = ai.aiCommanders, ai.interruptedBuild, ai.areaWorkEnds

local SimpleManualFireDefs, SimpleCommanderDefs = ai.SimpleManualFireDefs, ai.SimpleCommanderDefs
local SimpleFactoriesDefs, SimpleConstructorDefs = ai.SimpleFactoriesDefs, ai.SimpleConstructorDefs
local SimpleAntiAirTurretDefs, SimpleUndefinedUnitDefs = ai.SimpleAntiAirTurretDefs, ai.SimpleUndefinedUnitDefs
local actingDefs, isNanoTurret = ai.actingDefs, ai.isNanoTurret
local canFly, cloaksWhenFinished = ai.canFly, ai.cloaksWhenFinished

local AddUnit, ForgetUnit, CountUnits = ai.AddUnit, ai.ForgetUnit, ai.CountUnits
local CountUnit, CountCommander = ai.CountUnit, ai.CountCommander
local RandomOwnBuilding, NoticeAircraft, AnswerAirAttack = ai.RandomOwnBuilding, ai.NoticeAircraft, ai.AnswerAirAttack
local FireManualWeapon, SendArmyUnit, NeedsArmyOrder = ai.FireManualWeapon, ai.SendArmyUnit, ai.NeedsArmyOrder
local CloakCommander, CareForCommander = ai.CloakCommander, ai.CareForCommander
local DefendConstructor, StartNanoTurret = ai.DefendConstructor, ai.StartNanoTurret
local ReleaseStuckBuilder, ForgetSpotsNear = ai.ReleaseStuckBuilder, ai.ForgetSpotsNear
local StartPlan, DropPlan, IsPausing, RememberLoss = ai.StartPlan, ai.DropPlan, ai.IsPausing, ai.RememberLoss
local SimpleConstructionProjectSelection = ai.SimpleConstructionProjectSelection
local SimpleFactoryProjectSelection = ai.SimpleFactoryProjectSelection

local waitingBuilders, SimpleExtractorDefs = ai.waitingBuilders, ai.SimpleExtractorDefs

local slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
-- Idle builders of all teams that met a frame without queries left, in the order of their visits.
local projectQueue = workQueue.newQueue("SimpleAI projects", 0, math.huge --[[@as integer]])

-- Ends what the unit did before its team joined, once and before it gets any other order.
local function GiveFirstOrders(unitID, teamID)
	local waiting = firstOrders.waiting[teamID]
	if not (waiting and waiting[unitID]) then
		return
	end
	waiting[unitID] = nil
	firstOrders.left = firstOrders.left - 1
	ai.queriesLeft = ai.queriesLeft - BUDGET.FIRST_ORDER
	local unitDefID = spGetUnitDefID(unitID)
	gadget:UnitGiven(unitID, unitDefID, teamID, teamID)
	-- A stop does not reach the build queue, which other AIs pause with a wait. A second wait ends the first.
	local queue = SimpleFactoriesDefs[unitDefID] and Spring.GetFactoryCommands(unitID, 1) ---@type Command[]?
	if queue and queue[1] and queue[1].id == CMD.WAIT then
		spGiveOrderToUnit(unitID, CMD.WAIT, 0, 0)
	end
end

local function StartProject(unitID, unitDefID, teamID)
	ai.queriesLeft = ai.queriesLeft - BUDGET.PROJECT
	SimpleConstructionProjectSelection(unitID, unitDefID, teamID)
end

-- Idle, or long enough at work that never ends.
local function IsFree(unitID)
	return ai.slotFrame >= (areaWorkEnds[unitID] or math.huge) or spGetUnitCommandCount(unitID) == 0
end

-- For a free builder: at once, or after those that wait already. One of another team waits for the end of the frame.
local function RequestProject(unitID, unitDefID, teamID)
	interruptedBuild[unitID] = nil
	DropPlan(unitID, true)
	if IsPausing(unitID, teamID) then
		return
	end
	if ai.queriesLeft > 0 and projectQueue.pending == 0 and teamID == ai.slotTeamID then
		StartProject(unitID, unitDefID, teamID)
	elseif not waitingBuilders[unitID] then
		waitingBuilders[unitID] = teamID
		push(projectQueue, unitID)
	end
end

-- Returns the queries it used. The turn can be another team's.
local function ServeWaitingBuilder(unitID)
	local teamID = waitingBuilders[unitID] -- nil once it died or left the team
	waitingBuilders[unitID] = nil
	if not teamID or not IsFree(unitID) then
		return 0
	end
	local queriesLeft, slotTeamID = ai.queriesLeft, ai.slotTeamID
	ai.slotTeamID = teamID
	StartProject(unitID, spGetUnitDefID(unitID), teamID)
	ai.slotTeamID = slotTeamID
	return queriesLeft - ai.queriesLeft
end

local function VisitUnit(unitID)
	local slotTeamID = ai.slotTeamID
	local unitDefID = spGetUnitDefID(unitID)
	local waiting = firstOrders.waiting[slotTeamID]
	local isWaiting = waiting and waiting[unitID]
	if not (unitDefID and (actingDefs[unitDefID] or isWaiting)) or spGetUnitTeam(unitID) ~= slotTeamID then
		return
	elseif spGetUnitIsDead(unitID) then
		return -- in its death animation: it is forgotten already, so nothing would take back what a visit notes down
	end

	if isWaiting then
		if firstOrders.left > 0 then
			GiveFirstOrders(unitID, slotTeamID)
		end
		return -- other orders from its next visit on, a new building in the same frame would cost too much
	end

	if SimpleManualFireDefs[unitDefID] and not SimpleCommanderDefs[unitDefID] then
		FireManualWeapon(unitID, SimpleManualFireDefs[unitDefID])
	end

	if SimpleConstructorDefs[unitDefID] and spGetUnitIsBeingBuilt(unitID) then
		return -- its plan would keep the other builders from that need long before it can start
	elseif SimpleCommanderDefs[unitDefID] or SimpleConstructorDefs[unitDefID] then
		ReleaseStuckBuilder(unitID)
		if SimpleCommanderDefs[unitDefID] then
			CloakCommander(unitID, slotTeamID)
		else
			DefendConstructor(unitID)
		end
		if IsFree(unitID) then
			RequestProject(unitID, unitDefID, slotTeamID)
		end
	elseif SimpleFactoriesDefs[unitDefID] then
		SimpleFactoryProjectSelection(unitID, unitDefID, slotTeamID)
	elseif isNanoTurret[unitDefID] then
		if spGetUnitCommandCount(unitID) == 0 then
			StartNanoTurret(unitID)
		end
	elseif SimpleUndefinedUnitDefs[unitDefID] and NeedsArmyOrder(unitID, unitDefID) then
		if ai.armyOrdersLeft > 0 then
			ai.queriesLeft = ai.queriesLeft - (ai.slotAttacksFar and BUDGET.FAR_SEARCH or 0)
			SendArmyUnit(unitID, unitDefID, slotTeamID)
			-- A search that found no enemy does not count. The same idle units come first in every turn, and would keep the
			-- others from theirs.
			ai.armyOrdersLeft = ai.armyOrdersLeft - (spGetUnitCommandCount(unitID) > 0 and 1 or 0)
		elseif ai.slotAttacksFar then
			teams[slotTeamID].attacksFarAgain = true
		end
	end
end

-- Its rate counts the seconds between two turns, so the number of teams makes no difference.
local function PayGift(teamID, resource, scale)
	local team = teams[teamID]
	local stock, storage = spGetTeamResources(teamID, resource)
	---@cast stock number
	local rate = storage * GIFT.RATE * scale
	local allowance = min(team.giftAllowance[resource] + rate * ai.turnFrames / 30, rate * GIFT.SAVED_SECONDS)
	local paid = min(storage * GIFT.FILLED - stock, allowance)
	if paid > 0 then
		spSetTeamResource(teamID, resource:sub(1, 1), stock + paid)
		allowance = allowance - paid
		team.giftTotal[resource] = team.giftTotal[resource] + paid
		Spring.SetTeamRulesParam(teamID, GIFT.PARAMS[resource], team.giftTotal[resource])
	end
	team.giftAllowance[resource] = allowance
end

local function StartSlot(n)
	local teamID = SimpleAITeamIDs[(n / SLOT_FRAMES) % ai.SimpleAITeamIDsCount + 1] --[[@as integer]]
	ai.turnFrames = SLOT_FRAMES * ai.SimpleAITeamIDsCount

	-- With a handicap from the lobby it earns less, down to nothing, and gets more for free.
	local _, _, isDead, _, _, _, incomeMultiplier = Spring.GetTeamInfo(teamID, false)
	if cheatsOf[teamID].gift and not isDead then
		local scale = giftScale[teamID] --[[@as number]]
		PayGift(teamID, "metal", scale / math.clamp(incomeMultiplier, 0.1, 1))
		PayGift(teamID, "energy", scale)
	end

	ai.slotTeamID = teamID
	ai.slotFrame = n
	ai.slotUnits = spGetTeamUnits(teamID)
	slotSweep = newSweep("SimpleAI", SLOT_FRAMES)
	ai.slotAllUnits = nil
	local team = teams[teamID]
	ai.slotAttacksFar = team.attacksFarAgain or n % 3600 < ai.turnFrames
	team.attacksFarAgain = false

	local lookout = #ai.slotUnits > 0 and RandomOwnBuilding(10)
	if lookout then
		NoticeAircraft(teamID, spGetUnitNearestEnemy(lookout, ai.ANTI_AIR.BASE_SIGHT_RANGE, true))
	end
end

local function SetStates(unitID)
	spGiveOrderToUnit(unitID, CMD_FIRE_STATE, 2, 0)
	spGiveOrderToUnit(unitID, CMD_MOVE_STATE, 2, 0)
end

-- GG.SimpleAI, for teams whose own AI is gone
local SimpleAI = { isAdopted = isAdopted, AdoptTeam = ai.AdoptTeam, ReleaseTeam = ai.ReleaseTeam }

-- /luarules simpleai [adopt [teamID] | release [teamID]], without a teamID for the caller's own team.
-- For the player in single player, or with the devhelpers permission. Cheats alone do not allow it.
local function DevCommand(_, _, words, playerID)
	local name, _, isSpectator, ownTeamID = Spring.GetPlayerInfo(playerID, false)
	if isSpectator or not BAR.Utilities.Gametype.IsSinglePlayer() then -- one player with spectators is single player too
		local allowed = _G.permissions and _G.permissions.devhelpers
		if not (allowed and (allowed[BAR.Utilities.GetAccountID(playerID)] or allowed[name])) then
			Spring.SendMessageToPlayer(playerID, "[SimpleAI] needs the devhelpers permission")
			return true
		end
	end
	local command, teamID = words[1], tonumber(words[2]) --[[@as integer?]]
	if not words[2] and not isSpectator then -- spectators have team 0
		teamID = ownTeamID
	end
	local answer ---@type string
	if not command and ai.SimpleAITeamIDsCount > 0 then
		for _, listedID in ipairs(SimpleAITeamIDs) do
			local kind = isAdopted[listedID] and "adopted" or "real"
			Spring.Echo("[SimpleAI] team " .. listedID .. " is " .. kind .. ", " .. DescribeLevel(listedID))
		end
		return true
	elseif not command then
		answer = "plays no team"
	elseif not teamID or (command ~= "adopt" and command ~= "release") then
		answer = "usage: simpleai | simpleai adopt [teamID] | simpleai release [teamID]"
	elseif not allyTeamOf[teamID] then
		answer = "no team " .. teamID
	elseif command == "release" then
		answer = "team " .. teamID .. (isAdopted[teamID] and " released" or " is not adopted")
		SimpleAI.ReleaseTeam(teamID)
	elseif teamID == Spring.GetGaiaTeamID() then
		answer = "team " .. teamID .. " is Gaia"
	elseif SimpleFactories[teamID] then
		answer = "team " .. teamID .. " is a SimpleAI team already"
	elseif select(3, Spring.GetTeamInfo(teamID, false)) or #spGetTeamUnits(teamID) == 0 then
		answer = "team " .. teamID .. " is dead or has no units"
	else
		SimpleAI.AdoptTeam(teamID)
		answer = "team " .. teamID .. " adopted"
	end
	Spring.Echo("[SimpleAI] " .. answer)
	return true
end

function gadget:GameOver()
	-- The game can end during a frame. An adoption later in that frame would attach the callins again after the removal.
	GG.SimpleAI = nil
	gadgetHandler:RemoveGadget(self)
end

function gadget:Initialize()
	GG.SimpleAI = SimpleAI
	gadgetHandler:AddChatAction("simpleai", DevCommand, "")
	if ai.SimpleAITeamIDsCount > 0 then
		CountUnits()
	else
		SetCallIns(false)
	end
end

function gadget:Shutdown()
	GG.SimpleAI = nil
	gadgetHandler:RemoveChatAction("simpleai")
end

function gadget:GameFrame(n)
	if next(needsCount) then
		CountUnits()
	end
	firstOrders.left = firstOrders.UNITS_PER_FRAME
	ai.queriesLeft, ai.armyOrdersLeft = BUDGET.QUERIES, BUDGET.ARMY_ORDERS
	-- The last team can be released earlier in the frame.
	if n % SLOT_FRAMES == 0 and ai.SimpleAITeamIDsCount > 0 then
		StartSlot(n)
		for unitID, teamID in pairs(aiCommanders) do
			GiveFirstOrders(unitID, teamID) -- a later stop would end its defence
			CareForCommander(unitID, teamID)
			-- Without a factory hardly anything else builds, so the commander does not wait for the turn of its team.
			if teams[teamID].factories < 1 and spGetUnitCommandCount(unitID) == 0 then
				RequestProject(unitID, spGetUnitDefID(unitID), teamID)
			end
		end
	end
	sweep(slotSweep, ai.slotUnits, VisitUnit)
	projectQueue.perFrame = ai.queriesLeft
	drain(projectQueue, ServeWaitingBuilder)
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		GiveFirstOrders(unitID, unitTeam) -- a later stop could leave it standing in its factory
		SetStates(unitID)
		if cloaksWhenFinished[unitDefID] then
			spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, 1, 0)
		end
	end
end

function gadget:UnitGiven(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		SetStates(unitID)
		spGiveOrderToUnit(unitID, CMD_REPEAT, 0, 0)
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, _, attackerDefID, attackerTeam)
	if not (attackerTeam and SimpleFactories[unitTeam]) or allyTeamOf[attackerTeam] == allyTeamOf[unitTeam] then
		return
	end
	RememberLoss(unitID, unitDefID, unitTeam)
	if canFly[attackerDefID] then
		-- MetaUnitRemoved comes first and has taken a lost turret off the count.
		AnswerAirAttack(unitTeam, SimpleAntiAirTurretDefs[unitDefID] and 1 or 0)
	end
end

function gadget:UnitCreated(_, unitDefID, _, builderID)
	StartPlan(builderID, unitDefID)
end

function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	AddUnit(unitID, unitDefID, unitTeam)
	if SimpleExtractorDefs[unitDefID] then
		ForgetSpotsNear(unitID)
	end
end

function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	CountCommander(unitDefID, unitTeam, -1)
	if SimpleExtractorDefs[unitDefID] then
		ForgetSpotsNear(unitID)
	end
	if SimpleFactories[unitTeam] then
		CountUnit(unitDefID, unitTeam, -1)
		ForgetUnit(unitID, unitTeam)
		local waiting = firstOrders.waiting[unitTeam]
		if waiting then
			waiting[unitID] = nil
		end
	end
end

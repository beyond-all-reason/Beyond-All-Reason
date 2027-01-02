local enabled = false
local allyTeamOf = {} ---@type table<integer, integer> teamID -> allyTeamID, of every team
local playedTeams = {} -- those that SimpleAI plays from the start, in the order of their turns
-- It is gone, so the engine starts no AI for a team that a start script still gives to it. Plain SimpleAI plays that team.
local OLD_NAME = "SimpleConstructorAI"

for _, teamID in ipairs(Spring.GetTeamList() or {}) do
	local luaAI = Spring.GetTeamLuaAI(teamID)
	allyTeamOf[teamID] = Spring.GetTeamAllyTeamID(teamID)
	if luaAI and luaAI ~= "" then
		local isDefender = string.sub(luaAI, 1, 16) == "SimpleDefenderAI"
		if isDefender or string.sub(luaAI, 1, 8) == "SimpleAI" then
			enabled = true
			playedTeams[#playedTeams + 1] = { teamID = teamID, isDefender = isDefender }
		end
	elseif select(4, Spring.GetTeamInfo(teamID, false)) then
		enabled = true -- an AI that runs on a player's machine, whose team can lose it
		local _, name = Spring.GetAIInfo(teamID)
		if name and string.sub(name, 1, #OLD_NAME) == OLD_NAME then
			playedTeams[#playedTeams + 1] = { teamID = teamID, isDefender = false, hasOldName = true }
		end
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
	FIRST_FRAME = 50, -- the same for frame 0, in which most code runs for the first time
	FIRST_ORDER = 20,
	PROJECT = 10, -- besides its queries
	ARMY_ORDERS = 8, -- counted apart from the queries
}

-- Of units that stay behind an army: manoeuvre, so that idle ones do not run after aircraft. 2 = roam.
local BEHIND_MOVE_STATE = 1

local CMD_STOP = CMD.STOP
local CMD_FIRE_STATE = CMD.FIRE_STATE
local CMD_MOVE_STATE = CMD.MOVE_STATE
local CMD_REPEAT = CMD.REPEAT
local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK

local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetUnitNearestEnemy = Spring.GetUnitNearestEnemy
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitTeam = Spring.GetUnitTeam
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetTeamUnits = Spring.GetTeamUnits

local workQueue = require("luarules/gadgets/include/work_queue")
local newSweep, sweep, push, drain = workQueue.newSweep, workQueue.sweep, workQueue.push, workQueue.drain

local ai = require("luarules/simpleai/context")(allyTeamOf) ---@type SimpleAIContext
for _, team in ipairs(playedTeams) do
	ai.AddTeam(team.teamID, team.isDefender)
end

-- Without a team to play, the gadget sleeps. GameOver stays.
local function SetCallIns(isAwake)
	ai.spotUnits = {} -- extractors come and go unnoticed while it sleeps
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
require("luarules/simpleai/type_report")(ai)
require("luarules/simpleai/orders")(ai)
require("luarules/simpleai/sight")(ai)
require("luarules/simpleai/targets")(ai)
require("luarules/simpleai/failures")(ai)
require("luarules/simpleai/army")(ai)
require("luarules/simpleai/waves")(ai)
require("luarules/simpleai/repair")(ai)
require("luarules/simpleai/commander")(ai)
require("luarules/simpleai/builders")(ai)
require("luarules/simpleai/spots")(ai)
require("luarules/simpleai/blocks")(ai)
require("luarules/simpleai/places")(ai)
require("luarules/simpleai/front")(ai)
require("luarules/simpleai/wrecks")(ai)
require("luarules/simpleai/techer")(ai)
require("luarules/simpleai/cooperation")(ai)
require("luarules/simpleai/economy")(ai)
require("luarules/simpleai/adoption")(ai)

local SimpleAITeamIDs, isAdopted, needsCount = ai.SimpleAITeamIDs, ai.isAdopted, ai.needsCount
for _, team in ipairs(playedTeams) do
	isAdopted[team.teamID] = team.hasOldName -- after its level was set; game_end.lua would end the team otherwise
end
local teams, DescribeLevel = ai.teams, ai.DescribeLevel
local SimpleFactories, firstOrders = ai.SimpleFactories, ai.firstOrders
local aiCommanders, interruptedBuild, areaWorkEnds = ai.aiCommanders, ai.interruptedBuild, ai.areaWorkEnds
local careFrame = ai.careFrame
local commanderHome, commanderStart = ai.commanderHome, ai.commanderStart

local SimpleManualFireDefs, SimpleCommanderDefs = ai.SimpleManualFireDefs, ai.SimpleCommanderDefs
local SimpleFactoriesDefs, SimpleConstructorDefs = ai.SimpleFactoriesDefs, ai.SimpleConstructorDefs
local SimpleAntiAirTurretDefs, SimpleUndefinedUnitDefs = ai.SimpleAntiAirTurretDefs, ai.SimpleUndefinedUnitDefs
local actingDefs, isNanoTurret = ai.actingDefs, ai.isNanoTurret
local canFly, cloaksWhenFinished = ai.canFly, ai.cloaksWhenFinished

local AddUnit, ForgetUnit, CountUnits = ai.AddUnit, ai.ForgetUnit, ai.CountUnits
local CountUnit, CountCommander = ai.CountUnit, ai.CountCommander
local RandomOwnBuilding, NoticeAircraft, AnswerAirAttack = ai.RandomOwnBuilding, ai.NoticeAircraft, ai.AnswerAirAttack
local FireManualWeapon, VisitArmyUnit, NoticeLoss = ai.FireManualWeapon, ai.VisitArmyUnit, ai.NoticeLoss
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
	ai.DropEscort(unitID)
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

	local manualFire = not SimpleCommanderDefs[unitDefID] and SimpleManualFireDefs[unitDefID]
	if manualFire and FireManualWeapon(unitID, manualFire) then
		return -- another order would replace the shot
	elseif SimpleConstructorDefs[unitDefID] and spGetUnitIsBeingBuilt(unitID) then
		return -- its plan would keep the other builders from that need long before it can start
	elseif SimpleCommanderDefs[unitDefID] or SimpleConstructorDefs[unitDefID] then
		ReleaseStuckBuilder(unitID)
		if not SimpleCommanderDefs[unitDefID] then
			DefendConstructor(unitID)
		end
		local plan = ai.plans[unitID]
		if plan and (plan.need == "wreck" or plan.need == "mend") and teams[slotTeamID].factories < 1 then
			areaWorkEnds[unitID] = ai.slotFrame -- the next factory needs it
		end
		local isFree = IsFree(unitID)
		if not ai.HandOver(unitID, unitDefID, slotTeamID, isFree) and isFree then
			RequestProject(unitID, unitDefID, slotTeamID)
		end
	elseif SimpleFactoriesDefs[unitDefID] then
		SimpleFactoryProjectSelection(unitID, unitDefID, slotTeamID)
	elseif isNanoTurret[unitDefID] then
		local isReclaiming = ai.techers[slotTeamID] and ai.ReclaimOldFactory(unitID, unitDefID, slotTeamID)
		if not isReclaiming and spGetUnitCommandCount(unitID) == 0 then
			StartNanoTurret(unitID)
		end
	elseif SimpleUndefinedUnitDefs[unitDefID] then
		VisitArmyUnit(unitID, unitDefID, slotTeamID)
	end
end

-- The engine lists the units of a team by age, and the oldest cost most: the commander, the first factory and constructors.
-- So each frame visits every 15th one, the first frame from the newest on.
local function DealVisits(units)
	local visits = {}
	for newest = #units - SLOT_FRAMES + 1, #units do
		for i = (newest - 1) % SLOT_FRAMES + 1, newest, SLOT_FRAMES do
			visits[#visits + 1] = units[i]
		end
	end
	return visits
end

local function StartSlot(n)
	local teamID = SimpleAITeamIDs[(n / SLOT_FRAMES) % ai.SimpleAITeamIDsCount + 1] --[[@as integer]]
	ai.turnFrames = SLOT_FRAMES * ai.SimpleAITeamIDsCount

	ai.slotTeamID = teamID
	ai.slotFrame = n
	ai.slotUnits = spGetTeamUnits(teamID)
	ai.slotVisits = DealVisits(ai.slotUnits)
	slotSweep = newSweep("SimpleAI", SLOT_FRAMES)

	local lookout = #ai.slotUnits > 0 and RandomOwnBuilding(10)
	if lookout then
		NoticeAircraft(teamID, spGetUnitNearestEnemy(lookout, ai.ANTI_AIR.BASE_SIGHT_RANGE, true))
	end
	ai.PlanArmy(teamID)
	ai.Cooperate(teamID)
end

-- Those of all teams, each one once per slot.
local function CareForCommanders(slotFrame)
	for unitID, teamID in pairs(aiCommanders) do
		if careFrame[unitID] == slotFrame then
			GiveFirstOrders(unitID, teamID) -- a later stop would end its defence
			CloakCommander(unitID, teamID)
			CareForCommander(unitID, teamID)
			-- Without a factory hardly anything else builds, so the commander does not wait for the turn of its team.
			if teams[teamID].factories < 1 and spGetUnitCommandCount(unitID) == 0 then
				RequestProject(unitID, spGetUnitDefID(unitID), teamID)
			end
		end
	end
end

-- 1 = manoeuvre, 2 = roam. Builders have to roam, or they do not help an ally to build.
local function MoveStateOf(unitDefID, teamID)
	if ai.staysBehind[unitDefID] then
		return BEHIND_MOVE_STATE
	end
	local isArmy = SimpleUndefinedUnitDefs[unitDefID] and not (ai.isSupport[unitDefID] or canFly[unitDefID])
	return isArmy and ai.levelOf[teamID].moveState or 2
end

local function SetStates(unitID, unitDefID, teamID)
	spGiveOrderToUnit(unitID, CMD_FIRE_STATE, 2, 0)
	spGiveOrderToUnit(unitID, CMD_MOVE_STATE, MoveStateOf(unitDefID, teamID), 0)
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

-- One line in the log for each faction that SimpleAI plays, about the commander that it starts with. Each walks some 200
-- types, so they wait for a frame each from FROM on, after the first ones and not at the start of a turn.
local FACTION_LINES = { FROM = 35, UNTIL = 60 }
local factionsToDescribe, isListed = {}, {} ---@type integer[], table<integer, true?> unitDefIDs

function gadget:GameFrame(n)
	if next(needsCount) then
		CountUnits()
	end
	if factionsToDescribe[1] and n >= FACTION_LINES.FROM then
		Spring.Echo("[SimpleAI] " .. (ai.DescribeTypes(table.remove(factionsToDescribe, 1))))
	end
	firstOrders.left = firstOrders.UNITS_PER_FRAME
	ai.queriesLeft, ai.armyOrdersLeft = n == 0 and BUDGET.FIRST_FRAME or BUDGET.QUERIES, BUDGET.ARMY_ORDERS
	ai.StepScan(n)
	ai.ReactInContact(n)
	-- The last team can be released earlier in the frame.
	local slotFrame = n % SLOT_FRAMES
	if slotFrame == 0 and ai.SimpleAITeamIDsCount > 0 then
		StartSlot(n)
	elseif ai.harvesting then
		ai.StepWrecks()
	end
	if ai.slotFrame == n - slotFrame then -- the gadget can wake up in the middle of a slot
		CareForCommanders(slotFrame)
	end
	sweep(slotSweep, ai.slotVisits, VisitUnit)
	projectQueue.perFrame = ai.queriesLeft
	drain(projectQueue, ServeWaitingBuilder)
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		GiveFirstOrders(unitID, unitTeam) -- a later stop could leave it standing in its factory
		SetStates(unitID, unitDefID, unitTeam)
		if cloaksWhenFinished[unitDefID] then
			spGiveOrderToUnit(unitID, CMD_WANT_CLOAK, 1, 0)
		end
	end
end

function gadget:UnitGiven(unitID, unitDefID, unitTeam)
	if SimpleFactories[unitTeam] then
		spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
		SetStates(unitID, unitDefID, unitTeam)
		spGiveOrderToUnit(unitID, CMD_REPEAT, 0, 0)
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, _, attackerTeam)
	ai.NoticeDeath(unitID)
	if not (attackerTeam and SimpleFactories[unitTeam]) or allyTeamOf[attackerTeam] == allyTeamOf[unitTeam] then
		return
	end
	RememberLoss(unitID, unitDefID, unitTeam)
	NoticeLoss(unitID, unitDefID, unitTeam)
	-- The callin tells the type also of an attacker that nobody sees.
	local seenDefID = attackerID and select(4, ai.Seen(unitTeam, attackerID))
	if canFly[seenDefID] then
		-- MetaUnitRemoved comes first and has taken a lost turret off the count.
		AnswerAirAttack(unitTeam, SimpleAntiAirTurretDefs[unitDefID] and 1 or 0)
	end
end

-- Gun turrets before extractors far from the base have a budget of their own. The plan tells what one is for, or the order
-- that is being given when its place is in reach.
local function CountOutpost(unitID, unitDefID, team, builderID)
	local plan = ai.plans[builderID]
	local isPlanned = plan and plan.need == "outpost" and plan.defID == unitDefID
	if ai.isTurret[unitDefID] and (isPlanned or team.outpostBuilder == builderID) then
		team.outpostGuns = team.outpostGuns or {}
		team.outpostGuns[unitID] = true
		team.outposts = (team.outposts or 0) + 1
		team.outpostMetal = (team.outpostMetal or 0) + ai.metalCost[unitDefID]
	end
end

local function ForgetOutpost(unitID, unitDefID, team)
	if team.outpostGuns and team.outpostGuns[unitID] then
		team.outpostGuns[unitID] = nil
		team.outposts = team.outposts - 1
		team.outpostMetal = team.outpostMetal - ai.metalCost[unitDefID]
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if builderID and teams[unitTeam] then
		CountOutpost(unitID, unitDefID, teams[unitTeam], builderID)
	end
	StartPlan(builderID, unitDefID)
end

-- For the log: the commanders that SimpleAI starts with.
local function NoticeFaction(unitDefID)
	if not isListed[unitDefID] and Spring.GetGameFrame() < FACTION_LINES.UNTIL then
		isListed[unitDefID] = true
		factionsToDescribe[#factionsToDescribe + 1] = unitDefID
	end
end

function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	AddUnit(unitID, unitDefID, unitTeam)
	if SimpleCommanderDefs[unitDefID] and SimpleFactories[unitTeam] then
		NoticeFaction(unitDefID)
	end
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
		ForgetOutpost(unitID, unitDefID, teams[unitTeam])
		ForgetUnit(unitID, unitTeam)
		if SimpleCommanderDefs[unitDefID] and not table.contains(aiCommanders, unitTeam) then
			commanderHome[unitTeam] = commanderStart[unitTeam] -- the army gathers there, not where the commander hid
		end
		local waiting = firstOrders.waiting[unitTeam]
		if waiting then
			waiting[unitID] = nil
		end
	end
end

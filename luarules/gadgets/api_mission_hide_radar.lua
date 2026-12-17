local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission Hide Radar",
		desc = "Hides enemy radar dots from the players while a mission asks (GG.MissionRadar)",
		author = "PtaQ",
		date = "2026-12",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

-- While hidden, an enemy keeps its radar bit only while in sight.

local spGetUnitLosState = Spring.GetUnitLosState
local spSetUnitLosState = Spring.SetUnitLosState
local spSetUnitLosMask = Spring.SetUnitLosMask
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam

local RADAR_SET = { radar = true }
local RADAR_CLEAR = { radar = false }
local LOS_MASK_DIVISOR = 16 -- raw los status: state bits in the low nibble, mask bits in the high nibble
local WATCHED_CALLINS = { "GameFrame", "UnitCreated", "UnitGiven", "UnitDestroyed", "UnitEnteredLos", "UnitLeftLos" }

local hiding = false
local watchers = {} ---@type table<integer, true> the alliances that lose radar dots
local held = {} ---@type table<integer, table<integer, true>> unitID -> alliances whose radar bit this holds
local entered = {} ---@type table<integer, table<integer, true>> unitID -> alliances it came into sight of

local function setWatching(watch)
	for _, callinName in ipairs(WATCHED_CALLINS) do
		if watch then
			gadgetHandler:UpdateCallIn(callinName)
		else
			gadgetHandler:RemoveCallIn(callinName)
		end
	end
end

local function playerAllyTeams()
	local out = {}
	for _, playerID in ipairs(Spring.GetPlayerList()) do
		local _, _, spectator, _, allyTeamID = Spring.GetPlayerInfo(playerID, false)
		if not spectator then
			out[allyTeamID] = true
		end
	end
	return out
end

local function follow(unitID, allyTeamID)
	local raw = spGetUnitLosState(unitID, allyTeamID, true)
	if not raw then
		return
	end
	local inSight = raw % 2 == 1
	if (raw % 4 >= 2) ~= inSight then
		spSetUnitLosState(unitID, allyTeamID, inSight and RADAR_SET or RADAR_CLEAR)
	end
end

-- A radar bit another owner already masks stays theirs.
local function hold(unitID, allyTeamID)
	local raw = spGetUnitLosState(unitID, allyTeamID, true)
	if not raw or math.floor(raw / LOS_MASK_DIVISOR) % 4 >= 2 then
		return
	end
	spSetUnitLosMask(unitID, allyTeamID, RADAR_SET)
	held[unitID] = held[unitID] or {}
	held[unitID][allyTeamID] = true
	follow(unitID, allyTeamID)
end

local function holdUnit(unitID)
	local unitAlly = spGetUnitAllyTeam(unitID)
	local done = held[unitID]
	for allyTeamID in pairs(watchers) do
		if allyTeamID ~= unitAlly and not (done and done[allyTeamID]) then
			hold(unitID, allyTeamID)
		end
	end
end

local function hide()
	if hiding then
		return
	end
	hiding = true
	watchers = playerAllyTeams()
	setWatching(true)
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		holdUnit(unitID)
	end
end

local function show()
	if hiding then
		setWatching(false)
	end
	hiding = false
	for unitID, allies in pairs(held) do
		if Spring.ValidUnitID(unitID) then
			for allyTeamID in pairs(allies) do
				spSetUnitLosMask(unitID, allyTeamID, RADAR_CLEAR)
			end
		end
	end
	held, entered = {}, {}
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	GG.MissionRadar = { Hide = hide, Show = show }
	setWatching(false)
end

-- The engine clears a radar bit set during UnitEnteredLos once the callin returns.
function gadget:GameFrame()
	if next(entered) == nil then
		return
	end
	for unitID, allies in pairs(entered) do
		for allyTeamID in pairs(allies) do
			if held[unitID] and held[unitID][allyTeamID] then
				follow(unitID, allyTeamID)
			end
		end
	end
	entered = {}
end

function gadget:UnitCreated(unitID)
	holdUnit(unitID)
end

-- A team change resets the unit's sight state, masks included.
function gadget:UnitGiven(unitID)
	held[unitID], entered[unitID] = nil, nil
	holdUnit(unitID)
end

function gadget:UnitEnteredLos(unitID, _, allyTeamID)
	if held[unitID] and held[unitID][allyTeamID] then
		entered[unitID] = entered[unitID] or {}
		entered[unitID][allyTeamID] = true
	end
end

function gadget:UnitLeftLos(unitID, _, allyTeamID)
	if held[unitID] and held[unitID][allyTeamID] then
		follow(unitID, allyTeamID)
	end
end

function gadget:UnitDestroyed(unitID)
	held[unitID], entered[unitID] = nil, nil
end

function gadget:GameOver()
	show()
end

function gadget:Shutdown()
	show()
	GG.MissionRadar = nil
end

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

-- Drawing only: an enemy out of the players' sight draws no icon and no minimap dot.
-- Sight and radar state stay as they are.

local spIsUnitInLos = Spring.IsUnitInLos
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitDefID = Spring.GetUnitDefID
local spSetUnitIconDraw = Spring.SetUnitIconDraw
local spSetUnitNoMinimap = Spring.SetUnitNoMinimap

local WATCHED_CALLINS = { "GameFrame", "UnitCreated", "UnitGiven", "UnitEnteredLos", "UnitLeftLos", "UnitDestroyed" }

local hiding = false
local watchers = {} ---@type table<integer, true> the players' alliances
local hidden = {} ---@type table<integer, true> units this has hidden
local pending = {} ---@type table<integer, true> units to look at next frame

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

local function inSightOfPlayers(unitID)
	local unitAlly = spGetUnitAllyTeam(unitID)
	for allyTeamID in pairs(watchers) do
		if allyTeamID ~= unitAlly and not spIsUnitInLos(unitID, allyTeamID) then
			return false
		end
	end
	return true
end

-- The sight unit hides its own icon.
local function isSightUnit(unitID)
	return GG.Sight ~= nil and spGetUnitDefID(unitID) == GG.Sight.UnitDefID
end

local function setHidden(unitID, hide)
	if hide == (hidden[unitID] == true) then
		return
	end
	spSetUnitIconDraw(unitID, not hide)
	spSetUnitNoMinimap(unitID, hide)
	hidden[unitID] = hide or nil
end

local function refresh(unitID)
	if not Spring.ValidUnitID(unitID) then
		hidden[unitID] = nil
		return
	end
	setHidden(unitID, hiding and not isSightUnit(unitID) and not inSightOfPlayers(unitID))
end

local function hide()
	if hiding then
		return
	end
	hiding = true
	watchers = playerAllyTeams()
	setWatching(true)
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		refresh(unitID)
	end
end

local function show()
	if hiding then
		setWatching(false)
	end
	hiding = false
	for unitID in pairs(hidden) do
		if Spring.ValidUnitID(unitID) then
			setHidden(unitID, false)
		end
	end
	hidden, pending = {}, {}
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	GG.MissionRadar = { Hide = hide, Show = show }
	setWatching(false)
end

-- Sight changes settle by the next frame.
function gadget:GameFrame()
	if next(pending) == nil then
		return
	end
	local units = pending
	pending = {}
	for unitID in pairs(units) do
		refresh(unitID)
	end
end

function gadget:UnitCreated(unitID)
	pending[unitID] = true
end

function gadget:UnitGiven(unitID)
	pending[unitID] = true
end

function gadget:UnitEnteredLos(unitID)
	pending[unitID] = true
end

function gadget:UnitLeftLos(unitID)
	pending[unitID] = true
end

function gadget:UnitDestroyed(unitID)
	hidden[unitID], pending[unitID] = nil, nil
end

function gadget:GameOver()
	show()
end

function gadget:Shutdown()
	show()
	GG.MissionRadar = nil
end

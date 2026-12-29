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

-- Set in synced code, followed by each client.
local HIDDEN_PARAM = "missionRadarHidden"

if gadgetHandler:IsSyncedCode() then
	function gadget:Initialize()
		if not Spring.GetGameRulesParam("inMission") then
			gadgetHandler:RemoveGadget()
			return
		end
		Spring.SetGameRulesParam(HIDDEN_PARAM, 0)
		GG.MissionRadar = {
			Hide = function()
				Spring.SetGameRulesParam(HIDDEN_PARAM, 1)
			end,
			Show = function()
				Spring.SetGameRulesParam(HIDDEN_PARAM, 0)
			end,
		}
	end

	function gadget:GameOver()
		Spring.SetGameRulesParam(HIDDEN_PARAM, 0)
	end

	function gadget:Shutdown()
		GG.MissionRadar = nil
	end

	return
end

local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetMyAllyTeamID = Spring.GetMyAllyTeamID
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitNoMinimap = Spring.GetUnitNoMinimap
local spIsUnitInLos = Spring.IsUnitInLos
local spSetUnitIconDraw = Spring.SetUnitIconDraw
local spSetUnitNoMinimap = Spring.SetUnitNoMinimap
local spUnitIconGetDraw = Spring.UnitIconGetDraw

local WATCHED_CALLINS =
	{ "PlayerChanged", "UnitCreated", "UnitGiven", "UnitEnteredLos", "UnitLeftLos", "UnitDestroyed" }

-- Drawing only: sight and radar state are untouched.
local hiding = false
local hidden = {} ---@type table<integer, { icon: boolean, minimap: boolean }?> what this has hidden of a unit
local pending = {} ---@type table<integer, true> units to look at next frame
local myAllyTeamID, fullView = 0, false

local function setWatching(watch)
	for _, callinName in ipairs(WATCHED_CALLINS) do
		if watch then
			gadgetHandler:UpdateCallIn(callinName)
		else
			gadgetHandler:RemoveCallIn(callinName)
		end
	end
end

local function isEnemyOutOfSight(unitID)
	return not fullView and spGetUnitAllyTeam(unitID) ~= myAllyTeamID and not spIsUnitInLos(unitID, myAllyTeamID)
end

-- the game hides a dying unit's icon itself
local function isDying(unitID)
	if Spring.GetUnitIsDead(unitID) ~= false then
		return true
	end
	local moveType = Spring.GetUnitMoveTypeData(unitID) ---@type table?
	return moveType ~= nil and moveType.aircraftState == "crashing"
end

local function draw(unitID, parts)
	hidden[unitID] = nil
	if not Spring.ValidUnitID(unitID) or isDying(unitID) then
		return
	end
	if parts.icon then
		spSetUnitIconDraw(unitID, true)
	end
	if parts.minimap then
		spSetUnitNoMinimap(unitID, false)
	end
end

-- What the game hides itself is left alone, the icon and the minimap each on its own.
local function hide(unitID)
	local parts = { icon = spUnitIconGetDraw(unitID) ~= false, minimap = not spGetUnitNoMinimap(unitID) }
	if parts.icon then
		spSetUnitIconDraw(unitID, false)
	end
	if parts.minimap then
		spSetUnitNoMinimap(unitID, true)
	end
	if parts.icon or parts.minimap then
		hidden[unitID] = parts
	end
end

local function refresh(unitID)
	local parts = hidden[unitID]
	if parts then
		if not Spring.ValidUnitID(unitID) or not isEnemyOutOfSight(unitID) then
			draw(unitID, parts)
		end
	elseif Spring.ValidUnitID(unitID) and isEnemyOutOfSight(unitID) then
		hide(unitID)
	end
end

local function refreshAll()
	fullView = select(2, Spring.GetSpectatingState())
	myAllyTeamID = spGetMyAllyTeamID()
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		refresh(unitID)
	end
end

local function setHiding(on)
	hiding = on
	pending = {}
	setWatching(on)
	if on then
		refreshAll()
		return
	end
	local units = hidden
	hidden = {}
	for unitID, parts in pairs(units) do
		draw(unitID, parts)
	end
end

function gadget:Initialize()
	if not spGetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	setWatching(false)
end

-- polled, so a rejoin or a reload picks it up
function gadget:GameFrame()
	local on = spGetGameRulesParam(HIDDEN_PARAM) == 1
	if on ~= hiding then
		setHiding(on)
	elseif next(pending) ~= nil then
		local units = pending
		pending = {}
		for unitID in pairs(units) do
			refresh(unitID)
		end
	end
end

function gadget:PlayerChanged()
	refreshAll()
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
	if hiding then
		setHiding(false)
	end
end

function gadget:Shutdown()
	if hiding then
		setHiding(false)
	end
end

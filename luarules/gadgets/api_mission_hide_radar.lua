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

-- Widgets read this to hide what they draw on radar dots.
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

local WATCHED_CALLINS =
	{ "PlayerChanged", "UnitCreated", "UnitGiven", "UnitEnteredLos", "UnitLeftLos", "UnitDestroyed" }

-- Drawing only: sight and radar state are untouched.
local hiding = false
local hidden = {} ---@type table<integer, true> units this has hidden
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

local function draw(unitID)
	hidden[unitID] = nil
	if Spring.ValidUnitID(unitID) and not isDying(unitID) then
		spSetUnitIconDraw(unitID, true)
		spSetUnitNoMinimap(unitID, false)
	end
end

local function refresh(unitID)
	if hidden[unitID] then
		if not Spring.ValidUnitID(unitID) or not isEnemyOutOfSight(unitID) then
			draw(unitID)
		end
	-- already off the minimap: the game's, leave it
	elseif Spring.ValidUnitID(unitID) and not spGetUnitNoMinimap(unitID) and isEnemyOutOfSight(unitID) then
		hidden[unitID] = true
		spSetUnitIconDraw(unitID, false)
		spSetUnitNoMinimap(unitID, true)
	end
end

local function refreshAll()
	local _
	_, fullView = Spring.GetSpectatingState()
	myAllyTeamID = spGetMyAllyTeamID()
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		refresh(unitID)
	end
end

local function setHiding(hide)
	hiding = hide
	pending = {}
	setWatching(hide)
	if hide then
		refreshAll()
		return
	end
	local units = hidden
	hidden = {}
	for unitID in pairs(units) do
		draw(unitID)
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
	local hide = spGetGameRulesParam(HIDDEN_PARAM) == 1
	if hide ~= hiding then
		setHiding(hide)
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

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Minesweeper Detection",
		desc = "Shows mines around minesweepers",
		author = "Hornet, robert the pie",
		date = "May 25th, 2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local spSetUnitLosState = Spring.SetUnitLosState
local spSetUnitLosMask = Spring.SetUnitLosMask
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitTeam = Spring.GetUnitTeam

local LOS_REVEALED = { los = true, radar = true }
local LOS_UNMASKED = { los = false, radar = false }

local minesweeperRanges = {}
local minesweepers = {}

local mineDefIDs = {}
local revealedMines = {}

for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.minesweeper then
		minesweeperRanges[unitDefID] = unitDef.customParams.minesweeper
	elseif unitDef.customParams.mine then
		mineDefIDs[unitDefID] = true
	end
end
if table.count(minesweeperRanges) == 0 or table.count(mineDefIDs) == 0 then
	return false
end

local teamIDs = {}
for _, teamID in pairs(Spring.GetTeamList()) do
	local _, _, _, _, _, allyTeam = Spring.GetTeamInfo(teamID, false)
	teamIDs[teamID] = allyTeam
	revealedMines[teamID] = {}
	minesweepers[teamID] = {}
end

function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	if minesweeperRanges[unitDefID] then
		minesweepers[unitTeam][unitID] = unitDefID
	end
end

function gadget:MetaUnitRemoved(unitID, unitDefID, unitTeam)
	if minesweeperRanges[unitDefID] and minesweepers[unitTeam][unitID] then
		minesweepers[unitTeam][unitID] = nil
	end
end

local function isRevealedByAlly(teamID, mineID)
	local allyTeam = teamIDs[teamID]
	for otherTeamID, otherAllyTeam in pairs(teamIDs) do
		if otherAllyTeam == allyTeam and otherTeamID ~= teamID and revealedMines[otherTeamID][mineID] then
			return true
		end
	end
	return false
end

local function processTeamsSweepers(teamID)
	local minesToReveal = {}

	for sweeper, sweeperDef in pairs(minesweepers[teamID]) do
		local x, y, z = spGetUnitPosition(sweeper)
		if x and z then
			local nearUnits = spGetUnitsInCylinder(x, z, minesweeperRanges[sweeperDef])
			for _, nearUnit in ipairs(nearUnits) do
				local nearUnitDefID = spGetUnitDefID(nearUnit)
				if mineDefIDs[nearUnitDefID] and teamID ~= spGetUnitTeam(nearUnit) then
					minesToReveal[nearUnit] = true
				end
			end
		end
	end

	for revealedMine, _ in pairs(revealedMines[teamID]) do
		if not minesToReveal[revealedMine] and not isRevealedByAlly(teamID, revealedMine) then
			spSetUnitLosMask(revealedMine, teamIDs[teamID], LOS_UNMASKED)
		end
	end

	-- repeated for mines that are still covered: no LOS events, and a transfer resets their mask
	for mineToReveal, _ in pairs(minesToReveal) do
		--show in vision and radar, and prevent engine from immediately resseting that state
		spSetUnitLosState(mineToReveal, teamIDs[teamID], LOS_REVEALED)
		spSetUnitLosMask(mineToReveal, teamIDs[teamID], LOS_REVEALED)
	end
	revealedMines[teamID] = minesToReveal
end

local processingInterval = Game.gameSpeed
function gadget:GameFrame(n)
	local loopedFrame = n % processingInterval
	for teamID in pairs(teamIDs) do
		if teamID % processingInterval == loopedFrame then
			processTeamsSweepers(teamID)
		end
	end
end

function gadget:Initialize()
	for _, unitID in pairs(Spring.GetAllUnits()) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitTeam = Spring.GetUnitTeam(unitID)
		if minesweeperRanges[unitDefID] then
			minesweepers[unitTeam][unitID] = unitDefID
		end
	end
end

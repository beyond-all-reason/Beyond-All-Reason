local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Com Counter",
		desc = "Tells teams the enemy commander count, and everyone which teams lost their commander",
		author = "Bluestone",
		date = "08/03/2014",
		license = "GNU GPL, v2 or later, Horses",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local spSetTeamRulesParam = Spring.SetTeamRulesParam
local spGetTeamRulesParam = Spring.GetTeamRulesParam

local PUBLIC = { public = true }

local isCommander = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.customParams.iscommander or unitDef.customParams.isscavcommander then
		isCommander[unitDefID] = true
	end
end

local teamComs = {}
local teamAllyTeam = {}
local teamHadCommander = {}
local teamCommanderLost = {}
local teamList = Spring.GetTeamList()
for _, teamID in pairs(teamList) do
	teamAllyTeam[teamID] = select(6, Spring.GetTeamInfo(teamID, false))
	local newCount = 0
	for unitDefID, _ in pairs(isCommander) do
		newCount = newCount + Spring.GetTeamUnitDefCount(teamID, unitDefID)
	end
	teamComs[teamID] = newCount
	-- rules params outlive a luarules reload, the counts above do not
	teamCommanderLost[teamID] = spGetTeamRulesParam(teamID, "commanderLost") == 1
	teamHadCommander[teamID] = newCount > 0 or teamCommanderLost[teamID]
end
teamList = nil

-- teams that never had a commander (before spawn, raptors) are not marked as having lost one
local function updateCommanderLost(teamID)
	local count = teamComs[teamID]
	if count > 0 then
		teamHadCommander[teamID] = true
	end
	local lost = teamHadCommander[teamID] == true and count <= 0
	if lost ~= teamCommanderLost[teamID] then
		teamCommanderLost[teamID] = lost
		spSetTeamRulesParam(teamID, "commanderLost", lost and 1 or 0, PUBLIC)
	end
end

local function updateEnemyComCount()
	for teamID, _ in pairs(teamComs) do
		-- count all coms in enemy teams, to get enemy allyteam com count
		local enemyComCount = 0
		for otherTeamID, _ in pairs(teamComs) do
			if teamAllyTeam[teamID] ~= teamAllyTeam[otherTeamID] then
				enemyComCount = enemyComCount + teamComs[otherTeamID]
			end
		end
		-- for each teamID, set a TeamRulesParam containing the # of coms in enemy allyteams
		spSetTeamRulesParam(teamID, "enemyComCount", enemyComCount, { private = true, allied = false })
	end
end

function gadget:UnitCreated(unitID, unitDefID, teamID)
	if isCommander[unitDefID] then
		teamComs[teamID] = teamComs[teamID] + 1
		updateEnemyComCount()
		updateCommanderLost(teamID)
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, teamID)
	if isCommander[unitDefID] then
		teamComs[teamID] = teamComs[teamID] - 1
		updateEnemyComCount()
		updateCommanderLost(teamID)
	end
end

function gadget:UnitTaken(unitID, unitDefID, teamID, newTeamID)
	if isCommander[unitDefID] then
		teamComs[teamID] = teamComs[teamID] - 1
		teamComs[newTeamID] = teamComs[newTeamID] + 1
		updateEnemyComCount()
		updateCommanderLost(teamID)
		updateCommanderLost(newTeamID)
	end
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Team Power Watcher",
		desc = "Tracks power of individual and total units per team, useful for PvE dynamic difficulty",
		author = "SethDGamre",
		date = "2024-07-12",
		layer = -1,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

---A team paired with a power value, as returned by the highest/lowest lookups.
---@class PowerLib.TeamPower
---@field teamID TeamID? `nil` when no team qualified.
---@field power number

local teamIsOverPoweredRatio = 1.25
local alliesAreWinningRatio = 1.25
local mathHuge = math.huge
local mathMax = math.max

local teamList = Spring.GetTeamList()
local scavengerTeam = BAR.Utilities.GetScavTeamID()
local raptorTeam = BAR.Utilities.GetRaptorTeamID()
local aiTeams = {}
local neutralTeam
local humanTeams = {}
local playerTeams = {}
local teamPowers = {}
local peakTeamPowers = {}
local unitsWithPower = {} -- unitID -> teamID
local defPower = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	defPower[unitDefID] = unitDef.power
end
local playerAllies = {}
local powerThresholds = {
	{ techLevel = 0.5, threshold = 0 },
	{ techLevel = 1, threshold = 9000 },
	{ techLevel = 1.5, threshold = 45000 },
	{ techLevel = 2, threshold = 90000 },
	{ techLevel = 2.5, threshold = 230000 },
	{ techLevel = 3, threshold = 350000 },
	{ techLevel = 3.5, threshold = 475000 },
	{ techLevel = 4, threshold = 600000 },
	{ techLevel = 4.5, threshold = 725000 },
}

for _, teamID in ipairs(teamList) do
	local allyID = select(6, Spring.GetTeamInfo(teamID))
	if teamID ~= scavengerTeam and teamID ~= raptorTeam and select(4, Spring.GetTeamInfo(teamID, false)) then
		aiTeams[teamID] = true
		playerTeams[teamID] = true
		playerAllies[allyID] = playerAllies[allyID] or {}
		playerAllies[allyID][teamID] = true
	elseif teamID == tonumber(teamList[#teamList]) then
		neutralTeam = teamID
	else
		humanTeams[teamID] = true
		playerTeams[teamID] = true
		playerAllies[allyID] = playerAllies[allyID] or {}
		playerAllies[allyID][teamID] = true
	end
end
--assign team powers/peak powers to 0 to prevent nil
for i = 1, #teamList do
	local teamNumber = teamList[i]
	teamPowers[teamNumber] = 0
	peakTeamPowers[teamNumber] = 0
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	unitsWithPower[unitID] = unitTeam
	teamPowers[unitTeam] = teamPowers[unitTeam] + defPower[unitDefID]
	if peakTeamPowers[unitTeam] < teamPowers[unitTeam] then
		peakTeamPowers[unitTeam] = teamPowers[unitTeam]
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	if not unitsWithPower[unitID] then
		return
	end
	unitsWithPower[unitID] = nil
	teamPowers[unitTeam] = mathMax(teamPowers[unitTeam] - defPower[unitDefID], 0)
end

--handles capture events on units already added to unitsWithPower by UnitFinished
function gadget:MetaUnitAdded(unitID, unitDefID, unitTeam)
	if unitsWithPower[unitID] then
		local oldTeam = unitsWithPower[unitID]

		unitsWithPower[unitID] = unitTeam
		teamPowers[unitTeam] = teamPowers[unitTeam] + defPower[unitDefID]

		if teamPowers[oldTeam] <= defPower[unitDefID] then
			teamPowers[oldTeam] = 0
		else
			teamPowers[oldTeam] = teamPowers[oldTeam] - defPower[unitDefID]
		end

		if teamPowers[unitTeam] and peakTeamPowers[unitTeam] < teamPowers[unitTeam] then
			peakTeamPowers[unitTeam] = teamPowers[unitTeam]
		end
	end
end

local function isPlayerTeam(teamID)
	return teamID ~= neutralTeam and teamID ~= scavengerTeam and teamID ~= raptorTeam
end

-- Returns the power of the input teamID as a number.
---@param teamID TeamID
---@return number power
local function teamPower(teamID)
	return teamPowers[teamID]
end

-- Returns the total power of all non scavenger/raptor teams as a number.
---@return number power
local function totalPlayerTeamsPower()
	local totalPower = 0

	for teamID, power in pairs(teamPowers) do
		if isPlayerTeam(teamID) then
			totalPower = totalPower + power
		end
	end

	return totalPower
end

-- Returns the highest non scavenger/raptor team power as a table {teamID, power}.
---@return PowerLib.TeamPower
local function highestPlayerTeamPower()
	local highestPower = 0
	local highestTeamID = nil

	for teamID, power in pairs(teamPowers) do
		if isPlayerTeam(teamID) then
			if power > highestPower then
				highestPower = power
				highestTeamID = teamID
			end
		end
	end

	return { teamID = highestTeamID, power = highestPower }
end

-- Returns the average of all non scavenger/raptor teams as a number.
---@return number power `0` when no team has any power.
local function averagePlayerTeamPower()
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if isPlayerTeam(id) and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0
	return averagePower
end

-- Returns the lowest non scavenger/raptor team power as a table {teamID, power}.
---@return PowerLib.TeamPower
local function lowestPlayerTeamPower()
	local lowestPower = mathHuge
	local lowestTeamID = nil

	for teamID, power in pairs(teamPowers) do
		if isPlayerTeam(teamID) and power > 0 then
			if power < lowestPower then
				lowestPower = power
				lowestTeamID = teamID
			end
		end
	end

	return { teamID = lowestTeamID, power = lowestPower }
end

-- Returns the highest non AI/scavenger/raptor team power as a table {teamID, power}.
---@return PowerLib.TeamPower
local function highestHumanTeamPower()
	local highestPower = 0
	local highestTeamID = nil

	for teamID, power in pairs(teamPowers) do
		if humanTeams[teamID] then
			if power > highestPower then
				highestPower = power
				highestTeamID = teamID
			end
		end
	end

	return { teamID = highestTeamID, power = highestPower }
end

-- Returns the average of all non AI/scavenger/raptor teams as a number.
---@return number power `0` when no team has any power.
local function averageHumanTeamPower()
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if humanTeams[id] and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0
	return averagePower
end

-- Returns the lowest non AI/scavenger/raptor team power as a table {teamID, power}.
---@return PowerLib.TeamPower
local function lowestHumanTeamPower()
	local lowestPower = mathHuge
	local lowestTeamID = nil

	for teamID, power in pairs(teamPowers) do
		if humanTeams[teamID] and power > 0 then
			if power < lowestPower then
				lowestPower = power
				lowestTeamID = teamID
			end
		end
	end

	return { teamID = lowestTeamID, power = lowestPower }
end

-- Returns the highest team power of the allies belonging to input team or allyID. Returns as a table {teamID, power}.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return PowerLib.TeamPower
local function highestAlliedTeamPower(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local highestPower = 0
	local highestTeamID = nil

	for id, power in pairs(teamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) and power > 0 then
			if power > highestPower then
				highestPower = power
				highestTeamID = id
			end
		end
	end

	return { teamID = highestTeamID, power = highestPower }
end

-- Returns the average of all allies of the input teamID or allyID. Returns a number.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return number power `0` when no allied team has any power.
local function averageAlliedTeamPower(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0
	return averagePower
end

-- Returns the lowest of the teamID's allies or allyID's power as a table {teamID, power}.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return PowerLib.TeamPower
local function lowestAlliedTeamPower(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local lowestPower = mathHuge
	local lowestTeamID = nil

	for id, power in pairs(teamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) and power > 0 then
			if power < lowestPower then
				lowestPower = power
				lowestTeamID = id
			end
		end
	end

	return { teamID = lowestTeamID, power = lowestPower }
end

---@alias PowerLib.TechLevel number Fractional tech level between `0.5` and `4.5`.

-- Take an input of a power value and return an estimated tech level number.
---@param power number
---@return PowerLib.TechLevel
local function techGuesstimate(power)
	local techLevel = 0
	for _, threshold in ipairs(powerThresholds) do
		if power >= threshold.threshold then
			techLevel = threshold.techLevel
		else
			break
		end
	end

	return techLevel
end

-- Takes an input teamID return an estimated tech level number.
---@param teamID TeamID
---@return PowerLib.TechLevel
local function teamTechGuesstimate(teamID)
	local totalPower = teamPowers[teamID]
	local techLevel = 0
	for _, threshold in ipairs(powerThresholds) do
		if totalPower >= threshold.threshold then
			techLevel = threshold.techLevel
		else
			break
		end
	end

	return techLevel
end

-- Calculate all average powers of all non scavenger/raptor teams and return an estimated tech level number.
---@return PowerLib.TechLevel
local function averagePlayerTechGuesstimate()
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if isPlayerTeam(id) and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0

	local techLevel = 0
	for _, threshold in ipairs(powerThresholds) do
		if averagePower >= threshold.threshold then
			techLevel = threshold.techLevel
		else
			break
		end
	end

	return techLevel
end

-- Compares average powers of all non AI/scavenger/raptor teams return an estimated tech level number.
---@return PowerLib.TechLevel
local function averageHumanTechGuesstimate()
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if humanTeams[id] and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0

	local techLevel = 0
	for _, threshold in ipairs(powerThresholds) do
		if averagePower >= threshold.threshold then
			techLevel = threshold.techLevel
		else
			break
		end
	end

	return techLevel
end

-- Compare average powers of all allied teams of the input teamID or allyID  and return an estimated tech level number.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return PowerLib.TechLevel
local function averageAlliedTechGuesstimate(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(teamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0

	local techLevel = 0
	for _, threshold in ipairs(powerThresholds) do
		if averagePower >= threshold.threshold then
			techLevel = threshold.techLevel
		else
			break
		end
	end

	return techLevel
end

-- Returns the highest power achieved by the the input teamID as a number.
---@param teamID TeamID
---@return number power `0` when the team has never held any power.
local function teamPeakPower(teamID)
	for id, power in pairs(peakTeamPowers) do
		if id == teamID then
			return power
		end
	end
	return 0
end

-- Returns the total peak power achieved by all non scavenger/raptor teams as a number.
---@return number power
local function totalPlayerPeakPower()
	local totalPeakPower = 0

	for id, power in pairs(peakTeamPowers) do
		if isPlayerTeam(id) then
			totalPeakPower = totalPeakPower + power
		end
	end

	return totalPeakPower
end

-- Returns the highest power achieved by any non scavenger/raptor team as a table {teamID, power}.
---@return PowerLib.TeamPower
local function highestPlayerPeakPower()
	local highestPower = 0
	local highestTeamID = nil

	for id, power in pairs(peakTeamPowers) do
		if isPlayerTeam(id) then
			if power > highestPower then
				highestPower = power
				highestTeamID = id
			end
		end
	end

	return { teamID = highestTeamID, power = highestPower }
end

-- Returns the highest power achieved by any non scavenger/raptor team on the same team as the input teamID or allyID  as a table {teamID, power}.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return PowerLib.TeamPower
local function highestAlliedPeakPower(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local highestPower = 0
	local highestTeamID = nil

	for id, power in pairs(peakTeamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) then
			if power > highestPower then
				highestPower = power
				highestTeamID = id
			end
		end
	end

	return { teamID = highestTeamID, power = highestPower }
end

-- Returns the average of all the peak powers achieved by non AI/scavenger/raptor teams as a number.
---@return number power `0` when no team has any peak power.
local function averageHumanPeakPower()
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(peakTeamPowers) do
		if humanTeams[id] then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0
	return averagePower
end

-- Returns the average of all the peak powers achieved by allied teams of the input teamID or allyID as a number.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return number power `0` when no allied team has any peak power.
local function averageAlliedPeakPower(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local totalPower = 0
	local teamCount = 0

	for id, power in pairs(peakTeamPowers) do
		if allyID == select(6, Spring.GetTeamInfo(id)) then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0
	return averagePower
end

-- Returns the ratio number of the input teamID compared to the average of all players.
---@param teamID TeamID
---@return number ratio The team's power divided by the player average; `0` if the average is `0`.
local function teamComparedToAveragedPlayers(teamID)
	local totalPower = 0
	local teamCount = 0
	local teamPower = teamPowers[teamID]

	for id, power in pairs(teamPowers) do
		if playerTeams[id] and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0

	local ratio = averagePower > 0 and teamPower / averagePower or 0
	return ratio
end

-- Returns boolean true if the input teamID is considered significantly more powerful by the API. Second argument allows user-defined ratio.
---@param teamID TeamID
---@param marginRatio number? Ratio above the player average that counts as overpowered. Defaults to `1.25`.
---@return boolean
local function isTeamOverPowered(teamID, marginRatio)
	marginRatio = marginRatio or teamIsOverPoweredRatio
	local totalPower = 0
	local teamCount = 0
	local teamPower = teamPowers[teamID]

	for id, power in pairs(teamPowers) do
		if playerTeams[id] and power > 0 then
			totalPower = totalPower + power
			teamCount = teamCount + 1
		end
	end

	local averagePower = teamCount > 0 and totalPower / teamCount or 0

	local ratio = averagePower > 0 and teamPower / averagePower or 0
	if marginRatio and ratio > marginRatio then
		return true
	else
		return false
	end
end

-- Returns the ratio number of the input teamID's allies or allyID compared to the average of all player allies.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@return number ratio The allyteam's power divided by the allyteam average; `0` if the average is `0`.
local function alliesComparedToAverage(teamID, allyID)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	local allyPowers = {}
	local allyCount = 0
	local totalPower = 0

	for allyNumber, teams in pairs(playerAllies) do
		local allyPower = 0
		for id, _ in pairs(teams) do
			if playerTeams[id] then
				local power = teamPowers[id]
				allyPower = allyPower + power
			end
		end
		if allyPower > 0 then
			allyPowers[allyNumber] = allyPower
			allyCount = allyCount + 1
			totalPower = totalPower + allyPower
		end
	end

	local averagePower = allyCount > 0 and totalPower / allyCount or 0

	local ratio = averagePower > 0 and allyPowers[allyID] and allyPowers[allyID] / averagePower or 0
	return ratio
end

-- Returns `true` if the input teamID's allies or allyID is considered significantly more powerful by the API. Third argument allows user-defined ratio.
---@param teamID TeamID? Only used to look up `allyID`; ignored when `allyID` is given.
---@param allyID AllyTeamID?
---@param marginRatio number? Ratio above the allyteam average that counts as winning. Defaults to `1.25`.
---@return boolean
local function isAllyTeamWinning(teamID, allyID, marginRatio)
	allyID = allyID or select(6, Spring.GetTeamInfo(teamID))
	marginRatio = marginRatio or alliesAreWinningRatio
	local allyPowers = {}
	local allyCount = 0
	local totalPower = 0

	for allyNumber, teams in pairs(playerAllies) do
		local allyPower = 0
		for id, _ in pairs(teams) do
			if playerTeams[id] then
				local power = teamPowers[id]
				allyPower = allyPower + power
			end
		end
		if allyPower > 0 then
			allyPowers[allyNumber] = allyPower
			allyCount = allyCount + 1
			totalPower = totalPower + allyPower
		end
	end

	local averagePower = allyCount > 0 and totalPower / allyCount or 0
	local ratio = averagePower > 0 and allyPowers[allyID] and allyPowers[allyID] / averagePower or 0
	if ratio > marginRatio then
		return true
	else
		return false
	end
end

function gadget:Initialize()
	-- units finished before this gadget loaded send no UnitFinished to it
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		-- a unit in its death animation is still listed but already had its UnitDestroyed
		if not Spring.GetUnitIsBeingBuilt(unitID) and not Spring.GetUnitIsDead(unitID) then
			---@diagnostic disable-next-line: param-type-mismatch, need-check-nil
			gadget:UnitFinished(unitID, Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
		end
	end

	GG.PowerLib = {}
	GG.PowerLib.ScavengerTeam = scavengerTeam
	GG.PowerLib.RaptorTeam = raptorTeam
	GG.PowerLib.AiTeams = aiTeams
	GG.PowerLib.NeutralTeam = neutralTeam
	GG.PowerLib.HumanTeams = humanTeams
	GG.PowerLib.PlayerTeams = playerTeams
	GG.PowerLib.TeamPowers = teamPowers
	GG.PowerLib.PeakTeamPowers = peakTeamPowers
	GG.PowerLib.PowerThresholds = powerThresholds
	GG.PowerLib.TeamPower = teamPower
	GG.PowerLib.TotalPlayerTeamsPower = totalPlayerTeamsPower
	GG.PowerLib.HighestPlayerTeamPower = highestPlayerTeamPower
	GG.PowerLib.AveragePlayerTeamPower = averagePlayerTeamPower
	GG.PowerLib.LowestPlayerTeamPower = lowestPlayerTeamPower
	GG.PowerLib.HighestHumanTeamPower = highestHumanTeamPower
	GG.PowerLib.AverageHumanTeamPower = averageHumanTeamPower
	GG.PowerLib.LowestHumanTeamPower = lowestHumanTeamPower
	GG.PowerLib.HighestAlliedTeamPower = highestAlliedTeamPower
	GG.PowerLib.AverageAlliedTeamPower = averageAlliedTeamPower
	GG.PowerLib.LowestAlliedTeamPower = lowestAlliedTeamPower
	GG.PowerLib.TechGuesstimate = techGuesstimate
	GG.PowerLib.TeamTechGuesstimate = teamTechGuesstimate
	GG.PowerLib.AveragePlayerTechGuesstimate = averagePlayerTechGuesstimate
	GG.PowerLib.AverageHumanTechGuesstimate = averageHumanTechGuesstimate
	GG.PowerLib.AverageAlliedTechGuesstimate = averageAlliedTechGuesstimate
	GG.PowerLib.TeamPeakPower = teamPeakPower
	GG.PowerLib.TotalPlayerPeakPower = totalPlayerPeakPower
	GG.PowerLib.HighestPlayerPeakPower = highestPlayerPeakPower
	GG.PowerLib.HighestAlliedPeakPower = highestAlliedPeakPower
	GG.PowerLib.AverageHumanPeakPower = averageHumanPeakPower
	GG.PowerLib.AverageAlliedPeakPower = averageAlliedPeakPower
	GG.PowerLib.TeamComparedToAveragedPlayers = teamComparedToAveragedPlayers
	GG.PowerLib.IsTeamOverPowered = isTeamOverPowered
	GG.PowerLib.AlliesComparedToAverage = alliesComparedToAverage
	GG.PowerLib.IsAllyTeamWinning = isAllyTeamWinning
end

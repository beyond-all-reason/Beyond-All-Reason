if not Spring.TransferTeamMaxUnits then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Dynamic Maxunits",
		desc = "redistributes unit limit",
		author = "Floris",
		date = "May 2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

--[[
	Dynamic Maxunits Redistribution

	This gadget takes control of maxunits redistribution using the engine's Spring.TransferTeamMaxUnits API.
	The total engine limit is 32000, we will reserve 500 for Gaia.

	Configuration:
	- maxunits: per-team limit from Spring.GetModOptions().maxunits (default 2000)
	- gaiaLimit: reserved maxunits for Gaia team (default 500)
	- scavengerRaptorLimit: minimum maxunits for Scavenger/Raptor teams (default 3000)
	- equalizationFactor: how much to equalize allyteams (0.0 to 1.0, default 0.25)
	  * 0.0 = pure proportional distribution (each team gets equal share)
	  * 1.0 = full equalization (each allyteam gets equal combined total)
	  * 0.25 = go 25% of the way toward equal allyteam totals (recommended)

	On Initialize:
	- Excludes Gaia from all calculations
	- Scavenger/Raptor teams always receive exactly scavengerRaptorLimit (3500)
	- Regular teams receive equalized distribution from remaining maxunits, capped at maxunits from modoptions
	- Calculates target maxunits for each team based on equalization factor
	- Smaller allyteams receive more maxunits per team to compensate for team count imbalance
	- Fairly distributes available donor pool across all recipient teams
	- Any leftover units after fair distribution are redistributed to teams still needing more

	When a Team Dies:
	- Shares its maxunits evenly among alive teammates, so the allyteam's combined total stays the same
	- This may put teammates above the per-team maxunits limit
	- If no teammates alive, redistributes to all alive enemy teams, up to the per-team maxunits limit
	- Scavenger/Raptor teams never receive maxunits on team death, Gaia only covers what the engine adds or loses

	The engine also acts on a team death, after the TeamDied callin: if the dead team has any maxunits left,
	it multiplies the maxunits of every alive teammate by N / (N - 1), N being the team count before the death.
	A team can't transfer maxunits that its units occupy, so a dead team with units always triggers this.
	TeamDied therefore sets teammates to what the engine scales to the right amount, and leaves the rest on the
	dead team, which the engine empties. The next GameFrame corrects what is still off, by transfers with Gaia.
	Game End can kill a team inside another's TeamDied: the engine then scales once for each of them.

	When a Player Rejoins:
	- A team can lose maxunits when it is taken, without dying
	- Waits for a successful allied unit share before restoring a taken team's capacity
	- Polls teams with a player who is not AFK, since the engine has no event for a rejoin
	- Tops them up to an even share of the allyteam's maxunits, by transferring excess from teammates
	- Keeps retrying, as teammates may have none free
]]
--

local maxunits = tonumber(Spring.GetModOptions().maxunits) or 2000
local engineLimit = Game.maxUnits or 32000
local gaiaLimit = 500
if
	Spring.GetModOptions().ruins == "enabled"
	or (Spring.GetModOptions().ruins == "scav_only" and BAR.Utilities.Gametype.IsScavengers())
then
	if Spring.GetModOptions().ruins_density == "normal" then
		gaiaLimit = 750
	elseif Spring.GetModOptions().ruins_density == "dense" then
		gaiaLimit = 1150
	elseif Spring.GetModOptions().ruins_density == "verydense" then
		gaiaLimit = 2000
	end
end
local zombieMode = Spring.GetModOptions().zombies
if zombieMode and zombieMode ~= "disabled" then
	gaiaLimit = 2000
end
local scavengerRaptorLimit = 3500 -- Minimum maxunits for Scavenger/Raptor teams
local equalizationFactor = 0.25 -- How much to equalize (0 = no equalization, 1 = full equalization). 0.25 means go 25% of the way toward equal allyteam totals

local mathCeil = math.ceil
local mathFloor = math.floor
local mathMin = math.min
local spGetTeamMaxUnits = Spring.GetTeamMaxUnits
local spGetTeamUnitCount = Spring.GetTeamUnitCount
local spGetTeamRulesParam = Spring.GetTeamRulesParam
local spTransferTeamMaxUnits = Spring.TransferTeamMaxUnits

-- Store the calculated target maxunits for each allyteam during initialization
local allyTeamTargetMaxUnits = {}
local dynamicTeamsByAllyTeam = {} ---@type table<AllyTeamID, TeamID[]>
local aiTeams = {} ---@type table<TeamID, true>

-- Filled when a team dies, emptied in the next GameFrame
local dyingTeams = {} ---@type table<TeamID, true>
local settledMaxUnits = {} ---@type table<TeamID, integer> what teammates of a dead team must end up with

local isScavengerOrRaptor = BAR.Utilities.IsPvETeam

local function isControlledByAi(teamID)
	local _, _, _, isEngineAi = Spring.GetTeamInfo(teamID, false)
	local luaAI = Spring.GetTeamLuaAI(teamID)
	return isEngineAi or (luaAI ~= nil and luaAI ~= "")
end

local function canShareUnitCap(oldTeam, newTeam, unitCount)
	if oldTeam == newTeam or spGetTeamRulesParam(newTeam, "numActivePlayers") == 0 then
		return false
	end
	local gaiaTeamID = Spring.GetGaiaTeamID()
	for _, teamID in ipairs({ oldTeam, newTeam }) do
		if teamID == gaiaTeamID or isScavengerOrRaptor(teamID) or select(3, Spring.GetTeamInfo(teamID, false)) then
			return false
		end
	end
	if select(6, Spring.GetTeamInfo(oldTeam, false)) ~= select(6, Spring.GetTeamInfo(newTeam, false)) then
		return false
	end
	if isControlledByAi(newTeam) then
		return false
	end
	local count = unitCount or 1
	local needed = math.max(0, spGetTeamUnitCount(newTeam) + count - spGetTeamMaxUnits(newTeam))
	-- The slots occupied by the shared units become available once they leave the donor.
	return spGetTeamUnitCount(oldTeam) >= count
		and spGetTeamMaxUnits(oldTeam) - spGetTeamUnitCount(oldTeam) + count >= needed
end

-- Moves teams to the given maxunits, as far as unit counts allow, with poolTeamID taking or giving the difference.
local function setTeamsMaxUnits(targets, poolTeamID)
	for teamID, target in pairs(targets) do
		local current = spGetTeamMaxUnits(teamID)
		local excess = mathMin(current - target, current - spGetTeamUnitCount(teamID)) ---@as integer
		if excess > 0 then
			spTransferTeamMaxUnits(teamID, poolTeamID, excess)
		end
	end
	for teamID, target in pairs(targets) do
		local available = spGetTeamMaxUnits(poolTeamID) - spGetTeamUnitCount(poolTeamID)
		local missing = mathMin(target - spGetTeamMaxUnits(teamID), available) ---@as integer
		if missing > 0 then
			spTransferTeamMaxUnits(poolTeamID, teamID, missing)
		end
	end
end

-- Does not completely rebalance the maxunits between teams in an alliance.
-- Returns only an ally team's excess maxunits to its human, non-afk teams.
local function restoreAllyTeamMaxUnits(teams)
	local teamCount = #teams
	local totalPool = 0
	for i = 1, teamCount do
		totalPool = totalPool + spGetTeamMaxUnits(teams[i])
	end
	local share = mathMin(mathFloor(totalPool / teamCount), maxunits)

	for i = 1, teamCount do
		local teamID = teams[i]
		local needed = share - spGetTeamMaxUnits(teamID)
		if
			needed > 0
			and not aiTeams[teamID]
			and spGetTeamRulesParam(teamID, "numActivePlayers") ~= 0
			and spGetTeamRulesParam(teamID, "unitCapRestorePending") ~= 1
		then
			for j = 1, teamCount do
				local donorID = teams[j]
				local donorAmount = spGetTeamMaxUnits(donorID)
				local transferAmount = mathMin(needed, donorAmount - share, donorAmount - spGetTeamUnitCount(donorID)) ---@as integer
				if transferAmount > 0 and spTransferTeamMaxUnits(donorID, teamID, transferAmount) then
					needed = needed - transferAmount
				end
			end
		end
	end
end

local function assignMaxUnits()
	local gaiaTeamID = Spring.GetGaiaTeamID()

	-- Ensure Gaia team always get their maxunits
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(gaiaTeamID, false))
	local totalMaxUnits = engineLimit - gaiaLimit

	-- Get all allyteams and their teams (excluding Gaia, including Scavenger/Raptor)
	local allyTeamList = Spring.GetAllyTeamList()
	local allyTeamSizes = {}
	local allyTeamTeams = {}
	local scavengerRaptorTeams = {}
	local totalTeams = 0
	local totalRegularTeams = 0

	for _, allyID in ipairs(allyTeamList) do
		if allyID ~= gaiaAllyTeamID then
			local teams = Spring.GetTeamList(allyID)
			local aliveTeams = {}
			for _, teamID in ipairs(teams) do
				if teamID ~= gaiaTeamID then
					local _, _, isDead = Spring.GetTeamInfo(teamID, false)
					if not isDead then
						aliveTeams[#aliveTeams + 1] = teamID
						if isScavengerOrRaptor(teamID) then
							scavengerRaptorTeams[#scavengerRaptorTeams + 1] = teamID
						else
							totalRegularTeams = totalRegularTeams + 1
						end
					end
				end
			end
			if #aliveTeams > 0 then
				allyTeamSizes[allyID] = #aliveTeams
				allyTeamTeams[allyID] = aliveTeams
				totalTeams = totalTeams + #aliveTeams
			end
		end
	end

	if totalTeams == 0 then
		return
	end

	-- Redistribute: Scav/Raptor teams get fixed scavengerRaptorLimit, regular teams get equalized distribution

	-- First, allocate scavengerRaptorLimit to each Scav/Raptor team
	local scavRaptorAllocation = #scavengerRaptorTeams * scavengerRaptorLimit

	-- Calculate remaining units for regular teams
	local remainingMaxUnits = totalMaxUnits - scavRaptorAllocation

	-- Cap the remaining pool based on the modoption maxunits limit
	-- This ensures we don't distribute more than intended per team
	local cappedRemainingMaxUnits = mathMin(remainingMaxUnits, totalRegularTeams * maxunits)
	remainingMaxUnits = cappedRemainingMaxUnits

	-- Build map of regular teams by allyteam for equalization (exclude allyteams with only scav/raptor)
	local regularAllyTeamSizes = {}
	local regularAllyTeamTeams = {}
	local numRegularAllyTeams = 0

	for allyID, teams in pairs(allyTeamTeams) do
		local regularTeams = {}
		for _, teamID in ipairs(teams) do
			if not isScavengerOrRaptor(teamID) then
				regularTeams[#regularTeams + 1] = teamID
			end
		end
		if #regularTeams > 0 then
			regularAllyTeamSizes[allyID] = #regularTeams
			regularAllyTeamTeams[allyID] = regularTeams
			numRegularAllyTeams = numRegularAllyTeams + 1
		end
	end

	-- Calculate adjustments for all teams
	local adjustments = {}

	-- Set targets for Scav/Raptor teams (fixed allocation)
	for _, teamID in ipairs(scavengerRaptorTeams) do
		local currentMaxUnits = spGetTeamMaxUnits(teamID)
		adjustments[teamID] = {
			current = currentMaxUnits,
			target = scavengerRaptorLimit,
			isScavRaptor = true,
		}
	end

	-- Calculate equalized distribution for regular teams only
	if totalRegularTeams > 0 and numRegularAllyTeams > 0 then
		for allyID, teams in pairs(regularAllyTeamTeams) do
			local allySize = regularAllyTeamSizes[allyID]
			-- Base proportional share per team
			local proportionalPerTeam = remainingMaxUnits / totalRegularTeams
			-- Equalized share: equal total per allyteam, divided by team count
			local equalizedPerTeam = (remainingMaxUnits / numRegularAllyTeams) / allySize
			-- Blend between proportional and equalized
			local adjustedShare =
				mathFloor(proportionalPerTeam + (equalizedPerTeam - proportionalPerTeam) * equalizationFactor)
			-- Cap at modoption maxunits limit
			adjustedShare = mathMin(adjustedShare, maxunits)

			-- Store the target for this allyteam so we can reuse it when teams rejoin
			allyTeamTargetMaxUnits[allyID] = adjustedShare

			for _, teamID in ipairs(teams) do
				local currentMaxUnits = spGetTeamMaxUnits(teamID)
				adjustments[teamID] = {
					current = currentMaxUnits,
					target = adjustedShare,
					isScavRaptor = false,
				}
			end
		end
	end

	-- Perform transfers: Strategy is to collect ALL maxunits into a pool, then redistribute
	-- This ensures we have a clean slate and can properly allocate according to our targets

	-- Step 1: Collect all maxunits from ALL teams (including Gaia) into a central pool
	-- We'll use a dummy team to hold everything temporarily, then redistribute
	-- Build a sorted list of team IDs to ensure consistent ordering
	local sortedTeamIDs = {}
	for teamID, _ in pairs(adjustments) do
		sortedTeamIDs[#sortedTeamIDs + 1] = teamID
	end
	table.sort(sortedTeamIDs)

	-- First collect from Gaia to get the full pool
	local gaiaInitial = spGetTeamMaxUnits(gaiaTeamID)
	local totalAvailable = gaiaInitial

	-- Then collect from all player teams
	local totalCollected = 0
	for _, teamID in ipairs(sortedTeamIDs) do
		local currentMaxUnits = spGetTeamMaxUnits(teamID)
		if currentMaxUnits > 0 then
			spTransferTeamMaxUnits(teamID, gaiaTeamID, currentMaxUnits)
			totalCollected = totalCollected + currentMaxUnits
		end
	end
	totalAvailable = totalAvailable + totalCollected

	-- Step 2: Distribute from Gaia according to targets (distribute to ALL teams in adjustments)
	for _, teamID in ipairs(sortedTeamIDs) do
		local adj = adjustments[teamID]
		if adj.target > 0 then
			spTransferTeamMaxUnits(gaiaTeamID, teamID, adj.target)
		end
	end

	-- Set Gaia to exactly their defined limit from the total pool
	local gaiaCurrentMax = Spring.GetTeamMaxUnits(gaiaTeamID)
	local gaiaExpected = gaiaLimit

	if gaiaCurrentMax < gaiaExpected then
		-- Gaia needs more, take from regular teams proportionally
		local gaiaNeeds = gaiaExpected - gaiaCurrentMax
		local regularTeams = {}
		for _, teams in pairs(allyTeamTeams) do
			for _, teamID in ipairs(teams) do
				if not isScavengerOrRaptor(teamID) then
					regularTeams[#regularTeams + 1] = teamID
				end
			end
		end
		table.sort(regularTeams)

		if #regularTeams > 0 then
			local perTeam = mathFloor(gaiaNeeds / #regularTeams)
			local remaining = gaiaNeeds

			for _, teamID in ipairs(regularTeams) do
				if remaining > 0 then
					local takeAmount = mathMin(perTeam, remaining, Spring.GetTeamMaxUnits(teamID))
					if takeAmount > 0 then
						spTransferTeamMaxUnits(teamID, gaiaTeamID, takeAmount)
						remaining = remaining - takeAmount
					end
				end
			end

			-- Take any remaining one by one
			if remaining > 0 then
				for _, teamID in ipairs(regularTeams) do
					if remaining <= 0 then
						break
					end
					local currentMax = Spring.GetTeamMaxUnits(teamID)
					if currentMax > 0 then
						spTransferTeamMaxUnits(teamID, gaiaTeamID, 1)
						remaining = remaining - 1
					end
				end
			end
		end
	elseif gaiaCurrentMax > gaiaExpected then
		-- Transfer excess from Gaia fairly to all alive regular (non-scav/raptor) teams
		local gaiaExcess = gaiaCurrentMax - gaiaExpected
		local regularTeams = {}
		for _, teams in pairs(allyTeamTeams) do
			for _, teamID in ipairs(teams) do
				if not isScavengerOrRaptor(teamID) then
					regularTeams[#regularTeams + 1] = teamID
				end
			end
		end
		-- Sort to ensure consistent ordering
		table.sort(regularTeams)

		if #regularTeams > 0 then
			local perTeam = mathFloor(gaiaExcess / #regularTeams)
			local remaining = gaiaExcess

			-- Give each team their fair share (respecting maxunits cap)
			for _, teamID in ipairs(regularTeams) do
				if remaining > 0 then
					local currentMaxUnits = Spring.GetTeamMaxUnits(teamID)
					local transferAmount = mathMin(perTeam, remaining, maxunits - currentMaxUnits)
					if transferAmount > 0 then
						spTransferTeamMaxUnits(gaiaTeamID, teamID, transferAmount)
						remaining = remaining - transferAmount
					end
				end
			end

			-- Distribute any leftover from rounding (respecting maxunits cap)
			if remaining > 0 then
				for _, teamID in ipairs(regularTeams) do
					if remaining <= 0 then
						break
					end
					local currentMaxUnits = Spring.GetTeamMaxUnits(teamID)
					if currentMaxUnits < maxunits then
						spTransferTeamMaxUnits(gaiaTeamID, teamID, 1)
						remaining = remaining - 1
					end
				end
			end
		end
	end
end

function gadget:Initialize()
	GG.CanShareUnitCap = canShareUnitCap
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local teams = Spring.GetTeamList()
	for i = 1, #teams do
		local teamID = teams[i]
		local _, _, isDead, _, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
		if teamID ~= gaiaTeamID and not isDead and not isScavengerOrRaptor(teamID) then
			local allyTeams = dynamicTeamsByAllyTeam[allyTeamID] or {}
			allyTeams[#allyTeams + 1] = teamID
			dynamicTeamsByAllyTeam[allyTeamID] = allyTeams
			if isControlledByAi(teamID) then
				aiTeams[teamID] = true
			end
		end
	end

	if Spring.GetGameFrame() <= 0 then
		assignMaxUnits()
	end
end

function gadget:Shutdown()
	GG.CanShareUnitCap = nil
end

local pendingShares = {} ---@type table<UnitID, TeamID[]>

function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	pendingShares[unitID] = nil
	if
		not capture
		and oldTeam ~= newTeam
		and Spring.GetTeamRulesParam(newTeam, "unitCapRestorePending") == 1
		and not (GG.IsTransferForced and GG.IsTransferForced(newTeam))
		and select(6, Spring.GetTeamInfo(oldTeam, false)) == select(6, Spring.GetTeamInfo(newTeam, false))
	then
		pendingShares[unitID] = { oldTeam, newTeam }
	end
	return true
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	local pending = pendingShares[unitID]
	pendingShares[unitID] = nil
	if pending and pending[1] == oldTeam and pending[2] == newTeam then
		Spring.SetTeamRulesParam(newTeam, "unitCapRestorePending", 0)
	end
end

function gadget:UnitDestroyed(unitID)
	pendingShares[unitID] = nil
end

function gadget:GameFrame(frame)
	if next(dyingTeams) then
		setTeamsMaxUnits(settledMaxUnits, Spring.GetGaiaTeamID())
		dyingTeams = {}
		settledMaxUnits = {}
	end

	if frame % Game.gameSpeed ~= 0 then
		return
	end

	for _, teams in pairs(dynamicTeamsByAllyTeam) do
		if #teams > 1 then
			restoreAllyTeamMaxUnits(teams)
		end
	end
end

function gadget:TeamDied(teamID)
	local gaiaTeamID = Spring.GetGaiaTeamID()

	-- Don't redistribute if Gaia dies
	if teamID == gaiaTeamID then
		return
	end

	for _, teams in pairs(dynamicTeamsByAllyTeam) do
		for i = #teams, 1, -1 do
			if teams[i] == teamID then
				table.remove(teams, i)
			end
		end
	end

	local redistributionAmount = Spring.GetTeamMaxUnits(teamID)

	-- redistribute to teammates
	local allyID = select(6, Spring.GetTeamInfo(teamID, false))
	local teams = Spring.GetTeamList(allyID)
	local sharedAmount = settledMaxUnits[teamID] or redistributionAmount
	dyingTeams[teamID] = true
	settledMaxUnits[teamID] = nil
	local engineTeamCount = 1 -- as the engine counts, with teams whose death is still being handled
	local engineScales = redistributionAmount > 0 and spGetTeamUnitCount(teamID) > 0
	local scalingDeaths = engineScales and 1 or 0
	local teammates = {} ---@type TeamID[]
	local receivers = {} ---@type TeamID[]
	for i = 1, #teams do
		local teammateID = teams[i]
		if teammateID ~= teamID and not select(3, Spring.GetTeamInfo(teammateID, false)) then
			engineTeamCount = engineTeamCount + 1
			if dyingTeams[teammateID] then
				if spGetTeamMaxUnits(teammateID) > 0 then
					scalingDeaths = scalingDeaths + 1
				end
			else
				settledMaxUnits[teammateID] = settledMaxUnits[teammateID] or spGetTeamMaxUnits(teammateID)
				teammates[#teammates + 1] = teammateID
				if not isScavengerOrRaptor(teammateID) then
					receivers[#receivers + 1] = teammateID
				end
			end
		end
	end

	local aliveTeams = #receivers
	if aliveTeams > 0 then
		local portionSize = mathFloor(sharedAmount / aliveTeams)
		local remainder = sharedAmount - portionSize * aliveTeams
		for i = 1, aliveTeams do
			local portion = i <= remainder and portionSize + 1 or portionSize
			settledMaxUnits[receivers[i]] = settledMaxUnits[receivers[i]] + portion
		end

		local targets = {}
		for i = 1, #teammates do
			local target = settledMaxUnits[teammates[i]]
			targets[teammates[i]] = mathCeil(target * (engineTeamCount - scalingDeaths) / engineTeamCount)
		end
		setTeamsMaxUnits(targets, teamID)

		if scalingDeaths == 0 then
			-- these are final: another gadget may still transfer maxunits before the next GameFrame
			for i = 1, #teammates do
				if spGetTeamMaxUnits(teammates[i]) == settledMaxUnits[teammates[i]] then
					settledMaxUnits[teammates[i]] = nil
				end
			end
		end

		-- a rounding leftover would still make the engine scale
		local leftover = spGetTeamMaxUnits(teamID)
		if not engineScales and leftover > 0 then
			spTransferTeamMaxUnits(teamID, gaiaTeamID, leftover)
		end
	end

	-- redistribute to enemies if no teammates alive (respecting per-team maxunits limit)
	if aliveTeams == 0 then
		teams = Spring.GetTeamList()
		for i = 1, #teams do
			if
				teams[i] ~= teamID
				and teams[i] ~= gaiaTeamID
				and not isScavengerOrRaptor(teams[i])
				and not select(3, Spring.GetTeamInfo(teams[i], false))
			then -- not dead, not gaia, not scav/raptor
				aliveTeams = aliveTeams + 1
			end
		end

		if aliveTeams > 0 then
			for i = 1, #teams do
				if
					teams[i] ~= teamID
					and teams[i] ~= gaiaTeamID
					and not isScavengerOrRaptor(teams[i])
					and not select(3, Spring.GetTeamInfo(teams[i], false))
				then -- not dead, not gaia, not scav/raptor
					local targetTeamID = teams[i]
					local currentMaxUnits = Spring.GetTeamMaxUnits(targetTeamID)
					local portionSize = mathFloor(redistributionAmount / aliveTeams)

					-- Respect the per-team maxunits limit
					local transferAmount = mathMin(portionSize, maxunits - currentMaxUnits)
					if transferAmount > 0 and spTransferTeamMaxUnits(teamID, targetTeamID, transferAmount) then
						if settledMaxUnits[targetTeamID] then
							settledMaxUnits[targetTeamID] = settledMaxUnits[targetTeamID] + transferAmount
						end
					end
				end
			end
		end
	end
end

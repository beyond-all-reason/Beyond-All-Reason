local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Team Resourcing",
		desc = "Sets up team resources",
		author = "Niobium, Maxie12",
		date = "May 2011", -- November 2025
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local startingResources = {}

local function GetTeamPlayerCounts()
	local teamPlayerCounts = {}
	local playerList = Spring.GetPlayerList()
	for i = 1, #playerList do
		local playerID = playerList[i]
		local _, _, isSpec, teamID = Spring.GetPlayerInfo(playerID, false)
		if not isSpec then
			teamPlayerCounts[teamID] = (teamPlayerCounts[teamID] or 0) + 1
		end
	end
	return teamPlayerCounts
end

local function setup()
	local startMetalStorage = Spring.GetModOptions().startmetalstorage
	local startEnergyStorage = Spring.GetModOptions().startenergystorage
	local startMetal = Spring.GetModOptions().startmetal
	local startEnergy = Spring.GetModOptions().startenergy
	if Spring.GetModOptions().proposed_unit_reworks == true then
		startMetal = math.max(0, startMetal - 200)
		startEnergy = math.max(0, startEnergy - 200)
	end
	local bonusMultiplierEnabled = Spring.GetModOptions().bonusstartresourcemultiplier

	-- Coop mode specific modification. Store amount of non-spectating players per team
	local teamPlayerCounts = {}
	if GG.coopMode then
		teamPlayerCounts = GetTeamPlayerCounts()
	end

	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]

		-- If coopmode is enabled, multiplier depending on player count.
		local multiplier = 1
		if GG.coopMode then
			multiplier = teamPlayerCounts[teamID] or 1 -- Gaia has no players
		end

		--If starting bonus multiplication is enabled, multiply it.
		local teamMultiplier = 1
		if bonusMultiplierEnabled then
			teamMultiplier = select(7, Spring.GetTeamInfo(teamID))
		end

		-- Get starting resources and storage including any bonuses from mods
		local startingMetal = startMetal * teamMultiplier * multiplier
		local startingEnergy = startEnergy * teamMultiplier * multiplier
		local startingMetalStorage = startMetalStorage * teamMultiplier * multiplier
		local startingEnergyStorage = startEnergyStorage * teamMultiplier * multiplier

		startingResources[teamID] = { metal = startingMetal, energy = startingEnergy }
		Spring.SetTeamResource(teamID, "ms", startingMetalStorage)
		Spring.SetTeamResource(teamID, "es", startingEnergyStorage)
		Spring.SetTeamResource(teamID, "m", startingMetal)
		Spring.SetTeamResource(teamID, "e", startingEnergy)
	end
end

function gadget:Initialize()
	if Spring.GetGameFrame() > 0 then
		return
	end
	setup()
end

function gadget:GameStart()
	-- Units placed before the game starts, start units included, have added their storage by now.
	for teamID, resources in pairs(startingResources) do
		local incomeMultiplier = select(7, Spring.GetTeamInfo(teamID, false)) or 0.0
		if incomeMultiplier > 0.0 then
			Spring.SetTeamResource(teamID, "m", 0)
			Spring.SetTeamResource(teamID, "e", 0)
			Spring.AddTeamResource(teamID, "m", resources.metal / incomeMultiplier)
			Spring.AddTeamResource(teamID, "e", resources.energy / incomeMultiplier)
		end
	end
end

function gadget:TeamDied(teamID)
	Spring.SetTeamShareLevel(teamID, "metal", 0)
	Spring.SetTeamShareLevel(teamID, "energy", 0)
end

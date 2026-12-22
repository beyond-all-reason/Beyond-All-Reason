local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Unit Type Limits API",
		desc = "Limits how many units of a type a team may have at once, from maxThisUnit or GG.UnitTypeLimits",
		author = "PtaQ",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 1, -- after the Mission API
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	local REASON_KEY = "max_this_unit"

	local unitBlocking = require("common/unitBlocking")
	local getAssistableFrame = VFS.Include("common/springUtilities/buildFunctions.lua").GetAssistableFrame

	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetFeatureResurrect = Spring.GetFeatureResurrect

	local teamList = Spring.GetTeamList() ---@as TeamID[]

	local countsAs = {} ---@type table<UnitDefID, UnitDefID>
	local countedTogether = {} ---@type table<UnitDefID, UnitDefID[]>
	local limits = {} ---@type table<TeamID, table<UnitDefID, integer>>
	local counts = {} ---@type table<TeamID, table<UnitDefID, integer>>
	local blocked = {} ---@type table<TeamID, table<UnitDefID, boolean>>
	local overLimit = {} ---@type table<UnitID, boolean>
	local clearStale = false

	for _, teamID in ipairs(teamList) do
		limits[teamID] = {}
		counts[teamID] = {}
		blocked[teamID] = {}
	end

	for unitDefID in pairs(UnitDefs) do
		countsAs[unitDefID] = unitDefID
		countedTogether[unitDefID] = { unitDefID }
	end

	local function getLimit(teamID, unitDefID)
		return limits[teamID][countsAs[unitDefID]]
	end

	local function getCount(teamID, unitDefID)
		return counts[teamID][countsAs[unitDefID]] or 0
	end

	local function atLimit(teamID, unitDefID)
		local limit = getLimit(teamID, unitDefID)
		return limit ~= nil and getCount(teamID, unitDefID) >= limit
	end

	local function refresh(teamID, countedDefID)
		local limited = atLimit(teamID, countedDefID)
		for _, unitDefID in ipairs(countedTogether[countedDefID]) do
			if limited ~= (blocked[teamID][unitDefID] == true) then
				blocked[teamID][unitDefID] = limited or nil
				if limited then
					GG.BuildBlocking.AddBlockedUnit(unitDefID, teamID, REASON_KEY)
				else
					GG.BuildBlocking.RemoveBlockedUnit(unitDefID, teamID, REASON_KEY)
				end
			end
		end
	end

	local function countUnits(teamID, unitDefID, delta)
		local countedDefID = countsAs[unitDefID]
		counts[teamID][countedDefID] = getCount(teamID, unitDefID) + delta --[[@as integer]]
		refresh(teamID, countedDefID)
	end

	local function setLimit(teamID, unitDefID, limit)
		local countedDefID = countsAs[unitDefID]
		local reachable = limit ~= nil and limit < Game.maxUnits
		limits[teamID][countedDefID] = reachable and limit or nil
		refresh(teamID, countedDefID)
	end

	local function countTogether(unitDefIDs)
		local countedDefID = unitDefIDs[1]
		for _, unitDefID in ipairs(unitDefIDs) do
			countsAs[unitDefID] = countedDefID
		end
		countedTogether[countedDefID] = unitDefIDs
		for _, teamID in ipairs(teamList) do
			local teamLimits, teamCounts = limits[teamID], counts[teamID]
			local sharedLimit, sharedCount = math.huge, 0
			for _, unitDefID in ipairs(unitDefIDs) do
				sharedLimit = math.min(sharedLimit, teamLimits[unitDefID] or math.huge)
				sharedCount = sharedCount + (teamCounts[unitDefID] or 0)
				teamLimits[unitDefID] = nil
				teamCounts[unitDefID] = nil
			end
			teamLimits[countedDefID] = sharedLimit < math.huge and sharedLimit or nil
			teamCounts[countedDefID] = sharedCount
			refresh(teamID, countedDefID)
		end
	end

	function gadget:Initialize()
		clearStale = Spring.GetGameFrame() > 0
		for _, unitID in ipairs(Spring.GetAllUnits()) do
			if not Spring.GetUnitIsDead(unitID) then
				countUnits(Spring.GetUnitTeam(unitID), Spring.GetUnitDefID(unitID), 1)
			end
		end
		for unitDefID, unitDef in pairs(UnitDefs) do
			local limit = math.min(unitDef.maxThisUnit, tonumber(unitDef.customParams.maxthisunit) or math.huge)
			for _, teamID in ipairs(teamList) do
				setLimit(teamID, unitDefID, limit)
			end
		end
		GG.UnitTypeLimits = {
			--- At most `limit` units of `unitDefID` (and any shared IDs) for `teamID`; nil takes the limit away.
			Set = setLimit,
			--- The limit and the count of `unitDefID` and (and any shared IDs) for `teamID`; nil without a limit.
			Get = function(teamID, unitDefID)
				local limit = getLimit(teamID, unitDefID)
				return limit, limit and getCount(teamID, unitDefID) or nil
			end,
			IsAtLimit = atLimit,
			--- Unit types that share a count and a limit, starting from their lowest limit. Used for unitdef families.
			CountTogether = countTogether,
		}
	end

	function gadget:Shutdown()
		GG.UnitTypeLimits = nil
	end

	function gadget:UnitCreated(unitID, unitDefID, teamID, builderID)
		countUnits(teamID, unitDefID, 1)
		local limit = getLimit(teamID, unitDefID)
		if builderID and limit and getCount(teamID, unitDefID) > limit then
			overLimit[unitID] = true
		end
	end

	function gadget:UnitDestroyed(unitID, unitDefID, teamID)
		overLimit[unitID] = nil
		countUnits(teamID, unitDefID, -1)
	end

	function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
		countUnits(oldTeam, unitDefID, -1)
		countUnits(newTeam, unitDefID, 1)
	end

	function gadget:GameFrame()
		if clearStale then
			clearStale = false
			for _, teamID in ipairs(teamList) do
				for unitDefID, reasons in pairs(unitBlocking.getBlockedUnitDefs(teamID)) do
					if reasons[REASON_KEY] and not atLimit(teamID, unitDefID) then
						GG.BuildBlocking.RemoveBlockedUnit(unitDefID, teamID, REASON_KEY)
					end
				end
			end
		end
		for unitID in pairs(overLimit) do
			overLimit[unitID] = nil
			if spGetUnitIsBeingBuilt(unitID) then
				Spring.DestroyUnit(unitID, false, true)
			end
		end
	end

	function gadget:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z, facing)
		if not atLimit(builderTeam, unitDefID) then
			return true, true
		end
		return x ~= nil and getAssistableFrame(unitDefID, builderTeam, x, z, facing) ~= nil, true
	end

	function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
		local byMission = GG.MissionAPI ~= nil and GG.MissionAPI.transferringUnits == true
		return capture or byMission or GG.IsTransferForced(newTeam) or not atLimit(newTeam, unitDefID)
	end

	function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, part)
		if part <= 0 then
			return true
		end
		local name = spGetFeatureResurrect(featureID)
		local def = name and name ~= "" and UnitDefNames[name]
		return not (def and atLimit(builderTeam, def.id))
	end
end

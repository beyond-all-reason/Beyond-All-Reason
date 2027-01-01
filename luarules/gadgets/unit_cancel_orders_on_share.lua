local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Turn on given units",
		desc = "Turns on mexes and targeting facilities that have been shared, taken or captured, and turns targeting facilities off before they change ally team",
		author = "Bluestone, Beherith",
		date = "Jan 2015",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if gadgetHandler:IsSyncedCode() then
	local unitsToTurnOn = {}

	local isTargetingFacility = {}
	local turnsOnWhenGiven = {}
	for unitDefID, unitDef in pairs(UnitDefs) do
		if unitDef.isTargetingUpgrade then
			isTargetingFacility[unitDefID] = true
		end
		if unitDef.isTargetingUpgrade or unitDef.extractsMetal > 0 then
			turnsOnWhenGiven[unitDefID] = true
		end
	end

	function gadget:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
		-- the engine turns captured units off under the new team, which would charge that team the radar credit
		if
			isTargetingFacility[unitDefID]
			and Spring.GetUnitIsActive(unitID)
			and Spring.GetTeamAllyTeamID(unitTeam) ~= Spring.GetTeamAllyTeamID(newTeam)
		then
			Spring.GiveOrderToUnit(unitID, CMD.ONOFF, { 0 }, 0)
		end
	end

	function gadget:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
		if turnsOnWhenGiven[unitDefID] then
			unitsToTurnOn[#unitsToTurnOn + 1] = unitID
		end
	end

	function gadget:GameFrame(n)
		if n % 37 == 0 and #unitsToTurnOn > 0 then
			for _, unitID in ipairs(unitsToTurnOn) do
				if Spring.ValidUnitID(unitID) then
					Spring.GiveOrderToUnit(unitID, CMD.ONOFF, { 1 }, 0)
				end
			end
			unitsToTurnOn = {}
		end
	end
end

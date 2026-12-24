local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "PvE Builder Controller",
		desc = "Gives extra orders to scav and raptor builders",
		author = "Damgam",
		date = "2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

if BAR.Utilities.Gametype.IsRaptors() then
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Raptor Defense Spawner Activated!")
elseif BAR.Utilities.Gametype.IsScavengers() then
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Scav Defense Spawner Activated!")
else
	Spring.Log(gadget:GetInfo().name, LOG.INFO, "Defense Spawner Deactivated!")
	return false
end

local scavengerAITeamID = BAR.Utilities.GetScavTeamID()
if not scavengerAITeamID then
	return false
end

local builderDefs = {}
for unitDefID, data in pairs(UnitDefs) do
	if data.buildOptions and #data.buildOptions > 0 and not data.customParams.nopvebuilder then
		local turretOptions, factoryOptions = {}, {}
		for _, buildOptionID in pairs(data.buildOptions) do
			local buildOptionDef = UnitDefs[buildOptionID]
			if buildOptionDef.isFactory then
				factoryOptions[#factoryOptions + 1] = buildOptionID
			elseif not buildOptionDef.canAssist then
				turretOptions[#turretOptions + 1] = buildOptionID
			end
		end
		builderDefs[unitDefID] = {
			range = data.builddistance or 256,
			turretOptions = turretOptions,
			factoryOptions = factoryOptions,
			isFactory = data.isFactory,
		}
	end
end

local aliveBuilders = {}

local function trackUnit(unitID, unitDefID, unitTeam)
	if unitTeam == scavengerAITeamID and builderDefs[unitDefID] then
		aliveBuilders[unitID] = builderDefs[unitDefID]
	elseif aliveBuilders[unitID] then
		aliveBuilders[unitID] = nil
	end
end

function gadget:Initialize()
	local allUnits = Spring.GetAllUnits()
	for i = 1, #allUnits do
		local unitID = allUnits[i]
		-- a unit in its death animation is still listed but already had its UnitDestroyed
		if not Spring.GetUnitIsDead(unitID) then
			trackUnit(unitID, Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
		end
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	trackUnit(unitID, unitDefID, unitTeam)
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	trackUnit(unitID, unitDefID, newTeam)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
	if aliveBuilders[unitID] then
		aliveBuilders[unitID] = nil
	end
end

local rolledFactories = {}

-- Every turret is a candidate, every factory only on a roll of 1 in 20.
local function pickBuildOption(data)
	local turretOptions, factoryOptions = data.turretOptions, data.factoryOptions
	local turretCount, rolledCount = #turretOptions, 0
	for i = 1, #factoryOptions do
		if math.random(1, 20) == 1 then
			rolledCount = rolledCount + 1
			rolledFactories[rolledCount] = factoryOptions[i]
		end
	end
	if turretCount + rolledCount > 1 then
		local pick = math.random(1, turretCount + rolledCount)
		return turretOptions[pick] or rolledFactories[pick - turretCount]
	end
end

local lastTurretFrame = 0
function gadget:GameFrame(frame)
	if frame > lastTurretFrame + 150 then
		if frame % 30 == 9 then
			for unitID, data in pairs(aliveBuilders) do
				if
					data.isFactory
					or (math.random(0, 15) == 0 and Spring.GetUnitNearestEnemy(unitID, data.range * 5, true))
				then
					local unitCommands = not data.isFactory and Spring.GetUnitCommands(unitID, 1)
					if
						(data.isFactory and #Spring.GetFullBuildQueue(unitID) < 5)
						or (
							unitCommands
							and (not unitCommands[1] or (unitCommands[1].id > 0 and unitCommands[1].id ~= CMD.REPAIR))
						)
					then
						local turret = pickBuildOption(data)
						if turret then
							local x, y, z = Spring.GetUnitPosition(unitID)
							Spring.GiveOrderToUnit(unitID, -turret, {
								x + math.random(-data.range, data.range),
								y,
								z + math.random(-data.range, data.range),
							}, {})
							if data.isFactory then
								for i = 1, math.random(1, 5) do
									Spring.GiveOrderToUnit(unitID, -turret, {
										x + math.random(-data.range, data.range),
										y,
										z + math.random(-data.range, data.range),
									}, {})
								end
							else
								lastTurretFrame = frame
								break
							end
						end
					end
				end
			end
		end
	end
end

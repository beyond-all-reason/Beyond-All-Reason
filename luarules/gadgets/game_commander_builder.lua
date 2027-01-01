local spawnpadSpawnEnabled = false
local PvEEnabled = BAR.Utilities.Gametype.IsPvE()
if
	Spring.GetModOptions().commanderbuildersenabled == "enabled"
	or (Spring.GetModOptions().commanderbuildersenabled == "pve_only" and PvEEnabled)
then
	spawnpadSpawnEnabled = true
end

-- commanders carrying customparams.spawnpad_unit get a builder pad spawned next to them;
-- scav copies inherit the param but never spawn via this path, so they are excluded outright
local spawnpads = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	local pad = unitDef.customParams.spawnpad_unit
	if pad and UnitDefNames[pad] and not unitDef.customParams.isscavenger then
		spawnpads[unitDefID] = pad
	end
end

if not next(spawnpads) then
	spawnpadSpawnEnabled = false
end

if not spawnpadSpawnEnabled then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "commander builder spawn",
		desc = "123",
		author = "Damgam",
		date = "2021",
		license = "GNU GPL, v2 or later",
		layer = -100,
		enabled = spawnpadSpawnEnabled,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local positionCheckLibrary = require("luarules/gadgets/include/position_checks")

local spawnFrame = Game.spawnWarpInFrame + Game.gameSpeed * 2 -- add time to deconflict initial build orders

local triesPerFrame = 500
local maxTries = 10000
local clearRadius = 96

local commandersList = {} -- one position search per commander, in creation order
local commanderX, _, commanderZ -- of the commander that is searching this frame

local function pickPosition(try)
	local range = 64 + try
	local x = math.ceil((commanderX + math.random(-range, range)) / 16) * 16
	local z = math.ceil((commanderZ + math.random(-range, range)) / 16) * 16
	return x, z
end

local function isGoodPosition(x, y, z)
	return positionCheckLibrary.MapEdgeCheck(x, y, z, clearRadius)
		and positionCheckLibrary.FlatAreaCheck(x, y, z, clearRadius)
		and positionCheckLibrary.OccupancyCheck(x, y, z, clearRadius)
		and positionCheckLibrary.ResourceCheck(x, z, clearRadius)
end

local function spawnAssistTurret(unitID, x, y, z)
	local spawnpadunit = spawnpads[Spring.GetUnitDefID(unitID)]
	local spawnpadID = Spring.CreateUnit(spawnpadunit, x, y, z, 0, Spring.GetUnitTeam(unitID))
	if spawnpadID then
		GG.ScavengersSpawnEffectUnitID(spawnpadID)
		Spring.GiveOrderToUnit(spawnpadID, CMD.GUARD, unitID, {})
		Spring.SetUnitCosts(spawnpadID, { buildTime = 20000, metalCost = 100, energyCost = 1000 })
		--Spring.SetUnitBlocking(spawnpadID, false)
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if spawnpads[unitDefID] and not builderID then
		commandersList[#commandersList + 1] =
			{ unitID = unitID, tries = 0, maxTries = maxTries, pick = pickPosition, isGood = isGoodPosition }
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	if not spawnpads[unitDefID] then
		return
	end
	for i = 1, #commandersList do
		if commandersList[i].unitID == unitID then
			table.remove(commandersList, i)
			return
		end
	end
end

function gadget:GameFrame(n)
	if n < spawnFrame then
		return
	end
	if n == spawnFrame then
		gadgetHandler:RemoveCallIn("UnitCreated") -- commanders that arrive later get no pad
	end

	local search = commandersList[1]
	if not search then
		gadgetHandler:RemoveGadget()
		return
	end

	commanderX, _, commanderZ = Spring.GetUnitPosition(search.unitID)
	local x, y, z = positionCheckLibrary.continueSearch(search, triesPerFrame)
	if x or search.tries >= maxTries then
		table.remove(commandersList, 1)
	end
	if x then
		spawnAssistTurret(search.unitID, x, y, z)
	end
end

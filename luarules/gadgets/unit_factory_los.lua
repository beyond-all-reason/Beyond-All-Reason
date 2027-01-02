local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Factory LOS",
		desc = "Reveals factories with visible builds and keeps them visible between orders",
		author = "eun-ice",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local isFactory = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isFactory then
		isFactory[unitDefID] = true
	end
end

local allyTeams = Spring.GetAllyTeamList()
local factoryOf = {} ---@type table<UnitID, UnitID?>
local spIsUnitInLos = Spring.IsUnitInLos
local spIsPosInLos = Spring.IsPosInLos

-- The low four bits are the LOS state, the upper four are masks owned by the engine or other gadgets.
local FIRST_MASK_BIT = 16
-- Reveals are event-driven. Only dropping a mask is polled, so a factory can stay visible this many frames too long.
local RELEASE_INTERVAL = 15
local VISIBLE = { los = true, radar = true, prevLos = true, contRadar = true }

---@class (private) FactoryWatch
---@field x number
---@field y number
---@field z number
---@field masked table<AllyTeamID, boolean?> False while the factory is in natural LOS.

local watches = {} ---@type table<UnitID, FactoryWatch?>
local pending = {}

local function stillVisible(factoryID, allyTeamID, watch)
	if spIsPosInLos(watch.x, watch.y, watch.z, allyTeamID) then
		return true
	end
	-- An aircraft under construction can be in air LOS without ground LOS on the pad.
	local unitID = Spring.GetUnitIsBuilding(factoryID)
	return unitID and factoryOf[unitID] == factoryID and spIsUnitInLos(unitID, allyTeamID)
end

local function observe(factoryID, allyTeamID, unitID)
	local watch = watches[factoryID]
	if watch and watch.masked[allyTeamID] ~= nil then
		return
	end
	local status = Spring.GetUnitLosState(factoryID, allyTeamID, true)
	if not status or status >= FIRST_MASK_BIT then
		return
	end
	if not watch then
		-- A visible build must not bypass the sonar requirement for submerged factories.
		local x, _, z, _, midY = Spring.GetUnitPosition(factoryID, true)
		local radius = Spring.GetUnitRadius(factoryID)
		if not x or not radius or midY + radius < Spring.GetWaterLevel(x, z) then
			return
		end
		-- The target starts on the build platform. Keep that position after it rolls off.
		local px, py, pz = Spring.GetUnitPosition(unitID)
		if not px then
			return
		end
		watch = { x = px, y = py, z = pz, masked = {} }
		watches[factoryID] = watch
	end
	if spIsUnitInLos(factoryID, allyTeamID) then
		watch.masked[allyTeamID] = false
	else
		watch.masked[allyTeamID] = true
		Spring.SetUnitLosMask(factoryID, allyTeamID, VISIBLE)
		Spring.SetUnitLosState(factoryID, allyTeamID, VISIBLE)
	end
end

function gadget:UnitCreated(unitID, _unitDefID, _unitTeam, builderID)
	if builderID and isFactory[Spring.GetUnitDefID(builderID)] and Spring.GetUnitIsBeingBuilt(unitID) then
		factoryOf[unitID] = builderID
	end
end

function gadget:UnitEnteredLos(unitID, _unitTeam, allyTeamID)
	local factoryID = factoryOf[unitID]
	if factoryID and Spring.GetUnitIsBuilding(factoryID) == unitID and not Spring.GetUnitIsCloaked(factoryID) then
		observe(factoryID, allyTeamID, unitID)
	end
end

function gadget:UnitLeftLos(unitID, _unitTeam, allyTeamID)
	local watch = watches[unitID]
	if not watch or watch.masked[allyTeamID] ~= false then
		return
	end
	watch.masked[allyTeamID] = nil
	if stillVisible(unitID, allyTeamID, watch) then
		-- Recoil finishes writing the factory's LOS state after UnitLeftLos returns.
		pending[#pending + 1] = { unitID, allyTeamID, watch }
	end
end

function gadget:GameFramePost()
	if not pending[1] then
		return
	end
	for i, entry in ipairs(pending) do
		local factoryID, allyTeamID, watch = entry[1], entry[2], entry[3]
		if watches[factoryID] == watch then
			observe(factoryID, allyTeamID)
		end
		pending[i] = nil
	end
end

function gadget:GameFrame(frame)
	if frame % RELEASE_INTERVAL ~= 0 then
		return
	end
	for factoryID, watch in pairs(watches) do
		for allyTeamID, masked in pairs(watch.masked) do
			if masked then
				-- IsUnitInLos ignores our mask and reports natural LOS.
				if spIsUnitInLos(factoryID, allyTeamID) then
					watch.masked[allyTeamID] = false
					Spring.SetUnitLosMask(factoryID, allyTeamID, 0)
				elseif not stillVisible(factoryID, allyTeamID, watch) then
					watch.masked[allyTeamID] = nil
					Spring.SetUnitLosMask(factoryID, allyTeamID, 0)
				end
			end
		end
		if not next(watch.masked) then
			watches[factoryID] = nil
		end
	end
end

function gadget:UnitFinished(unitID)
	factoryOf[unitID] = nil
end

function gadget:UnitDestroyed(unitID)
	factoryOf[unitID] = nil
	watches[unitID] = nil
end

local function release(factoryID)
	local watch = watches[factoryID]
	if watch then
		watches[factoryID] = nil
		for allyTeamID, masked in pairs(watch.masked) do
			if masked then
				Spring.SetUnitLosMask(factoryID, allyTeamID, 0)
			end
		end
	end
end

function gadget:UnitCloaked(unitID)
	release(unitID)
end

local function restoreBuild(factoryID)
	local unitID = Spring.GetUnitIsBuilding(factoryID)
	if not unitID or not Spring.GetUnitIsBeingBuilt(unitID) then
		return
	end
	factoryOf[unitID] = factoryID
	for _, allyTeamID in ipairs(allyTeams) do
		local state = Spring.GetUnitLosState(unitID, allyTeamID)
		if state and state.los then
			observe(factoryID, allyTeamID, unitID)
		end
	end
end

function gadget:UnitDecloaked(unitID, unitDefID)
	if isFactory[unitDefID] then
		restoreBuild(unitID)
	end
end

function gadget:UnitGiven(unitID)
	-- The engine resets masks on transfer and transfers the build target after the factory.
	local watch = watches[unitID]
	if watch then
		local observers = watch.masked
		watch.masked = {}
		for allyTeamID in pairs(observers) do
			observe(unitID, allyTeamID)
		end
	end
end

function gadget:Initialize()
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		if isFactory[Spring.GetUnitDefID(unitID)] and not Spring.GetUnitIsCloaked(unitID) then
			restoreBuild(unitID)
		end
	end
end

function gadget:Shutdown()
	for factoryID in pairs(watches) do
		release(factoryID)
	end
end

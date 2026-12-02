if not gadgetHandler:IsSyncedCode() then
	return
end

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Factory Guard",
		desc = "Adds a factory guard state command to factories",
		author = "Hobo Joe",
		date = "Feb 2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local spGetUnitBuildFacing = Spring.GetUnitBuildFacing
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitRadius = Spring.GetUnitRadius
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spInsertUnitCmdDesc = Spring.InsertUnitCmdDesc
local spEditUnitCmdDesc = Spring.EditUnitCmdDesc
local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spTestMoveOrder = Spring.TestMoveOrder

local CMD_FACTORY_GUARD = GameCMD.FACTORY_GUARD
local CMD_GUARD = CMD.GUARD
local CMD_MOVE = CMD.MOVE

local factoryGuardCmdDesc = {
	id = CMD_FACTORY_GUARD,
	type = CMDTYPE.ICON_MODE,
	tooltip = "factoryguard_tooltip",
	name = "factoryguard",
	cursor = "cursornormal",
	action = "factoryguard",
	params = { "0", "factoryguard", "factoryguard" }, -- named like this for translation - 0 is off, 1 is on
}

local isAssistBuilder = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isBuilder and unitDef.canAssist then
		isAssistBuilder[unitDefID] = true
	end
end

local isFactory = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isFactory and unitDef.canBeAssisted then
		for _, buildOptDefID in ipairs(unitDef.buildOptions) do
			if isAssistBuilder[buildOptDefID] then
				isFactory[unitDefID] = true -- only factories that can build builders are included
				break
			end
		end
	end
end

local guarding = {} -- factoryID -> true while factory guard is on

local function setFactoryGuardState(unitID, state)
	local cmdDescID = spFindUnitCmdDesc(unitID, CMD_FACTORY_GUARD)
	if cmdDescID then
		factoryGuardCmdDesc.params[1] = tostring(state)
		spEditUnitCmdDesc(unitID, cmdDescID, { params = factoryGuardCmdDesc.params })
		guarding[unitID] = state == 1 or nil
	end
end

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
	--accepts: CMD_FACTORY_GUARD
	if isFactory[unitDefID] then
		local state = cmdParams[1]
		if state then
			-- 2-4 are saved from the quarter steps (#10247, reverted), which all guarded
			setFactoryGuardState(unitID, state >= 1 and 1 or 0)
		end
		return false -- command was used
	end
	return true -- command was not used
end

--------------------------------------------------------------------------------
-- Guard Command Handling

local function GuardFactory(unitID, unitDefID, factID, factDefID)
	if not isFactory[factDefID] then
		-- is this a factory?
		return
	end
	if not isAssistBuilder[unitDefID] then
		-- can this unit assist?
		return
	end

	local x, y, z = spGetUnitPosition(factID)
	if not x then
		return
	end

	local radius = spGetUnitRadius(factID)
	if not radius then
		return
	end
	local dist = radius * 2

	local facing = spGetUnitBuildFacing(factID)
	if not facing then
		return
	end

	-- facing values { S = 0, E = 1, N = 2, W = 3 }
	local dx, dz -- down vector
	local rx, rz -- right vector
	if facing == 0 then
		dx, dz = 0, dist
		rx, rz = dist, 0
	elseif facing == 1 then
		dx, dz = dist, 0
		rx, rz = 0, -dist
	elseif facing == 2 then
		dx, dz = 0, -dist
		rx, rz = -dist, 0
	else
		dx, dz = -dist, 0
		rx, rz = 0, dist
	end

	local OrderUnit = spGiveOrderToUnit

	OrderUnit(unitID, CMD_MOVE, { x + dx, y, z + dz }, { "" })
	if spTestMoveOrder(unitDefID, x + dx + rx, y, z + dz + rz) then
		OrderUnit(unitID, CMD_MOVE, { x + dx + rx, y, z + dz + rz }, { "shift" })
		if spTestMoveOrder(unitDefID, x + rx, y, z + rz) then
			OrderUnit(unitID, CMD_MOVE, { x + rx, y, z + rz }, { "shift" })
		end
	elseif spTestMoveOrder(unitDefID, x + dx - rx, y, z + dz - rz) then
		OrderUnit(unitID, CMD_MOVE, { x + dx - rx, y, z + dz - rz }, { "shift" })
		if spTestMoveOrder(unitDefID, x - rx, y, z - rz) then
			OrderUnit(unitID, CMD_MOVE, { x - rx, y, z - rz }, { "shift" })
		end
	end
	OrderUnit(unitID, CMD_GUARD, { factID }, { "shift" })
end

function gadget:UnitFromFactory(unitID, unitDefID, unitTeam, factID, factDefID, userOrders)
	if userOrders or not guarding[factID] then
		return -- already has user assigned orders, or factory guard is off
	end

	GuardFactory(unitID, unitDefID, factID, factDefID)
end

--------------------------------------------------------------------------------
-- Unit Handling

local function addFactoryGuard(unitID, unitDefID)
	if isFactory[unitDefID] then
		factoryGuardCmdDesc.params[1] = "0"
		spInsertUnitCmdDesc(unitID, factoryGuardCmdDesc)
	end
end

function gadget:UnitCreated(unitID, unitDefID, _)
	addFactoryGuard(unitID, unitDefID)
end

function gadget:UnitDestroyed(unitID)
	guarding[unitID] = nil
end

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD_FACTORY_GUARD)
	local allUnits = Spring.GetAllUnits()
	for i = 1, #allUnits do
		addFactoryGuard(allUnits[i], Spring.GetUnitDefID(allUnits[i]))
	end
end
--------------------------------------------------------------------------------

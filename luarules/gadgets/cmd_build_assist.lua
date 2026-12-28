local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Overlapping build assist",
		desc = "Keep constructors in range of the building they are assisting",
		author = "eun-ice",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

local spGetUnitIsBuilding = Spring.GetUnitIsBuilding
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitDefID = Spring.GetUnitDefID
local mobileBuilders = {}
local watched = {}

for unitDefID, def in pairs(UnitDefs) do
	if def.isBuilder and def.canAssist and def.speed > 0 then
		mobileBuilders[unitDefID] = true
	end
end

function gadget:Initialize()
	gadgetHandler:RegisterUnitCommand(CMD.BUILD)
	gadgetHandler:RegisterUnitCommand(CMD.INSERT)
end

function gadget:UnitCommand(unitID, unitDefID, _, cmdID, params)
	if cmdID == CMD.INSERT then
		cmdID = params[2]
	end
	if cmdID and cmdID < 0 and mobileBuilders[unitDefID] then
		watched[unitID] = true
	end
end

function gadget:UnitIdle(unitID)
	watched[unitID] = nil
end

function gadget:UnitDestroyed(unitID)
	watched[unitID] = nil
end

local function checkAssist(builderID, targetID)
	local cmdID, _, tag, x, _, z = spGetUnitCurrentCommand(builderID)
	if not cmdID or cmdID >= 0 or not z or not tag then
		return
	end

	-- Recoil picks the blocking nanoframe but still moves towards the original build position.
	local targetDefID = spGetUnitDefID(targetID)
	if not targetDefID or cmdID ~= -targetDefID then
		return
	end
	local tx, ty, tz = spGetUnitPosition(targetID)
	if not tx or (x == tx and z == tz) or not Spring.GetUnitIsBeingBuilt(targetID) then
		return
	end

	local bx, by, bz = spGetUnitPosition(builderID)
	local range = Spring.GetUnitEffectiveBuildRange(builderID, targetDefID)
	if not bx or not range then
		return
	end
	local dy = Spring.GetUnitBuildParams(builderID, "buildRange3D") and by - ty or 0
	if (bx - tx) ^ 2 + dy ^ 2 + (bz - tz) ^ 2 <= range ^ 2 then
		return
	end

	Spring.GiveOrderToUnit(builderID, CMD.INSERT, { 0, CMD.REPAIR, CMD.OPT_INTERNAL, targetID }, CMD.OPT_ALT)
	local id, _, _, target = spGetUnitCurrentCommand(builderID)
	if id == CMD.REPAIR and target == targetID then
		Spring.GiveOrderToUnit(builderID, CMD.REMOVE, { tag }, 0)
	end
end

function gadget:GameFrame(frame)
	if frame % 15 ~= 0 then
		return
	end
	for builderID in pairs(watched) do
		local targetID = spGetUnitIsBuilding(builderID)
		if targetID then
			checkAssist(builderID, targetID)
		end
	end
end

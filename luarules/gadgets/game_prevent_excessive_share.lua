local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Prevent Excessive Share",
		desc = "Prevents sharing more resources or units than the receiver can hold",
		author = "Niobium",
		date = "April 2012",
		license = "GNU GPL, v2 or later",
		layer = 2, -- after 'Tax Resource Sharing'
		enabled = true,
	}
end

----------------------------------------------------------------
-- Synced only
----------------------------------------------------------------
if not gadgetHandler:IsSyncedCode() then
	return false
end

local forcedTeamID ---@type TeamID?
local pendingUnitCaps = {} ---@type table<UnitID, TeamID[]>

---@param unitID UnitID
---@param teamID TeamID
---@param given boolean?
---@return boolean transferred
local function forceUnitTransfer(unitID, teamID, given)
	local oldTeamID = Spring.GetUnitTeam(unitID) ---@as TeamID
	local previousForcedTeamID = forcedTeamID
	forcedTeamID = teamID
	local ok, transferred = pcall(Spring.TransferUnit, unitID, teamID, given ~= false)
	forcedTeamID = previousForcedTeamID
	if not ok then
		error(transferred)
	end
	if transferred then
		local overLimit = Spring.GetTeamUnitCount(teamID) --[[@as integer]] - Spring.GetTeamMaxUnits(teamID)
		local unusedLimit = Spring.GetTeamMaxUnits(oldTeamID) - Spring.GetTeamUnitCount(oldTeamID) --[[@as integer]]
		local transferAmount = math.min(overLimit, unusedLimit) ---@as integer
		if transferAmount > 0 then
			Spring.TransferTeamMaxUnits(oldTeamID, teamID, transferAmount)
		end
	end
	return transferred
end

---@param teamID TeamID
---@return boolean
local function isTransferForced(teamID)
	return teamID == forcedTeamID
end

----------------------------------------------------------------
-- Callins
----------------------------------------------------------------
function gadget:AllowResourceTransfer(senderTeamId, receiverTeamId, resourceType, amount)
	-- Spring uses 'm' and 'e' instead of the full names that we need, so we need to convert the resourceType
	-- We also check for 'metal' or 'energy' in case Spring decides to use those in a later version
	local resourceName
	if (resourceType == "m") or (resourceType == "metal") then
		resourceName = "metal"
	elseif (resourceType == "e") or (resourceType == "energy") then
		resourceName = "energy"
	else
		-- We don't handle whatever this resource is, allow it
		return true
	end

	-- Calculate the maximum amount the receiver can receive
	local rCur, rStor, rPull, rInc, rExp, rShare = Spring.GetTeamResources(receiverTeamId, resourceName)
	local maxShare = rStor * rShare - rCur

	-- Is the sender trying to send more than the maximum? Block it, possibly sending a reduced amount instead
	if amount > maxShare then
		if maxShare > 0 then
			Spring.ShareTeamResource(senderTeamId, receiverTeamId, resourceName, maxShare)
		end
		return false
	end

	-- Allow anything we don't explicitly block
	return true
end

function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	pendingUnitCaps[unitID] = nil
	if capture or BAR.Utilities.CanTeamReceiveUnits(newTeam, 1) then
		return true
	end
	-- With shared unit capacity, its rule decides, also for a forced transfer.
	if not GG.CanShareUnitCap then
		return newTeam == forcedTeamID
	end
	if GG.CanShareUnitCap(oldTeam, newTeam) then
		pendingUnitCaps[unitID] = { oldTeam, newTeam }
		return true
	end
	return false
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	local pending = pendingUnitCaps[unitID]
	pendingUnitCaps[unitID] = nil
	if pending and pending[1] == oldTeam and pending[2] == newTeam then
		-- Reconcile after ownership changes, including nested transfers of linked units.
		local needed = Spring.GetTeamUnitCount(newTeam) - Spring.GetTeamMaxUnits(newTeam)
		local available = Spring.GetTeamMaxUnits(oldTeam) - Spring.GetTeamUnitCount(oldTeam)
		local amount = math.min(needed, available) ---@as integer
		if amount > 0 then
			Spring.TransferTeamMaxUnits(oldTeam, newTeam, amount)
		end
	end
end

function gadget:UnitDestroyed(unitID)
	pendingUnitCaps[unitID] = nil
end

function gadget:Initialize()
	GG.ForceUnitTransfer = forceUnitTransfer
	GG.IsTransferForced = isTransferForced
end

function gadget:Shutdown()
	GG.ForceUnitTransfer = nil
	GG.IsTransferForced = nil
end

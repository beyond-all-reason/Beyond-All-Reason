local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Cloak", -- gadget copy from: Decloak when damaged
		desc = "optionally: decloaks units when they are damged",
		author = "Google Frog",
		date = "Nov 25, 2009", -- Major rework 12 Feb 2014
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local decloakWhenDamaged = false

include("LuaRules/Configs/customcmds.h.lua")

local unitWantCloakCommandDesc = {
	id = CMD_WANT_CLOAK,
	type = CMDTYPE.ICON_MODE,
	name = "Cloak State",
	action = "wantcloak",
	queueing = false,
	tooltip = "invisiblility state",
	params = { 0, "Decloaked", "Cloaked" },
}

local alliedTrueTable = { allied = true }

local spGetUnitIsStunned = Spring.GetUnitIsStunned
local spAreTeamsAllied = Spring.AreTeamsAllied
local spInsertUnitCmdDesc = Spring.InsertUnitCmdDesc
local spRemoveUnitCmdDesc = Spring.RemoveUnitCmdDesc
local spSetUnitCloak = Spring.SetUnitCloak
local spSetUnitRulesParam = Spring.SetUnitRulesParam
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetUnitIsCloaked = Spring.GetUnitIsCloaked
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitVelocity = Spring.GetUnitVelocity
local spUseUnitResource = Spring.UseUnitResource
local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spEditUnitCmdDesc = Spring.EditUnitCmdDesc

local CMD_CLOAK = CMD.CLOAK
local DEFAULT_DECLOAK_TIME = 128
-- true: firing, building or reclaiming decloaks at once; false: at the unit's next slow update, up to 0.5 s later
local DECLOAK_IMMEDIATELY = true
local UPDATE_FREQUENCY = 10
local CLOAK_MOVE_THRESHOLD = math.sqrt(0.2)
local recloakUnit = {}
local recloakFrame = {}
local currentFrame = 0

local canCloak = {}
local decloakOnFire = {}
for udid, ud in pairs(UnitDefs) do
	if ud.canCloak then
		decloakOnFire[udid] = ud.decloakOnFire
		canCloak[udid] = {
			ud.startCloaked,
			ud.cloakCostMoving,
			ud.cloakCost,
		}
	end
end

---Forces a unit to decloak and blocks it from recloaking for a while.
---Repeated calls extend the block rather than stacking.
---@param unitID UnitID
---@param duration integer? Frames to stay decloaked. Defaults to the gadget's decloak time.
function PokeDecloakUnit(unitID, duration)
	if recloakUnit[unitID] then
		recloakUnit[unitID] = duration or DEFAULT_DECLOAK_TIME
	else
		spSetUnitRulesParam(unitID, "cannotcloak", 1, alliedTrueTable)
		spSetUnitCloak(unitID, 0)
		recloakUnit[unitID] = duration or DEFAULT_DECLOAK_TIME
	end
end

GG.PokeDecloakUnit = PokeDecloakUnit

if decloakWhenDamaged then
	local noFFWeaponDefs = {}
	for i = 0, #WeaponDefs do
		local wd = WeaponDefs[i]
		if wd.customParams and wd.customParams.nofriendlyfire then
			noFFWeaponDefs[i] = true
		end
	end
	function gadget:UnitDamaged(
		unitID,
		unitDefID,
		unitTeam,
		damage,
		paralyzer,
		weaponID,
		attackerID,
		attackerDefID,
		attackerTeam
	)
		if
			damage > 0
			and not (
				attackerTeam
				and weaponID
				and noFFWeaponDefs[weaponID]
				and attackerID ~= unitID
				and spAreTeamsAllied(unitTeam, attackerTeam)
			)
		then
			PokeDecloakUnit(unitID)
		end
	end
end

function gadget:GameFrame(n)
	currentFrame = n
	if n % UPDATE_FREQUENCY == 2 then
		for unitID, frames in pairs(recloakUnit) do
			if frames <= UPDATE_FREQUENCY then
				local onFire = spGetUnitRulesParam(unitID, "on_fire")
				local disarmed = spGetUnitRulesParam(unitID, "disarmed")
				if not (onFire == 1 or disarmed == 1) then
					local wantCloakState = spGetUnitRulesParam(unitID, "wantcloak")
					local areaCloaked = spGetUnitRulesParam(unitID, "areacloaked")
					spSetUnitRulesParam(unitID, "cannotcloak", 0, alliedTrueTable)
					if wantCloakState == 1 or areaCloaked == 1 then
						spSetUnitCloak(unitID, 1)
					end
					recloakUnit[unitID] = nil
				end
			else
				recloakUnit[unitID] = frames - UPDATE_FREQUENCY
			end
		end
	end
end

---Cloak energy drain (e/s) for the unit's current movement / area-cloak state.
---Does not check whether the unit is currently cloaked — used by AllowUnitCloak billing.
---@param unitID UnitID
---@param unitDefID UnitDefID
---@return number
local function getCurrentUnitCloakEnergyPerSec(unitID, unitDefID)
	local areaCloaked = (spGetUnitRulesParam(unitID, "areacloaked") == 1)
		and ((spGetUnitRulesParam(unitID, "cloak_shield") or 0) == 0)
	if areaCloaked then
		return 0
	end
	local speed = select(4, spGetUnitVelocity(unitID))
	local moving = speed and speed > CLOAK_MOVE_THRESHOLD
	return moving and canCloak[unitDefID][2] or canCloak[unitDefID][3]
end

---Energy/sec currently spent on cloak (0 if not cloaked, cannot cloak, or area-cloaked).
---@param unitID UnitID
---@param unitDefID UnitDefID?
---@return number
local function GetUnitCloakEnergyPerSec(unitID, unitDefID)
	unitDefID = unitDefID or spGetUnitDefID(unitID)
	if not canCloak[unitDefID] or not spGetUnitIsCloaked(unitID) then
		return 0
	end
	return getCurrentUnitCloakEnergyPerSec(unitID, unitDefID)
end

GG.GetUnitCloakEnergyPerSec = GetUnitCloakEnergyPerSec

-- Only called with enemyID if an enemy is within decloak radius.
function gadget:AllowUnitCloak(unitID, enemyID)
	if enemyID then
		return false
	end

	if recloakFrame[unitID] then
		if recloakFrame[unitID] > currentFrame then
			return false
		end
		recloakFrame[unitID] = nil
	end

	local stunnedOrInbuild = spGetUnitIsStunned(unitID)
	if stunnedOrInbuild then
		return false
	end

	local unitDefID = unitID and spGetUnitDefID(unitID)
	if not canCloak[unitDefID] then
		return false
	end

	local cost = getCurrentUnitCloakEnergyPerSec(unitID, unitDefID)
	if cost > 0 then
		if not spUseUnitResource(unitID, "e", cost / 2) then -- SlowUpdate happens twice a second.
			return false
		end
	end

	return true
end

-- Track each shot even when neither cloak nor wantcloak is set.
function gadget:UnitWeaponFired(unitID, unitDefID, unitTeam, weaponNum)
	if decloakOnFire[unitDefID] then
		recloakFrame[unitID] = currentFrame + DEFAULT_DECLOAK_TIME
	end
end

function gadget:UnitDestroyed(unitID)
	recloakFrame[unitID] = nil
	recloakUnit[unitID] = nil
end

function gadget:AllowUnitDecloak(unitID, objectID, weaponID)
	recloakFrame[unitID] = currentFrame + DEFAULT_DECLOAK_TIME
	return DECLOAK_IMMEDIATELY
end

---Sets the unit's desired cloak state, updating its command description to match.
---Does nothing for dead or missing units.
---@param unitID UnitID?
---@param state 0|1 `1` to request cloaking, `0` to request decloaking.
local function SetWantedCloaked(unitID, state)
	if not unitID or spGetUnitIsDead(unitID) then
		return
	end

	local wantCloakState = spGetUnitRulesParam(unitID, "wantcloak")
	local cmdDescID = spFindUnitCmdDesc(unitID, CMD_WANT_CLOAK)
	if cmdDescID then
		spEditUnitCmdDesc(unitID, cmdDescID, { params = { state, "Decloaked", "Cloaked" } })
	end

	if state == 1 and wantCloakState ~= 1 then
		local cannotCloak = spGetUnitRulesParam(unitID, "cannotcloak")
		local areaCloaked = spGetUnitRulesParam(unitID, "areacloaked")
		if cannotCloak ~= 1 and areaCloaked ~= 1 then
			spSetUnitCloak(unitID, 1)
		end
		spSetUnitRulesParam(unitID, "wantcloak", 1, alliedTrueTable)
	elseif state == 0 and wantCloakState == 1 then
		local areaCloaked = spGetUnitRulesParam(unitID, "areacloaked")
		if areaCloaked ~= 1 then
			spSetUnitCloak(unitID, 0)
		end
		spSetUnitRulesParam(unitID, "wantcloak", 0, alliedTrueTable)
	end
end

GG.SetWantedCloaked = SetWantedCloaked

function gadget:AllowCommand_GetWantedCommand()
	return { [CMD_CLOAK] = true, [CMD_WANT_CLOAK] = true }
end

function gadget:AllowCommand_GetWantedUnitDefID()
	return true
end

function gadget:AllowCommand(
	unitID,
	unitDefID,
	teamID,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua
)
	if cmdID == CMD_WANT_CLOAK then
		if canCloak[unitDefID] then
			SetWantedCloaked(unitID, cmdParams[1])
		end
		return true
	else -- cmdID == CMD_CLOAK
		return false
	end
end

function gadget:UnitCreated(unitID, unitDefID)
	if canCloak[unitDefID] then
		local cloakDescID = spFindUnitCmdDesc(unitID, CMD_CLOAK)
		if cloakDescID then
			spInsertUnitCmdDesc(unitID, unitWantCloakCommandDesc)
			spRemoveUnitCmdDesc(unitID, cloakDescID)
			spSetUnitRulesParam(unitID, "wantcloak", 0, alliedTrueTable)
			if canCloak[unitDefID][1] then
				SetWantedCloaked(unitID, 1)
			end
			return
		end
	end
end

function gadget:Initialize()
	-- Older engines keep the existing AllowUnitDecloak behavior.
	if Script.SetWatchWeaponFired then
		for unitDefID, enabled in pairs(decloakOnFire) do
			if enabled then
				for _, weapon in ipairs(UnitDefs[unitDefID].weapons) do
					Script.SetWatchWeaponFired(weapon.weaponDef, true)
				end
			end
		end
	end
	gadgetHandler:RegisterAllowCommand(CMD_CLOAK)
	gadgetHandler:RegisterAllowCommand(CMD_WANT_CLOAK)
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		gadget:UnitCreated(unitID, spGetUnitDefID(unitID))
	end
end

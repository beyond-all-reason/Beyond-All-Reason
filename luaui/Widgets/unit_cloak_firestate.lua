--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Cloak Fire State",
		desc = "Sets units to Hold Fire when cloaked, reverts to original state when decloaked",
		author = "KingRaptor (L.J. Lim)",
		date = "Feb 14, 2010",
		license = "GNU GPL, v2 or later",
		layer = -1,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetMyTeamID = Spring.GetLocalTeamID
local CustomFirestateDefs = require("modules/custom_firestate_defs")
require("luaui/Include/user_firestate_commands")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- Speedups
local CMD_WANT_CLOAK = GameCMD.WANT_CLOAK
local FIRESTATE_HOLDFIRE = CMD.FIRESTATE_HOLDFIRE

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local myTeam = spGetMyTeamID()

local cloakFireState = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.canCloak and unitDef.customParams.firestateoncloak and not unitDef.customParams.isscavenger then
		cloakFireState[unitDefID] = tonumber(unitDef.customParams.firestateoncloak) or FIRESTATE_HOLDFIRE
	end
end

local decloakFireState = {} --stores the desired fire state when decloaked of each unitID
local cloakActive = {}

local function userFirestateChangedWhileCloaked(unitID, userState)
	if not cloakActive[unitID] then
		return
	end
	if not cloakFireState[Spring.GetUnitDefID(unitID)] then
		return
	end
	if userState == CustomFirestateDefs.HOLD_FIRE then
		return
	end
	decloakFireState[unitID] = userState
end

function widget:UnitCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOpts, cmdTag, playerID, fromSynced, fromLua)
	if teamID ~= myTeam then
		return
	end

	if cmdID == CMD_WANT_CLOAK and cmdParams[1] ~= nil then -- is cloak command
		if not cloakFireState[unitDefID] then
			return
		end

		if cmdParams[1] == 1 then -- store current fire state and cloak
			if not cloakActive[unitID] then -- a repeated cloak order would store the forced state
				cloakActive[unitID] = true
				decloakFireState[unitID] = CustomFirestateDefs.getUnitUserFirestate(unitID) --store last state
			end
			local cloaktargetstate = cloakFireState[unitDefID]
			local cloakTargetUserState = CustomFirestateDefs.fromEngineFirestate(cloaktargetstate)
			if CustomFirestateDefs.getUnitUserFirestate(unitID) ~= cloakTargetUserState then
				WG.firestate.setFirestateForUnits(cloakTargetUserState, { unitID }, { userInitiated = false })
			end
		elseif cloakActive[unitID] then -- decloak and restore previous fire state
			local decloaktargetState = decloakFireState[unitID] or CustomFirestateDefs.HOLD_FIRE
			if CustomFirestateDefs.getUnitUserFirestate(unitID) ~= decloaktargetState then
				WG.firestate.setFirestateForUnits(decloaktargetState, { unitID }, { userInitiated = false }) --revert to last state
			end
			cloakActive[unitID] = nil
			decloakFireState[unitID] = nil
		end
	end
end

-- The fire state from before the cloak is unknown for a unit that is already cloaked, so it keeps its current one
local function trackCloaked(unitID, unitTeam)
	if unitTeam == myTeam and Spring.GetUnitRulesParam(unitID, "wantcloak") == 1 then
		cloakActive[unitID] = true
		decloakFireState[unitID] = CustomFirestateDefs.getUnitUserFirestate(unitID)
	else
		cloakActive[unitID] = nil
		decloakFireState[unitID] = nil
	end
end

-- A unit lost to an enemy only sends UnitTaken here; UnitGiven follows for the ones that stay allied
function widget:UnitTaken(unitID)
	cloakActive[unitID] = nil
	decloakFireState[unitID] = nil
end

function widget:UnitGiven(unitID, unitDefID, unitTeam)
	trackCloaked(unitID, unitTeam)
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam, weaponDefID)
	if decloakFireState[unitID] then
		-- the evolved unit starts decloaked, but gets the fire state that the cloak forced on this one
		local evolvedID = Spring.GetUnitRulesParam(unitID, "unit_evolved")
		if evolvedID then
			WG.firestate.setFirestateForUnits(decloakFireState[unitID], { evolvedID }, { userInitiated = false })
		end
		decloakFireState[unitID] = nil
	end
	cloakActive[unitID] = nil
end

------------------------------------------------------------------------------------------------
---------------------------------- SETUP AND TEARDOWN ------------------------------------------
------------------------------------------------------------------------------------------------

local function maybeRemoveSelf()
	if Spring.GetSpectatingState() and (Spring.GetGameFrame() > 0) or Spring.IsReplay() then
		widgetHandler:RemoveWidget()
	end
end

function widget:Initialize()
	widgetHandler:RegisterUnitCommand(CMD_WANT_CLOAK)
	myTeam = spGetMyTeamID()
	maybeRemoveSelf()
	local priorUserFirestateFunction = WG.firestate.userFirestateChanged
	WG.firestate.userFirestateChanged = function(unitID, userState)
		userFirestateChangedWhileCloaked(unitID, userState)
		if priorUserFirestateFunction then
			priorUserFirestateFunction(unitID, userState)
		end
	end
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		trackCloaked(unitID, Spring.GetUnitTeam(unitID))
	end
end

function widget:PlayerChanged()
	myTeam = spGetMyTeamID()
	maybeRemoveSelf()
end

-- Shared batches contain only single-target ATTACK commands.
function widget:UnitCommandBatch() end

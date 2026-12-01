local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Sight",
		desc = "Gives a team's alliance sight of a point (GG.Sight)",
		author = "PtaQ",
		date = "2026-11",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

-- The engine cannot grant sight at a point (RecoilEngine #1000), so a grant is a hidden unit.

local SIGHT_UNIT_DEF_NAME = "vision_grant"
local ATTRIBUTE_SOURCE = "sight"
local SIGHT_ATTRIBUTES = { "losRadius", "airLosRadius" }
-- a destroyed unit's sight lingers, so its sight goes to 0 first and the unit after
local REMOVE_DELAY_FRAMES = 1
local LOS_HIDDEN_MASK = { los = true, radar = true, prevLos = true, contRadar = true }
local LOS_HIDDEN_STATE = { los = false, radar = false, prevLos = false, contRadar = false }
local WATCHED_CALLINS = { "GameFrame", "UnitDestroyed", "AllowUnitTransfer" }

local sightUnitDef = UnitDefNames[SIGHT_UNIT_DEF_NAME]
if not sightUnitDef then
	Spring.Log("api_sight.lua", LOG.ERROR, "No unit def " .. SIGHT_UNIT_DEF_NAME .. ", so no GG.Sight")
	return false
end
local sightUnitDefID = sightUnitDef.id

local grants = {} ---@type table<integer, { unitID: integer, endFrame: integer? }>
local grantOfUnit = {} ---@type table<integer, integer?> unitID -> grantID
local removals = {} ---@type table<integer, integer> unitID -> frame it is destroyed
local lastGrantID = 0
local watching = true

---@param watch boolean
local function setWatching(watch)
	if watching == watch then
		return
	end
	watching = watch
	for _, callinName in ipairs(WATCHED_CALLINS) do
		if watch then
			gadgetHandler:UpdateCallIn(callinName)
		else
			gadgetHandler:RemoveCallIn(callinName)
		end
	end
end

local function setSightRadius(unitID, radius)
	for _, attribute in ipairs(SIGHT_ATTRIBUTES) do
		GG.UnitAttributes.SetUnitAttribute(unitID, attribute, radius, ATTRIBUTE_SOURCE)
	end
end

local function hideFromOtherAlliances(unitID, allyTeamID)
	for _, otherAllyTeamID in ipairs(Spring.GetAllyTeamList()) do
		if otherAllyTeamID ~= allyTeamID then
			Spring.SetUnitLosMask(unitID, otherAllyTeamID, LOS_HIDDEN_MASK)
			Spring.SetUnitLosState(unitID, otherAllyTeamID, LOS_HIDDEN_STATE)
		end
	end
end

---Sight of a radius around a point for a team's alliance, for duration seconds or until removed.
---The hidden unit sits on the team, so pass one that no player or AI controls.
---Nil when the team is dead or cannot take another unit.
---@param teamID integer
---@param x number
---@param y number
---@param z number
---@param radius number
---@param duration number?
---@return integer? grantID
local function add(teamID, x, y, z, radius, duration)
	local _, _, isDead, _, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
	if isDead ~= false then
		return nil
	end
	local unitID = Spring.CreateUnit(SIGHT_UNIT_DEF_NAME, x, y, z, 0, teamID, false, false)
	if not unitID then
		return nil
	end

	setSightRadius(unitID, radius)
	Spring.SetUnitNeutral(unitID, true)
	Spring.SetUnitNoSelect(unitID, true)
	Spring.SetUnitNoDraw(unitID, true)
	Spring.SetUnitNoMinimap(unitID, true)
	Spring.SetUnitIconDraw(unitID, false)
	Spring.SetUnitBlocking(unitID, false, false, false, false, false, false, false)
	Spring.SetUnitArmored(unitID, true, 0)
	hideFromOtherAlliances(unitID, allyTeamID)

	local endFrame
	if duration then
		endFrame = Spring.GetGameFrame() + math.ceil(duration * Game.gameSpeed)
	end
	lastGrantID = lastGrantID + 1
	grants[lastGrantID] = { unitID = unitID, endFrame = endFrame }
	grantOfUnit[unitID] = lastGrantID
	setWatching(true)
	return lastGrantID
end

---Ends a grant: its sight at once, its unit a frame later. An ended grant is left alone.
---@param grantID integer
local function remove(grantID)
	local entry = grants[grantID]
	if not entry then
		return
	end
	grants[grantID] = nil
	grantOfUnit[entry.unitID] = nil
	setSightRadius(entry.unitID, 0)
	removals[entry.unitID] = Spring.GetGameFrame() + REMOVE_DELAY_FRAMES
end

GG.Sight = {
	Add = add,
	Remove = remove,
}

function gadget:AllowUnitTransfer(unitID, unitDefID)
	return unitDefID ~= sightUnitDefID
end

function gadget:UnitDestroyed(unitID)
	removals[unitID] = nil
	local grantID = grantOfUnit[unitID]
	if grantID then
		grantOfUnit[unitID] = nil
		grants[grantID] = nil
	end
end

function gadget:GameFrame(frame)
	for grantID, entry in pairs(grants) do
		if entry.endFrame and frame >= entry.endFrame then
			remove(grantID)
		end
	end

	-- destroying runs call-ins that may remove other grants, so collect first
	local due = {}
	for unitID, removeFrame in pairs(removals) do
		if frame >= removeFrame then
			due[#due + 1] = unitID
		end
	end
	for _, unitID in ipairs(due) do
		removals[unitID] = nil
		Spring.DestroyUnit(unitID, false, true)
	end

	if next(grants) == nil and next(removals) == nil then
		setWatching(false)
	end
end

function gadget:Initialize()
	-- a grant does not survive a reload, so neither does its unit
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		if Spring.GetUnitDefID(unitID) == sightUnitDefID then
			Spring.DestroyUnit(unitID, false, true)
		end
	end
	setWatching(false)
end

function gadget:Shutdown()
	GG.Sight = nil
end

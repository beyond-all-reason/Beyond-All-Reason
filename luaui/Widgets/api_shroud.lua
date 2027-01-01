local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Shroud API",
		desc = "Keeps the interface off ground a fog of war shroud hides: spots, features under the cursor, build and reclaim orders",
		author = "Floris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = -1000000, -- asked first for CommandNotify
		enabled = true,
		hidden = true, -- other widgets read WG.shroud, so it is not the player's to toggle
	}
end

-- WG.shroud, for widgets that show or offer things on the map:
--   active                 never seen ground is hidden right now
--   isHidden(x, z)         false while not active
--   isFeatureHidden(id)
--   blocksOrder(id, params)  build and reclaim orders on hidden ground
--   generation             changes when ground may be hidden again (switched on or off, started over)
--   revision               changes when more ground was seen
--   blockAt(x, z), revealedBlocks(sinceRevision)
--                          for a widget hiding many things: keep them by block, and on a new revision
--                          look only at the blocks returned (nil: look at everything)
-- The knowledge is the fog of war widget's (WG.heightfog.isSeen). Without a shroud treatment this widget
-- holds no callins; the fog widget calls refresh() when its treatment changes.

local SHROUD_MIN = 0.5 -- fowShroud and fade strength from which never seen ground counts as hidden
local CHECK_SECONDS = 0.1

local CMD_MOVE = CMD.MOVE
local CMD_RECLAIM = CMD.RECLAIM
local CMD_RESURRECT = CMD.RESURRECT
local CMD_INSERT = CMD.INSERT
local maxUnits = Game.maxUnits
local spGetFeaturePosition = Spring.GetFeaturePosition

local fog ---@type table? WG.heightfog while armed
local armed = false -- a shroud treatment is set: callins and cursor filter in place
local seenGeneration = 0
local checkTimer = 0

local shroud = {
	active = false,
	-- carried over a reload of this widget, so readers never see an old number again
	generation = WG.shroudGeneration or 0,
	revision = 0,
}

local function isHidden(x, z)
	return shroud.active and not fog.isSeen(x, z)
end

local function isFeatureHidden(featureID)
	if not shroud.active then
		return false
	end
	local x, _, z = spGetFeaturePosition(featureID)
	return x ~= nil and not fog.isSeen(x, z)
end

-- first: index of the order's own first param (an inserted order carries them from the fourth on)
local function blocksOrderAt(cmdID, params, first)
	local x, z = params[first], params[first + 2]
	if cmdID < 0 then
		return x ~= nil and z ~= nil and not fog.isSeen(x, z)
	end
	if cmdID == CMD_RECLAIM or cmdID == CMD_RESURRECT then
		local count = #params - first + 1
		if count == 1 then
			-- one target: features are numbered after the units
			return x >= maxUnits and isFeatureHidden(x - maxUnits)
		elseif count >= 4 then
			return not fog.isSeen(x, z)
		end
	end
	return false
end

local function blocksOrder(cmdID, params)
	if not shroud.active then
		return false
	end
	if cmdID == CMD_INSERT then
		-- queue position, the order, its options, then its params
		return params[2] ~= nil and blocksOrderAt(params[2], params, 4)
	end
	return blocksOrderAt(cmdID, params, 1)
end

local function blockAt(x, z)
	return shroud.active and fog.getSeenBlock(x, z) or 0
end

local function revealedBlocks(sinceRevision)
	return shroud.active and fog.getSeenBlocksSince(sinceRevision) or nil
end

local function spotHidden(spot)
	return not fog.isSeen(spot.x, spot.z)
end

-- a feature on hidden ground reads as the ground behind it
local function traceFilter(trace, x, y, onlyCoords, useMinimap, includeSky, ignoreWater, heightOffset)
	local kind, a, b, c = trace(x, y, onlyCoords, useMinimap, includeSky, ignoreWater, heightOffset)
	if kind == "feature" and isFeatureHidden(a) then
		return trace(x, y, true, useMinimap, includeSky, ignoreWater, heightOffset)
	end
	return kind, a, b, c
end

local function filterSpots()
	local finder = WG.resource_spot_finder
	if finder and finder.ApplyFilter then
		finder.ApplyFilter(shroud.active and spotHidden or nil)
	end
end

-- active, and what the fog widget has seen, into WG.shroud
local function evaluate()
	local active = armed
		and fog.getFowMask() ~= nil
		and (fog.getFowStrength and fog.getFowStrength() or 1) >= SHROUD_MIN
	local revision, generation = 0, 0
	if active then
		fog.isSeen(0, 0) -- tracking starts at the first question
		revision, generation = fog.getSeenRevision()
	end
	if active ~= shroud.active or generation ~= seenGeneration then
		shroud.active = active
		shroud.generation = shroud.generation + 1
		shroud.revision = revision
		seenGeneration = generation
		filterSpots()
	elseif revision ~= shroud.revision then
		shroud.revision = revision
		filterSpots()
	end
end

local ARMED_CALLINS = { "Update", "DefaultCommand", "CommandNotify" }

local function setArmed(on)
	if on == armed then
		return
	end
	armed = on
	for i = 1, #ARMED_CALLINS do
		if on then
			widgetHandler:UpdateCallIn(ARMED_CALLINS[i])
		else
			widgetHandler:RemoveCallIn(ARMED_CALLINS[i])
		end
	end
	if widgetHandler.SetTraceScreenRayFilter then
		widgetHandler:SetTraceScreenRayFilter(on and traceFilter or nil)
	end
end

-- the fog widget came, went or changed its treatment
local function refresh()
	fog = WG.heightfog
	local want = false
	if fog and fog.isSeen then
		local params = fog.getParams()
		want = params.fowEnabled == true and (params.fowShroud or 0) >= SHROUD_MIN
	end
	setArmed(want)
	evaluate()
end

function widget:Initialize()
	shroud.isHidden = isHidden
	shroud.isFeatureHidden = isFeatureHidden
	shroud.blocksOrder = blocksOrder
	shroud.blockAt = blockAt
	shroud.revealedBlocks = revealedBlocks
	shroud.refresh = refresh
	WG.shroud = shroud
	-- loaded with its callins in place: as if armed, so refresh takes them out unless a shroud is set
	armed = true
	setArmed(false)
	refresh()
end

function widget:Shutdown()
	setArmed(false)
	evaluate()
	WG.shroudGeneration = shroud.generation
	WG.shroud = nil
end

function widget:Update(dt)
	checkTimer = checkTimer + dt
	if checkTimer < CHECK_SECONDS then
		return
	end
	checkTimer = 0
	evaluate()
end

-- over a hidden feature the cursor stays a move cursor, not reclaim
function widget:DefaultCommand(targetType, targetID)
	if targetType == "feature" and isFeatureHidden(targetID) then
		return CMD_MOVE
	end
end

function widget:CommandNotify(cmdID, cmdParams, cmdOpts)
	return blocksOrder(cmdID, cmdParams)
end

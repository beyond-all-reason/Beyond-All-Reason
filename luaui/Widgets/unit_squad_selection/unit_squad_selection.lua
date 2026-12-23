local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Squad Selection",
		desc = "Squad creation, proximity-based squad selection, and squad control",
		author = "Baldric, yyyy",
		date = "2026",
		license = "GNU GPL, v2 or later",
		layer = 300,
		enabled = false,
	}
end

-------------------------------------------------------------------------------
-- Squad Selection
--
-- Feature gallery:        https://bar-stuff.madebygabe.dev/squad-selection
-- Readme / documentation: https://github.com/MadeByGabe/squad-selection
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- Config
-------------------------------------------------------------------------------

---@class SquadConfig
---@field preset string
---@field cyclingToNextSquad boolean
---@field leftClickSelectsSquad boolean
---@field leftClickAlternativeSelection boolean
---@field leftClickAlternativeArgs (number|string)[]
---@field leftClickAppendFiltersDomain boolean
---@field leftClickFilteredRetargets boolean
---@field rightClickSquadCreate boolean
---@field rightClickMovesSquad boolean
---@field rightClickMoveRange number
---@field rightClickMoveControlsReserves boolean
---@field ctrlRightClickCreatesSquad boolean
---@field ctrlRightClickDragCreatesSquad boolean
---@field commandCreatesSquad boolean
---@field mergeIntoReserves boolean
---@field showReserveSquads boolean
---@field showLockedSquads boolean
---@field viewselectionDoubleTapMs number
---@field viewselectionDoubleTapPx number
---@field mruSize number
---@field excludeConstructors boolean
---@field excludeResurrectionUnits boolean
---@field excludeCombatEngineers boolean
---@field excludedUnitTypes string
---@field visualizationMode string
---@field squadColorMode string
---@field squadCustomColorR number
---@field squadCustomColorG number
---@field squadCustomColorB number
---@field idleColorBlendSeconds number
---@field highlightBlendSeconds number
---@field debug boolean
---@field savedSquads table? Not a setting: the squads of this game, written by GetConfigData

---@type SquadConfig
local config = {
	preset = "custom", -- active playstyle profile. The settings panel writes a real preset when the player picks one.
	cyclingToNextSquad = true, -- when full squad/type is selected, exclude it to cycle to next
	leftClickSelectsSquad = true, -- left-click can be used to select squads
	leftClickAlternativeSelection = false, -- switches left-click between the normal selection and the alternative one defined by leftClickAlternativeArgs. Bind a hotkey to `squad_setting toggle leftClickAlternativeSelection` to flip on demand
	leftClickAlternativeArgs = { 1, 0.5, "distance_850" }, -- what the alternative left-click selection does; same tokens as the squad_select_portion action: step values, an optional "distance_<N>" cap and an optional "manual"/"reserve" (a.k.a. "automatic")/"locked" squad-kind filter. Default is 100% then 50% within 850 elmos.
	leftClickAppendFiltersDomain = true, -- when true, left-click Shift-append squads whose domains ⊆ the selection's. Using it again within inDoubleTapWindow flips to the opposite value. TODO: The player probably should be able to disable the double-tap flip behavior.
	leftClickFilteredRetargets = true, -- when true, Alt+Ctrl-click (replace-mode filtered) acts like the `retarget` keyword: even if the closest unit's type isn't in the current selection, treat the click as a fresh selection on that new type instead of using the selection's types as the filter. Append mode is unaffected.
	rightClickSquadCreate = false, -- right-click creates squads; bind a hotkey via `squad_setting toggle rightClickSquadCreate` to flip on demand
	rightClickMovesSquad = true, -- right-click commands the closest squad
	rightClickMoveRange = 850, -- max world-distance (elmos) from the cursor for the right-click-move feature to highlight/pick a squad; 0 = unlimited. Also caps the passive closest-squad highlight, even when rightClickMovesSquad is off — left-click select itself has no cap, so a squad farther than this is still selectable, just not previewed
	rightClickMoveControlsReserves = false, -- when false, the right-click-move feature ignores reserve/automatic squads and only picks manual ones; when true it can command reserves too and converts the commanded reserve into a manual squad
	ctrlRightClickCreatesSquad = false, -- Ctrl+right-click creates a squad (click still passes through, so the engine's move-in-formation runs too which can cause issues)
	ctrlRightClickDragCreatesSquad = true, -- hold Ctrl then right-click drag past the engine's MouseDragFrontCommandThreshold to create a squad (click still passes through but does nothing by default)
	commandCreatesSquad = false, -- experimental, ignore this
	mergeIntoReserves = true, -- when false, `squad_create` never merges the selection into a reserve squad; it always creates a fresh manual squad
	showReserveSquads = false, -- when true, auto per-factory reserves + uncategorized reserves are visualized
	showLockedSquads = false, -- when true, locked squads keep their (outline-only, dimmed) hull; when false it only shows while they have selected units
	viewselectionDoubleTapMs = 300, -- second rapid same-place non-append squad-select tap (single-step, or multi-step at the last step) calls viewselection on the just-selected squad (0 disables).
	viewselectionDoubleTapPx = 5, -- max screen-pixel distance between the two taps (0 disables the gesture). Intentionally not using the game's MouseDragFrontCommandThreshold config
	mruSize = 3, -- how many recent squads squad_cycle_recent cycles through (1v1 players probably want this to be 2)
	excludeConstructors = true, -- when true, the curated constructor list (CONSTRUCTOR_UNITS) and all commanders are excluded from squad tracking
	excludeResurrectionUnits = false, -- when true, the curated resurrection-unit list (RESURRECTION_UNITS) is excluded from squad tracking
	excludeCombatEngineers = false, -- when true, the curated combat-engineer list (COMBAT_ENGINEER_UNITS) and all decoy commanders are excluded from squad tracking
	excludedUnitTypes = "", -- comma-separated unit names the player has manually excluded from squad tracking.
	visualizationMode = "convexHull", -- "convexHull" or "none"
	-- Shared color group, can be reused by every visualization companion widget.
	squadColorMode = "player", -- "player" (player color), "custom" (single custom RGB), "squad" (per-squad golden-ratio hue)
	squadCustomColorR = 0, -- Red component of custom squad color (0–1)
	squadCustomColorG = 0.3, -- Green component
	squadCustomColorB = 0.7, -- Blue component
	idleColorBlendSeconds = 0.5, -- seconds for the idle/active hull color to fully crossfade (0 = instant)
	highlightBlendSeconds = 0.1, -- seconds for the closest-squad highlight to fade in/out (0 = instant)
	debug = false,
}

-- Snapshot of the defaults defined above, used by `squad_setting reload`.
local configDefaults = {}
for k, v in pairs(config) do
	configDefaults[k] = v
end

---------------------------------------------------------------------------------
-- Playstyle presets
--
-- Defined in a shared include because gui_options.lua reads them too: it writes a preset into our stored config while this widget is still disabled, so it cannot get them through WG.
-------------------------------------------------------------------------------
local Presets = VFS.Include("luaui/Include/squad_selection_presets.lua")
local PRESET_NAMES = Presets.names ---@type string[]
local PRESETS = Presets.values ---@type table<string, table<string, boolean|string>>

-------------------------------------------------------------------------------
-- Localized Spring API
-------------------------------------------------------------------------------

local spEcho = Spring.Echo
local spGetLocalTeamID = Spring.GetLocalTeamID
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetSelectedUnits = Spring.GetSelectedUnits
local spSelectUnitArray = Spring.SelectUnitArray
local spGetMouseState = Spring.GetMouseState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetModKeyState = Spring.GetModKeyState
local spGetSpectatingState = Spring.GetSpectatingState
local spGetActiveCommand = Spring.GetActiveCommand
local spGetDefaultCommand = Spring.GetDefaultCommand
local spGetLocalPlayerID = Spring.GetLocalPlayerID
local spGetGroupUnits = Spring.GetGroupUnits
local spGetUnitGroup = Spring.GetUnitGroup
local spGetMouseCursor = Spring.GetMouseCursor
local spGetConfigInt = Spring.GetConfigInt
local spIsReplay = Spring.IsReplay
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetTeamColor = Spring.GetTeamColor
local spSendCommands = Spring.SendCommands
local spGiveOrder = Spring.GiveOrder
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder

-------------------------------------------------------------------------------
-- Stateless utility helpers (shared module)
-------------------------------------------------------------------------------
local Util = VFS.Include("luaui/Include/squad_selection_util.lua")
local constrain = Util.constrain
local approach = Util.approach
local indexToColor = Util.indexToColor
local stepToCount = Util.stepToCount
local parseSelectArgs = Util.parseSelectArgs
local sortUnitsByDistance = Util.sortUnitsByDistance
local squadFullySelected = Util.squadFullySelected
local countSelectedIn = Util.countSelectedIn
local poolFullySelected = Util.poolFullySelected
local resolveTargetCount = Util.resolveTargetCount
local pickUnits = Util.pickUnits
local getMouseWorldPos = Util.getMouseWorldPos
local addExcludedNames = Util.addExcludedNames

-------------------------------------------------------------------------------
-- State
-------------------------------------------------------------------------------

-- Array of member unitIDs (1-based; order not meaningful) plus identity/visual metadata.
---@class Squad
---@field [number] number Member unitIDs (1-based, integer; order not meaningful).
---@field index number? Monotonically increasing squad id. Companion widgets derive colors/letters from it. Set by assignSquadTag right after creation.
---@field tagSeed number? Golden-ratio phase offset; drives hull animation phase and per-squad color. Set by assignSquadTag right after creation.
---@field color number[]? {r, g, b} squad color (from indexToColor). Set by assignSquadTag right after creation.
---@field isReserve boolean? True for reserve squads (per-factory auto-squads + the uncategorized reserves).
---@field fromFactory boolean? True when this reserve was auto-created for a factory.
---@field uncatDomain Domain? Domain of an uncategorized reserve; also marks the squad as one.
---@field isLocked boolean? True for locked squads: invisible to every squad-finding action (select, cycle, right-click move, highlight) unless it explicitly asks for the "locked" squad kind.

---@alias Domain "land"|"air"|"naval" -- TODO: perhaps squad_select should have a filter for "domain"?

local squads = {} ---@type Squad[] ordered list of squad arrays
local unitSquad = {} ---@type table<number, Squad?> unitID -> the squad array it belongs to (nil for untracked units)
local unitSlot = {} ---@type table<number, number> unitID -> index within that squad (for O(1) removal)
local factorySquad = {} ---@type table<number, Squad> factoryUnitID -> squad (every factory gets an auto-created squad)

local mru = {} ---@type Squad[] most-recently-used squads, newest at index 1

local squadSelCount = {} ---@type table<Squad, number> squad -> number of selected units in it
local squadIdleState = {} ---@type table<Squad, boolean> squad -> true when >50% of the squad is idle
local squadIdleBlend = {} ---@type table<Squad, number> squad -> 0..1 blend between squad color and idle color
local squadHighlightBlend = {} ---@type table<Squad, number> squad -> 0..1 blend for the closest-squad preview highlight
local squadControlBlend = {} ---@type table<Squad, number> squad -> 0..1 blend for the actively-commanded squad
local squadHideIdleAirHull = {} ---@type table<Squad, boolean> squad -> true when an idle squad is has strafing air units
local squadLockFlash = {} ---@type table<Squad, number> squad -> 1..0 decaying flash fired by squad_lock
local idleScanIndex = 0 -- round-robin index into squads for incremental idle-state updates

local highlightTarget = nil ---@type Squad?
local controlTarget = nil ---@type Squad?
local highlightRecomputeAccum = 0.0 -- dt accumulator (seconds) gating the throttle recompute
local HIGHLIGHT_RECOMPUTE_INTERVAL = 1 / 30 -- 30 Hz is enough for a cosmetic highlight
local LOCK_FLASH_SECONDS = 0.8 -- how long the squad_lock hull flash takes to fade out

---@class PendingDragCreate Screen pos of a Ctrl+RMB press awaiting a drag past MouseDragFrontCommandThreshold to fire squad_create (config.ctrlRightClickDragCreatesSquad).
---@field x number Mouse screen x at press time.
---@field y number Mouse screen y at press time.

---@class PendingSquadMove Captured on an Alt RMB (or plain RMB with empty selection). (config.rightClickMovesSquad).
---@field squad Squad The picked squad to command on RMB release.
---@field formation boolean Ctrl held -> slowest-speed "move in formation".
---@field keepSelection boolean Space (meta) held -> keep the moved squad selected instead of restoring the prior selection.
---@field x number Mouse screen x at press time (drag detection).
---@field y number Mouse screen y at press time (drag detection).
---@field requiresDrag boolean Alt RMB over a live selection: fire only once dragged, so a plain click stays the game's move-into-formation.
---@field dragged boolean? True once the cursor passed MouseDragFrontCommandThreshold.

local pendingDragCreate = nil ---@type PendingDragCreate?
local pendingSquadMove = nil ---@type PendingSquadMove?
local highlightLatchedSquad = nil ---@type Squad? while Shift is held over the squad-move highlight the squad becomes latched so a Shift-queue stays on that squad
local beforeSquadSelectCallback = nil ---@type fun(info: table): (boolean|table)? optional WG hook: return false to cancel a doSquadSelect call
local squadChangeListeners = {} -- array of callback functions

-- Unit classification caches (declared early so utility helpers capture locals, not globals).
local defidOf = {} ---@type table<number, number|false> unitID -> defID (false when lookup fails; nil means "not cached")
local isCombat = {} ---@type table<number, boolean> defID -> squad-eligible -- TODO: isCombat is a misnomer, it should be "isSquadEligible"
local isFactory = {} ---@type table<number, boolean> defID -> immobile with buildOptions
local isStrafingAir = {} ---@type table<number, boolean> defID -> air units that strafe/fly around while idle
local unitDomain = {} ---@type table<number, Domain?> defID -> movement domain

---@class LastSquadSelect Snapshot of the most recent doSquadSelect tap.
---@field t any Spring timer at tap time (for the double-tap window).
---@field x number Mouse screen x at tap time.
---@field y number Mouse screen y at tap time.
---@field append boolean? Whether the tap appended (vs replaced).
---@field kind string Logical selection type ("plain"/"filtered"/"group", optionally ":portion"); same-mode gestures only fire on a matching kind.
---@field squad Squad? Final target squad once known; stays nil on no-ops (the merge into reserve gate relies on this).

-- Most recent successful doSquadSelect; powers two same-mode double-tap gestures (replace->replace fires viewselection, append->append upgrades plain append to append_domain), both gated to a matching `kind` (selection type) so mixed sequences don't fire, and gates the reserve-merge branch of createSquadFromSelection on `squad`.
---@type LastSquadSelect?
local lastSquadSelect = nil

-------------------------------------------------------------------------------
-- Debug
-------------------------------------------------------------------------------

-- Varargs so call sites pay no concatenation cost when debug is off.
local function log(...)
	if not config.debug then
		return
	end
	local n = select("#", ...)
	if n == 1 then
		spEcho("[Squad] " .. tostring((...)))
		return
	end
	local parts = { ... }
	for i = 1, n do
		parts[i] = tostring(parts[i])
	end
	spEcho("[Squad] " .. table.concat(parts))
end

-------------------------------------------------------------------------------
-- Utility
-------------------------------------------------------------------------------

-- Recompute whether a squad is "idle" (>50% units with no commands) (only round-robin).
---@param sq Squad
---@return boolean idle
local function refreshSquadIdleState(sq)
	local size = #sq
	if size == 0 or sq.isLocked then
		squadIdleState[sq] = false
		squadHideIdleAirHull[sq] = false
		return false
	end

	local threshold = math.floor(size * 0.5) + 1
	local idle = 0
	local idleReached = false
	for i = 1, size do
		if spGetUnitCommandCount(sq[i]) == 0 then
			idle = idle + 1
			if idle >= threshold then
				idleReached = true
				break
			end
		end
		if idle + (size - i) < threshold then
			break
		end
	end

	if not idleReached then
		squadIdleState[sq] = false
		squadHideIdleAirHull[sq] = false
		return false
	end

	squadIdleState[sq] = true

	-- Hide hull when any unit in the squad is strafing-air and currently flying.
	local hideHull = false
	for i = 1, size do
		local u = sq[i]
		local defId = defidOf[u]
		if defId and isStrafingAir[defId] then
			local x, y, z = spGetUnitPosition(u)
			if x and y > spGetGroundHeight(x, z) + 50 then
				hideHull = true
				break
			end
		end
	end
	squadHideIdleAirHull[sq] = hideHull
	return true
end

local function sweepIdleState()
	local present = {}
	for i = 1, #squads do
		present[squads[i]] = true
	end
	for sq, _ in pairs(squadIdleState) do
		if not present[sq] then
			squadIdleState[sq] = nil
			squadIdleBlend[sq] = nil
			squadHideIdleAirHull[sq] = nil
			squadHighlightBlend[sq] = nil
			squadControlBlend[sq] = nil
			squadLockFlash[sq] = nil
		end
	end
	if highlightLatchedSquad and not present[highlightLatchedSquad] then
		highlightLatchedSquad = nil
	end
end

-- Rebuild squad -> how many of its units are selected. Useful to know to highlight fully-selected squads differently, or to prune empty squads from the MRU list.
---@param sel number[]? Current selection; fetched when omitted.
local function recountSquadSelection(sel)
	sel = sel or spGetSelectedUnits()
	for sq in pairs(squadSelCount) do
		squadSelCount[sq] = 0
	end
	for i = 1, #sel do
		local sq = unitSquad[sel[i]]
		if sq then
			squadSelCount[sq] = (squadSelCount[sq] or 0) + 1
		end
	end
end

-------------------------------------------------------------------------------
-- Squad identity
--
-- Each squad gets a monotonically increasing number index on creation.
-- Companion widgets use this to derive their own colors, letters, or other visuals.
-- squad.tag_seed (golden-ratio step over index) is used for hull animation phase offsets and color.
-------------------------------------------------------------------------------

local nextSquadTag = 0

---@param squad Squad Receives .index, .tagSeed and .color.
---@param index number? The index a restored squad had before; a new one when omitted.
local function assignSquadTag(squad, index)
	index = index or nextSquadTag + 1
	nextSquadTag = math.max(nextSquadTag, index)
	squad.index = index
	-- Golden-ratio step spreads consecutive squads ~0.618 of a period apart.
	squad.tagSeed = index * 0.6180339887
	squad.color = { indexToColor(index) }
end

-- Unit classification
--
-- isCombat[defID] — true if the unit type is squad-eligible.
-------------------------------------------------------------------------------

---@param unitId number
---@return number|false defID
local function getDefid(unitId)
	local v = defidOf[unitId]
	if v ~= nil then
		return v
	end
	local id = spGetUnitDefID(unitId)
	v = id or false
	defidOf[unitId] = v
	return v
end

-- Curated constructor list. Every mobile unit is squad-eligible by default; these are excluded when config.excludeConstructors is on. A literal list (rather than a buildOptions heuristic) because BAR has too many faction/tier/edge cases, e.g. combat units that happen to build (Commando, Infestor)
-- The curated lists cover the _scav variants too; commanders and decoys are matched by customParams (see classifyUnitdefs).
local CONSTRUCTOR_UNITS =
	"armca,corca,armck,corck,armcs,corcs,armbeaver,cormuskrat,armcv,corcv,armaca,coraca,corch,armch,armack,corack,corcsa,armcsa,armacv,coracv,armacsub,coracsub,legck,legack,legcv,legotter,legacv,legafcv,legca,legaca,legnavyconship,leganavyconsub,legch,legspcon,armassistdrone,corassistdrone,legassistdrone,armassistdrone_land,corassistdrone_land,legassistdrone_land"

-- Curated resurrection-unit list.
local RESURRECTION_UNITS = "armrectr,cornecro,legrezbot,legnavyrezsub,armrecl,correcl"

-- Curated combat-engineer list.
local COMBAT_ENGINEER_UNITS = "armfark,legaceb,armconsul,corfast,leganavyengineer,armmls,cormls"

-- Pre-compute isCombat for every defID in one pass.
--
-- Squad eligibility is "any mobile unit, minus exclusions and OBJECTs"
local function classifyUnitdefs()
	local excludedCurated = {}
	if config.excludeConstructors then
		addExcludedNames(excludedCurated, CONSTRUCTOR_UNITS)
	end
	if config.excludeResurrectionUnits then
		addExcludedNames(excludedCurated, RESURRECTION_UNITS)
	end
	if config.excludeCombatEngineers then
		addExcludedNames(excludedCurated, COMBAT_ENGINEER_UNITS)
	end
	local excludedByPlayer = {}
	if config.excludedUnitTypes and config.excludedUnitTypes ~= "" then
		addExcludedNames(excludedByPlayer, config.excludedUnitTypes)
	end

	for defID, def in pairs(UnitDefs) do
		local cp = def.customParams
		local excluded = excludedByPlayer[def.name]
			or excludedCurated[(def.name:gsub("_scav$", ""))]
			or (config.excludeConstructors and (cp.iscommander or cp.isscavcommander))
			or (config.excludeCombatEngineers and (cp.isdecoycommander or cp.isscavdecoycommander))

		-- Squad eligibility, speed is needed because mines canMove for some reason
		if def.canMove and def.speed and def.speed > 0 and not def.modCategories.object and not excluded then
			isCombat[defID] = true
		else
			isCombat[defID] = false
		end

		if def.isFactory then
			isFactory[defID] = true
		end

		isStrafingAir[defID] = def.isStrafingAirUnit and true or false -- hull visualization is noisy for strafing air units but there's no issue with hovering air units

		if def.canFly then
			unitDomain[defID] = "air"
		elseif def.minWaterDepth and def.minWaterDepth > 0 then
			unitDomain[defID] = "naval"
		else
			unitDomain[defID] = "land"
		end
	end
end

---@param defId number
---@return Domain
local function getDomainForDef(defId)
	return unitDomain[defId] or "land"
end

-------------------------------------------------------------------------------
-- Squad change listeners
--
-- Companion widgets register via WG['squadselection'].addSquadChangeListener(fn).
-- Callbacks receive (event, unitID, squad):
--   "add"     — unitID was added to squad
--   "remove"  — unitID was removed from squad (fired before internal cleanup)
--   "rebuild" — wholesale state change; unitID and squad are nil.
-- Listeners should re-read getSquadState() and rebuild from scratch.
-- Registering a listener immediately fires "rebuild" so the companion can sync.
-------------------------------------------------------------------------------

---@param event "add"|"remove"|"rebuild"
---@param unitId number? nil for "rebuild".
---@param squad Squad? nil for "rebuild".
local function notifySquadChange(event, unitId, squad)
	for i = 1, #squadChangeListeners do
		local ok, err = pcall(squadChangeListeners[i], event, unitId, squad)
		if not ok then
			spEcho("[Squad] listener error: " .. tostring(err))
		end
	end
end

-------------------------------------------------------------------------------
-- Squad operations
-------------------------------------------------------------------------------

---@param unitId number
---@param squad Squad
local function addToSquad(unitId, squad)
	local slot = #squad + 1
	squad[slot] = unitId
	unitSquad[unitId] = squad
	unitSlot[unitId] = slot
	if squad.index then
		notifySquadChange("add", unitId, squad)
	end
	squadIdleState[squad] = false
	squadHideIdleAirHull[squad] = false
end

-- Swap-with-last removal: O(1), order within a squad is not meaningful.
---@param unitId number
local function removeFromSquad(unitId)
	local squad = unitSquad[unitId]
	if not squad then
		return
	end

	notifySquadChange("remove", unitId, squad)

	local slot = unitSlot[unitId]
	local last = squad[#squad]

	if last ~= unitId then
		squad[slot] = last
		unitSlot[last] = slot
	end

	squad[#squad] = nil
	unitSquad[unitId] = nil
	unitSlot[unitId] = nil
	squadIdleState[squad] = false
	squadHideIdleAirHull[squad] = false
end

-------------------------------------------------------------------------------
-- MRU (most-recently-used squads)
--
-- Push points are inside both squad creation and squad selections.
-- Plain selection changes do NOT push.
-------------------------------------------------------------------------------

---@param sq Squad?
local function pushToMru(sq)
	if not sq then
		return
	end
	-- With rightClickMoveControlsReserves on, reserves are a staging pool so we should keep them out of the MRU.
	-- TODO: Perhaps mergeIntoReserves config should gate this too, that's also a clue that the player is using reserves as a staging pool not as a real squad.
	if sq.isReserve and config.rightClickMoveControlsReserves then
		return
	end
	if sq.isLocked then
		return
	end
	for i = 1, #mru do
		if mru[i] == sq then
			table.remove(mru, i)
			break
		end
	end
	table.insert(mru, 1, sq)
	while #mru > config.mruSize do
		mru[#mru] = nil
	end
end

local function sweepMru()
	local present = {}
	for _, sq in ipairs(squads) do
		present[sq] = true
	end
	for i = #mru, 1, -1 do
		if not present[mru[i]] then
			table.remove(mru, i)
		end
	end
end

---@param i number Index into `mru` (1 = most recent).
local function recallMru(i)
	local sq = mru[i]
	if not sq then
		return
	end
	local units = {}
	for j = 1, #sq do
		units[j] = sq[j]
	end
	spSelectUnitArray(units)
	spSendCommands("viewselection")
end

-- A squad is prunable when empty, except factory reserves, which are kept while any factory still references them.
---@param sq Squad
---@return boolean
local function isPrunable(sq)
	if #sq ~= 0 then
		return false
	end
	if sq.fromFactory then
		for _, fsq in pairs(factorySquad) do
			if fsq == sq then
				return false
			end
		end
	end
	return true
end

local function pruneEmptySquads()
	for i = #squads, 1, -1 do
		local sq = squads[i]
		if isPrunable(sq) then
			log("Squad [", sq.index or "?", "] emptied and removed")
			squadSelCount[sq] = nil
			table.remove(squads, i)
		end
	end
	sweepMru()
	sweepIdleState()
end

-------------------------------------------------------------------------------
-- Squad creation from selection
-------------------------------------------------------------------------------

-- Give a freshly built squad its identity: a non-reserve source squad the new one fully consumed is now empty, so the player's "real" squad carries on under the same index (and colour, and letter, and whatever is in the companion widgets) instead of getting a fresh one. Anything else is a genuinely new squad and gets a new tag.
--
-- Call it once the members have moved across and before pruneEmptySquads sweeps the husk away.
---@param newSquad Squad
local function inheritOrAssignSquadTag(newSquad)
	for _, sq in ipairs(squads) do
		if #sq == 0 and not sq.isReserve then
			newSquad.index, newSquad.tagSeed, newSquad.color = sq.index, sq.tagSeed, sq.color
			-- Every animated per-squad visual is keyed by the squad table, and this is a new table, so the running blends have to come across as well.
			squadIdleBlend[newSquad] = squadIdleBlend[sq]
			squadHighlightBlend[newSquad] = squadHighlightBlend[sq]
			squadControlBlend[newSquad] = squadControlBlend[sq]
			squadLockFlash[newSquad] = squadLockFlash[sq]
			-- addToSquad cleared the idle flags so refresh them.
			refreshSquadIdleState(newSquad)
			return
		end
	end
	assignSquadTag(newSquad)
end

-- Give the new squad its identity, list it, sweep up the husks it emptied and tell everyone who tracks squads.
---@param newSquad Squad
local function registerNewSquad(newSquad)
	inheritOrAssignSquadTag(newSquad)
	squads[#squads + 1] = newSquad
	pruneEmptySquads()
	notifySquadChange("rebuild", nil, nil)
	recountSquadSelection()
	pushToMru(newSquad)
end

-- Returns the squad if the selection's combat units exactly match one squad (including reserves), nil otherwise.
---@param selected number[] unitIDs (typically from spGetSelectedUnits).
---@return Squad?
local function selectionIsExistingSquad(selected)
	local squad = nil ---@type Squad?
	local combatCount = 0
	for i = 1, #selected do
		local u = selected[i]
		local defId = getDefid(u)
		if defId and isCombat[defId] then
			local s = unitSquad[u]
			-- Members of locked squads don't count, because createSquadFromSelection leaves them where they are.
			if not (s and s.isLocked) then
				combatCount = combatCount + 1
				if squad == nil then
					squad = s
				elseif s ~= squad then
					return nil
				end
			end
		end
	end
	if squad == nil or #squad ~= combatCount then
		return nil
	end
	return squad
end

-- Create a new reserve/automatic squad and register it in `squads`.
-- Used for per-factory auto-squads and the uncategorized reserve.
---@param fromFactory boolean? True for per-factory auto-squads.
---@return Squad
local function makeReserveSquad(fromFactory)
	local sq = {} ---@type Squad
	assignSquadTag(sq)
	sq.isReserve = true
	sq.fromFactory = fromFactory or false
	squads[#squads + 1] = sq
	return sq
end

-- Auto-create a reserve squad for a newly built/received factory.
---@param factoryId number
---@return Squad
local function createFactorySquad(factoryId)
	local sq = makeReserveSquad(true)
	factorySquad[factoryId] = sq
	log("Factory ", factoryId, " -> auto squad [", sq.index, "]")
	return sq
end

-------------------------------------------------------------------------------
-- Uncategorized reserves
--
-- Units with no factory origin — resurrected, gifted, Twitcher-spawned land in an uncategorized reserve. One reserve per domain would collect everything ever raised anywhere on the map into a single squad that spans it, which is useless to select or command, so they are clustered instead: a unit joins the same-domain reserve with the closest member within UNCAT_CLUSTER_RANGE, and seeds a fresh one when nothing is in range. They are seeded on demand and prune like any other squad, so a cluster that dies off or gets promoted to a manual squad just disappears.
-------------------------------------------------------------------------------

-- Max world-distance (elmos) from an existing reserve member for a new uncategorized unit to join that reserve instead of seeding its own.
local UNCAT_CLUSTER_RANGE = 850

-- Pick (or seed) the uncategorized reserve a unit with no factory origin belongs to.
---@param unitId number
---@param defId number
---@return Squad
local function getUncategorizedReserve(unitId, defId)
	local domain = getDomainForDef(defId)
	local ux, _, uz = spGetUnitPosition(unitId)

	-- The cylinder does the range test for us, and unitSquad is nil for everything we don't track (enemy, allied, non-combat), so the nearest same-domain reserve member in it is the reserve to join.
	if ux then
		local nearby = spGetUnitsInCylinder(ux, uz, UNCAT_CLUSTER_RANGE)
		local best, bestDistSq = nil, math.huge
		for i = 1, #nearby do
			local u = nearby[i]
			local sq = unitSquad[u]
			if sq and sq.uncatDomain == domain then
				local x, _, z = spGetUnitPosition(u)
				if x then
					local dx, dz = x - ux, z - uz
					local distSq = dx * dx + dz * dz
					if distSq < bestDistSq then
						best, bestDistSq = sq, distSq
					end
				end
			end
		end
		if best then
			return best
		end
	end

	local sq = makeReserveSquad(false)
	sq.uncatDomain = domain
	log("Seeded uncategorized-", domain, " reserve [", sq.index, "]")
	return sq
end

-- "This selection becomes one squad" — merges or splits factory squads depending on state.
--  - If the selection already exactly occupies one squad (no other factories reference it) -> no-op.
--  - Otherwise -> reassign all selected factories to a new shared squad.
--  - Units already built stay in their old squads
local function assignFactorySquad()
	local selected = spGetSelectedUnits()
	local factories = {} ---@type number[]
	for i = 1, #selected do
		local u = selected[i]
		local defId = getDefid(u)
		if defId and isFactory[defId] then
			factories[#factories + 1] = u
		end
	end
	if #factories == 0 or #factories ~= #selected then
		return
	end

	-- Detect the "already exactly one squad" case.
	local selectionSet = {}
	for i = 1, #factories do
		selectionSet[factories[i]] = true
	end
	if not factories[1] then
		return
	end
	local shared = factorySquad[factories[1]]
	local allShare = shared ~= nil
	for i = 2, #factories do
		if factorySquad[factories[i]] ~= shared then
			allShare = false
			break
		end
	end
	if allShare then
		local extra = false
		for fid, sq in pairs(factorySquad) do
			if sq == shared and not selectionSet[fid] then
				extra = true
				break
			end
		end
		if not extra then
			return
		end
	end

	-- Reassign all selected factories to a fresh shared squad.
	local newSquad = makeReserveSquad(true)
	for i = 1, #factories do
		factorySquad[factories[i]] = newSquad
	end

	pruneEmptySquads()

	log("Factory squad [", newSquad.index, "] assigned to ", #factories, " factory(s)")
end

local playerInputSinceLastResquad = false
local function createSquadFromSelection(unitThatMustBeInSelection)
	local selected = spGetSelectedUnits()
	if #selected == 0 then
		return
	end

	local requiredUnitPresent = false
	if unitThatMustBeInSelection then
		for i = 1, #selected do
			if selected[i] == unitThatMustBeInSelection then
				requiredUnitPresent = true
			end
		end
		if not requiredUnitPresent then
			return
		end
	end

	local existing = selectionIsExistingSquad(selected)
	if existing and not existing.isReserve then
		pushToMru(existing)
		return
	end

	-- `existing` being nil here means the selection spans more than one squad (or partial squads).
	-- If the player's last widget squad-select targeted the reserve squad, and the config.mergeIntoReserves allows it, then merge the rest of the selection INTO that reserve. -- Otherwise extract the reserve into a manual squad is the intended action.
	-- Manual selections that happen to include a reserve don't trigger merges.
	local targetReserve = lastSquadSelect and lastSquadSelect.squad
	if not existing and targetReserve and targetReserve.isReserve and config.mergeIntoReserves then
		local selectedSet = {}
		for i = 1, #selected do
			selectedSet[selected[i]] = true
		end
		if squadFullySelected(targetReserve, selectedSet) then
			local sq = targetReserve
			local moved = 0
			for i = 1, #selected do
				local u = selected[i]
				local defId = getDefid(u)
				local from = unitSquad[u]
				if defId and isCombat[defId] and from ~= sq and not (from and from.isLocked) then
					removeFromSquad(u)
					addToSquad(u, sq)
					moved = moved + 1
				end
			end
			pruneEmptySquads()
			playerInputSinceLastResquad = false
			notifySquadChange("rebuild", nil, nil)
			recountSquadSelection()
			pushToMru(sq)

			local units = {}
			for i = 1, #sq do
				units[i] = sq[i]
			end
			spSelectUnitArray(units)

			log("Merged ", moved, " unit(s) -> reserve squad [", sq.index or "?", "]")
			return
		end
	end

	local newSquad = {} ---@type Squad
	local lockedSkipped = 0
	for i = 1, #selected do
		local u = selected[i]
		local defId = getDefid(u)
		if defId and isCombat[defId] then
			local from = unitSquad[u]
			if from and from.isLocked then
				lockedSkipped = lockedSkipped + 1
			else
				removeFromSquad(u)
				addToSquad(u, newSquad)
				playerInputSinceLastResquad = false
			end
		end
	end

	if #newSquad == 0 then
		if lockedSkipped > 0 then
			log("No squad created: all ", lockedSkipped, " selected unit(s) belong to locked squads")
		end
		return
	end

	registerNewSquad(newSquad)
	playerInputSinceLastResquad = false

	if lockedSkipped > 0 then
		log("New squad [", newSquad.index, "]: ", #newSquad, " units (", lockedSkipped, " locked unit(s) left alone)")
	else
		log("New squad [", newSquad.index, "]: ", #newSquad, " units")
	end
end

-- Create a new manual squad from an explicit list of unit IDs, ignoring untracked ones.
-- Members of locked squads are skipped unless includeLocked says otherwise.
---@param unitIds number[]
---@param includeLocked boolean? Also take units out of locked squads.
---@return Squad?
local function createSquadFromUnitList(unitIds, includeLocked)
	if not unitIds or #unitIds == 0 then
		return nil
	end

	local newSquad = {} ---@type Squad
	for i = 1, #unitIds do
		local u = unitIds[i]
		local defId = getDefid(u)
		local from = unitSquad[u]
		if defId and isCombat[defId] and from and (includeLocked or not from.isLocked) then
			removeFromSquad(u)
			addToSquad(u, newSquad)
		end
	end

	if #newSquad == 0 then
		return nil
	end

	registerNewSquad(newSquad)

	log("New squad from unit list [", newSquad.index, "]: ", #newSquad, " units")
	return newSquad
end

-------------------------------------------------------------------------------
-- Finding closest unit
--
-- getMouseWorldPos (shared util) gives the cursor's world position; we then iterate tracked units to find the one nearest to it.
-------------------------------------------------------------------------------

-- Cylinder radius (elmos) for perf heuristic.
local SEARCH_RADIUS = 850

-- Squad-kind gate: "manual" keeps player-created squads, "reserve" (named "automatic" in the options) keeps per-factory + uncategorized reserves, "locked" keeps locked squads, "all" keeps every squad whatever its kind, nil keeps everything except locked squads.
---@param sq Squad
---@param squadKind SquadKind?
---@return boolean
local function squadMatchesKind(sq, squadKind)
	if squadKind == "all" then
		return true
	end
	if squadKind == "locked" then
		return sq.isLocked == true
	end
	if sq.isLocked then
		return false
	end
	if not squadKind then
		return true
	end
	if squadKind == "reserve" then
		return sq.isReserve == true
	end
	return not sq.isReserve
end

-- Full scan over every tracked unit. Fallback when the cylinder finds nothing.
local function findClosestSquadFullScan(filterDefs, groupSet, exclude, wx, wz, domainFilter, maxDistSq, squadKind)
	local bestUnit = nil
	local bestDistSq = maxDistSq or math.huge

	for _, squad in ipairs(squads) do
		local squadOk = squadMatchesKind(squad, squadKind)
		if squadOk and domainFilter then
			for j = 1, #squad do
				local did = defidOf[squad[j]]
				local d = did and unitDomain[did]
				if d and not domainFilter[d] then
					squadOk = false
					break
				end
			end
		end
		if squadOk then
			for j = 1, #squad do
				local u = squad[j]
				if not (exclude and exclude[u]) and not (groupSet and not groupSet[u]) then
					if not filterDefs or (defidOf[u] and filterDefs[defidOf[u]]) then
						local x, _, z = spGetUnitPosition(u)
						if x then
							local dx = x - wx
							local dz = z - wz
							local distSq = dx * dx + dz * dz
							if distSq < bestDistSq then
								bestDistSq = distSq
								bestUnit = u
							end
						end
					end
				end
			end
		end
	end

	return bestUnit and unitSquad[bestUnit] or nil, bestUnit
end

-- Returns the squad containing the unit closest to (wx, wz), or nil if none.
-- Optional filterDefs (defID set), groupSet (unitID set), and exclude (unitID set) narrow the search. A unit is a candidate only if it passes all three filters.
-- domainFilter (set of allowed domain strings) rejects entire squads whose units include any domain not in the set — so e.g. a pure-land filter skips mixed land+air squads, not just their air units.
--
-- A cylinder around the cursor pre-filters the candidates.
---@param filterDefs table<number, boolean>? defID set; a unit qualifies only if its defID is present.
---@param groupSet table<number, boolean>? unitID set; a unit qualifies only if it is a member.
---@param exclude table<number, boolean>? unitID set to skip (e.g. already-selected units when cycling).
---@param wx number Cursor world x.
---@param wz number Cursor world z.
---@param domainFilter table<Domain, boolean>? Allowed domains; rejects entire squads containing any other domain.
---@param maxDistSq number? Squared world-distance cap; nil falls back to SEARCH_RADIUS then a full scan.
---@param squadKind SquadKind? Restrict to manual or reserve squads; nil considers both.
---@return Squad? squad, number? closestUnit
local function findClosestSquad(filterDefs, groupSet, exclude, wx, wz, domainFilter, maxDistSq, squadKind)
	local radius = maxDistSq and math.sqrt(maxDistSq) or SEARCH_RADIUS
	local candidates = spGetUnitsInCylinder(wx, wz, radius)

	local bestUnit = nil
	local bestDistSq = maxDistSq or math.huge
	local domainOk = {} ---@type table<Squad, boolean> memo: squad table -> bool

	for i = 1, #candidates do
		local u = candidates[i]
		local squad = unitSquad[u] -- nil for untracked units (enemy/allied/non-combat)
		if
			squad
			and squadMatchesKind(squad, squadKind)
			and not (exclude and exclude[u])
			and not (groupSet and not groupSet[u])
		then
			if not filterDefs or (defidOf[u] and filterDefs[defidOf[u]]) then
				-- domainFilter is squad-level: check the whole squad, not just its in-cylinder units. Memoized so each squad is inspected once.
				local squadOk = true
				if domainFilter then
					local cached = domainOk[squad]
					if cached ~= nil then
						squadOk = cached
					else
						for j = 1, #squad do
							local did = defidOf[squad[j]]
							local d = did and unitDomain[did]
							if d and not domainFilter[d] then
								squadOk = false
								break
							end
						end
						domainOk[squad] = squadOk
					end
				end
				if squadOk then
					local x, _, z = spGetUnitPosition(u)
					if x then
						local dx = x - wx
						local dz = z - wz
						local distSq = dx * dx + dz * dz
						if distSq < bestDistSq then
							bestDistSq = distSq
							bestUnit = u
						end
					end
				end
			end
		end
	end

	-- Unbounded miss: a qualifying squad, if any, is farther than SEARCH_RADIUS.
	if not bestUnit and not maxDistSq then
		return findClosestSquadFullScan(filterDefs, groupSet, exclude, wx, wz, domainFilter, maxDistSq, squadKind)
	end

	return bestUnit and unitSquad[bestUnit] or nil, bestUnit
end

-- Squad-kind filter for the right-click-move pick. Reserves are left alone unless the player opted into commanding them.
---@return SquadKind?
local function rightClickMoveSquadKind()
	if config.rightClickMoveControlsReserves then
		return nil
	end
	return "manual"
end

-- True when this right-click already means something to the engine (resurrect wreck for example).
---@return boolean
local function rightClickWouldIssueOrder()
	local _, activeCmdID = spGetActiveCommand()
	if activeCmdID then
		return true
	end
	if spGetSelectedUnits()[1] == nil then
		return false
	end
	local _, defaultCmdID = spGetDefaultCommand()
	return defaultCmdID ~= nil and defaultCmdID ~= CMD.MOVE
end

-- Hand back a right-click the squad-move gesture consumed but did not use (alt + right click without drag to move into formation)
local function giveBackRightClickMove()
	if spGetSelectedUnits()[1] == nil then
		return
	end
	local wx, wz = getMouseWorldPos()
	if not wx then
		return
	end
	local alt, ctrl, meta, shift = spGetModKeyState()
	local opts = CMD.OPT_RIGHT
		+ (alt and CMD.OPT_ALT or 0)
		+ (ctrl and CMD.OPT_CTRL or 0)
		+ (meta and CMD.OPT_META or 0)
		+ (shift and CMD.OPT_SHIFT or 0) ---@type integer
	spGiveOrder(CMD.MOVE, { wx, spGetGroundHeight(wx, wz) or 0, wz }, opts)
end

-------------------------------------------------------------------------------
-- Selection analysis
-------------------------------------------------------------------------------

---@class SelectionInfo Summary of the current selection used by squad-select actions.
---@field selectedSet table<number, boolean> unitID -> true, for O(1) membership tests.
---@field selectedTypeSet table<number, boolean> defIDs present in the selection (tracked squad units only). Filters squads by unit type, e.g. "select all Grunts in the closest squad".
---@field selectedDomainSet table<Domain, boolean> domains ("land"/"air"/"naval") in the selection. Used by append_domain to constrain append to compatible squads.
---@field hasTrackedUnits boolean True when at least one selected unit is a tracked squad unit with a known type; otherwise callers fall back to type-agnostic behavior.

-- Inspect the current selection and return a summary used by squad-select actions.
---@return SelectionInfo
local function analyzeSelection()
	local selected = spGetSelectedUnits()
	local selectedSet = {}
	local selectedTypeSet = {}
	local selectedDomainSet = {}
	local hasTrackedUnits = false

	for i = 1, #selected do
		local u = selected[i]
		selectedSet[u] = true
		if unitSquad[u] then
			local defId = defidOf[u]
			if defId then
				selectedTypeSet[defId] = true
				local d = unitDomain[defId]
				if d then
					selectedDomainSet[d] = true
				end
				hasTrackedUnits = true
			end
		end
	end

	return {
		selectedSet = selectedSet,
		selectedTypeSet = selectedTypeSet,
		selectedDomainSet = selectedDomainSet,
		hasTrackedUnits = hasTrackedUnits,
	}
end

-- Group the selected units by the squad that owns them — the "which squads is this selection touching" half shared by squad_expand, squad_flip and squad_lock.
-- Units in no squad (constructors, buildings, anything untracked) are skipped, so a squadCount of 0 means the selection holds nothing squad-related and callers fall back to their cursor-based behavior.
--
-- Each squad maps to the list of ITS OWN units that are selected, which is what lets a caller tell a fully-selected squad from a partially-selected one (#list == #squad) and act on just the selected part.
---@param selected number[]? Unit list; defaults to the current selection.
---@return table<Squad, number[]> selectedBySquad, integer squadCount, boolean anyLocked
local function squadsOfSelection(selected)
	selected = selected or spGetSelectedUnits()

	local selectedBySquad = {} ---@type table<Squad, number[]>
	local squadCount = 0
	local anyLocked = false

	for i = 1, #selected do
		local u = selected[i]
		local sq = unitSquad[u]
		if sq then
			local members = selectedBySquad[sq]
			if not members then
				members = {}
				selectedBySquad[sq] = members
				squadCount = squadCount + 1
				if sq.isLocked then
					anyLocked = true
				end
			end
			members[#members + 1] = u
		end
	end

	return selectedBySquad, squadCount, anyLocked
end

-------------------------------------------------------------------------------
-- Selection primitives
--
-- All six selection actions share one core, doSquadSelect. The per-action wrappers only differ in which opts they pass:
--
--   whole-squad / filtered / group    -> steps={1}, cycleWhenFull=true
--   portion / portion-filtered /group -> steps=<parsed>, cycleWhenFull=false
--
-- Filtering by unit type and by control group is expressed uniformly via the filterDefs / groupSet options.
-------------------------------------------------------------------------------

-- Build a squad's pool(s): units matching the optional filters.
-- Returns (pool, stepPool). stepPool is the filter-only pool used for step progression
-- Pool is stepPool additionally capped to units within maxDistanceSq of (wx, wz).
-- When maxDistanceSq is nil the two are the same array.
---@param squad Squad
---@param filterDefs table<number, boolean>? defID set narrowing the pool to matching unit types.
---@param groupSet table<number, boolean>? unitID set narrowing the pool to control-group members.
---@param maxDistanceSq number? Squared world-distance cap from (wx, wz); nil -> pool == stepPool.
---@param wx number Cursor world x.
---@param wz number Cursor world z.
---@return number[] pool, number[] stepPool
local function buildPools(squad, filterDefs, groupSet, maxDistanceSq, wx, wz)
	local stepPool = {} ---@type number[]
	local pool = maxDistanceSq and {} or stepPool ---@type number[]
	for j = 1, #squad do
		local u = squad[j]
		if (not groupSet or groupSet[u]) and (not filterDefs or (defidOf[u] and filterDefs[defidOf[u]])) then
			stepPool[#stepPool + 1] = u
			if maxDistanceSq then
				local ux, _, uz = spGetUnitPosition(u)
				if ux then
					local dx = ux - wx
					local dz = uz - wz
					if dx * dx + dz * dz <= maxDistanceSq then
						pool[#pool + 1] = u
					end
				end
			end
		end
	end
	return pool, stepPool
end

-- Determine the defID set for filtered actions. Uses the selection's types if any tracked units are selected; otherwise falls back to the closest unit's type. Returns nil when nothing suitable is found (caller bails).
---@param sel SelectionInfo
---@param wx number
---@param wz number
---@param squadKind SquadKind? Restrict the closest-unit peek to this squad kind.
---@return table<number, boolean>? filterDefs
local function resolveFilterDefs(sel, wx, wz, squadKind)
	if sel.hasTrackedUnits then
		return sel.selectedTypeSet
	end
	local _, closest = findClosestSquad(nil, nil, nil, wx, wz, nil, nil, squadKind)
	if not closest then
		return nil
	end
	local defId = defidOf[closest]
	if not defId then
		return nil
	end
	return {
		[defId] = true,
	}
end

-- Retarget variant: only in replace mode, always use the closest squad unit's type.
---@param sel SelectionInfo
---@param wx number
---@param wz number
---@param squadKind SquadKind? Restrict the closest-unit peek to this squad kind.
---@return table<number, boolean>? filterDefs
local function resolveRetargetFilterDefs(sel, wx, wz, squadKind)
	local _, closest = findClosestSquad(nil, nil, nil, wx, wz, nil, nil, squadKind)
	if not closest then
		return resolveFilterDefs(sel, wx, wz, squadKind)
	end
	local defId = defidOf[closest]
	if not defId then
		return resolveFilterDefs(sel, wx, wz, squadKind)
	end
	if sel.hasTrackedUnits and sel.selectedTypeSet[defId] then
		return sel.selectedTypeSet
	end
	return {
		[defId] = true,
	}
end

-- Build a set of unitIDs belonging to a control group.
-- Tries GetGroupUnits first, falls back to iterating tracked units. (I copied this from another widget, I'm not sure how necessary the fallback is)
---@param groupNum number
---@return table<number, boolean> groupSet
local function buildGroupSet(groupNum)
	local groupUnits = spGetGroupUnits(groupNum)

	local groupSet = {}
	if groupUnits and #groupUnits > 0 then
		for i = 1, #groupUnits do
			groupSet[groupUnits[i]] = true
		end
	else
		for _, squad in ipairs(squads) do
			for j = 1, #squad do
				local u = squad[j]
				if spGetUnitGroup(u) == groupNum then
					groupSet[u] = true
				end
			end
		end
	end
	return groupSet
end

-------------------------------------------------------------------------------
-- Unified squad selection core
-------------------------------------------------------------------------------

---@class SquadSelectOpts
---@field append boolean? Append to the current selection instead of replacing.
---@field steps number[]? Step values (nil -> {1}, the whole pool). 0<n≤1->fraction of pool but at least one unit, n>1->fixed count.
---@field filterDefs table<number, boolean>? defID set; narrows the pool to matching unit types.
---@field groupSet table<number, boolean>? unitID set; narrows the pool to control-group members.
---@field maxDistance number? Cap the pool to units within this world distance of the cursor.
---@field squadKind SquadKind? Only consider manual squads, reserve squads, or locked squads, or "all" for every squad regardless of kind; nil (default) considers manual and reserve.
---@field cycleWhenFull boolean? When the closest squad's pool is already fully selected, re-pick a squad with those units excluded.
---@field useDomainFilter boolean? Restrict squad cycling to domains ("land"/"air"/"naval") present in the selection. Ignored when no tracked units are selected.
---@field isMousePress boolean? True for left-click-initiated selection, false for action/hotkey-initiated.

---@param opts SquadSelectOpts?
local function doSquadSelect(opts)
	opts = opts or {}

	local wx, wz = getMouseWorldPos()
	if not wx then
		return
	end

	local mx, my = spGetMouseState()

	-- External hook for companion widgets.
	-- Return false to veto selection.
	-- Return a table to shallow-override opts for this call.
	if beforeSquadSelectCallback then
		local ok, hookResult = pcall(beforeSquadSelectCallback, {
			opts = opts,
			mx = mx,
			my = my,
			wx = wx,
			wz = wz,
			selected = spGetSelectedUnits(),
		})
		if not ok then
			log("beforeSquadSelect callback error: ", hookResult)
		elseif hookResult == false then
			return
		elseif type(hookResult) == "table" then
			for k, v in pairs(hookResult) do
				opts[k] = v
			end
		end
	end

	local steps = opts.steps or { 1 }
	if #steps == 0 then
		return
	end

	-- Selection "kind" identifies the logical selection type so the same-mode double-tap gestures only fire on a same-type repeat: e.g. a squadSelect followed by a squadSelectFiltered must not trigger viewselection.
	local kind = (opts.groupSet and "group") or (opts.filterDefs and "filtered") or "plain"
	if not (#steps == 1 and steps[1] == 1) then
		kind = kind .. ":portion"
	end
	-- Squad-kind restriction is part of the identity too
	if opts.squadKind then
		kind = kind .. ":" .. opts.squadKind
	end

	-- Compute the double-tap window match against the previous tap, then snapshot its append flag and kind before we overwrite lastSquadSelect below.
	local inDoubleTapWindow = false
	local prevAppend = false ---@type boolean?
	local prevKind = nil
	if lastSquadSelect and config.viewselectionDoubleTapMs > 0 then
		local dtMs = spDiffTimers(spGetTimer(), lastSquadSelect.t, true)
		local dx = mx - lastSquadSelect.x
		local dy = my - lastSquadSelect.y
		local px = config.viewselectionDoubleTapPx
		inDoubleTapWindow = dtMs < config.viewselectionDoubleTapMs and (dx * dx + dy * dy) < (px * px)
		prevAppend = lastSquadSelect.append
		prevKind = lastSquadSelect.kind
	end

	-- Arm now (not at the end) so subsequent taps detect this one even when the selection ends up a no-op.
	-- `squad` is filled in below once the final target is known; staying nil on no-ops is the correct signal for createSquadFromSelection's reserve-merge gate (no widget selection happened).
	lastSquadSelect = {
		t = spGetTimer(),
		x = mx,
		y = my,
		append = opts.append,
		kind = kind,
		squad = nil,
	}

	-- Single-step same-mode double-tap dispatch. Replace->replace fires viewselection. Append->append flips the domain filter
	if inDoubleTapWindow and prevAppend == opts.append and prevKind == kind then
		if opts.append then
			opts.useDomainFilter = not opts.useDomainFilter
		else
			if #steps == 1 then
				spSendCommands("viewselection")
				lastSquadSelect = nil
				return
			end
		end
	end

	local sel = analyzeSelection()
	local filterDefs = opts.filterDefs
	local groupSet = opts.groupSet
	local maxDistanceSq = opts.maxDistance and opts.maxDistance * opts.maxDistance or nil
	local domainFilter = opts.useDomainFilter and sel.hasTrackedUnits and sel.selectedDomainSet or nil

	local targetSquad = findClosestSquad(filterDefs, groupSet, nil, wx, wz, domainFilter, nil, opts.squadKind)
	if not targetSquad then
		return
	end
	local pool, stepPool = buildPools(targetSquad, filterDefs, groupSet, maxDistanceSq, wx, wz)

	if #stepPool == 0 then
		return
	end

	-- Multi-step calls need currentInStepPool to advance through the step progression; single-step ones only need fullySelected, which is a pure function of pool size and selection.
	local currentInStepPool = 0
	if #steps > 1 then
		currentInStepPool = countSelectedIn(stepPool, sel.selectedSet)
	end
	local fullySelected = #pool > 0 and poolFullySelected(pool, sel.selectedSet)

	-- Double-tap viewselection (late): multi-step replace fires only when the player has already reached the last step (no progression left), so intermediate taps still advance through steps as normal.
	-- Same same-mode gating as the early check — only replace->replace triggers.
	-- TODO: should work even with distance filter?
	if
		inDoubleTapWindow
		and prevKind == kind
		and #steps > 1
		and not opts.append
		and not prevAppend
		and #pool > 0
		and currentInStepPool >= stepToCount(steps[#steps], #stepPool)
	then
		spSendCommands("viewselection")
		lastSquadSelect = nil
		return
	end

	if opts.cycleWhenFull and fullySelected then
		-- If cycling finds no other squad (e.g. the player previously appended their way through every squad so nothing is unselected), keep the original target so a replace tap still replaces with the closest squad instead of doing nothing.
		-- For append, the empty pickUnits result later short-circuits to a no-op.
		local cycledTarget =
			findClosestSquad(filterDefs, groupSet, sel.selectedSet, wx, wz, domainFilter, nil, opts.squadKind)
		if cycledTarget then
			targetSquad = cycledTarget
			pool, stepPool = buildPools(targetSquad, filterDefs, groupSet, maxDistanceSq, wx, wz)
			if #steps > 1 then
				currentInStepPool = countSelectedIn(stepPool, sel.selectedSet)
			end
		end
	end

	if #pool == 0 then
		return
	end

	local targetCount
	if #steps == 1 then
		targetCount = stepToCount(steps[1], #stepPool)
	else
		targetCount = resolveTargetCount(steps, #stepPool, currentInStepPool)
	end

	if targetCount < #pool then
		sortUnitsByDistance(pool, wx, wz)
	end
	local toSelect = pickUnits(pool, targetCount, sel.selectedSet, opts.append)
	if #toSelect == 0 then
		return
	end
	spSelectUnitArray(toSelect, opts.append)
	pushToMru(targetSquad)
	lastSquadSelect.squad = targetSquad

	log("Squad select [", targetSquad.index or "?", "]: ", #toSelect, "/", #pool, opts.append and " +append" or "")
end

-------------------------------------------------------------------------------
-- Action handlers (thin wrappers over doSquadSelect)
-------------------------------------------------------------------------------

local function squadSelect(_, _, args)
	local append, useDomainFilter, _, squadKind = parseSelectArgs(args) -- steps/maxDistance intentionally ignored: whole-squad action
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		squadKind = squadKind,
		cycleWhenFull = append or config.cyclingToNextSquad,
	})
	return true
end

local function squadCreate()
	assignFactorySquad()
	createSquadFromSelection()
	return true
end

local function squadCycleRecent()
	if #mru == 0 then
		spEcho("[Squad] MRU is empty")
		return true
	end
	local currentSquad = selectionIsExistingSquad(spGetSelectedUnits())
	local currentIndex = 0
	for k = 1, #mru do
		if mru[k] == currentSquad then
			currentIndex = k
			break
		end
	end
	recallMru((currentIndex % #mru) + 1)
	return true
end

local function squadCycleIdle()
	if #squads == 0 then
		return true
	end

	local currentSquad = selectionIsExistingSquad(spGetSelectedUnits())
	local startIndex = 0
	if currentSquad then
		for i = 1, #squads do
			if squads[i] == currentSquad then
				startIndex = i
				break
			end
		end
	end

	local n = #squads
	for offset = 1, n do
		local sq = squads[((startIndex - 1 + offset) % n) + 1]
		local size = #sq
		if size > 0 and squadIdleState[sq] and not sq.isLocked then
			local units = {}
			for j = 1, size do
				units[j] = sq[j]
			end
			spSelectUnitArray(units)
			spSendCommands("viewselection")
			pushToMru(sq)
			log("Idle squad [", sq.index or "?", "]")
			return true
		end
	end

	spEcho("[Squad] No idle squads found")
	return true
end

local function squadSelectFiltered(_, _, args)
	local wx, wz = getMouseWorldPos()
	if not wx then
		return true
	end
	local append, useDomainFilter, retarget, squadKind = parseSelectArgs(args) -- steps/maxDistance intentionally ignored: whole-squad action
	local sel = analyzeSelection()
	local filterDefs = (retarget and not append) and resolveRetargetFilterDefs(sel, wx, wz, squadKind)
		or resolveFilterDefs(sel, wx, wz, squadKind)
	if not filterDefs then
		return true
	end
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		filterDefs = filterDefs,
		squadKind = squadKind,
		cycleWhenFull = append or config.cyclingToNextSquad,
	})
	return true
end

local function squadSelectGroup(_, _, args)
	if not args or not args[1] then
		return true
	end
	-- The group number may follow the keywords (squad_select_group append_domain 1), so each variant gets its own action prefix in the keybind catalog.
	local groupNum
	for i = 1, #args do
		local n = tonumber(args[i])
		if n then
			groupNum = n
			break
		end
	end
	if not groupNum then
		return true
	end
	-- steps/maxDistance intentionally ignored, which also swallows the group number.
	local append, useDomainFilter, _, squadKind = parseSelectArgs(args)
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		groupSet = buildGroupSet(groupNum),
		squadKind = squadKind,
		cycleWhenFull = append or config.cyclingToNextSquad,
	})
	return true
end

local function squadSelectPortion(_, _, args)
	local append, useDomainFilter, _, squadKind, steps, maxDistance = parseSelectArgs(args)
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		steps = steps,
		maxDistance = maxDistance,
		squadKind = squadKind,
		cycleWhenFull = append,
	})
	return true
end

local function squadSelectPortionFiltered(_, _, args)
	local append, useDomainFilter, retarget, squadKind, steps, maxDistance = parseSelectArgs(args)
	local wx, wz = getMouseWorldPos()
	if not wx then
		return true
	end
	local sel = analyzeSelection()
	local filterDefs = (retarget and not append) and resolveRetargetFilterDefs(sel, wx, wz, squadKind)
		or resolveFilterDefs(sel, wx, wz, squadKind)
	if not filterDefs then
		return true
	end
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		steps = steps,
		filterDefs = filterDefs,
		maxDistance = maxDistance,
		squadKind = squadKind,
		cycleWhenFull = append,
	})
	return true
end

local function squadSelectPortionGroup(_, _, args)
	if not args or not args[1] then
		return true
	end
	local groupNum = tonumber(args[1])
	if not groupNum then
		return true
	end
	local remaining = {}
	for i = 2, #args do
		remaining[#remaining + 1] = args[i]
	end
	local append, useDomainFilter, _, squadKind, steps, maxDistance = parseSelectArgs(remaining)
	doSquadSelect({
		append = append,
		useDomainFilter = useDomainFilter,
		steps = steps,
		groupSet = buildGroupSet(groupNum),
		maxDistance = maxDistance,
		squadKind = squadKind,
		cycleWhenFull = append,
	})
	return true
end

-- Shared core for squad_limit / squad_limit_flip. Picks the target squad (owner of the tracked-selected unit closest to the cursor) and shapes the existing selection against that one squad, dropping everything else.
--   do_flip == false -> limit/narrow: result = selection ∩ target_squad.
--   do_flip == true  -> limit AND flip: result = target_squad \ selection (the target squad's other units). A fully-selected squad flips to empty.
--   No tracked units selected -> fall back to plain closest-squad-select.
local function limitOrFlip(doFlip)
	local wx, wz = getMouseWorldPos()
	if not wx or not wz then
		return true
	end

	local sel = analyzeSelection()
	if not sel.hasTrackedUnits then
		doSquadSelect({
			cycleWhenFull = config.cyclingToNextSquad,
		})
		return true
	end

	local targetSquad
	local closestD2 = math.huge
	for u in pairs(sel.selectedSet) do
		local sq = unitSquad[u]
		if sq then
			local x, _, z = spGetUnitPosition(u)
			if x and z then
				local dx, dz = x - wx, z - wz
				local d2 = dx * dx + dz * dz
				if d2 < closestD2 then
					closestD2 = d2
					targetSquad = sq
				end
			end
		end
	end

	if not targetSquad then
		return true
	end

	local result = {}
	for i = 1, #targetSquad do
		local u = targetSquad[i]
		local selected = sel.selectedSet[u]
		if (doFlip and not selected) or (not doFlip and selected) then
			result[#result + 1] = u
		end
	end

	spSelectUnitArray(result)
	pushToMru(targetSquad)
	log(doFlip and "Flip" or "Limit", " squad [", targetSquad.index or "?", "]: ", #result, "/", #targetSquad)
	return true
end

local function squadLimitFlip()
	return limitOrFlip(true)
end

local function squadLimit()
	return limitOrFlip(false)
end

-- Always flips, across every squad that has a selected unit: each such squad's selected units are swapped for its unselected ones. Cursor-independent.
local function squadFlip()
	local selected = spGetSelectedUnits()
	local selectedBySquad, squadCount = squadsOfSelection(selected)
	if squadCount == 0 then
		doSquadSelect({
			cycleWhenFull = config.cyclingToNextSquad,
		})
		return true
	end

	local selectedSet = {}
	for i = 1, #selected do
		selectedSet[selected[i]] = true
	end

	local result = {}
	for sq in pairs(selectedBySquad) do
		for i = 1, #sq do
			local u = sq[i]
			if not selectedSet[u] then
				result[#result + 1] = u
			end
		end
		pushToMru(sq)
	end

	spSelectUnitArray(result)
	log("Flip ", squadCount, " squad(s): ", #result, " units")
	return true
end

-- Select every squad fully the selection touches. The counterpart to squad_limit, which narrows a selection down to one squad instead.
-- The result is those squads and nothing else: units that belong to no squad (constructors and the like) are dropped.
local function squadExpand()
	local selectedBySquad, squadCount = squadsOfSelection()

	-- Squads are disjoint, so concatenating them needs no duplicate check.
	local result = {}
	for sq in pairs(selectedBySquad) do
		for i = 1, #sq do
			result[#result + 1] = sq[i]
		end
		pushToMru(sq)
	end

	spSelectUnitArray(result)
	log("Expand ", squadCount, " squad(s): ", #result, " units")
	return true
end

-------------------------------------------------------------------------------
-- Locked squads
--
-- A locked squad is for example early-warning scouts on random patrol. Every path that finds a squad goes through squadMatchesKind, which only yields locked squads to callers that ask for the "locked" or "all" squad kind.
-------------------------------------------------------------------------------

---@param sq Squad
---@param locked boolean
local function setSquadLocked(sq, locked)
	if (sq.isLocked == true) == locked then
		return
	end
	sq.isLocked = locked or nil
	squadLockFlash[sq] = 1
	if locked then
		for i = #mru, 1, -1 do
			if mru[i] == sq then
				table.remove(mru, i)
			end
		end
		if highlightLatchedSquad == sq then
			highlightLatchedSquad = nil
		end
	else
		pushToMru(sq)
	end
	log(locked and "Locked" or "Unlocked", " squad [", sq.index or "?", "]")
end

-- Lock or unlock the selected units. The action works on units, not on the squads that happen to own them: every selected unit is gathered into ONE new squad, which then takes the lock state.
-- mode: nil/"toggle" (default; unlocks when the selection touches any locked squad, otherwise locks) | "lock" | "unlock".
local function squadLock(_, _, args)
	local mode = args and args[1]

	local selected = spGetSelectedUnits()
	local selectedBySquad, squadCount, anyLocked = squadsOfSelection(selected)

	if squadCount == 0 then
		if mode == "lock" or mode == "unlock" then
			return true
		end
		-- Nothing tracked selected: fetch the closest locked squad instead.
		doSquadSelect({
			squadKind = "locked",
			cycleWhenFull = config.cyclingToNextSquad,
		})
		return true
	end

	local unlock
	if mode == "lock" then
		unlock = false
	elseif mode == "unlock" then
		unlock = true
	else
		unlock = anyLocked
	end

	-- Nothing to merge so just change the locked state
	if squadCount == 1 then
		local sq, members = next(selectedBySquad)
		if #members == #sq and not sq.isReserve then
			setSquadLocked(sq, not unlock)
			return true
		end
	end

	local units = {}
	for _, members in pairs(selectedBySquad) do
		for i = 1, #members do
			units[#units + 1] = members[i]
		end
	end

	local sq = createSquadFromUnitList(units, true)
	if not sq then
		return true
	end
	if unlock then
		squadLockFlash[sq] = 1
	else
		setSquadLocked(sq, true)
	end

	log(
		unlock and "Unlocked " or "Locked ",
		#units,
		" unit(s) from ",
		squadCount,
		" squad(s) -> squad [",
		sq.index or "?",
		"]"
	)
	return true
end

-------------------------------------------------------------------------------
-- Config write helper
--
-- setOptionValue(key, value) is the config-write entry point, shared by the squad_setting console action and the WG['squadselection'] set<Key> API.
-------------------------------------------------------------------------------

local function setOptionValue(key, value)
	config[key] = value
end
local function getOptionValue(key)
	return config[key]
end

-- Write every setting a preset owns, then record which preset is active.
---@param name string one of PRESET_NAMES
---@return boolean applied
local function applyPreset(name)
	local preset = PRESETS[name]
	if not preset then
		return false
	end
	for key, value in pairs(preset) do
		setOptionValue(key, value)
	end
	config.preset = name
	return true
end

-- Forward declaration
---@type fun(saved: SavedSquad[]?): number
local rebuildTracking

-------------------------------------------------------------------------------
-- Settings action — toggle/set config values from chat
-- Usage:
--   /squad_setting toggle rightClickSquadCreate
--   /squad_setting toggle ctrlRightClickCreatesSquad
--   /squad_setting toggle cyclingToNextSquad
--   /squad_setting set visualizationMode convexHull
--   /squad_setting set visualizationMode none
--   /squad_setting get cyclingToNextSquad
--   /squad_setting preset squad
--   /squad_setting reload
-------------------------------------------------------------------------------

local function squadSetting(_, _, args)
	if not args or not args[1] then
		spEcho("[Squad] Usage: squad_setting toggle|set|add|remove|get|preset|reload <key> [value]")
		return
	end
	local action = args[1]

	if action == "preset" then
		if not args[2] then
			spEcho(
				"[Squad] preset = "
					.. tostring(config.preset)
					.. " (available: "
					.. table.concat(PRESET_NAMES, ", ")
					.. ")"
			)
			return
		end
		if not applyPreset(args[2]) then
			spEcho(
				"[Squad] Unknown preset: "
					.. tostring(args[2])
					.. " (available: "
					.. table.concat(PRESET_NAMES, ", ")
					.. ")"
			)
			return
		end
		spEcho("[Squad] preset = " .. config.preset)
		return
	end

	if action == "reload" then
		for k, v in pairs(configDefaults) do
			setOptionValue(k, v)
		end
		applyPreset(config.preset)
		rebuildTracking()
		spEcho("[Squad] Config reset to defaults from squad-selection.lua (preset: " .. tostring(config.preset) .. ")")
		return
	end

	local key = args[2]
	if not key or config[key] == nil then
		spEcho("[Squad] Unknown config key: " .. tostring(key))
		return
	end
	if key == "preset" and action ~= "get" then
		spEcho("[Squad] Use: squad_setting preset <" .. table.concat(PRESET_NAMES, "|") .. ">")
		return
	end

	local function formatValue(v)
		if type(v) == "table" then
			return "[" .. table.concat(v, ", ") .. "]"
		end
		return tostring(v)
	end

	if action == "add" then
		if key ~= "excludedUnitTypes" then
			spEcho("[Squad] 'add' only applies to excludedUnitTypes")
			return
		end
		if not args[3] then
			spEcho("[Squad] Usage: squad_setting add excludedUnitTypes <name> [name ...]")
			return
		end
		local existing = {}
		local parts = {}
		for entry in config.excludedUnitTypes:gmatch("[^,]+") do
			local name = entry:match("^%s*(.-)%s*$")
			existing[name] = true
			parts[#parts + 1] = name
		end
		for i = 3, #args do
			local name = args[i]
			if not existing[name] then
				parts[#parts + 1] = name
				existing[name] = true
			end
		end
		setOptionValue(key, table.concat(parts, ","))
		rebuildTracking()
		spEcho('[Squad] excludedUnitTypes = "' .. config[key] .. '" (applied)')
		return
	elseif action == "remove" then
		if key ~= "excludedUnitTypes" then
			spEcho("[Squad] 'remove' only applies to excludedUnitTypes")
			return
		end
		if not args[3] then
			spEcho("[Squad] Usage: squad_setting remove excludedUnitTypes <name> [name ...]")
			return
		end
		local toRemove = {}
		for i = 3, #args do
			toRemove[args[i]] = true
		end
		local parts = {}
		for entry in config.excludedUnitTypes:gmatch("[^,]+") do
			local trimmed = entry:match("^%s*(.-)%s*$")
			if not toRemove[trimmed] then
				parts[#parts + 1] = trimmed
			end
		end
		setOptionValue(key, table.concat(parts, ","))
		rebuildTracking()
		spEcho('[Squad] excludedUnitTypes = "' .. config[key] .. '" (applied)')
		return
	elseif action == "toggle" then
		if type(config[key]) ~= "boolean" then
			spEcho("[Squad] Cannot toggle non-boolean key: " .. key)
			return
		end
		setOptionValue(key, not config[key])
		-- Eligibility toggles must re-classify and re-route all tracked units.
		if key == "excludeConstructors" or key == "excludeResurrectionUnits" or key == "excludeCombatEngineers" then
			rebuildTracking()
		end
		spEcho("[Squad] " .. key .. " = " .. tostring(config[key]))
	elseif action == "set" then
		-- excludedUnitTypes collects all remaining args joined with commas.
		if key == "excludedUnitTypes" then
			local parts = {}
			for i = 3, #args do
				parts[#parts + 1] = args[i]
			end
			setOptionValue(key, table.concat(parts, ","))
			rebuildTracking()
			spEcho('[Squad] excludedUnitTypes = "' .. config[key] .. '" (applied)')
			return
		end
		-- Table-typed keys collect all remaining args as a list of numbers plus
		-- distance_<N> and squad-kind tokens. Passing no values clears the list.
		if type(config[key]) == "table" then
			local list = {}
			for i = 3, #args do
				local tok = args[i]
				local n = tonumber(tok)
				if n then
					list[#list + 1] = n
				elseif
					tok:match("^distance_%d+%.?%d*$")
					or tok == "manual"
					or tok == "reserve"
					or tok == "automatic"
					or tok == "locked"
					or tok == "any"
					or tok == "all"
				then
					list[#list + 1] = tok
				end
			end
			setOptionValue(key, list)
			spEcho("[Squad] " .. key .. " = " .. formatValue(list))
			return
		end
		local value = args[3]
		if not value then
			spEcho("[Squad] Missing value for set")
			return
		end
		-- coerce to number or boolean if appropriate
		if value == "true" then
			value = true
		elseif value == "false" then
			value = false
		elseif tonumber(value) then
			value = tonumber(value)
		end
		setOptionValue(key, value)
		-- Eligibility toggles must re-classify and re-route all tracked units.
		if key == "excludeConstructors" or key == "excludeResurrectionUnits" or key == "excludeCombatEngineers" then
			rebuildTracking()
		end
		spEcho("[Squad] " .. key .. " = " .. tostring(config[key]))
	elseif action == "get" then
		spEcho("[Squad] " .. key .. " = " .. formatValue(config[key]))
	else
		spEcho("[Squad] Unknown action: " .. action .. " (use toggle, set, add, remove, get, or reload)")
	end
end

-------------------------------------------------------------------------------
-- Lifecycle
-------------------------------------------------------------------------------

-- Team color for unselected-squad hulls. Populated in widget:Initialize.
local teamColor = { 1, 1, 1 } ---@type number[]

---@class SavedSquad What it takes to recreate a squad. Units are saved with their defID, so a unitID that was reused since isn't taken for the old unit.
---@field index number
---@field isReserve boolean?
---@field fromFactory boolean?
---@field uncatDomain Domain?
---@field isLocked boolean?
---@field units table<number, number> unitID -> defID
---@field factories table<number, number> factoryUnitID -> defID, the factories that build into this squad

local savedSquads = nil ---@type SavedSquad[]? squads of this same game from before a LuaUI reload, restored by Initialize

---@return SavedSquad[]
local function snapshotSquads()
	local saved = {}
	local savedOf = {}
	for i = 1, #squads do
		local sq = squads[i]
		local units = {}
		for j = 1, #sq do
			units[sq[j]] = defidOf[sq[j]]
		end
		saved[i] = {
			index = sq.index,
			isReserve = sq.isReserve,
			fromFactory = sq.fromFactory,
			uncatDomain = sq.uncatDomain,
			isLocked = sq.isLocked,
			units = units,
			factories = {},
		}
		savedOf[sq] = saved[i]
	end
	for factoryId, sq in pairs(factorySquad) do
		if savedOf[sq] then
			savedOf[sq].factories[factoryId] = defidOf[factoryId]
		end
	end
	return saved
end

-- Rebuild all squad tracking: re-classify, put every unit back in the squad it had and route the others. Shared by widget:Initialize and everything that changes the exclusions, so that takes effect immediately.
---@param saved SavedSquad[]? Squads to restore; the current ones when omitted.
function rebuildTracking(saved)
	saved = saved or snapshotSquads()

	squads = {}
	factorySquad = {}
	unitSquad = {}
	unitSlot = {}
	squadIdleState = {}
	squadIdleBlend = {}
	squadHideIdleAirHull = {}
	mru = {}
	lastSquadSelect = nil
	idleScanIndex = 0
	nextSquadTag = 0

	classifyUnitdefs()

	local all = spGetTeamUnits(spGetLocalTeamID())
	local count = 0

	local owned = {} ---@type table<number, number|false> unitID -> defID
	for i = 1, #all do
		owned[all[i]] = getDefid(all[i])
	end
	for i = 1, #saved do
		local entry = saved[i]
		local sq = {
			isReserve = entry.isReserve,
			fromFactory = entry.fromFactory,
			uncatDomain = entry.uncatDomain,
			isLocked = entry.isLocked,
		} ---@type Squad
		assignSquadTag(sq, entry.index)
		for factoryId, defId in pairs(entry.factories) do
			if owned[factoryId] == defId and isFactory[defId] then
				factorySquad[factoryId] = sq
			end
		end
		for u, defId in pairs(entry.units) do
			if owned[u] == defId and isCombat[defId] then
				addToSquad(u, sq)
				count = count + 1
			end
		end
		if not isPrunable(sq) then
			squads[#squads + 1] = sq
		end
	end

	-- Factories first, so their auto-squads exist before we route anything.
	for i = 1, #all do
		local u = all[i]
		local defId = getDefid(u)
		if defId and isFactory[defId] and not factorySquad[u] then
			createFactorySquad(u)
		end
	end

	-- Combat units: we have no builder info here, so all that had no squad go to the uncategorized reserves, clustered by domain and position. Future builds route via UnitCreated.
	for i = 1, #all do
		local u = all[i]
		local defId = getDefid(u)
		if defId and isCombat[defId] and not unitSquad[u] then
			addToSquad(u, getUncategorizedReserve(u, defId))
			count = count + 1
		end
	end

	recountSquadSelection()
	notifySquadChange("rebuild", nil, nil)
	return count
end

function widget:Initialize()
	if spGetSpectatingState() or spIsReplay() then
		log("Spectating or replay mode detected, not initializing")
		widgetHandler:RemoveWidget()
		return
	end

	local tr, tg, tb = spGetTeamColor(spGetLocalTeamID())
	teamColor[1], teamColor[2], teamColor[3] = tr or 1, tg or 1, tb or 1

	local count = rebuildTracking(savedSquads)
	savedSquads = nil

	widgetHandler:AddAction("squad_create", squadCreate, nil, "pt")
	widgetHandler:AddAction("squad_select", squadSelect, nil, "pt")
	widgetHandler:AddAction("squad_select_filtered", squadSelectFiltered, nil, "pt")
	widgetHandler:AddAction("squad_select_group", squadSelectGroup, nil, "pt")
	widgetHandler:AddAction("squad_select_portion", squadSelectPortion, nil, "pt")
	widgetHandler:AddAction("squad_select_portion_filtered", squadSelectPortionFiltered, nil, "pt")
	widgetHandler:AddAction("squad_select_portion_group", squadSelectPortionGroup, nil, "pt")
	widgetHandler:AddAction("squad_limit_flip", squadLimitFlip, nil, "pt")
	widgetHandler:AddAction("squad_limit", squadLimit, nil, "pt")
	widgetHandler:AddAction("squad_flip", squadFlip, nil, "pt")
	widgetHandler:AddAction("squad_expand", squadExpand, nil, "pt")
	widgetHandler:AddAction("squad_setting", squadSetting, nil, "t")
	widgetHandler:AddAction("squad_cycle_recent", squadCycleRecent, nil, "pt")
	widgetHandler:AddAction("squad_cycle_idle", squadCycleIdle, nil, "pt")
	widgetHandler:AddAction("squad_lock", squadLock, nil, "pt")

	-- WG interface. Auto-generates
	-- get<Key>/set<Key> pairs for every exposed config key.
	local exposedSettings = {
		-- `preset` is deliberately absent.
		"leftClickSelectsSquad",
		"leftClickAlternativeSelection",
		"leftClickAlternativeArgs",
		"leftClickAppendFiltersDomain",
		"leftClickFilteredRetargets",
		"cyclingToNextSquad",
		"rightClickSquadCreate",
		"rightClickMovesSquad",
		"rightClickMoveControlsReserves",
		"ctrlRightClickCreatesSquad",
		"ctrlRightClickDragCreatesSquad",
		"viewselectionDoubleTapMs",
		"viewselectionDoubleTapPx",
		"mruSize",
		"excludedUnitTypes",
		"showReserveSquads",
		"showLockedSquads",
		"mergeIntoReserves",
		"visualizationMode",
		"squadColorMode",
		"squadCustomColorR",
		"squadCustomColorG",
		"squadCustomColorB",
		"excludeConstructors",
		"excludeResurrectionUnits",
		"excludeCombatEngineers",
	}
	WG["squadselection"] = {}
	for _, key in ipairs(exposedSettings) do
		local cap = key:sub(1, 1):upper() .. key:sub(2)
		WG["squadselection"]["get" .. cap] = function()
			return getOptionValue(key)
		end

		WG["squadselection"]["set" .. cap] = function(v)
			setOptionValue(key, v)
		end
	end

	-- Playstyle presets, driven by the settings panel.
	WG["squadselection"].getPreset = function()
		return config.preset
	end
	WG["squadselection"].applyPreset = function(name)
		return applyPreset(name)
	end

	-- Re-classify units. Called by gui_options.lua after writing any of the exclude* settings
	WG["squadselection"].rebuildTracking = function()
		rebuildTracking()
	end

	WG["squadselection"].setBeforeSquadSelectCallback = function(fn)
		if fn ~= nil and type(fn) ~= "function" then
			spEcho("[Squad] setBeforeSquadSelectCallback expects function or nil")
			return false
		end
		beforeSquadSelectCallback = fn
		return true
	end

	-- Read-only snapshot of all squad state for companion widgets.
	-- Each entry of `squads` is a Squad (see the ---@class Squad definition near the top): number keys are unitIDs, plus .index/.tagSeed/.isReserve/.isLocked/etc.
	WG["squadselection"].getSquadState = function()
		return {
			squads = squads,
			unitSquad = unitSquad,
			factorySquad = factorySquad,
			squadIdleState = squadIdleState,
			squadIdleBlend = squadIdleBlend,
			-- Visualization-facing state (read by unit_squad_selection_hull.lua).
			-- squadIdleBlend/squads/squadHideIdleAirHull are reassigned by rebuildTracking, so consumers must re-fetch on the "rebuild" event.
			squadSelCount = squadSelCount,
			squadHighlightBlend = squadHighlightBlend,
			squadControlBlend = squadControlBlend,
			squadHideIdleAirHull = squadHideIdleAirHull,
			squadLockFlash = squadLockFlash,
			teamColor = teamColor,
		}
	end

	-- Full config table for companion widgets (e.g. the hull visualization).
	WG["squadselection"].getConfig = function()
		return config
	end

	WG["squadselection"].addSquadChangeListener = function(fn)
		if type(fn) ~= "function" then
			return false
		end
		squadChangeListeners[#squadChangeListeners + 1] = fn
		pcall(fn, "rebuild", nil, nil)
		return true
	end

	WG["squadselection"].removeSquadChangeListener = function(fn)
		for i = #squadChangeListeners, 1, -1 do
			if squadChangeListeners[i] == fn then
				table.remove(squadChangeListeners, i)
				return true
			end
		end
		return false
	end

	-- Create a new manual squad from an explicit list of unit IDs.
	WG["squadselection"].createSquadFromUnits = function(unitIds)
		local newSquad = createSquadFromUnitList(unitIds)
		return newSquad and newSquad.index or nil
	end

	log("Initialized — ", count, " combat units in ", #squads, " squad(s)")
end

function widget:Update(dt)
	if pendingDragCreate then
		local mx, my, _, _, rmb = spGetMouseState()
		local _, ctrl = spGetModKeyState()
		if not (rmb and ctrl) then
			-- RMB released or Ctrl let go before dragging far enough: no create.
			pendingDragCreate = nil
		else
			local dx = mx - pendingDragCreate.x
			local dy = my - pendingDragCreate.y
			local threshold = spGetConfigInt("MouseDragFrontCommandThreshold", 30) or 30
			if dx * dx + dy * dy >= threshold * threshold then
				squadCreate()
				pendingDragCreate = nil
			end
		end
	end

	if pendingSquadMove then
		local mx, my, _, _, rmb = spGetMouseState()
		if pendingSquadMove.requiresDrag and not pendingSquadMove.dragged then
			local dx = mx - pendingSquadMove.x
			local dy = my - pendingSquadMove.y
			local threshold = spGetConfigInt("MouseDragFrontCommandThreshold", 30) or 30
			pendingSquadMove.dragged = dx * dx + dy * dy >= threshold * threshold
		end
		if not rmb then
			-- RMB released: move-order the picked squad to the release point.
			local sq = pendingSquadMove.squad
			local formation = pendingSquadMove.formation
			local keepSelection = pendingSquadMove.keepSelection
			local clickWithoutDrag = pendingSquadMove.requiresDrag and not pendingSquadMove.dragged
			pendingSquadMove = nil
			if clickWithoutDrag then
				-- Never dragged, this was the game's move-into-formation click.
				giveBackRightClickMove()
				log("RMB click handed back to the game (no drag)")
			elseif sq and #sq > 0 then
				local wx, wz = getMouseWorldPos()
				if wx then
					local wy = spGetGroundHeight(wx, wz) or 0
					local units = {}
					for i = 1, #sq do
						units[i] = sq[i]
					end
					local _, _, _, shift = spGetModKeyState()
					local opts = (shift and CMD.OPT_SHIFT or 0) + (formation and CMD.OPT_CTRL or 0) ---@type integer
					local saved = spGetSelectedUnits()
					spSelectUnitArray(units)
					spGiveOrder(CMD.MOVE, { wx, wy, wz }, opts)
					-- Commanding a reserve promotes it to a manual squad.
					if config.rightClickMoveControlsReserves and sq.isReserve then
						createSquadFromSelection()
						local promoted = unitSquad[units[1]]
						if promoted then
							-- Re-latch the Shift lock so queued follow-up moves keep hitting the same units.
							if highlightLatchedSquad == sq then
								highlightLatchedSquad = promoted
							end
							sq = promoted
						end
					end
					if not keepSelection then
						spSelectUnitArray(saved)
					end
					pushToMru(sq)
					log(
						"RMB squad ",
						formation and "formation move" or "move",
						" [",
						sq.index or "?",
						"]: ",
						#units,
						" unit(s)",
						shift and " (queued)" or ""
					)
				end
			end
		end
	end

	if #squads == 0 then
		idleScanIndex = 0
		return
	end

	if idleScanIndex >= #squads then
		idleScanIndex = 0
	end
	idleScanIndex = idleScanIndex + 1

	local sq = squads[idleScanIndex]
	if sq then
		refreshSquadIdleState(sq)
	end

	-- The passive highlight and the blends are only for visualization companions.
	local visualized = config.visualizationMode ~= "none" and #squadChangeListeners > 0

	-- Highlight closest-squad, commanded squad, next closest-squad, etc. with throttle.
	highlightRecomputeAccum = highlightRecomputeAccum + dt
	if highlightRecomputeAccum >= HIGHLIGHT_RECOMPUTE_INTERVAL then
		highlightRecomputeAccum = 0
		highlightTarget, controlTarget = nil, nil
		if pendingSquadMove then
			highlightTarget = pendingSquadMove.squad
			controlTarget = highlightTarget
		else
			local alt, _, _, shift = spGetModKeyState()
			local maxDistSq = config.rightClickMoveRange > 0 and config.rightClickMoveRange * config.rightClickMoveRange
				or nil
			if
				config.rightClickMovesSquad
				and (alt or spGetSelectedUnits()[1] == nil)
				and not rightClickWouldIssueOrder()
			then
				-- Squad-move engaged: RMB commands the closest squad.
				-- Without Shift this is only the preview.
				local hx, hz
				if visualized or shift then
					hx, hz = getMouseWorldPos()
				end
				if not (shift and highlightLatchedSquad) then
					highlightLatchedSquad = hx
							and findClosestSquad(nil, nil, nil, hx, hz, nil, maxDistSq, rightClickMoveSquadKind())
						or nil
				end
				highlightTarget = highlightLatchedSquad
				if shift then
					-- A Shift-latched squad is the live target of the queued moves, so show it as controlled.
					controlTarget = highlightLatchedSquad
				else
					highlightLatchedSquad = nil
					-- A reserve the gesture skips is still selectable, so the preview keeps showing
					-- the closest squad of any kind — same thing the passive highlight shows.
					if hx and rightClickMoveSquadKind() then
						highlightTarget = findClosestSquad(nil, nil, nil, hx, hz, nil, maxDistSq) or highlightTarget
					end
				end
			else
				-- Passive closest-squad highlight
				highlightLatchedSquad = nil
				local hx, hz
				if visualized then
					hx, hz = getMouseWorldPos()
				end
				if hx then
					highlightTarget = findClosestSquad(nil, nil, nil, hx, hz, nil, maxDistSq)
					if highlightTarget then
						local sel = analyzeSelection()
						if squadFullySelected(highlightTarget, sel.selectedSet) then
							-- Mirror squad_select's cycle-when-full: a fully-selected closest squad makes a plain squad-select skip to the next closest, so highlight that one instead.
							highlightTarget = config.cyclingToNextSquad
									and findClosestSquad(nil, nil, sel.selectedSet, hx, hz, nil, maxDistSq)
								or nil
						end
					end
				end
			end
		end
	end

	if not visualized then
		-- a lock flash nobody sees shouldn't play later
		for s in pairs(squadLockFlash) do
			squadLockFlash[s] = nil
		end
		return
	end

	-- Animate idle + highlight + control blends for all squads.
	local step = config.idleColorBlendSeconds > 0 and constrain(dt / config.idleColorBlendSeconds, 0, 1) or 1
	local hlStep = config.highlightBlendSeconds > 0 and constrain(dt / config.highlightBlendSeconds, 0, 1) or 1
	-- A highlighted reserve the right-click move won't command only answers half the gestures (select yes, move no), so it previews at half strength.
	local hlStrength = 1.0
	if
		highlightTarget
		and highlightTarget.isReserve
		and config.rightClickMovesSquad
		and not config.rightClickMoveControlsReserves
	then
		hlStrength = 0.5
	end
	for i = 1, #squads do
		local s = squads[i]
		squadIdleBlend[s] = approach(squadIdleBlend[s] or 0, squadIdleState[s] and 1 or 0, step)
		squadHighlightBlend[s] = approach(squadHighlightBlend[s] or 0, s == highlightTarget and hlStrength or 0, hlStep)
		squadControlBlend[s] = approach(squadControlBlend[s] or 0, s == controlTarget and 1 or 0, hlStep)
		local lf = squadLockFlash[s]
		if lf then
			lf = lf - dt / LOCK_FLASH_SECONDS
			squadLockFlash[s] = lf > 0 and lf or nil
		end
	end
end

function widget:Shutdown()
	beforeSquadSelectCallback = nil
	squadChangeListeners = {}
	WG["squadselection"] = nil
	widgetHandler:RemoveAction("squad_create")
	widgetHandler:RemoveAction("squad_select")
	widgetHandler:RemoveAction("squad_select_filtered")
	widgetHandler:RemoveAction("squad_select_group")
	widgetHandler:RemoveAction("squad_select_portion")
	widgetHandler:RemoveAction("squad_select_portion_filtered")
	widgetHandler:RemoveAction("squad_select_portion_group")
	widgetHandler:RemoveAction("squad_limit_flip")
	widgetHandler:RemoveAction("squad_limit")
	widgetHandler:RemoveAction("squad_flip")
	widgetHandler:RemoveAction("squad_expand")
	widgetHandler:RemoveAction("squad_setting")
	widgetHandler:RemoveAction("squad_cycle_recent")
	widgetHandler:RemoveAction("squad_cycle_idle")
	widgetHandler:RemoveAction("squad_lock")
	log("Shutdown")
end

function widget:PlayerChanged(playerID)
	if playerID ~= spGetLocalPlayerID() then
		return
	end
	if spGetSpectatingState() then
		log("Became spectator, shutting down")
		widgetHandler:RemoveWidget()
	end
end

function widget:GameOver()
	widgetHandler:RemoveWidget()
end

function widget:UnitCreated(unitId, unitDefId, unitTeam, builderId)
	if unitTeam ~= spGetLocalTeamID() then
		return
	end
	defidOf[unitId] = unitDefId or false

	if unitDefId and isFactory[unitDefId] then
		createFactorySquad(unitId)
	end

	if unitDefId and isCombat[unitDefId] then
		local sq = (builderId and factorySquad[builderId]) or getUncategorizedReserve(unitId, unitDefId)
		addToSquad(unitId, sq)
		log("Unit ", unitId, " created -> squad [", sq.index or "?", "] (", #sq, " units)")
	end
end

-- Remove a unit's tracking state (combat unit AND/OR factory).
-- Returns true if anything was cleared.
local function stopTracking(unitId)
	local tracked = unitSquad[unitId] ~= nil
	local wasFactory = factorySquad[unitId] ~= nil

	removeFromSquad(unitId)
	defidOf[unitId] = nil
	factorySquad[unitId] = nil

	if tracked or wasFactory then
		pruneEmptySquads()
		return true
	end
	return false
end

function widget:UnitDestroyed(unitId, _unitDefId, _unitTeam, _)
	if stopTracking(unitId) then
		log("Unit ", unitId, " destroyed — ", #squads, " squad(s) remain")
	end
end

function widget:UnitTaken(unitId, _unitDefId, unitTeam, newTeam)
	if unitTeam ~= spGetLocalTeamID() then
		return
	end
	if stopTracking(unitId) then
		log("Unit ", unitId, " taken by team ", newTeam)
	end
end

function widget:UnitGiven(unitId, unitDefId, unitTeam, _oldTeam)
	if unitTeam ~= spGetLocalTeamID() then
		return
	end
	defidOf[unitId] = unitDefId or false

	if unitDefId and isFactory[unitDefId] then
		createFactorySquad(unitId)
	end

	if unitDefId and isCombat[unitDefId] then
		local sq = getUncategorizedReserve(unitId, unitDefId)
		addToSquad(unitId, sq)
		log("Unit ", unitId, " given to us -> uncategorized-", (sq.uncatDomain or "?"), " reserve (", #sq, " units)")
	end
end

-------------------------------------------------------------------------------
-- Selection-change tracking (for cached allSelected per squad)
-------------------------------------------------------------------------------

function widget:SelectionChanged(sel)
	recountSquadSelection(sel)
end

-------------------------------------------------------------------------------
-- Input
-------------------------------------------------------------------------------
function widget:MousePress(x, y, button)
	playerInputSinceLastResquad = true
	local alt, ctrl, meta, shift = spGetModKeyState()
	local cursor = spGetMouseCursor()
	if button == 3 then
		local plain = not (alt or ctrl or meta or shift)
		local modCombo = ctrl and not alt and not meta and not shift
		-- The squad-move gesture fires like a normal RMB move: Alt commands a squad even with units selected; without Alt only when nothing is selected, so we never hijack an RMB move of your current selection. With a selection the Alt form also needs a drag, since an Alt+RMB click is the game's own move-into-formation (see requiresDrag).
		-- Shift queues, Ctrl makes it a slowest-speed "move in formation", and Space (meta) keeps the moved squad selected (effectively select them) — Space sets keepSelection only, never WHEN we fire.
		local willCreate = (config.rightClickSquadCreate and plain) or (config.ctrlRightClickCreatesSquad and modCombo)
		if willCreate and cursor ~= "cursornormal" then
			squadCreate()
		elseif config.ctrlRightClickDragCreatesSquad and modCombo and cursor ~= "cursornormal" then
			-- Defer creation: fire only once the player drags past the engine's front-command threshold (checked in widget:Update). A plain Ctrl+RMB with no drag never creates in this mode.
			pendingDragCreate = {
				x = x,
				y = y,
			}
		elseif config.rightClickMovesSquad and (alt or spGetSelectedUnits()[1] == nil) then
			-- Skip when the click already carries an order.
			if rightClickWouldIssueOrder() then
				return false
			end
			if spTraceScreenRay(x, y) ~= "unit" then
				local sq
				if shift and highlightLatchedSquad and #highlightLatchedSquad > 0 then
					-- Shift reuses the latched squad so each queued move hits it.
					sq = highlightLatchedSquad
				else
					local wx, wz = getMouseWorldPos()
					if wx then
						local maxDistSq = config.rightClickMoveRange > 0
								and config.rightClickMoveRange * config.rightClickMoveRange
							or nil
						sq = findClosestSquad(nil, nil, nil, wx, wz, nil, maxDistSq, rightClickMoveSquadKind())
					end
				end
				-- If the picked squad is exactly the current selection, don't intercept.
				-- Exception: Space (meta) is not a formation drag but the engine's front-of-queue insert; Alt+Space explicitly asks for the widget's simple move, so we still intercept even when picked == selection.
				local pickedIsSelection = false
				if sq and not meta then
					local selUnits = spGetSelectedUnits()
					if #selUnits == #sq then
						local selSet = {}
						for i = 1, #selUnits do
							selSet[selUnits[i]] = true
						end
						pickedIsSelection = squadFullySelected(sq, selSet)
					end
				end
				if sq and not pickedIsSelection then
					pendingSquadMove = {
						squad = sq,
						formation = ctrl,
						keepSelection = meta,
						x = x,
						y = y,
						requiresDrag = alt and spGetSelectedUnits()[1] ~= nil,
					}
					if alt then
						return true -- consume so the engine doesn't move the current selection
					end
				end
			end
		end
	elseif button == 1 and config.leftClickSelectsSquad then
		-- A plain ground click normally deselects the selection on mouse-release (engine behavior), which would wipe the squad we just selected here on press. So a modifier is required to trigger:
		-- Ctrl -> replace, Ctrl+Shift -> append, +Alt -> filtered. Alt+Shift also triggers (filtered append) since Ctrl is redundant there.
		if not (ctrl or (alt and shift)) then
			return false
		end

		-- Skip when an active command is pending (fight, patrol, build, etc.). This may be unnecessary or should be configurable.
		local _, cmdID = spGetActiveCommand()
		if cmdID then
			return false
		end
		-- Skip clicks that land directly on a unit — engine select takes over.
		if spTraceScreenRay(x, y) == "unit" then
			return false
		end
		-- Skip when something is already selected and the cursor isn't the move cursor (hack: implies we're over a UI element, not open ground).
		if spGetSelectedUnits()[1] ~= nil and cursor ~= "Move" then
			return false
		end

		-- Normal mode: the whole closest squad, any kind, no distance cap.
		-- Alternative mode: leftClickAlternativeArgs in full — step values, distance cap and squad-kind filter.
		local steps, maxDistance, squadKind = { 1 }, nil, nil
		if config.leftClickAlternativeSelection then
			local _, _, _, cfgSquadKind, cfgSteps, cfgMaxDistance = parseSelectArgs(config.leftClickAlternativeArgs)
			steps = #cfgSteps > 0 and cfgSteps or { 1 }
			maxDistance, squadKind = cfgMaxDistance, cfgSquadKind
		end
		-- Whole-squad mode = the config is just {1}. Anything else (including {0.5} or {5}) is portion mode.
		local wholeSquad = #steps == 1 and steps[1] == 1
		local append = shift

		-- Append always 'cycles' across squads (grow-the-selection semantics).
		-- Whole-squad replace cycles per user config.
		local opts = {
			append = append,
			useDomainFilter = append and config.leftClickAppendFiltersDomain,
			steps = steps,
			maxDistance = maxDistance,
			squadKind = squadKind,
			isMousePress = true,
			cycleWhenFull = append or (wholeSquad and config.cyclingToNextSquad),
		}

		if alt then
			local wx, wz = getMouseWorldPos()
			if not wx then
				return false
			end
			local sel = analyzeSelection()
			opts.filterDefs = (config.leftClickFilteredRetargets and not append)
					and resolveRetargetFilterDefs(sel, wx, wz, squadKind)
				or resolveFilterDefs(sel, wx, wz, squadKind)
			if not opts.filterDefs then
				return false
			end
		end

		doSquadSelect(opts)
	end
	-- Never return true: let the click pass through to the engine.
	return false
end

function widget:KeyPress()
	playerInputSinceLastResquad = true
	return false
end

-------------------------------------------------------------------------------
-- Settings persistence (data/LuaUi/Config/BYAR.lua -> Squad Selection)
-------------------------------------------------------------------------------

local function getGameID()
	return Game.gameID or Spring.GetGameRulesParam("GameID")
end

function widget:SetConfigData(data)
	for key, value in pairs(data) do
		if config[key] ~= nil then
			config[key] = value
		end
	end

	local saved = data.savedSquads
	if saved and saved.gameID == getGameID() then
		savedSquads = saved.squads
	end
end

function widget:GetConfigData()
	local gameID = getGameID()
	config.savedSquads = gameID and #squads > 0 and { gameID = gameID, squads = snapshotSquads() } or nil
	return config -- the live table, not a copy: the options panel reads current values through widgetHandler.configData
end

function widget:UnitCommand(unitID, unitDefID, unitTeam)
	if not config.commandCreatesSquad then
		return
	end

	local teamId = spGetLocalTeamID()
	if playerInputSinceLastResquad and unitTeam == teamId and isCombat[unitDefID] then
		createSquadFromSelection(unitID)
	end
end

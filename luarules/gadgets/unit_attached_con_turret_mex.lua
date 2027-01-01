local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Legion Con Turret Metal Extractor",
		desc = "Allows the mex to function as a con turret by replacing it with a fake mex with a con turret attached",
		author = "EnderRobo",
		version = "v2",
		date = "September 2024",
		license = "GNU GPL, v2 or later",
		layer = 12, -- TODO: Why?
		enabled = true, -- auto-disables
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitMetalExtraction = Spring.GetUnitMetalExtraction
local spCallCOBScript = Spring.CallCOBScript
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local SendToUnsynced = SendToUnsynced
local resolveAttachPiece = require("luarules/gadgets/include/unit_attachments").ResolveAttachPiece

local ATTRIBUTE_SOURCE = "con_turret_mex"

-- customparams.attached_con_turret_mex (the extractor def) + attached_con_turret (the con def)
-- mark builds that split into a mex plus an attached con turret; scav copies inherit the
-- params and get the _scav variants of both spawned defs
local unitDefData = {}
for udid, ud in pairs(UnitDefs) do
	local con = ud.customParams.attached_con_turret
	local mex = ud.customParams.attached_con_turret_mex
	if con and mex then
		if ud.customParams.isscavenger then
			con = con .. "_scav"
			mex = mex .. "_scav"
		end
		unitDefData[ud.name] = { mex = mex, con = con }
	end
end

local fakeBuildDefID = {} -- combined mex + con unit model used while constructing
local mexActualDefID = {} -- the mex, which is non-interactive, but extracts metal
local mexTurretDefID = {} -- the con, which is interactive and shows in GUI, etc.

for unitName, unitPair in pairs(unitDefData) do
	local buildDef = UnitDefNames[unitName]
	local conDef = UnitDefNames[unitPair.con]
	local mexDef = UnitDefNames[unitPair.mex]

	if buildDef and conDef and mexDef then
		fakeBuildDefID[buildDef.id] = { con = conDef.id, mex = mexDef.id }
		mexActualDefID[mexDef.id] = true
		mexTurretDefID[conDef.id] = unitName -- for heaps/wrecks
	end
end

local isExtractor = {}
for unitDefID, unitDef in ipairs(UnitDefs) do
	if unitDef.extractsMetal > 0 then
		isExtractor[unitDefID] = true
	end
end

if not next(fakeBuildDefID) or not next(isExtractor) then
	return false
end

local mexesToSwap = {}
local pairedUnits = {}
local setMexSpeed = {}
local lastExtractionRate = {} -- con turret unitID -> rate last sent

local function setExtractionRate(conID, mexID, frame)
	local extractionRate = spGetUnitMetalExtraction(mexID) or 0
	-- the unit script ignores a rate it gets while stunned; unit_stun_script ends that on these frames
	if extractionRate ~= lastExtractionRate[conID] or frame % 10 == 3 then
		lastExtractionRate[conID] = extractionRate
		spCallCOBScript(conID, "SetSpeed", 0, extractionRate * 1000) -- COB is scaled for integer-only
	end
end

local function doSwapMex(unitID, unitTeam, unitData)
	local Spring = Spring

	local isUnitNeutral = Spring.GetUnitNeutral(unitID)
	local unitHealth = spGetUnitHealth(unitID)
	local takenFromTeam = Spring.GetUnitRulesParam(unitID, "takenFromTeam")

	Spring.DestroyUnit(unitID, false, true) -- clears unitID from mexesToSwap in g:UnitDestroyed

	local ux, uy, uz, unitFacing = unitData.x, unitData.y, unitData.z, unitData.facing

	local mexID = Spring.CreateUnit(unitData.swapDefs.mex, ux, uy, uz, unitFacing, unitTeam)
	if not mexID then
		Spring.AddTeamResource(unitTeam, "m", unitData.metal)
		Spring.AddTeamResource(unitTeam, "e", unitData.energy)
		return
	end
	Spring.SetUnitBlocking(mexID, true, true, false)
	SendToUnsynced("setUnitNoGroup", mexID, true)
	GG.UnitAttributes.SetUnitAttribute(mexID, "stealth", true, ATTRIBUTE_SOURCE)

	local conID = Spring.CreateUnit(unitData.swapDefs.con, ux, uy, uz, unitFacing, unitTeam)
	if not conID then
		Spring.DestroyUnit(mexID, false, true)
		Spring.AddTeamResource(unitTeam, "m", unitData.metal)
		Spring.AddTeamResource(unitTeam, "e", unitData.energy)
		return
	end
	Spring.SetUnitHealth(conID, unitHealth)

	local piece = resolveAttachPiece(conID)
	if not piece then
		Spring.DestroyUnit(conID, false, true)
		Spring.DestroyUnit(mexID, false, true)
		Spring.AddTeamResource(unitTeam, "m", unitData.metal)
		Spring.AddTeamResource(unitTeam, "e", unitData.energy)
		return
	end

	if GG.SetTakenUnitOrigin then
		GG.SetTakenUnitOrigin(mexID, takenFromTeam)
		GG.SetTakenUnitOrigin(conID, takenFromTeam)
	end
	-- transported units can't be targeted, so the turret carries the mex
	Spring.UnitAttach(conID, mexID, piece, true)
	-- attaching resets these
	Spring.SetUnitNoSelect(mexID, true)
	Spring.SetUnitNoMinimap(mexID, true)
	Spring.SetUnitIconDraw(mexID, false)
	Spring.SetUnitNoDraw(mexID, true)
	Spring.SetUnitRulesParam(conID, "pairedUnitID", mexID)
	Spring.SetUnitRulesParam(mexID, "pairedUnitID", conID)
	pairedUnits[conID] = mexID
	pairedUnits[mexID] = conID
	setMexSpeed[conID] = mexID

	if isUnitNeutral then
		Spring.SetUnitNeutral(mexID, true)
		Spring.SetUnitNeutral(conID, true)
	end
end

local function trySwapMex(unitID, unitData)
	if Spring.GetUnitIsDead(unitID) ~= false then
		return
	end

	local unitTeam = Spring.GetUnitTeam(unitID)
	local unitMax, unitCount = Spring.GetTeamMaxUnits(unitTeam)

	if not unitCount or unitMax < unitCount + 2 then
		return
	end

	doSwapMex(unitID, unitTeam, unitData)
end

function gadget:GameFrame(frame)
	for unitID, unitData in pairs(mexesToSwap) do
		-- TODO: WTF:
		if frame > unitData.frame then
			trySwapMex(unitID, unitData)
		end
	end

	for conID, mexID in pairs(setMexSpeed) do
		setExtractionRate(conID, mexID, frame) -- used in unit animations
	end
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	if fakeBuildDefID[unitDefID] then
		local swapDefs = fakeBuildDefID[unitDefID]
		local ux, uy, uz = Spring.GetUnitPosition(unitID)
		local _, metalCost, energyCost = Spring.GetUnitCosts(unitID)

		mexesToSwap[unitID] = {
			swapDefs = swapDefs,
			x = ux,
			y = uy,
			z = uz,
			facing = Spring.GetUnitBuildFacing(unitID),
			metal = metalCost,
			energy = energyCost,
			frame = Spring.GetGameFrame() + 1,
		}
	end
end

function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	local pairedID = mexTurretDefID[unitDefID] and pairedUnits[unitID]
	if capture or not pairedID or Spring.GetUnitTeam(pairedID) == newTeam or GG.IsTransferForced(newTeam) then
		return true
	end
	return BAR.Utilities.CanTeamReceiveUnits(newTeam, 2)
		or (GG.CanShareUnitCap and GG.CanShareUnitCap(oldTeam, newTeam, 2))
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	if mexTurretDefID[unitDefID] then
		local pairedID = pairedUnits[unitID]
		if not pairedID and Spring.GetUnitRulesParam then
			pairedID = Spring.GetUnitRulesParam(unitID, "pairedUnitID")
		end
		if
			pairedID
			and pairedID ~= 0
			and Spring.GetUnitTeam(pairedID --[[@as UnitID]]) ~= newTeam
		then
			Spring.TransferUnit(pairedID, newTeam, Spring.AreTeamsAllied(newTeam, oldTeam))
		end
	end
end

-- Remains are derived from its base build def, created manually on death.
local recentDamage = {} -- con turret unitID -> summed damage taken this frame
local recentDamageFrame = {} -- con turret unitID -> frame of that damage
local deathDamage = {} -- con turret unitID -> recent damage that proved lethal

local function createRemains(unitID, unitDefID, unitTeam)
	local buildAsUnitName = mexTurretDefID[unitDefID]
	if not buildAsUnitName then
		return
	end

	-- only damage kills leave remains; reclaim, self-destruct and pair-removal don't
	local damage = deathDamage[unitID]
	if not damage then
		return
	end

	local xx, yy, zz = Spring.GetUnitPosition(unitID)
	if not xx then
		return
	end

	-- killing-blow severity picks between wreck, heap and nothing
	local maxHealth = UnitDefs[unitDefID].health
	local facing = Spring.GetUnitBuildFacing(unitID)
	local heading = BAR.Utilities.FacingToHeading(facing)

	if damage > maxHealth * 0.5 then
		return -- obliterated: nothing left to salvage
	elseif damage <= maxHealth * 0.25 then
		local featureID = Spring.CreateFeature(buildAsUnitName .. "_dead", xx, yy, zz, heading, unitTeam)
		if featureID then
			Spring.SetFeatureResurrect(featureID, buildAsUnitName, facing, 0)
		end
	else
		Spring.CreateFeature(buildAsUnitName .. "_heap", xx, yy, zz, heading, unitTeam)
	end
end

function gadget:UnitDamaged(
	unitID,
	unitDefID,
	unitTeam,
	damage,
	paralyzer,
	weaponDefID,
	projectileID,
	attackerID,
	attackerDefID,
	attackerTeam
)
	if mexTurretDefID[unitDefID] and not paralyzer then
		local frame = Spring.GetGameFrame()
		if recentDamageFrame[unitID] == frame then
			recentDamage[unitID] = recentDamage[unitID] + damage
		else
			recentDamage[unitID] = damage
			recentDamageFrame[unitID] = frame
		end

		local health = spGetUnitHealth(unitID) -- post-damage; at or below zero this hit is lethal
		if health and health <= 0 then
			deathDamage[unitID] = recentDamage[unitID]
		end
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	-- Runs nested inside the swap loop: a write to an absent key, even nil, breaks its pairs.
	if mexesToSwap[unitID] then
		mexesToSwap[unitID] = nil
	end

	if mexTurretDefID[unitDefID] then
		createRemains(unitID, unitDefID, unitTeam)
		recentDamage[unitID] = nil
		recentDamageFrame[unitID] = nil
		deathDamage[unitID] = nil
		-- a stale entry calls COB on whichever unit reuses this ID next
		if setMexSpeed[unitID] then
			setMexSpeed[unitID] = nil
		end
		lastExtractionRate[unitID] = nil
	end

	if mexActualDefID[unitDefID] or mexTurretDefID[unitDefID] then
		local pairedUnitID = pairedUnits[unitID]
		if pairedUnitID then
			pairedUnits[unitID] = nil
			pairedUnits[pairedUnitID] = nil
			Spring.DestroyUnit(pairedUnitID, false, true)
		end
	end
end

function gadget:AllowCommand(
	unitID,
	unitDefID,
	unitTeam,
	cmdID,
	cmdParams,
	cmdOptions,
	cmdTag,
	playerID,
	fromSynced,
	fromLua,
	fromInsert
)
	-- accepts CMD.ONOFF:
	if mexTurretDefID[unitDefID] then
		local mexID = pairedUnits[unitID]
		if mexID then
			spGiveOrderToUnit(mexID, cmdID, cmdParams, cmdOptions)
			setMexSpeed[unitID] = mexID
			lastExtractionRate[unitID] = nil -- switching the turret off stops the rotor even if the mex stays on
		end
	end
	return true
end

function gadget:Initialize()
	gadgetHandler:RegisterAllowCommand(CMD.ONOFF)

	for _, unitID in pairs(Spring.GetAllUnits()) do
		if not Spring.GetUnitIsBeingBuilt(unitID) then
			local unitDefID = Spring.GetUnitDefID(unitID)
			gadget:UnitFinished(unitID, unitDefID)

			if mexActualDefID[unitDefID] then
				GG.UnitAttributes.SetUnitAttribute(unitID, "stealth", true, ATTRIBUTE_SOURCE)

				local pairedUnitID = Spring.GetUnitRulesParam(unitID, "pairedUnitID")
				if pairedUnitID then
					pairedUnits[unitID] = pairedUnitID
					pairedUnits[pairedUnitID] = unitID
					setMexSpeed[pairedUnitID] = unitID
				end
			end
		end
	end
end

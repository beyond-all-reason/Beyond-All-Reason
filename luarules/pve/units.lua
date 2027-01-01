-- units.lua -------------------------------------------------------------------
-- Which units there are: those of the PvE team, and the player units it goes for.
-- The only place that orders, creates and destroys units.

local SetListUtilities = require("common/SetList")

---@class PveTargetList units of the players with the same weight in targetWeights
---@field weight number
---@field units SetList

---@param pve PveContext
return function(pve)
	local GetUnitIsDead = Spring.GetUnitIsDead
	local GetUnitNeutral = Spring.GetUnitNeutral
	local GetUnitPosition = Spring.GetUnitPosition
	local GetUnitTeam = Spring.GetUnitTeam
	local GetUnitDefID = Spring.GetUnitDefID
	local GetTeamUnitCount = Spring.GetTeamUnitCount
	local GetTeamMaxUnits = Spring.GetTeamMaxUnits
	local GetGroundHeight = Spring.GetGroundHeight
	local GiveOrderToUnit = Spring.GiveOrderToUnit
	local CreateUnit = Spring.CreateUnit
	local DestroyUnit = Spring.DestroyUnit
	local TransferUnit = Spring.TransferUnit
	local GetUnitBuildFacing = Spring.GetUnitBuildFacing
	local SetUnitExperience = Spring.SetUnitExperience

	local mRandom = math.random
	local mathCeil = math.ceil
	local mathClamp = math.clamp
	local mathMax = math.max
	local mathMin = math.min

	local MAP_MARGIN = 16 -- the engine drops orders to places off the map, and still returns true
	local MAX_X = Game.mapSizeX - MAP_MARGIN ---@type integer
	local MAX_Z = Game.mapSizeZ - MAP_MARGIN ---@type integer

	local config = pve.config
	local mode = pve.mode
	local pveTeamID, gaiaTeamID = pve.pveTeamID, Spring.GetGaiaTeamID()
	local reservedUnits = pve.budgets.reservedUnits
	local isStatic, isBossDef = pve.isStatic, pve.isBossDef
	local mobileUnits, heldUnits = pve.mobileUnits, pve.heldUnits

	--------------------------------------------------------------------------------
	-- Unit defs
	--------------------------------------------------------------------------------

	local needsFirestateOrder = {}
	local canCloak = {}
	for unitDefID, def in ipairs(UnitDefs) do
		isStatic[unitDefID] = def.isImmobile or nil
		needsFirestateOrder[unitDefID] = def.fireState ~= config.defaultFirestate or nil
		canCloak[unitDefID] = def.canCloak or nil
	end

	local isBurrowDef = {}
	for name in pairs(config.burrowUnitsList) do
		isBurrowDef[UnitDefNames[name].id] = true
	end
	for _, row in pairs(config.difficultyParameters) do
		local bossDef = row.bossName and UnitDefNames[row.bossName] ---@type UnitDef?
		if bossDef then
			isBossDef[bossDef.id] = true
		end
	end

	--------------------------------------------------------------------------------
	-- Orders, creation, destruction
	--------------------------------------------------------------------------------

	-- used again for every order
	local noParams = {} ---@type number[]
	local stateParams = {} ---@type number[]
	local positionParams = {} ---@type number[]
	local areaParams = {} ---@type number[]

	function pve.giveOrder(unitID, cmdID, x, y, z, radius, options)
		local params = noParams
		if x and z then
			params = radius and areaParams or positionParams
			params[1] = mathClamp(x, MAP_MARGIN, MAX_X)
			params[2] = y
			params[3] = mathClamp(z, MAP_MARGIN, MAX_Z)
			params[4] = radius
		elseif x then
			params = stateParams
			params[1] = x
		end
		return GiveOrderToUnit(unitID, cmdID, params, options or 0)
	end

	local unitCap = 0
	local unitCapFrame = -1000

	function pve.getFreeSlots(mayUseReserve)
		if pve.frame >= unitCapFrame + 30 then
			unitCapFrame = pve.frame
			unitCap = GetTeamMaxUnits(pveTeamID)
		end
		local limit = mayUseReserve and unitCap or unitCap - reservedUnits
		return mathMax(0, limit - GetTeamUnitCount(pveTeamID))
	end

	function pve.hasFreeSlot(unitDefID, mayUseReserve)
		return pve.getFreeSlots(mayUseReserve) > 0 and not GG.UnitTypeLimits.IsAtLimit(pveTeamID, unitDefID)
	end

	local function createAlive(unitDefID, x, y, z, facing)
		local unitID = CreateUnit(unitDefID, x, y, z, facing, pveTeamID)
		if unitID and GetUnitIsDead(unitID) == false then -- another gadget can destroy it on creation
			return unitID
		end
	end

	function pve.createUnit(unitDefID, x, y, z, facing, mayUseReserve)
		if not pve.hasFreeSlot(unitDefID, mayUseReserve) then
			return nil
		end
		return createAlive(unitDefID, x, y, z, facing or mRandom(0, 3))
	end

	function pve.killUnit(unitID, selfDestruct, reclaimed)
		if GetUnitIsDead(unitID) ~= false then
			return false
		end
		DestroyUnit(unitID, selfDestruct, reclaimed)
		return true
	end

	function pve.takeUnit(unitID)
		if GetUnitIsDead(unitID) ~= false or pve.getFreeSlots(true) == 0 then
			return false
		end
		TransferUnit(unitID, pveTeamID, false)
		return pve.isPveUnit(unitID)
	end

	function pve.replaceUnit(unitID, unitDefID)
		if not pve.isPveUnit(unitID) or (unitDefID and pve.getFreeSlots(true) == 0) then
			return nil
		end
		local x, y, z = GetUnitPosition(unitID)
		---@cast x number
		---@cast y number
		---@cast z number
		local facing = GetUnitBuildFacing(unitID)
		pve.killUnit(unitID, true, true)
		return unitDefID and createAlive(unitDefID, x, y, z, facing) -- also at its type limit: the old one is gone
	end

	function pve.killQueued(unitID)
		local squad = pve.squadsTable[pve.unitSquadTable[unitID]]
		if not squad or not squad.squadExpired then
			return 0 -- dead or given away since then, and another unit can have its ID
		end
		pve.killUnit(unitID, true, false)
	end

	function pve.isPveUnit(unitID)
		return unitID ~= nil and GetUnitIsDead(unitID) == false and GetUnitTeam(unitID) == pveTeamID
	end

	function pve.setPveXP(unitID)
		SetUnitExperience(unitID, mRandom(0, mathCeil((pve.bossAnger * 0.01) * config.maxXP * 1000)) * 0.001)
	end

	--------------------------------------------------------------------------------
	-- Targets
	--------------------------------------------------------------------------------

	local targetLists = {} ---@type PveTargetList[] by rising weight
	local targetListOfDef = {} ---@type table<UnitDefID, PveTargetList?>
	local targetListOfUnit = {} ---@type table<UnitID, PveTargetList?>
	do
		local listOfWeight = {} ---@type table<number, PveTargetList?>
		for _, unitDefID in ipairs(table.sortedKeys(config.targetWeights)) do
			local weight = config.targetWeights[unitDefID]
			local list = listOfWeight[weight]
			if not list then
				list = {
					weight = weight,
					units = SetListUtilities.NewSetList() --[[@as SetList]],
				}
				listOfWeight[weight] = list
				targetLists[#targetLists + 1] = list
			end
			targetListOfDef[unitDefID] = list
		end
		table.sort(targetLists, function(a, b)
			return a.weight < b.weight
		end)
	end

	local isHighValue = config.highValueTargets or {}
	local highValueTargets = SetListUtilities.NewSetList() --[[@as SetList]] -- those of them that stand

	local function addTarget(unitID, unitDefID)
		local list = targetListOfDef[unitDefID]
		if list then
			list.units:Add(unitID)
			targetListOfUnit[unitID] = list
			if isHighValue[unitDefID] then
				highValueTargets:Add(unitID)
			end
		end
	end

	local function removeTarget(unitID)
		local list = targetListOfUnit[unitID]
		if list then
			list.units:Remove(unitID)
			highValueTargets:Remove(unitID)
			targetListOfUnit[unitID] = nil
			pve.refreshSquadsTargeting(unitID)
		end
	end

	local function getRandomTarget(units)
		local unitID = units:GetRandom()
		if unitID and GetUnitIsDead(unitID) == false and not GetUnitNeutral(unitID) then
			return unitID
		end
	end

	local function pickTarget()
		local totalWeight = 0 ---@type number
		for i = 1, #targetLists do
			local list = targetLists[i]
			totalWeight = totalWeight + list.weight * list.units.count
		end
		if totalWeight == 0 then
			return nil
		end
		if highValueTargets.count > 0 then
			local chance = mathMin(config.highValueChanceMax, highValueTargets.count * config.highValueChance)
			local target = mRandom() <= chance and getRandomTarget(highValueTargets)
			if target then
				return target
			end
		end
		for _ = 1, 10 do
			local random = mRandom() * totalWeight
			for i = 1, #targetLists do
				local list = targetLists[i]
				random = random - list.weight * list.units.count
				if random < 0 then
					local target = getRandomTarget(list.units)
					if target then
						return target
					end
					break
				end
			end
		end
		for i = 1, #targetLists do -- most of the weight is neutral: any valid target
			local target = getRandomTarget(targetLists[i].units)
			if target then
				return target
			end
		end
	end

	function pve.getRandomEnemyPos()
		local target = pickTarget()
		if target then
			local x, y, z = GetUnitPosition(target)
			---@cast x number
			---@cast z number
			return x + mRandom(-32, 32), y, z + mRandom(-32, 32), target
		end
		local x = mRandom(MAP_MARGIN, MAX_X)
		local z = mRandom(MAP_MARGIN, MAX_Z)
		return x, GetGroundHeight(x, z), z
	end

	--------------------------------------------------------------------------------
	-- Units that come and go
	--------------------------------------------------------------------------------

	local function joinPveTeam(unitID, unitDefID, wasCaptured)
		if mode.onUnitJoined and mode.onUnitJoined(unitID, unitDefID, wasCaptured) then
			return
		end
		if needsFirestateOrder[unitDefID] then
			pve.giveOrder(unitID, CMD.FIRE_STATE, config.defaultFirestate)
		end
		if canCloak[unitDefID] then
			pve.giveOrder(unitID, GameCMD.WANT_CLOAK, 1)
		end
		if not isStatic[unitDefID] then
			mobileUnits:Add(unitID)
		end
	end

	local function joinOthers(unitID, unitDefID, teamID)
		if teamID ~= gaiaTeamID then
			addTarget(unitID, unitDefID)
		end
		if pve.captureCandidates then
			pve.captureCandidates:Add(unitID)
		end
	end

	function pve.onUnitCreated(unitID, unitDefID, teamID)
		if GetUnitIsDead(unitID) ~= false then
			return -- another gadget destroyed it on creation, and its UnitDestroyed came first
		end
		if teamID == pveTeamID then
			joinPveTeam(unitID, unitDefID, false)
		else
			joinOthers(unitID, unitDefID, teamID)
		end
	end

	function pve.onUnitGiven(unitID, unitDefID, newTeam, oldTeam)
		if oldTeam == pveTeamID then -- its new owner commands it
			pve.forgetUnit(unitID)
		end
		if newTeam == pveTeamID then
			removeTarget(unitID)
			if pve.captureCandidates then
				pve.captureCandidates:Remove(unitID)
			end
			joinPveTeam(unitID, unitDefID, true)
			if isBurrowDef[unitDefID] or (config.bossRules.isBurrow and pve.bossIDs[unitID]) then
				pve.takeBurrowBack(unitID)
			end
		else
			if newTeam == gaiaTeamID then
				removeTarget(unitID)
			end
			joinOthers(unitID, unitDefID, newTeam)
		end
	end

	function pve.forgetUnit(unitID)
		pve.leaveSquad(unitID)
		if pve.burrows[unitID] then
			pve.forgetBurrow(unitID)
		end
		mobileUnits:Remove(unitID)
		heldUnits[unitID] = nil
		pve.orderPending[unitID] = nil
		pve.unitCowardCooldown[unitID] = nil
		pve.unitTeleportCooldown[unitID] = nil
		pve.unitReactionsTimeout[unitID] = nil
		pve.unitLifetimeResetTimeout[unitID] = nil
		if pve.captureCandidates then
			pve.captureCandidates:Remove(unitID)
		end
		if mode.forgetUnit then
			mode.forgetUnit(unitID)
		end
		removeTarget(unitID)
	end

	function pve.holdUnit(unitID)
		if pve.isPveUnit(unitID) then
			heldUnits[unitID] = true
			mobileUnits:Remove(unitID)
			pve.leaveSquad(unitID)
		end
	end

	function pve.rebuild()
		for _, unitID in ipairs(Spring.GetAllUnits()) do
			if GetUnitIsDead(unitID) == false then -- a dying one has had its UnitDestroyed
				local unitDefID, teamID = GetUnitDefID(unitID), GetUnitTeam(unitID)
				if teamID ~= pveTeamID then
					joinOthers(unitID, unitDefID, teamID)
				else
					if not isStatic[unitDefID] then
						mobileUnits:Add(unitID)
					end
					if isBurrowDef[unitDefID] then
						pve.burrows[unitID] = true
					end
					if isBossDef[unitDefID] then
						pve.bossIDs[unitID] = true
						pve.bosses.statuses[tostring(unitID)] = {}
						pve.nSpawnedBosses = pve.nSpawnedBosses + 1
						if config.bossRules.isBurrow then
							pve.burrows[unitID] = true
						end
					end
				end
			end
		end
		if next(pve.bossIDs) then
			pve.nKilledBosses = Spring.GetGameRulesParam(pve.names.rulesParams.bossesKilled) --[[@as integer?]] or 0
			pve.nSpawnedBosses = pve.nSpawnedBosses + pve.nKilledBosses
			pve.nTotalBosses = math.max(pve.nTotalBosses, pve.nSpawnedBosses)
			pve.setRulesParam("bossesTotal", pve.nTotalBosses)
			pve.setRulesParam("bossFightStarted", 1)
			pve.updateBossHealth() -- before the first hit
		end
		pve.noBossBefore = pve.gameSeconds + 60
	end
end

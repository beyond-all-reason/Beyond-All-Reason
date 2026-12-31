-- repair.lua ------------------------------------------------------------------
-- Damaged army units leave their group, stand beside a turret for construction and come back healed. Repair is free in this
-- game. The dial `mend` tells how damaged a unit has to be.

---@param ai SimpleAIContext
return function(ai)
	-- Distances in elmos, times in frames, health as a share.
	local TURRET_RANGE, MOST_TURRETS = 1000, 3 -- from the main factory, and how many of them it tries for a place
	local PLACE_DISTANCE = 200 -- from the turret
	local PLACE_MARGIN = 48 -- to the lanes of factories and to blocks
	local SPREAD = 32 -- between units with the same place
	local ARRIVED_RANGE = 300 -- from the turret, which reaches 400
	local ENGINE_SLACK = 100 -- that the engine adds to the radius of an order to repair
	local HEALED = 0.95
	-- At home and without an alarm those with less than HEALTH go too, while fewer units than this for each turret are away.
	local AT_HOME = { HEALTH = 0.8, PER_TURRET = 2 } -- PER_TURRET = 0: none
	-- A unit that is not healed so long after it arrived goes back, and does not come again for a while. The time tells more
	-- than its health, which also rises by itself after a minute without damage.
	local WAIT_FRAMES, REST_FRAMES = 1800, 5400
	local WALK_AGAIN_FRAMES = 600 -- after its last order, for a unit that stopped before it was there
	local LEAST_METAL = 60 -- cheaper units are not worth the way

	local max, abs, floor, clamp, distance2d = math.max, math.abs, math.floor, math.clamp, math.distance2d
	local mapSizeX = Game.mapSizeX --[[@as number]]
	local mapSizeZ = Game.mapSizeZ --[[@as number]]

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitHealth = Spring.GetUnitHealth
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitDefID = Spring.GetUnitDefID

	local levelOf, armies, groupOf, inRepair, sites = ai.levelOf, ai.armies, ai.groupOf, ai.inRepair, ai.sites
	local canFly, metalCost = ai.canFly, ai.metalCost

	local turretDefIDs = {} ---@type integer[]
	for unitDefID in pairs(ai.isNanoTurret) do -- the engine sorts them
		turretDefIDs[#turretDefIDs + 1] = unitDefID
	end

	-- unitID -> frame. They stay when a unit is gone.
	local restsUntil = {} ---@type table<integer, integer?>
	local placeOf = {} ---@type table<integer, SimpleAIRepairPlace?> by teamID, of its last turn

	---@class SimpleAIRepairPlace: SimpleAIPlace
	---@field frame integer turn in which it was chosen
	---@field turretID integer? nil at the rally point
	---@field from SimpleAIPlace the turret or the rally point
	---@field turrets integer finished ones near the main factory
	---@field away integer units of the team that are away for their repair

	---@alias SimpleAIRepairTurret { unitID: integer, x: number, z: number, distance: number }

	---@class SimpleAIRepairTrip
	---@field teamID integer
	---@field x number? where it was sent
	---@field z number?
	---@field sentAt integer? frame
	---@field arrivedAt integer? frame

	---@return SimpleAIRepairTurret[] the finished ones near the main factory, the nearest first
	local function FindTurrets(teamID, factorySite)
		local turrets = {} ---@type SimpleAIRepairTurret[]
		ai.queriesLeft = ai.queriesLeft - 1
		for _, unitID in ipairs(Spring.GetTeamUnitsByDefs(teamID, turretDefIDs) or {}) do
			local site = sites[unitID]
			local distance = site and distance2d(site.x, site.z, factorySite.x, factorySite.z) or math.huge
			if site and distance <= TURRET_RANGE and not Spring.GetUnitIsBeingBuilt(unitID) then
				turrets[#turrets + 1] = { unitID = unitID, x = site.x, z = site.z, distance = distance }
			end
		end
		table.sort(turrets, function(a, b)
			if a.distance == b.distance then
				return a.unitID < b.unitID
			end
			return a.distance < b.distance
		end)
		return turrets
	end

	local function IsIn(area, x, z)
		return abs(x - area.x) < area.halfX + PLACE_MARGIN and abs(z - area.z) < area.halfZ + PLACE_MARGIN
	end

	-- Free ground, outside of the lanes and blocks.
	local function IsOpen(teamID, turretID, x, z)
		for _, site in ipairs(ai.laneSites[ai.allyTeamOf[teamID]]) do
			if IsIn(site.lane, x, z) then
				return false
			end
		end
		for _, block in ipairs(ai.teams[teamID].blocks) do
			if IsIn(block, x, z) then
				return false
			end
		end
		local isFree = ai.Fits(spGetUnitDefID(turretID) --[[@as integer]], x, z, 0)
		return isFree
	end

	-- Beside the turret nearest to the main factory that has room: behind it as seen from the exit of the factory, else at
	-- its sides or before it. Without one the rally point. Chosen once per turn, when the first unit needs it.
	---@return SimpleAIRepairPlace
	local function PlaceOf(teamID)
		local place = placeOf[teamID]
		if place and place.frame == ai.slotFrame then
			return place
		end
		local army, factoryID, away = armies[teamID], ai.mainFactory[teamID], 0
		local rally = army and army.rally or ai.BaseOf(teamID)
		for _, trip in pairs(inRepair) do -- the order does not matter
			away = away + (trip.teamID == teamID and 1 or 0)
		end
		local factorySite = sites[factoryID]
		local turrets = factorySite and FindTurrets(teamID, factorySite) or {}
		place = { x = rally.x, z = rally.z, from = rally, frame = ai.slotFrame, turrets = #turrets, away = away }
		placeOf[teamID] = place
		local facing = turrets[1] and Spring.GetUnitBuildFacing(factoryID --[[@as integer]]) or 0
		for i = 1, math.min(#turrets, MOST_TURRETS) do
			local turret = turrets[i] --[[@as SimpleAIRepairTurret]]
			for _, turn in ipairs({ 2, 1, 3, 0 }) do
				local front = ai.FRONTS[(facing + turn) % 4]
				local x, z = turret.x + front[1] * PLACE_DISTANCE, turret.z + front[2] * PLACE_DISTANCE
				local isOnMap = x == clamp(x, 0, mapSizeX - 1) and z == clamp(z, 0, mapSizeZ - 1)
				if isOnMap and IsOpen(teamID, turret.unitID, x, z) then
					place.x, place.z, place.from, place.turretID = x, z, turret, turret.unitID
					return place
				end
			end
		end
		return place
	end

	function ai.RepairPlace(teamID)
		local place = PlaceOf(teamID)
		return place.x, place.z, place.turretID
	end

	---@class SimpleAIForwardPoint: SimpleAIPlace
	---@field isStaffed boolean a repairer is there

	-- Round 4, open: a place on the way to an attack group that is far out, nil for none.
	function ai.ForwardPlace(_teamID)
		return nil
	end

	-- Round 4, open: the nearest one of home and the staffed forward points of the side.
	function ai.RepairPlaceFor(teamID, _x, _z)
		return ai.RepairPlace(teamID)
	end

	-- Round 4, open: sends a constructor or a commander to a place where it repairs. Returns whether it did.
	function ai.SendRepairer(_unitID, _unitDefID, _teamID)
		return false
	end

	-- Round 4, open: sends a free builder to an unfinished gun turret near it that stands beyond the base.
	function ai.HelpWithGun(_unitID, _unitDefID, _teamID)
		return false
	end

	-- Each unit a little apart, by its ID, as those with the same place push each other.
	local function Walk(unitID, trip, place)
		trip.x, trip.z, trip.sentAt = place.x, place.z, ai.slotFrame
		ai.armyOrdersLeft = ai.armyOrdersLeft - 1
		local x = clamp(place.x + (unitID % 5 - 2) * SPREAD, 0, mapSizeX - 1)
		local z = clamp(place.z + (floor(unitID / 5) % 5 - 2) * SPREAD, 0, mapSizeZ - 1)
		ai.GiveOrderAt(unitID, CMD.MOVE, x, Spring.GetGroundHeight(x, z), z, nil, 0)
	end

	-- By itself the turret would rather help the factory. With a place and a radius the order ends when the unit leaves,
	-- otherwise only when it has all its health. The turret was chosen earlier in the turn and can be gone since then.
	local function AskForRepair(turretID, unitID)
		local x, y, z = spGetUnitPosition(turretID)
		local cmdID, _, _, targetID = Spring.GetUnitCurrentCommand(turretID)
		if not x or (cmdID == CMD.REPAIR and inRepair[targetID]) or ai.armyOrdersLeft <= 0 then
			return
		end
		ai.armyOrdersLeft = ai.armyOrdersLeft - 1
		local radius = ai.buildDistance[spGetUnitDefID(turretID)] - ENGINE_SLACK
		spGiveOrderToUnit(turretID, CMD.REPAIR, { unitID, x, y, z, radius }, 0)
		ai.StartNanoTurret(turretID, CMD.OPT_SHIFT)
	end

	-- Of a unit that is away. Returns false when it is over.
	local function GoOn(unitID, teamID, trip, health)
		local place, now, alarm = PlaceOf(teamID), ai.slotFrame, ai.GetAlarm(teamID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local isThere = distance2d(x, z, place.from.x, place.from.z) <= ARRIVED_RANGE
		local hasStopped = not isThere and Spring.GetUnitCommandCount(unitID) == 0
		if not trip.arrivedAt and (isThere or hasStopped) then -- or as near as it can get
			trip.arrivedAt = now
		end
		local isStranded = hasStopped and now - trip.sentAt >= WALK_AGAIN_FRAMES
		if (isStranded or trip.x ~= place.x or trip.z ~= place.z) and ai.armyOrdersLeft > 0 then
			Walk(unitID, trip, place)
		end
		local isInVain = trip.arrivedAt and now - trip.arrivedAt >= WAIT_FRAMES
		local isCalled = alarm and not alarm.isFar and health >= levelOf[teamID].mend
		if health >= HEALED or isCalled or isInVain then
			inRepair[unitID] = nil
			restsUntil[unitID] = isInVain and health < HEALED and now + REST_FRAMES or nil
			return false
		end
		if isThere and place.turretID then
			AskForRepair(place.turretID, unitID)
		end
		return true
	end

	-- At each visit to an army unit. Returns true while the unit is away for its repair, so that it gets no other order.
	-- When that is over the unit has no group, so it joins those at home in the same visit.
	function ai.SendToRepair(unitID, unitDefID, teamID)
		local mend, army = levelOf[teamID].mend, armies[teamID]
		local group, trip = groupOf[unitID], inRepair[unitID]
		if mend <= 0 or not (group or trip) or ai.slotFrame < (restsUntil[unitID] or 0) then
			return false
		elseif canFly[unitDefID] or metalCost[unitDefID] < LEAST_METAL or (group and group == army.scout) then
			return false
		end
		local health, maxHealth = spGetUnitHealth(unitID)
		---@cast health number
		health = health / maxHealth
		if trip then
			return GoOn(unitID, teamID, trip, health)
		end
		local isAtHome, isMinor = group == army.home, health >= mend
		if health >= max(mend, AT_HOME.HEALTH) or ai.armyOrdersLeft <= 0 then
			return false
		elseif isMinor and not (isAtHome and army.home.state == "gather") then
			return false
		end
		local place = PlaceOf(teamID)
		if isAtHome and not place.turretID then
			return false -- it is there already
		elseif isMinor and place.away >= AT_HOME.PER_TURRET * place.turrets then
			return false
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		if not ai.IsReachable(ai.GroundOf(unitDefID), x, z, place.x, place.z) then
			return false
		end
		ai.LeaveGroup(unitID)
		trip = { teamID = teamID }
		inRepair[unitID], place.away = trip, place.away + 1
		Walk(unitID, trip, place)
		return true
	end
end

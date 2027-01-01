-- repair.lua ------------------------------------------------------------------
-- Damaged army units leave their group, wait where somebody repairs them and come back healed. Repair is free in this game.
-- The dial `mend` tells how damaged a unit has to be.
--  - At home they stand beside a turret for construction. While an attack group is far out, its team also has a forward point
--    halfway, open to all teams of the side as soon as a repairer is there.
--  - Repairers are resurrection bots, constructors and commanders with nothing else to do. Their order never ends, so each
--    one has its time in ai.areaWorkEnds.
--  - With the dial `fieldMend` one of the resurrection bots that only repair goes behind the largest attack group instead, and
--    to that when it waits for its repair where it won a fight.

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
	local REJOINS = true ---@type boolean a healed unit goes back to its attack group, else home

	local FORWARD = {
		DISTANCE = 2500, -- from the base to an attack group that gets a point, math.huge = none
		SHARES = { 0.5, 0.4, 0.3 }, -- of the way to the group, the first safe place
		MOVED = 800, -- half of the way has moved so far: the place is chosen again
		KEEP_FRAMES = 1200, -- after the last group was far out
		COMMANDER_RANGE = 1500, -- of a commander that goes there, 0 = it never does
	}
	local REPAIRER = {
		RADIUS = 500, -- of its work
		THERE_RANGE = 700, -- from the place, as it goes to units inside of the radius
		SAME_RANGE = 250, -- a place that moves less needs no new order
		BOT_FRAMES = 300, -- until a bot looks for wrecks again
		FOLLOW_FRAMES = 90, -- until the one behind a group looks where that is
		WORK_FRAMES = 900, -- of the others, from when they should arrive
		-- One that needs twice its way and so long cannot get there. Then the team has no forward point for a while.
		LATE_FRAMES = 600,
		CLOSED_FRAMES = 3600,
	}
	-- Unfinished gun turrets so near to a free constructor get its help, but not those around a base. RANGE = -1: none.
	local GUN = { RANGE = 1500, BASE_RANGE = 1000 }
	local GIVES_UP_GUNS = true ---@type boolean one that a helper did not get to is left alone

	local max, abs, floor, clamp, distance2d = math.max, math.abs, math.floor, math.clamp, math.distance2d
	local CMD_REPAIR, CMD_MOVE, OPT_ALT, OPT_SHIFT = CMD.REPAIR, CMD.MOVE, CMD.OPT_ALT, CMD.OPT_SHIFT
	local mapSizeX = Game.mapSizeX --[[@as number]]
	local mapSizeZ = Game.mapSizeZ --[[@as number]]
	-- The game refuses the order to help with a building of an ally, see game_disable_assist_ally.lua.
	local helpsAllies = not Spring.GetModOptions().disable_assist_ally_construction

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetUnitHealth = Spring.GetUnitHealth
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetGroundHeight = Spring.GetGroundHeight

	local levelOf, armies, groupOf, inRepair, sites = ai.levelOf, ai.armies, ai.groupOf, ai.inRepair, ai.sites
	local canFly, metalCost, allyTeamOf, areaWorkEnds = ai.canFly, ai.metalCost, ai.allyTeamOf, ai.areaWorkEnds
	local GiveOrderAt, IsReachable, GroundOf = ai.GiveOrderAt, ai.IsReachable, ai.GroundOf
	local IsClosed, IsCovered, menders = ai.IsClosed, ai.IsCovered, ai.menders
	local forwardPoints, commanderHome, aiCommanders = ai.forwardPoints, ai.commanderHome, ai.aiCommanders

	local turretDefIDs = {} ---@type integer[]
	for unitDefID in pairs(ai.isNanoTurret) do -- the engine sorts them
		turretDefIDs[#turretDefIDs + 1] = unitDefID
	end

	-- unitID -> frame. They stay when a unit is gone.
	local restsUntil = {} ---@type table<integer, integer?>
	local placeOf = {} ---@type table<integer, SimpleAIRepairPlace?> by teamID, of its last turn
	local lookAgainAt = {} ---@type table<integer, integer?> teamID -> frame, for its forward point
	-- By unitID. One counts only while its time is that in areaWorkEnds, which goes when the unit dies or does other work.
	local posts = {} ---@type table<integer, SimpleAIRepairPost?>
	-- By unitID, the gun turret that a builder was last sent to. The same goes for its time.
	local helps = {} ---@type table<integer, { site: SimpleAISite, ends: integer }?>

	---@class SimpleAIRepairPlace: SimpleAIPlace
	---@field frame integer turn in which it was chosen
	---@field turretID integer? nil at the rally point
	---@field from SimpleAIPlace the turret or the rally point
	---@field turrets integer finished ones near the main factory
	---@field away integer units of the team that are away for their repair at home

	---@class SimpleAIForwardPoint: SimpleAIPlace
	---@field teamID integer
	---@field isStaffed boolean a repairer is there, or follows it to its new place
	---@field halfX number half of the way to the group when the place was chosen
	---@field halfZ number
	---@field neededAt integer last frame with a group far out, or with units of the team that wait there for the next one
	---@field isUnreached boolean? a repairer was stopped on its way there, see ReleaseStuckBuilder

	---@class SimpleAIRepairPost: SimpleAIPlace where a repairer was sent
	---@field point SimpleAIForwardPoint? nil for home
	---@field ends integer frame until which it does nothing else
	---@field lateAt number frame in which it should be there at the latest
	---@field isThere boolean

	---@alias SimpleAIRepairTurret { unitID: integer, x: number, z: number, distance: number }

	---@class SimpleAIRepairTrip
	---@field teamID integer
	---@field group SimpleAIGroup? the attack group that it left, or those that wait at the forward point
	---@field point SimpleAIForwardPoint? nil for home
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
			if site and distance <= TURRET_RANGE and not spGetUnitIsBeingBuilt(unitID) then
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
		for _, site in ipairs(ai.laneSites[allyTeamOf[teamID]]) do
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
			away = away + (trip.teamID == teamID and not trip.point and 1 or 0)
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

	-- The place of the strongest attack group on land that is far out, and that group.
	---@return SimpleAIPlace?
	---@return SimpleAIGroup?
	local function FarGroup(army)
		local found, most, group = nil, 0, nil ---@type SimpleAIPlace?, number, SimpleAIGroup?
		for _, wave in ipairs(army.waves) do
			local place, isOnLand = wave.centre or wave.place, wave.kind == "land" or wave.kind == "both"
			local isFar = distance2d(place.x, place.z, army.base.x, army.base.z) > FORWARD.DISTANCE
			if isOnLand and isFar and wave.threat > most then
				found, most, group = place, wave.threat, wave
			end
		end
		return found, group
	end

	---@return number? x
	---@return number? z
	local function FindForwardPlace(teamID, base, group)
		for _, share in ipairs(FORWARD.SHARES) do
			local x, z = base.x + (group.x - base.x) * share, base.z + (group.z - base.z) * share
			if IsReachable("land", base.x, base.z, x, z) and ai.IsSafe(x, z, teamID) then
				return x, z
			end
		end
	end

	-- Notes whether a repairer is at the point.
	---@return boolean isInVain none is there, and one is late
	local function CountStaff(point)
		local isStaffed, isLate = false, point.isUnreached or false ---@type boolean, boolean
		for unitID, post in pairs(posts) do -- the order does not matter
			if areaWorkEnds[unitID] ~= post.ends then
				local unitDefID = post.point == point and not post.isThere and spGetUnitDefID(unitID)
				isLate = isLate or (unitDefID and IsClosed(point.teamID, unitDefID, point.x, point.z)) or false
				posts[unitID] = nil
			elseif post.point == point then
				if aiCommanders[unitID] and (ai.commanderRetreats[unitID] or ai.GetAlarm(point.teamID)) then
					areaWorkEnds[unitID], posts[unitID] = ai.slotFrame, nil
				else
					local x, _, z = spGetUnitPosition(unitID)
					---@cast x number
					local isNear = distance2d(x, z, point.x, point.z) <= REPAIRER.THERE_RANGE
					local cmdID = spGetUnitCurrentCommand(unitID)
					post.isThere = (isNear and cmdID == CMD_REPAIR) or (post.isThere and cmdID == CMD_MOVE)
					post.lateAt = post.isThere and math.huge or post.lateAt
					isStaffed, isLate = isStaffed or post.isThere, isLate or ai.slotFrame >= post.lateAt
				end
			end
		end
		point.isStaffed = isStaffed
		return isLate and not isStaffed
	end

	-- The forward point of a team, looked at once per turn. It keeps its place until that is unsafe, the group has gone much
	-- further, or no group is far out any more.
	---@return SimpleAIForwardPoint?
	local function PointOf(teamID)
		local army, point, now = armies[teamID], forwardPoints[teamID], ai.slotFrame
		if not army or now < (lookAgainAt[teamID] or 0) then
			return point
		end
		local isLate, base = point ~= nil and CountStaff(point), army.base
		lookAgainAt[teamID] = now + (isLate and REPAIRER.CLOSED_FRAMES or ai.turnFrames)
		local group = levelOf[teamID].mend > 0 and not isLate and FarGroup(army) or base
		local isFar, halfX, halfZ = group ~= base, (base.x + group.x) / 2, (base.z + group.z) / 2
		local isOver, hasMoved = isLate, false
		if point and not isLate then
			local isUsed = isFar or (army.frontGroup and point.isStaffed)
			point.neededAt = isUsed and now or point.neededAt
			isOver = now - point.neededAt >= FORWARD.KEEP_FRAMES or not ai.IsSafe(point.x, point.z, teamID)
			hasMoved = isFar and distance2d(halfX, halfZ, point.halfX, point.halfZ) > FORWARD.MOVED
		end
		local x, z ---@type number?, number?
		if isFar and (isOver or hasMoved or not point) then
			x, z = FindForwardPlace(teamID, base, group)
		end
		if point and (x or isOver) then
			for unitID, post in pairs(posts) do -- the order does not matter
				if post.point == point then
					areaWorkEnds[unitID], post.ends = now, now
				end
			end
		end
		if x and z then
			point = point or { teamID = teamID, isStaffed = false, neededAt = now, x = x, z = z, halfX = 0, halfZ = 0 }
			point.x, point.z, point.halfX, point.halfZ = x, z, halfX, halfZ -- the same table for those on their way
			point.isUnreached = nil
		elseif isOver then
			point = nil
		end
		forwardPoints[teamID] = point
		return point
	end

	-- The nearest one of its side with a repairer that a unit can get to, nil when its home is nearer.
	---@return SimpleAIForwardPoint?
	local function NearestPoint(teamID, ground, x, z)
		local home, nearest = PlaceOf(teamID), nil ---@type SimpleAIRepairPlace, SimpleAIForwardPoint?
		local least = distance2d(x, z, home.x, home.z)
		for _, otherID in ipairs(ai.SimpleAITeamIDs) do
			local point = allyTeamOf[otherID] == allyTeamOf[teamID] and PointOf(otherID)
			if point and point.isStaffed then
				local distance = distance2d(x, z, point.x, point.z)
				if distance < least and IsReachable(ground, x, z, point.x, point.z) then
					nearest, least = point, distance
				end
			end
		end
		return nearest
	end

	-- A commander goes only where nobody else repairs, and while nothing threatens its base.
	local function MayCommanderGo(unitID, teamID, point, x, z)
		local home = commanderHome[teamID]
		local staysHome = ai.IsCareful(teamID) or home ~= ai.commanderStart[teamID]
		if
			ai.commanderRetreats[unitID]
			or ai.GetAlarm(teamID)
			or distance2d(x, z, point.x, point.z) > FORWARD.COMMANDER_RANGE
			or (staysHome and not ai.IsNearHome(home, point.x, point.z))
		then
			return false
		end
		for otherID, post in pairs(posts) do -- the order does not matter
			if post.point == point and otherID ~= unitID and areaWorkEnds[otherID] == post.ends then
				return false
			end
		end
		return true
	end

	-- Whether the bot is the one that goes behind a group. Another one that only repairs has to be left, for the forward point.
	local function IsFollower(unitID, teamID, army)
		local hasOther = false
		for otherID, ownerID in pairs(menders) do -- the order does not matter
			hasOther = hasOther or (ownerID == teamID and otherID ~= unitID)
		end
		local isTaken = army.follower and army.follower ~= unitID and menders[army.follower] == teamID
		if isTaken or not hasOther then
			army.follower = isTaken and army.follower or nil
			return false
		end
		army.follower = unitID
		return true
	end

	-- Where the bot should be that follows a group: behind it, or with it while it waits for its repair. Only where nobody
	-- threatens it, or behind enough of its own side.
	---@return SimpleAIPlace?
	local function PlaceBehind(unitID, unitDefID, teamID)
		local army = armies[teamID]
		if not army or levelOf[teamID].fieldMend <= 0 or menders[unitID] ~= teamID then
			return
		elseif not IsFollower(unitID, teamID, army) then
			return
		end
		local waiting, _, group = ai.WaitingGroup(teamID), FarGroup(army)
		local place = waiting and waiting.goal or (group and group.rear)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local canGo = place
			and IsReachable(GroundOf(unitDefID), x, z, place.x, place.z)
			and not IsClosed(teamID, unitDefID, place.x, place.z)
			and (ai.IsSafe(place.x, place.z, teamID) or IsCovered(place.x, place.z, teamID))
		return canGo and place or nil
	end

	-- For a builder with nothing else to do: to the forward point of its team, else home, or behind a group. Constructors
	-- first help to build a gun turret. Returns false only for a commander. One that is there already goes on.
	function ai.SendRepairer(unitID, unitDefID, teamID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local point, post, isCommander = PointOf(teamID), posts[unitID], aiCommanders[unitID] ~= nil
		local isClosed = point and IsClosed(teamID, unitDefID, point.x, point.z)
		if point and isClosed and post and post.point == point and not post.isThere then
			point.isUnreached = true -- by this one
		end
		local canGo = point and not isClosed and IsReachable(GroundOf(unitDefID), x, z, point.x, point.z)
		point = canGo and point or nil
		if isCommander and not (point and MayCommanderGo(unitID, teamID, point, x, z)) then
			return false
		end
		local behind, placeX, placeZ = PlaceBehind(unitID, unitDefID, teamID), nil, nil ---@type any, any, any
		if behind then
			point, placeX, placeZ = nil, behind.x, behind.z
		elseif point then
			placeX, placeZ = point.x, point.z
		else
			placeX, placeZ = ai.RepairPlace(teamID)
		end
		local isAtWork = post
			and areaWorkEnds[unitID] == post.ends
			and post.point == point
			and distance2d(post.x, post.z, placeX, placeZ) <= REPAIRER.SAME_RANGE
			and spGetUnitCurrentCommand(unitID, -1) == CMD_REPAIR
		local isBusy = isAtWork and Spring.GetUnitWorkerTask(unitID)
		if not (isCommander or isBusy) and ai.HelpWithGun(unitID, unitDefID, teamID) then
			return true
		end

		local distance = distance2d(x, z, placeX, placeZ)
		local wayFrames = floor(30 * distance / ai.speedOf[unitDefID])
		local frames = ai.canResurrect[unitDefID] and REPAIRER.BOT_FRAMES or wayFrames + REPAIRER.WORK_FRAMES
		frames = behind and REPAIRER.FOLLOW_FRAMES or frames
		if not (isAtWork and post) then
			-- Without META the order also helps to finish what is under construction there.
			local y, isAway = spGetGroundHeight(placeX, placeZ), distance > REPAIRER.RADIUS
			if isAway then
				GiveOrderAt(unitID, CMD_MOVE, placeX, y, placeZ, nil, 0)
			end
			local options = isAway and OPT_ALT + OPT_SHIFT or OPT_ALT
			GiveOrderAt(unitID, CMD_REPAIR, placeX, y, placeZ, REPAIRER.RADIUS, options)
			local isFollowing = post ~= nil and post.point == point and post.isThere
			local lateAt = ai.slotFrame + 2 * wayFrames + REPAIRER.LATE_FRAMES
			post = { x = placeX, z = placeZ, point = point, ends = 0, lateAt = lateAt, isThere = isFollowing }
			posts[unitID] = post
		end
		post.ends = ai.slotFrame + frames
		areaWorkEnds[unitID] = post.ends
		return true
	end

	local function IsNearBase(allyTeamID, x, z)
		for _, teamID in ipairs(Spring.GetTeamList(allyTeamID) or {}) do
			local base = ai.BaseOf(teamID)
			if distance2d(x, z, base.x, base.z) <= GUN.BASE_RANGE then
				return true
			end
		end
		return false
	end

	-- A builder that is free again, but not at work at the turret that it was sent to, cannot get there, as up a cliff. Nobody
	-- is sent to that one any more.
	local function GiveUpGun(unitID)
		local help = helps[unitID]
		helps[unitID] = nil
		if GIVES_UP_GUNS and help and areaWorkEnds[unitID] == help.ends and not Spring.GetUnitWorkerTask(unitID) then
			local gunID = help.site.unitID --[[@as integer]]
			if ai.gunSites[gunID] == help.site then -- the ID can be another one's by now
				ai.gunSites[gunID] = nil
			end
		end
	end

	-- Sends a free builder to the nearest unfinished gun turret of its side that stands beyond the bases, where it is safe.
	function ai.HelpWithGun(unitID, unitDefID, teamID)
		if not next(ai.gunSites) or UnitDefs[unitDefID].canAssist == false then -- as every resurrection bot
			return false
		end
		GiveUpGun(unitID)
		ai.queriesLeft = ai.queriesLeft - 1
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local allyTeamID, gunID, least = allyTeamOf[teamID], nil, GUN.RANGE ---@type integer, integer?, number
		for otherID, site in pairs(ai.gunSites) do -- the nearest one, or the lower ID
			local distance = distance2d(x, z, site.x, site.z)
			if sites[otherID] ~= site then
				ai.gunSites[otherID] = nil
			elseif site.allyTeamID == allyTeamID and not spGetUnitIsBeingBuilt(otherID) then
				ai.gunSites[otherID] = nil
			elseif
				site.allyTeamID == allyTeamID
				and (distance < least or (distance == least and otherID < (gunID or math.huge)))
				and (helpsAllies or Spring.GetUnitTeam(otherID) == teamID)
				and not IsNearBase(allyTeamID, site.x, site.z)
				and ai.IsSafe(site.x, site.z, teamID)
				and IsReachable(GroundOf(unitDefID), x, z, site.x, site.z)
				and not IsClosed(teamID, unitDefID, site.x, site.z)
			then
				gunID, least = otherID, distance
			end
		end
		if not gunID then
			return false
		end
		local cmdID, _, _, targetID = spGetUnitCurrentCommand(unitID)
		if cmdID ~= CMD_REPAIR or targetID ~= gunID then
			spGiveOrderToUnit(unitID, CMD_REPAIR, gunID, 0)
		end
		posts[unitID] = nil
		local ends = ai.slotFrame + floor(30 * least / ai.speedOf[unitDefID]) + REPAIRER.WORK_FRAMES ---@type integer
		local site = ai.gunSites[gunID] --[[@as SimpleAISite]]
		areaWorkEnds[unitID], helps[unitID] = ends, { site = site, ends = ends }
		return true
	end

	-- Each unit a little apart, by its ID, as those with the same place push each other.
	local function Walk(unitID, trip, place)
		trip.x, trip.z, trip.sentAt = place.x, place.z, ai.slotFrame
		ai.armyOrdersLeft = ai.armyOrdersLeft - 1
		local x = clamp(place.x + (unitID % 5 - 2) * SPREAD, 0, mapSizeX - 1)
		local z = clamp(place.z + (floor(unitID / 5) % 5 - 2) * SPREAD, 0, mapSizeZ - 1)
		GiveOrderAt(unitID, CMD_MOVE, x, spGetGroundHeight(x, z), z, nil, 0)
	end

	-- By itself the turret would rather help the factory. With a place and a radius the order ends when the unit leaves,
	-- otherwise only when it has all its health. The turret was chosen earlier in the turn and can be gone since then.
	local function AskForRepair(turretID, unitID)
		local x, y, z = spGetUnitPosition(turretID)
		local cmdID, _, _, targetID = spGetUnitCurrentCommand(turretID)
		if not x or (cmdID == CMD_REPAIR and inRepair[targetID]) or ai.armyOrdersLeft <= 0 then
			return
		end
		ai.armyOrdersLeft = ai.armyOrdersLeft - 1
		local radius = ai.buildDistance[spGetUnitDefID(turretID)] - ENGINE_SLACK
		spGiveOrderToUnit(turretID, CMD_REPAIR, { unitID, x, y, z, radius }, 0)
		ai.StartNanoTurret(turretID, OPT_SHIFT)
	end

	-- Of a unit that is away. Returns false when it is over.
	local function GoOn(unitID, unitDefID, teamID, trip, health)
		local point, now, alarm = trip.point, ai.slotFrame, ai.GetAlarm(teamID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		-- On the way another place can get nearer, and a point can close or lose its repairer.
		if not trip.arrivedAt or (point and not (PointOf(point.teamID) == point and point.isStaffed)) then
			point = NearestPoint(teamID, GroundOf(unitDefID), x, z)
			trip.arrivedAt = point == trip.point and trip.arrivedAt or nil
			trip.point = point
		end
		local home = PlaceOf(teamID)
		local place, from = point or home, point or home.from
		local isThere = distance2d(x, z, from.x, from.z) <= ARRIVED_RANGE
		local hasStopped = not isThere and Spring.GetUnitCommandCount(unitID) == 0
		if not trip.arrivedAt and (isThere or hasStopped) then -- or as near as it can get
			trip.arrivedAt = now
		end
		local isStranded = hasStopped and now - trip.sentAt >= WALK_AGAIN_FRAMES
		if (isStranded or trip.x ~= place.x or trip.z ~= place.z) and ai.armyOrdersLeft > 0 then
			Walk(unitID, trip, place)
		end
		local isInVain = trip.arrivedAt and now - trip.arrivedAt >= WAIT_FRAMES
		local isCalled = alarm and not (alarm.isFar or point) and health >= levelOf[teamID].mend
		if health >= HEALED or isCalled or isInVain then
			inRepair[unitID] = nil
			restsUntil[unitID] = isInVain and health < HEALED and now + REST_FRAMES or nil
			if REJOINS and trip.group and health >= HEALED then
				ai.RejoinGroup(unitID, unitDefID, trip.group, point ~= nil)
			end
			return false
		end
		if isThere and not point and home.turretID then
			AskForRepair(home.turretID, unitID)
		end
		return true
	end

	-- At each visit to an army unit. Returns true while the unit is away for its repair, so that it gets no other order.
	-- When that is over it is back in its attack group, or it has no group and joins those at home in the same visit.
	function ai.SendToRepair(unitID, unitDefID, teamID)
		local mend, army = levelOf[teamID].mend, armies[teamID]
		local group, trip = groupOf[unitID], inRepair[unitID]
		if mend <= 0 or not (group or trip) or ai.slotFrame < (restsUntil[unitID] or 0) then
			return false
		elseif canFly[unitDefID] or metalCost[unitDefID] < LEAST_METAL or (group and group == army.scout) then
			return false
		elseif group and group.mendsUntil then
			return false -- the bot comes to it
		elseif group and group.isInContact then -- most of those that turn round in a fight die
			mend = math.min(mend, levelOf[teamID].mendInFight)
		end
		PointOf(teamID) -- once per turn whoever is damaged, so that repairers leave it when it closes
		local health, maxHealth = spGetUnitHealth(unitID)
		---@cast health number
		health = health / maxHealth
		if trip then
			return GoOn(unitID, unitDefID, teamID, trip, health)
		end
		local isAtHome, isMinor = group == army.home, health >= mend
		local isQuiet = army.home.state == "gather" and not army.home.isWaiting -- GoOn ends the repair in an alarm
		if health >= max(mend, AT_HOME.HEALTH) or ai.armyOrdersLeft <= 0 then
			return false
		elseif isMinor and not (isAtHome and isQuiet) then
			return false
		end
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		local home, ground = PlaceOf(teamID), GroundOf(unitDefID)
		local point = not isMinor and NearestPoint(teamID, ground, x, z) or nil
		if isAtHome and not (point or home.turretID) then
			return false -- it is there already
		elseif isMinor and home.away >= AT_HOME.PER_TURRET * home.turrets then
			return false
		elseif not (point or IsReachable(ground, x, z, home.x, home.z)) then
			return false
		end
		ai.LeaveGroup(unitID)
		local isOut = group and (group == army.frontGroup or table.contains(army.waves, group))
		trip = { teamID = teamID, group = isOut and group or nil, point = point }
		inRepair[unitID], home.away = trip, home.away + (point and 0 or 1)
		Walk(unitID, trip, point or home)
		return true
	end
end

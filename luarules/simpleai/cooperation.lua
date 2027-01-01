-- cooperation.lua -------------------------------------------------------------
-- How the teams of a side get to tech level 2 together: one of them builds the factory, the others pay a share, and it gives
-- each of them a constructor. Human allies and other AIs pay nothing and get one, too. The dials `fund` and `gift` tell who
-- takes part. With the dial `techRole` that team stays one for T2 and the economy as long as it has the factory, see
-- techer.lua. The others follow later with a factory of their own, one after the other.
-- A team at sea, or with the dial `leadT2` one far ahead, has a plan of its own instead, in which it saves for the factory alone.

---@param ai SimpleAIContext
return function(ai)
	-- A side looks every LOOK_FRAMES whether the mean income of its teams pays for the factory within PAY_SECONDS. With less the
	-- team that builds it is too poor to keep what it has meanwhile. A plan ends after MOST_FRAMES, or BEGUN_FRAMES later while
	-- the factory is under construction. The next one comes after PAUSE_FRAMES, or after BROKEN_FRAMES when the team that
	-- builds the factory was lost, or the factory. After each one in a row that ended without a factory the pause is
	-- FAILED_FACTOR times as long, and the team that saved in vain is left out for that much longer still.
	local PLAN = {
		LOOK_FRAMES = 300,
		PAY_SECONDS = 125,
		-- The safest team builds it: the furthest from the enemy's starts. Less than SAFE_STEP counts as equally far, and of
		-- these one in the middle of the line and behind most allies comes first. 0 = by distance and income. When only others
		-- are ready, the side waits up to SAFE_WAIT frames for the safest one.
		SAFE_STEP = 1000, ---@type number
		SAFE_WAIT = 1800,
		TEAMS = 4, -- for each factory
		CONSTRUCTORS = 4, -- that a team has before it builds one, besides a T1 factory whose constructors can begin it
		NANO_TURRETS = 1,
		ANY_KIND = true, ---@type boolean the one from which most metal spots can be reached, false = one like a T1 factory of the team
		SOLO = true, ---@type boolean a team for which that is a shipyard, or that is cut off, builds its own, whatever its `fund` is
		CUT_OFF = true, ---@type boolean one whose army cannot get to the enemy on land is for ships first, if they have a metal spot
		-- The armies of a side must be as strong as this share of the enemy units it knows before it begins to save, 0 = any
		-- army will do. They need so much metal, and the enemy was seen within so many frames.
		ARMY_SHARE = 1,
		LEAST_ARMY = 1000,
		LOOKED_LATELY = 3600,
		MOST_FRAMES = 10800,
		BEGUN_FRAMES = 3600,
		PAUSE_FRAMES = 9000,
		BROKEN_FRAMES = 1800,
		FAILED_FACTOR = 2, -- 1 = each pause is the same, and nobody is left out
	}
	-- Of the factory: the best one that the side can build.
	local KIND_RANKS = { land = 1, water = 2, hover = 3, air = 4 } ---@type table<string, integer>
	-- The metal spots that count for that, around the base. They are counted anew after FRAMES, or after NO_PLACE_FRAMES when a
	-- factory found no place. So many cost as much as one engine query of a builder.
	local SPOTS = { RANGE = 4000, FRAMES = 9000, NO_PLACE_FRAMES = 36000, PER_QUERY = 10 }
	local ALARM_RANGE = 1500 -- of enemies from the base of a team, as those near an ally or an outpost change nothing here

	-- A team keeps LEAST_METAL, and sends nothing where the game taxes more than MOST_TAX. It sends the ENERGY share of its
	-- energy income while its storage is fuller than GIVER_ENERGY and that of the other emptier than TAKER_ENERGY.
	-- LEAST_METAL is what an extractor costs, so its builders go on. What it could not send it owes, up to MOST_OWED, and while
	-- it owes more than HOLD its T1 factories begin no army unit, or its stock would never rise. 0 = it owes nothing. That ends
	-- while the armies of the side are weaker than HOLD_SHARE of the enemy units it knows, 0 = it never does. Its share is
	-- WHILE_BUILT times as much while the factory is under construction.
	local FUND = {
		LEAST_METAL = 50,
		MOST_TAX = 0.3,
		ENERGY = 0.2,
		GIVER_ENERGY = 0.6,
		TAKER_ENERGY = 0.4,
		MOST_OWED = 300,
		HOLD = 60,
		HOLD_SHARE = 1,
		WHILE_BUILT = 1.4,
	}
	-- A team that was given a constructor builds a factory of its own once it has so many of the best extractors and its side
	-- may begin a plan. It makes army until that is finished, and then plays like the first one. One team at a time.
	local FOLLOW = {
		ON = true, ---@type boolean
		EXTRACTORS = 2,
	}
	local EASY_TAX, EASY_TAX_WAIT_FRAMES = 0.3, 900 -- of the mod option easytax: a given constructor cannot build that long

	-- Extractors in a row for which the factories of a team wait that was given a T2 constructor, 0 = none, and of the team
	-- that makes those.
	local UPGRADES_HELD, TECHER_UPGRADES_HELD = 1, 2

	-- A constructor for a human or for another AI walks to its base first. It changes hands this near, or never. It gets there
	-- with orders to replace so many of the nearest T1 extractors within RANGE of that base.
	local WALK = { NEAR = 500, FRAMES = 5400, UPGRADES = 4, RANGE = 2000 }
	-- Who gets one first. The teams of SimpleAI come before all of these.
	local GIFT_RANKS = { human = 1, otherAI = 2 }

	---@class SimpleAIAdvancedPlan of a side, in ai.advancedPlans, or of one team, in ai.soloPlans. Its tables are by teamID.
	---@field makers integer[] teamIDs of those that build a factory
	---@field since integer frame in which they were chosen
	---@field makerOf table<integer, integer> of every team that takes part, for a maker itself
	---@field kindOf table<integer, string> of a maker, the kind of the factory that it builds
	---@field hadFactory table<integer, boolean> of a maker
	---@field saves table<integer, boolean> true for a maker until its factory is finished
	---@field unfinished table<integer, integer?> the factory of a maker, unitID
	---@field given table<integer, true?> true for a team that got its constructor or could not take it
	---@field isLead boolean? of one team that is far ahead, which gives it up when it is not ahead any more
	---@field isFollower boolean? of one team whose side has T2 already, which goes on with its army

	---@class SimpleAIGiftWalk of a constructor, in ai.giftWalks
	---@field receiverID integer
	---@field x number
	---@field z number
	---@field ends integer frame

	local CMD_MOVE, CMD_STOP = CMD.MOVE, CMD.STOP
	local floor, max, min, distance2d = math.floor, math.max, math.min, math.distance2d

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetTeamInfo = Spring.GetTeamInfo
	local spGetTeamResources = Spring.GetTeamResources
	local spGetTeamRulesParam = Spring.GetTeamRulesParam
	local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitTeam = Spring.GetUnitTeam
	local spShareTeamResource = Spring.ShareTeamResource
	local spTransferUnit = Spring.TransferUnit
	local spUseTeamResource = Spring.UseTeamResource

	local teams, levelOf, allyTeamOf, SimpleAITeamIDs = ai.teams, ai.levelOf, ai.allyTeamOf, ai.SimpleAITeamIDs
	local SimpleFactories, isAdvancedFactory, factoryKind = ai.SimpleFactories, ai.isAdvancedFactory, ai.factoryKind
	local constructorOf, isAdvancedConstructor, BuildOptions =
		ai.constructorOf, ai.isAdvancedConstructor, ai.BuildOptions
	local SimpleExtractorDefs, metalCost, sites = ai.SimpleExtractorDefs, ai.metalCost, ai.sites
	local advancedPlans, soloPlans, giftWalks, areaWorkEnds =
		ai.advancedPlans, ai.soloPlans, ai.giftWalks, ai.areaWorkEnds
	local GetAlarm, BaseOf, FitsDepth, techers = ai.GetAlarm, ai.BaseOf, ai.FitsDepth, ai.techers

	-- An engine transfer asks for no tax, so it is paid here like a player's.
	local modOptions = Spring.GetModOptions()
	local isSharingOff = modOptions.disable_unit_sharing --[[@as boolean?]]
	local tax = modOptions.easytax and EASY_TAX or modOptions.tax_resource_sharing_amount or 0 ---@type number

	-- By teamID, also of a human whose player has left. Nil for Gaia, raptors and scavengers.
	local giftRank = {} ---@type table<integer, integer?>
	for teamID in pairs(allyTeamOf) do
		if teamID ~= Spring.GetGaiaTeamID() and not BAR.Utilities.IsPvETeam(teamID) then
			local isAI = select(4, spGetTeamInfo(teamID, false)) or (Spring.GetTeamLuaAI(teamID) or "") ~= ""
			giftRank[teamID] = isAI and GIFT_RANKS.otherAI or GIFT_RANKS.human
		end
	end

	---@param IsWanted fun(unitDefID: integer): boolean?
	local function ListOf(defs, IsWanted)
		local list = {} ---@type integer[] the order does not matter
		for unitDefID in pairs(defs) do
			list[#list + 1] = IsWanted(unitDefID) and unitDefID or nil
		end
		return list
	end
	local function IsTrue()
		return true
	end
	local factoryDefs = ListOf(ai.SimpleFactoriesDefs, IsTrue)
	local advancedConstructorDefs = ListOf(isAdvancedConstructor, IsTrue)
	local advancedFactoryDefs = ListOf(isAdvancedFactory, function(unitDefID)
		return isAdvancedFactory[unitDefID]
	end)
	-- A lab makes T2 constructors, which an experimental factory does not.
	local function IsLab(factoryDefID)
		local constructorDefID = constructorOf[factoryDefID]
		return isAdvancedFactory[factoryDefID] and constructorDefID and isAdvancedConstructor[constructorDefID]
	end
	local labDefs = ListOf(isAdvancedFactory, IsLab)
	local bestYield = 0 ---@type number of an extractor
	for _, constructorDefID in ipairs(advancedConstructorDefs) do
		for _, extractorDefID in ipairs(BuildOptions[constructorDefID].extractors) do
			bestYield = max(bestYield, SimpleExtractorDefs[extractorDefID])
		end
	end
	local plainExtractorDefs = ListOf(SimpleExtractorDefs, function(unitDefID)
		return SimpleExtractorDefs[unitDefID] < bestYield
	end)
	local bestExtractorDefs = ListOf(SimpleExtractorDefs, function(unitDefID)
		return SimpleExtractorDefs[unitDefID] >= bestYield
	end)

	-- Of each of the two lists of plans, by allyTeamID and by teamID: the frame of the next look, and how many plans in a row
	-- ended without a lab.
	local lookAt = { [advancedPlans] = {}, [soloPlans] = {} } ---@type table<table, table<integer, integer?>>
	local failures = { [advancedPlans] = {}, [soloPlans] = {} } ---@type table<table, table<integer, integer?>>
	local given = {} ---@type table<integer, table<integer, true?>?> by allyTeamID, of its last plan
	local leftOutUntil = {} ---@type table<integer, integer?> by teamID, frame until which it builds no lab by a plan
	local readySince = {} ---@type table<integer, integer?> by allyTeamID, frame since which it waits for its safest team
	-- By teamID, and by constructor: the metal spots around that base on which it can build its best extractor. A team is cut
	-- off when no way on land leads from there to the enemy.
	---@type table<integer, { x: number, z: number, ends: number, counts: table<integer, integer?>, isCutOff: boolean }?>
	local spotsOf = {}
	local wasGifted = {} ---@type table<integer, true?> by teamID of a human or another AI, one try for the whole game
	local kept = {} ---@type table<integer, integer?> by teamID, the T2 constructor that the team does not give away
	local waitsUntil = {} ---@type table<integer, integer?> by unitID, frame until which a given constructor cannot build
	-- By teamID, of those that were given a T2 constructor: the last upgrade that their factories wait for.
	local upgrades = {} ---@type table<integer, { count: integer, builderID: integer?, defID: integer? }?>
	local owed = {} ---@type table<integer, number?> by teamID, metal of its share that it did not have
	local holdsArmy = {} ---@type table<integer, boolean?> by teamID, of those that owe too much for more T1 army

	local function IsDead(teamID)
		return select(3, spGetTeamInfo(teamID, false))
	end

	-- The game refuses units for a team while nobody is at its controls or runs its AI, see cmd_idle_players.lua.
	local function IsAway(teamID)
		return spGetTeamRulesParam(teamID, "numActivePlayers") == 0
	end

	local function IsPlayed(teamID) -- by SimpleAI
		return levelOf[teamID] ~= nil
	end

	local function TakesPart(teamID)
		return IsPlayed(teamID) and levelOf[teamID].fund > 0 and not IsDead(teamID)
	end

	local function HasBaseAlarm(teamID)
		local alarm = GetAlarm(teamID)
		if not alarm then
			return false
		end
		local base = BaseOf(teamID)
		return distance2d(alarm.x, alarm.z, base.x, base.z) <= ALARM_RANGE
	end

	local function OwnIncome(teamID)
		return teams[teamID].metalIncome - teams[teamID].receivedIncome
	end

	-- Also one under construction.
	local function HasLab(teamID)
		for factoryDefID, count in pairs(SimpleFactories[teamID]) do -- the order does not matter
			if count > 0 and IsLab(factoryDefID) then
				return true
			end
		end
		return false
	end

	local function CountFinished(teamID, defs)
		local units, count = spGetTeamUnitsByDefs(teamID, defs), 0
		for i = 1, #units do
			count = count + (spGetUnitIsBeingBuilt(units[i]) and 0 or 1)
		end
		return count
	end

	-- Of a side on which more than one team of SimpleAI takes part.
	local function HasPartner(teamID)
		for _, otherID in ipairs(SimpleAITeamIDs) do
			if otherID ~= teamID and allyTeamOf[otherID] == allyTeamOf[teamID] and TakesPart(otherID) then
				return true
			end
		end
		return false
	end

	-- For a human or another AI any T2 factory will do.
	function ai.HasAdvanced(teamID)
		if #spGetTeamUnitsByDefs(teamID, advancedConstructorDefs) > 0 then
			return true
		end
		local factories = spGetTeamUnitsByDefs(teamID, IsPlayed(teamID) and labDefs or advancedFactoryDefs)
		for i = 1, #factories do
			local isBeingBuilt, progress = spGetUnitIsBeingBuilt(factories[i])
			if not isBeingBuilt or progress > 0.5 then
				return true
			end
		end
		return false
	end

	-- The counts for the base where it is now.
	local function SpotsAround(teamID)
		local base, spots = BaseOf(teamID), spotsOf[teamID] ---@type any, any
		if not spots or ai.slotFrame >= spots.ends or spots.x ~= base.x or spots.z ~= base.z then
			local starts = ai.EnemyStarts(teamID)
			local hasWay = not PLAN.CUT_OFF or #starts == 0
			for _, start in ipairs(starts) do
				hasWay = hasWay or ai.IsReachable("land", base.x, base.z, start.x, start.z)
			end
			spots = { x = base.x, z = base.z, ends = ai.slotFrame + SPOTS.FRAMES, counts = {}, isCutOff = not hasWay }
			spotsOf[teamID] = spots
		end
		return spots
	end

	-- Whether the constructor can get near the metal spot and its best extractors suit the depth there.
	---@param spot any
	---@param constructorDefID integer
	---@param best number what they extract
	---@param base any
	local function CanUseSpot(spot, constructorDefID, best, base)
		local height = spGetGroundHeight(spot.x, spot.z)
		local reach = ai.buildDistance[constructorDefID] --[[@as number]]
		for _, extractorDefID in ipairs(BuildOptions[constructorDefID].extractors) do
			if SimpleExtractorDefs[extractorDefID] == best and FitsDepth(extractorDefID, height) then
				return ai.CanStandNear(constructorDefID, spot.x, spot.z, reach, base.x, base.z)
			end
		end
		return false
	end

	---@return integer count
	local function SpotsFor(teamID, constructorDefID)
		local spots, best, count = SpotsAround(teamID), 0, 0 ---@type any, number, integer
		if spots.counts[constructorDefID] then
			return spots.counts[constructorDefID]
		end
		for _, extractorDefID in ipairs(BuildOptions[constructorDefID].extractors) do
			best = max(best, SimpleExtractorDefs[extractorDefID])
		end
		local metalSpots = GG.resource_spot_finder and GG.resource_spot_finder.metalSpotsList or {}
		for i = 1, #metalSpots do
			local spot = metalSpots[i]
			local isNear = distance2d(spot.x, spot.z, spots.x, spots.z) <= SPOTS.RANGE
			count = count + (isNear and CanUseSpot(spot, constructorDefID, best, spots) and 1 or 0)
		end
		ai.queriesLeft = ai.queriesLeft - #metalSpots / SPOTS.PER_QUERY
		spots.counts[constructorDefID] = count
		return count
	end

	---@param a number[] of the same length as b
	local function IsBefore(a, b)
		for i = 1, #a do
			if a[i] ~= b[i] then
				return a[i] < b[i]
			end
		end
		return false
	end

	-- The T2 factory that constructors of the team can build, of any kind: a shipyard for a team that is cut off, else that
	-- whose own constructor can use the most metal spots near the base. Of several one of the same kind as the T1 factory, then
	-- of the best kind, then the cheapest. Aircraft could use all of them, but come last, as they starve the economy.
	---@return integer? unitDefID
	---@return string kind
	local function AdvancedFactoryFor(teamID)
		local buildBlocking = GG.BuildBlocking
		local isLikePlain, anyKind, isMixed = {}, nil, false ---@type table<integer, boolean?>, string?, boolean
		for factoryDefID, count in pairs(SimpleFactories[teamID]) do -- the order does not matter
			local plainKind, constructorDefID = factoryKind[factoryDefID], constructorOf[factoryDefID]
			local isPlain = count > 0 and constructorDefID and not isAdvancedFactory[factoryDefID]
			for _, optionDefID in ipairs(isPlain and BuildOptions[constructorDefID].factories or {}) do
				local kind = factoryKind[optionDefID]
				local isPossible = IsLab(optionDefID)
					and (PLAN.ANY_KIND or kind == plainKind)
					and not (buildBlocking and buildBlocking.IsUnitBlocked(optionDefID, teamID, constructorDefID))
				if isPossible then
					isLikePlain[optionDefID] = isLikePlain[optionDefID] or kind == plainKind
					anyKind = anyKind or kind
					isMixed = isMixed or (PLAN.ANY_KIND and kind ~= anyKind)
				end
			end
		end
		local best, bestOrder = nil, nil ---@type integer?, number[]?
		for labDefID, isLike in pairs(isLikePlain) do -- the order does not matter
			local kind = factoryKind[labDefID]
			local spots = 0 ---@type number
			if isMixed then -- -1 after a search without a place, see NoticeNoPlace
				spots = kind == "air" and -2 or SpotsFor(teamID, constructorOf[labDefID])
			end
			local isForSea = kind == "water" and spots > 0 and SpotsAround(teamID).isCutOff
			spots = isForSea and math.huge or spots
			local order = { -spots, isLike and 0 or 1, KIND_RANKS[kind], metalCost[labDefID], labDefID }
			if not bestOrder or IsBefore(order, bestOrder) then
				best, bestOrder = labDefID, order
			end
		end
		return best, best and factoryKind[best] or "none"
	end

	local function IsAtSea(teamID)
		return PLAN.SOLO and (SpotsAround(teamID).isCutOff or select(2, AdvancedFactoryFor(teamID)) == "water")
	end

	-- A team that gets to T2 alone takes no part in the plan of its side.
	---@return SimpleAIAdvancedPlan?
	local function PlanOf(teamID)
		return soloPlans[teamID] or advancedPlans[allyTeamOf[teamID]]
	end

	---@param plansOf table<integer, SimpleAIAdvancedPlan?> ai.advancedPlans or ai.soloPlans
	---@param key integer allyTeamID or teamID
	local function EndPlan(plansOf, key, frames)
		plansOf[key], lookAt[plansOf][key] = nil, ai.slotFrame + frames
	end

	-- Of a plan whose time is over, or whose lab finds no place.
	local function EndLatePlan(plansOf, key)
		local plan, frames = plansOf[key], PLAN.PAUSE_FRAMES ---@type any, number
		local makers, failed = plan.makers, failures[plansOf][key] or 0
		if not table.any(makers, HasLab) then
			frames, failures[plansOf][key] = frames * PLAN.FAILED_FACTOR ^ failed, failed + 1
		end
		for _, makerID in ipairs(makers) do
			leftOutUntil[makerID] = not HasLab(makerID) and ai.slotFrame + PLAN.FAILED_FACTOR * frames or nil
		end
		EndPlan(plansOf, key, frames)
	end

	-- After a search without a place a lab of another kind comes first, but never one for aircraft.
	local function NoticeNoPlace(teamID)
		local labDefID, spots = AdvancedFactoryFor(teamID), SpotsAround(teamID)
		if labDefID then
			spots.counts[constructorOf[labDefID]], spots.ends = -1, ai.slotFrame + SPOTS.NO_PLACE_FRAMES
		end
	end

	-- Whether the army holds so many times what is known of the enemy. One that nobody has looked at can be of any strength.
	local function IsEnough(teamID, strength, times)
		if strength < PLAN.LEAST_ARMY then
			return false
		end
		local known, seenAt = ai.KnownMobile(teamID)
		return strength >= times * known and ai.slotFrame - seenAt <= PLAN.LOOKED_LATELY
	end

	-- Whether the side can spare the metal for a factory.
	local function IsSideStrong(teamID)
		return PLAN.ARMY_SHARE <= 0 or IsEnough(teamID, ai.SideStrength(teamID), PLAN.ARMY_SHARE)
	end

	-- Teams with a factory of tech level 2 first, then the safest ones, then those with a high income.
	---@param candidates integer[] teamIDs
	---@param highest number income of a team
	local function SortBySafety(candidates, highest)
		local orders, furthest = {}, 0 ---@type table<integer, number[]>, number
		for _, teamID in ipairs(candidates) do
			local distance, isAtEnd, guards = ai.SafetyOf(teamID)
			furthest = max(furthest, distance)
			orders[teamID] =
				{ HasLab(teamID) and 0 or 1, distance, isAtEnd and 1 or 0, -guards, -OwnIncome(teamID), teamID }
		end
		for teamID, order in pairs(orders) do -- the order does not matter
			local distance = order[2] --[[@as number]]
			if PLAN.SAFE_STEP > 0 then
				order[2] = floor((furthest - distance) / PLAN.SAFE_STEP)
			else
				local farness = distance / distance2d(0, 0, Game.mapSizeX, Game.mapSizeZ)
				orders[teamID] = { order[1], -farness - OwnIncome(teamID) / highest, teamID }
			end
		end
		table.sort(candidates, function(a, b)
			return IsBefore(orders[a], orders[b])
		end)
	end

	-- Whether a side still waits for one of its safest teams, which could build the factory but is not ready. Others are.
	---@param candidates integer[] the safest one first
	local function WaitsForSafest(allyTeamID, candidates, isReady, most)
		local hasReady, hasUnready = false, false
		for i, teamID in ipairs(candidates) do
			hasReady = hasReady or isReady[teamID]
			hasUnready = hasUnready or (i <= most and not isReady[teamID])
		end
		local since = hasReady and hasUnready and (readySince[allyTeamID] or ai.slotFrame) or nil
		readySince[allyTeamID] = since
		return since ~= nil and ai.slotFrame - since < PLAN.SAFE_WAIT
	end

	---@param members integer[]
	---@return integer[] teamIDs the best ones, one for so many members
	local function ChooseMakers(members)
		local income, highest, bestRank = 0, 1, math.huge ---@type number, number, number
		for _, teamID in ipairs(members) do
			local _, kind = AdvancedFactoryFor(teamID)
			income, highest = income + OwnIncome(teamID), max(highest, OwnIncome(teamID))
			bestRank = min(bestRank, KIND_RANKS[kind] or math.huge)
		end
		local most = max(floor(#members / PLAN.TEAMS), 1)

		local candidates, isReady = {}, {} ---@type integer[], table<integer, boolean?>
		for _, teamID in ipairs(members) do
			local team, hasFactory = teams[teamID], HasLab(teamID)
			local factoryDefID, kind = AdvancedFactoryFor(teamID)
			local mayBuild = factoryDefID
				and KIND_RANKS[kind] == bestRank
				and ai.slotFrame >= max(team.noAdvancedUntil, leftOutUntil[teamID] or 0)
				and not HasBaseAlarm(teamID)
			if hasFactory or mayBuild then
				candidates[#candidates + 1] = teamID
				isReady[teamID] = hasFactory
					or metalCost[factoryDefID] <= PLAN.PAY_SECONDS * income / #members
						and team.constructors >= PLAN.CONSTRUCTORS
						and team.nanoTurrets >= PLAN.NANO_TURRETS
			end
		end
		SortBySafety(candidates, highest)
		if #members > 1 and WaitsForSafest(allyTeamOf[members[1]], candidates, isReady, most) then
			return {}
		end
		local makers = {} ---@type integer[]
		for _, teamID in ipairs(candidates) do
			makers[#makers + 1] = isReady[teamID] and #makers < most and teamID or nil
		end
		return makers
	end

	---@param members integer[] sorted
	---@param makers integer[] of them
	---@param givenTo table<integer, true?>
	---@return any plan a SimpleAIAdvancedPlan
	local function NewPlan(members, makers, givenTo)
		local plan = { makers = makers, since = ai.slotFrame, given = givenTo } ---@type any
		plan.makerOf, plan.kindOf, plan.hadFactory, plan.saves, plan.unfinished = {}, {}, {}, {}, {}
		for _, makerID in ipairs(makers) do
			plan.makerOf[makerID], plan.hadFactory[makerID] = makerID, HasLab(makerID)
			plan.kindOf[makerID] = select(2, AdvancedFactoryFor(makerID))
		end
		local others = 0
		for _, teamID in ipairs(members) do
			if not plan.makerOf[teamID] then
				plan.makerOf[teamID] = makers[others % #makers + 1]
				others = others + 1
			end
		end
		return plan
	end

	local function StartSidePlan(allyTeamID)
		local members, isNeeded = {}, false ---@type integer[], boolean
		for _, teamID in ipairs(SimpleAITeamIDs) do
			local isMember = allyTeamOf[teamID] == allyTeamID and TakesPart(teamID) and not soloPlans[teamID]
			if isMember and not IsAtSea(teamID) then
				members[#members + 1] = teamID
				isNeeded = isNeeded or not ai.HasAdvanced(teamID)
			end
		end
		if isSharingOff or not isNeeded or #members < 2 then
			return
		end
		table.sort(members)
		local firstID = members[1] --[[@as integer]]
		local makers = IsSideStrong(firstID) and ChooseMakers(members) or {}
		if makers[1] then
			given[allyTeamID], readySince[allyTeamID] = {}, nil
			advancedPlans[allyTeamID] = NewPlan(members, makers, given[allyTeamID])
		end
	end

	-- Whether a team that has T2 constructors could build a factory of its own now.
	---@return boolean
	local function IsReadyToFollow(teamID)
		local isMember = false ---@type boolean
		if TakesPart(teamID) then
			isMember = levelOf[teamID].techRole > 0 and teams[teamID].advancedConstructors > 0
		end
		if not (FOLLOW.ON and isMember) or HasLab(teamID) or not HasPartner(teamID) or IsAtSea(teamID) then
			return false
		end
		return CountFinished(teamID, bestExtractorDefs) >= FOLLOW.EXTRACTORS and ChooseMakers({ teamID })[1] ~= nil
	end

	-- After the plan of the side, one at a time, and the first ready one by teamID.
	---@return boolean
	local function MayFollow(teamID)
		if advancedPlans[allyTeamOf[teamID]] or not IsReadyToFollow(teamID) or not IsSideStrong(teamID) then
			return false
		end
		for _, otherID in ipairs(SimpleAITeamIDs) do
			local isAlly = otherID ~= teamID and allyTeamOf[otherID] == allyTeamOf[teamID]
			local isBusy = soloPlans[otherID] and soloPlans[otherID].isFollower
			if isAlly and (isBusy or (otherID < teamID and IsReadyToFollow(otherID))) then
				return false
			end
		end
		return true
	end

	local function StartSoloPlan(teamID)
		local times, members = levelOf[teamID].leadT2, { teamID }
		local isFollower = MayFollow(teamID)
		local isLead = not isFollower and not IsAtSea(teamID)
		if isLead and not (times > 0 and IsEnough(teamID, ai.ArmyStrength(teamID), times)) then
			return
		elseif isFollower or (not ai.HasAdvanced(teamID) and ChooseMakers(members)[1]) then
			soloPlans[teamID] = NewPlan(members, members, {})
			soloPlans[teamID].isLead, soloPlans[teamID].isFollower = isLead, isFollower
		end
	end

	-- Its army is weaker than what is known of the enemy by now, and there is no factory yet.
	local function HasLostLead(plan)
		local teamID = plan.makers[1]
		return plan.isLead and not HasLab(teamID) and ai.ArmyStrength(teamID) < (ai.KnownMobile(teamID))
	end

	-- Every team that is alive has what the plan is for.
	local function IsDone(plan)
		for teamID, makerID in pairs(plan.makerOf) do -- the order does not matter
			local hasOne ---@type boolean
			if plan.isFollower then
				hasOne = plan.saves[teamID] == false
			elseif makerID == teamID then
				hasOne = teams[teamID].advancedConstructors > 0
			else
				hasOne = plan.given[teamID] or ai.HasAdvanced(teamID)
			end
			if not (hasOne or IsDead(teamID)) then
				return false
			end
		end
		return true
	end

	-- Ends the plan when it is broken, has failed or takes too long.
	local function CheckPlan(plansOf, key)
		local plan, now = plansOf[key], ai.slotFrame
		if not plan then
			return
		end
		local mostFrames = PLAN.MOST_FRAMES + (next(plan.unfinished) and PLAN.BEGUN_FRAMES or 0)
		for _, makerID in ipairs(plan.makers) do
			local hasFactory = HasLab(makerID)
			local isLost = plan.hadFactory[makerID] and not hasFactory
			if IsDead(makerID) or isLost or not (hasFactory or AdvancedFactoryFor(makerID)) then
				EndPlan(plansOf, key, PLAN.BROKEN_FRAMES)
				return
			end
			plan.hadFactory[makerID] = hasFactory
			local hasNoPlace = not hasFactory and now < teams[makerID].noAdvancedUntil
			if hasNoPlace then
				NoticeNoPlace(makerID)
			end
			if hasNoPlace or now - plan.since >= mostFrames then
				EndLatePlan(plansOf, key)
				return
			end
		end
	end

	-- Ends a plan that is over, and looks from time to time whether there can be another one.
	---@param plansOf table<integer, SimpleAIAdvancedPlan?> ai.advancedPlans or ai.soloPlans
	---@param key integer allyTeamID or teamID
	---@param Start fun(key: integer)
	local function RenewPlan(plansOf, key, Start)
		CheckPlan(plansOf, key)
		if ai.slotFrame < (lookAt[plansOf][key] or 0) then
			return
		end
		lookAt[plansOf][key] = ai.slotFrame + PLAN.LOOK_FRAMES
		local plan = plansOf[key]
		if not plan then
			Start(key)
		elseif IsDone(plan) then
			EndPlan(plansOf, key, PLAN.PAUSE_FRAMES)
		elseif HasLostLead(plan) then
			EndPlan(plansOf, key, PLAN.BROKEN_FRAMES)
		end
	end

	-- In each turn of the team that builds it.
	local function LookAtFactory(plansOf, key, teamID)
		local plan = plansOf[key] --[[@as SimpleAIAdvancedPlan]]
		local factories = spGetTeamUnitsByDefs(teamID, labDefs)
		plan.saves[teamID], plan.unfinished[teamID] = true, nil
		for i = 1, #factories do
			if spGetUnitIsBeingBuilt(factories[i]) then
				plan.unfinished[teamID] = min(plan.unfinished[teamID] or math.huge, factories[i])
			else
				plan.saves[teamID], failures[plansOf][key] = false, nil
			end
		end
	end

	-- What fits into the storage of a team, up to its share slider, with the tax for it.
	local function RoomOf(teamID, resource)
		local has, storage, _, _, _, slider = spGetTeamResources(teamID, resource)
		---@cast has number
		return max(storage * slider - has, 0) / (1 - tax)
	end

	-- As much of the amount as leaves the giver `least` and fits into the storage of the other.
	---@return number sent without the tax
	local function Send(fromID, toID, resource, amount, least)
		local stock = spGetTeamResources(fromID, resource)
		---@cast stock number
		amount = min(amount, stock - least, RoomOf(toID, resource))
		if amount <= 0 or (tax > 0 and not spUseTeamResource(fromID, resource, tax * amount)) then
			return 0
		end
		amount = (1 - tax) * amount
		spShareTeamResource(fromID, toID, resource, amount)
		return amount
	end

	-- For the time since its last turn, and what it owes. That is never more than fits into the storage of the other.
	---@param isBuilt boolean the factory is under construction
	local function Pay(teamID, makerID, isBuilt)
		local team, maker, seconds = teams[teamID], teams[makerID], ai.turnFrames / 30
		local before = owed[teamID] or 0
		owed[teamID], holdsArmy[teamID] = nil, nil
		if tax > FUND.MOST_TAX or team.factories < 1 or HasBaseAlarm(teamID) then
			return
		end
		local share = levelOf[teamID].fund * (isBuilt and FUND.WHILE_BUILT or 1)
		local metal = min(before + share * OwnIncome(teamID) * seconds, RoomOf(makerID, "metal"))
		local sent = Send(teamID, makerID, "metal", metal, FUND.LEAST_METAL)
		owed[teamID] = min(metal - sent / (1 - tax), FUND.MOST_OWED)
		if owed[teamID] > FUND.HOLD then
			local isStrong = FUND.HOLD_SHARE <= 0
				or ai.SideStrength(teamID) >= FUND.HOLD_SHARE * (ai.KnownMobile(teamID))
			holdsArmy[teamID] = isStrong
		end
		maker.receivedMetal = maker.receivedMetal + sent
		local stock, storage = spGetTeamResources(teamID, "energy")
		local has, itsStorage = spGetTeamResources(makerID, "energy")
		local least = FUND.GIVER_ENERGY * storage
		if stock > least and has < FUND.TAKER_ENERGY * itsStorage then
			Send(teamID, makerID, "energy", FUND.ENERGY * team.energyIncome * seconds, least)
		end
	end

	-- Whether a team has a finished T2 factory on land that it did not build for its side.
	local function HasFollowed(teamID)
		local hasLab = FOLLOW.ON and TakesPart(teamID) and HasLab(teamID) and CountFinished(teamID, labDefs) > 0
		return hasLab and HasPartner(teamID) and not IsAtSea(teamID)
	end

	-- From the start of a plan in which it builds the factory of its side on, or from the end of its own one on, for as long as
	-- it builds or has one.
	---@param isMaker boolean does it build the factory of the present plan
	local function RenewTechRole(teamID, isMaker)
		if not (isMaker or (techers[teamID] and HasLab(teamID)) or HasFollowed(teamID)) then
			if techers[teamID] then
				ai.LeaveTechRole(teamID)
				upgrades[teamID] = nil
			end
			return
		elseif not techers[teamID] and levelOf[teamID].techRole > 0 then
			techers[teamID], upgrades[teamID] = true, { count = 0 }
			ai.StopPlainArmy(teamID)
		end
		if techers[teamID] then
			ai.ListOldFactories(teamID, HasLab(teamID) and not HasBaseAlarm(teamID))
		end
	end

	function ai.Cooperate(teamID)
		local allyTeamID, isMember = allyTeamOf[teamID], TakesPart(teamID)
		if isMember then
			RenewPlan(advancedPlans, allyTeamID, StartSidePlan)
		end
		local plan = isMember and advancedPlans[allyTeamID] or nil ---@type any
		local makerID = plan and plan.makerOf[teamID] ---@type any
		RenewTechRole(teamID, makerID == teamID)
		if makerID == teamID then
			LookAtFactory(advancedPlans, allyTeamID, teamID)
		elseif makerID then
			Pay(teamID, makerID, plan.unfinished[makerID] ~= nil)
			return
		elseif not IsDead(teamID) then
			RenewPlan(soloPlans, teamID, StartSoloPlan)
			if soloPlans[teamID] then
				LookAtFactory(soloPlans, teamID, teamID)
			end
		end
		owed[teamID], holdsArmy[teamID] = nil, nil
	end

	function ai.LeaveCooperation(teamID)
		local allyTeamID = allyTeamOf[teamID]
		local plan = advancedPlans[allyTeamID]
		if plan and plan.makerOf[teamID] == teamID then
			EndPlan(advancedPlans, allyTeamID, PLAN.BROKEN_FRAMES)
		elseif plan then
			plan.makerOf[teamID] = nil
		end
		kept[teamID], upgrades[teamID], soloPlans[teamID], spotsOf[teamID] = nil, nil, nil, nil
		owed[teamID], holdsArmy[teamID] = nil, nil
		ai.LeaveTechRole(teamID)
	end

	function ai.AdvancedTeamOf(teamID)
		local plan = PlanOf(teamID)
		if plan then
			local makerID = plan.makerOf[teamID]
			return makerID, plan.kindOf[makerID]
		end
	end

	function ai.SavesForAdvanced(teamID)
		local plan = PlanOf(teamID)
		if not plan or not plan.saves[teamID] or HasBaseAlarm(teamID) then
			return false
		end
		return true, plan.unfinished[teamID]
	end

	-- The order to build stays the current one until the extractor is finished.
	local function IsUpgrading(upgrade)
		return upgrade.builderID and spGetUnitCurrentCommand(upgrade.builderID) == -upgrade.defID
	end

	-- After so many in a row the factories go on during the next one.
	function ai.NoticeUpgrade(teamID, builderID, extractorDefID)
		local upgrade = upgrades[teamID]
		if not upgrade or (upgrade.builderID ~= builderID and IsUpgrading(upgrade)) then
			return
		end
		local isHeld = upgrade.count < (techers[teamID] and TECHER_UPGRADES_HELD or UPGRADES_HELD)
		upgrade.count = isHeld and upgrade.count + 1 or 0
		upgrade.builderID, upgrade.defID = isHeld and builderID or nil, extractorDefID
	end

	-- With enemies at its base every factory of every team does. A team that owes its share or looks after the economy of its
	-- side waits with the T1 army, but not with constructors.
	function ai.MayOrderArmy(teamID, factoryDefID)
		local solo = soloPlans[teamID]
		if ai.SavesForAdvanced(teamID) and not (solo and solo.isFollower) then
			return false
		end
		local upgrade = upgrades[teamID]
		local isShort = upgrade and IsUpgrading(upgrade) and teams[teamID].metalStock < metalCost[upgrade.defID]
		local isHeld = (techers[teamID] or holdsArmy[teamID]) and not isAdvancedFactory[factoryDefID or 0]
		return not (isShort or isHeld) or HasBaseAlarm(teamID)
	end

	-- Whether a T2 constructor of the team is for that ally.
	local function IsReceiver(teamID, allyID)
		local allyTeamID, level = allyTeamOf[teamID], levelOf[teamID]
		if IsPlayed(allyID) then
			local plan = advancedPlans[allyTeamID]
			local makerID = plan and plan.makerOf[allyID] or teamID
			local hadOne = given[allyTeamID] and given[allyTeamID][allyID]
			if level.fund <= 0 or not TakesPart(allyID) or makerID ~= teamID or hadOne then
				return false
			elseif soloPlans[allyID] or IsAtSea(allyID) then
				return false
			end
		elseif level.gift <= 0 or not giftRank[allyID] or wasGifted[allyID] or IsDead(allyID) or IsAway(allyID) then
			return false
		end
		return not ai.HasAdvanced(allyID)
	end

	-- The teams of SimpleAI, then humans, then other AIs. Of these the one with the most extractors to replace.
	function ai.NextReceiver(teamID)
		local level = levelOf[teamID]
		if isSharingOff or (level.fund <= 0 and level.gift <= 0) or not HasLab(teamID) then
			return nil, 0
		end
		local best, bestOrder, count = nil, nil, 0 ---@type integer?, number[]?, integer
		for unitID in pairs(giftWalks) do -- the order does not matter
			count = count + (spGetUnitTeam(unitID) == teamID and 1 or 0)
		end
		for _, allyID in ipairs(Spring.GetTeamList(allyTeamOf[teamID]) or {}) do
			if allyID ~= teamID and IsReceiver(teamID, allyID) then
				local extractors = #spGetTeamUnitsByDefs(allyID, plainExtractorDefs)
				local order = { IsPlayed(allyID) and 0 or giftRank[allyID], -extractors, allyID }
				count = count + 1
				if not bestOrder or IsBefore(order, bestOrder) then
					best, bestOrder = allyID, order
				end
			end
		end
		return best, count
	end

	-- A new unit stands in its factory until it has walked out, and one that changes hands there gets a stop.
	local function IsInFactory(unitID, teamID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local factories = spGetTeamUnitsByDefs(teamID, labDefs)
		for i = 1, #factories do
			local site = sites[factories[i]]
			if site and math.abs(x - site.x) < site.halfX and math.abs(z - site.z) < site.halfZ then
				return true
			end
		end
		return false
	end

	-- The finished factory nearest to where the ally started, or that place.
	---@return SimpleAIPlace
	local function FactoryOf(allyID)
		local start = BaseOf(allyID)
		local base, least, leastID = start, math.huge, math.huge ---@type SimpleAIPlace, number, number
		local factories = spGetTeamUnitsByDefs(allyID, factoryDefs)
		for i = 1, #factories do
			local x, _, z = spGetUnitPosition(factories[i])
			---@cast x number
			---@cast z number
			local distance = distance2d(x, z, start.x, start.z)
			local isNearer = distance < least or (distance == least and factories[i] < leastID)
			if isNearer and not spGetUnitIsBeingBuilt(factories[i]) then
				base, least, leastID = { x = x, z = z }, distance, factories[i]
			end
		end
		return base
	end

	-- The best one that the constructor can build at that depth.
	---@return integer? unitDefID
	local function BestExtractorAt(constructorDefID, x, z)
		local height = spGetGroundHeight(x, z)
		for _, extractorDefID in ipairs(BuildOptions[constructorDefID].extractors) do
			local isBest = SimpleExtractorDefs[extractorDefID] >= bestYield and FitsDepth(extractorDefID, height)
			if isBest and ai.IsAllowed(extractorDefID, constructorDefID) then
				return extractorDefID
			end
		end
	end

	-- Orders for the constructor to replace the T1 extractors around the base of the ally, which then owns the new ones, see
	-- unit_mex_upgrade_reclaimer.lua. An engine transfer between allies leaves it its orders.
	local function OrderUpgrades(unitID, walk)
		local unitDefID = Spring.GetUnitDefID(unitID) --[[@as integer]]
		local places = {} ---@type any[]
		for _, extractorID in ipairs(spGetTeamUnitsByDefs(walk.receiverID, plainExtractorDefs) or {}) do
			local x, y, z = spGetUnitPosition(extractorID)
			---@cast x number
			---@cast z number
			local distance = distance2d(x, z, walk.x, walk.z)
			if distance <= WALK.RANGE and not spGetUnitIsBeingBuilt(extractorID) then
				places[#places + 1] = { distance, extractorID, x = x, y = y, z = z }
			end
		end
		table.sort(places, IsBefore)
		for i = 1, min(#places, WALK.UPGRADES) do
			local place = places[i] ---@type any
			local extractorDefID = BestExtractorAt(unitDefID, place.x, place.z)
			if extractorDefID then
				ai.GiveOrderAt(unitID, -extractorDefID, place.x, place.y, place.z, 0, CMD.OPT_SHIFT)
			end
		end
	end

	-- Hands the constructor over once it is near. False when the walk is over and the team still has it.
	local function GoOn(unitID, isFree)
		local walk = giftWalks[unitID] --[[@as SimpleAIGiftWalk]]
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local isInVain = ai.slotFrame >= walk.ends
			or IsDead(walk.receiverID)
			or IsPlayed(walk.receiverID)
			or ai.HasAdvanced(walk.receiverID)
		local isThere = distance2d(x, z, walk.x, walk.z) <= WALK.NEAR and not IsAway(walk.receiverID) -- else it waits there
		if isInVain or isThere then
			giftWalks[unitID], areaWorkEnds[unitID] = nil, nil
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0) -- or the ally gets it with the order to walk
			if isInVain then
				return false
			end
			OrderUpgrades(unitID, walk)
			if spTransferUnit(unitID, walk.receiverID, true) then
				return true
			end
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0)
			return false
		elseif isFree then -- at the start, and after it fled from an enemy
			ai.GiveOrderAt(unitID, CMD_MOVE, walk.x, spGetGroundHeight(walk.x, walk.z), walk.z, nil, 0)
			areaWorkEnds[unitID] = walk.ends -- marks the walk as work, which an enemy ends
		end
		return true
	end

	-- The first one of the team stays. The others go to an ally while one waits for it.
	function ai.HandOver(unitID, unitDefID, teamID, isFree)
		if not isAdvancedConstructor[unitDefID] then
			return false
		elseif giftWalks[unitID] then
			return GoOn(unitID, isFree)
		elseif ai.slotFrame < (waitsUntil[unitID] or 0) then
			return true
		end
		local receiverID = isFree and ai.NextReceiver(teamID)
		if not receiverID or IsInFactory(unitID, teamID) then
			return false
		end
		local keptID = kept[teamID]
		if keptID == unitID or not keptID or spGetUnitTeam(keptID) ~= teamID or spGetUnitIsDead(keptID) then
			kept[teamID] = unitID
			return false
		elseif IsPlayed(receiverID) then
			local allyTeamID = allyTeamOf[teamID]
			given[allyTeamID] = given[allyTeamID] or {}
			given[allyTeamID][receiverID] = true -- also when the game refuses it
			if not spTransferUnit(unitID, receiverID, true) then
				return false
			end
			upgrades[receiverID] = { count = 0 }
			waitsUntil[unitID] = modOptions.easytax and ai.slotFrame + EASY_TAX_WAIT_FRAMES or nil
			return true
		end
		wasGifted[receiverID] = true
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		local base = FactoryOf(receiverID)
		if not ai.IsReachable(ai.GroundOf(unitDefID), x, z, base.x, base.z) then
			return false
		end
		ai.DropPlan(unitID, true)
		ai.searchRing[unitID] = nil
		giftWalks[unitID] = { receiverID = receiverID, x = base.x, z = base.z, ends = ai.slotFrame + WALK.FRAMES }
		return GoOn(unitID, true)
	end

	ai.AdvancedFactoryFor = AdvancedFactoryFor
end

-- cooperation.lua -------------------------------------------------------------
-- How the teams of a side get to tech level 2 together: one of them builds the factory, the others pay a share, and it gives
-- each of them a constructor. A human ally pays nothing and gets one, too. The dials `fund` and `gift` tell who takes part.

---@param ai SimpleAIContext
return function(ai)
	-- A side looks every LOOK_FRAMES whether the mean income of its teams pays for the factory within PAY_SECONDS. A plan
	-- ends after MOST_FRAMES at the latest. The next one comes after PAUSE_FRAMES, or after BROKEN_FRAMES when the team that
	-- builds the factory was lost, or the factory. After each one in a row that ended without a factory the pause is
	-- FAILED_FACTOR times as long, and the team that saved in vain is left out for that much longer still.
	local PLAN = {
		LOOK_FRAMES = 300,
		PAY_SECONDS = 125,
		TEAMS = 4, -- for each factory
		CONSTRUCTORS = 4, -- that a team has before it builds one, besides a T1 factory of the same kind
		NANO_TURRETS = 1,
		MOST_FRAMES = 10800,
		PAUSE_FRAMES = 9000,
		BROKEN_FRAMES = 1800,
		FAILED_FACTOR = 2, -- 1 = each pause is the same, and nobody is left out
	}
	-- Of the factory: the best one that the side can build.
	local KIND_RANKS = { land = 1, water = 2, hover = 3, air = 4 } ---@type table<string, integer>
	local ALARM_RANGE = 1500 -- of enemies from the base of a team, as those near an ally or an outpost change nothing here

	-- A team keeps LEAST_METAL, and sends nothing where the game taxes more than MOST_TAX. It sends the ENERGY share of its
	-- energy income while its storage is fuller than GIVER_ENERGY and that of the other emptier than TAKER_ENERGY.
	local FUND = { LEAST_METAL = 50, MOST_TAX = 0.3, ENERGY = 0.2, GIVER_ENERGY = 0.6, TAKER_ENERGY = 0.4 }
	local EASY_TAX, EASY_TAX_WAIT_FRAMES = 0.3, 900 -- of the mod option easytax: a given constructor cannot build that long

	-- Extractors in a row for which the factories of a team wait that was given a T2 constructor, 0 = none.
	local UPGRADES_HELD = 2

	-- A constructor for a human ally walks to its base first. It changes hands this near, or never.
	local WALK = { NEAR = 500, FRAMES = 5400 }

	---@class SimpleAIAdvancedPlan of a side, in ai.advancedPlans. Its tables are by teamID.
	---@field makers integer[] teamIDs of those that build a factory
	---@field since integer frame in which they were chosen
	---@field makerOf table<integer, integer> of every team that takes part, for a maker itself
	---@field kindOf table<integer, string> of a maker, the kind of the factory that it builds
	---@field hadFactory table<integer, boolean> of a maker
	---@field saves table<integer, boolean> true for a maker until its factory is finished
	---@field unfinished table<integer, integer?> the factory of a maker, unitID
	---@field given table<integer, true?> true for a team that got its constructor or could not take it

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
	local advancedPlans, giftWalks, areaWorkEnds = ai.advancedPlans, ai.giftWalks, ai.areaWorkEnds
	local GetAlarm, BaseOf = ai.GetAlarm, ai.BaseOf

	-- An engine transfer asks for no tax, so it is paid here like a player's.
	local modOptions = Spring.GetModOptions()
	local isSharingOff = modOptions.disable_unit_sharing --[[@as boolean?]]
	local tax = modOptions.easytax and EASY_TAX or modOptions.tax_resource_sharing_amount or 0 ---@type number

	local isHuman = {} ---@type table<integer, boolean> by teamID, also of one whose player has left
	for teamID in pairs(allyTeamOf) do
		local isAI = select(4, spGetTeamInfo(teamID, false)) or (Spring.GetTeamLuaAI(teamID) or "") ~= ""
		isHuman[teamID] = not isAI and teamID ~= Spring.GetGaiaTeamID()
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

	local lookAt = {} ---@type table<integer, integer?> by allyTeamID, frame of the next look
	local given = {} ---@type table<integer, table<integer, true?>?> by allyTeamID, of its last plan
	local failures = {} ---@type table<integer, integer?> by allyTeamID, plans in a row that ended without a lab
	local leftOutUntil = {} ---@type table<integer, integer?> by teamID, frame until which it builds no lab for its side
	local wasGifted = {} ---@type table<integer, true?> by teamID of a human, one try for the whole game
	local kept = {} ---@type table<integer, integer?> by teamID, the T2 constructor that the team does not give away
	local waitsUntil = {} ---@type table<integer, integer?> by unitID, frame until which a given constructor cannot build
	-- By teamID, of those that were given a T2 constructor: the last upgrade that their factories wait for.
	local upgrades = {} ---@type table<integer, { count: integer, builderID: integer?, defID: integer? }?>

	local function IsDead(teamID)
		return select(3, spGetTeamInfo(teamID, false))
	end

	-- The game refuses units for a human team while nobody is at its controls, see cmd_idle_players.lua.
	local function IsAway(humanID)
		return spGetTeamRulesParam(humanID, "numActivePlayers") == 0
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

	-- For a human any T2 factory will do.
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

	-- The T2 factory that constructors of the team can build, of the same kind as the T1 factory that they come from: of the
	-- best kind the cheapest one.
	---@return integer? unitDefID
	---@return string kind
	local function AdvancedFactoryFor(teamID)
		local buildBlocking = GG.BuildBlocking
		local best, bestRank = nil, math.huge ---@type integer?, number
		for factoryDefID, count in pairs(SimpleFactories[teamID]) do -- the order does not matter
			local kind, constructorDefID = factoryKind[factoryDefID], constructorOf[factoryDefID]
			local isPlain = count > 0 and constructorDefID and not isAdvancedFactory[factoryDefID]
			for _, optionDefID in ipairs(isPlain and BuildOptions[constructorDefID].factories or {}) do
				local rank, cost = KIND_RANKS[kind], metalCost[optionDefID]
				local isPossible = IsLab(optionDefID)
					and factoryKind[optionDefID] == kind
					and not (buildBlocking and buildBlocking.IsUnitBlocked(optionDefID, teamID, constructorDefID))
				local isBetter = rank < bestRank
					or (rank == bestRank and cost < metalCost[best])
					or (rank == bestRank and cost == metalCost[best] and optionDefID < best)
				if isPossible and isBetter then
					best, bestRank = optionDefID, rank
				end
			end
		end
		return best, best and factoryKind[best] or "none"
	end

	-- A team that gets to T2 alone takes no part in the plan of its side. Round 6, open: nobody makes such a plan.
	---@return SimpleAIAdvancedPlan?
	local function PlanOf(teamID)
		return ai.soloPlans[teamID] or advancedPlans[allyTeamOf[teamID]]
	end

	local function EndPlan(allyTeamID, frames)
		advancedPlans[allyTeamID], lookAt[allyTeamID] = nil, ai.slotFrame + frames
	end

	-- Of a plan whose time is over, or whose lab finds no place.
	local function EndLatePlan(allyTeamID)
		local plan, frames = advancedPlans[allyTeamID], PLAN.PAUSE_FRAMES ---@type any, number
		local makers, failed = plan.makers, failures[allyTeamID] or 0
		if not table.any(makers, HasLab) then
			frames, failures[allyTeamID] = frames * PLAN.FAILED_FACTOR ^ failed, failed + 1
		end
		for _, makerID in ipairs(makers) do
			leftOutUntil[makerID] = not HasLab(makerID) and ai.slotFrame + PLAN.FAILED_FACTOR * frames or nil
		end
		EndPlan(allyTeamID, frames)
	end

	-- Teams with a factory of tech level 2 first, then those far from the enemy and with a high income.
	---@param members integer[]
	---@return integer[] teamIDs the best ones, one for so many members
	local function ChooseMakers(members)
		local income, highest, bestRank = 0, 1, math.huge ---@type number, number, number
		for _, teamID in ipairs(members) do
			local _, kind = AdvancedFactoryFor(teamID)
			income, highest = income + OwnIncome(teamID), max(highest, OwnIncome(teamID))
			bestRank = min(bestRank, KIND_RANKS[kind] or math.huge)
		end
		local payable = PLAN.PAY_SECONDS * income / #members

		local makers, scores = {}, {} ---@type integer[], table<integer, number>
		for _, teamID in ipairs(members) do
			local team, hasFactory = teams[teamID], HasLab(teamID)
			local factoryDefID, kind = AdvancedFactoryFor(teamID)
			local isReady = factoryDefID
				and KIND_RANKS[kind] == bestRank
				and metalCost[factoryDefID] <= payable
				and team.constructors >= PLAN.CONSTRUCTORS
				and team.nanoTurrets >= PLAN.NANO_TURRETS
				and ai.slotFrame >= max(team.noAdvancedUntil, leftOutUntil[teamID] or 0)
				and not HasBaseAlarm(teamID)
			if hasFactory or isReady then
				local base, nearest = BaseOf(teamID), math.huge ---@type SimpleAIPlace, number
				for _, start in ipairs(ai.EnemyStarts(teamID)) do
					nearest = min(nearest, distance2d(base.x, base.z, start.x, start.z))
				end
				local farness = nearest / distance2d(0, 0, Game.mapSizeX, Game.mapSizeZ)
				scores[teamID] = (hasFactory and 10 or 0) + farness + OwnIncome(teamID) / highest
				makers[#makers + 1] = teamID
			end
		end
		table.sort(makers, function(a, b)
			return scores[a] > scores[b] or (scores[a] == scores[b] and a < b)
		end)
		for i = #makers, max(floor(#members / PLAN.TEAMS), 1) + 1, -1 do
			makers[i] = nil
		end
		return makers
	end

	local function StartPlan(allyTeamID)
		local members, isNeeded = {}, false ---@type integer[], boolean
		for _, teamID in ipairs(SimpleAITeamIDs) do
			if allyTeamOf[teamID] == allyTeamID and TakesPart(teamID) then
				members[#members + 1] = teamID
				isNeeded = isNeeded or not ai.HasAdvanced(teamID)
			end
		end
		if isSharingOff or not isNeeded or #members < 2 then
			return
		end
		table.sort(members)
		local makers = ChooseMakers(members)
		if not makers[1] then
			return
		end
		given[allyTeamID] = {}
		local plan = { makers = makers, since = ai.slotFrame, given = given[allyTeamID] } ---@type any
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
		advancedPlans[allyTeamID] = plan
	end

	-- Every team that is alive has what the plan is for.
	local function IsDone(plan)
		for teamID, makerID in pairs(plan.makerOf) do -- the order does not matter
			local hasOne ---@type boolean
			if makerID == teamID then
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
	local function CheckPlan(allyTeamID)
		local plan, now = advancedPlans[allyTeamID], ai.slotFrame
		if not plan then
			return
		end
		for _, makerID in ipairs(plan.makers) do
			local hasFactory = HasLab(makerID)
			local isLost = plan.hadFactory[makerID] and not hasFactory
			if IsDead(makerID) or isLost or not (hasFactory or AdvancedFactoryFor(makerID)) then
				EndPlan(allyTeamID, PLAN.BROKEN_FRAMES)
				return
			end
			plan.hadFactory[makerID] = hasFactory
			local hasNoPlace = not hasFactory and now < teams[makerID].noAdvancedUntil
			if hasNoPlace or now - plan.since >= PLAN.MOST_FRAMES then
				EndLatePlan(allyTeamID)
				return
			end
		end
	end

	-- In each turn of the team that builds it.
	local function LookAtFactory(plan, teamID)
		local factories = spGetTeamUnitsByDefs(teamID, labDefs)
		plan.saves[teamID], plan.unfinished[teamID] = true, nil
		for i = 1, #factories do
			if spGetUnitIsBeingBuilt(factories[i]) then
				plan.unfinished[teamID] = min(plan.unfinished[teamID] or math.huge, factories[i])
			else
				plan.saves[teamID], failures[allyTeamOf[teamID]] = false, nil
			end
		end
	end

	-- As much of the amount as leaves the giver `least` and fits into the storage of the other, up to its share slider.
	---@return number sent without the tax
	local function Send(fromID, toID, resource, amount, least)
		local stock = spGetTeamResources(fromID, resource)
		local has, storage, _, _, _, slider = spGetTeamResources(toID, resource)
		---@cast stock number
		---@cast has number
		amount = min(amount, stock - least, (storage * slider - has) / (1 - tax))
		if amount <= 0 or (tax > 0 and not spUseTeamResource(fromID, resource, tax * amount)) then
			return 0
		end
		amount = (1 - tax) * amount
		spShareTeamResource(fromID, toID, resource, amount)
		return amount
	end

	-- For the time since its last turn.
	local function Pay(teamID, makerID)
		local team, maker, seconds = teams[teamID], teams[makerID], ai.turnFrames / 30
		if tax > FUND.MOST_TAX or team.factories < 1 or HasBaseAlarm(teamID) then
			return
		end
		local metal = levelOf[teamID].fund * OwnIncome(teamID) * seconds
		maker.receivedMetal = maker.receivedMetal + Send(teamID, makerID, "metal", metal, FUND.LEAST_METAL)
		local stock, storage = spGetTeamResources(teamID, "energy")
		local has, itsStorage = spGetTeamResources(makerID, "energy")
		local least = FUND.GIVER_ENERGY * storage
		if stock > least and has < FUND.TAKER_ENERGY * itsStorage then
			Send(teamID, makerID, "energy", FUND.ENERGY * team.energyIncome * seconds, least)
		end
	end

	function ai.Cooperate(teamID)
		if not TakesPart(teamID) then
			return
		end
		local allyTeamID, now = allyTeamOf[teamID], ai.slotFrame
		CheckPlan(allyTeamID)
		if now >= (lookAt[allyTeamID] or 0) then
			lookAt[allyTeamID] = now + PLAN.LOOK_FRAMES
			if not advancedPlans[allyTeamID] then
				StartPlan(allyTeamID)
			elseif IsDone(advancedPlans[allyTeamID]) then
				EndPlan(allyTeamID, PLAN.PAUSE_FRAMES)
			end
		end
		local plan = advancedPlans[allyTeamID]
		local makerID = plan and plan.makerOf[teamID]
		if plan and makerID == teamID then
			LookAtFactory(plan, teamID)
		elseif makerID then
			Pay(teamID, makerID)
		end
	end

	function ai.LeaveCooperation(teamID)
		local allyTeamID = allyTeamOf[teamID]
		local plan = advancedPlans[allyTeamID]
		if plan and plan.makerOf[teamID] == teamID then
			EndPlan(allyTeamID, PLAN.BROKEN_FRAMES)
		elseif plan then
			plan.makerOf[teamID] = nil
		end
		kept[teamID], upgrades[teamID], ai.soloPlans[teamID] = nil, nil, nil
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

	-- After UPGRADES_HELD in a row the factories go on during the next one.
	function ai.NoticeUpgrade(teamID, builderID, extractorDefID)
		local upgrade = upgrades[teamID]
		if not upgrade or (upgrade.builderID ~= builderID and IsUpgrading(upgrade)) then
			return
		end
		local isHeld = upgrade.count < UPGRADES_HELD
		upgrade.count = isHeld and upgrade.count + 1 or 0
		upgrade.builderID, upgrade.defID = isHeld and builderID or nil, extractorDefID
	end

	function ai.MayOrderArmy(teamID)
		if ai.SavesForAdvanced(teamID) then
			return false
		end
		local upgrade = upgrades[teamID]
		local isShort = upgrade and IsUpgrading(upgrade) and teams[teamID].metalStock < metalCost[upgrade.defID]
		return not isShort or HasBaseAlarm(teamID)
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
			end
		elseif level.gift <= 0 or not isHuman[allyID] or wasGifted[allyID] or IsDead(allyID) or IsAway(allyID) then
			return false
		end
		return not ai.HasAdvanced(allyID)
	end

	-- The one with the most extractors to replace.
	function ai.NextReceiver(teamID)
		local level = levelOf[teamID]
		if isSharingOff or (level.fund <= 0 and level.gift <= 0) or not HasLab(teamID) then
			return nil, 0
		end
		local best, most, count = nil, -1, 0 ---@type integer?, integer, integer
		for unitID in pairs(giftWalks) do -- the order does not matter
			count = count + (spGetUnitTeam(unitID) == teamID and 1 or 0)
		end
		for _, allyID in ipairs(Spring.GetTeamList(allyTeamOf[teamID]) or {}) do
			if allyID ~= teamID and IsReceiver(teamID, allyID) then
				local extractors = #spGetTeamUnitsByDefs(allyID, plainExtractorDefs)
				count = count + 1
				if extractors > most or (extractors == most and allyID < best) then
					best, most = allyID, extractors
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

	-- The finished factory nearest to where the human started, or that place.
	---@return SimpleAIPlace
	local function HumanBase(humanID)
		local start = BaseOf(humanID)
		local base, least, leastID = start, math.huge, math.huge ---@type SimpleAIPlace, number, number
		local factories = spGetTeamUnitsByDefs(humanID, factoryDefs)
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
			spGiveOrderToUnit(unitID, CMD_STOP, 0, 0) -- or the human gets it with its orders
			return not isInVain and spTransferUnit(unitID, walk.receiverID, true) == true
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
		local base = HumanBase(receiverID)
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

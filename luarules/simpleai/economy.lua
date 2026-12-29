-- economy.lua -----------------------------------------------------------------
-- What builders build next, and what factories produce.

---@param ai SimpleAIContext
return function(ai)
	-- An area reclaim or repair order may never end by itself, so it is stopped after this many frames.
	local AREA_WORK_FRAMES = 900

	-- Further metal spots are left to the constructors.
	local COMMANDER_MEX_RANGE = 1500

	-- Units that a factory gets at once when no more than one is left. Later ones follow what the team has by then.
	local FACTORY_BATCH = 3

	local INCOME = {
		LOWEST = 5, -- metal per second that a poorer team is taken to have
		SMOOTHING = 10, -- seconds over which wreckage and free metal are averaged
		READ_FRAMES = 60, -- the engine adds up what is spent once per second
	}

	-- What a thing should cost, in seconds of the metal income.
	local COST_SECONDS = { UNIT = 8, MOST = 60 }

	-- Another factory needs a team that cannot spend what it gets for so many frames.
	local OVERFLOW = { ENERGY = 0.5, FRAMES = 300 }

	-- Preferred kinds of factories. Land factories reach nothing on a map with much water, aircraft starve the economy.
	local KIND_RANKS = { land = 1, water = 2, hover = 3, air = 4, none = 5 }
	local WET_MAP_RANKS = { hover = 1, water = 2, land = 3, air = 4, none = 5 }
	local WET_MAP_SHARE = 0.4
	local WATER_SAMPLES = 16 -- in each direction

	-- For so many frames a kind of factory that found no place is not looked for again.
	local LEFT_OUT_FRAMES = 1800

	local random = math.random
	local floor, max, min = math.floor, math.max, math.min
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_REPAIR = CMD.REPAIR
	local OPT_ALT = CMD.OPT_ALT
	local OPT_SHIFT = CMD.OPT_SHIFT
	local OPT_ALT_CTRL = OPT_ALT + CMD.OPT_CTRL
	local OPT_SHIFT_ALT_CTRL = OPT_SHIFT + OPT_ALT_CTRL
	local math_huge = math.huge

	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetTeamResources = Spring.GetTeamResources
	local spGetTeamResourceStats = Spring.GetTeamResourceStats
	local spGetFactoryCommandCount = Spring.GetFactoryCommandCount

	local AREA_WORK_RADIUS, ANTI_AIR, BuildOptions = ai.AREA_WORK_RADIUS, ai.ANTI_AIR, ai.BuildOptions
	local SimpleFactoriesCount, SimpleFactories = ai.SimpleFactoriesCount, ai.SimpleFactories
	local SimpleT1Mexes, antiAirCount = ai.SimpleT1Mexes, ai.antiAirCount
	local antiAirWanted, antiAirFailed = ai.antiAirWanted, ai.antiAirFailed
	local isConstructorAI, areaWorkEnds, lastMexSpot = ai.isConstructorAI, ai.areaWorkEnds, ai.lastMexSpot
	local commanderHome, commanderRetreats = ai.commanderHome, ai.commanderRetreats
	local GiveOrderAt, MoveToOwnBuilding = ai.GiveOrderAt, ai.MoveToOwnBuilding
	local IsCareful, IsNearHome, MoveHome = ai.IsCareful, ai.IsNearHome, ai.MoveHome
	local FitsDepth, SimpleBuildOrder = ai.FitsDepth, ai.SimpleBuildOrder
	local SimpleGetClosestMexSpot, searchRing = ai.SimpleGetClosestMexSpot, ai.searchRing
	local teams, levelOf, CountUnit = ai.teams, ai.levelOf, ai.CountUnit
	local mainFactory, sinceConstructor, constructorOf = ai.mainFactory, ai.sinceConstructor, ai.constructorOf
	local factoryKind, isAdvancedFactory = ai.factoryKind, ai.isAdvancedFactory
	local metalCost, buildValue = ai.metalCost, ai.buildValue

	local kindRanks ---@type table<string, integer> by the ground of the map, which can move at the start of the game

	-- Brings the metal income up to date, once per turn at most.
	local function ReadResources(teamID)
		local team, frame = teams[teamID], ai.slotFrame
		if team.readFrame and frame - team.readFrame < INCOME.READ_FRAMES then
			return
		end
		local metal, metalStorage, _, income = spGetTeamResources(teamID, "metal")
		local energy, energyStorage = spGetTeamResources(teamID, "energy")
		-- All that ever came in. The income of the engine leaves out free metal and what allies send.
		local used, _, excess, _, sent = spGetTeamResourceStats(teamID, "metal")
		---@cast metal number
		---@cast used number
		local metalTotal = metal + used + excess + sent
		if team.readFrame then
			local seconds = (frame - team.readFrame) / 30
			local change = (metalTotal - team.metalTotal) / seconds - team.metalIncome
			income = team.metalIncome + change * min(seconds / INCOME.SMOOTHING, 1)
		end
		team.metalIncome, team.metalTotal, team.readFrame = income, metalTotal, frame

		local overflows = metal > metalStorage * levelOf[teamID].overflow and energy > energyStorage * OVERFLOW.ENERGY
		team.overflowSince = overflows and (team.overflowSince or frame) or nil
	end

	-- 0 to 1, highest for a cost of so many seconds of the income. Half and twice that count the same.
	local function FitsIncome(value, seconds, income)
		local ratio = value / (seconds * income)
		return ratio <= 1 and ratio or 1 / ratio
	end

	local function Slips(teamID)
		local slip = levelOf[teamID].slip
		return slip > 0 and random(0, 99) < slip * 100
	end

	local function IsAllowed(optionDefID, builderDefID)
		local buildBlocking = GG.BuildBlocking
		return not (buildBlocking and buildBlocking.IsUnitBlocked(optionDefID, ai.slotTeamID, builderDefID))
	end

	-- Returns nil when the list is empty or the team may not build the pick at the moment.
	local function RandomOption(list, builderDefID)
		local pick = #list > 0 and list[random(1, #list)]
		return pick and IsAllowed(pick, builderDefID) and pick or nil
	end

	-- One of the first turrets in the list that fit the ground height at the builder.
	local function RandomAntiAirTurret(turrets, builderDefID, x, z)
		local groundHeight = spGetGroundHeight(x, z)
		local fitting = {}
		for i = 1, #turrets do
			if #fitting < ANTI_AIR.CHOICES and FitsDepth(turrets[i], groundHeight) then
				fitting[#fitting + 1] = turrets[i]
			end
		end
		return RandomOption(fitting, builderDefID)
	end

	local function KindRanks()
		local wet = 0
		for column = 1, WATER_SAMPLES do
			for row = 1, WATER_SAMPLES do
				local x = (column - 0.5) / WATER_SAMPLES * Game.mapSizeX
				local z = (row - 0.5) / WATER_SAMPLES * Game.mapSizeZ
				wet = wet + (spGetGroundHeight(x, z) < 0 and 1 or 0)
			end
		end
		return wet >= WET_MAP_SHARE * WATER_SAMPLES * WATER_SAMPLES and WET_MAP_RANKS or KIND_RANKS
	end

	-- The factory that the builder should add: the first one, or another type for a team that cannot spend its metal.
	local function NewFactory(factories, unitTeam, builderDefID, x, z)
		local team, level, frame = teams[unitTeam], levelOf[unitTeam], ai.slotFrame
		local owned = SimpleFactoriesCount[unitTeam] --[[@as integer]]
		local income = max(team.metalIncome, INCOME.LOWEST)
		local isFirst = owned < 1
		if not isFirst then
			local isPoor = owned > 1 and income < owned * level.factoryIncome
			if isPoor or frame - (team.overflowSince or frame) < OVERFLOW.FRAMES then
				return nil
			end
		end
		local isAnyType = not isFirst and Slips(unitTeam)
		kindRanks = kindRanks or KindRanks()
		local groundHeight = spGetGroundHeight(x, z)
		local best, bestRank = {}, math_huge ---@type integer[], number
		for i = 1, #factories do
			local factoryDefID = factories[i]
			local kind = factoryKind[factoryDefID]
			local isUseful = kind ~= "none"
			if not isFirst then
				isUseful = (SimpleFactories[unitTeam][factoryDefID] or 0) == 0
					and buildValue[factoryDefID] <= COST_SECONDS.MOST * income
			end
			isUseful = isUseful and #BuildOptions[factoryDefID].army > 0
			-- The depth at the builder is a hint only, as its ground may suit no factory.
			local rank = (isAnyType and 0 or kindRanks[kind] + (isAdvancedFactory[factoryDefID] and 10 or 0))
				+ (FitsDepth(factoryDefID, groundHeight) and 0 or 100)
			local isLeftOut = frame < (team.leftOutUntil[kind] or 0)
			if isUseful and rank <= bestRank and not isLeftOut and IsAllowed(factoryDefID, builderDefID) then
				best = rank < bestRank and {} or best
				best[#best + 1], bestRank = factoryDefID, rank
			end
		end
		team.character = team.character or random(1, 1000)
		return best[team.character % max(#best, 1) + 1]
	end

	function ai.SimpleConstructionProjectSelection(unitID, unitDefID, unitTeam, type)
		--tracy.ZoneBeginN("SimpleAI:SimpleConstructionProjectSelection")
		local success = false

		local mcurrent, mstorage, _, _, _ = spGetTeamResources(unitTeam, "metal")
		local ecurrent, estorage, _, _, _ = spGetTeamResources(unitTeam, "energy")
		local unitposx, unitposy, unitposz = spGetUnitPosition(unitID)
		---@cast unitposx number
		---@cast unitposz number

		-- Careful and retreating commanders stay near their team's home.
		local isRetreating = commanderRetreats[unitID]
		local home = type == "Commander" and (isRetreating or IsCareful(unitTeam)) and commanderHome[unitTeam] or nil
		if home and not IsNearHome(home, unitposx, unitposz) then
			MoveHome(unitID, unitTeam, 0)
			return
		end

		local options = BuildOptions[unitDefID]
		local turrets = antiAirCount[unitTeam] < ANTI_AIR.MAX and options.turrets or options.otherTurrets
		local needsMetal = mcurrent < mstorage * 0.30
		local wantsFirstExtractors = type == "Commander" and SimpleT1Mexes[unitTeam] < 3 and not isRetreating
		local extractorDefID, mexspot
		local mexspotpos -- nil until looked up, false when there is none
		ReadResources(unitTeam)
		local newFactory = NewFactory(options.factories, unitTeam, unitDefID, unitposx, unitposz)
		local searched = false -- one build position search per visit

		-- After a failed search the next visit is left to the other projects, as there may be no place for a turret.
		local antiAirDefID = antiAirCount[unitTeam] < antiAirWanted[unitTeam]
			and not antiAirFailed[unitID]
			and RandomAntiAirTurret(options.antiAirTurrets, unitDefID, unitposx, unitposz)
		antiAirFailed[unitID] = nil
		if antiAirDefID then
			searched = true
			if SimpleBuildOrder(unitID, antiAirDefID, home) then
				return
			end
			antiAirFailed[unitID] = true
		end

		for b1 = 1, 10 do
			local placement -- project to place next to an own building
			local r = random(0, 20)
			if mexspotpos == nil and (wantsFirstExtractors or needsMetal or r == 1) then
				extractorDefID = RandomOption(options.extractors, unitDefID)
				if extractorDefID then
					local maxDistSq = type == "Commander" and COMMANDER_MEX_RANGE * COMMANDER_MEX_RANGE or math_huge
					mexspotpos, mexspot =
						SimpleGetClosestMexSpot(unitposx, unitposz, extractorDefID, maxDistSq, unitID, home)
				end
				if not mexspotpos then
					mexspotpos = false
					lastMexSpot[unitID] = nil
				end
			end
			if wantsFirstExtractors and mexspotpos then
				GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
				lastMexSpot[unitID] = mexspot
				success = true
			elseif r == 6 and newFactory then
				-- Before the resources, which take nearly every other roll of a team that spends all it has.
				placement = newFactory
			elseif #options.generators > 0 and (ecurrent < estorage * 0.75 or r == 0) then
				placement = RandomOption(options.generators, unitDefID)
			elseif mexspotpos and type ~= "Commander" and (needsMetal or r == 1) then
				GiveOrderAt(unitID, -extractorDefID, mexspotpos.x, mexspotpos.y, mexspotpos.z, 0, OPT_SHIFT)
				lastMexSpot[unitID] = mexspot
				success = true
				local isUpgrade = mexspot and mexspotpos ~= mexspot
				for xoffset = 100, -100, -200 do
					for zoffset = 100, -100, -200 do
						local turretDefID = not isUpgrade and random(0, 3) == 0 and RandomOption(turrets, unitDefID)
						if turretDefID then
							GiveOrderAt(
								unitID,
								-turretDefID,
								mexspotpos.x + xoffset,
								mexspotpos.y,
								mexspotpos.z + zoffset,
								random(0, 3),
								OPT_SHIFT
							)
						end
					end
				end
			elseif
				not mexspotpos
				and #options.converters > 0
				and ((needsMetal and ecurrent > estorage * 0.85) or r == 1)
			then
				placement = RandomOption(options.converters, unitDefID)
			elseif r == 2 or r == 3 or r == 4 or r == 5 then
				placement = RandomOption(turrets, unitDefID)
			elseif newFactory and not searched then
				placement = newFactory
			elseif r == 11 and not home then
				success = MoveToOwnBuilding(unitID, 10, OPT_SHIFT_ALT_CTRL)
			elseif (r == 12 or r == 13) and type ~= "Commander" and not searched then
				local cmdID = r == 12 and CMD_RECLAIM or CMD_REPAIR
				GiveOrderAt(unitID, cmdID, unitposx, unitposy, unitposz, AREA_WORK_RADIUS, 0)
				areaWorkEnds[unitID] = ai.slotFrame + AREA_WORK_FRAMES
				success = true
			else
				local r2 = random(0, 1)
				placement = RandomOption(r2 == 0 and options.undefinedBuildings or turrets, unitDefID)
			end
			if placement and not searched then
				searched = true
				local isPlaced
				success, isPlaced = SimpleBuildOrder(unitID, placement, home)
				if placement == newFactory and isPlaced then
					teams[unitTeam].overflowSince = nil -- a new overflow must show that this one is not enough
				elseif placement == newFactory and not success and not searchRing[unitID] then -- searched all circles
					teams[unitTeam].leftOutUntil[factoryKind[newFactory]] = ai.slotFrame + LEFT_OUT_FRAMES
				end
			end
			if success then
				break
			end
		end --tracy.ZoneEnd()
	end

	-- The type that fits the income best and is not most of the army yet, or the cheapest one when all cost too much.
	local function BestUnit(list, unitTeam, factoryDefID)
		local team = teams[unitTeam]
		local income = max(team.metalIncome, INCOME.LOWEST) ---@type number
		local fitting = {}
		local best, bestScore, cheapest = nil, -1, nil ---@type integer?, number, integer?
		for i = 1, #list do
			local unitDefID = list[i]
			local value = buildValue[unitDefID]
			if IsAllowed(unitDefID, factoryDefID) then
				if not cheapest or value < buildValue[cheapest] then
					cheapest = unitDefID
				end
				if value <= COST_SECONDS.MOST * income then
					fitting[#fitting + 1] = unitDefID
					local share = (team.army[unitDefID] or 0) * metalCost[unitDefID] / max(team.armyMetal, 1)
					local score = 0.6 * FitsIncome(value, COST_SECONDS.UNIT, income) + 0.4 * (1 - share)
					if score > bestScore then
						best, bestScore = unitDefID, score
					end
				end
			end
		end
		if fitting[2] and Slips(unitTeam) then
			return fitting[random(1, #fitting)]
		end
		return best or cheapest
	end

	-- A constructor while the team wants more, but only every other time after its first two; otherwise an army unit.
	local function NextProduct(unitID, unitDefID, unitTeam)
		local team, options, level = teams[unitTeam], BuildOptions[unitDefID], levelOf[unitTeam]
		local constructorDefID, sinceLast = constructorOf[unitDefID], sinceConstructor[unitID] or 1
		local wanted = min(2 + floor(team.metalIncome / level.builderIncome), level.builders) ---@type number
		local isTurn = team.constructors < wanted and (team.constructorsOrdered < 2 or sinceLast > 0)
		local isDue = isConstructorAI[unitTeam] or (isTurn and not Slips(unitTeam))
		if constructorDefID and isDue and IsAllowed(constructorDefID, unitDefID) then
			team.constructorsOrdered = team.constructorsOrdered + 1
			sinceConstructor[unitID] = 0
			return constructorDefID
		end
		sinceConstructor[unitID] = sinceLast + 1
		local wantsResurrector = team.resurrectors < min(2, floor(team.armyUnits / 5))
		local wantsAntiAir = antiAirWanted[unitTeam] > 0 and team.antiAirMetal < 0.15 * team.armyMetal
		return wantsResurrector and BestUnit(options.resurrectors, unitTeam, unitDefID)
			or wantsAntiAir and BestUnit(options.antiAirUnits, unitTeam, unitDefID)
			or BestUnit(options.army, unitTeam, unitDefID)
	end

	function ai.SimpleFactoryProjectSelection(unitID, unitDefID, unitTeam)
		mainFactory[unitTeam] = mainFactory[unitTeam] or unitID
		if spGetFactoryCommandCount(unitID) > 1 then
			return
		end
		ReadResources(unitTeam)
		local x, y, z = spGetUnitPosition(unitID)
		local ordered = {}
		for i = 1, FACTORY_BATCH do
			local product = NextProduct(unitID, unitDefID, unitTeam)
			if not product then
				break
			end
			GiveOrderAt(unitID, -product, x, y, z, 0, 0)
			CountUnit(product, unitTeam, 1) -- for the choice of the next one
			ordered[i] = product
		end
		for i = 1, #ordered do
			CountUnit(ordered[i], unitTeam, -1)
		end
	end
end

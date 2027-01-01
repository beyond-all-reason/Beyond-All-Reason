-- economy.lua -----------------------------------------------------------------
-- What builders build next, and what factories produce.

---@param ai SimpleAIContext
return function(ai)
	-- Area and guard orders never end by themselves, so after so many frames their builder is asked for a project. A field of
	-- wrecks can be a minute away, so there the frames count from when the builder should arrive.
	local AREA_WORK_FRAMES, GUARD_FRAMES = 900, 450
	local AREA_WORK_RADIUS = 1000
	local PAST_ALARM_FRAMES = 5400 -- the place of an older one is left alone
	local BASE_RANGE = 1500 -- from the main factory, a builder further away is not at the base

	-- Builders go to a field of wrecks while the metal storage is less than START full, until it is END full.
	local HARVEST = { START = 0.5, END = 0.8, RADIUS = 400, COMMANDER_RANGE = 1000 }

	-- A turret for construction is of use only beside a factory. A builder that is not at the base leaves it to others, unless
	-- the metal storage is so full. No more than so many builders are on the way to one. The level tells how many a team wants
	-- by its income and from which income on, or with so many EXTRACTORS. While metal overflows it wants OVERFLOW more, but
	-- never more than MOST for each factory, or RICH then.
	local NANO = { METAL_SHARE = 0.3, ON_THE_WAY = 2, EXTRACTORS = 10, OVERFLOW = 1, MOST = 4, RICH = 8 }

	-- A commander, which has only the cheapest gun turret, builds none when its team has so many. NEED_ENERGY: nobody builds
	-- one while energy is low, as it could not shoot.
	local GUNS = { COMMANDER = 4, NEED_ENERGY = true }

	-- With the dial `outposts` the cheapest gun turret of this range at least stands before extractors further than DISTANCE
	-- from the base. The builder of the extractor makes it next, when that begins within so many frames.
	local OUTPOST = { RANGE = 300, DISTANCE = 1000, FRAMES = 5400, SAME_PLACE = 64 }

	-- Another converter only while all of them take no more than this share of what the generators of the team give with the
	-- average wind, without what it uses itself, the mean of so many seconds. math.huge: whenever much energy is in stock.
	-- That goes for as many as take what the FIRST of the smallest type would, too, as energy would run to waste.
	local CONVERTER = { SHARE = 0.9, SMOOTHING = 60, FIRST = 3 }

	-- With the dial `expand` one constructor more for so many free metal spots, besides the first ones.
	local EXPAND = { FIRST = 6, SPOTS = 6 }

	-- Anti-air turrets at most: so many, and one more for so much metal per second.
	local ANTI_AIR = { LEAST = 2, INCOME = 10 }

	-- Radars at most: one, and one more for so much metal per second. One of tech level 2 only from an income on, or for a
	-- team that can build no other. A mobile one goes with an army of so much metal. One builder at a time is on the way to
	-- one, or two when so many things are without a radar and the team has so many extractors.
	local RADAR = { INCOME = 4, ADVANCED_INCOME = 40, ARMY_METAL = 3000, UNCOVERED = 2, EXTRACTORS = 6 }

	-- Resurrection bots: as many as the level has if the wrecks that they can go to hold so much metal for each. LEAST does
	-- not ask for wrecks, and there are never more than one for so many army units.
	local BOTS = { LEAST = 2, METAL = 1500, ARMY_UNITS = 5 }

	-- Those that only repair come on top once the army holds so much metal. A team without a factory for bots keeps
	-- constructors for that instead when it has so many.
	local MENDERS = { ARMY_METAL = 1500, CONSTRUCTORS = 4 }

	-- Another metal storage for one that is so full for so many frames.
	local METAL_STORAGE = { MOST = 2, FULL = 0.8, FRAMES = 600 }

	-- After so many T1 factories the next one is of tech level 2. The team saves until its stock and so many seconds of the
	-- income pay for it. Its first units are constructors. Without a place the team builds others for AGAIN_FRAMES.
	local ADVANCED = {
		AFTER = 2,
		ANY_KIND = true, ---@type boolean false: only land factories count
		CONSTRUCTORS = 4,
		NANO_TURRETS = 2,
		PAY_SECONDS = 60,
		FIRST_UNITS = 2,
		AGAIN_FRAMES = 3600,
		COUNTS = false, ---@type boolean its constructors take the place of T1 constructors, else they come on top of those
	}

	-- For the team that its side chose to build one, see cooperation.lua: it spends on little else, so it can begin with less.
	-- Besides the one that began it, so many builders within BASE_RANGE help. With the dial `techRole` it begins with still
	-- less, as the metal of its T1 factories comes back then, and TECH_HELPERS help unless energy is low.
	local SHARED = { PAY_SECONDS = 90, HELPERS = 2, TECH_PAY_SECONDS = 180, TECH_HELPERS = 4 }

	-- Units that a factory gets at once when no more than one is left. Later ones follow what the team has by then.
	local FACTORY_BATCH = 3

	local INCOME = {
		LOWEST = 5, -- metal per second that a poorer team is taken to have
		SMOOTHING = 10, -- seconds over which wreckage is averaged
		READ_FRAMES = 60, -- the engine adds up what is spent once per second
		STOCK = 0.5, -- share of the storage above which metal in stock counts as income, over the stockSeconds of the level
	}

	-- What a team without a factory needs before it builds one: extractors, then so much energy per second.
	local OPENING = { EXTRACTORS = 3, ENERGY = 50 }

	-- The energy per second that a team wants: so much for each metal per second, and what its extractors need.
	-- The shares LOW and HIGH, and that of OVERFLOW, leave out what an energy storage adds, or a team with one would stop
	-- growing until it is full. For HIGH it has to hold what the game's converters keep of that, or more of them would be
	-- built that stand still.
	local ENERGY = {
		PER_METAL = 14,
		LOW = 0.15, -- share of the storage below which it wants more in any case, with one builder on the way at a time
		HIGH = 0.85, -- share of the storage above which it wants no more, and converters may use it up
		KEPT = 0.75, -- of all storage by the converters, the default in game_energy_conversion.lua
		PAY_SECONDS = 20, -- of the income that a generator may cost besides what is stored
		SHOTS = 1.2, -- of its commander's d-gun that a team keeps in stock
		STEADY = 1 / 3, -- share of what it wants that comes from other generators than those for wind, which can drop
		WIND_FACTOR = 0.1, -- how much a wind generator counts before it has that
	}

	-- What a thing should cost, in seconds of the metal income.
	local COST_SECONDS = { UNIT = 8, TURRET = 20, MOST = 60 }

	-- Metal overflows when a team cannot spend what it gets for so many frames. Another factory needs that.
	local OVERFLOW = { ENERGY = 0.5, FRAMES = 300 }

	-- Preferred kinds of factories. Land factories reach nothing on a map with much water, aircraft starve the economy.
	local KIND_RANKS = { land = 1, water = 2, hover = 3, air = 4, none = 5 }
	local WET_MAP_RANKS = { hover = 1, water = 2, land = 3, air = 4, none = 5 }
	local WET_MAP_SHARE = 0.4
	local WATER_SAMPLES = 16 -- in each direction

	-- After a search without a place the builder leaves out that need, or that kind of factory, for so many frames.
	local LEFT_OUT_FRAMES = 900

	local random = math.random
	local floor, max, min = math.floor, math.max, math.min
	local CMD_RECLAIM = CMD.RECLAIM
	local CMD_REPAIR = CMD.REPAIR
	local CMD_GUARD = CMD.GUARD
	local OPT_CTRL = CMD.OPT_CTRL
	local math_huge = math.huge

	local spGiveOrderToUnit = Spring.GiveOrderToUnit
	local spGetGroundHeight = Spring.GetGroundHeight
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
	local spGetUnitIsStunned = Spring.GetUnitIsStunned
	local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
	local spGetTeamInfo = Spring.GetTeamInfo
	local spGetTeamResources = Spring.GetTeamResources
	local spGetTeamResourceStats = Spring.GetTeamResourceStats
	local spGetTeamRulesParam = Spring.GetTeamRulesParam
	local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
	local spGetFactoryCommandCount = Spring.GetFactoryCommandCount

	local BuildOptions, isConstructorAI, areaWorkEnds = ai.BuildOptions, ai.isConstructorAI, ai.areaWorkEnds
	local SimpleFactories, antiAirCount, antiAirWanted = ai.SimpleFactories, ai.antiAirCount, ai.antiAirWanted
	local SimpleCommanderDefs, leftOutNeeds, nextProject = ai.SimpleCommanderDefs, ai.leftOutNeeds, ai.nextProject
	local commanderHome, commanderRetreats = ai.commanderHome, ai.commanderRetreats
	local GiveOrderAt, IsCareful, IsNearHome, MoveHome = ai.GiveOrderAt, ai.IsCareful, ai.IsNearHome, ai.MoveHome
	local FitsDepth, IsAllowed, SimpleBuildOrder = ai.FitsDepth, ai.IsAllowed, ai.SimpleBuildOrder
	local teams, levelOf, CountUnit = ai.teams, ai.levelOf, ai.CountUnit
	local aiCommanders, SimpleManualFireDefs = ai.aiCommanders, ai.SimpleManualFireDefs
	local SetPlan, searchRing, GetAlarm = ai.SetPlan, ai.searchRing, ai.GetAlarm
	local mainFactory, sinceConstructor, constructorOf = ai.mainFactory, ai.sinceConstructor, ai.constructorOf
	local factoryKind, isAdvancedFactory = ai.factoryKind, ai.isAdvancedFactory
	local metalCost, energyCost, buildValue, energyOutput = ai.metalCost, ai.energyCost, ai.buildValue, ai.energyOutput
	local plans, BestField, ClaimField = ai.plans, ai.BestField, ai.ClaimField
	local isWind, isAdvancedConstructor, techers = ai.isWind, ai.isAdvancedConstructor, ai.techers
	local storedJobs, converterUse, allyTeamOf, IsClosed = ai.storedJobs, ai.converterUse, ai.allyTeamOf, ai.IsClosed

	local kindRanks ---@type table<string, integer> by the ground of the map, which can move at the start of the game

	---@param defs table<integer, any> by unitDefID
	local function ListOf(defs)
		local list = {} ---@type integer[] the order does not matter
		for unitDefID in pairs(defs) do
			list[#list + 1] = unitDefID
		end
		return list
	end
	local energyStorageDefs, metalStorageDefs = ListOf(ai.energyStorageOf), ListOf(ai.metalStorageOf)

	-- What the storages of a team add at the moment, and how many of them do: none under construction or paralysed.
	local function AddedStorage(teamID, count, defs, storageOf)
		local added, working = 0, 0 ---@type number, integer
		if count > 0 then
			ai.queriesLeft = ai.queriesLeft - 1
			local storages = spGetTeamUnitsByDefs(teamID, defs)
			for i = 1, #storages do
				if not spGetUnitIsStunned(storages[i]) then -- also true under construction
					local storageDefID = spGetUnitDefID(storages[i]) --[[@as integer]]
					added, working = added + (storageOf[storageDefID] or 0), working + 1
				end
			end
		end
		return added, working
	end

	-- Returns the income, all that ever came in, the stock and the storage. The income of the engine leaves out what allies
	-- send.
	local function ReadResource(teamID, resource, lastIncome, lastTotal, seconds)
		local stock, storage, _, income = spGetTeamResources(teamID, resource)
		local used, _, excess, _, sent = spGetTeamResourceStats(teamID, resource)
		---@cast stock number
		---@cast used number
		local total = stock + used + excess + sent
		if lastTotal then
			income = lastIncome + ((total - lastTotal) / seconds - lastIncome) * min(seconds / INCOME.SMOOTHING, 1)
		end
		return income, total, stock, storage
	end

	-- Energy per second that the team spends besides its converters. mmUse is what those take, of game_energy_conversion.lua.
	local function ReadEnergyUse(team, teamID, seconds)
		local expense = select(5, spGetTeamResources(teamID, "energy")) --[[@as number?]]
		local taken = spGetTeamRulesParam(teamID, "mmUse") --[[@as number?]]
		local use = max((expense or 0) - (taken or 0), 0)
		local last = team.energyUse or use ---@type number
		team.energyUse = last + (use - last) * min(seconds / CONVERTER.SMOOTHING, 1)
	end

	-- Brings what the team knows of its resources up to date, once per turn at most.
	local function ReadResources(teamID)
		local team, frame = teams[teamID], ai.slotFrame
		if team.readFrame and frame - team.readFrame < INCOME.READ_FRAMES then
			return
		end
		local seconds = (frame - (team.readFrame or 0)) / 30
		team.readFrame = frame
		local energyBefore, level = team.energyStock, levelOf[teamID]
		local storage ---@type number
		team.metalIncome, team.metalTotal, team.metalStock, storage =
			ReadResource(teamID, "metal", team.metalIncome, team.metalTotal, seconds)
		local received = (team.receivedMetal - team.receivedRead) / max(seconds, 1)
		team.receivedRead = team.receivedMetal
		team.receivedIncome = team.receivedIncome
			+ (received - team.receivedIncome) * min(seconds / INCOME.SMOOTHING, 1)
		team.metalShare = team.metalStock / max(storage, 1)
		local added, working = AddedStorage(teamID, team.metalStorages, metalStorageDefs, ai.metalStorageOf)
		team.ownMetalShare = team.metalStock / max(storage - added, 1)
		team.stockIncome = max(team.metalStock - INCOME.STOCK * (storage - added), 0) / level.stockSeconds
		-- One that is on the way or under construction has to help first.
		local isWaiting = team.planned.metalStorage > 0 or working < team.metalStorages
		local isFull = team.metalShare > METAL_STORAGE.FULL and not isWaiting
		team.fullSince = isFull and (team.fullSince or frame) or nil

		team.energyIncome, team.energyTotal, team.energyStock, storage =
			ReadResource(teamID, "energy", team.energyIncome, team.energyTotal, seconds)
		team.addedStorage = AddedStorage(teamID, team.energyStorages, energyStorageDefs, ai.energyStorageOf)
		local ownStorage = storage - team.addedStorage
		team.energyShare = team.energyStock / max(ownStorage, 1)
		team.isEnergyHigh = team.energyStock > ENERGY.HIGH * ownStorage + ENERGY.KEPT * team.addedStorage
		team.isEnergyFalling = team.energyStock < energyBefore
		if team.converterUse > 0 then
			ReadEnergyUse(team, teamID, seconds)
		end

		local overflows = team.ownMetalShare > level.overflow and team.energyShare > OVERFLOW.ENERGY
		team.overflowSince = overflows and (team.overflowSince or frame) or nil
	end

	local function Overflows(team)
		return ai.slotFrame - (team.overflowSince or ai.slotFrame) >= OVERFLOW.FRAMES
	end

	-- Without what allies send for a T2 factory, or it would go into more turrets and builders.
	local function OwnIncome(team)
		return max(team.metalIncome - team.receivedIncome, INCOME.LOWEST)
	end

	-- Metal per second that the team can spend, with what lies in stock.
	local function SpendIncome(team)
		return OwnIncome(team) + team.stockIncome
	end

	-- An area order goes on with a full storage, so the harvesters are free again shortly before.
	local function EndHarvest(teamID)
		local stock, storage = spGetTeamResources(teamID, "metal")
		if stock > HARVEST.END * storage then
			for builderID, plan in pairs(plans) do -- the order does not matter
				if plan.need == "wreck" and plan.teamID == teamID then
					areaWorkEnds[builderID] = ai.slotFrame
				end
			end
		end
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

	-- The builder that asks for a project, the same table each time: unitID, unitDefID, teamID, team, x, z, groundHeight,
	-- income (at least INCOME.LOWEST), energyBonus, home (when it has to stay near), isOpening, leftOut (its leftOutNeeds),
	-- isEnergyLow, maxEnergy (that its project may cost), energyTarget (per second, of its team), isSaving (its team, for a T2
	-- factory), unfinishedID (that factory), for an extractor its place and spot, for a field its place: fieldX, fieldZ, for a
	-- gun turret or a radar its post, for a turret for construction its factoryID, isIdle (at the last need).
	local visit = {} ---@type table<string, any>

	-- The option with the highest score that suits the ground at the builder and the income of its team.
	local function BestOption(options, Score)
		local best, bestScore = nil, 0 ---@type integer?, number
		for i = 1, #options do
			local unitDefID = options[i]
			local isPossible = buildValue[unitDefID] <= COST_SECONDS.MOST * visit.income
				and energyCost[unitDefID] <= visit.maxEnergy
				and FitsDepth(unitDefID, visit.groundHeight)
				and IsAllowed(unitDefID, visit.unitDefID)
			local score = isPossible and Score(unitDefID) or 0
			if score > bestScore then
				best, bestScore = unitDefID, score
			end
		end
		return best
	end

	local function Cheapness(unitDefID)
		return 1 / buildValue[unitDefID]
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

	-- The kind of the next factory of the team when that is its first one of tech level 2, else nil. A team that its side
	-- chose for it builds one as soon as it saves for that, unless it has one that makes T2 constructors. The others leave it
	-- to that team.
	---@return string?
	local function AdvancedKind(teamID)
		local team, factories = teams[teamID], 0
		local makerID, kind = ai.AdvancedTeamOf(teamID)
		for factoryDefID, count in pairs(SimpleFactories[teamID]) do -- the order does not matter
			local isLab = isAdvancedConstructor[constructorOf[factoryDefID] or 0]
			if count > 0 and isAdvancedFactory[factoryDefID] and (isLab or not makerID) then
				return nil
			end
			local counts = factoryKind[factoryDefID] == "land" or (ADVANCED.ANY_KIND and constructorOf[factoryDefID])
			factories = factories + (count > 0 and counts and 1 or 0)
		end
		if team.factories < 1 or ai.slotFrame < team.noAdvancedUntil then
			return nil
		elseif makerID then
			return ai.SavesForAdvanced(teamID) and kind or nil
		end
		local isReady = factories >= ADVANCED.AFTER
			and team.constructors >= ADVANCED.CONSTRUCTORS
			and team.nanoTurrets >= ADVANCED.NANO_TURRETS
			and not GetAlarm(teamID) ---@type any
		if not isReady then
			return nil
		end
		local labDefID, labKind = ai.AdvancedFactoryFor(teamID)
		return labDefID and labKind
	end

	local function IsPaidSoon(unitDefID)
		local team, seconds = visit.team, visit.isSaving and SHARED.PAY_SECONDS or ADVANCED.PAY_SECONDS
		seconds = visit.isSaving and techers[visit.teamID] and SHARED.TECH_PAY_SECONDS or seconds
		return metalCost[unitDefID] <= team.metalStock + seconds * team.metalIncome
			and energyCost[unitDefID] <= team.energyStock + seconds * team.energyIncome
	end

	-- Nil also while the team saves for an advanced one.
	local function ChooseFactory()
		local team, teamID, factories = visit.team, visit.teamID, BuildOptions[visit.unitDefID].factories
		local isFirst = team.factories < 1
		local isAnyType = not isFirst and Slips(teamID)
		local advancedKind, makerID = AdvancedKind(teamID), ai.AdvancedTeamOf(teamID)
		if advancedKind and SimpleCommanderDefs[visit.unitDefID] then
			return -- it can build none of them
		end
		local mayBeAdvanced = ai.slotFrame >= team.noAdvancedUntil and (makerID or teamID) == teamID
		kindRanks = kindRanks or KindRanks()
		local best, bestRank = {}, math_huge ---@type integer[], number
		for i = 1, #factories do
			local factoryDefID = factories[i]
			local kind = factoryKind[factoryDefID]
			local isNext = kind == advancedKind and isAdvancedFactory[factoryDefID]
			local isUseful = kind ~= "none"
			if not isFirst then
				local isPayable = not visit.isSaving
					and buildValue[factoryDefID] <= COST_SECONDS.MOST * SpendIncome(team)
				isUseful = (SimpleFactories[teamID][factoryDefID] or 0) == 0
					and (mayBeAdvanced or not isAdvancedFactory[factoryDefID])
					and (isAdvancedFactory[factoryDefID] or not techers[teamID])
					and (isNext or isPayable)
			end
			isUseful = isUseful and #BuildOptions[factoryDefID].army > 0
			-- The depth at the builder is a hint only, as its ground may suit no factory.
			local rank = (isAnyType and 0 or kindRanks[kind] + (isAdvancedFactory[factoryDefID] and 10 or 0))
				+ (FitsDepth(factoryDefID, visit.groundHeight) and 0 or 100)
			rank = isNext and -1 or rank
			local isLeftOut = ai.slotFrame < (visit.leftOut[kind] or 0)
			if isUseful and rank <= bestRank and not isLeftOut and IsAllowed(factoryDefID, visit.unitDefID) then
				best = rank < bestRank and {} or best
				best[#best + 1], bestRank = factoryDefID, rank
			end
		end
		local choice = best[team.character % max(#best, 1) + 1]
		return (bestRank >= 0 or IsPaidSoon(choice)) and choice or nil
	end

	-- The most energy for its cost, but none whose own energy would make a shortage worse. Wind counts little as long as most
	-- energy could drop with it.
	local function GeneratorScore(unitDefID)
		local team = visit.team
		if energyCost[unitDefID] > team.energyStock + ENERGY.PAY_SECONDS * team.energyIncome then
			return 0
		end
		local isRisky = isWind[unitDefID]
			and not visit.isOpening
			and team.steadyOutput * visit.energyBonus < ENERGY.STEADY * visit.energyTarget
		return (isRisky and ENERGY.WIND_FACTOR or 1) * (energyOutput[unitDefID] or 0) / buildValue[unitDefID]
	end

	local function TurretScore(unitDefID)
		return FitsIncome(buildValue[unitDefID], COST_SECONDS.TURRET, visit.income)
	end

	-- None that costs less than a quarter of that. A commander, which has only the cheapest, helps the factory instead.
	local function GunTurretScore(unitDefID)
		return buildValue[unitDefID] >= 0.25 * COST_SECONDS.TURRET * visit.income and TurretScore(unitDefID) or 0
	end

	local function OutpostScore(unitDefID)
		return ai.groundRange[unitDefID] >= OUTPOST.RANGE and Cheapness(unitDefID) or 0
	end

	local leastConverterUse = math_huge ---@type number
	for _, use in pairs(converterUse) do -- the order does not matter
		leastConverterUse = use > 0 and min(use, leastConverterUse) or leastConverterUse
	end

	-- Energy per second that one more converter may take. Those after the first ones wait while energy falls, as after a peak
	-- of the wind.
	local function ConverterRoom()
		local team = visit.team
		if team.converterUse <= 0 or CONVERTER.SHARE == math_huge then
			return math_huge
		end
		local first = CONVERTER.FIRST * leastConverterUse - team.converterUse ---@type number
		if team.isEnergyFalling then
			return max(first, 0)
		end
		local mean = team.energyOutput * visit.energyBonus
		return max(CONVERTER.SHARE * (mean - (team.energyUse or 0)) - team.converterUse, first)
	end

	local function ConverterScore(unitDefID)
		return converterUse[unitDefID] <= ConverterRoom() and Cheapness(unitDefID) or 0
	end

	local function HasPlainBuilder(teamID)
		local team = teams[teamID]
		return team.constructors > team.advancedConstructors or table.contains(aiCommanders, teamID)
	end

	local function RadarScore(unitDefID)
		local isTooDear = ai.isAdvancedRadar[unitDefID]
			and visit.income <= RADAR.ADVANCED_INCOME
			and HasPlainBuilder(visit.teamID)
		return isTooDear and 0 or Cheapness(unitDefID)
	end

	-- need -> build options, and which of them is the best
	local CHOICES = {
		antiAir = { "antiAirTurrets", TurretScore },
		energy = { "generators", GeneratorScore },
		converter = { "converters", ConverterScore },
		storage = { "energyStorages", Cheapness },
		metalStorage = { "metalStorages", Cheapness },
	}

	-- What the team should have in stock for the d-gun of its commander.
	local function DgunEnergy(teamID)
		local price = 0
		for commanderID, ownerID in pairs(aiCommanders) do -- the order does not matter
			local commanderDefID = spGetUnitDefID(commanderID) --[[@as integer]]
			local manualFire = SimpleManualFireDefs[commanderDefID]
			if manualFire and ownerID == teamID then
				price = max(price, manualFire[6])
			end
		end
		return ENERGY.SHOTS * price
	end
	ai.DgunEnergy = DgunEnergy

	-- Units that do nothing but repair: resurrection bots, or constructors of a team that cannot make those.
	function ai.MendersWanted(teamID)
		local hasArmy = teams[teamID].armyMetal >= MENDERS.ARMY_METAL
		return hasArmy and levelOf[teamID].menders --[[@as integer]] or 0
	end

	local function MendersByConstructors(teamID)
		local wanted = teams[teamID].constructors >= MENDERS.CONSTRUCTORS and ai.MendersWanted(teamID) or 0
		for factoryDefID, count in pairs(wanted > 0 and SimpleFactories[teamID] or {}) do -- the order does not matter
			if count > 0 and BuildOptions[factoryDefID].resurrectors[1] then
				return 0
			end
		end
		return wanted
	end

	-- Whether the team may have another gun turret by this builder. Those before extractors far from the base do not count.
	local function MayBuildGun(isEnergyLow)
		local team = visit.team
		local isLimited = SimpleCommanderDefs[visit.unitDefID] and not ai.isDefenderAI[visit.teamID]
		local guns = team.guns - (team.outposts or 0) + team.plannedGuns - team.planned.outpost
		return not (GUNS.NEED_ENERGY and isEnergyLow) and not (isLimited and guns >= GUNS.COMMANDER)
	end

	-- For each factory.
	local function MostNanoTurrets(team)
		return Overflows(team) and NANO.RICH or NANO.MOST
	end

	-- How many turrets for construction the team wants.
	local function NanoTurretsWanted()
		local team, level, income = visit.team, levelOf[visit.teamID], SpendIncome(visit.team)
		local hasBegun = income >= level.nanoFrom or team.extractors >= NANO.EXTRACTORS
		local wanted = hasBegun and max(floor(income / level.nano), level.nanoPerFactory * team.factories) or 0
		wanted = wanted + (Overflows(team) and NANO.OVERFLOW or 0)
		return min(wanted, MostNanoTurrets(team) * team.factories)
	end

	local has, wants = {}, {} ---@type table<SimpleAINeed, number>, table<SimpleAINeed, number>

	-- Turrets by their metal, energy per second, all else by number. What the builders are on the way to counts as there.
	local function CountNeeds()
		local team, teamID, income, frame = visit.team, visit.teamID, visit.income, ai.slotFrame
		local level, factories, extractors = levelOf[teamID], team.factories, team.extractors

		has.factory, has.antiAir, has.extractor = factories, antiAirCount[teamID], extractors
		-- What the units should give, as what comes in lags behind a new generator.
		has.energy = max(team.energyIncome, team.energyOutput * visit.energyBonus)
		has.nano, has.converter, has.radar = team.nanoTurrets, 0, team.radars
		has.turret, has.outpost = team.turretMetal - (team.outpostMetal or 0), 0
		has.wreck, has.storage, has.metalStorage, has.mend, has.help = 0, team.energyStorages, team.metalStorages, 0, 0
		has.recycle = 0
		for need, amount in pairs(team.planned) do
			has[need] = has[need] + amount
		end

		visit.isSaving, visit.unfinishedID = ai.SavesForAdvanced(teamID)
		local isPoor = factories > 1 and income < factories * level.factoryIncome
		local isShared = visit.isSaving and AdvancedKind(teamID) ~= nil -- it does not wait until metal overflows
		wants.factory = factories + ((factories < 1 or isShared or not isPoor and Overflows(team)) and 1 or 0)
		wants.antiAir = min(antiAirWanted[teamID], ANTI_AIR.LEAST + floor(income / ANTI_AIR.INCOME))
		-- An advanced constructor can still replace extractors when the others find no spot. It waits for itself alone.
		local noSpotUntil = max(team.noSpotUntil, ai.noSpotUntil[visit.unitID] or 0)
		local isWaiting = frame < noSpotUntil and not isAdvancedConstructor[visit.unitDefID]
		wants.extractor = isWaiting and 0 or visit.isOpening and OPENING.EXTRACTORS or math_huge
		local dgunEnergy = DgunEnergy(teamID)
		local isShort = team.energyStock < dgunEnergy
		local isEnergyLow = isShort or team.energyShare < ENERGY.LOW
		visit.isEnergyLow = isEnergyLow
		local helpers = techers[teamID] and not isEnergyLow and SHARED.TECH_HELPERS or SHARED.HELPERS
		wants.help = visit.unfinishedID and helpers or 0
		visit.maxEnergy = isShort and team.isEnergyFalling and dgunEnergy or math_huge
		visit.energyTarget = ENERGY.PER_METAL * max(team.metalIncome, INCOME.LOWEST) + team.extractorEnergy
		-- The sum of the planned ones can keep a tiny rest.
		wants.energy = visit.isOpening and OPENING.ENERGY
			or not isShort and team.isEnergyHigh and 0
			or isEnergyLow and team.planned.energy < 1 and math_huge
			or visit.energyTarget
		local factorySite = ai.sites[mainFactory[teamID]]
		local isFar = factorySite ~= nil
			and math.distance2d(visit.x, visit.z, factorySite.x, factorySite.z) > BASE_RANGE
		local isNanoOpen = team.planned.nano < NANO.ON_THE_WAY and not (isFar and team.ownMetalShare < NANO.METAL_SHARE)
		wants.nano = isNanoOpen and NanoTurretsWanted() or 0
		-- After the free metal spots, with one builder on the way at a time. How many there are is left to ConverterRoom.
		wants.converter = not isShort and team.isEnergyHigh and 1 or 0
		local turretShare = level.defence * (0.8 + 0.4 * team.character / 1000)
		wants.turret = MayBuildGun(isEnergyLow) and turretShare * team.armyMetalBuilt or 0
		local mostRadars = min(level.radars, 1 + floor(income / RADAR.INCOME))
		local isUncovered = extractors >= RADAR.EXTRACTORS and ai.UncoveredCount(teamID) >= RADAR.UNCOVERED
		wants.radar = team.planned.radar < (isUncovered and 2 or 1) and mostRadars or 0
		wants.storage = not isShort and team.energyIncome >= level.storeIncome and 1 or 0
		local isFull = frame - (team.fullSince or frame) >= METAL_STORAGE.FRAMES
		wants.metalStorage = isFull and min(team.metalStorages + 1, METAL_STORAGE.MOST) or 0
		-- Also during an alarm, as no field near its place is safe.
		wants.wreck = team.metalShare < HARVEST.START and level.harvest or 0
		local isPlain = not (SimpleCommanderDefs[visit.unitDefID] or isAdvancedConstructor[visit.unitDefID])
		wants.mend = isPlain and MendersByConstructors(teamID) or 0
		-- One builder on the way at a time. Which extractor should have one is left to ai.OutpostPost.
		wants.outpost = level.outposts > 0 and isPlain and not isEnergyLow and 1 or 0
	end

	-- The field of wrecks that is worth most to the builder, nil for none. The range of a commander counts from its home.
	local function ChooseField()
		local range, field = levelOf[visit.teamID].harvestRange, nil ---@type number, integer?
		if SimpleCommanderDefs[visit.unitDefID] then
			range = min(range, HARVEST.COMMANDER_RANGE)
		end
		visit.fieldX, visit.fieldZ, field = BestField(visit.teamID, visit.unitID, visit.unitDefID, range)
		return field
	end

	-- A need, or a kind of factory.
	local function LeaveOut(need)
		visit.leftOut[need] = ai.slotFrame + LEFT_OUT_FRAMES
		leftOutNeeds[visit.unitID] = visit.leftOut
	end

	local function ChooseExtractor()
		local extractorDefID ---@type integer?
		visit.place, visit.spot, extractorDefID = ai.OpenSpot(visit.teamID, visit.unitID)
		if not extractorDefID and isAdvancedConstructor[visit.unitDefID] then
			LeaveOut("extractor")
		end
		return extractorDefID
	end

	-- Only for a post without enough of them. A builder that slips also looks at the needs after this one. When those have no
	-- post, it builds this one, so the post stays.
	local function ChooseGun()
		local turrets = BuildOptions[visit.unitDefID].turrets
		local frontGun, cheapGun = BestOption(turrets, GunTurretScore), BestOption(turrets, Cheapness)
		local post = ai.GunPost(visit.teamID, visit.unitID, frontGun, cheapGun)
		visit.post = post or visit.post
		return post and post.defID
	end

	-- The cheap gun turret for a base without any, against early raids. Unlike the need "turret" it does not wait for an army.
	-- A builder that is at the base makes it, also a commander.
	local function ChooseFirstGun()
		local site, firstGun = ai.sites[mainFactory[visit.teamID]], levelOf[visit.teamID].firstGun
		local isBusy = visit.isOpening or visit.isSaving or visit.isEnergyLow
		if isBusy or not site or visit.team.extractors < firstGun or isAdvancedConstructor[visit.unitDefID] then
			return nil
		elseif ai.slotFrame < (visit.leftOut.turret or 0) then
			return nil
		elseif math.distance2d(visit.x, visit.z, site.x, site.z) > BASE_RANGE then
			return nil
		end
		local gunDefID = BestOption(BuildOptions[visit.unitDefID].turrets, Cheapness)
		visit.post = gunDefID and ai.FirstGunPost(visit.teamID, visit.unitID, gunDefID)
		return visit.post and gunDefID
	end

	-- For an extractor far from the base that has none yet.
	local function ChooseOutpost()
		local gunDefID = BestOption(BuildOptions[visit.unitDefID].turrets, OutpostScore)
		local post = gunDefID and ai.OutpostPost(visit.teamID, visit.unitID, gunDefID)
		visit.post = post or visit.post
		return post and gunDefID
	end

	local function ChooseNanoTurret()
		visit.factoryID = ai.NanoFactory(visit.teamID, MostNanoTurrets(visit.team))
		return visit.factoryID and BestOption(BuildOptions[visit.unitDefID].nanoTurrets, Cheapness)
	end

	local function ChooseRadar()
		local radarDefID = BestOption(BuildOptions[visit.unitDefID].radars, RadarScore)
		if not radarDefID then
			return nil
		end
		local x, z = ai.RadarPost(visit.teamID, visit.unitID, visit.isIdle)
		visit.post = x and { x = x, z = z } or visit.post
		return x and radarDefID
	end

	-- The T2 factory under construction, for a builder near it.
	local function ChooseHelp()
		local x, _, z = spGetUnitPosition(visit.unfinishedID)
		return x and math.distance2d(visit.x, visit.z, x, z) <= BASE_RANGE and visit.unfinishedID or nil
	end

	-- What to build for a need, which field to harvest, what to help with, or true for repairs. Nil when there is nothing or
	-- no place for it.
	local function Choose(need)
		if need == "factory" then
			return ChooseFactory()
		elseif need == "wreck" then
			return ChooseField()
		elseif need == "extractor" then
			return ChooseExtractor()
		elseif need == "turret" then
			return ChooseGun()
		elseif need == "outpost" then
			return ChooseOutpost()
		elseif need == "nano" then
			return ChooseNanoTurret()
		elseif need == "radar" then
			return ChooseRadar()
		elseif need == "help" then
			return ChooseHelp()
		elseif need == "mend" then
			return true
		end
		return BestOption(BuildOptions[visit.unitDefID][CHOICES[need][1]], CHOICES[need][2])
	end

	-- The most urgent first. The rest of the opening is for a team that may build no factory or finds no place for one.
	local OPENING_NEEDS = { "extractor", "energy", "factory", "antiAir", "converter", "turret", "radar" }
	local NEEDS = {
		"factory",
		"antiAir",
		"energy",
		"nano",
		"mend",
		"storage",
		"metalStorage",
		"wreck",
		"radar", -- only for what has none near it, so it holds up no extractor for long
		"extractor",
		"outpost", -- as the next job of the builder of such an extractor it does not wait for this
		"converter",
		"turret",
		"radar", -- also the first one of a team with few extractors
	}

	-- The same needs in another order.
	local function NeedsAfter(first)
		local needs = table.copy(first)
		for i = 1, #NEEDS do
			needs[#needs + 1] = not table.contains(first, NEEDS[i]) and NEEDS[i] or nil
		end
		return needs
	end
	-- While metal overflows, what spends it. For an advanced constructor extractors, unless energy is low, as they use much
	-- of it.
	local OVERFLOW_NEEDS = NeedsAfter({ "nano", "factory", "antiAir", "metalStorage" })
	local ADVANCED_NEEDS = NeedsAfter({ "extractor", "energy" })
	local SAVING_NEEDS = { "factory", "help", "energy", "extractor" } -- all of a team that saves for a T2 factory

	-- CTRL takes the metal before the trees.
	local function Harvest(field)
		local unitID, x, z = visit.unitID, visit.fieldX, visit.fieldZ
		SetPlan(unitID, visit.teamID, "wreck", 1)
		ClaimField(unitID, field)
		GiveOrderAt(unitID, CMD_RECLAIM, x, spGetGroundHeight(x, z), z, HARVEST.RADIUS, OPT_CTRL)
		local wayFrames = 30 * math.distance2d(visit.x, visit.z, x, z) / UnitDefs[visit.unitDefID].speed
		areaWorkEnds[unitID] = ai.slotFrame + floor(wayFrames) + AREA_WORK_FRAMES
		nextProject[unitID], searchRing[unitID] = nil, nil
	end

	local function Mend()
		local unitID, teamID = visit.unitID, visit.teamID
		SetPlan(unitID, teamID, "mend", 1)
		nextProject[unitID], searchRing[unitID] = nil, nil
		ai.SendRepairer(unitID, visit.unitDefID, teamID)
	end

	local function Help(unfinishedID)
		local unitID = visit.unitID
		SetPlan(unitID, visit.teamID, "help", 1)
		nextProject[unitID], searchRing[unitID] = nil, nil
		spGiveOrderToUnit(unitID, CMD_REPAIR, unfinishedID, 0)
		areaWorkEnds[unitID] = ai.slotFrame + AREA_WORK_FRAMES
	end

	-- The gun turret before an extractor that the builder is sent to, when that is far from the base.
	local function StoreOutpost(x, z)
		local base = ai.sites[mainFactory[visit.teamID]] or ai.commanderStart[visit.teamID] ---@type any
		local isFar = base and math.distance2d(x, z, base.x, base.z) > OUTPOST.DISTANCE
		if not isFar or SimpleCommanderDefs[visit.unitDefID] or isAdvancedConstructor[visit.unitDefID] then
			return
		end
		visit.groundHeight = spGetGroundHeight(x, z)
		local gunDefID = BestOption(BuildOptions[visit.unitDefID].turrets, OutpostScore)
		if gunDefID then
			local jobs = storedJobs[visit.unitID] or {}
			jobs.followUp = { need = "outpost", defID = gunDefID, x = x, z = z, ends = ai.slotFrame + OUTPOST.FRAMES }
			storedJobs[visit.unitID] = jobs
		end
	end

	-- After the order to build there.
	---@param spot table? of an extractor
	---@param isUpgrade boolean it replaces a weaker extractor
	---@param post SimpleAIPost?
	local function StartWork(need, unitDefID, x, z, facing, spot, isUpgrade, post)
		local unitID = visit.unitID
		local amount = need == "energy" and (energyOutput[unitDefID] or 0) * visit.energyBonus
			or need == "turret" and metalCost[unitDefID]
			or isUpgrade and 0
			or 1
		if isUpgrade and isAdvancedConstructor[visit.unitDefID] then
			ai.NoticeUpgrade(visit.teamID, unitID, unitDefID)
		elseif need == "extractor" and not isUpgrade and levelOf[visit.teamID].outposts > 0 then
			StoreOutpost(x, z)
		end
		nextProject[unitID] = nil
		SetPlan(unitID, visit.teamID, need, amount, unitDefID, spot, x, z, facing)
		local plan = plans[unitID] --[[@as SimpleAIPlan]]
		plan.post = post
		-- With the place in reach the engine starts the building within the order, before there is a plan. It would then count
		-- twice until its end.
		if ai.lastStarted == unitID then
			ai.StartPlan(unitID, unitDefID)
		end
		ai.AskEscort(unitID, visit.teamID, x, z)
	end

	local function Build(need, unitDefID)
		local unitID, team = visit.unitID, visit.team
		local post = (need == "turret" or need == "outpost" or need == "radar") and visit.post or nil
		local isOrdered, isPlaced = true, true ---@type boolean, boolean?
		local x, z, facing ---@type number?, number?, integer?
		ai.lastStarted, team.outpostBuilder = 0, need == "outpost" and unitID or nil
		if need == "extractor" then
			local place = visit.place
			x, z, facing = place.x, place.z, 0
			GiveOrderAt(unitID, -unitDefID, place.x, place.y, place.z, 0, 0)
		else
			local near = need == "nano" and { visit.factoryID } or nil
			isOrdered, isPlaced, x, z, facing = SimpleBuildOrder(unitID, unitDefID, visit.home, near, post)
			team.outpostBuilder = nil
			if need == "factory" and isPlaced then
				team.overflowSince = nil -- a new overflow must show that this one is not enough
			elseif need == "metalStorage" and isPlaced then
				team.fullSince = nil -- the same
			elseif not isOrdered and not searchRing[unitID] and (visit.home or not post) then
				-- It searched all circles. A post without room is remembered there, but only if the builder may go everywhere.
				if need == "factory" and isAdvancedFactory[unitDefID] and not visit.isOpening then
					team.noAdvancedUntil = ai.slotFrame + ADVANCED.AGAIN_FRAMES
				else
					LeaveOut(need == "factory" and factoryKind[unitDefID] or need)
				end
			end
		end
		if isOrdered then
			areaWorkEnds[unitID] = nil
		end
		if isPlaced then
			---@cast x number
			---@cast z number
			local spot = need == "extractor" and visit.spot or nil
			StartWork(need, unitDefID, x, z, facing, spot, spot ~= nil and spot ~= visit.place, post)
		end
	end

	-- For a builder that no need calls: help with a gun turret in front, or repairs by a commander, then area work once where
	-- the team was attacked, or help for the main factory.
	local function Assist(isCommander)
		local unitID, team, factoryID = visit.unitID, visit.team, mainFactory[visit.teamID]
		local HelpOut = isCommander and ai.SendRepairer or ai.HelpWithGun
		if HelpOut(unitID, visit.unitDefID, visit.teamID) then
			return
		end
		local past = team.pastAlarm
		if past and not isCommander and ai.slotFrame - past.last < PAST_ALARM_FRAMES then
			team.pastAlarm = nil
			local cmdID = team.metalShare < 0.5 and CMD_RECLAIM or CMD_REPAIR
			GiveOrderAt(unitID, cmdID, past.x, spGetGroundHeight(past.x, past.z), past.z, AREA_WORK_RADIUS, 0)
			areaWorkEnds[unitID] = ai.slotFrame + AREA_WORK_FRAMES
		elseif factoryID then
			local x, _, z = spGetUnitPosition(factoryID)
			if not visit.home or IsNearHome(visit.home, x, z) then
				-- The engine puts orders to repair what the factory builds in front of the guard.
				local cmdID, _, _, guardedID = spGetUnitCurrentCommand(unitID, -1)
				if cmdID ~= CMD_GUARD or guardedID ~= factoryID then
					spGiveOrderToUnit(unitID, CMD_GUARD, factoryID, 0)
				end
				areaWorkEnds[unitID] = ai.slotFrame + GUARD_FRAMES
			end
		end
	end

	-- Asked at each visit to an idle builder, which has waited half a turn for the first one on average. A team without a
	-- factory never waits.
	function ai.IsPausing(builderID, teamID)
		local pause = levelOf[teamID].pause
		if pause <= 0 or teams[teamID].factories < 1 then
			return false
		end
		nextProject[builderID] = nextProject[builderID]
			or ai.slotFrame + floor(pause * random(70, 130) / 100 - ai.turnFrames / 2)
		return ai.slotFrame < nextProject[builderID]
	end

	-- Nobody else of the side is on the way there, and the building fits, as far as the team sees.
	---@param job SimpleAIStoredJob
	local function IsPlaceFree(job)
		local size, allyTeamID = ai.fixedSize[job.defID], allyTeamOf[visit.teamID] ---@type any, integer
		for _, plan in pairs(plans) do -- the order does not matter
			local x, z = plan.x, plan.z
			local isNear = x and z and math.abs(x - job.x) < size.x and math.abs(z - job.z) < size.z
			if isNear and allyTeamOf[plan.teamID] == allyTeamID then
				return false
			end
		end
		return (ai.Look(visit.teamID, ai.Fits, job.defID, job.x, job.z, job.facing or 0))
	end

	---@param needs SimpleAINeed[] of the team at the moment
	---@return boolean? isPossible nil = not yet, as it is not safe there
	local function MayResume(job, needs)
		local teamID, need, now = visit.teamID, job.need, ai.slotFrame
		local isWanted = table.contains(needs, need) and has[need] < wants[need] and now >= (visit.leftOut[need] or 0)
		if job.isRetry or now > job.ends or not isWanted then
			return false
		elseif IsClosed(teamID, visit.unitDefID, job.x, job.z) or IsClosed(teamID, job.defID, job.x, job.z, "room") then
			return false
		elseif not ai.MayBuildAt(job.x, job.z, teamID) then
			return nil
		end
		return IsPlaceFree(job)
	end

	local function HasExtractorAt(x, z)
		ai.queriesLeft = ai.queriesLeft - 1
		local units = spGetUnitsInCylinder(x, z, OUTPOST.SAME_PLACE, visit.teamID)
		for i = 1, #units do
			if ai.SimpleExtractorDefs[spGetUnitDefID(units[i])] then
				return true
			end
		end
		return false
	end

	-- Once per flight: the job stays with its mark until the builder begins another one, so that it is not stored again when
	-- the builder has to flee again.
	---@param job SimpleAIStoredJob
	local function Resume(job)
		local unitID = visit.unitID
		local isUpgrade = job.spot ~= nil and HasExtractorAt(job.x, job.z)
		job.isRetry, job.ends = true, 0
		ai.lastStarted, visit.team.outpostBuilder = 0, job.need == "outpost" and unitID or nil
		GiveOrderAt(unitID, -job.defID, job.x, spGetGroundHeight(job.x, job.z), job.z, job.facing or 0, 0)
		visit.team.outpostBuilder = nil
		areaWorkEnds[unitID], searchRing[unitID] = nil, nil
		StartWork(job.need, job.defID, job.x, job.z, job.facing or 0, job.spot, isUpgrade, job.post)
	end

	-- Where the gun turret before the new extractor belongs. Nil when it is not wanted now: later it is one of the needs.
	---@param job SimpleAIStoredJob
	---@param needs SimpleAINeed[]
	---@return SimpleAIPost?
	local function FollowUpPost(job, needs)
		local isLeftOut = ai.slotFrame > job.ends or ai.slotFrame < (visit.leftOut.outpost or 0)
		local isWanted = not (isLeftOut or visit.isEnergyLow) and table.contains(needs, "outpost")
		if not isWanted or not HasExtractorAt(job.x, job.z) then
			return nil
		end
		return ai.OutpostPost(visit.teamID, visit.unitID, job.defID, { x = job.x, z = job.z })
	end

	-- What the builder keeps in ai.storedJobs comes before the needs: the job that it fled from, then the gun turret before its
	-- last extractor.
	---@param needs SimpleAINeed[] those that its team looks at now
	---@return boolean isBusy with one of them, if only with the search for a place
	local function StartStoredJob(needs)
		local unitID = visit.unitID
		local jobs = storedJobs[unitID] --[[@as SimpleAIStoredJobs]]
		local resumed, followUp = jobs.resumed, jobs.followUp
		local mayResume = resumed and MayResume(resumed, needs)
		if resumed and mayResume then
			Resume(resumed)
			return true
		elseif mayResume == false then
			jobs.resumed = nil
		end
		jobs.followUp, visit.post = nil, followUp and FollowUpPost(followUp, needs)
		local isFollowing = followUp ~= nil and visit.post ~= nil
		if followUp and isFollowing then
			Build("outpost", followUp.defID)
			jobs.followUp = searchRing[unitID] and followUp or nil
		end
		if not (jobs.resumed or jobs.followUp) then
			storedJobs[unitID] = nil
		end
		return isFollowing
	end

	-- Gives a builder the first need that is open, or the second one when it slips, but it never passes over energy. One on
	-- area work or on guard goes on with it until there is something else to do.
	function ai.SimpleConstructionProjectSelection(unitID, unitDefID, teamID)
		local x, _, z = spGetUnitPosition(unitID)
		---@cast x number
		---@cast z number
		-- Careful and retreating commanders stay near their team's home, and all while it is not where they started.
		local isCommander = SimpleCommanderDefs[unitDefID] ---@type integer?
		local hasMoved = commanderHome[teamID] ~= ai.commanderStart[teamID]
		local staysHome = isCommander and (hasMoved or commanderRetreats[unitID] or IsCareful(teamID))
		local home = staysHome and commanderHome[teamID] or nil
		if home and not IsNearHome(home, x, z) then
			areaWorkEnds[unitID] = nil
			MoveHome(unitID, teamID, 0)
			return
		end

		ReadResources(teamID)
		if techers[teamID] and ai.ReclaimOldFactory(unitID, unitDefID, teamID, home) then
			return -- before all else, as the metal pays for the T2 factory
		end
		local team = teams[teamID]
		team.character = team.character or random(1, 1000)
		visit.unitID, visit.unitDefID, visit.teamID, visit.team = unitID, unitDefID, teamID, team
		visit.x, visit.z, visit.home, visit.groundHeight = x, z, home, spGetGroundHeight(x, z)
		visit.income = OwnIncome(team)
		visit.energyBonus = select(7, spGetTeamInfo(teamID, false)) -- of the lobby, less than 1 with a handicap
		visit.isOpening = team.factories < 1
		visit.leftOut = leftOutNeeds[unitID] or {}
		CountNeeds()
		local needs = visit.isOpening and OPENING_NEEDS
			or visit.isSaving and SAVING_NEEDS
			or isAdvancedConstructor[unitDefID] and not visit.isEnergyLow and ADVANCED_NEEDS
			or Overflows(team) and OVERFLOW_NEEDS
			or NEEDS
		if storedJobs[unitID] and StartStoredJob(needs) then
			return
		end
		local firstGunDefID = ChooseFirstGun()
		if firstGunDefID then
			Build("turret", firstGunDefID)
			return
		end

		local slips = team.factories > 0 and Slips(teamID)
		local need, building ---@type SimpleAINeed?, any unitDefID, a field for the need wreck
		for i, nextNeed in ipairs(needs) do
			visit.isIdle = i == #needs
			local isOpen = has[nextNeed] < wants[nextNeed] and ai.slotFrame >= (visit.leftOut[nextNeed] or 0)
			local choice = isOpen and Choose(nextNeed)
			if choice then
				local isSecond = need ~= nil
				need, building = nextNeed, choice
				if isSecond or not slips or need == "energy" then
					break
				end
			end
		end
		if need == "wreck" then
			Harvest(building)
		elseif need == "mend" then
			Mend()
		elseif need == "help" then
			Help(building)
		elseif need then
			Build(need, building)
		else
			searchRing[unitID] = nil
			Assist(isCommander)
		end
	end

	-- The type that fits the income best and is not most of the army yet, or the cheapest one when all cost too much.
	local function BestUnit(list, unitTeam, factoryDefID)
		local team = teams[unitTeam]
		local income = SpendIncome(team)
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

	local function WantsResurrector(teamID)
		local team, level = teams[teamID], levelOf[teamID]
		local bots = team.resurrectors - ai.MendersWanted(teamID)
		return bots < min(level.bots, floor(team.armyUnits / BOTS.ARMY_UNITS))
			and (bots < BOTS.LEAST or bots < floor(ai.FieldMetal(teamID) / BOTS.METAL))
	end

	-- Those of the team itself and one for each ally that waits for one.
	local function WantsAdvancedConstructor(teamID)
		local _, forAllies = ai.NextReceiver(teamID)
		return teams[teamID].advancedConstructors < ADVANCED.FIRST_UNITS + forAllies
	end

	-- Constructors of this type that the team may have more while metal spots are free.
	local function MoreForSpots(teamID, constructorDefID)
		local free = ai.OpenSpotCount(teamID, constructorDefID) - EXPAND.FIRST
		return max(min(floor(free / EXPAND.SPOTS), levelOf[teamID].expand), 0)
	end

	-- Whether the team wants another one by its income and the limits of its level. An advanced one counts for other advanced
	-- ones only.
	local function WantsConstructor(teamID, constructorDefID)
		local team, level, isAdvanced = teams[teamID], levelOf[teamID], isAdvancedConstructor[constructorDefID]
		local count = team.constructors - ((isAdvanced or ADVANCED.COUNTS) and 0 or team.advancedConstructors)
		local most = level.builders + (Overflows(team) and level.overflowBuilders or 0)
		local menders = MendersByConstructors(teamID)
		local byIncome = 2 + floor((team.metalIncome - team.receivedIncome) / level.builderIncome)
		if count >= byIncome + menders then
			return false
		elseif count < most + menders then
			return true
		end
		return level.expand > 0 and not isAdvanced and count < most + menders + MoreForSpots(teamID, constructorDefID)
	end

	-- A constructor while the team wants more, but only every other time after its first two; otherwise an army unit, unless
	-- the team saves its metal. The first advanced constructors come before all else, however many others there are.
	local function NextProduct(unitID, unitDefID, unitTeam)
		local team, options, level = teams[unitTeam], BuildOptions[unitDefID], levelOf[unitTeam]
		local constructorDefID, sinceLast = constructorOf[unitDefID], sinceConstructor[unitID] or 1
		local isTurn = constructorDefID
			and (team.constructorsOrdered < 2 or sinceLast > 0)
			and WantsConstructor(unitTeam, constructorDefID)
		local isDue = isConstructorAI[unitTeam]
			or (isAdvancedConstructor[constructorDefID] and WantsAdvancedConstructor(unitTeam))
			or (isTurn and not Slips(unitTeam))
		if constructorDefID and isDue and IsAllowed(constructorDefID, unitDefID) then
			team.constructorsOrdered = team.constructorsOrdered + 1
			sinceConstructor[unitID] = 0
			return constructorDefID
		end
		sinceConstructor[unitID] = sinceLast + 1
		if not ai.MayOrderArmy(unitTeam, unitDefID) then
			return nil
		end
		local wantsAntiAir = antiAirWanted[unitTeam] > 0 and team.antiAirMetal < 0.15 * team.armyMetal
		local wantsResurrector = options.resurrectors[1] and WantsResurrector(unitTeam)
		local wantsRadar = team.mobileRadars < level.mobileRadars and team.armyMetal >= RADAR.ARMY_METAL
		return wantsRadar and BestUnit(options.mobileRadars, unitTeam, unitDefID)
			or wantsResurrector and BestUnit(options.resurrectors, unitTeam, unitDefID)
			or wantsAntiAir and BestUnit(options.antiAirUnits, unitTeam, unitDefID)
			or BestUnit(options.army, unitTeam, unitDefID)
	end

	function ai.SimpleFactoryProjectSelection(unitID, unitDefID, unitTeam)
		mainFactory[unitTeam] = mainFactory[unitTeam] or unitID
		if teams[unitTeam].planned.wreck > 0 then
			EndHarvest(unitTeam)
		end
		if spGetFactoryCommandCount(unitID) > 1 or (techers[unitTeam] and ai.IsOldFactory(unitID, unitTeam)) then
			return
		end
		local x, y, z = spGetUnitPosition(unitID)
		local mayScout = not techers[unitTeam] or isAdvancedFactory[unitDefID]
		if mayScout and ai.WantsScout(unitTeam, unitDefID) then
			GiveOrderAt(unitID, -ai.scoutOf[unitDefID], x, y, z, 0, 0)
			return
		end
		ReadResources(unitTeam)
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

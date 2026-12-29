-- context.lua -----------------------------------------------------------------
-- The table `ai` that the files of SimpleAI share: its state, the teams it plays and the counts of their units.
--  - Its tables are made here and never replaced, so the files keep them in locals. What changes is read as ai.x.
--  - The files load in the order of luarules/gadgets/ai_simpleai.lua. Each one takes what the files before it added into
--    locals, so specs cannot replace a function after loading. What a later file adds is called as ai.x() in the game.
--  - A name that is not declared here is an error in the specs.

---@param allyTeamOf table<integer, integer> teamID -> allyTeamID, of every team
---@return SimpleAIContext
return function(allyTeamOf)
	local spGetUnitDefID = Spring.GetUnitDefID
	local spGetUnitPosition = Spring.GetUnitPosition
	local spGetUnitIsDead = Spring.GetUnitIsDead
	local spGetTeamUnits = Spring.GetTeamUnits

	---@class SimpleAIContext
	---@field slotTeamID integer the team whose slot it is, nil before the first one
	---@field slotAllUnits table<integer, integer>? every unit on the map, fetched when the slot first needs it
	--- context.lua
	---@field AddTeam fun(teamID: integer, isDefender: boolean, isConstructor: boolean)
	---@field CountUnit fun(unitDefID: integer, teamID: integer, change: integer)
	---@field CountCommander fun(unitDefID: integer, teamID: integer, change: integer)
	---@field AddUnit fun(unitID: integer, unitDefID: integer, teamID: integer)
	---@field ForgetUnit fun(unitID: integer, teamID: integer)
	---@field CountUnits fun()
	--- ai_simpleai.lua, before the files below load
	---@field SetCallIns fun(isAwake: boolean)
	--- levels.lua
	---@field LEVELS table<string, SimpleAILevel>
	---@field SetLevel fun(teamID: integer)
	---@field DescribeLevel fun(teamID: integer): string
	--- orders.lua
	---@field GiveOrderAt fun(unitID: integer, cmdID: number, x: number?, y: number?, z: number?, param4: number?, options: integer?)
	---@field GiveOrderNearUnit fun(unitID: integer, cmdID: integer, targetUnit: integer, options: integer)
	---@field RandomOwnBuilding fun(tries: integer): integer?
	---@field MoveToOwnBuilding fun(unitID: integer, tries: integer, options: integer): boolean
	---@field FightTowards fun(unitID: integer, unitDefID: integer, targetUnit: integer?)
	--- army.lua
	---@field NoticeAircraft fun(teamID: integer, enemy: integer?)
	---@field AnswerAirAttack fun(teamID: integer, lostTurrets: integer)
	---@field FireManualWeapon fun(unitID: integer, manualFire: table)
	---@field SendArmyUnit fun(unitID: integer, unitDefID: integer, unitTeam: integer)
	---@field NeedsArmyOrder fun(unitID: integer, unitDefID: integer): boolean
	--- commander.lua
	---@field IsCareful fun(teamID: integer): boolean
	---@field IsNearHome fun(home: { x: number, z: number }, x: number?, z: number?): boolean
	---@field MoveHome fun(unitID: integer, teamID: integer, options: integer)
	---@field CloakCommander fun(unitID: integer, unitTeam: integer)
	---@field CareForCommander fun(unitID: integer, teamID: integer)
	--- builders.lua
	---@field FitsDepth fun(unitDefID: integer, groundHeight: number): boolean
	---@field ForgetSpotsNear fun(extractorID: integer)
	---@field SimpleGetClosestMexSpot fun(x: number, z: number, extractorDefID: integer, maxDistSq: number, builderID: integer, home: table?): table?, table?
	---@field SimpleBuildOrder fun(cUnitID: integer, building: integer, home: table?): boolean, boolean?
	---@field DefendConstructor fun(unitID: integer)
	---@field StartNanoTurret fun(unitID: integer)
	---@field ReleaseStuckBuilder fun(unitID: integer)
	--- economy.lua
	---@field SimpleConstructionProjectSelection fun(unitID: integer, unitDefID: integer, unitTeam: integer, type: string)
	---@field SimpleFactoryProjectSelection fun(unitID: integer, unitDefID: integer, unitTeam: integer)
	--- adoption.lua
	---@field AdoptTeam fun(teamID: integer)
	---@field ReleaseTeam fun(teamID: integer)
	local ai = {
		AREA_WORK_RADIUS = 1000,
		BUILDER_SIGHT_RANGE = 500,
		ANTI_AIR = {
			-- Aircraft count as seen within this range of a building.
			BASE_SIGHT_RANGE = 1500,
			-- Turrets that a team wants after seeing an aircraft; every loss to one adds another.
			SEEN = 2,
			-- No project adds anti-air turrets from this number on.
			MAX = 8,
			-- The first turrets among the build options that fit the depth are the cheap ones.
			CHOICES = 2,
		},

		-- These change while the game runs, like slotTeamID and slotAllUnits.
		slotFrame = 0, -- frame at which the slot began
		slotUnits = {}, ---@type table<integer, integer> of the team at the start of the slot, some may be gone by now
		slotAttacksFar = false, ---@type boolean
		SimpleAITeamIDsCount = 0, ---@type integer
		allyCommanders = {}, ---@type table<integer, integer> allyTeamID -> commanders alive, of every ally team

		-- frame budget
		queriesLeft = 0, ---@type number engine queries that searches may still make in this frame before builders wait
		armyOrdersLeft = 0, ---@type integer
		waitingBuilders = {}, ---@type table<integer, integer?> builderID -> teamID, of those in the queue for a project
		spotUnit = {}, ---@type table<table, integer|boolean|nil> metal spot -> its extractor, see builders.lua

		-- By teamID
		allyTeamOf = allyTeamOf,
		SimpleAITeamIDs = {}, ---@type integer[] a list
		SimpleFactoriesCount = {},
		SimpleFactories = {},
		SimpleT1Mexes = {},
		isDefenderAI = {},
		isConstructorAI = {},
		antiAirCount = {},
		antiAirWanted = {},
		isAdopted = {}, ---@type table<integer, true?> true for teams that joined during the game and can be released
		levelOf = {}, ---@type table<integer, SimpleAILevel> its row in levels.lua
		cheatsOf = {}, ---@type table<integer, SimpleAICheats>
		needsCount = {}, ---@type table<integer, true?> true for new teams, whose units the next frame counts
		commanderHome = {}, ---@type table<integer, { x: number, z: number }> where its commanders are at home
		commanderStart = {}, ---@type table<integer, { x: number, z: number }> its first home

		-- The units that a team had when it joined, until each one got its first orders.
		firstOrders = {
			UNITS_PER_FRAME = 6, -- each one costs up to 0.1 ms
			waiting = {}, ---@type table<integer, table<integer, true?>?> teamID -> unitIDs
			left = 0, ---@type integer units that can still get them in this frame
		},

		-- By builderID
		searchRing = {}, -- ring to continue at after a failed search
		areaWorkEnds = {}, ---@type table<integer, integer?> frame from which its area order is stopped
		lastMexSpot = {}, ---@type table<integer, table> spot it was last sent to, left out of its next lookup
		unreachableSpots = {}, ---@type table<integer, table<table, true?>?> spots it got stuck on the way to
		buildWaits = {}, ---@type table<integer, table?> where and since when it stands without work
		antiAirFailed = {}, -- true when it found no place for an anti-air turret at its last visit

		-- By commanderID
		aiCommanders = {}, ---@type table<integer, integer> teamID, of the teams played here
		interruptedBuild = {}, ---@type table<integer, number[]?> build order that its shots replaced
		lastHealth = {}, ---@type table<integer, number> health at the previous care pass
		commanderRetreats = {}, -- true while it stays out of danger
		nextMove = {}, ---@type table<integer, integer> frame from which it may dodge or retreat elsewhere

		-- By unitDefID, filled by defs.lua
		SimpleManualFireDefs = {},
		SimpleCommanderDefs = {},
		SimpleFactoriesDefs = {},
		SimpleConstructorDefs = {},
		SimpleExtractorDefs = {}, -- extractsMetal
		SimpleAntiAirTurretDefs = {},
		SimpleUndefinedUnitDefs = {},
		BuildOptions = {}, ---@type table<integer, table<string, integer[]>> of a builder: kind -> unitDefIDs
		isBuilding = {}, ---@type table<integer, table> footprint
		isCommander = {}, ---@type table<integer, table> footprint
		canFly = {},
		canResurrect = {},
		isNanoTurret = {},
		isSupport = {}, -- unarmed army units, which stay with the team's buildings
		isArmyBuilder = {}, -- army units that the engine treats as builders, such as spies
		cloaksWhenFinished = {},
		dgunImmune = {},
		maxWeaponRange = {},
		buildDistance = {},
		minGroundHeight = {}, -- lowest ground it can stand on
		maxGroundHeight = {},
		actingDefs = {}, -- defs that get orders; the other units are skipped

		-- factories
		teams = {}, ---@type table<integer, SimpleAITeam> by teamID
		mainFactory = {}, ---@type table<integer, integer?> teamID -> its first factory, after a loss the next one that has a turn
		sinceConstructor = {}, ---@type table<integer, integer?> factoryID -> units it was given after its last constructor
		unitClass = {}, ---@type table<integer, string?> "army", "antiAir", "resurrector", or nil: never ordered
		isConstructor = {}, -- the defs that count as constructors
		constructorOf = {}, ---@type table<integer, integer?> factoryDefID -> the constructor it builds
		factoryKind = {}, ---@type table<integer, string> where its constructor works, see defs.lua
		isAdvancedFactory = {},
		metalCost = {}, ---@type table<integer, number>
		buildValue = {}, ---@type table<integer, number> metal, or the energy in metal when that is more
	}

	local SimpleAITeamIDs, needsCount = ai.SimpleAITeamIDs, ai.needsCount
	local SimpleFactoriesCount, SimpleFactories = ai.SimpleFactoriesCount, ai.SimpleFactories
	local SimpleT1Mexes, antiAirCount, antiAirWanted = ai.SimpleT1Mexes, ai.antiAirCount, ai.antiAirWanted
	local isDefenderAI, isConstructorAI = ai.isDefenderAI, ai.isConstructorAI
	local commanderHome, commanderStart, aiCommanders = ai.commanderHome, ai.commanderStart, ai.aiCommanders
	local SimpleFactoriesDefs, SimpleExtractorDefs = ai.SimpleFactoriesDefs, ai.SimpleExtractorDefs
	local SimpleAntiAirTurretDefs, SimpleCommanderDefs, isCommander =
		ai.SimpleAntiAirTurretDefs, ai.SimpleCommanderDefs, ai.isCommander
	local searchRing, areaWorkEnds, buildWaits = ai.searchRing, ai.areaWorkEnds, ai.buildWaits
	local lastMexSpot, unreachableSpots, antiAirFailed = ai.lastMexSpot, ai.unreachableSpots, ai.antiAirFailed
	local interruptedBuild, lastHealth = ai.interruptedBuild, ai.lastHealth
	local commanderRetreats, nextMove = ai.commanderRetreats, ai.nextMove
	local teams, mainFactory, sinceConstructor = ai.teams, ai.mainFactory, ai.sinceConstructor
	local unitClass, isConstructor, metalCost = ai.unitClass, ai.isConstructor, ai.metalCost

	---@return SimpleAITeam
	local function NewTeam()
		---@class SimpleAITeam units count from the start of their construction
		---@field readFrame integer? when economy.lua read the resources
		---@field metalTotal number? all the metal it had got by then
		---@field overflowSince integer? frame since which it has more metal than it spends
		---@field character integer? rolled once, so that not all teams look the same
		---@field attacksFarAgain boolean? its next turn sends the units that its attack on the whole map has left behind
		local team = {
			constructors = 0,
			constructorsOrdered = 0, -- so far
			resurrectors = 0,
			army = {}, ---@type table<integer, integer> unitDefID -> units
			armyUnits = 0,
			armyMetal = 0, ---@type number
			antiAirMetal = 0, ---@type number
			metalIncome = 0, ---@type number per second, with the free metal
			leftOutUntil = {}, ---@type table<string, integer> kind of factory that found no place -> frame
		}
		return team
	end

	function ai.AddTeam(teamID, isDefender, isConstructor)
		needsCount[teamID] = true
		ai.SimpleAITeamIDsCount = ai.SimpleAITeamIDsCount + 1
		SimpleAITeamIDs[ai.SimpleAITeamIDsCount] = teamID
		SimpleFactoriesCount[teamID] = 0
		SimpleFactories[teamID] = {}
		SimpleT1Mexes[teamID] = 0
		antiAirCount[teamID] = 0
		antiAirWanted[teamID] = 0
		isDefenderAI[teamID] = isDefender
		isConstructorAI[teamID] = isConstructor
		teams[teamID] = NewTeam()
	end

	local function CountArmyUnit(team, unitDefID, change)
		local class, metal = unitClass[unitDefID], change * metalCost[unitDefID]
		if class == "army" then
			team.army[unitDefID] = (team.army[unitDefID] or 0) + change
			team.armyUnits = team.armyUnits + change
			team.armyMetal = team.armyMetal + metal
		elseif class == "antiAir" then
			team.antiAirMetal = team.antiAirMetal + metal
		else
			team.resurrectors = team.resurrectors + change
		end
	end

	-- Builders stop at one factory per type, commanders at three extractors, a team at the anti-air turrets it wants.
	local function CountUnit(unitDefID, teamID, change)
		if unitClass[unitDefID] then
			CountArmyUnit(teams[teamID], unitDefID, change)
		elseif isConstructor[unitDefID] then
			teams[teamID].constructors = teams[teamID].constructors + change
		elseif SimpleFactoriesDefs[unitDefID] then
			SimpleFactoriesCount[teamID] = SimpleFactoriesCount[teamID] + change
			SimpleFactories[teamID][unitDefID] = (SimpleFactories[teamID][unitDefID] or 0) + change
		elseif SimpleExtractorDefs[unitDefID] then
			SimpleT1Mexes[teamID] = SimpleT1Mexes[teamID] + change
		elseif SimpleAntiAirTurretDefs[unitDefID] then
			antiAirCount[teamID] = antiAirCount[teamID] + change
		end
	end

	local function CountCommander(unitDefID, teamID, change)
		if isCommander[unitDefID] then
			local allyCommanders, allyTeamID = ai.allyCommanders, allyTeamOf[teamID]
			allyCommanders[allyTeamID] = (allyCommanders[allyTeamID] or 0) + change
		end
	end

	local function AddUnit(unitID, unitDefID, teamID)
		CountCommander(unitDefID, teamID, 1)
		if not SimpleFactories[teamID] then
			return
		end
		CountUnit(unitDefID, teamID, 1)
		if SimpleFactoriesDefs[unitDefID] then
			mainFactory[teamID] = mainFactory[teamID] or unitID
		elseif SimpleCommanderDefs[unitDefID] then
			aiCommanders[unitID] = teamID
			if not commanderHome[teamID] then
				local x, _, z = spGetUnitPosition(unitID)
				---@cast x number
				commanderStart[teamID] = { x = x, z = z }
				commanderHome[teamID] = commanderStart[teamID]
			end
		end
	end

	function ai.ForgetUnit(unitID, teamID)
		ai.waitingBuilders[unitID] = nil
		searchRing[unitID] = nil
		areaWorkEnds[unitID] = nil
		lastMexSpot[unitID] = nil
		unreachableSpots[unitID] = nil
		buildWaits[unitID] = nil
		interruptedBuild[unitID] = nil
		antiAirFailed[unitID] = nil
		aiCommanders[unitID] = nil
		lastHealth[unitID] = nil
		commanderRetreats[unitID] = nil
		nextMove[unitID] = nil
		sinceConstructor[unitID] = nil
		if mainFactory[teamID] == unitID then
			mainFactory[teamID] = nil
		end
	end

	-- Every unit of the new teams, but only the commanders of the others, which nobody counts while the gadget sleeps.
	function ai.CountUnits()
		ai.allyCommanders = {}
		for teamID in pairs(allyTeamOf) do
			if needsCount[teamID] then
				needsCount[teamID] = nil
				SimpleFactoriesCount[teamID], SimpleFactories[teamID] = 0, {}
				SimpleT1Mexes[teamID], antiAirCount[teamID] = 0, 0
				teams[teamID] = NewTeam()
				local units = spGetTeamUnits(teamID)
				for i = 1, #units do
					if not spGetUnitIsDead(units[i]) then
						AddUnit(units[i], spGetUnitDefID(units[i]), teamID)
					end
				end
			else
				for unitDefID in pairs(isCommander) do
					local hasAny = Spring.GetTeamUnitDefCount(teamID, unitDefID) > 0
					local commanders = hasAny and Spring.GetTeamUnitsByDefs(teamID, unitDefID) or {}
					for i = 1, #commanders do
						if not spGetUnitIsDead(commanders[i]) then
							CountCommander(unitDefID, teamID, 1)
						end
					end
				end
			end
		end
	end

	ai.CountUnit = CountUnit
	ai.CountCommander = CountCommander
	ai.AddUnit = AddUnit
	return ai
end

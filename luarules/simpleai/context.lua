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

	-- Where units can go. For "both", as hovercraft, and "air" every ground will do.
	---@alias SimpleAIGround "land" | "water" | "both" | "air"

	---@class SimpleAIContext
	---@field slotTeamID integer the team whose slot it is, nil before the first one
	---@field scan SimpleAIScan? the running one, of sight.lua
	--- context.lua
	---@field AddTeam fun(teamID: integer, isDefender: boolean)
	---@field CountUnit fun(unitDefID: integer, teamID: integer, change: integer)
	---@field CountCommander fun(unitDefID: integer, teamID: integer, change: integer)
	---@field AddUnit fun(unitID: integer, unitDefID: integer, teamID: integer)
	---@field ForgetUnit fun(unitID: integer, teamID: integer)
	---@field CountUnits fun()
	---@field SetPlan fun(builderID: integer, teamID: integer, need: SimpleAINeed, amount: number, unitDefID: integer?, spot: table?, x: number?, z: number?, facing: integer?)
	---@field StartPlan fun(builderID: integer?, unitDefID: integer)
	---@field DropPlan fun(builderID: integer, isInVain: boolean?)
	---@field NewSite fun(unitDefID: integer, x: number, z: number, facing: integer): SimpleAISite
	---@field LaneOf fun(site: SimpleAIArea, facing: integer, length: number): SimpleAIArea before its front, as wide as it is
	--- ai_simpleai.lua, before the files below load
	---@field SetCallIns fun(isAwake: boolean)
	--- levels.lua
	---@field LEVELS table<string, SimpleAILevel>
	---@field SetLevel fun(teamID: integer)
	---@field RenewHarvesting fun() after a change of levelOf
	---@field DescribeLevel fun(teamID: integer): string
	--- type_report.lua
	---@field DescribeTypes fun(startDefID: integer): string, SimpleAITypeReport what SimpleAI makes of the types of a faction
	--- orders.lua
	---@field GiveOrderAt fun(unitID: integer, cmdID: number, x: number?, y: number?, z: number?, param4: number?, options: integer?)
	---@field RandomOwnBuilding fun(tries: integer): integer?
	---@field FightTowards fun(unitID: integer, targetUnit: integer?)
	---@field FitsDepth fun(unitDefID: integer, groundHeight: number): boolean
	---@field IsAllowed fun(optionDefID: integer, builderDefID: integer): boolean
	--- sight.lua
	---@field Look fun(teamID: integer, fn: function, ...: any): ... what fn returns, reading with the rights of the team
	---@field Seen fun(teamID: integer, unitID: integer): number?, number?, number?, integer? x, y, z, unitDefID; no type for an unknown dot
	---@field CellAt fun(x: number, z: number): integer
	---@field CellCentre fun(cell: integer): number, number x, z
	---@field ListKnown fun(view: SimpleAIView) for specs that change a view themselves
	---@field ThreatAt fun(teamID: integer, x: number, z: number): number, number of the cell and its neighbours, of the cell
	---@field JoinView fun(teamID: integer)
	---@field LeaveView fun(teamID: integer)
	---@field StepScan fun(frame: integer)
	---@field KnownAround fun(teamID: integer, x: number, z: number): number, number the two parts of ThreatAt: of units, with those that the army of the team remembers, and of buildings
	---@field NoticeDeath fun(unitID: integer) of any unit, while it can still be read: armies forget an enemy that dies in sight
	---@field KnownWithin fun(teamID: integer, x: number, z: number, radius: number): number threat of all cells with their centre in the circle
	---@field KnownMobile fun(teamID: integer): number, number threat of all known enemy units, with those that the army of the team remembers; the last frame in which the side saw a unit or a building of the enemy, -math.huge before
	--- targets.lua
	---@field ArmyStrength fun(teamID: integer): number threat of all groups of its army, but not of guards and damaged units that are away
	---@field SideStrength fun(teamID: integer): number the same of all teams of SimpleAI on its side
	---@field WayAround fun(teamID: integer, kind: SimpleAIGround, fromX: number, fromZ: number, x: number, z: number): SimpleAIPlace? past which a march avoids known turrets, nil = straight on
	---@field GroundOf fun(unitDefID: integer): SimpleAIGround on which the type can go
	---@field IsReachable fun(kind: SimpleAIGround, fromX: number, fromZ: number, x: number, z: number): boolean
	---@field BestTarget fun(teamID: integer, kind: SimpleAIGround, x: number, z: number, force: number, share: number): number?, number?, integer? x, z, cell; share of the margins of its level that the force needs, 0 = any target
	---@field NextPlace fun(teamID: integer, kind: SimpleAIGround, x: number, z: number, maxDistance: number, isScout: boolean?): number?, number?, integer? x, z, cell
	---@field EnemySide fun(teamID: integer, x: number, z: number): integer, number, number facing (0 = +z, 1 = +x, 2 = -z, 3 = -x), dirX, dirZ
	---@field EnemyStarts fun(teamID: integer): SimpleAIPlace[] where the enemy should have started, at least one place
	--- failures.lua
	---@field CanStandNear fun(unitDefID: integer, x: number, z: number, reach: number, fromX: number?, fromZ: number?): boolean does the ground let the type stand so near to the place, with fromX and fromZ on the side of the water where it comes from
	---@field LogFailure fun(teamID: integer, unitDefID: integer, x: number, z: number, cause: SimpleAIFailure) for all teams of its side
	---@field IsClosed fun(teamID: integer, unitDefID: integer, x: number, z: number, cause: SimpleAIFailure?): boolean after such a failure there, "reach" by default
	--- army.lua
	---@field NewGroup fun(teamID: integer): SimpleAIGroup
	---@field IsOnMap fun(x: number, z: number): boolean
	---@field IsOfKind fun(unitDefID: integer, kind: SimpleAIGround): boolean
	---@field JoinGroup fun(unitID: integer, unitDefID: integer, group: SimpleAIGroup) out of the one that it has
	---@field MoveMembers fun(from: SimpleAIGroup, to: SimpleAIGroup, kind: SimpleAIGround?, staying: number) of the team whose slot it is
	---@field SetGoal fun(group: SimpleAIGroup, state: string, cmdID: integer, goal: SimpleAIPlace, waterGoal: SimpleAIPlace?)
	---@field NewArmy fun(teamID: integer): SimpleAIArmy
	---@field PlanHome fun(teamID: integer, army: SimpleAIArmy, alarm: SimpleAIAlarm?)
	---@field PlanWatch fun(teamID: integer, army: SimpleAIArmy, alarm: SimpleAIAlarm?) those that it sends to an ally that is protected, see techer.lua
	---@field LineUp fun(wave: SimpleAIGroup, dirX: number, dirZ: number, isAttack: boolean?): integer[] gives its members their own places across that direction; those that have got one
	---@field VisitArmyUnit fun(unitID: integer, unitDefID: integer, teamID: integer)
	---@field LeaveGroup fun(unitID: integer)
	---@field RejoinGroup fun(unitID: integer, unitDefID: integer, group: SimpleAIGroup, wasAhead: boolean): boolean of a unit back from its repair, at a forward point or at home; false when the group is over
	---@field IsCovered fun(x: number, z: number, teamID: integer): boolean do allied units hold the place against what is known there, with the dial `cover`
	---@field RaiseAlarms fun(view: SimpleAIView)
	---@field GetAlarm fun(teamID: integer): SimpleAIAlarm? once the team reacts to it
	---@field BaseOf fun(teamID: integer): SimpleAIPlace of an own team or an ally
	---@field NoticeLoss fun(unitID: integer, unitDefID: integer, teamID: integer) of a unit that an enemy destroyed
	---@field WantsScout fun(teamID: integer, factoryDefID: integer): boolean
	---@field NoticeAircraft fun(teamID: integer, enemy: integer?)
	---@field AnswerAirAttack fun(teamID: integer, lostTurrets: integer)
	---@field FireManualWeapon fun(unitID: integer, manualFire: table): boolean
	---@field CoverAt fun(teamID: integer, x: number, z: number): number threat of the own waves near the place
	---@field AskEscort fun(unitID: integer, teamID: integer, x: number, z: number) for a builder that is sent to this place
	---@field DropEscort fun(unitID: integer) of a builder that is done, also one without a guard
	--- waves.lua
	---@field PlanArmy fun(teamID: integer)
	---@field OpenFront fun(teamID: integer, army: SimpleAIArmy, alarm: SimpleAIAlarm?): SimpleAIGroup? those that wait at the forward point, nil while nobody may wait there
	---@field IsLost fun(army: SimpleAIArmy, wave: SimpleAIGroup, x: number, z: number): boolean so far from its wave that home is nearer
	---@field WaveNear fun(army: SimpleAIArmy, unitDefID: integer, x: number, z: number): SimpleAIGroup? that a unit without one may join
	---@field ReactInContact fun(frame: integer) once per frame: waves that meet enemies look at their odds after a scan, and those in a line whether they go
	---@field WaitingGroup fun(teamID: integer): SimpleAIGroup? the wave that waits for its repair where it won a fight, with the dial `fieldMend`
	--- repair.lua
	---@field RepairPlace fun(teamID: integer): number, number, integer? x, z, the turret for construction there
	---@field SendToRepair fun(unitID: integer, unitDefID: integer, teamID: integer): boolean is it away for its repair
	---@field SendRepairer fun(unitID: integer, unitDefID: integer, teamID: integer): boolean is a constructor or commander sent to repair
	---@field HelpWithGun fun(unitID: integer, unitDefID: integer, teamID: integer): boolean is a builder sent to an unfinished gun turret
	--- commander.lua
	---@field IsCareful fun(teamID: integer): boolean
	---@field IsNearHome fun(home: { x: number, z: number }, x: number?, z: number?): boolean
	---@field MoveHome fun(unitID: integer, teamID: integer, options: integer)
	---@field CloakCommander fun(unitID: integer, unitTeam: integer)
	---@field CareForCommander fun(unitID: integer, teamID: integer)
	--- builders.lua
	---@field IsMarked fun(x: number, z: number, teamID: integer): boolean an alarm or a lost builder near it
	---@field IsSafe fun(x: number, z: number, teamID: integer): boolean not marked, and no known enemy near it
	---@field MayBuildAt fun(x: number, z: number, teamID: integer): boolean is it safe, or held by allies
	---@field RememberLoss fun(unitID: integer, unitDefID: integer, teamID: integer) of a unit that an enemy destroyed
	---@field ThreatNear fun(unitID: integer, teamID: integer): integer?, integer?, integer? an armed enemy to flee from, the nearest enemy unless that flies, its unitDefID
	---@field FleeFrom fun(unitID: integer, teamID: integer, enemy: integer): number, number goal x, z
	---@field DefendConstructor fun(unitID: integer)
	---@field StartNanoTurret fun(unitID: integer, options: integer?)
	---@field ReleaseStuckBuilder fun(unitID: integer)
	--- spots.lua
	---@field ForgetSpotsNear fun(extractorID: integer)
	---@field OpenSpot fun(teamID: integer, builderID: integer): table?, table?, integer? place, spot (nil on a metal map), extractorDefID
	---@field OpenSpotCount fun(teamID: integer, builderDefID: integer): integer free metal spots that a builder of the type could take for the team now
	---@field RememberLostSpot fun(extractorID: integer, teamID: integer) of one that an enemy destroyed
	---@field WasLost fun(teamID: integer, x: number, z: number): boolean did its side lose an extractor there
	--- blocks.lua
	---@field BlockPlace fun(unitID: integer, unitDefID: integer, home: table?, IsOpen: (fun(slot: table): boolean), HasGap: (fun(slot: table): boolean), nanoSite: SimpleAISite?): number?, number?, integer? x, z, facing
	---@field StartBlock fun(teamID: integer, unitDefID: integer, x: number, z: number, facing: integer)
	--- places.lua
	---@field SimpleBuildOrder fun(cUnitID: integer, building: integer, home: table?, near: integer[]?, at: (SimpleAIPlace|SimpleAIPost)?): boolean, boolean?, number?, number?, integer? is an order given, one to build, its x, z, facing
	---@field GunPost fun(teamID: integer, unitID: integer, frontGun: integer?, cheapGun: integer?): SimpleAIPost? for a builder with these gun turrets
	---@field FirstGunPost fun(teamID: integer, unitID: integer, gunDefID: integer): SimpleAIPost? for this gun turret, nil when the base has one or one is on its way there
	---@field OutpostPost fun(teamID: integer, unitID: integer, gunDefID: integer, extractor: SimpleAIPlace?): SimpleAIPost? on the enemy's side of that extractor, or of the nearest own one far from the base that should have a gun; nil for none, with the dial `outposts`
	---@field NanoFactory fun(teamID: integer, most: integer): integer? the factory beside which the next turret for construction belongs, nil when all have `most`
	---@field ClosePost fun(post: SimpleAIPlace|SimpleAIPost) no builder looks for a place there for a while
	---@field RadarPost fun(teamID: integer, unitID: integer, isIdle: boolean?): number?, number? x, z where the builder should build a radar
	---@field UncoveredCount fun(teamID: integer): integer how many things without a radar near them its last look found
	---@field Fits fun(unitDefID: integer, x: number, z: number, facing: integer): boolean, boolean? for the engine and not on a wreck; is only a wreck in the way
	--- front.lua
	---@field IsFieldOpen fun(teamID: integer, x: number, z: number): boolean may its builders go to wrecks there
	--- wrecks.lua
	---@field StepWrecks fun() once per frame in which no turn starts, only while ai.harvesting
	---@field BestField fun(teamID: integer, unitID: integer, unitDefID: integer, range: number): number?, number?, integer? x, z, cell
	---@field ClaimField fun(unitID: integer, cell: integer)
	---@field ReleaseField fun(unitID: integer) also of a unit without a claim
	---@field AvoidField fun(unitID: integer) the one that it has claimed
	---@field FieldMetal fun(teamID: integer): number its share of what its resurrection bots may go to
	---@field FieldObjectives fun(teamID: integer): SimpleAIFieldObjective[] the fields that an army should hold for its reclaimers, with the dial `fieldWorth`
	---@field VisitResurrector fun(unitID: integer, unitDefID: integer, teamID: integer)
	--- techer.lua
	---@field SafetyOf fun(teamID: integer): number, boolean, integer of its base: distance to the nearest start of the enemy; is it at an end of the line of its side; how many allies stand between it and the enemy
	---@field StartTechRole fun(teamID: integer, isFirst: boolean) of the team that builds T2 for its side, or of one that follows
	---@field LeaveT1 fun(teamID: integer, progress: number, isInAlarm: boolean) once per turn: what its T1 factories do while so much of its T2 factory is built, 0 to 1
	---@field IsOldFactory fun(factoryID: integer, teamID: integer): boolean is it a T1 factory that it reclaims
	---@field ReclaimOldFactory fun(unitID: integer, unitDefID: integer, teamID: integer, home: { x: number, z: number }?): boolean does the builder or the turret for construction reclaim one
	---@field LeaveTechRole fun(teamID: integer)
	--- cooperation.lua
	---@field Cooperate fun(teamID: integer) at the start of its turn: renews the plan of its side and pays its share
	---@field LeaveCooperation fun(teamID: integer) of a team that is released
	---@field AdvancedFactoryFor fun(teamID: integer): integer?, string the T2 factory that its constructors should build, and its kind
	---@field AdvancedTeamOf fun(teamID: integer): integer?, string? the team that builds the T2 factory for it, which can be itself, and the kind of that; nil without a plan
	---@field SavesForAdvanced fun(teamID: integer): boolean, integer? does it spend on nothing but its T2 factory, and that one while under construction
	---@field MayOrderArmy fun(teamID: integer, factoryDefID: integer?): boolean does this factory make army units, or does the team save for T2 or make only T2 ones
	---@field NoticeUpgrade fun(teamID: integer, builderID: integer, extractorDefID: integer) of a T2 constructor that is sent to replace an extractor
	---@field HasAdvanced fun(teamID: integer): boolean has any team, also a human one, a T2 constructor or a T2 factory more than half built
	---@field NextReceiver fun(teamID: integer): integer?, integer the ally that gets the next T2 constructor of this team, nil = it keeps that one; how many it still makes for others
	---@field HandOver fun(unitID: integer, unitDefID: integer, teamID: integer, isFree: boolean): boolean is a T2 constructor given away, or on its way to that ally
	--- economy.lua
	---@field DgunEnergy fun(teamID: integer): number what the team should have in stock for the d-gun of its commander
	---@field MendersWanted fun(teamID: integer): integer units that should do nothing but repair
	---@field IsPausing fun(builderID: integer, teamID: integer): boolean
	---@field SimpleConstructionProjectSelection fun(unitID: integer, unitDefID: integer, unitTeam: integer)
	---@field SimpleFactoryProjectSelection fun(unitID: integer, unitDefID: integer, unitTeam: integer)
	--- adoption.lua
	---@field AdoptTeam fun(teamID: integer)
	---@field ReleaseTeam fun(teamID: integer)
	local ai = {
		BUILDER_SIGHT_RANGE = 500,
		EXTRACTOR_WORTH = 1500, -- as a target, besides its cost: metal that one brings in within ten minutes
		FRONTS = { [0] = { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } }, ---@type table<integer, any> facing -> direction in x and z
		-- Straight towards the enemy, or up to a right angle away from there: cosine and sine.
		TURNS = { { 1, 0 }, { 0.707, 0.707 }, { 0.707, -0.707 }, { 0, 1 }, { 0, -1 } }, ---@type any[]
		ANTI_AIR = {
			-- Aircraft count as seen within this range of a building.
			BASE_SIGHT_RANGE = 1500,
			-- Turrets that a team wants after seeing an aircraft; every loss to one adds another.
			SEEN = 2,
			-- No project adds anti-air turrets from this number on.
			MAX = 8,
		},

		-- These change while the game runs, like slotTeamID.
		slotFrame = 0, -- frame at which the slot began
		turnFrames = 0, ---@type integer from one slot of a team to its next one
		slotUnits = {}, ---@type table<integer, integer> of the team at the start of the slot, some may be gone by now
		slotVisits = {}, ---@type integer[] the same units in the order of their visits, the last one comes first
		SimpleAITeamIDsCount = 0, ---@type integer
		allyCommanders = {}, ---@type table<integer, integer> allyTeamID -> commanders alive, of every ally team
		harvesting = false, ---@type boolean some team played here has units that go for wrecks, if only bots
		lastStarted = 0, ---@type integer builderID of the last building that was started

		-- frame budget
		queriesLeft = 0, ---@type number engine queries that searches may still make in this frame before builders wait
		armyOrdersLeft = 0, ---@type integer orders that army units can still get in this frame
		waitingBuilders = {}, ---@type table<integer, integer?> builderID -> teamID, of those in the queue for a project
		-- allyTeamID -> metal spot -> its extractor, see spots.lua
		spotUnits = {}, ---@type table<integer, table<table, integer|boolean|nil>?>

		-- By teamID
		allyTeamOf = allyTeamOf,
		SimpleAITeamIDs = {}, ---@type integer[] a list
		SimpleFactories = {}, -- unitDefID -> number of them, nil for a team not played here
		isDefenderAI = {},
		antiAirCount = {},
		antiAirWanted = {},
		isAdopted = {}, ---@type table<integer, true?> true for teams that joined during the game and can be released
		levelOf = {}, ---@type table<integer, SimpleAILevel> its row in levels.lua
		seesAll = {}, ---@type table<integer, boolean> it also knows of the enemies that its side does not see
		needsCount = {}, ---@type table<integer, true?> true for new teams, whose units the next frame counts
		commanderHome = {}, ---@type table<integer, { x: number, z: number }> where its commanders are at home
		commanderStart = {}, ---@type table<integer, { x: number, z: number }> its first home
		advancedPlans = {}, ---@type table<integer, SimpleAIAdvancedPlan?> by allyTeamID, how the teams of a side get to T2 together, see cooperation.lua
		soloPlans = {}, ---@type table<integer, SimpleAIAdvancedPlan?> by teamID, of a team that gets there alone, before that of its side
		techers = {}, ---@type table<integer, true?> teams that build T2 for their side, and later those with a finished T2 factory of their own, until it is lost, see techer.lua
		hasLeftT1 = {}, ---@type table<integer, true?> of these, those whose T2 factory is finished: no T1 army or T1 factory any more
		isProtected = {}, ---@type table<integer, boolean?> of these, true for one whose allies protect it now, false when they do not need to any more

		-- What the sides know (sight.lua, targets.lua) and where the armies go (army.lua, waves.lua). Threat is strength in metal.
		CELLS = {
			SIZE = 512, -- elmos
			COLUMNS = math.ceil(Game.mapSizeX / 512),
			ROWS = math.ceil(Game.mapSizeZ / 512),
		},
		viewOf = {}, ---@type table<integer, SimpleAIView> by teamID, the same for all teams of one side
		armies = {}, ---@type table<integer, SimpleAIArmy> by teamID, from its first turn on
		lastGroupOrder = 0, ---@type integer number of the last goal that any group got
		groupOf = {}, ---@type table<integer, SimpleAIGroup?> by unitID, of the units that have joined one
		memberOf = {}, ---@type table<integer, SimpleAIMember?> by unitID, of the same units
		orderOf = {}, ---@type table<integer, integer?> by unitID, number of the goal it last got an order for
		orderedAt = {}, ---@type table<integer, integer?> by unitID, frame of that order
		arrivedAt = {}, ---@type table<integer, integer?> by unitID, number of the goal it last reached, of its present group
		inRepair = {}, ---@type table<integer, SimpleAIRepairTrip?> by unitID, of the units that are away for their repair
		guardOf = {}, ---@type table<integer, integer?> builderID -> the army unit that guards it
		fleesUntil = {}, ---@type table<integer, integer?> by unitID, frame until which a unit that stays behind walks from an enemy
		menders = {}, ---@type table<integer, integer?> unitID -> teamID, of resurrection bots that do nothing but repair
		forwardPoints = {}, ---@type table<integer, SimpleAIForwardPoint?> by teamID, open to all teams of its side
		heldFields = {}, ---@type table<integer, table<integer, SimpleAIGroup?>> allyTeamID -> cell of a wreck field -> the wave that holds it
		-- By unitDefID; the numbers exist for every type.
		threat = {}, ---@type table<integer, number> 0 for unarmed and anti-air ones
		targetWorth = {}, ---@type table<integer, number> of buildings and commanders, 0 for the others
		isFixed = {}, ---@type table<integer, true?> cannot move, also construction turrets
		standsOnLand = {}, ---@type table<integer, true?>
		standsOnWater = {}, ---@type table<integer, true?>
		scoutOf = {}, ---@type table<integer, integer?> of a factory, the type it builds as a scout
		isScout = {}, ---@type table<integer, true?> cheap and fast enough for one
		staysBehind = {}, ---@type table<integer, true?> anti-air units on the ground, and unarmed ones with a radar or a jammer
		isMobileRadar = {}, ---@type table<integer, true?> those of them with a long radar range
		standBack = {}, ---@type table<integer, number> elmos behind the goal of its group, by weapon range
		speedOf = {}, ---@type table<integer, number> elmos per second
		moveKindOf = {}, ---@type table<integer, SimpleAIMoveKind?> nil for what cannot move
		isSiege = {}, ---@type table<integer, true?> army units that reach further on the ground than every T1 gun turret
		isFront = {}, ---@type table<integer, true?> tough army units of a short range, which go before the others

		-- The units that a team had when it joined, until each one got its first orders.
		firstOrders = {
			UNITS_PER_FRAME = 6, -- each one costs up to 0.1 ms
			waiting = {}, ---@type table<integer, table<integer, true?>?> teamID -> unitIDs
			left = 0, ---@type integer units that can still get them in this frame
		},

		-- By builderID
		searchRing = {}, -- where to go on with a search for a place that is not over, see places.lua
		areaWorkEnds = {}, ---@type table<integer, integer?> of its area or guard order, which never ends: frame of its next project
		unreachableSpots = {}, ---@type table<integer, table<table, true?>?> spots it was sent to in vain
		noSpotUntil = {}, ---@type table<integer, integer?> frame until which it looks for no metal spot, after a search without one
		storedJobs = {}, ---@type table<integer, SimpleAIStoredJobs?> what it builds before it looks at the needs of its team
		buildWaits = {}, ---@type table<integer, table?> how it gets on with its way, see SimpleAIBuilderWay in builders.lua
		giftWalks = {}, ---@type table<integer, SimpleAIGiftWalk?> of a T2 constructor on its way to a human ally or another AI

		-- By commanderID
		aiCommanders = {}, ---@type table<integer, integer> teamID, of the teams played here
		careFrame = {}, ---@type table<integer, integer> frame of each slot in which it is cared for, stays when it is gone
		interruptedBuild = {}, ---@type table<integer, number[]?> build order that its shots replaced
		lastHealth = {}, ---@type table<integer, number> health at the previous care pass
		commanderRetreats = {}, -- true while it stays out of danger
		nextMove = {}, ---@type table<integer, integer> frame from which it may dodge or retreat elsewhere
		dgunFrom = {}, ---@type table<integer, table<integer, number>?> enemyID in its range -> frame from which it may shoot it
		nextShot = {}, ---@type table<integer, number?> frame from which it may shoot again
		hitUntil = {}, ---@type table<integer, number?> frame from which it answers a hit, nil = none is waiting
		lostFrom = {}, ---@type table<integer, number?> frame from which it leaves a lost base, nil = it is in none

		-- By unitDefID, filled by defs.lua
		SimpleManualFireDefs = {}, ---@type table<integer, table?>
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
		cloaksWhenFinished = {},
		dgunImmune = {},
		maxWeaponRange = {}, ---@type table<integer, number> of its longest weapon, whatever that hits
		groundRange = {}, ---@type table<integer, number> of what it fights on the ground with
		buildDistance = {},
		minGroundHeight = {}, -- lowest ground it can stand on
		maxGroundHeight = {},
		actingDefs = {}, -- defs that get orders; the other units are skipped
		gapOf = {}, ---@type table<integer, number?> elmos from edge to edge around a fixed type, nil = 48
		fixedSize = {}, ---@type table<integer, { x: number, z: number }?> footprint of a fixed type in elmos, at facing 0
		blockOf = {}, ---@type table<integer, { columns: integer, rows: integer }?> of the types that stand in blocks
		energyStorageOf = {}, ---@type table<integer, number?> what an energy storage adds, also an advanced one, which nobody builds
		metalStorageOf = {}, ---@type table<integer, number?> the same of metal
		converterUse = {}, ---@type table<integer, number?> energy per second that a converter takes at most

		-- What stands where on the sides played here. Units that are gone stay in both until something needs to know.
		sites = {}, ---@type table<integer, SimpleAISite?> by unitID, of everything fixed
		laneSites = {}, ---@type table<integer, SimpleAISite[]> by allyTeamID, of the factories with a lane
		radarSites = {}, ---@type table<integer, SimpleAISite[]> by allyTeamID, of the buildings with a radar
		gunSites = {}, ---@type table<integer, SimpleAISite?> by unitID, of the gun turrets that nobody saw finished yet

		-- factories
		teams = {}, ---@type table<integer, SimpleAITeam> by teamID
		mainFactory = {}, ---@type table<integer, integer?> teamID -> its first factory, after a loss the next one that has a turn
		sinceConstructor = {}, ---@type table<integer, integer?> factoryID -> units it was given after its last constructor
		unitClass = {}, ---@type table<integer, string?> "army", "antiAir", "resurrector", or nil: never ordered
		isConstructor = {}, -- the defs that count as constructors
		isAdvancedConstructor = {}, ---@type table<integer, true?> those of them of tech level 2 or higher
		constructorOf = {}, ---@type table<integer, integer?> factoryDefID -> the constructor it builds
		factoryKind = {}, ---@type table<integer, string> where its constructor works, see defs.lua
		isAdvancedFactory = {}, ---@type table<integer, boolean>
		metalCost = {}, ---@type table<integer, number>
		energyCost = {}, ---@type table<integer, number>
		buildValue = {}, ---@type table<integer, number> metal, or the energy in metal when that is more

		-- builders by need
		plans = {}, ---@type table<integer, SimpleAIPlan?> by builderID, until it starts, is idle, sent elsewhere or gone
		claims = {}, ---@type table<integer, table<table, integer?>> allyTeamID -> metal spot -> the builder that plans on it
		danger = {}, ---@type table<integer, SimpleAIDanger[]> by allyTeamID, places that builders keep away from
		nextProject = {}, ---@type table<integer, integer?> builderID -> frame until which it pauses
		leftOutNeeds = {}, ---@type table<integer, table<string, integer>?> builderID -> need or kind of factory without a place -> frame
		energyOutput = {}, ---@type table<integer, number?> by unitDefID, per second with the average wind, nil for none
		isWind = {}, ---@type table<integer, true?> by unitDefID, generators whose energy comes and goes
		extractorEnergy = {}, ---@type table<integer, number?> by unitDefID, per second that an extractor needs, else nil
		isTurret = {}, ---@type table<integer, true?> by unitDefID, neither those against aircraft nor silos and shields
		isRadar = {}, ---@type table<integer, true?> by unitDefID, buildings
		isAdvancedRadar = {}, ---@type table<integer, true?> those of them of tech level 2 or higher
	}
	for _, allyTeamID in pairs(allyTeamOf) do
		ai.claims[allyTeamID], ai.danger[allyTeamID] = {}, {}
		ai.laneSites[allyTeamID], ai.radarSites[allyTeamID] = {}, {}
		ai.heldFields[allyTeamID] = {}
	end

	local LANE_LENGTH = 640 -- in front of a factory, in which only an extractor may stand
	local LEAST_GAP = 48 -- between two buildings, wide enough for most units
	local LAST_CARE_FRAME = 13 -- of the 15 frames of a slot; none is cared for in the first one, 0, which costs most
	-- For a builder whose order for a gun turret or a radar came to nothing, 0 = it tries again at once.
	local NO_POST_FRAMES = 900

	-- "outpost" is a gun turret in front of an extractor far from the base, "turret" any other one. "recycle" is an old
	-- factory to reclaim.
	---@alias SimpleAINeed "factory" | "antiAir" | "energy" | "extractor" | "nano" | "converter" | "turret" | "outpost" | "radar" | "wreck" | "storage" | "metalStorage" | "mend" | "help" | "recycle"

	-- By what a unit moves on: "land" ends at shallow water, "amphibious" goes along the ground under it, "hover" over it, and
	-- "ship" is also for submarines.
	---@alias SimpleAIMoveKind "land" | "amphibious" | "hover" | "ship" | "air"

	-- Why a job came to nothing. "reach": units like the one that went there cannot get there; its unitDefID tells its kind
	-- of movement, which the place is closed for. "room": this type of building does not fit there, by its own unitDefID.
	---@alias SimpleAIFailure "reach" | "room"

	---@class SimpleAIStoredJob a building that a builder keeps for later
	---@field need SimpleAINeed
	---@field defID integer
	---@field x number of a gun turret before an extractor the place of that
	---@field z number
	---@field facing integer?
	---@field spot table?
	---@field post SimpleAIPost?
	---@field ends integer frame until which it counts
	---@field isRetry boolean? it was resumed once already

	---@class SimpleAIStoredJobs
	---@field resumed SimpleAIStoredJob? the one that the builder fled from
	---@field followUp SimpleAIStoredJob? the one that goes with its last building, as a gun turret before an extractor

	---@class SimpleAIFieldObjective a rich field of wrecks with reclaimers near it
	---@field x number
	---@field z number
	---@field cell integer
	---@field metal number of it and the cells around

	---@class SimpleAIPlan what a builder was last sent to build or to help with, or the wrecks or the damaged units it was sent to
	---@field teamID integer
	---@field need SimpleAINeed
	---@field amount number that it adds to the planned ones of the team
	---@field defID integer? nil for wrecks, repairs, help and old factories
	---@field spot table? the metal spot it claims
	---@field x number?
	---@field z number?
	---@field facing integer?
	---@field site SimpleAISite? of a building
	---@field post SimpleAIPost? of a gun turret or a radar

	---@class SimpleAIArea a rectangle by its centre
	---@field x number
	---@field z number
	---@field halfX number
	---@field halfZ number

	---@class SimpleAISite: SimpleAIArea what a building or another fixed thing covers
	---@field defID integer
	---@field gap number that it wants to its neighbours, from edge to edge
	---@field lane SimpleAIArea? of a factory whose units drive or walk out of it
	---@field unitID integer? of one that stands
	---@field allyTeamID integer? of one that stands, as SimpleAI can play both sides
	---@field taken table<integer, integer>? side for a type of building -> frame until which it counts as taken

	---@class SimpleAIBlock: SimpleAISite a rectangle for buildings of one type, side by side
	---@field facing integer
	---@field columns integer
	---@field rows integer
	---@field unusable table<integer, true?> by the number of the place in the block
	---@field isFull boolean? no place in it can be used, worked out when a builder of the type looks
	---@field usedAt integer frame in which a builder was last sent to it

	---@class SimpleAIDanger
	---@field x number
	---@field z number
	---@field ends integer frame

	local SimpleAITeamIDs, needsCount = ai.SimpleAITeamIDs, ai.needsCount
	local SimpleFactories, antiAirCount, antiAirWanted = ai.SimpleFactories, ai.antiAirCount, ai.antiAirWanted
	local isDefenderAI = ai.isDefenderAI
	local commanderHome, commanderStart, aiCommanders = ai.commanderHome, ai.commanderStart, ai.aiCommanders
	local SimpleFactoriesDefs, SimpleExtractorDefs = ai.SimpleFactoriesDefs, ai.SimpleExtractorDefs
	local SimpleAntiAirTurretDefs, SimpleCommanderDefs, isCommander =
		ai.SimpleAntiAirTurretDefs, ai.SimpleCommanderDefs, ai.isCommander
	local searchRing, areaWorkEnds, buildWaits = ai.searchRing, ai.areaWorkEnds, ai.buildWaits
	local unreachableSpots, interruptedBuild, lastHealth = ai.unreachableSpots, ai.interruptedBuild, ai.lastHealth
	local commanderRetreats, nextMove, careFrame = ai.commanderRetreats, ai.nextMove, ai.careFrame
	local teams, mainFactory, sinceConstructor = ai.teams, ai.mainFactory, ai.sinceConstructor
	local unitClass, isConstructor, metalCost = ai.unitClass, ai.isConstructor, ai.metalCost
	local plans, energyOutput, extractorEnergy = ai.plans, ai.energyOutput, ai.extractorEnergy
	local isTurret, isNanoTurret, isRadar = ai.isTurret, ai.isNanoTurret, ai.isRadar
	local energyStorageOf, metalStorageOf = ai.energyStorageOf, ai.metalStorageOf
	local isWind, isFixed, isAdvancedConstructor = ai.isWind, ai.isFixed, ai.isAdvancedConstructor
	local sites, laneSites, fixedSize, converterUse = ai.sites, ai.laneSites, ai.fixedSize, ai.converterUse

	---@return SimpleAITeam
	local function NewTeam()
		---@class SimpleAITeam units count from the start of their construction
		---@field readFrame integer? when economy.lua read the resources
		---@field metalTotal number? all the metal it had got by then
		---@field overflowSince integer? frame since which it has more metal than it spends
		---@field character integer? rolled once, so that not all teams look the same
		---@field energyTotal number? all the energy it had got by readFrame
		---@field addedStorage number? what its finished energy storages added at readFrame
		---@field fullSince integer? frame since which its metal storage is nearly full
		---@field pastAlarm SimpleAIAlarm? the last one that is over, nil once a builder went there
		---@field energyUse number? energy per second that it spends without its converters, the mean of a while
		--- Gun turrets before extractors far from the base, which the need "turret" and the limit of a commander leave out:
		---@field outpostGuns table<integer, true?>? by unitID
		---@field outposts integer? how many
		---@field outpostMetal number?
		---@field outpostBuilder integer? gets the order for one at the moment
		local team = {
			constructors = 0,
			advancedConstructors = 0, -- of these
			constructorsOrdered = 0, -- so far
			resurrectors = 0,
			army = {}, ---@type table<integer, integer> unitDefID -> units
			armyUnits = 0,
			armyMetal = 0, ---@type number
			antiAirMetal = 0, ---@type number
			metalIncome = 0, ---@type number per second, with wreckage
			receivedMetal = 0, ---@type number all that allies sent it for its T2 factory
			receivedRead = 0, ---@type number of that by readFrame
			receivedIncome = 0, ---@type number per second, the part of its metalIncome from them

			-- builders by need
			factories = 0, ---@type integer
			extractors = 0,
			extractorEnergy = 0, ---@type number per second that they need
			metalStock = 0, ---@type number
			metalShare = 0, ---@type number of its storage that is full
			-- Of its storage without what metal storages add: one built for metal that nobody spends would hide that metal.
			ownMetalShare = 0, ---@type number
			stockIncome = 0, ---@type number metal per second that its stock counts as
			energyShare = 0, ---@type number of its storage without addedStorage
			energyStock = 0, ---@type number
			isEnergyHigh = false, -- its storage is nearly full, addedStorage as far as converters let it
			isEnergyFalling = false, -- between the last two readings
			energyIncome = 0, ---@type number per second
			energyOutput = 0, ---@type number per second of all its units, also unfinished ones
			steadyOutput = 0, ---@type number of that from buildings, without wind generators
			converterUse = 0, ---@type number per second that all its converters take at most, also unfinished ones
			armyMetalBuilt = 0, ---@type number of every army unit it ever got
			turretMetal = 0, ---@type number
			guns = 0, -- turrets by number
			plannedGuns = 0, -- those that its builders are on the way to
			nanoTurrets = 0,
			radars = 0,
			mobileRadars = 0,
			energyStorages = 0,
			metalStorages = 0,
			blocks = {}, ---@type SimpleAIBlock[]
			-- What its builders are on the way to: extractors and so on by number, energy per second, turrets by their metal.
			planned = {
				factory = 0,
				antiAir = 0,
				energy = 0, ---@type number
				extractor = 0,
				nano = 0,
				converter = 0,
				turret = 0, ---@type number
				outpost = 0,
				radar = 0,
				wreck = 0, ---@type integer
				storage = 0,
				metalStorage = 0,
				mend = 0,
				help = 0, -- with a T2 factory under construction
				recycle = 0, ---@type integer
			},
			noAdvancedUntil = 0, ---@type integer frame, a constructor found no place for an advanced factory
			noSpotUntil = 0, ---@type integer frame, a constructor found no metal spot to take
			lastRing = {}, ---@type table<integer, integer?> unitDefID -> circle around the base in which it last found a place
		}
		return team
	end

	function ai.AddTeam(teamID, isDefender)
		needsCount[teamID] = true
		ai.SimpleAITeamIDsCount = ai.SimpleAITeamIDsCount + 1
		SimpleAITeamIDs[ai.SimpleAITeamIDsCount] = teamID
		SimpleFactories[teamID] = {}
		antiAirCount[teamID] = 0
		antiAirWanted[teamID] = 0
		isDefenderAI[teamID] = isDefender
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

	-- What a team has, so that its builders know what it needs.
	local function CountUnit(unitDefID, teamID, change)
		local team, energy = teams[teamID], change * (energyOutput[unitDefID] or 0)
		team.energyOutput = team.energyOutput + energy
		if isFixed[unitDefID] and not isWind[unitDefID] then
			team.steadyOutput = team.steadyOutput + energy
		end
		team.converterUse = team.converterUse + change * (converterUse[unitDefID] or 0)
		if unitClass[unitDefID] then
			CountArmyUnit(team, unitDefID, change)
		elseif isConstructor[unitDefID] then
			team.constructors = team.constructors + change
			team.advancedConstructors = team.advancedConstructors + (isAdvancedConstructor[unitDefID] and change or 0)
		elseif SimpleFactoriesDefs[unitDefID] then
			team.factories = team.factories + change
			SimpleFactories[teamID][unitDefID] = (SimpleFactories[teamID][unitDefID] or 0) + change
		elseif SimpleExtractorDefs[unitDefID] then
			team.extractors = team.extractors + change
			team.extractorEnergy = team.extractorEnergy + change * (extractorEnergy[unitDefID] or 0)
		elseif SimpleAntiAirTurretDefs[unitDefID] then
			antiAirCount[teamID] = antiAirCount[teamID] + change
		elseif isTurret[unitDefID] then
			team.turretMetal = team.turretMetal + change * metalCost[unitDefID]
			team.guns = team.guns + change
		elseif isNanoTurret[unitDefID] then
			team.nanoTurrets = team.nanoTurrets + change
		elseif isRadar[unitDefID] then
			team.radars = team.radars + change
		elseif ai.isMobileRadar[unitDefID] then
			team.mobileRadars = team.mobileRadars + change
		elseif energyStorageOf[unitDefID] then
			team.energyStorages = team.energyStorages + change
		elseif metalStorageOf[unitDefID] then
			team.metalStorages = team.metalStorages + change
		end
	end

	local function CountCommander(unitDefID, teamID, change)
		if isCommander[unitDefID] then
			local allyCommanders, allyTeamID = ai.allyCommanders, allyTeamOf[teamID]
			allyCommanders[allyTeamID] = (allyCommanders[allyTeamID] or 0) + change
		end
	end

	function ai.LaneOf(site, facing, length)
		local dirX, dirZ = ai.FRONTS[facing][1], ai.FRONTS[facing][2]
		return {
			x = site.x + dirX * (site.halfX + length / 2),
			z = site.z + dirZ * (site.halfZ + length / 2),
			halfX = dirX == 0 and site.halfX or length / 2,
			halfZ = dirZ == 0 and site.halfZ or length / 2,
		}
	end

	local function NewSite(unitDefID, x, z, facing)
		local size = fixedSize[unitDefID] --[[@as { x: number, z: number }]]
		local halfX, halfZ = size.x / 2, size.z / 2
		if facing % 2 == 1 then
			halfX, halfZ = halfZ, halfX
		end
		local gap = ai.gapOf[unitDefID] or LEAST_GAP
		local site = { defID = unitDefID, x = x, z = z, halfX = halfX, halfZ = halfZ, gap = gap } ---@type SimpleAISite
		if SimpleFactoriesDefs[unitDefID] and ai.factoryKind[unitDefID] ~= "air" then
			site.lane = ai.LaneOf(site, facing, LANE_LENGTH)
		end
		return site
	end

	local function IsPlayedSide(allyTeamID)
		for i = 1, ai.SimpleAITeamIDsCount do
			if allyTeamOf[SimpleAITeamIDs[i]] == allyTeamID then
				return true
			end
		end
		return false
	end

	-- Units of the sides played here. An enemy only takes the unitID off a unit that is gone.
	local function AddSite(unitID, unitDefID, teamID)
		local allyTeamID, site = allyTeamOf[teamID], nil ---@type integer, SimpleAISite?
		if fixedSize[unitDefID] and IsPlayedSide(allyTeamID) then
			local x, _, z = spGetUnitPosition(unitID)
			---@cast x number
			---@cast z number
			local new = NewSite(unitDefID, x, z, Spring.GetUnitBuildFacing(unitID))
			new.unitID, new.allyTeamID = unitID, allyTeamID
			if new.lane then
				table.insert(laneSites[allyTeamID], new)
			end
			if isRadar[unitDefID] then
				table.insert(ai.radarSites[allyTeamID], new)
			end
			site = new
		end
		sites[unitID], ai.gunSites[unitID] = site, isTurret[unitDefID] and site or nil
	end

	-- The frame of a slot in which the fewest commanders are cared for.
	local function FreeCareFrame()
		local commanders, best = {}, 1 ---@type table<integer, integer?>, integer
		for unitID in pairs(aiCommanders) do
			local frame = careFrame[unitID]
			commanders[frame] = (commanders[frame] or 0) + 1
		end
		for frame = 2, LAST_CARE_FRAME do
			if (commanders[frame] or 0) < (commanders[best] or 0) then
				best = frame
			end
		end
		return best
	end

	local function AddUnit(unitID, unitDefID, teamID)
		CountCommander(unitDefID, teamID, 1)
		AddSite(unitID, unitDefID, teamID)
		if not SimpleFactories[teamID] then
			return
		end
		CountUnit(unitDefID, teamID, 1)
		if unitClass[unitDefID] then
			teams[teamID].armyMetalBuilt = teams[teamID].armyMetalBuilt + metalCost[unitDefID]
		elseif SimpleFactoriesDefs[unitDefID] then
			mainFactory[teamID] = mainFactory[teamID] or unitID
		elseif SimpleCommanderDefs[unitDefID] then
			-- One that comes from another team played here keeps its frame, or it could be cared for twice in a slot.
			careFrame[unitID] = careFrame[unitID] or FreeCareFrame()
			aiCommanders[unitID] = teamID
			if not commanderHome[teamID] then
				local x, _, z = spGetUnitPosition(unitID)
				---@cast x number
				commanderStart[teamID] = { x = x, z = z }
				commanderHome[teamID] = commanderStart[teamID]
			end
		end
	end

	local function CountPlan(teamID, need, amount, change)
		local team = teams[teamID]
		team.planned[need] = team.planned[need] + change * amount
		team.plannedGuns = team.plannedGuns + ((need == "turret" or need == "outpost") and change or 0)
	end

	-- When its order came to nothing, the builder does not try the same metal spot again, and no gun turret or radar for a
	-- while. Their post is closed for the others, too, as nobody may be able to reach it.
	local function DropPlan(builderID, isInVain)
		local plan = plans[builderID]
		if not plan then
			return
		end
		plans[builderID] = nil
		CountPlan(plan.teamID, plan.need, plan.amount, -1)
		if plan.spot then
			ai.claims[allyTeamOf[plan.teamID]][plan.spot] = nil
			unreachableSpots[builderID] = unreachableSpots[builderID] or {}
			unreachableSpots[builderID][plan.spot] = isInVain
		end
		if isInVain and (plan.need == "turret" or plan.need == "outpost" or plan.need == "radar") then
			ai.leftOutNeeds[builderID] = ai.leftOutNeeds[builderID] or {}
			ai.leftOutNeeds[builderID][plan.need] = ai.slotFrame + NO_POST_FRAMES
			if plan.post then
				ai.ClosePost(plan.post)
			end
		end
		if plan.need == "wreck" then
			ai.ReleaseField(builderID)
		end
	end

	-- Call it with the order to build, so that other builders do not answer the same need or go to the same metal spot.
	-- For wrecks call it before ClaimField, as it drops the claim of the plan before.
	function ai.SetPlan(builderID, teamID, need, amount, unitDefID, spot, x, z, facing)
		DropPlan(builderID)
		local plan = { teamID = teamID, need = need, amount = amount, defID = unitDefID, spot = spot }
		plan.x, plan.z, plan.facing = x, z, facing
		plan.site = x and fixedSize[unitDefID] and NewSite(unitDefID, x, z, facing) or nil
		plans[builderID] = plan
		CountPlan(teamID, need, amount, 1)
		if spot then
			ai.claims[allyTeamOf[teamID]][spot] = builderID
		end
	end

	-- From now on CountUnit counts the building, and an extractor occupies its spot.
	function ai.StartPlan(builderID, unitDefID)
		ai.lastStarted = builderID or 0
		local plan = plans[builderID]
		if plan and plan.defID == unitDefID then
			DropPlan(builderID)
		end
	end

	function ai.ForgetUnit(unitID, teamID)
		DropPlan(unitID)
		ai.DropEscort(unitID)
		ai.nextProject[unitID] = nil
		ai.leftOutNeeds[unitID] = nil
		ai.waitingBuilders[unitID] = nil
		searchRing[unitID] = nil
		areaWorkEnds[unitID] = nil
		unreachableSpots[unitID] = nil
		ai.noSpotUntil[unitID], ai.storedJobs[unitID] = nil, nil
		buildWaits[unitID] = nil
		ai.giftWalks[unitID] = nil
		interruptedBuild[unitID] = nil
		aiCommanders[unitID] = nil
		lastHealth[unitID] = nil
		commanderRetreats[unitID] = nil
		nextMove[unitID] = nil
		ai.dgunFrom[unitID], ai.nextShot[unitID], ai.hitUntil[unitID], ai.lostFrom[unitID] = nil, nil, nil, nil
		sinceConstructor[unitID] = nil
		ai.fleesUntil[unitID], ai.menders[unitID] = nil, nil
		if mainFactory[teamID] == unitID then
			mainFactory[teamID] = nil
		end
		ai.LeaveGroup(unitID)
		ai.ReleaseField(unitID)
	end

	-- Every unit of the new teams, but only the commanders of the others, which nobody counts while the gadget sleeps, and
	-- what the allies of a team have built.
	function ai.CountUnits()
		ai.allyCommanders = {}
		for unitID in pairs(sites) do
			sites[unitID] = nil
		end
		for teamID in pairs(allyTeamOf) do
			if needsCount[teamID] then
				needsCount[teamID] = nil
				SimpleFactories[teamID], antiAirCount[teamID] = {}, 0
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
				local units = IsPlayedSide(allyTeamOf[teamID]) and spGetTeamUnits(teamID) or {}
				for i = 1, #units do
					AddSite(units[i], spGetUnitDefID(units[i]), teamID)
				end
			end
		end
	end

	ai.CountUnit = CountUnit
	ai.CountCommander = CountCommander
	ai.AddUnit = AddUnit
	ai.DropPlan = DropPlan
	ai.NewSite = NewSite
	return ai
end

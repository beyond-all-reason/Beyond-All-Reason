-- context.lua -----------------------------------------------------------------
-- The table `pve` that the files of a horde mode share: its state, and what each file adds to it.
--  - Its tables are made here and never replaced: keep them in a local, empty them in place.
--    Its numbers and flags change: read them as pve.x.
--  - The files load in the order below. While one loads, it can use only what it and the files before it added.
--  - Call its functions as pve.x(), never through a local taken at load: specs and the bench replace them.
--  - A name that is not declared here is an error in the specs.

local SetListUtilities = require("common/SetList")
local WorkQueue = require("luarules/gadgets/include/work_queue")

---@class SetList
---@field list table array without holes
---@field count integer
---@field Add fun(self: SetList, key: any)
---@field Remove fun(self: SetList, key: any)
---@field GetRandom fun(self: SetList): any nil when empty

--------------------------------------------------------------------------------
-- Config: the spawn_defs file of the mode with the neutral names of common/pve_modes.lua
--------------------------------------------------------------------------------

---@class PveSquadRole a row of squadRoles; when several rows have a unit, the last one is its role
---@field name string
---@field units table<UnitDefID, any>|"canFly"|nil nil for the roles that are rolled
---@field order string key in squadOrders (squads.lua)
---@field target "squad"|"random" of the squad, or a new random one for each order
---@field life integer waves
---@field regroup boolean|nil

---@class PveTurret a row of turrets
---@field minAnger number inclusive
---@field maxAnger number inclusive
---@field spawnedPerWave number a fraction is a chance
---@field maxExisting number

---@class PveBurrowUnit a row of burrowUnitsList
---@field minAnger number exclusive
---@field maxAnger number exclusive
---@field chance number|nil config.spawnChance when nil

---@class PvePlacementStep
---@field area "scum"|"startbox"|"spawnbox"
---@field tries integer
---@field hideFrom ("los"|"air"|"radar")[]|nil player sensors that must not see the place
---@field ownLos boolean|nil the PvE team must see the place
---@field flatRadius number|nil elmos; the spread of the search when nil, like the next two
---@field freeRadius number|nil without units
---@field hideRadius number|nil
---@field edgeRadius number|nil distance to the map edge, not tested when nil

---@class PveBossRules
---@field isBurrow boolean|nil squads come from it, and it counts as a burrow
---@field staggerDivisor "count"|"root" what the number of bosses divides stagger damage by
---@field extraPerLoop integer more bosses each time an endless game starts over
---@field earlySpawnDelay number seconds after the grace period until a boss comes for lack of burrows
---@field minionBursts integer rolls of its minions at a time, multiplied by bossSpawnMult
---@field escorts string[]|nil units that can come with the first boss, one per burrow

---@class PveConfig private to the gadget: it may be written
---@field difficulty integer
---@field difficulties table<string, integer>
---@field difficultyParameters table<integer, table> rows with the fields up to teamDeathScaling; never written
---@field gracePeriod number seconds; the game second an endless game started over
---@field gracePeriodInitial number seconds, does not change
---@field bossTime number seconds from the end of the grace period to the boss
---@field bossName string
---@field bossSpawnMult integer
---@field bossResistanceMult number
---@field bossStagger { health: number, time: number } a table of the difficulty row
---@field spawnRate number seconds from wave to wave
---@field burrowSpawnRate number seconds
---@field turretSpawnRate number seconds
---@field spawnChance number 0 to 1
---@field spawnMultiplier number
---@field perPlayerMultiplier number
---@field minUnits number of a wave
---@field maxUnits number of a wave
---@field maxBurrows number
---@field angerBonus number
---@field maxXP number
---@field damageMod number
---@field healthMod number
---@field teamDeathScaling { waves: number, limits: number }
---@field economyScale number
---@field burrowSpawnType string "initialbox", "initialbox_post", "alwaysbox" or "avoid"
---@field burrowSize number
---@field spawnSquare number
---@field spawnSquareIncrement number
---@field useScum boolean
---@field useWaveMsg boolean
---@field defaultFirestate integer
---@field airStartAnger number
---@field bossFightWaveSizeScale number percent
---@field waveTypes PveWaveType[]
---@field waveRules PveWaveRules
---@field squadSpawnOptionsTable table<string, table> what addNewSquad collects; `commanders` and `decoyCommanders` in it are optional
---@field squadPools table<string, PveSquadPool> made of it by load() of config.lua, for PveConfig.pickSquad
---@field behaviours table<string, table<UnitDefID, any>>|{ PROBE_UNIT: UnitDefID|nil }
---@field minions table<string, string[]>
---@field turrets table<string, PveTurret>
---@field squadRoles PveSquadRole[] one of them is "raid", what a scattered squad does
---@field squadRoleOdds table<string, number> role name -> weight, for squads without a role row
---@field loneRoleOdds table<string, number> the same for units without a squad
---@field roleByName table<string, PveSquadRole> made by load() of config.lua, like the next one
---@field roleOfDef table<UnitDefID, PveSquadRole>
---@field targetWeights table<UnitDefID, number> units without one are never a target
---@field placement table<string, PvePlacementStep[]> by burrowSpawnType, and `turret`
---@field burrowUnitsList table<string, PveBurrowUnit>
---@field bossRules PveBossRules
---@field friendlyFire boolean units of the PvE team can hurt each other; behaviours.ALLOWFRIENDLYFIRE when not
---@field berserkSpread number elmos around the place a BERSERK unit goes to
---@field buildingAngerShare number of the aggression for a burrow, for any other building of the PvE team

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

---@class PveNewSquad
---@field units UnitID[] the squad keeps this table
---@field role string|nil rolled with squadRoleOdds when nil
---@field life integer|nil the life of its role when nil
---@field isFilling boolean|nil more units come: the squad stays its own until finishSquad

---@class PveSquadRow a row of squadsTable; one without units is used again unless isFilling
---@field squadUnits UnitID[]
---@field squadRole string name of a role
---@field squadLife integer waves left
---@field squadExpired boolean|nil its units are in deathQueue
---@field squadRegroupEnabled boolean
---@field squadRegrouping boolean its units go to their average position
---@field isFilling boolean|nil
---@field target { x: number, y: number, z: number } a new table for each new target
---@field orderRole string what orderUnit gives, "raid" while the squad regroups
---@field goalX number
---@field goalY number
---@field goalZ number

---@class PveSpawnEntry a whole squad
---@field burrow UnitID|nil a burrow, or the unit that calls minions; nil when it is gone: the rest does not come
---@field units UnitDefID[]
---@field role string|nil
---@field squadID integer|nil once the first unit was created
---@field next integer index in units

---@class PvePositionSearch
---@field steps PvePlacementStep[] done in order until one finds a place
---@field spread number elmos
---@field avoidScum boolean|nil a place on scum is not taken, and the search ends without one
---@field place fun(x: number, y: number, z: number)
---@field fail fun()|nil no step found a place

---@class PveBosses what the bossInfo param holds; the keys are strings
---@field resistances table<string, { damage: number, notify: integer, percent: number|nil }> by unitDefID of the attacker
---@field statuses table<string, { health: number|nil, maxHealth: number|nil, isDead: boolean|nil }> by unitID
---@field playerDamages table<string, number> by teamID

---@class PveBossStagger
---@field Health number
---@field CurrentHealth number
---@field Time number
---@field CurrentTimer number
---@field currentlyStaggered boolean

---@class PveBudgets per frame, delays and periods in frames
---@field orders { perFrame: integer, maxDelay: integer } GiveOrderToUnit calls
---@field spawns { perFrame: integer, maxDelay: integer } units
---@field kills { perFrame: integer, maxDelay: integer }
---@field positionTests integer
---@field idleUnitsPeriod integer
---@field squadsPeriod integer
---@field reservedUnits integer free unit slots that only bosses, burrows and replacements may take

---@class PveModeFunctions what only one mode does; every field may be missing
---@field refuseTransfers boolean|nil no unit may be given to the PvE team
---@field GameFrame fun(frame: integer)|nil
---@field difficultyScale (fun(): number|nil)|nil what tech anger is multiplied by for waves and turrets; nil skips the wave
---@field onUnitJoined (fun(unitID: UnitID, unitDefID: UnitDefID, wasCaptured: boolean): boolean|nil)|nil true when the unit is about to be replaced
---@field onUnitDestroyed fun(unitID: UnitID, unitDefID: UnitDefID)|nil a unit of the PvE team, not after gameOver
---@field onBurrowSpawned fun(burrowID: UnitID, x: number, y: number, z: number)|nil
---@field onFeatureCreated fun(featureID: FeatureID, allyTeamID: AllyTeamID)|nil
---@field onFeatureDestroyed fun(featureID: FeatureID, allyTeamID: AllyTeamID)|nil
---@field rebuild fun()|nil after a reload

---@class PveContext
--- Set at load, then constant
---@field names PveMode
---@field config PveConfig
---@field options table<string, any> the mod options of the mode by their neutral name
---@field budgets PveBudgets
---@field mode PveModeFunctions filled by the mode file
---@field gaiaTeamID TeamID
---@field pveTeamID TeamID
---@field pveAllyTeamID AllyTeamID
---@field isStatic table<UnitDefID, boolean> units that never get an order to move
---@field isBurrowDef table<UnitDefID, boolean>
---@field isBossDef table<UnitDefID, boolean>
--- Time (pve_spawner_defense.lua)
---@field frame integer
---@field gameSeconds number with timeOffset
---@field timeOffset number seconds that debug.lua skipped
---@field gameOver integer|false the frame it ended; from then on nothing is done
--- Teams (units.lua)
---@field startTeamCount integer player teams at the start of the game
---@field deadTeamCount integer
---@field waveTeamCount number player teams for wave size and the burrow limit, see config.teamDeathScaling
---@field limitTeamCount number player teams for turret limits and the minimum of burrows
--- Units (units.lua)
---@field mobileUnits SetList units of the PvE team for the idle sweep, without held ones
---@field heldUnits table<UnitID, true> commanded by another gadget
---@field captureCandidates SetList|false made by a mode that captures, kept by units.lua: every unit of the others
--- Squads (squads.lua)
---@field squadsTable PveSquadRow[] by squadID, without holes
---@field unitSquadTable table<UnitID, integer>
---@field unitTargetPool table<integer, UnitID> squadID -> its target, nil while it goes to a random place
---@field unitCowardCooldown table<UnitID, integer> frame until which a unit keeps the order of behaviours.lua
---@field unitLifetimeResetTimeout table<UnitID, number> second of the last fight that counted for the squad life
---@field orderPending table<UnitID, true> units in orderQueue
---@field orderQueue WorkQueue of unitID
---@field deathQueue WorkQueue of unitID, units of expired squads
---@field idleSweep WorkSweep
---@field squadSweep WorkSweep
--- Difficulty (anger.lua)
---@field techAnger number 0 to 999
---@field bossAnger number 0 to 100
---@field bossTime number the game second at which bossAnger is 100 without aggression
---@field playerAggression number
---@field bossAngerAggressionLevel number
---@field difficultyCounter integer the row of difficultyParameters
---@field endlessLoopCounter integer starts at 1
---@field pastFirstBoss boolean true from the second round of an endless game on
---@field minBurrows number
---@field maxBurrows number
---@field minWaveSize number
---@field maxWaveSize number
---@field currentMaxWaveSize number
---@field turretInterval integer frames
--- Burrows (burrows.lua)
---@field burrows table<UnitID, integer>
---@field turretWaveRequested boolean
---@field searches PvePositionSearch[] the first one is being done
--- Waves (waves.lua)
---@field waveParameters { waveTechAnger: number, [string]: any } filled at load; anger.lua writes waveTechAnger
---@field timeOfLastWave number second; also set by burrows.lua for the first burrow, and by boss.lua
---@field spawnQueue PveSpawnEntry[] from spawnQueueIndex on
---@field spawnQueueIndex integer
---@field spawnPending integer units in spawnQueue
---@field waveSpawnsPerFrame integer
--- Bosses (boss.lua)
---@field bossIDs table<UnitID, true> living ones, also when given away
---@field bosses PveBosses
---@field bossStagger PveBossStagger filled by applyDifficulty of anger.lua
---@field bossHealthPercentage number of all bosses together, 0 without one
---@field aliveBossesMaxHealth number
---@field nSpawnedBosses integer
---@field nKilledBosses integer
---@field nTotalBosses integer
---@field noBossBefore number second; after a reload no boss comes early for lack of burrows
--- Behaviours (behaviours.lua)
---@field unitTeleportCooldown table<UnitID, integer> frame
---@field unitReactionsTimeout table<UnitID, number> second of the last reaction, player units too
---
--- FUNCTIONS, by the file that adds them, in the order the files load
---
--- pve_spawner_defense.lua, before every other file
---@field setRulesParam fun(name: string, value: number|string|boolean) neutral name; nothing when the mode has no such param
---@field sendEvent fun(name: string, number: number|nil, tech: number|nil) neutral name of the event, for the interface
---
--- units.lua
---@field giveOrder fun(unitID: UnitID, cmdID: integer, x: number|nil, y: number|nil, z: number|nil, radius: number|nil, options: table|integer|nil): boolean the only caller of GiveOrderToUnit; keeps x and z on the map; without z, x is the value of a state; without x, no params
---@field createUnit fun(unitDefID: UnitDefID, x: number, y: number, z: number, facing: integer|nil, mayUseReserve: boolean|nil): UnitID|nil the only caller of CreateUnit; nil at the type limit, at the unit cap, or when it died on creation; random facing when nil
---@field killUnit fun(unitID: UnitID, selfDestruct: boolean, reclaimed: boolean): boolean the only caller of DestroyUnit; false when it is dead already
---@field killQueued fun(unitID: UnitID): integer|nil visit of deathQueue, called by GameFrame: self-destructs a member of an expired squad
---@field isPveUnit fun(unitID: UnitID|nil): boolean alive and on the PvE team
---@field setPveXP fun(unitID: UnitID) random experience by boss anger; for wave units, turrets and burrows, called by who creates them
---@field getRandomEnemyPos fun(): number, number, number, UnitID|nil x, y, z near a player unit and the unit, picked by targetWeights; else a random place
---@field getRandomMapPos fun(): number, number, number
---@field holdUnit fun(unitID: UnitID) GG.PvE.HoldUnit: no orders from here until it dies
---@field onUnitCreated fun(unitID: UnitID, unitDefID: UnitDefID, teamID: TeamID) callin: PvE unit -> mode.onUnitJoined, state orders, mobileUnits; player unit -> target
---@field onUnitGiven fun(unitID: UnitID, unitDefID: UnitDefID, newTeam: TeamID, oldTeam: TeamID) callin: forgetUnit when it leaves the PvE team, then as onUnitCreated
---@field forgetUnit fun(unitID: UnitID) of any team, by the UnitDestroyed callin and onUnitGiven: clears every table above but bossIDs; calls leaveSquad, forgetBurrow, refreshSquadsTargeting
---@field onTeamDied fun(teamID: TeamID) callin: team counts, then updatePlayerScaling
---@field rebuild fun() Initialize after a reload: units, targets, burrows, bosses from GetAllUnits
---
--- squads.lua
---@field createSquad fun(newSquad: PveNewSquad): integer squadID; with a target; by SpawnFromQueue and boss.lua; one squad in five never regroups
---@field addToSquad fun(squadID: integer, unitID: UnitID) by SpawnFromQueue: joins and is queued for the squad's order
---@field finishSquad fun(squadID: integer) by waves.lua when an entry is done or ends early
---@field leaveSquad fun(unitID: UnitID) by forgetUnit and holdUnit
---@field refreshSquad fun(squadID: integer) new target, then squadCommanderGiveOrders
---@field refreshSquadsTargeting fun(unitID: UnitID) by units.lua when a target is gone: refreshSquad for each
---@field squadCommanderGiveOrders fun(squadID: integer, targetx: number, targety: number, targetz: number) stores goal and order on the squad, and queues its units
---@field manageAllSquads fun() GameFrame, squad sweep: missing targets, start and end of regrouping
---@field updateIdleUnits fun() GameFrame, idle sweep over mobileUnits: ends coward cooldowns, queues idle units
---@field queueOrder fun(unitID: UnitID) into orderQueue unless it is there; also boss.lua for an idle boss
---@field orderUnit fun(unitID: UnitID): integer visit of orderQueue, called by GameFrame: the order of its squad or, alone, of its role; returns the orders given
---@field squadManagerKillerLoop fun() by tryWave for each wave that is due, composed or not: squad life, expired squads into deathQueue
---@field onUnitFought fun(unitID: UnitID, attackerID: UnitID|nil) UnitDamaged callin: a squad near its end lives on
---
--- anger.lua. At load it sets the params difficulty, gracePeriod, bossTime, bossAnger, techAnger, bossAngerGainBase, bossAngerGainAggression, bossAngerGainEco and bossFightStarted
---@field updateAnger fun() GameFrame, each second: aggression, angers, minBurrows, currentMaxWaveSize, waveTechAnger; params playerAggressionLevel, bossAnger, techAnger, bossAngerGainAggression
---@field applyDifficulty fun(row: table|nil) copies a difficulty row into the config, key by key, then sets what follows from the config: bossTime, turretInterval, updatePlayerScaling, currentMaxWaveSize, bossStagger, param bossAngerGainBase; without a row at load
---@field updatePlayerScaling fun() by applyDifficulty and onTeamDied: maxBurrows, minWaveSize, maxWaveSize
---@field updateDifficultyForSurvival fun() by onBossDestroyed in an endless game: angers and aggression to 0 with their params, the next row or a harder last one
---@field onPveUnitDestroyed fun(unitID: UnitID, unitDefID: UnitDefID, attackerID: UnitID|nil) UnitDestroyed callin, while it is still in burrows: params unitKills, burrowKills, aggression, maxXP
---
--- burrows.lua. Param burrowCount, event burrowSpawn
---@field SetInitialSpawnBox fun() GameStart, or Initialize after a reload
---@field updateSpawnBox fun() GameFrame, each second
---@field updateBurrows fun() GameFrame, each second: TrySpawnBurrow when it is time for one
---@field TrySpawnBurrow fun()
---@field SpawnBurrow fun() starts the search for a place; the burrow stands some frames later
---@field SetupBurrow fun(unitID: UnitID) puts it into burrows
---@field onBurrowDestroyed fun(unitID: UnitID) UnitDestroyed callin, not when given away: can request a turret wave
---@field forgetBurrow fun(unitID: UnitID) by forgetUnit, for units in burrows
---@field spawnCreepStructuresWave fun() GameFrame, when requested or every turretInterval: a search for each turret; clears turretWaveRequested
---@field startSearch fun(search: PvePositionSearch) also by boss.lua
---@field searchPositions fun() GameFrame: goes on with the first of searches
---
--- waves.lua. Events firstWave and wave
---@field announceFirstWave fun() GameFrame
---@field tryWave fun() GameFrame, each second: Wave when it is time and spawnQueue is empty
---@field Wave fun(): integer composes a wave; returns its units, 0 when mode.difficultyScale() is nil
---@field SpawnMinions fun() GameFrame, each second: the units with minions call some
---@field queueMinions fun(unitID: UnitID, unitDefID: UnitDefID) four of a random minion of this unit; by SpawnMinions and boss.lua
---@field SpawnRandomOffWaveSquad fun(burrowID: UnitID, unitName: string|nil, count: integer|nil): integer a random squad when unitName is nil; returns its units; also boss.lua for the escort
---@field queueSquad fun(burrowID: UnitID, squad: PveSquad|{ units: PveSquadUnits[] }): integer thins it out by spawnChance and puts it into spawnQueue; returns its units
---@field SpawnFromQueue fun() GameFrame: creates units of spawnQueue
---@field clearSpawnQueue fun() by boss.lua for the first boss; finishes the squad that is being made
---@field getBurrowSpawnLoc fun(burrowID: UnitID, unitDefID: UnitDefID): number|nil, number|nil, number|nil
---
--- boss.lua. Params bossHealth, bossesKilled, bossesTotal, bossStaggerActive, bossStaggerPercentage, bossInfo, bossFightStarted; events boss and bossResistance
---@field updateSpawnBoss fun() GameFrame, each second: the next boss when it is time, else minions of the living ones
---@field SpawnBoss fun() at a burrow, else a search
---@field updateBossHealth fun() GameFrame, each second: health, stagger, params; queues an idle boss
---@field resistDamage fun(unitID: UnitID, damage: number, weaponDefID: integer|nil, attackerDefID: UnitDefID|nil): number by modifyDamage for a boss that is hit
---@field onBossDamaged fun(unitID: UnitID, damage: number, attackerTeam: TeamID|nil) UnitDamaged callin
---@field onBossDestroyed fun(unitID: UnitID) UnitDestroyed callin, after forgetUnit: params bossesKilled, bossHealth, bossAnger, techAnger, bossFightStarted; the next round of an endless game, or gameOver and KillTeam
---
--- behaviours.lua
---@field modifyDamage fun(unitID: UnitID, unitDefID: UnitDefID, unitTeam: TeamID, damage: number, weaponDefID: integer|nil, attackerID: UnitID|nil, attackerDefID: UnitDefID|nil, attackerTeam: TeamID|nil): number, number|nil UnitPreDamaged callin: friendly fire, damageMod, healthMod, bosses; returns damage and impulse factor
---@field onUnitDamaged fun(unitID: UnitID, unitDefID: UnitDefID, unitTeam: TeamID, attackerID: UnitID|nil, attackerDefID: UnitDefID|nil, attackerTeam: TeamID|nil) UnitDamaged callin: SKIRMISH, COWARD, BERSERK, ordered at once
---
--- debug.lua
---@field debugCommand fun(cmd: string, line: string, words: string[], playerID: PlayerID) chat action `pve` of the gadget

--------------------------------------------------------------------------------

---@param modeRow PveMode
---@param config PveConfig
---@param budgets PveBudgets
---@return PveContext
return function(modeRow, config, budgets)
	local options = {}
	local modOptions = Spring.GetModOptions()
	for name, key in pairs(modeRow.modOptions) do
		options[name] = modOptions[key]
	end

	local function newQueue(name, budget)
		return WorkQueue.newQueue(name, budget.perFrame, budget.maxDelay)
	end

	local frame = Spring.GetGameFrame()

	return {
		names = modeRow,
		config = config,
		options = options,
		budgets = budgets,
		mode = {},
		gaiaTeamID = Spring.GetGaiaTeamID(),
		pveTeamID = BAR.Utilities[modeRow.teamID](),
		pveAllyTeamID = BAR.Utilities[modeRow.allyTeamID](),
		isStatic = {},
		isBurrowDef = {},
		isBossDef = {},

		frame = frame,
		gameSeconds = frame / 30,
		timeOffset = 0,
		gameOver = false,

		startTeamCount = 0,
		deadTeamCount = 0,
		waveTeamCount = 0,
		limitTeamCount = 0,

		mobileUnits = SetListUtilities.NewSetList(),
		heldUnits = {},
		captureCandidates = false,

		squadsTable = {},
		unitSquadTable = {},
		unitTargetPool = {},
		unitCowardCooldown = {},
		unitLifetimeResetTimeout = {},
		orderPending = {},
		orderQueue = newQueue("pveOrderQueue", budgets.orders),
		deathQueue = newQueue("pveDeathQueue", budgets.kills),
		idleSweep = WorkQueue.newSweep("pveIdleSweep", budgets.idleUnitsPeriod),
		squadSweep = WorkQueue.newSweep("pveSquadSweep", budgets.squadsPeriod),

		techAnger = 0,
		bossAnger = 0,
		bossTime = 0,
		playerAggression = 0,
		bossAngerAggressionLevel = 0,
		difficultyCounter = config.difficulty,
		endlessLoopCounter = 1,
		pastFirstBoss = false,
		minBurrows = 1,
		maxBurrows = 0,
		minWaveSize = 0,
		maxWaveSize = 0,
		currentMaxWaveSize = 0,
		turretInterval = 0,

		burrows = {},
		turretWaveRequested = false,
		searches = {},

		waveParameters = { waveTechAnger = 0 },
		timeOfLastWave = 0,
		spawnQueue = {},
		spawnQueueIndex = 1,
		spawnPending = 0,
		waveSpawnsPerFrame = budgets.spawns.perFrame,

		bossIDs = {},
		bosses = { resistances = {}, statuses = {}, playerDamages = {} },
		bossStagger = {},
		bossHealthPercentage = 0,
		aliveBossesMaxHealth = 0,
		nSpawnedBosses = 0,
		nKilledBosses = 0,
		nTotalBosses = options.bossCount or 1,
		noBossBefore = 0,

		unitTeleportCooldown = {},
		unitReactionsTimeout = {},
	} --[[@as PveContext]]
end

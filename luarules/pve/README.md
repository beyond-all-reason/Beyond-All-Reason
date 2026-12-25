Horde modes
===========

A horde mode is a PvE team that sends waves of units from burrows at the players, until the bosses are dead. The files
here do that for every such mode. What a mode sends, how much of it and where is in its `spawn_defs` file.

Raptors run here. Scavengers run here when the start script has the mod option `pve_rework = 1`, else in a gadget of their
own, `luarules/gadgets/scav_spawner_defense.lua`. Both read the same settings file.

Files
-----

| File | Subject |
| --- | --- |
| `luarules/configs/<mode>_spawn_defs.lua` | units, squads, waves, difficulties: all of the balance |
| `luarules/gadgets/pve_spawner_defense.lua` | budgets, call-ins, the order of the work in a frame |
| `common/pve_modes.lua` | a row for each mode: names of its team, settings file, rules params, events, mod options |
| `context.lua` | the table `pve` that the files share: its state, and every function with who calls it |
| `config.lua` | loads the settings, picks wave types and squads |
| `formulas.lua` | maths that depends on its arguments alone |
| `units.lua` | unit lists, targets, and the only calls that order, create and destroy units |
| `squads.lua` | roles, targets and orders of squads, idle units, the life of a squad |
| `anger.lua` | tech anger, boss anger, aggression, difficulty, how many player teams count |
| `burrows.lua` | what is placed on the map: burrows and turrets |
| `waves.lua` | waves, squads between them, minions, `spawnQueue` |
| `boss.lua` | bosses: spawn, health, resistance, stagger, the end of the game |
| `behaviours.lua` | damage, and what a unit does after a hit |
| `modes/raptors.lua` | what only raptors do: eggs |
| `modes/scavengers.lua` | what only scavengers do: they capture what stands in their scum, replace units that join them by the `_scav` version, and scale waves by their power next to that of the players |
| `debug.lua` | dev commands |

Each file from `units.lua` to `debug.lua` returns `function(pve)`, which adds its functions to `pve`. They load in the
order of `FILES` in the gadget. A new shared function or field needs a line in `context.lua`, or the specs fail.

From a wave to an order
-----------------------

1. `tryWave` finds each second whether it is time, and calls `Wave`.
2. `Wave` chooses a wave type, then picks squads for the burrows until the wave is large enough: from the pools for land
   or sea when the mode has them, by the ground under the burrow. `queueSquad` puts each one into `spawnQueue`.
3. `SpawnFromQueue` creates a few units per frame. The first one of a squad makes it with `createSquad`.
4. `createSquad` gives the squad a role and calls `refreshSquad`, which picks a target.
5. `squadCommanderGiveOrders` stores the place to go to in the squad, and queues its units for an order.
6. `orderUnit` gives a unit the order of its role. It runs last in the frame, for as many units as the budget allows.

Later, `manageAllSquads` finds squads without a target and scattered ones, and `updateIdleUnits` finds units without an
order. Both queue orders the same way.

Work for many units goes through a queue or a sweep of `luarules/gadgets/include/work_queue.lua`. A queue takes a fixed
number of items per frame, and more when they would wait longer than its `maxDelay`. A sweep visits a list a few entries
per frame, each once per period.

How to
------

**Add a unit or a squad.** `addNewSquad` in the spawn_defs file. `/luarules pve preview <anger>` shows its odds.

```lua
addNewSquad({
	type = "special", -- the pool
	minAnger = 20,
	maxAnger = 70, -- minAnger + 100 when left out
	weight = 3, -- 1 when left out
	units = { { count = 4, unit = "raptor_land_spiker_basic_t2_v1" } },
})
```

One unit of each type always comes, the others with the odds of `spawnChance` of the difficulty.

Scavengers have pools for land and sea, and `commanders` and `decoyCommanders` beside them: each of those comes at most
once per wave, and how many live at a time goes by the player teams, tech anger and its `maxAlive`.

**Add a wave type.** A row in `waveTypes`. The order counts: the first type that is off cooldown and passes a roll
against `spawnChance` is the wave. Test it with `/luarules pve wave <name>`.

**Add a squad role.** A row in `squadRoles` with `name`, `order`, `target` and `life`; `units`, `regroup` and
`finishesOrders` are optional.
A unit that several rows name has the role of the last one. `regroup` is the share of its squads, 0 to 1, that gather when
they got scattered. With `finishesOrders`, a new target of the squad waits until one of its units is idle, so that
healers finish their work. `order` is `MOVE`, `FIGHT` or `HEAL`; for another one add a function to `squadOrders` in
`squads.lua`.
Units that no row names roll their role with `squadRoleOdds`, or with `loneRoleOdds` when they have no squad.

```lua
{
	name = "raider",
	units = { [UnitDefNames.raptor_land_assault_basic_t2_v1.id] = true },
	order = "MOVE",
	target = "squad",
	life = math.ceil(20 * spawnTimeMult), -- waves
},
```

**Change how a unit reacts to hits.** `SKIRMISH`, `COWARD` and `BERSERK` in the behaviours table. For another kind of
reaction add a table there, and in `behaviours.lua` a function like `retreat` that `onUnitDamaged` calls.

**Add a turret.** A row in the turrets table; `surfaceType` keeps it on `land` or `sea`. Raptor turrets
spread scum only with a row in the table of sources in `luarules/gadgets/gfx_raptor_scum_gl4.lua`.

**Change who gets attacked.** `targetWeights`, by unitDefID: the higher the weight, the more squads go for such units.
Units without a weight are never a target. `highValueTargets` are picked before them, with `highValueChance` for each one
that stands. Another way to choose is a change of `getRandomEnemyPos` in `units.lua`.

**Tune the budgets.** `budgets` at the top of the gadget; the ones for eggs are in `modes/raptors.lua`. Watch
`/luarules pve queues`, and the Tracy zones named after the queues.

**Add a mode.**

1. A row in `common/pve_modes.lua`.
2. Its Lua AI in `luaai.lua`, its options in `modoptions.lua`, its game type and team functions in
   `common/springUtilities/teamFunctions.lua`.
3. Its spawn_defs file. With the neutral names of the settings, which `context.lua` lists, `configNames` of the row stays
   empty.
4. `modes/<mode>.lua`, for what no other mode does. It fills `pve.mode` with functions of `PveModeFunctions` in
   `context.lua`, each optional.

The other files never ask which mode runs. A difference between modes that is a number or a list belongs into the
spawn_defs files.

Settings
--------

Most of these are in the block "Settings -- Adjust these" of the spawn_defs file. `common/pve_modes.lua` maps names like
`raptorSpawnRate` to the neutral ones that the code uses.

| Section | Holds |
| --- | --- |
| `optionValues` | a row for each difficulty; its values replace settings of the same name |
| `waveTypes`, `waveRules` | the kinds of waves with their cooldowns, and what a wave is without one |
| `squadRoles`, `squadRoleOdds`, `loneRoleOdds` | what squads and single units do |
| `targetWeights`, `highValueTargets`, `highValueChance`, `highValueChanceMax` | who gets attacked |
| `randomTargetSpread` | how near a unit with a random target goes to it |
| `burrowUnitsList`, `burrowOrder` | the units that spawn squads, by tech anger, and the order in which they are rolled |
| `burrowRules` | how the spawn box grows, and which ground burrows avoid |
| `placement` | where burrows and turrets are searched for, step by step; for a boss without a burrow: `placement` in `boss.lua` |
| `bossRules` | how many bosses come, when, and with whom |
| `teamDeathScaling` | how much of a dead player team still counts |
| `buildingAngerShare` | aggression for a destroyed building, as a part of that for a burrow |
| `roundsAggression` | whether boss anger is rounded with or without the part that comes from aggression |
| `friendlyFire`, `berserkSpread` | fighting |
| `useEggs`, `raptorEggs` | raptors only: eggs and their colors |

A missing section, an unknown or missing field in most of them, or a wrong `order`, `target`, `life` or `regroup` of a role
stops the gadget while it loads, with the reason in the infolog.

Custom squads
-------------

Tweakdefs can add units to the squads with these custom parameters of the unit def. For scavengers the names start with
`scav` in place of `raptor`.

| Parameter | Value | Default |
| --- | --- | --- |
| `raptorcustomsquad` | `true` turns the others on | |
| `raptorsquadunitsamount` | most units in a squad | 1 |
| `raptorsquadminanger` | tech anger from which it can come | 0 |
| `raptorsquadmaxanger` | tech anger up to which it can come | 999 |
| `raptorsquadweight` | how often it is picked, against the other squads | 1 |
| `raptorsquadrarity` | `basic` (cannon fodder) or `special` | `special` |
| `raptorsquadbehavior` | see below | `raider` |
| `raptorsquadbehaviordistance` | elmos: how far it retreats, or from how far it charges | by behavior |
| `raptorsquadbehaviorchance` | 0 to 1, for each hit | by behavior |
| `raptorsquadforceair` | comes with the aircraft, also when it is none | |
| `raptorsquadforcesurface` | comes with the land and sea units, also when it is an aircraft | |
| `scavsquadsurface` | scavengers only: `land`, `sea` or `mixed` | `mixed` |

| Behavior | What it does | Chance | Distance |
| --- | --- | --- | --- |
| `raider` | nothing special | | |
| `berserk` | charges at who hits it and who it hits | 0.1 | 2000 |
| `skirmisher` | retreats from who hits it and who it hits | 0.5 | 500 |
| `healer` | comes as a healer, lives long, retreats from who hits it | 1 | 500 |
| `artillery` | as `skirmisher`, lives long, never regroups | 0.5 | 500 |
| `kamikaze` | runs into the enemy, charges, lives long, never regroups | 1 | 500 |

Dev commands
------------

They need `/cheat`. A spectator who did not play can also use them with the `devhelpers` permission. The answers are in
the console and the infolog of the one who asks. Only when a command changes the game, everyone reads it.

| Command | What it does |
| --- | --- |
| `/luarules pve status` | time, anger, difficulty, teams, burrows, units, waves, bosses |
| `/luarules pve queues` | what waits in each queue, and how much of it is done per frame |
| `/luarules pve squad <squadID>` | role, life, units, target and order of a squad |
| `/luarules pve squad unit <unitID>` | the same for the squad of a unit |
| `/luarules pve preview <anger> [difficulty]` | the wave size, and the squads of this anger with their odds (one squad in 100 can come up to 30 anger early) |
| `/luarules pve wave [type]` | sends a wave; it needs a burrow, and the last wave has to be complete |
| `/luarules pve skip <minutes>` | moves the time of the mode forward |
| `/luarules pve boss` | spawns the next boss; the others that are planned follow, about one per second |
| `/luarules pve burrow` | places a burrow |

A start script can run them with its mod option `debugcommands`, one command per game frame:

```
debugcommands = 1:cheat|300:luarules pve skip 10|400:luarules pve wave airWave;
```

Every client sends these commands. With more than one client in the game they run once for each: `skip 10` with two
clients skips 20 minutes.

`skip` moves only what goes by the time of the mode. A reload of the gadgets loses the skipped time, the queues, the
squads, the aggression, the round of an endless game, and when the last wave was: after the first wave, the next one
comes at once.

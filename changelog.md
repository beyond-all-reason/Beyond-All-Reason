# Pending changes
- [Tractor Beams Update]
  - Fixed: Building drops are more reliable: landing sites are reserved to prevent stacking, and nano anti-stacking no longer moves buildings while they’re unloading.
  - Fixed: Reclaiming a loaded transport now releases and damages its passengers.
  - Fixed: Ground and amphibious cargo can properly be ordered to unload over water.
  - Fixed: Hover units can move again after being dropped on water.
  - Fixed: Load orders wait for ongoing unload animations, and unshifted unload orders correctly replace the existing queue.
  - Improved: Load and unload previews, area loading, and factory-guarding transports better account for queued pickups and drops.
  - Improved: Unload placement no longer reveals hidden obstacles when orders are given. Transports can adjust to blocked landing sites and return to the requested site if it becomes clear.
  - Improved: Amphibious unload commands can be queued/planned when the cargo is still unknown (empty or not yet loaded).
  - Improved: Targeted unit-specific load and unload orders are now exempt from being repeated.
  - Right-click offers Load for size-compatible cargo even when full; hold Ctrl to force known-overcapacity single-target load orders.
  - Load previews show seats before and after the hovered passenger, explicit unknown capacity, and clearer fit/full colors.
  - Queued area loads remain usable when future capacity is uncertain; tentative pickup lines are orange.
  - Normal Unload orders leave buildings aboard. Use Unload Buildings to place them; press the unload key again to switch between mobile units and buildings. Building placement previews stay near the cursor when multiple transports are selected.
  - Building placement drops one building per click. Shift-drag draws a line, Ctrl+Shift locks its axis, Alt+Shift fills a box, and Ctrl+Alt+Shift draws a hollow box. Blocked slots are skipped; queued placements use green footprints.
  - Mixed building cargo is placed one type per click or drag, advancing in unit-type order between gestures. Ordered icons and remaining counts appear beside the cursor.
  - Unload snapping starts at the engine's nearest suitable site and keeps valid earlier pads when later drops need replanning.
  - Landing previews use terrain-eligible projected cargo and show what each queued unload will release.
  - Future cargo previews estimate compatible passenger slots instead of stacking at the transport center, then follow actual slot assignments as loading begins.
  - Queued unload pads and cargo previews remain visible and reserved after deselecting their transports.
  - Empty transports only receive unload orders while Ctrl is held, including area and current-position unloads. Pads prioritize known cargo (amber), uncertain cargo (orange), then forced empty transports (red).
  - Unload commands remain armed when an ignored empty selection or blocked building placement issues no order. Escape, right-click, changing selection, and selecting another command still cancel retries.
  - Mobile-unit unload pad outlines are inset in screen space to keep neighboring pads distinct; building outlines and landing footprints are unchanged.
  - Cargo panels show loading, carried, and unloading passengers before faded pickup claims, with animated beam indicators. Passenger clicks stay tied to the displayed icon; claims and passengers already unloading cannot be unloaded again.
  - Named mobile unloads use square unload pads sized to their largest footprint dimension, with consistent land/amphibious terrain rules. Buildings retain their own footprints. Named drops land at the commanded position without seat offsets or a final silent resnap; whole-cargo unloads keep their existing layout.
  - Pickup previews, named-unload controls, and factory guards respect logical cargo ownership throughout beam animations. Factory guards wait for loading to finish before delivery and for unloading to finish before returning.
  - Building unload shapes use the normal per-building build spacing and spacing controls.
  - Building unload shapes search past blocked positions across the full drawn shape instead of stopping at a cargo-based candidate limit.
  - Queued unloads with uncertain cargo include buildings; a full unload on land clears projected cargo uncertainty.
  - Shift unload switches between remaining cargo kinds, then disarms when both are exhausted. Rearming still works while Shift is held, and building placement uses the standard unload cursor.

# December
- [Controls] Hold Shift and drag a queued building with the left mouse button to move it without changing the build order. Metal extractors and geothermal plants stay on their original spot.
- [Tractor Beams Modoption] New experimental transport mode: Transports can carry multiple units based on size and load and unload them using a tractor beam.
- [Controls] Quick Mex and Geo show a faint extractor at the cursor with a line to the snapped build position.
- [Controls] Quick Mex: right-click activation radius reduced to 45 elmos or the size of the extractor if one is already built. Hold right-button can move to all possible spots. Now builds any extractor the selected builders can build. A cloaked com no longer decloaks to build quick mex.
- [Controls] Area Mex chooses build positions along the route to reduce builder travel distance.
- [Controls] Quick Mex: right-click a queued metal extractor to cancel just that build, even when placed away from the spot center.
- [T2 Artillery (Mauser, Quaker)]
  - -20% metalcost
  - -12 speed
  - +10% health
  - +5% DPS
  - 180 → 140 degree firing arc
  - Edgeeffectiveness 0.65 → 0.15
  - accurate vs immobile targets
- [Rattlesnake, Persecutor]
  - Impulse 0.5 → 1.0 (low traj), 0.5 → 1.5 (high traj)
  - Edgeeffectiveness 0.4 → 0.15
- [Agitator, Gauntlet]
  - 1250m / 12500e / 19300 bt → 1100m / 12000e / 21000 bt cost, 3050 → 3400 health (Armada)
  - 1300m / 13500e / 17400 bt → 1150m / 13000e / 22000 bt cost, 3250 → 3800 health (Cortex)
  - Impulse 0.5 → 1.0 (low traj)
  - Edgeeffectiveness 0.4 → 0.15
  - 450 → 430 projectile speed in low trajectory
  - 600 → 430 projectile speed, and removal of custom gravity in high trajectory → lower arc, longer flight time
- [Cerberus] 0.85 → 0.15 edgeeffectiveness, 192 → 200 AoE, +10% DPS
- [Vanguard] 0.65 → 0.15 Edgeeffectiveness, 192 → 220 AoE, +3% DPS
- [Catapult] 0.65 → 0.5 Edgeeffectiveness, 96 → 104 AoE
- [Banisher] 0.55 → 0.5 Edgeeffectiveness, 128 → 130 AoE
- [Recluse] 0.65 → 0.5 Edgeeffectiveness, 90 → 100 AoE, -4% DPS
- [Janus] 0.15 → 0.5 Edgeeffectiveness, 128 → 108 AoE
- [Wasp] 0.15 → 0.5 Edgeeffectiveness, 128 → 108 AoE
- [Liche] 0.65 → 0.5 Edgeeffectiveness, 256 → 280 AoE
- [Karganeth] 0.15 → 0.5 Edgeeffectiveness, 64 → 56 AoE
- [LPRCs] Impulse 1.1x → 1.5x
- [Gorgon] Impulse added
- [Pitbull] Impulse added, damage reduction vs ships removed, targetmoveerror removed
- [Scorpion] Damage reduction vs ships removed, targetmoveerror removed
- [Pounder]
  - -11% damage
  - +11% impulse modifier → impulse strength is unchanged
- [Crawling bombs]
  - -11% speed
- [Hound] 
  - 1138 → 900 turnrate
  - -5% DPS
  - +5% m/e/bt cost
- [Gunslinger]
  - 24 → 36 AoE
  - +13% DPS
- [Fatboy] 
  - 300 → 280 AoE
  - 100 leadlimit (won't lead when aiming at a moving target, more than that from its current position → less friendly fire)
- [Jaguar]
  - 1060 → 1150 health
- [Bull] 
  - Predictboost 0 → 0.4 (better accuracy vs moving targets)
  - 4650 → 5100 health
  - 950 → 1000 m
  - 13000 → 14000 e
  - 23000 → 25000 bt cost
- [Tremor]
  - 3000 → 5000 health
  - 40.5 → 41 speed
  - higher weaponvelocity / arc, removed custom mygravity → similar flight time (fixes weapon bugging out when firing uphill sometimes)
- [Tzar] 
  - 292 → 260 AoE
  - 100 leadlimit (won't lead when aiming at a moving target, more than that from its current position)
  - 7800 → 10000 health
  - 1650 → 2000 m
  - 28000 → 30000 e
  - 40000 → 50000 bt cost
- [Flak Trucks]
  - 619 → 400 turnrate
  - -9% DPS
- [Shiva] 
    - 48 → 45 speed 
    - 9400 → 10000 health
    - 2s → 2.2s reloadtime, 100 leadlimit (cannon)
    - 800 → 900 range, 750 → 850 damage (missile)
    - 1700 → 1900 m
    - 23000 → 28000 e
    - 40000 → 60000 bt cost
- [Marauder]
    - 94.5 → 92 speed
    - turnrate 1214 → 800
    - 12 → 36 AoE
    - Impulse added
    - Improved accuracy (predictboost 0.3, remove targetmoveerror)
- [Razorback]
    - 69 → 66 speed
    - 13300 → 11000 health
    - -20% DPS
    - 3800 → 3000m
    - 68000 → 60000e
    - 120000 → 100000bt cost
- [Juggernaut]
    - 0.12 → 0.04 acceleration
    - 437 → 400 turnrate
    - 112 →100 AoE, 0.65 → 0.9 edgeeffectiveness, 1x →2x impulse (Cannon)
    - 950 → 1100 missile range
- [Titan]
    - 45.6 → 45 speed
    - 0.12 → 0.04 acceleration
    - 1214 → 500 turnrate
    - 860 → 1000 missile range
    - Able to crush T2 walls
- [Buccaneer]
  - 54 -> 58 speed
- [Paladin]
  - 60 -> 64 speed
  - Gets weapon matching with Turtle's gauss cannon:
  - 16 → 64 AoE
  - Impulse added
  - 500 → 480 range
  - +6% DPS
  - 550 → 600 weaponvelocity
- [Missile Ships]
  - 61.4 → 44 Speed, 3350 → 5000 health (Cortex)
  - 63   → 46 Speed, 3350 → 4500 health (Armada)
  - 10000 → 30000 energycost, 24000 → 40000 buildtime
  - 68 AoE / 0.15 EE → 68 AoE / 0.5 EE (Cortex)
  - 75 AoE / 0.65 EE → 68 AoE / 0.5 EE (Armada) (Previously Armada ship just had much better AoE, despite the ships having same cost and DPS. There is also no way to see those stats ingame so hard to notice)
- [Despot]
  - 53.1 → 42 speed
  - 950 → 1050 range, -10% DPS (cannon)
  - 51000 → 75000 buildtime
- [Dreadnought]
  - 57.9 → 46 speed
  - 9800 → 10000 health
  - 880 → 1000 range, 140 → 120 AoE
  - 50000 → 70000 buildtime
- [Black Hydra]
  - 310 000 → 450 000 buildtime
  - 190 000 → 250 000 energycost
  - 49.5 → 41 speed
  - 0.008 → 0.01 acceleration/deceleration
- [Epoch]
  - 310 000 → 430 000 buildtime
  - 190 000 → 250 000 energycost
  - 53.8 → 45 speed
- [Minelayers]
    - Able to reclaim
    - 65m → 95m cost, 450 → 600 health (Cortex)
    - 57m → 90m cost, 335 → 450 health (Armada)
    - 52m → 85m cost, 210 → 350 health (Legion)
- [Mines]
  - Heavy mine 2800e / 700 bt → 2500e / 500 bt
  - Consistent build grid locations across builders: fixed for T2 engineers and Commando.
  - Medium mines are selected by default in the Commando's grid combat menu.
- [T1 vehicle constructors]
    - -15% health
- [T2 mexes]
    - Standardised across factions
    - 620m / 7700e / 14900bt → 640m / 9000e / 15000bt (Armada)
    - 640m / 8100e / 14100bt → 640m / 9000e / 15000bt (Cortex / Legion)
    - 2800 → 2400 health (Armada)
    - 3900 → 2400 health (Cortex)
- [T2 shipyards]
    - Cheaper to match the cost of land T2 factories
    - 2900m / 9700e / 24000 bt → 2600m / 15000e / 27000bt
- [Extra Units]
  - New unit: the Mygalomorph. Replaces the Epic Pawn in the Armada Gantry.
  - Forge renamed to Smithy. Metal cost 330 -> 310, health 2000 -> 1500, speed 49.5 -> 62, buildpower 140 -> 120, no EMP resist. Flamethrower range 410 -> 215, area of effect 128 -> 48, DPS 158 -> 153, and made accurate.
  - Quad Guard lasers reload 0.2-0.5s -> 0.47s, health 1670 -> 2390, cost 300 metal / 7000 energy -> 360 metal / 5100 energy
  - Dragon's Rage reload 15s -> 9s, rockets land slightly more spread out
  - Dragon's Constitution health 9600 -> 5600, metal cost 1250 -> 1060
  - Obligator missile damage 255 -> 314
- [Scavengers]
  - New final boss: the Devourer. Its weapons fire in turns.
  - Devour Ability: the boss grows hungry over time, shown as a Boss Hunger bar on the Scavengers panel. When hungry it attempts to consume all that's around it. If it eats enough, it releases a deadly blast.
  - Raise Ability: once below 60% health it resurrects wrecks to become its Scavenger servants.
  - Burnout Ability: it stops, marks three zones on the ground around it, then sets them ablaze with a deadly electric fire from the inside out.
  - Healback Ability: after losing a lot of health quickly, it restores some of what's lost and shields itself for a few seconds. Damage absorbed by that shield heals it.
  - Overheats when in battle. When overheated it stops and takes extra damage, then releases a shockwave as it recovers.
  - It stomps to push back units that crowd it.
  - The previous final boss is now called Colossus and appears as a miniboss, one alive at most.
  - Each boss is a single unit and its stats follow the lobby difficulty. Health scales with player count and map size.
  - Endless mode spawns one more boss each round.
- [Fixed] 
  - Naval flak now swaps targets immediately when the current target dies, matching land flak instead of only every 0.5 seconds
  - Zombie wrecks could still rise as a whole pack instead of a single unit, mostly when a weapon reduced the wreck to a heap or when several zombies of one type died close together.

# November
- [Zombies]
  - Zombies that can cloak will now cloak and uncloak from intermittently.
  - Spidergeddon is removed for being too spooky.
  - Complete rework of Wraiths. They're now created when a unit, corpse, or debris is overkilled leaving nothing behind. The Wraith appears, moves away from its killer, and seeks a free space to place debris. That debris will only ever spawn 1 unit.
  - Wraiths are immune to EMP.
  - Debris in all zombie modes now becomes a corpse after 2x the zombie resurrection time. Debris -> corpse -> zombie takes 3x the normal resurrection time in total.
  - Resurrection time, pack size, and veterancy now follow the clock and the wreck's power. Cheap wrecks rise sooner and roll more copies. Expensive wrecks rise later and roll fewer. Player tech no longer holds that back.
  - Hydra mode packs now start at 2-6 and escalate over the course of the game.
  - Veterancy is 0 before minute 25 and reaches 0.8 at minute 45 for every unit.
  - Resurrection times start between 45 and 120 seconds, by wreck power, and shorten after minute 45. Debris still waits twice that unit's time.
- [Controls]
  - Share Unit can be queued. Shift+Share Unit from a factory queues that command on produced units, instead of sharing the factory.
  - Pressing a command key or starting the drag of an area or line exits a current selection drag.
- [Navy units] Matching land units: Mine uncloak distance 8 -> 30. Radar health 110 -> 180. Nuke subs damage and falloff match silos.
- [Legion]
  - Caught up to Season 3 buildtimes: Proteus 9500 -> 11660, Belcher 10000 -> 12925, Aceso 4000 -> 5145, Artifex 4800 -> 6045, Triton 12000 -> 15750, Keres 60000 -> 76650, Daedalus 125000 -> 165250, Advanced Underwater Geothermal Powerplant 32000 -> 49950
  - Snapper buildtime 9260 -> 8000, Fortification Wall buildtime 1000 -> 900
  - Amphibious Complex buildpower 150 -> 300, Experimental Aircraft Plant buildpower 600 -> 1800
  - Aegis health 3650 -> 3300, Lupara range 1125 -> 1200, Legion Vehicle Plant energy cost 1650 -> 1550
  - Decoy commander and Stronghold now fully EMP immune, Cetus EMP resist reduced 87.5% -> 80%
  - Constructor LoS raised: T1 bot 299 -> 380, T1 vehicle and Otter 260 -> 330, T1 aircraft 351 -> 430, T2 bot 318 -> 380, T2 vehicle 295 -> 330, T2 aircraft 383 -> 430
  - Stronghold LoS 430 -> 520, Phalanx LoS 350 -> 380
  - Glaucus damage to aircraft 60 -> 12, Ketea autoheal removed
  - Ladon speed 273 -> 220, Euclid speed 45 -> 38, Salacia missile speed 480 -> 400
  - Argus, Auscultor, and Dolus now die to Juno, Hera and Hecate stun time no longer capped
  - Supernova, Olympus, and Starfall impulse 0.5 -> 1.1
  - Faster reaim on Wheelie, Goblin, Amputator, Eviscerator, and Hippocampus. Wheelie now stompable.
  - T2 ships now use heavy ship armor, and Scylla counts as a ship
  - Support units stay on hold position when their lab is on maneuver or roam: Ballista, Barrage, Belcher, Inferno, Medusa, Salacia, Hippocampus, Lance, Wheelie
  - Commander D-Gun damage to raptor queens 99999 -> 10, scav bosses 1000 -> 10
- [Fixed]
  - Aircraft shot while landed use their normal death explosion damage and radius. Aircraft shot in flight use their full crash explosion by default.
  - Transport load and unload orders are more reliable, and transports keep their command queues intact.
  - Units clearing a build site move a shorter distance and do better at remaining clear until the build starts.
  - Rejoining a match in progress after having units taken no longer leaves you stuck with a unit limit of zero.
  - Capturing or sharing carriers and drones checks your current unit limit and handles the transfer correctly.
  - Allied AI can be taken in singleplayer again, but not in multiplayer. Work continues with the take command.
  - Spies stun scavenger anti-nukes for the full 20 seconds, the same as normal anti-nukes.
  - Resigning during a pause would turn players into spectators who could not unpause, and the game would never end.
  - Split area commands only go to selected units capable of performing them. This already worked with load/unload and now is more general.
  - DGun Stall Assist is much better at clearing Wait commands on constructors and factories after you DGun.
  - Prevented an uncommon crash caused by units being deleted mid-update when a team is wiped out after losing.
  - A bug in the animation compiler caused some calls to start or stop an animation also to begin their reverse animation. For example, stopping a radar dish from spinning also started the spin, and vice versa.
  - Shields block explosions and projectiles by the same rules. Applies mostly to FFA. Non-allied damage is always blocked, even against other non-allies.
  - Widgets that crash or shutdown no longer claim the mouse, keyboard, game pauses, or hiding/showing the interface.
  - Scavenger constructors and factories show the normal grid menu layout in games with ruins or zombies, not only against the Scavengers AI.
  - Zombie wrecks sometimes rose as a whole pack again instead of a single unit, most visibly with commanders.

# October
- [Lava] will now damage unit wrecks, rocks, and other metal containing features.
- [Zombies]
  - Zombie factories expire 5 minutes after rising. Expiring zombie buildings now self-destruct instead of vanishing.
  - Fixed a bug where zombie rez speed regressed to a flat value at minute 45 regardless of tech. Rez speed now follows tech for the whole game.
  - Overkill no longer always leaves a full corpse in Akumu. A death can leave a wreck, a heap, or nothing, and any of those can still return through a Wraith.
  - Every difficulty leaves a zombie's wreck behind. Draugr mode has been removed.
  - Wraith respawns no longer have a 1/3rd chance to drop a queued zombie spawn. Each wave drops its lowest-value third instead.
  - Wraith health 500 -> 100
- [Controls]
  - Shift+Space area commands give your units a faster path to travel. Large areas can take 20%–70% less travel time.
  - Area commands (with and without Shift+Space) no longer drop targets past the 2,000 command limit. Your unit selection gets split into groups that take their own targets, with no targets dropped.
  - Clicking an idle builder icon now selects the builder closest to the center of your view. Repeated clicks cycle through them, nearest first.
- [Zombies]
  - Added a limited time Spidergeddon mode
  - Difficulty levels have been replaced with modes you can mix and match:
    - Basic: the dead come back to life once
    - Draugr: all dead always create a corpse
    - Wraith: destroyed corpses leave Wraiths that respawn 2/3rds of the dead with a 3x zombie resurrection time delay
    - Hydra: spawn 2-6 zombies from each corpse
    - Akumu: all of the above
    - Spidergeddon: Akumu, but zombies are converted into an equivalent value of spider-like units
  - Zombies are no longer given bonus XP
  - Aircraft zombies are now supported
  - Zombie factories have even more buildpower
- [Minelayers] 3x faster deceleration
- [LLTs] Will turn to aim at enemies before they enter range
- [Laser turrets] LoS varied between 455-494 before. Now set to 500 for all. Notably Beamers and Twin Guards now have LoS > range
- [AA missiles] Missiles will switch targets when the current target becomes invalid, making them waste fewer shots against swarms of air units
- [T2 flak trucks] Now will swap targets immediately, instead of only every 0.5 seconds
- [Archangel] Shorter-range missiles velocity increased
- [Blitz] Better at avoiding friendly fire
- [Rampart] Now leaves a wreck
- [Shuriken] 280.5 -> 270 speed
- [Tiger] 462 -> 410 LoS, DPS -4%, Projectile velocity 410 -> 330
- [Cortex Gantry] 8400m -> 8000m cost
- [Vertical launcher weapons]
  - October 20th: Mobile units reverted to using old flight path behavior with linear descent. Flight speeds changed accordingly. The missiles follow a higher trajectory than pre-patch. Missile launcher buildings keep the new flight path.
  - Edgeeffectiveness (damage falloff rate) set for all non-EMP, non-nuke vertical launch missiles to 0.5, and impulse set to 1.
  - Individual unit changes:
    - Missile Hovercraft: EE 0.15 -> 0.5, Impulse added
    - Juggernaut Missile: EE 0.85 -> 0.5, Damage 800 -> 1000
    - Titan Missile: EE 0.15 -> 0.5, Impulse added, Reloadtime 6.8 -> 7
    - Ambassador / Boreas: 6300 -> 10000 energycost, Missile: EE 0.65 -> 0.5, Impulse 0.8 -> 1, Damage 1900 -> 2000, AoE 150 -> 160
    - Negotiator: 6700 -> 9000 energycost, Missile: EE 0.65 -> 0.5, Impulse 0.8 -> 1, Reloadtime 16 -> 15
    - Arbiter: 5800 -> 6500 energycost, Missile: EE 0.65 -> 0.5, Impulse 0.8 -> 1, Damage 800 -> 850
    - Shiva: 1600m -> 1700 metalcost, Cannon: AoE 176 -> 160, Missile: EE 0.65 -> 0.5, Impulse 0.8 -> 1, Damage 800 -> 850
- [Legion changes]
  - Helios 800 -> 1000 health, 160 -> 135 damage.
  - Alaris reloadtime 2.1 -> 1.2, damage 15 -> 10 (+16 % dps)
  - Quickshot reloadtime 2.0 -> 1.2, damage 120 -> 72 (same dps), metalcost 250 -> 210
  - Prometheus metalcost 1250 -> 1050, energycost 19000 -> 15000, energypershot 10 -> 5 (firing continually costs 300 energy/s -> 150 energy/s), health 7700 -> 5700, damage 33 -> 25 (-24 % dps)
  - Pilum 1850m -> 1500m, 42000e -> 65000e, 46430 -> 66430 buildtime
    - Railgun works like other railguns, no longer deals area damage
    - Piledriver is a weak disintegrator: same effective DPS, edgeeffectiveness 0.8 -> 0.15
  - Unit damage is much more visible. Wrecks show less team color and are darker.
  - Argonaut can aim downward again
  - Railguns never skip a collision, before they sometimes could.
  - Sweepfire heatrays have a smoother motion and do not slip off their targets on slopes.
  - Drones spread out better, guard moving carriers better (unused in vanilla), and land and launch smoothly.
  - T1 Drones no longer crash on death.  Drones will be weaker against AA because the AA won't overkill them and will swap targets faster.  
  - Better Martyr and Phoenix aiming. Martyr used to require a skill shot with manual attack timing. It is more reliable.
- [Epic Commando] Removed from the Cortex Gantry and Underwater Gantry build options. Scavengers still spawn it.
- [Naval Balance Tweaks] No longer removes the floating HLT units from T1 constructors.
- [Dominion] The game mode Territorial Domination has been renamed to Dominion.
- [Fixed]
  - Over-large area attacks no longer send only 30 units to Attack and the rest to Fight. They split your selection into squads that Attack all the targets in one "lane" through the full area. Bomber behavior especially was non-functional with large area attacks; this is fixed.
  - Turtle and other mixed ground/air units no longer stop outside their ground-weapon range when attacking ground or ghost buildings.
  - Temporary preventative measures against cheats. We have no evidence for common cheats but have locked down user widgets while we upgrade the engine. Hang tight.
  - User widgets can no longer be hidden and cannot pass themselves off as game widgets. Protected against widgets changing their own permissions or loading via injection.
  - Twitcher can leave behind wrecks and debris again.
  - Autotargeting for dozens of weapons (and most Raptors units) now reads the weapon's position and direction correctly.
  - Advanced Fusion health was increased by 5% last month by mistake, reverted.
  - Cortex / Legion advanced UW mexes had an unintended 50% damage reduction, removed.
  - Defenses that open and close cannot fire during their open or close animations.
  - Lens flares of searchlights, headlights and other unit lights no longer flicker.
  - `select` filters and their inverses can be used together without one being wrong.

# September
- [Vertical launcher weapons] Keep a higher trajectory when approaching their target and drop from higher angles to avoid terrain and other blockers.
- [Laser weapons] Given a tiny AoE to be able to damage small units in shallow water. As a side-effect, they can deal AoE damage to stacked air units.
- [T1 Air Constructors] -10 buildpower
- [Grunt, Pawn, Goblin] Script improvements. No longer fire sideways when switching targets mid-shot or going in and out of range
- [Mobile Jammers]
  - Smuggler 48.3 -> 37 speed
  - Deceiver, Tiresias: 39 -> 35 speed, 1550 -> 1300 energycost
  - Umbra 33 -> 43 speed, 1700 -> 2000 energycost
- [Heavy Ships] -15 -> -8 minimum water depth - Able to pass into same shallow waters as other ships.
- [Legion changes]
  - Perdition doesn't gain extra range from elevation
  - Martyr damages are added to its team's damage dealt
  - Harbinger mines now spawn and detonate on tall targets
  - EMP damage prevents reactive armor from regenerating
  - Disable Air Units now removes and refunds drone spawners
  - Range rings, graphics, blueprints, and other housekeeping
- [Scavenger Zombies]
  - After 15 minutes into the game, zombies will swarm all teams evenly once they reach 10% of the value of all players combined.
  - Zombies spawn with XP skewed to the minimum veterancy so they aren't so tanky so often.
  - When zombie revive timer has been reset, a purple poof now appears above it.
  - Units that don't leave corpses like the Fiend will no longer respawn as zombies.
  - Zombie constructors get a boosted capture range of a minimum of 300. This makes them capable of capturing aircraft.
  - Zombies now can control aircraft when they're captured or produced.
- [Territorial Domination]
  - Points are now gained continuously, rounds are renamed to "Deadlines", GUI Reworked to better represent the new points system.
  - Default length is now 5 Deadlines of 6 minutes (30 minutes). Length options are 3, 4, 5, 7, or 10 Deadlines.
- [Quick Start]
  - Selecting start location now pre-fills your build queue with a suggested base you can edit or discard.
  - Suggestions leave enough leftover budget to almost or exactly afford the cheapest factory, unless you already queued one.
- [Critters]
  - Map critters can gain health and follow your Commander as a companion.
- [Fixed]
  - Bomber settings applied at unit creation could lock them out of Fight, Patrol, and autotargeting.
  - Builder priority handling has been improved, and constructors now default to low priority (commanders remain high).
  - Some units could not target the sea floor with Set Target. Water, non-water, and mixed weapon sets all can target ground together.
- [Custom]
  - Jammers, Solars, etc. can use custom values for how long they spend disabled after taking damage. Defaults to 8 seconds.
  - Units with sweepfire weapons can use custom values for their firing and reload times.
  - Many more unit properties that constitute the bulk of BAR-trivia can use custom values, as well.

# August
- [Spectre] 12500 -> 9000 energycost, 165 -> 150 metalcost, 380 -> 450 health
- [T1, Seaplane Air Constructors] -35% energycost, -35% buildtime, -35% speed
- [LRPCs] 1100 -> 900 weaponvelocity
- [Nukes] 1.3x base damage, 0.45 -> 0 edgeeffectiveness -> More damage dealt at the center of explosion, less damage on the edges of the explosion
- [Sumo] 6500 -> 6000 health
- [Mammoth] 22.5 -> 23 speed
- [Sheldon] 50.4 -> 50 speed
- [Floating AA turrets] Stats made to match their land counterparts
- [Legion changes]
  - Basic mex now similar stats as other T1 mexes, T1.5 mex removed
  - Wind generator 45m -> 43m cost
  - Solar 155m -> 150m cost
  - Goblin 25m, 500e -> 30m, 420e cost
  - Satyr 400e -> 500e cost, 1100 -> 1220 buildtime, can no longer fire vertically
  - Phalanx 50 -> 44 speed
  - Alaris weapon switched from gauss to a shotgun with the same range and a 10% higher dps.  Unit should feel more responsive overall with a slightly higher acceleration, turnrate, turret turnrate, and weapon projectile speed.  Unit speed reduced 102->99.
  - Helios 69 -> 75 speed, 330 -> 320 range, 400 -> 370 turnrate
  - Lance 3800e -> 3600e cost
  - Prometheus friendly fire significantly reduced
  - Inferno firing pattern changed to sector fire so its shots will have much less vertical spread, 1100 -> 1200 range
  - Perdition stockpile time 50s -> 40s
  - Rhapsis (T1 Medium AA Tower) 156 -> 180 DPS, 840 -> 950 range
  - Pluto (T2 Microflak Tower) and Fulmen (Naval Microflak Tower) 800 -> 875 range

# July
- [Stout, Brute] +10% buildtime, 1.1667s -> 1.2s reloadtime, 330 -> 350 sightdistance
- [Rover] 1000 -> 1100 buildtime
- [Pounder] 1500 -> 1400 health
- [Grunt] 500 -> 520 sightdistance, 42 -> 43 metalcost
- [Gunslinger] 1560 -> 1800 health, 49.5 -> 50 speed, 24 AoE added, 500 -> 600 weaponvelocity
- [Welder] 9500 -> 8000 buildtime, 2950 -> 3500 health, 47.4 -> 48 speed
- [Sumo] 15000 -> 12000 buildtime, 5940 -> 6500 health, 37.5 -> 38 speed, 0.16 -> 0.3 beamtime, 25 -> 55 dmg vs air
- [Turtle] 450 -> 600 weaponvelocity, Impulse added
- [Torpedo gunships]
  - Puffin: 18000 -> 14000 buildtime, speed 271 -> 210, removed special damage vs commander
  - Monsoon: 13000 -> 11000 buildtime, speed 266 -> 200, 5s -> 4s reloadtime
- [AA turrets]
  - Flak turrets: 775 -> 850 range, 0.5333 -> 0.5 reloadtime
  - Chainsaw / Eradicator: 1125 -> 1200 range
  - Ferret: 840 -> 950 range, 176 -> 208 DPS, Stealth added, 360 -> 330 metalcost, 5800 -> 5000 buildtime, 1330 -> 1600 health
  - SAM: 840 -> 950 range, 190 -> 225 DPS, 315 -> 350 metalcost, 6100 -> 5500 energycost, 5240 -> 4500 buildtime, 2800 -> 2500 health
- [T2 fighters]
  - Highwind: +7% costs
  - Nighthawk: +7% costs, 740 -> 690 range
- [Legion changes]
  - Phobos health increased 800 -> 840, turnrate increased 720 -> 800
  - Karkinos cost reduced 330m2600E -> 310m2400E, heatray reloadtime reduced 2 -> 1.8s, shotgun range increased 240 -> 250
  - Dragon's Jaw no longer gains range with elevation
  - Arquebus reloadtime increased 6 -> 7s, damage increased 750 -> 850
  - Thanatos reloadtime reduced 9 -> 8s
  - Quickshot turret turn speed and weapon velocity increased
  - Blindfold health reduced 890 -> 600, juno bomb aoe reduced 700 -> 500
  - Phoenix bugfix, it should no longer fire up into space

# June
- [General] Hold ALT when upgrading metal extractors to ignore allied extractors.
- [All Builders] Idle mobile builders now auto-repair units within a range that depends on the movement state.
- [Commando] 1560 -> 1800 health, EMP resistance, weapon inaccuracy removed, weapon can target air, but does reduced dmg vs air (30%)
- [Legion changes]
  - Phalanx cost increased 450m4750E -> 470m5000E
  - Praetorian speed increased 63 -> 72, health reduced 25000 -> 22000, flak dps reduced 514 -> 385, missile battery changed from a burst of 3 -> 12 with smaller missiles (dps 100 -> 300), cluster cannon removed
  - Aquilon (T2 aa bot) airlos increased 850 -> 1100, railgun range increased 1050->1150, reloadtime reduced 4s -> 3s (dps 56 -> 75), microflak range increased 650 -> 700, dps reduced 506 -> 300
  - Glaucus (scout hover) speed increased 96 -> 102
  - Thalassa (T2 cruiser) range increased 450 -> 500
  - Belcher sprayangle reduced 2500 -> 1500
  - Advanced solar buildtime 13580 -> 12500

# May
- [T1 bot constructors] +70 health
- [Pawn] Weapon 3 -> 2 dmg vs Air
- [Blitz] Weapon 3 -> 2 dmg vs Air, 750 -> 730 health
- [Rover] 950 -> 1000 buildtime
- [Stout] 75.9 -> 75 speed, 2900 -> 3100 buildtime, 1780 -> 1800 health
- [Brute] 72.9 -> 72 speed, 3310 -> 3500 buildtime, 1970 -> 2000 health
- [Pounder] 40.5 -> 40 speed, 3000 -> 3100 buildtime, 1490 -> 1500 health. Weapon projectile no longer overshoots its range, and doesn't gain extra range from elevation
- [Hound] 1280 -> 1200 health, 3.167 -> 3.3s reloadtime
- [Tiger] 70.5 -> 69 speed, 665 -> 690 metalcost
- [Archangel] 1.5s -> 1.3s reloadtime for longrange missile
- [Manticore] 1.6s -> 1.4s reloadtime for longrange missile
- [Razorback] -5% dps
- [Shiva] 48.3 -> 48 speed, 1550 -> 1600 metalcost
- [Stormbringer] 105 -> 110 damage, +5% m/e/bt
- [Skyhook] 200 -> 185 speed, 6400 -> 9000 energycost
- [Abductor] 225 -> 210 speed, 6600 -> 10000 energycost
- [Stronghold] 175 -> 160 speed, 11000 -> 13000 energycost
- [Battleships] Reduced damage vs subs
- [Cloaked Fusion] 3650 -> 3550 metalcost, 75e/s -> 50e/s cloakcost

# April
- [Brakerate]
  - Set to 90 elmos/s^2 for vehicles, if lower previously.
  - Mostly helps slow artillery units to not skid forward, after they've reached their firing range.
  - Set to 180 elmos/s^2 for bots, if lower previously. Only affects radar and jammer bots.
- [Sightdistance]
  - Set to 330 for vehicles, if lower previously.
  - Set to 380 for bots, if lower previously. Except crawling bombs, are kept at 260.
  - Affects mostly cons and some artillery, plus notably Centurions, Fiends and rocket bots.
- [Legion changes]
  - New modoption added (legionsimplifiedmexes) which rebalances T1 legion to use the same T1 mexes as arm/cor.  Light T1 units are given a higher m cost and lower E cost and heavy T1 units are given a lower m cost and higher E cost
  - Impulse removed from Goblin, Wheelie, and Hippocampus
  - Wheelie cost reduced 25m370E->23m350E, range increased 160->168, bullet velocity increased to improve accuracy
  - Phobos health increased 750->800
  - Barrage's napalm aoe reduced 75->60
  - Cacophony cost reduced 420m5500E->380m5500E, health reduced 2350->2200, dps reduced 270->255
  - Adv solar health increased 800->1100
  - Octeres (T1 Artillery ship) reloadtime reduced 11->10s, range increased 930->960
  - Decurion energycost increased 3000->3600
  - Lance reloadtime reduced 8->7.5s
  - Arquebus cost reduced 800m16000E->750m15000E
  - Javelin speed increased 65->68
  - Praetorian speed increased 60->63, acceleration and turnrate improved

# March
- [Legion changes]
  - Telchine (T2 amphib bot) script and targeting improvements, range increased 400->450
  - Incinerator firing E cost 500->300E/s
  - Dolus (T2 radar/jammer ship) speed increased 36->42
  - Phoenix (T2 heatray bomber) movement behavior adjusted to reduce heatray range/damage exploits

# February
- [Centurion] 330 -> 325 range
- [Hound] buildtime 6230 -> 6500
- [Fatboy] energycost 15000 -> 20000, buildtime 28000 -> 32000
- [Sprinter] range 220 -> 230
- [Abductor] sightdistance 430 -> 520
- [Minelayers] Transportable by basic transport
- [Mines] mincloakdistance 8 -> 30
- [T2 radars] 820 -> 1000 sight, 355 -> 500 health
- [T1 radars] 90 -> 180 health
- [Castro] -13% m/e/bt cost
- [Lightning weapons,except Thor] Firing takes -10e for all, used to vary between -5e to -35e
- [Rez subs]
  - Removed reclaimspeed reduction -> +20% faster reclaim. Matches its usual buildpower now
  - Autoheal 2hp/s -> 5hp/s (lost its idleautoheal of 3hp/s after 10s)
  - +16% energycost, metalcost
- [T1 AA ships, subs, and frigates] Autoheal removed
- Idleautoheal standardised to 5hp/s after 60 seconds without getting hit, for everything.
  - Rezbots got a 5hp/s normal autoheal to replace their near-instant idleautoheal.
- [Legion changes]
  - Carriers all start with half of their drones pre-built, with the cost of those drones added to the carrier
  - T1 Drone health reduced 415->325, acceleration increased, drones retreat after taking 1 aa shot
  - T2 Drone health reduced 2250->1650
  - Removed health scaling for drones when gaining xp
  - Drones no longer have health decay while in the air when the carrier is alive but decay quickly once the carrier is dead
  - T1 drones now have to return to carrier to reload after firing 12 shots
  - Reduced overall range of drones and made them more tied to their actual ranges to prevent range extension abuse

# January 2026
- [Incisor] 0.767s -> 0.8s reloadtime, 85.5 -> 85 speed, 2200 -> 2300 buildtime, 1040 -> 1100 energycost
- [Blitz, Pawn] 500 -> 600 weaponvelocity
- [Vehicle scouts] +10% reloadtime
- [Banshee, Roughneck] 800 -> 1000 weaponvelocity, 16 -> 40 AoE
- [Hornet] Missile tracks properly
- [T1 bombers] Sprayangle removed, Stormbringer -5 speed
- [Sprinter] 171 -> 160 metalcost, 4140 -> 3800 energycost, 500 -> 600 weaponvelocity
- [Sheldon] 2200 -> 2800 energycost, 410 -> 400 metalcost
- [Fatboy] 6.7333s -> 7s reloadtime, 0.85 -> 0.15 edge effectiveness, 240 -> 300 AoE, 11000 -> 15000 energycost
- [Tzar] 3 -> 3.5 reloadtime, 40.5 -> 39 speed
- [Bull] 60 -> 62 speed
- [Sumo, Battleships] +10% health
- [Spybots] 17600 / 22200 -> 12000 buildtime, change overrides the buildtime formula for them
- [Hound, Gunslinger, Crawling Bombs] buildtime not changed by the formula below
- [Hover platforms] -80m, -750e, -800bt cheaper
- [T1 airplants] -60m, -300bt cheaper
- [T2 constructors] +15% buildpower
- [Seaplane constructors] T2 airplant added to buildlist
- [Construction turrets]
  - Metal cost: 210 -> 230
  - Energy cost: 2600 -> 3200 (floating version)
- [Factory buildpower]
  - All T2 factories: -300 metalcost, 1.5x buildtime. Except Cortex Vehicleplant only -200 metalcost.
  - T2 factories (bots, vehicles, navy) buildpower: 300 -> 600
  - T2 airplants buildpower: 200 -> 600
  - Seaplanes buildpower: 200 -> 300
  - T3 gantry buildpower: 600 -> 1800
- [Units from t2, t3 and seaplane factories]
  - New buildtime = old buildtime * 1.1 + (metalcost * 60 + energycost) / 20
  - Roughly 30% for most units. Less for units with already high bp costs like air, more than that for fast-building units like most ships
- [Advanced geothermals] +50% buildtime
- [Cortex fusion]
  - Metal cost: 4500 -> 3600
  - Energy cost: 26000 -> 22000
  - Buildtime: 75400 -> 59000
  - Energy generation: 1100 -> 850
  - Health: 5000 -> 4300
- [Armada fusion]
  - Metal cost: 4300 -> 3350
  - Energy cost: 21000 -> 18000
  - Buildtime: 70000 -> 54000
  - Energy generation: 1000 -> 750
  - Health: 4450 -> 3800
- [Cloaked fusion]
  - Metal cost: 4700 -> 3650
  - Energy cost: 26000 -> 22000
  - Buildtime: 84400 -> 65000
  - Energy generation: 1050 -> 750
  - Cloak cost: 100 -> 75
  - Health: 4450 -> 3800
- [Decoy Fusion]
  - Metalcost: 370 -> 270
  - Health: 5200 -> 3800
- [Advanced solars]
  - Energy generation: 75 -> 80
- [Shield Rework]
  - Shields block projectiles, preventing them from bouncing unpredictably and sometimes into the backline.
  - Things inside the shield are protected from blocked projectiles AoE.
  - When a shield is near 0 capacity, the last hit over-damages the shield, requiring it to recharge that amount of excess capacity usage before coming back online.
  - In addition, there's a minimum down time.
  - Projectile types blocked by shields unchanged.
- [Resurrection] Resurrected units regain their old XP.

- [Legion changes] Updates relevant Legion unit stats to reflect Season 3 changes. Changelog is as follows:
  - Cluster weapon damages and reloadtimes increased by ~30%, cluster secondary munition damage increased ~50% with lowered projectile counts
  - Napalm weapon leadlimits set to 0, meaning they will always fire at the current location of its target instead of its predicted location
  - Commander aa weapon reduced to 300 range
  - Medusa tracking reduced to make retargeting weaker
  - Martyr speed nerfed to 220 from 230, turnrate nerfed to 750 from 800
  - Mosquito weapon AOE increased to 72 from 70, stockpile time reduced to 1.8 seconds from 2 seconds
  - Spy bot became slightly cheaper and slower, buildtime reduced accordingly first to match other spybots
  - Strider energy cost reduced to 5250 from 5400
  - Scylla 15% health buff in accordance with other battleships
  - Prometheus speed increased to 52 from 51
  - Inferno reloadtime reduced to 7 seconds from 8 seconds
  - Alaris energy cost increased to 850 from 800, buildtime increased to 1650 from 1600, reloadtime slightly increased to 2.3 seconds from 2.25 seconds
  - Wheelie reloadtime increased by 10% in accordance with other scout vehicles
  - Decreased Legion Advanced Solar Collector costs by 3% across the board
  - Factory changes are identical to the other factions. Buildtime updates for units use the same formula as for other T2, T3, and seaplane units in the other two factions.
  - Legion fusion:
    - Metal cost: 4900 -> 4000
    - Energy cost: 27000 -> 25000
    - Buildtime: 80000 -> 66000
    - Energy generation: 1200 -> 950
    - Health: 5400 -> 4600

# December 2025
- Unified maximum water depth for non-amphib land units to 22 (previously varied between 22-30)
- Unified minimum water depth for non-heavy ships to 8 (previously varied between 8-10)
- [Legion changes]
  - T2 shipyard, ships, seaplanes, and naval structures added
  - Praetorian shotgun spread reduced 1900->1400
  - Decurion range reduced 380->360, now deals 25% instead of 100% damage vs air
  - Hippocampus (scout ship) now deals 25% instead of 50% damage vs air
  - Small napalm blobs now deal 60dps and last 7s, previous was 45dps for 10s
  - Inferno reloadtime 9s->8s
  - Perdition stockpile time 70s->50s, stockpile cost reduced 500m17000E->350m14000E, impact damage 2000->1200 damage, napalm deals 120dps for 15s (3000 combined damage)
  - Napalm damage cap increased 100->120dps
  - Martyr damage vs commanders -25% -> -50%
  - Syracusia (Destroyer) health reduced 4000->3800
  - Thalassa (Cruiser) health increased 5400->5600
  - Scylla (Battleship) health increased 8000->9000
  - Corinth (T2 artillery ship) cost increased 12000m115kE->13000m125kE, speed reduced 10%
  - Ionia (T2 floating turret) mg range increased 650->700

# November 2025
- [Legion changes]
  - Karkinos cost increased, health increased, shotgun slightly higher dps with 2-round burst
  - Telchine cost reduction 660m19000E->600m13200E, firing angle increased, speed in water increased 30%
  - Triton speed reduced 60->55, range reduced 600->550, speed in water increased 30%
  - T1 shipyard, ships, and naval structures added
  - Iapetus (aa ship) cost 330m4800E->250m3600E, model scaled down 10%, fire rate reduced 15%, health reduced 20%
  - Argonaut (frigate) tracking reduced
  - Hippocampus (scout ship) speed increased 93->97, acceleration increased 4%
  - Ketea (sub) cost reduced 340m2600E->320m2400E, speed increased 54->57, health reduced 640->600

# August 2025
- [Aircraft] Vision raised to 430, if it was lower previously
- [T1 Bombers] Random inaccuracy removed from their bombs
- [T2 Transports] Skyhook 235 -> 200 speed, Abductor 241 -> 225 speed
- [Hound] 292 -> 340 weaponvelocity
- [Razorback] 58 -> 22 damage vs air
- [T2 AA bots] Sightdistance 925 -> 1200
- [Flagships] Reduced damage vs submarines with main cannon
- [Grunt] 270 -> 280 health

# July, 30
- Gunslinger movement class changed to 3x3 and hitbox adjusted
- Sprinter movement class changed to 3x3 and colvol adjusted to cover the funit fully at all angles
- Welder movement class changed to 3x3 and footprint adjusted
- Bulls movement class changed to 4x4 and slight increase in crush damage
- Arm minelayer movement class changed to 3x3

# July 2025
- [T1 Mex] +41% hp
- [Conbots] +15% hp
- [T1 turrets (not aa, not popups)] -10% buildtime
- [Commander] 25 -> 30 energymake
- [T1 factories] -150 metalcost, -250 energycost, -1500 buildtime, 100 -> 150 buildpower
- [Missile trucks] taller hitbox
- [Grunt] -2,5% costs
- [Blitz] 99 -> 101 speed
- [Starlight] 13500 -> 18500 energycost
- [Bull] 65.1 -> 60 speed
- [Jaguar] 320 -> 300 range, -10% dps (lightning)
- [Tzar] 22000 -> 28000 energycost
- [Sprinter] -10% costs
- [Termite] -10% costs, 48.3 -> 50 speed
- [Juggernaut] 33.6 -> 37 speed
- [T2 AA bots]
  - New weapons.
  - Longrange (1300) missile + flak for Cortex
  - Longrange (1200) missile + shortrange missile for Armada
  - ~Double health
  - +30% energycost
- [Flagships]
  - Reduced firerate on big gun, slightly increased damage per shot. Together, ~25% dps nerf
  - Bigger AoE and Impulse on big gun, reduced edgeeffectiveness to 0.15
  - +17% costs

# June 2025
- [T2 flak turrets] increased footprint from 2x2 to 3x3
- Warrior movement class from 2x2 to 3x3 (pawn to fido spacing)

# June 2025
- [Legion changes]
  - 2 new T3 units added: Myrmidon T3 all-terrain mech, Charybdis T3 Hovertank
  - New models added to replace the placeholder models left in T2: infestor, spybot, radar bot, jammer bot
  - Phobos cost reduced 150m2400E -> 140m2200E
  - Decurion buildtime increased 4000-4800 to slow down repair rate, energy cost increased 2700 -> 3000
  - Arquebus cost reduced 900m18000E -> 800m16000E
  - Thanatos speed reduced 50 -> 45, turnrate reduced 750 -> 300
  - Triton minigun dps reduced 135 -> 105
  - Medusa range increased 950 -> 1000
  - Keres health reduced 23000 -> 21000
  - Praetorian shotgun fires 10% faster
  - Daedalus range increased 900 -> 950
  - Starfall cost increased 58000m660000E -> 63000m720000E, reloadtime increased 15s->18s, lowered damage vs shields

# May 2025
- [Legion changes]
  - 2 new units added: Aquilon T2 aa bot, Chimera T2 pop-up turret
  - Cluster plasma was rebalanced and is overall stronger than before
  - Wildfire removed from T2 air lab, Skuttle removed from t2 bot lab, Behemoth removed from T3 gantry
  - Script improvements to allow several units to reliably fire while turning: Alaris, Decurion, Quickshot, Phobos
  - Mosquito stockpile count reduced 8->4, stockpile rate increased slightly
  - Gladiator projectile speed increased 320->360 to improve accuracy
  - Lance cost reduced 260->240m, speed increased slightly
- [Tiger, Turtle, Sumo] Mass 750, to make them transportable by light transports.
- [Spybot] Emp immune again. Max stuntime vs units 8 -> 10
- [Banisher] Energycost 17000 -> 23000, Turnrate 300 -> 250, Acceleration 0.2269 -> 0.2
- [Tzar] Buildcost 26100 -> 30000
- [Lava]: Units in lava slow down up to 5x depending on their submersion level

# April 2025
- [Pawn] 1420 -> 1650 buildtime
- [Pawn] 52m 870e -> 54m 900e
- [Grunt] 210 -> 215 range
- [Spybots] Can paralyze buildings up to 20s
- [Antinuke buildings] Health 3650 -> 3300 (facilitating a full-length stun from spybot)
- [Shuriken + Abductor] Regain targetmoveerror, revert Shuriken reloadtime 1.3s -> 1.2s

# March 2025
- [Armada solar] Buildtime 2800 -> 2600
- [Armada wind] Metalcost 37 -> 40
- [Cortex wind] Metalcost 45 -> 43, Health 199 -> 220
- [Armada tidal] Energycost 250 -> 200
- [Armada asolar] Metalcost 370 -> 350
- [Cortex cons] +5% BP
- [Exploiter] Buildtime 2720 -> 2900
- [T2 radars] Metalcost 560 -> 400, Energycost 19000 -> 14000, Buildtime 11800 -> 8000
- [Sneaky Pete] Cloaking removed
- [Jammer ships] Costs +130%, Health +130%, Speed 61 -> 40
- [Spybots] Cloaking cost 100/50 -> 40/15, EMP immunity removed, Attack command for self-destruct added, Damage 56000 -> 5000, Paralyzetime 35/20 -> 8s
- [Banisher] Can now fire in all directions, Sightdistance 550 -> 650, Energycost 23000 -> 17000, Improved aim/tracking
- [Tremor] Damage 150 -> 200, AoE 200 -> 210, Weapon hits a wider area
- [Poison Arrow] Energycost 29000 -> 21000, Buildtime 22200 -> 19000, Sightdistance 385 -> 500
- [Turtle] Sightdistance 372 -> 500
- [Garpike/Pincer] Sightdistance 305 -> 500, Faster turning turrets
- [Hound] Lost gauss weapon switch, Metalcost 300 -> 285
- [Recluse] Range 600 -> 575, Speed 52 -> 47
- [Grunt] Metalcost 36 --> 43, Energycost 880 -> 840, Range 230 -> 210, Turnrate 1391 -> 1200
- [Tick] Metalcost 17 -> 21, Energycost 340 -> 300,  Health 61 -> 60
- [Pawn] Metalcost 48 -> 52, Energycost 960 -> 870, Health 335 -> 370
- [Rover] Health 89 -> 105
- [Rascal] Health 75 -> 90
- [Blitz] Health 690 -> 750, Ellipsoid hitbox, Sightrange 299 -> 350
- [Incisor] Buildtime 1761 -> 2200, Sightrange 273 -> 330
- [Shuriken] Reloadtime 1.2s -> 1.3s
- [Stormbringer] Drops bombs 17% closer together
- [Banshee] Health 485 -> 560, Turnrate increased, New weapon graphics with functionally similar stats
- Inaccuracy removed from all T1 laser weapons

# January 2025
- [Artillery] The High/Low Trajectory toggle has been removed and been automated. Both modes now share the same damage and AOE. Aiming low is preferred, but if there's no low trajectory targets in range  or the manually selected target cannot be shot with low trajectory, high trajectory will be used instead for a short time.
  - The following units are affected:
    - [Gauntlet] (T1 Plasma Artillery Turret)
    - [Agitator] (T1 Plasma Artillery Turret)
    - [Rattlesnake] (T2 Plasma Popup Artillery)
    - [Persecutor] (T2 Plasma Popup Artillery)
    - [Vanguard] (T3 Mobile All-Terrain Artillery)
- [Angler] The T2 Cortex torpedo bomber now drops 1 large torpedo instead of 3 small ones.  The large torpedo is slightly slower but has some aoe
- [Serpent] The Arm T2 battlesub now fires 2 medium torpedoes at once instead of 1 large one, overall dps unchanged but some aoe is added
- [Kraken] The Cor T2 battlesub's torpedo aoe increased

# December 2024
- [Impulse] Nukes + Plasma Cannons + Shiva + Catapult + Vanguard + Tzar + Fatboy + Banisher + Poison Arrow + Gunslinger + Ballistic Missile Launchers got impulse added to their weapon. High-HP units with low mass got a mass increase.
- [Tremor] Impulse 140% -> 80%, EdgeEffectiveness 90% -> 15%
- [Calamity + Raghnarok] +10% E/M cost, energycost and damage of individual shot increased, reloadtime increased (same dps as before), AoE lowered
- [Light Mine] Cloakcost 0.5 -> 1e/s, metalcost 5 -> 7, buildtime 50 -> 100
- [Medium Mine] Cloakcost 1 -> 2e/s, metalcost 16 -> 25, buildtime 100 -> 300, EdgeEffectiveness 0.7 -> 0.5, Impulse 1 -> 0.8
- [Heavy Mine] Cloakcost 1.5 -> 6e/s, metalcost 21 -> 50, buildtime 125 -> 700, EdgeEffectiveness 0.7 -> 0.5, Impulse 1 -> 0.8, damage 1390 -> 3000, AoE 300 -> 330
- [Crawling Bombs] Use bigger (self-d) explosion on attack command. Dying to enemy fire still results in small blast (including while being transported). Transportable.
- [Crawling Bombs death explosions] AoE 432 -> 400, damage 3350 -> 2700, damage vs Crawlling Bombs 220 -> 400 (chain easier)
- [Roach] Speed 81 -> 76
- [Skuttle] Metalcost 540 -> 755, energycost 26 000 -> 27 000, cloakcost 150 -> 15, cloakcost moving 400 -> 40
- [Destroyers] Depthcharge turnrate increased -> hits crawling bombs reliably

# October 2024
- [All units] EMP resist for units is standardized, and units that had low emp resists now take full emp damage.  Units that had between 50-95% emp resist now all have 80% emp resist.  Units that had 95+% emp resist are now fully emp immune.
- [New units] Heavy T1 air transport for arm (Osprey) and for cor (Hephastus) moved to the basegame.  These transports can carry the same weight as T2 transports but at a lower movespeed, and are able to transport the commander.  Osprey costs 190m 4000E, has 110 speed, and 630 health.  Hephaestus costs 190m 4000E, has 100 speed, and 800 health.
- [Stork/Hercules] T1 light air transports no longer able to transport the commander, and can now only carry units below 750 metal.  Energy/metal/buildcost reverted to earlier values (68m 1300E 3850bp for Stork and 74m 1450E 4120bp for Hercules)
- [Shuriken] emp damage per shot reduced from 800-600, weapon can no longer fire at air units
- [Abductor] emp damage per shot reduced 22500->10500, beam duration 0.5->0.2s (improves accuracy), stuntime reduced from 15->6s
- [Liche] weapon no longer has an extra impulse multiplier
- [Skyhook] T2 cor air transport speed increased 210->235, health increased 1830->2200.  Line of sight increased 260->500
- [Webber] No longer able to target air units

# September 2024
- [All units] Gravity standardized for all projectiles to 130, so weapons will behave the same way across all maps.
- [Rocketeer + Aggravator] Reverted the last 2 balance changes: damage per shot 173->157, reloadtime 4->3.8s, speed/acceleration 5% higher
- [Lazarus + Graverobber] Metal cost increased 110->130, E cost unchanged, buildtime increased 2400->2800
- [Mace] Health increased 900->1000
- [Thug] Health increased 1000->1100, buildtime increased from 1970->2100 so it doesn't get repaired too quickly
- [Tremor] Reloadtime reverted to 0.5s, impulse reduced 30%
- [Vanguard] Range increased 1325->1450, health reduced 10000->8500.  Tremor and Vanguard's higher ranges now let them outrange long range defences (Rattlesnake, Persecutor, Pulsar)

# August 2024
- [Tremor] firemodes unified to remove the toggle, and effective DPS in target area increased. Wasp bugfixed, and now has mild tracking on rockets, so will miss shots less often.
- [Dragon Claw/Maw] Collision volume and aim position will now change when the units open up, so it can be targeted when behind a wall

# July 2024
- [Minelayers] Minelayers now live up to the 'minesweeper' role properly, being able to detect enemy mines within 450 radius, and slowly clear them, with a moderate ranged weapon.
- [Naval Economy Buildings] Stats made equal to land versions. Specifically, T1 and T2 Energy Converters, Energy and Metal Storages, and the T2 mex have been harmonised for both Core and Arm.
- [Salamander] Energy cost increased 4775->7000 to make the unit more difficult to rush early on and put its cost more in line with other amphibs (energy being 20x metal cost).  Range reduced from 360->340 to make it slightly more difficult to kite T1 units and commanders.
- [Whistler + Lasher] Ground range increased by 25 (525/550->550/575 range)
- [Centurion] Unit script improved so the unit should keep firing while turning
- [T2 Cruisers] Reloadtime of depthcharges reduced by 10%
- [T2 Lightning/Flamethrower Ships] Cost reduced 25%, health reduced 20%, speed increased 6%, dps reduced 20%.  Flamethrower ship model size scaled down by 10%

# June 2024
- [Rocketeer + Aggravator] Speed and acceleration reduced by 5%
- [Whistler + Lasher] Changes from proposed units rework modoption moved to base game. {Whistler and Lasher weapon switches from ground and anti-air modes.  Anti-air has 700 range and tracking missiles, while ground has 525/550 range and no tracking.  Ground speeds increased by 10 (45->55, 42->52), ground dps increased by 40% (17->25)}
- [T1 Air Transports] E costs increased by 70%, buildtime increased by 20%.  This change is to increase the time it takes to rush transports and share them to the team.
- [Herring] unit now switches between ground missiles and longer range tracking aa missiles (750 range).  No change to ground missile stats.  Unit now takes 50% damage from emp instead of 30%.
- [Dragon Claw/Maw] Damage taken while closed increased from 25%->33%.  Dragon Claw range reduced 440->430

# March 2024
- [Proposed Units Rework Modoption] Rework to Whistler and Lasher added to modoption, which has the units switch between longer range tracking aa missiles and non-tracking ground missiles.  Mauser, Quaker, Stiletto changes removed from modoption.
- [Mauser + Quaker] Rework from proposed_unit_reworks modoption moved to main game with a few additional changes.  This rework aims to give these units a more mobile and aggressive role, which reduces the role overlap with the heavier T2 veh artillery options.  Their ranges are reduced by 120, speed increased by 20%, acceleration increased 50%, health increased 20%, and accuracy is improved.
- [Stiletto] Rework from proposed_unit_reworks modoption moved to main game.  This rework aims to give the stiletto a more specialized role for disabling specific targets while being less efficient as a defensive option against groups.  The unit's metal and energy costs are doubled, buildpower cost increased 50%, health increased by 30%, paralyze time increased from 10s->20s, bomb count reduced from 5->3, aoe reduced from 240->200, emp damage per bomb increased 4000->6000
- [Banshee] Reloadtime reduced by 10% (DPS 34->38)
- [Dragon Claw] DPS reduced by 14% (185->159)
- [Razorback] Laser damage vs air reduced from 75% to 50%
- [Demon] Health reduced from 20000->18000
- [Crocodile and Cayman (T1 hovertanks)] Crocodile cost reduced 290m2600E->270m2400E, Cayman cost reduced 320m3300E->300m3100E
- [Salamander] EMP resist reduced from 95%->90%
- [Epoch and Black Hydra] Projectiles for main cannons increased in size, damage, and aoe, with a reduced fire rate

# February 2024
- [Grunt] Speed reduced from 84->81
- [Pawn] Speed increased from 84->87
- [Demon] Buildtime cost increased from 90000->120000
- [Thug/Mace] movement footprint increased to prevent them blocking each other's turrets when attacking
- [New Units] Demon (T3 cortex flamethrower mech), Salamander (T2 cortex amphibious tank, replacing Alligator) moved from release candidate modoption into the base game.  Dragon rework (new model, flamethrower, light aa) moved to the base game.  Flamethrower ship and Lightning ship moved from expandedT2sea modoption into the base game
- [Dragon] Fire rate of anti-air weapon reduced by half
- [Demon] DPS reduced from 2000->1600, unit no longer has amphibious
- [Lightning ship and Flamethrower ship] Light aa added so they can protect themselves from light air while raiding

# January 2024
- [Turtle] Added a weak anti-air turret so that an amphibious turtle attack is more difficult to counter
- [T1 subs] Eel (arm sub) speed increased 63->66, Orca (cor sub) speed reduced 60->57
- [T1 frigates] Ellysaw (arm frigate) cost reduced 390m2600E->380m2550E, Riptide (cor frigate) cost increased 410m2700E->420m2800E
- [Mauser] Cost increased from 270m4100E -> 320m4900E
- [Quaker] Cost increased from 360m4000E -> 400m4400E
- [Supporter] Line of sight increased 500 -> 600
- [Skater and Herring] 1000 range radar added to both units.  The goal is to give players better intel surrounding their fleets when playing t1 sea, where the short range radar can help to create a middle ground between fighting blind and having full vision.

# November 2023
- [Release Candidate Modoption] Dragon rework is added to the list of units in the release candidates modoption.  This updates the dragon model and changes its weapons.  An anti-air turret is added so that the unit can deal with small amounts of T1 fighters, the front weapon is changed from a laser to a flamethrower, and the side turrets have been split from 2 medium to 4 smaller laser turrets.
- [Consul] Recluse removed from build list, Webber added to build list.
- [Air units] Armorclasses merged for all air units, meaning that fighters and bombers will take the same amount of damage as gunships.
  - T1 fighters will kill other T1 fighters in 2 shots instead of 1
  - T1 fighters will kill T2 fighters in 3 shots instead of 2
  - Flak will kill T2 fighters in 2 shots instead of 1
  - To make up for the extra durability, the cost of T2 fighters is increased
  - Nighthawk (Cor T2 fighter) cost increased from 105m3700E -> 135m4750E, and weapon damage set to 500/shot
  - Highwind (Arm T2 fighter) cost increased from 120m4900E -> 140m5700E, and weapon damage set to 750/shot
  - The commander no longer deals extra damage against bombers
  - Chainsaw and Eradicator damage per shot against fighters and gunships increased to match with previous damage against bombers
- [Quaker] Reworked to be larger with a heavier weapon, so that the T2 veh artillery has a similar asymmetry to the T1 veh artillery.  Cost changed from 280m 3300E -> 360m 4000E, health increased 830 -> 1000, max speed reduced 54 -> 48, Damage per shot increased 300 -> 420, aoe increased 129 -> 144, reloadtime increased 4.25s -> 5s
- [Omen] Cor T2 radar vehicle's movement speed increased 36 -> 48 to be closer to arm T2 radar vehicle (57 speed)
- [Crawling Bombs] Movement speed while underwater reduced to 2/3 speed on land
- [Consul] Hound removed from build list, Sprinter and Platypus added to build list
- [Twitcher] Termite added to build list
- [Termite] Cost reduced from 700m 12000E -> 600m 9000E
- [Turtle] Cost reduced from 750m 18000E -> 750m 15000E
- [T2 Amphib Tanks] Paralyze damage taken reduced to 25%
- [T2 Cruisers] Fires 1 depthcharge at a time instead of 2 round bursts, projectile sped up and tracking improved

# October 2023
- [Webber] Reclaim speed increased from 100->150.

# August 2023
- [Shellshocker] Reworked to be the lighter version of t1 veh artillery while cor remains the heavy version.  Reloadtime decreased 6.1 -> 4.3, damage per shot decreased 260 -> 182, inaccuracy reduced to 50% current area, area of effect reduced to 50% current area (-30% radius).  Model size and collision volume decreased by 10%
- [Wolverine] Cost increased from 155m 2300E -> 170m 2500E.  Model size and collision volume increased by 15%.  Max health 640->750, max velocity 51->48.
- [Rocketeer] Damage per shot increased 10% (157->173), reloadtime increased 5% (3.8->4)
- [Aggravator] Damage per shot increased 10% (157->173), reloadtime increased 5% (3.8->4)
- [Laser/Lightning Weapons] targetmovererror set to zero for T2+ units.
  - Hitscan weapons no longer randomly miss small fast moving targets.
  - Affected Armada Units: Platypus, Welder, Titan blue laser, Thor side EMP lasers, Starlight.
  - Affected Cortex Units: Duck, Sumo, Mammoth, Termite, Behemoth red lasers, Juggernaut heat ray.
  - This matches existing behavior of Jaguar, Razorback, Thor main cannon, and Cataphract.

# July 2023
- [Whistler] Range decreased from 600 -> 575
- [Lasher] Damage per shot decreased 47 -> 43
- [Shellshocker] Reloadtime increased 5.7s -> 6.1s
- [Wolverine] Reloadtime increased 6.6s -> 7.2s
- [Dolphin] Cost increased from 165m 1400E -> 175m 1500E
- [Herring] Cost decreased from 230m 1600E -> 210m 1400E
- [Corsair] Depthcharge reloadtime decreased 2.24->2s
- [Oppressor] Depthcharge reloadtime decreased 2->1.9s
- [Tremor] The weapon's spread is now proportional to the distance between the tremor and its target.  Fire rate reduced from 3->2 shots per second, damage per shot increased 100->150.
- [Veh Cons] Brake rates significantly increased, to prevent drifting into blueprints.

# June 2023
- [Shiva] Weapon reloadtime reduced by 33% (3s->2s), damage per shot reduced 33% (900->600), turret turnrate increased.  Script and hitbox adjusted to reduce friendly fire.
- [Karganeth] Cost increased by 50% (1650->2500m), damage per shot increased by 50% (120->180 per shot, dps 400->600), health increased by 25% (10000->12500), model size increased slightly.  Missiles automatically retarget midflight after current target is destroyed.  Goal is to differentiate Karganeth and Shiva by increasing Karganeth's size and making it better at fighting single targets units while Shiva is better at dealing with large amounts of small units.
- [Tremor] Weapon reworked, now has a higher aoe, firerate, and impulse but lower damage per shot.  The weapon is now stronger against groups of small units while significantly changing its strength against large units.
- [Incisor] Hitbox adjusted so incisors will fire more effectively in close formations, but will still obstruct each other's fire in large groups.

### Bugfixes
- [Mines and Fiends] Fiends can now attack and damage mines.
- [Longbow and Messenger] Fixed rare case of door animation getting stuck and being unable to attack.
- [Eel] Shift aimpoint of Eel so it no longer barely outranges torpedo launchers.
- [Pitbull] Pitbull no longer blocked by T1 walls, it will correctly deploy and fire over T1 walls.
- [Resurrection] Fixed bug where units could sometimes be resurrected at full health instead of at 5% health.

# May 2023
[Commander] default enabled modoption "comupdate":
- Now immune to the D-Gun.
- Health 3350->4000. +Removed passive health regeneration.
- Wreckage metal 2000->1250.
- Death explosion inflict less damage.
- No longer susceptible to special damage modifiers from certain units, such as Light Laser Towers.

### Bugfixes
- [Viper] No longer closed and armored when under construction.
- [Pitbull] Pitbull now closes into armored position after construction.
- [Wrecks and Heaps] Pincer got a heap. Duck got a wreck. Karganeth got a heap. Garpike got a heap. Wolverine got a heap.
- [Recluse] Recluse got new cruise missile behavior to drastically reduce incidences of friendly fire on cliff corners.
- [Gunslinger] Minor unit script edit to reduce friendly fire incidents.
- [Mobile Jammers] Now correctly turn back on after being damaged or stunned, and correctly turn off when stunned.
- [Air Factories] Fixed bug where it thought it had an aircraft on the buildpad and would stop producing units.
- [Nukes] Animation is now interruptible if a nuke was not fired, so an accidentally dropped target does not lock the silo into a long animation. Animation time standardized to 8.5 second door open time, and 30 second door close time.
- [RFLRPC] Ragnarok now correctly has a 0.4 reload time at 0 XP. Both Ragnarok and Calamity have animations tied to XP gain, so they properly animate faster and gain firerate increases with XP gains.

### Other
- [Supporter] Reloadtime reduced from 1s->0.93s
- [Roughneck] Projectile speed increased 450->800
- [Viper] Animation tweaks. Retains heading when closing up. 6 frames (0.2 sec) added to deploy animation (total of 37 frames (1.23 seconds), to match pitbull time-to-first-shot. Time to close into armored state after going idle now set to 3 seconds, to match pitbull.

# April 2023
- [Grunt] Range reduced from 240->230 and health reduced from 290->270
- [Pawn] Damage per shot reduced from 10->9
- [Tick] Metal cost increased from 15->17
- [T1 Vehicle Scouts] Damage per shot increased from 30->35
- Targeting improvements to tiger tank and turtle tank

# March 2023
- [T3 Hovertanks] Depthcharges added and main turrets can no longer target underwater units
- [Thor] Speed nerf 60->54, spark forkdamage nerf 0.5->0.25 (now deals 750 damage as aoe instead of 1500)
- [Commanders] can no longer capture allied units
- [Seaplane Platforms] added sonar distance for armada: 600, cortex: 800
- [factories] tiny radar ranges removed + added large ranges for t1 air: 500, t2 air: 1000, armada seaplane: 750

# February 2023
- [missiles] antinukes/nukes/tacnukes/empmissiles no longer collide into enemy (air) units
- [Titan/Juggernaut] added foot stomp "weapon"
- [Advanced Exploiter] General fixing of cormexp behavior. Consistent rocket salvo of 5. No longer less armored when closed. Proper decoy for moho. Continues extracting metal when deployed and attacking.

# January 2023
- [Twin Guard and Beamer] Added 5 range to make sure that they can't be outranged by T1 rocket bots when firing at a different elevation.
- [Thor] EMP rocket now launches immediately. To compensate, overall missile flight time increased by 2.5 seconds. Model animation now reveals to opponent how many EMP missiles are loaded.
- [vehicle scouts] accuracies and turnrate increased, damage reduced slightly. Cortex more maneuverable but slightly slower than armada, with reduced health
- [Lightning Weapons] Increased consistency of fork damage. Lightning chaining now always occurs at the lighting bolt end point, instead of only when a unit is damaged. Removed double application of flanking damage multiplier.
- [Flanking Damage] Flanking damage changed from min=0.9, max=1.9 to min=1.0, max=2.0. Approximately 5% nerf to overall bonus damage from flanking. All damage deals full 100% frontal damage instead of 90% frontal damage. All unit health increased by 11% to compensate.
  - Consequences include:
    - Wrecks are 11% more durable.
    - Autoheal is 11% nerfed.
    - Impulse of weapons increased by 11%.

# December 2022
- [Dragon Maw/Claw] Units now remember the location of revealed Dragon Maws/Claws even if fog-of-war covers them up.
- [Marauder] Change from tank movement to bot movement. Script fixes and torso turn rate buff to allow attacking while moving. Add 0.25 sec deploy animation to marauder AA cannons.
- [catalyst] Range -18% Nerf (2750 -> 2250), Area of Effect -26% Nerf (512 -> 380), Damage +60% Buff (2500 -> 4000)

### Bugfixes
- [artillery] Script changes to prevent units from aiming at "illegal" out-of-firing-arc headings.

# October 2022
- [Warden] AimFrom point adjusted to center of unit, so the HLT cannot shoot outside of its range circle.
- [Thor] Range reduced 640->540, damage per tick reduced 320->300.  Lightning chaining buffed, which better matches original intended behavior (forkdamage 0.33->0.5, maxunits 2->5, range 60->125). Overall script changes to make the commandfire EMP rocket, main tesla cannon, and side EMP turrets no longer interfere with each other. EMP rocket now takes starburst trajectory with a 3 second command delay.

# August 2022
- [Beamer] Script fix for continuous laser buffed effective DPS by 25%.

# August 2022
- [Torpedo gunships] weapon changed to match up with other torpedoes (damage and speed), accuracy and targeting improved.

# May 2022
- [Sniper] speed: 30->33

# March 2022
- [Sabre] reloadtime 12% slower, range -11%
- [Stiletto] slower turnrate, 15 -> 10 sec paralyze duration, lower flight altitude

# January 2022
- [EMP-spider] health 850 -> 1000, increased turret turn speed
- [T1 walls] Removed energy cost + land walls: reduced metal cost 11 -> 8
- [T2 walls] Halved energy cost (~1000 -> 500) + rounded up metal cost 38/39 -> 40
- [Thor] EMP missile weapon is by manual fire only

# December 2021
- [Fido] cost: 270m->300m, 5600->6300E
- [Sniper] speed: 35.4->30
- [Zeus] unnerfed: dps 200->220
- [Fatboy] cost: 1500->1400m, 12000->11000E
- [Maverick] cost: 700->650m, 12000->11000E + range increases with experience 3x faster
- [Recluse] health increased (1050->1250) and weapon range increased (550->600) Burst 4->3 (no dps loss)
- [EMP-spider] now able to reclaim (100 buildpower),  cost: 175->250m, 3400->5000E

# 2019 - 2021

### General
- Enabled ground deformation
- Wreckage/heaps have the same HP as regular unit HP (~33% increase)
- Increased maxslope for all units 50% (the slope it allows to be build on)
- Units gain xp (ranks) faster, also relatively more health/firerate compared the the same old xp
- Removed the energy/metal make/use/storage from most non eco units

### Units
- Commander wreckage is now 2000 metal instead of 2500
- Commander has 500 metal/energy storage (lose commander and default storage is also 500)
- Commander produces 2 metal (was 1.5)
- T1 metal extractors use 3 Energy to operate, also slightly reduced buildprice
- T2 metal extractors have 40% less metal storage (600)
- Ground scouts (vehicles/bot): 10% more LoS
- T1 vehicle artillery has faster projectile and does 2x more damage per shot, but also has 2x reloadtime.
- T2 vehicle artillery has 33% more health + same damage as t1 but with adjusted reload time to compensate
- Decreased cormaw damage 27%
- Arm Peewee damage reduced by 9%
- Core AK range reduced 240->225 and damage increased 6%
- Arm Warrior health and buildtime increased by 10%
- Arm Flash health increased by 5% and firing script improved
- Cor Instigator health increased by 2%
- Arm Stumpy turn rate reduced by 10%
- Cor Raider turn rate reduced by 10%
- Claw/Zeus: lightning chains again (up to 2 neighbouring units \*0.33)
- Zeus: does 10% less damage
- Juggernaut: main weapon does 4x old damage/reloadtime
- EMP launcher: reduced range 10%
- Spy paralyzetime 45 -> 35 sec
- Spy is much more resistant to emp damage
- T2 Bot/Air Constructors can build Advanced Fusion + cost: +60 metal
- T2 Vehicle/Air Constructors can make the T3 Experimental Gantry
- Arm Guardian: Removed special damage to ships and commander, reduced low trajectory aoe from 128 to 100, increased low trajectory default damage by 20%, increased high trajectory default damage by 9%
- Cor Punisher: Removed special damage to ships and commander, reduced low trajectory aoe from 140 to 120, increased low trajectory default damage by 20%, increased high trajectory default damage by 18%, increased reloadtime by 8%
- Arm Ambusher: Removed special damage to ships and commander
- Core Toaster: Removed special damage to ships and commander, low and high trajectory damage increased by 20%, high trajectory cooldown increased by 14%
- Arm Big Bertha: Increased E cost to fire from 3000 to 5000
- Cor Intimidator: Increased E cost to fire from 3000 to 6000
- Arm Vulcan: Reduced E cost to fire from 14500 to 10000
- Cor Buzzsaw: Reduced E cost to fire from 15725 to 12000

### Air
- Banshee: changed weapon to machine gun with more accuracy, 5 burst (instead of 3) but little less average dps (-10%)
- Air Fighters can no longer attack ground
- T1 construction plane E cost -30%
- LLT, HLLT, BEAMER, RL, RAD now transportable with T2/Heavy Transporters
- Torpedo bombers: Added 800 range radar+sonar, +10% los, -13% max velocity, reduced flight altitude 25%, split main weapon into 3-round burst (500 damage each instead of 1500), Increased cost by 21%
- Torpedo gunships: Targeting/tracking improvements, +17% los, added 535 range sonar
- EMP bomber: 20% slower (still slightly faster than t1 fighters)

### Sea
- Ship/Hover/Amphibious transports removed
- Arm and Cor corvette health +25, Cor corvette M cost reduced by 5 (150->145)
- Arm and Cor frigate damage, speed, and health increased
- Arm and Cor destroyer E cost increased 50% (7.5E/M instead of 5E/M), turret turnrates adjusted, and arm destroyer's reloadtime increased from 1.2 to 1.6 with its damage increased to keep the same dps
- Cor Battleship and Black Hydra laser dps increased by 15%, and minor improvements to their speed/health/cost
- T1 sub damage -30%
- T2 sub killer reworked: speed increased, range decreased, reloadtime decreased, damage per shot decreased
- T2 battle sub introduced: has a high cost, long range, high damage, long cooldown, and is slow
- Arm and Cor depthcharge turrets: +31% health, +13% range, increased build time
- Arm and Cor hovertank speeds increased (+5% arm, +10% core), cor hovertank health increased 6%

### Renamed units
- Jeffy -> Ranger
- Pack0 -> Ferret
- Krogoth -> Korgoth
- Gaat Gun -> Warden

### 10.24 (24/02/2019)
Balanced Annihilation 10.24, the game this has been based on.

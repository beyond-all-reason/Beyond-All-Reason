local difficulties = {
	veryeasy = 1,
	easy = 2,
	normal = 3,
	hard = 4,
	veryhard = 5,
	epic = 6,
	--survival = 6,
}

local difficulty = difficulties[Spring.GetModOptions().raptor_difficulty]
local economyScale = 1
	* Spring.GetModOptions().multiplier_resourceincome
	* (0.67 + (Spring.GetModOptions().multiplier_metalextraction * 0.33))
	* (0.67 + (Spring.GetModOptions().multiplier_energyconversion * 0.33))
	* (0.67 + (Spring.GetModOptions().multiplier_energyproduction * 0.33))
	* (((((Spring.GetModOptions().startmetal - 1000) / 9000) + 1) * 0.1) + 0.9)
	* (((((Spring.GetModOptions().startenergy - 1000) / 9000) + 1) * 0.1) + 0.9)

economyScale = math.min(5, (economyScale * 0.33) + 0.67)

local raptorTurrets = {}

-- If you use fractions in spawnerPerWave, it becomes a percentage chance to spawn one.

raptorTurrets.raptor_turret_basic_t2_v1 =
	{ minQueenAnger = 0, spawnedPerWave = 0.5, maxExisting = 20, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_acid_t2_v1 =
	{ minQueenAnger = 15, spawnedPerWave = 0.25, maxExisting = 10, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_emp_t2_v1 =
	{ minQueenAnger = 15, spawnedPerWave = 0.25, maxExisting = 10, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_brood_t2_v1 =
	{ minQueenAnger = 15, spawnedPerWave = 0.25, maxExisting = 10, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_basic_t3_v1 =
	{ minQueenAnger = 30, spawnedPerWave = 0.5, maxExisting = 6, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_acid_t3_v1 =
	{ minQueenAnger = 45, spawnedPerWave = 0.25, maxExisting = 3, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_emp_t3_v1 =
	{ minQueenAnger = 45, spawnedPerWave = 0.25, maxExisting = 3, maxQueenAnger = 1000 }
raptorTurrets.raptor_turret_brood_t3_v1 =
	{ minQueenAnger = 45, spawnedPerWave = 0.25, maxExisting = 3, maxQueenAnger = 1000 }

if not Spring.GetModOptions().unit_restrictions_nonukes then
	raptorTurrets.raptor_turret_antinuke_t2_v1 =
		{ minQueenAnger = 15, spawnedPerWave = 0.25, maxExisting = 10, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_antinuke_t3_v1 =
		{ minQueenAnger = 45, spawnedPerWave = 0.25, maxExisting = 3, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_meteor_t4_v1 =
		{ minQueenAnger = 75, spawnedPerWave = 0.5, maxExisting = 6, maxQueenAnger = 1000 }
end
if not Spring.GetModOptions().unit_restrictions_noair then
	raptorTurrets.raptor_turret_antiair_t2_v1 =
		{ minQueenAnger = 0, spawnedPerWave = 0.5, maxExisting = 20, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_antiair_t3_v1 =
		{ minQueenAnger = 30, spawnedPerWave = 0.5, maxExisting = 6, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_antiair_t4_v1 =
		{ minQueenAnger = 60, spawnedPerWave = 0.25, maxExisting = 2, maxQueenAnger = 1000 }
end
if not Spring.GetModOptions().unit_restrictions_nolrpc then
	raptorTurrets.raptor_turret_basic_t4_v1 =
		{ minQueenAnger = 60, spawnedPerWave = 0.25, maxExisting = 2, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_basic_t4_v2 =
		{ minQueenAnger = 60, spawnedPerWave = 0.25, maxExisting = 2, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_emp_t4_v1 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_emp_t4_v2 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_acid_t4_v1 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_acid_t4_v2 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_brood_t4_v1 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
	raptorTurrets.raptor_turret_brood_t4_v2 =
		{ minQueenAnger = 75, spawnedPerWave = 0.25, maxExisting = 1, maxQueenAnger = 1000 }
end

local raptorEggs =
	{ -- Specify eggs dropped by unit here, requires useEggs to be true, if some unit is not specified here, it drops random egg colors.
		raptor_land_swarmer_basic_t2_v1 = "purple",
		raptor_land_swarmer_basic_t1_v1 = "purple",
		raptor_land_swarmer_basic_t2_v2 = "pink",
		raptor_land_swarmer_basic_t2_v3 = "purple",
		raptor_land_swarmer_basic_t2_v4 = "purple",
		raptor_land_swarmer_basic_t3_v1 = "pink",
		raptor_land_swarmer_basic_t3_v2 = "pink",
		raptor_land_swarmer_basic_t3_v3 = "pink",
		raptor_land_swarmer_basic_t4_v1 = "pink",
		raptor_land_swarmer_basic_t4_v2 = "pink",
		raptor_land_assault_basic_t2_v1 = "red",
		raptor_land_assault_basic_t2_v2 = "red",
		raptor_land_assault_basic_t2_v3 = "red",
		raptor_allterrain_assault_basic_t2_v1 = "red",
		raptor_allterrain_assault_basic_t2_v2 = "red",
		raptor_allterrain_assault_basic_t2_v3 = "red",
		raptor_land_assault_basic_t4_v1 = "red",
		raptor_land_assault_basic_t4_v2 = "red",
		raptor_allterrain_assault_basic_t4_v1 = "red",
		raptor_allterrain_assault_basic_t4_v2 = "red",
		raptor_land_spiker_basic_t2_v1 = "green",
		raptor_land_spiker_basic_t4_v1 = "darkgreen",
		raptor_land_kamikaze_basic_t2_v1 = "red",
		raptor_land_kamikaze_basic_t4_v1 = "red",
		raptor_air_kamikaze_basic_t2_v1 = "red",
		raptor_air_bomber_basic_t1_v1 = "darkgreen",
		raptor_air_bomber_basic_t2_v1 = "darkgreen",
		raptor_air_bomber_basic_t2_v2 = "darkgreen",
		raptor_air_bomber_basic_t4_v1 = "darkgreen",
		raptor_air_bomber_basic_t4_v2 = "darkgreen",
		raptor_air_scout_basic_t2_v1 = "white",
		raptor_air_scout_basic_t3_v1 = "white",
		raptor_air_scout_basic_t4_v1 = "white",
		raptor_allterrain_swarmer_basic_t2_v1 = "white",
		raptor_allterrain_swarmer_basic_t3_v1 = "white",
		raptor_allterrain_swarmer_basic_t4_v1 = "white",
		raptor_allterrain_arty_basic_t2_v1 = "darkgreen",
		raptor_allterrain_arty_basic_t4_v1 = "darkgreen",
		raptor_land_swarmer_heal_t1_v1 = "white",
		raptor_land_swarmer_heal_t2_v1 = "white",
		raptor_land_swarmer_heal_t3_v1 = "white",
		raptor_land_swarmer_heal_t4_v1 = "white",
		raptorh1b = "white",
		raptor_land_swarmer_brood_t4_v1 = "purple",
		raptor_land_swarmer_brood_t3_v1 = "purple",
		raptor_land_swarmer_brood_t2_v1 = "purple",
		raptor_air_bomber_brood_t4_v2 = "purple",
		raptor_air_bomber_brood_t4_v3 = "purple",
		raptor_air_bomber_brood_t4_v4 = "purple",
		raptor_allterrain_arty_brood_t4_v1 = "purple",
		raptor_allterrain_arty_brood_t2_v1 = "purple",
		raptorh5 = "white",
		raptor_air_fighter_basic_t2_v1 = "purple",
		raptor_air_fighter_basic_t1_v1 = "purple",
		raptor_air_fighter_basic_t2_v2 = "purple",
		raptor_air_fighter_basic_t2_v3 = "purple",
		raptor_air_fighter_basic_t2_v4 = "purple",
		raptor_air_fighter_basic_t4_v1 = "darkred",
		raptor_land_swarmer_fire_t2_v1 = "darkred",
		raptor_land_swarmer_fire_t4_v1 = "darkred",
		raptor_allterrain_swarmer_fire_t2_v1 = "darkred",
		raptor_land_swarmer_emp_t2_v1 = "blue",
		raptor_land_assault_emp_t2_v1 = "blue",
		raptor_allterrain_arty_emp_t2_v1 = "blue",
		raptor_allterrain_arty_emp_t4_v1 = "blue",
		raptor_air_bomber_emp_t2_v1 = "blue",
		raptor_allterrain_swarmer_emp_t2_v1 = "blue",
		raptor_allterrain_assault_emp_t2_v1 = "blue",
		raptor_land_kamikaze_emp_t2_v1 = "blue",
		raptor_land_kamikaze_emp_t4_v1 = "blue",
		raptor_land_swarmer_acids_t2_v1 = "acidgreen",
		raptor_land_assault_acid_t2_v1 = "acidgreen",
		raptor_allterrain_arty_acid_t2_v1 = "acidgreen",
		raptor_allterrain_arty_acid_t4_v1 = "acidgreen",
		raptor_air_bomber_acid_t2_v1 = "acidgreen",
		raptor_allterrain_swarmer_acid_t2_v1 = "acidgreen",
		raptor_allterrain_assault_acid_t2_v1 = "acidgreen",
		raptor_land_swarmer_spectre_t3_v1 = "yellow",
		raptor_land_swarmer_spectre_t4_v1 = "yellow",
		raptor_land_assault_spectre_t2_v1 = "yellow",
		raptor_land_assault_spectre_t4_v1 = "yellow",
		raptor_land_spiker_spectre_t4_v1 = "yellow",

		raptor_turret_basic_t2_v1 = "white",
		raptor_turret_basic_t3_v1 = "white",
		raptor_turret_basic_t4_v1 = "white",
		raptor_turret_basic_t4_v2 = "white",
		raptor_turret_emp_t2_v1 = "blue",
		raptor_turret_emp_t3_v1 = "blue",
		raptor_turret_emp_t4_v1 = "blue",
		raptor_turret_emp_t4_v2 = "blue",
		raptor_turret_acid_t2_v1 = "acidgreen",
		raptor_turret_acid_t3_v1 = "acidgreen",
		raptor_turret_acid_t4_v1 = "acidgreen",
		raptor_turret_acid_t4_v2 = "acidgreen",
		raptor_turret_brood_t2_v1 = "purple",
		raptor_turret_brood_t3_v1 = "purple",
		raptor_turret_brood_t4_v1 = "purple",
		raptor_turret_brood_t4_v2 = "purple",
		raptor_turret_antinuke_t2_v1 = "white",
		raptor_turret_antinuke_t3_v1 = "white",
		raptor_turret_antiair_t2_v1 = "red",
		raptor_turret_antiair_t3_v1 = "red",
		raptor_turret_antiair_t4_v1 = "red",
		raptor_turret_meteor_t4_v1 = "darkgreen",

		raptor_matriarch_electric = "blue",
		raptor_matriarch_acid = "acidgreen",
		raptor_matriarch_healer = "white",
		raptor_matriarch_basic = "pink",
		raptor_matriarch_fire = "darkred",
		raptor_matriarch_spectre = "yellow",
	}

raptorBehaviours = {
	SKIRMISH = { -- Run away from target after target gets hit
		[UnitDefNames.raptor_land_spiker_basic_t2_v1.id] = { distance = 270, chance = 0.5 },
		[UnitDefNames.raptor_land_spiker_basic_t4_v1.id] = { distance = 250, chance = 0.5 },
		[UnitDefNames.raptor_allterrain_arty_basic_t2_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_basic_t4_v1.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_land_swarmer_emp_t2_v1.id] = { distance = 300, chance = 1 },
		[UnitDefNames.raptor_land_assault_emp_t2_v1.id] = { distance = 200, chance = 0.01 },
		[UnitDefNames.raptor_allterrain_assault_emp_t2_v1.id] = { distance = 200, chance = 0.01 },
		[UnitDefNames.raptor_allterrain_arty_emp_t2_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_emp_t4_v1.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_allterrain_swarmer_emp_t2_v1.id] = { distance = 300, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_acids_t2_v1.id] = { distance = 300, chance = 1 },
		[UnitDefNames.raptor_land_assault_acid_t2_v1.id] = { distance = 200, chance = 1 },
		[UnitDefNames.raptor_allterrain_assault_acid_t2_v1.id] = { distance = 200, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_acid_t2_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_acid_t4_v1.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_allterrain_swarmer_acid_t2_v1.id] = { distance = 300, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_brood_t4_v1.id] = { distance = 500, chance = 0.25 },
		[UnitDefNames.raptor_allterrain_arty_brood_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_brood_t4_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_land_swarmer_spectre_t3_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_swarmer_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_spiker_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_assault_spectre_t2_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_assault_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_matriarch_spectre.id] = {
			distance = 500,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_matriarch_electric.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_acid.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_healer.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_basic.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_fire.id] = { distance = 500, chance = 0.001 },
	},
	COWARD = { -- Run away from target after getting hit by enemy
		[UnitDefNames.raptor_land_swarmer_heal_t1_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_heal_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_heal_t3_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_heal_t4_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptorh1b.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_land_spiker_basic_t2_v1.id] = { distance = 270, chance = 0.5 },
		[UnitDefNames.raptor_land_spiker_basic_t4_v1.id] = { distance = 250, chance = 0.5 },
		[UnitDefNames.raptor_allterrain_arty_basic_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_basic_t4_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_emp_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_emp_t4_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_acid_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_acid_t4_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_allterrain_arty_brood_t2_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_allterrain_arty_brood_t4_v1.id] = { distance = 500, chance = 0.1 },
		[UnitDefNames.raptor_land_swarmer_brood_t4_v1.id] = { distance = 500, chance = 1 },
		[UnitDefNames.raptor_land_swarmer_brood_t3_v1.id] = { distance = 500, chance = 0.25 },
		[UnitDefNames.raptor_land_swarmer_spectre_t3_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_swarmer_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_spiker_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_assault_spectre_t2_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_land_assault_spectre_t4_v1.id] = {
			distance = 500,
			chance = 0.25,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_matriarch_spectre.id] = {
			distance = 500,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 2,
		},
		[UnitDefNames.raptor_matriarch_electric.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_acid.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_healer.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_basic.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_matriarch_fire.id] = { distance = 500, chance = 0.001 },
		[UnitDefNames.raptor_queen_veryeasy.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 60,
		},
		[UnitDefNames.raptor_queen_easy.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 50,
		},
		[UnitDefNames.raptor_queen_normal.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 40,
		},
		[UnitDefNames.raptor_queen_hard.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 30,
		},
		[UnitDefNames.raptor_queen_veryhard.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 20,
		},
		[UnitDefNames.raptor_queen_epic.id] = {
			distance = 750,
			chance = 0.001,
			teleport = true,
			teleportcooldown = 10,
		},
	},
	BERSERK = { -- Run towards target after getting hit by enemy or after hitting the target
		[UnitDefNames.raptor_land_spiker_basic_t4_v1.id] = { chance = 0.2, distance = 750 },
		[UnitDefNames.raptor_land_assault_basic_t2_v1.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_land_assault_basic_t2_v2.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_land_assault_basic_t2_v3.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_allterrain_assault_basic_t2_v1.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_allterrain_assault_basic_t2_v2.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_allterrain_assault_basic_t2_v3.id] = { chance = 0.2, distance = 1500 },
		[UnitDefNames.raptor_land_assault_basic_t4_v1.id] = { chance = 0.2, distance = 3000 },
		[UnitDefNames.raptor_land_assault_basic_t4_v2.id] = { chance = 0.2, distance = 3000 },
		[UnitDefNames.raptor_allterrain_assault_basic_t4_v1.id] = { chance = 0.2, distance = 3000 },
		[UnitDefNames.raptor_allterrain_assault_basic_t4_v2.id] = { chance = 0.2, distance = 3000 },
		[UnitDefNames.raptor_land_assault_emp_t2_v1.id] = { chance = 0.05 },
		[UnitDefNames.raptor_allterrain_assault_emp_t2_v1.id] = { chance = 0.05 },
		[UnitDefNames.raptor_land_assault_acid_t2_v1.id] = { chance = 0.05 },
		[UnitDefNames.raptor_allterrain_assault_acid_t2_v1.id] = { chance = 0.05 },
		[UnitDefNames.raptor_land_swarmer_acids_t2_v1.id] = { chance = 0.01 },
		[UnitDefNames.raptor_allterrain_swarmer_acid_t2_v1.id] = { chance = 0.01 },
		[UnitDefNames.raptor_land_swarmer_fire_t2_v1.id] = { chance = 0.2 },
		[UnitDefNames.raptor_land_swarmer_fire_t4_v1.id] = { chance = 0.2 },
		[UnitDefNames.raptor_allterrain_swarmer_fire_t2_v1.id] = { chance = 0.2 },
		[UnitDefNames.raptor_land_swarmer_brood_t2_v1.id] = { chance = 1 },
		[UnitDefNames.raptor_land_swarmer_spectre_t3_v1.id] = { distance = 1000, chance = 0.25 },
		[UnitDefNames.raptor_land_swarmer_spectre_t4_v1.id] = { distance = 1000, chance = 0.25 },
		[UnitDefNames.raptor_land_assault_spectre_t2_v1.id] = { distance = 1000, chance = 0.25 },
		[UnitDefNames.raptor_land_assault_spectre_t4_v1.id] = { distance = 1000, chance = 0.25 },
		[UnitDefNames.raptor_land_spiker_spectre_t4_v1.id] = { distance = 1000, chance = 0.25 },
		[UnitDefNames.raptor_matriarch_spectre.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_matriarch_electric.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_matriarch_acid.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_matriarch_healer.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_matriarch_basic.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_matriarch_fire.id] = { distance = 500, chance = 0.01 },
		[UnitDefNames.raptor_queen_veryeasy.id] = { chance = 0.005 },
		[UnitDefNames.raptor_queen_easy.id] = { chance = 0.005 },
		[UnitDefNames.raptor_queen_normal.id] = { chance = 0.005 },
		[UnitDefNames.raptor_queen_hard.id] = { chance = 0.005 },
		[UnitDefNames.raptor_queen_veryhard.id] = { chance = 0.005 },
		[UnitDefNames.raptor_queen_epic.id] = { chance = 0.005 },
	},
	HEALER = { -- Getting long max lifetime and always use Fight command. These units spawn as healers from burrows and queen
		[UnitDefNames.raptor_land_swarmer_heal_t1_v1.id] = true,
		[UnitDefNames.raptor_land_swarmer_heal_t2_v1.id] = true,
		[UnitDefNames.raptor_land_swarmer_heal_t3_v1.id] = true,
		[UnitDefNames.raptor_land_swarmer_heal_t4_v1.id] = true,
		[UnitDefNames.raptorh1b.id] = true,
	},
	ARTILLERY = { -- Long lifetime and no regrouping, always uses Fight command to keep distance, friendly fire enabled (assuming nothing else in the game stops it)
		[UnitDefNames.raptor_allterrain_arty_basic_t2_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_basic_t4_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_emp_t2_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_emp_t4_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_acid_t2_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_acid_t4_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_brood_t4_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_brood_t2_v1.id] = true,
		[UnitDefNames.raptor_turret_meteor_t4_v1.id] = true,
	},
	KAMIKAZE = { -- Long lifetime and no regrouping, always uses Move command to rush into the enemy
		[UnitDefNames.raptor_land_kamikaze_basic_t2_v1.id] = true,
		[UnitDefNames.raptor_land_kamikaze_basic_t4_v1.id] = true,
		[UnitDefNames.raptor_land_kamikaze_emp_t2_v1.id] = true,
		[UnitDefNames.raptor_land_kamikaze_emp_t4_v1.id] = true,
		[UnitDefNames.raptor_air_kamikaze_basic_t2_v1.id] = true,
	},
	ALLOWFRIENDLYFIRE = {
		[UnitDefNames.raptor_allterrain_arty_basic_t2_v1.id] = true,
		[UnitDefNames.raptor_allterrain_arty_basic_t4_v1.id] = true,
		[UnitDefNames.raptor_turret_basic_t2_v1.id] = true,
		[UnitDefNames.raptor_turret_basic_t3_v1.id] = true,
		[UnitDefNames.raptor_turret_basic_t4_v1.id] = true,
		[UnitDefNames.raptor_turret_basic_t4_v2.id] = true,
		[UnitDefNames.raptor_turret_meteor_t4_v1.id] = true,
		[UnitDefNames.raptor_hive.id] = true,
	},
	PROBE_UNIT = UnitDefNames.raptor_land_swarmer_basic_t4_v1.id, -- tester unit for picking viable spawn positions - use some medium sized unit
}

local optionValues = {

	[difficulties.veryeasy] = {
		gracePeriod = 9 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 55 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 120 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 240 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 120 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 1,
		angerBonus = 0.1,
		maxXP = 0.5 * economyScale,
		spawnChance = 0.1,
		damageMod = 0.4,
		healthMod = 0.5,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 25 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_veryeasy",
		queenResistanceMult = 0.5 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_veryeasy.health * 0.33),
			time = 40,
		},
	},

	[difficulties.easy] = {
		gracePeriod = 8 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 50 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 90 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 210 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 100 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 1,
		angerBonus = 0.15,
		maxXP = 1 * economyScale,
		spawnChance = 0.2,
		damageMod = 0.6,
		healthMod = 0.75,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 30 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_easy",
		queenResistanceMult = 0.75 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_easy.health * 0.33),
			time = 35,
		},
	},
	[difficulties.normal] = {
		gracePeriod = 7 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 45 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 60 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 180 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 80 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 3,
		angerBonus = 0.20,
		maxXP = 1.5 * economyScale,
		spawnChance = 0.3,
		damageMod = 0.8,
		healthMod = 1,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 35 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_normal",
		queenResistanceMult = 1 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_normal.health * 0.33),
			time = 30,
		},
	},
	[difficulties.hard] = {
		gracePeriod = 6 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 40 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 50 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 150 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 60 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 3,
		angerBonus = 0.25,
		maxXP = 2 * economyScale,
		spawnChance = 0.4,
		damageMod = 1,
		healthMod = 1.1,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 40 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_hard",
		queenResistanceMult = 1.33 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_hard.health * 0.33),
			time = 30,
		},
	},
	[difficulties.veryhard] = {
		gracePeriod = 5 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 35 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 40 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 120 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 40 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 3,
		angerBonus = 0.30,
		maxXP = 2.5 * economyScale,
		spawnChance = 0.5,
		damageMod = 1.2,
		healthMod = 1.25,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 45 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_veryhard",
		queenResistanceMult = 1.67 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_veryhard.health * 0.33),
			time = 30,
		},
	},
	[difficulties.epic] = {
		gracePeriod = 4 * Spring.GetModOptions().raptor_graceperiodmult * 60,
		queenTime = 30 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
		raptorSpawnRate = 30 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		burrowSpawnRate = 90 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		turretSpawnRate = 20 / Spring.GetModOptions().raptor_spawntimemult / economyScale,
		queenSpawnMult = 3,
		angerBonus = 0.35,
		maxXP = 3 * economyScale,
		spawnChance = 0.6,
		damageMod = 1.4,
		healthMod = 1.5,
		maxBurrows = 1000,
		minRaptors = 5 * economyScale,
		maxRaptors = 50 * economyScale,
		raptorPerPlayerMultiplier = 0.25,
		queenName = "raptor_queen_epic",
		queenResistanceMult = 2 * economyScale,
		queenStagger = {
			health = math.ceil(UnitDefNames.raptor_queen_epic.health * 0.33),
			time = 30,
		},
	},

	-- [difficulties.survival] = {
	-- 	gracePeriod       = 8 * Spring.GetModOptions().raptor_graceperiodmult * 60,
	-- 	queenTime      	  = 50 * Spring.GetModOptions().raptor_queentimemult * 60, -- time at which the queen appears, seconds
	-- 	raptorSpawnRate  = 120,
	-- 	burrowSpawnRate   = 480,
	-- 	turretSpawnRate   = 240,
	-- 	queenSpawnMult    = 1,
	-- 	angerBonus        = 1,
	-- 	maxXP			  = 0.5,
	-- 	spawnChance       = 0.1,
	-- 	damageMod         = 0.4,
	-- 	maxBurrows        = 1000,
	-- 	minRaptors		  = 5,
	-- 	maxRaptors		  = 25,
	-- 	raptorPerPlayerMultiplier = 0.25,
	-- 	queenName         = 'raptor_queen_veryeasy',
	-- 	queenResistanceMult   = 0.5,
	-- },
}

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

local squadSpawnOptionsTable = {
	basic = {},
	special = {},
	basicAir = {},
	specialAir = {},
	healer = {}, -- Healers/Medics
}

local function addNewSquad(squadParams) -- params: {type = "basic", minAnger = 0, maxAnger = 100, units = {"1 raptor_land_swarmer_basic_t2_v1"}, weight = 1}
	if squadParams then -- Just in case
		if not squadParams.units then
			return
		end
		if not squadParams.minAnger then
			squadParams.minAnger = 0
		end
		if not squadParams.maxAnger then
			squadParams.maxAnger = squadParams.minAnger + 100
		end -- Eliminate squads 100% after they're introduced by default, can be overwritten
		if squadParams.maxAnger >= 1000 then
			squadParams.maxAnger = 1000
		end -- basically infinite, anger caps at 999
		if not squadParams.weight then
			squadParams.weight = 1
		end

		for _ = 1, squadParams.weight do
			table.insert(squadSpawnOptionsTable[squadParams.type], {
				minAnger = squadParams.minAnger,
				maxAnger = squadParams.maxAnger,
				units = squadParams.units,
				weight = squadParams.weight,
			})
		end
	end
end

-- addNewSquad({type = "basic", minAnger = 0, units = {"1 raptor_land_swarmer_basic_t2_v1"}}) -- Minimum
-- addNewSquad({type = "basic", minAnger = 0, units = {"1 raptor_land_swarmer_basic_t2_v1"}, weight = 1, maxAnger = 100}) -- Full

-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- MiniBoss Squads ----------------------------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

local miniBosses = { -- Units that spawn alongside queen
	"raptor_matriarch_electric", -- Electric Miniqueen
	"raptor_matriarch_acid", -- Acid Miniqueen
	"raptor_matriarch_healer", -- Healer Miniqueen
	"raptor_matriarch_basic", -- Basic Miniqueen
	"raptor_matriarch_fire", -- Pyro Miniqueen
	"raptor_matriarch_spectre", -- Spectre Miniqueen
}

local raptorMinions = { -- Units spawning other units
	raptor_matriarch_electric = {
		"raptor_land_swarmer_emp_t2_v1",
		"raptor_land_assault_emp_t2_v1",
		--"raptor_allterrain_arty_emp_t2_v1",
		"raptor_allterrain_swarmer_emp_t2_v1",
		"raptor_allterrain_assault_emp_t2_v1",
	},
	raptor_matriarch_acid = {
		"raptor_land_swarmer_acids_t2_v1",
		"raptor_land_assault_acid_t2_v1",
		--"raptor_allterrain_arty_acid_t2_v1",
		"raptor_allterrain_swarmer_acid_t2_v1",
		"raptor_allterrain_assault_acid_t2_v1",
	},
	raptor_matriarch_healer = {
		"raptor_land_swarmer_heal_t1_v1",
		"raptor_land_swarmer_heal_t2_v1",
		"raptor_land_swarmer_heal_t3_v1",
		"raptor_land_swarmer_heal_t4_v1",
		--"raptorh1b",
	},
	raptor_matriarch_basic = {
		"raptor_land_swarmer_basic_t2_v1",
		"raptor_land_swarmer_basic_t3_v1",
		"raptor_land_swarmer_basic_t4_v1",
		"raptor_land_swarmer_basic_t4_v2",
		"raptor_allterrain_swarmer_basic_t4_v1",
	},
	raptor_matriarch_fire = {
		"raptor_land_swarmer_fire_t2_v1",
		"raptor_land_swarmer_fire_t4_v1",
		"raptor_allterrain_swarmer_fire_t2_v1",
	},
	raptor_matriarch_spectre = {
		"raptor_land_spiker_spectre_t4_v1",
		"raptor_land_swarmer_spectre_t3_v1",
		"raptor_land_swarmer_spectre_t4_v1",
		"raptor_land_assault_spectre_t2_v1",
		"raptor_land_assault_spectre_t4_v1",
	},
	raptor_land_swarmer_brood_t4_v1 = {
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
	},
	raptor_land_swarmer_brood_t3_v1 = {
		"raptor_land_swarmer_brood_t2_v1",
	},
	raptor_allterrain_arty_brood_t4_v1 = {
		"raptor_land_swarmer_brood_t2_v1",
	},
	raptor_queen_veryeasy = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_land_swarmer_heal_t1_v1",
	},
	raptor_queen_easy = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_allterrain_arty_brood_t2_v1",
		"raptor_land_swarmer_heal_t1_v1",
		"raptor_land_swarmer_heal_t2_v1",
	},
	raptor_queen_normal = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_allterrain_arty_brood_t2_v1",
		"raptor_land_swarmer_heal_t2_v1",
		"raptor_land_swarmer_heal_t3_v1",
	},
	raptor_queen_hard = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_allterrain_arty_brood_t2_v1",
		"raptor_land_swarmer_heal_t2_v1",
		"raptor_land_swarmer_heal_t3_v1",
	},
	raptor_queen_veryhard = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_allterrain_arty_brood_t2_v1",
		"raptor_land_swarmer_heal_t3_v1",
		"raptor_land_swarmer_heal_t4_v1",
	},
	raptor_queen_epic = {
		"raptor_land_swarmer_brood_t4_v1",
		"raptor_land_swarmer_brood_t3_v1",
		"raptor_land_swarmer_brood_t2_v1",
		"raptor_allterrain_arty_brood_t2_v1",
		"raptor_land_swarmer_heal_t3_v1",
		"raptor_land_swarmer_heal_t4_v1",
	},
}

-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Squads -------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

-----------
-- Basic --
-----------

-- Basic Swarmer

addNewSquad({
	type = "basic",
	minAnger = 0,
	maxAnger = 30,
	weight = 10,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t1_v1" } },
})
addNewSquad({
	type = "basic",
	minAnger = 10,
	maxAnger = 40,
	units = { { count = 8, unit = "raptor_land_swarmer_basic_t1_v1" } },
})
addNewSquad({
	type = "basic",
	minAnger = 20,
	maxAnger = 50,
	units = { { count = 16, unit = "raptor_land_swarmer_basic_t1_v1" } },
})
addNewSquad({
	type = "basic",
	minAnger = 30,
	maxAnger = 60,
	units = { { count = 32, unit = "raptor_land_swarmer_basic_t1_v1" } },
})

addNewSquad({
	type = "basic",
	minAnger = 5,
	maxAnger = 50,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t2_v1" } },
})
addNewSquad({
	type = "basic",
	minAnger = 5,
	maxAnger = 50,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t2_v2" } },
})
addNewSquad({
	type = "basic",
	minAnger = 5,
	maxAnger = 50,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t2_v3" } },
})
addNewSquad({
	type = "basic",
	minAnger = 5,
	maxAnger = 50,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t2_v4" } },
})

addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t2_v3" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v4" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v4" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t2_v3" },
	},
})

-- Better Swarmer

addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t3_v1" } },
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t3_v2" } },
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t3_v3" } },
})

addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t3_v2" } },
})
addNewSquad({
	type = "basic",
	minAnger = 25,
	maxAnger = 70,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t3_v3" } },
})

addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 45,
	maxAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 125,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})

-- Apex Swarmer

addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 1000,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t4_v2" } },
})
addNewSquad({
	type = "basic",
	minAnger = 65,
	maxAnger = 1000,
	units = { { count = 4, unit = "raptor_land_swarmer_basic_t4_v1" } },
})

addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v2" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v1" },
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v2" },
	},
})

addNewSquad({
	type = "basic",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v2" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v1" },
	},
})
addNewSquad({
	type = "basic",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v1" },
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v2" },
	},
})

-------------------------------------------------
-- Special --------------------------------------
-------------------------------------------------

--Swarmers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 15,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t2_v1" } },
})
addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 15,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t2_v2" } },
})
addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 15,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t2_v3" } },
})
addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 15,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t2_v4" } },
})

addNewSquad({
	type = "special",
	minAnger = 10,
	maxAnger = 25,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t3_v1" } },
})
addNewSquad({
	type = "special",
	minAnger = 10,
	maxAnger = 25,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t3_v2" } },
})
addNewSquad({
	type = "special",
	minAnger = 10,
	maxAnger = 25,
	units = { { count = 1, unit = "raptor_land_swarmer_basic_t3_v3" } },
})

addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 40,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 40,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v2" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 40,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t3_v3" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_spectre_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 5, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 3, unit = "raptor_land_swarmer_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 3, unit = "raptor_land_swarmer_acids_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_acids_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 3, unit = "raptor_land_swarmer_emp_t2_v1" },
		{ count = 3, unit = "raptor_land_swarmer_acids_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_emp_t2_v1" },
		{ count = 10, unit = "raptor_land_swarmer_acids_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_basic_t3_v1" },
		{ count = 10, unit = "raptor_land_swarmer_spectre_t3_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_basic_t3_v2" },
		{ count = 10, unit = "raptor_land_swarmer_spectre_t3_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_basic_t3_v3" },
		{ count = 10, unit = "raptor_land_swarmer_spectre_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v2" },
		{ count = 4, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 70,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v1" },
		{ count = 4, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 85,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v2" },
		{ count = 4, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 85,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_basic_t4_v1" },
		{ count = 4, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v2" },
		{ count = 8, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_basic_t4_v1" },
		{ count = 8, unit = "raptor_land_swarmer_spectre_t4_v1" },
	},
})

--All Terrain Swarmers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 60,
	weight = 2,
	units = {
		{ count = 5, unit = "raptor_allterrain_swarmer_basic_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	weight = 2,
	minAnger = 50,
	maxAnger = 90,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	weight = 2,
	minAnger = 80,
	maxAnger = 1000,
	units = {
		{ count = 15, unit = "raptor_allterrain_swarmer_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	maxAnger = 90,
	weight = 2,
	units = {
		{ count = 5, unit = "raptor_allterrain_swarmer_basic_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	maxAnger = 1000,
	weight = 2,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_basic_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	weight = 2,
	minAnger = 80,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_allterrain_swarmer_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	maxAnger = 1000,
	units = {
		{ count = 20, unit = "raptor_allterrain_swarmer_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	maxAnger = 1000,
	units = {
		{ count = 20, unit = "raptor_allterrain_swarmer_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 5, unit = "raptor_allterrain_swarmer_emp_t2_v1" },
		{ count = 5, unit = "raptor_allterrain_swarmer_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	maxAnger = 1000,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_emp_t2_v1" },
		{ count = 10, unit = "raptor_allterrain_swarmer_acid_t2_v1" },
	},
})

--Brawlers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 35,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 35,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t2_v2" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 35,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t2_v3" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 35,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 35,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v2" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 35,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v3" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 65,
	units = {
		{ count = 2, unit = "raptor_land_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 65,
	units = {
		{ count = 2, unit = "raptor_land_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 75,
	units = {
		{ count = 2, unit = "raptor_land_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 75,
	units = {
		{ count = 2, unit = "raptor_land_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_land_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 85,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_land_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_allterrain_assault_basic_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_allterrain_assault_basic_t2_v2" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_allterrain_assault_basic_t2_v3" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 2, unit = "raptor_allterrain_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 2, unit = "raptor_allterrain_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 2, unit = "raptor_allterrain_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 2, unit = "raptor_allterrain_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_allterrain_assault_basic_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_allterrain_assault_basic_t4_v2" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 3, unit = "raptor_land_assault_spectre_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 4, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 4, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 10, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 3, unit = "raptor_land_assault_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_land_assault_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 3, unit = "raptor_land_assault_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_land_assault_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 3, unit = "raptor_allterrain_assault_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_allterrain_assault_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 3, unit = "raptor_allterrain_assault_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_allterrain_assault_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v1" },
		{ count = 3, unit = "raptor_land_assault_spectre_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v2" },
		{ count = 3, unit = "raptor_land_assault_spectre_t2_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 2,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t2_v3" },
		{ count = 3, unit = "raptor_land_assault_spectre_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t4_v1" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t4_v2" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t4_v1" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_land_assault_basic_t4_v2" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t4_v1" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})
addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_land_assault_basic_t4_v2" },
		{ count = 2, unit = "raptor_land_assault_spectre_t4_v1" },
	},
})

--Spikers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 10,
	maxAnger = 30,
	units = {
		{ count = 1, unit = "raptor_land_spiker_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 30,
	weight = 3,
	units = {
		{ count = 5, unit = "raptor_land_spiker_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	weight = 2,
	units = {
		{ count = 10, unit = "raptor_land_spiker_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	weight = 2,
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 10, unit = "raptor_land_spiker_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 10, unit = "raptor_land_spiker_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 10, unit = "raptor_land_spiker_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 5, unit = "raptor_land_spiker_basic_t4_v1" },
		{ count = 5, unit = "raptor_land_spiker_spectre_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 5, unit = "raptor_land_spiker_basic_t4_v1" },
		{ count = 5, unit = "raptor_land_spiker_spectre_t4_v1" },
	},
})

--Kamikaze------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 15, unit = "raptor_land_kamikaze_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 25, unit = "raptor_land_kamikaze_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 25, unit = "raptor_land_kamikaze_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 30,
	units = {
		{ count = 15, unit = "raptor_land_kamikaze_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 25, unit = "raptor_land_kamikaze_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 25, unit = "raptor_land_kamikaze_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 10, unit = "raptor_land_kamikaze_basic_t2_v1" },
		{ count = 10, unit = "raptor_land_kamikaze_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 20, unit = "raptor_land_kamikaze_basic_t4_v1" },
		{ count = 20, unit = "raptor_land_kamikaze_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 20, unit = "raptor_land_kamikaze_basic_t4_v1" },
		{ count = 20, unit = "raptor_land_kamikaze_emp_t4_v1" },
	},
})

--Flamers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 0,
	maxAnger = 20,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_fire_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 5, unit = "raptor_land_swarmer_fire_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 30,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_fire_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 10, unit = "raptor_allterrain_swarmer_fire_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_fire_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 10, unit = "raptor_land_swarmer_fire_t4_v1" },
	},
})

--Artillery------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 50,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	weight = 3,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	weight = 3,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	weight = 3,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	weight = 3,
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_basic_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 2, unit = "raptor_allterrain_arty_basic_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 50,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_acid_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_acid_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_acid_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_acid_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 2, unit = "raptor_allterrain_arty_acid_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	maxAnger = 50,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_emp_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_allterrain_arty_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 2, unit = "raptor_allterrain_arty_emp_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 50,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_allterrain_arty_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 70,
	units = { { count = 1, unit = "raptor_allterrain_arty_brood_t4_v1" } },
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = { { count = 1, unit = "raptor_allterrain_arty_brood_t4_v1" } },
})

addNewSquad({
	type = "special",
	minAnger = 90,
	units = { { count = 1, unit = "raptor_allterrain_arty_brood_t4_v1" } },
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 2, unit = "raptor_allterrain_arty_brood_t4_v1" },
	},
})

--Brood------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 16, unit = "raptor_land_swarmer_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 32, unit = "raptor_land_swarmer_brood_t2_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 20,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_brood_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_brood_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_brood_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_brood_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 16, unit = "raptor_land_swarmer_brood_t3_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 40,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_brood_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 60,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_brood_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 80,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_brood_t4_v1" },
	},
})

addNewSquad({
	type = "special",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_brood_t4_v1" },
	},
})

--Matriarchs------------------------------------------------------------------------------------------------------

for j = 1, #miniBosses do
	addNewSquad({
		type = "special",
		minAnger = 70,
		units = {
			{ count = 1, unit = miniBosses[j] },
		},
		maxAnger = 1000,
	})
	addNewSquad({
		type = "special",
		minAnger = 85,
		units = {
			{ count = 1, unit = miniBosses[j] },
		},
		maxAnger = 1000,
	})
	addNewSquad({
		type = "special",
		minAnger = 100,
		units = {
			{ count = 1, unit = miniBosses[j] },
		},
		maxAnger = 1000,
	})
end

---------------------------------------------
-- Air --------------------------------------
---------------------------------------------

local airStartAnger = 0 -- needed for air waves to work correctly.
if Spring.GetModOptions().unit_restrictions_noair then
	airStartAnger = 10000
end
--Scouts------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "basicAir",
	weight = 10,
	minAnger = 0,
	maxAnger = 20,
	units = {
		{ count = 3, unit = "raptor_air_scout_basic_t2_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 20,
	maxAnger = 40,
	units = {
		{ count = 1, unit = "raptor_air_scout_basic_t2_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 33,
	maxAnger = 80,
	units = {
		{ count = 1, unit = "raptor_air_scout_basic_t3_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 66,
	maxAnger = 1000,
	units = {
		{ count = 1, unit = "raptor_air_scout_basic_t4_v1" },
	},
})

--Fighters------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "basicAir",
	minAnger = 0,
	maxAnger = 20,
	units = {
		{ count = 1, unit = "raptor_air_fighter_basic_t1_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 20,
	maxAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t1_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 40,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 40,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v2" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 40,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v3" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 40,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v4" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v2" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v3" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_fighter_basic_t2_v4" },
	},
})

addNewSquad({
	type = "basicAir",
	weight = 2,
	minAnger = 80,
	units = {
		{ count = 6, unit = "raptor_air_fighter_basic_t4_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	weight = 2,
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_air_fighter_basic_t4_v1" },
	},
})

--Bombers------------------------------------------------------------------------------------------------------

addNewSquad({
	type = "basicAir",
	minAnger = 0,
	maxAnger = 20,
	units = {
		{ count = 1, unit = "raptor_air_bomber_basic_t1_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 20,
	maxAnger = 60,
	units = {
		{ count = 4, unit = "raptor_air_bomber_basic_t1_v1" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 40,
	weight = 2,
	units = {
		{ count = 4, unit = "raptor_air_bomber_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 40,
	weight = 2,
	units = {
		{ count = 4, unit = "raptor_air_bomber_basic_t2_v2" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 60,
	weight = 2,
	units = {
		{ count = 4, unit = "raptor_air_bomber_basic_t2_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 60,
	weight = 2,
	units = {
		{ count = 4, unit = "raptor_air_bomber_basic_t2_v2" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 80,
	units = {
		{ count = 2, unit = "raptor_air_bomber_basic_t4_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 80,
	units = {
		{ count = 2, unit = "raptor_air_bomber_basic_t4_v2" },
	},
})

addNewSquad({
	type = "basicAir",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_air_bomber_basic_t4_v1" },
	},
})
addNewSquad({
	type = "basicAir",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 3, unit = "raptor_air_bomber_basic_t4_v2" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 50,
	units = {
		{ count = 1, unit = "raptor_air_bomber_emp_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 60,
	units = {
		{ count = 2, unit = "raptor_air_bomber_emp_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 70,
	units = {
		{ count = 4, unit = "raptor_air_bomber_emp_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 80,
	units = {
		{ count = 6, unit = "raptor_air_bomber_emp_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 90,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_air_bomber_emp_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 50,
	units = {
		{ count = 1, unit = "raptor_air_bomber_acid_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 70,
	units = {
		{ count = 4, unit = "raptor_air_bomber_acid_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 90,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_air_bomber_acid_t2_v1" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 50,
	units = {
		{ count = 1, unit = "raptor_air_bomber_brood_t4_v4" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 70,
	units = {
		{ count = 1, unit = "raptor_air_bomber_brood_t4_v3" },
	},
})
addNewSquad({
	type = "specialAir",
	minAnger = 70,
	units = {
		{ count = 2, unit = "raptor_air_bomber_brood_t4_v4" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 90,
	units = {
		{ count = 1, unit = "raptor_air_bomber_brood_t4_v2" },
	},
})
addNewSquad({
	type = "specialAir",
	minAnger = 90,
	units = {
		{ count = 2, unit = "raptor_air_bomber_brood_t4_v3" },
	},
})
addNewSquad({
	type = "specialAir",
	minAnger = 90,
	units = {
		{ count = 4, unit = "raptor_air_bomber_brood_t4_v4" },
	},
})

addNewSquad({
	type = "specialAir",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_air_bomber_brood_t4_v4" },
	},
})
addNewSquad({
	type = "specialAir",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_air_bomber_brood_t4_v3" },
	},
})
addNewSquad({
	type = "specialAir",
	minAnger = 100,
	maxAnger = 1000,
	units = {
		{ count = 4, unit = "raptor_air_bomber_brood_t4_v2" },
	},
})

--Kamikaze------------------------------------------------------------------------------------------------------

-- addNewSquad({ type = "specialAir", minAnger = 70, units = { "10 raptor_air_kamikaze_basic_t2_v1" } })

-- addNewSquad({ type = "specialAir", minAnger = 90, units = { "10 raptor_air_kamikaze_basic_t2_v1" } })

-- addNewSquad({ type = "specialAir", minAnger = 100, units = { "10 raptor_air_kamikaze_basic_t2_v1" }, maxAnger = 1000 })

------------------------------------------------
-- Healer --------------------------------------
------------------------------------------------

addNewSquad({
	type = "healer",
	minAnger = 0,
	maxAnger = 35,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_heal_t1_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 25,
	maxAnger = 60,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_heal_t1_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 25,
	maxAnger = 60,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_heal_t2_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 50,
	maxAnger = 85,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_heal_t1_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 50,
	maxAnger = 85,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_heal_t2_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 50,
	maxAnger = 85,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_heal_t3_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 75,
	maxAnger = 100,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_heal_t1_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 75,
	maxAnger = 200,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_heal_t2_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 75,
	maxAnger = 300,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_heal_t3_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 75,
	maxAnger = 400,
	units = {
		{ count = 1, unit = "raptor_land_swarmer_heal_t4_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 100,
	maxAnger = 300,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_heal_t2_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 100,
	maxAnger = 400,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_heal_t3_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 100,
	maxAnger = 500,
	units = {
		{ count = 2, unit = "raptor_land_swarmer_heal_t4_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 125,
	maxAnger = 500,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_heal_t3_v1" },
	},
})
addNewSquad({
	type = "healer",
	minAnger = 125,
	maxAnger = 600,
	units = {
		{ count = 4, unit = "raptor_land_swarmer_heal_t4_v1" },
	},
})

addNewSquad({
	type = "healer",
	minAnger = 150,
	maxAnger = 1000,
	units = {
		{ count = 8, unit = "raptor_land_swarmer_heal_t4_v1" },
	},
})

--[[
	Custom Squads Support 
	This down here is meant for TweakDefs modders to allow them to add their custom modified Raptor units to the spawn rosters easily'ish.	

	Documentation WiP	

	Available CustomParameters:

	raptorcustomsquad - bool - allow this unit to be processed by this whole thing
	raptorsquadunitsamount - number, integrer - maximum amount of these units that can spawn in a squad
	raptorsquadminanger - number, integrer - minimum evolution percentage this unit can spawn at
	raptorsquadmaxanger - number, integrer - maximum evolution percentage this unit can spawn at
	raptorsquadweight - number, integrer - how often will this unit be picked relative to other options. higher number = more often.
	raptorsquadrarity - string - either "basic" or "special", defaults to special. Basic squads are your spammable cannon fodder while specials are more specialised elemental units.
	raptorsquadbehavior - string - explained below
	raptorsquadbehaviordistance - number, integrer - Distance at which the behaviors operate. Usually means the fleeing distance, except berserks and kamikazes, where it defines reaction range.
	raptorsquadbehaviorchance - number, float between 0 and 1 - How sensitive the unit is to the behavior triggers.
	raptorsquadforceair - bool - Enforce this squad to be spawned through aircraft spawn pools, even if it's not an aircraft
	raptorsquadforcesurface - bool - Enforce this squad to be spawned through surface (land or sea) spawn pools, even if it's an aircraft

	Behavior Classes:

	"raider" - This is the default, that doesn't get any behaviors. You can specify it but it won't do anything.
	"berserk" - Run towards target after getting hit by enemy or after hitting the target
	"skirmisher" - Keep distance from the target
	"healer" - Getting long max lifetime and always use Fight command. These units spawn as healers from burrows and queen
	"artillery" - Long lifetime and no regrouping, always uses Fight command to keep distance, friendly fire enabled (assuming nothing else in the game stops it)
	"kamikaze" - Long lifetime and no regrouping, always uses Move command to rush into the enemy
]]

for name, unitDef in pairs(UnitDefNames) do
	if unitDef.customParams then
		--Spring.Echo(name, unitDef.customParams)
		if unitDef.customParams.raptorcustomsquad and unitDef.customParams.raptorcustomsquad == "1" then
			local customSquadTable = {}
			customSquadTable.units = {
				{
					count = tonumber(unitDef.customParams.raptorsquadunitsamount) or 1,
					unit = name,
				},
			}
			customSquadTable.minAnger = tonumber(unitDef.customParams.raptorsquadminanger) or 0
			customSquadTable.maxAnger = tonumber(unitDef.customParams.raptorsquadmaxanger) or 999
			customSquadTable.weight = tonumber(unitDef.customParams.raptorsquadweight) or 1

			if unitDef.customParams.raptorsquadbehavior then
				if
					unitDef.customParams.raptorsquadbehavior == "berserk" and not raptorBehaviours.BERSERK[unitDef.id]
				then
					raptorBehaviours.BERSERK[unitDef.id] = {
						chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 0.1,
						distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 2000,
					}
				end

				if unitDef.customParams.raptorsquadbehavior == "skirmisher" then
					if not raptorBehaviours.SKIRMISH[unitDef.id] then
						raptorBehaviours.SKIRMISH[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 0.5,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
					if not raptorBehaviours.COWARD[unitDef.id] then
						raptorBehaviours.COWARD[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 0.5,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
				end

				if unitDef.customParams.raptorsquadbehavior == "healer" then
					if not raptorBehaviours.COWARD[unitDef.id] then
						raptorBehaviours.COWARD[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 1,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
					if not raptorBehaviours.HEALER[unitDef.id] then
						raptorBehaviours.HEALER[unitDef.id] = true
					end
					customSquadTable.type = "healer"
				end

				if unitDef.customParams.raptorsquadbehavior == "artillery" then
					if not raptorBehaviours.SKIRMISH[unitDef.id] then
						raptorBehaviours.SKIRMISH[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 0.5,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
					if not raptorBehaviours.COWARD[unitDef.id] then
						raptorBehaviours.COWARD[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 0.5,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
					if not raptorBehaviours.ARTILLERY[unitDef.id] then
						raptorBehaviours.ARTILLERY[unitDef.id] = true
					end
				end

				if unitDef.customParams.raptorsquadbehavior == "kamikaze" then
					if not raptorBehaviours.BERSERK[unitDef.id] then
						raptorBehaviours.BERSERK[unitDef.id] = {
							chance = tonumber(unitDef.customParams.raptorsquadbehaviorchance) or 1,
							distance = tonumber(unitDef.customParams.raptorsquadbehaviordistance) or 500,
						}
					end
					if not raptorBehaviours.KAMIKAZE[unitDef.id] then
						raptorBehaviours.KAMIKAZE[unitDef.id] = true
					end
				end
			end

			if not customSquadTable.type then
				if unitDef.customParams.raptorsquadrarity and unitDef.customParams.raptorsquadrarity == "basic" then
					if
						(unitDef.canFly or unitDef.customParams.raptorsquadforceair)
						and not unitDef.customParams.raptorsquadforcesurface
					then
						customSquadTable.type = "basicAir"
					else
						customSquadTable.type = "basic"
					end
				else
					if
						(unitDef.canFly or unitDef.customParams.raptorsquadforceair)
						and not unitDef.customParams.raptorsquadforcesurface
					then
						customSquadTable.type = "specialAir"
					else
						customSquadTable.type = "special"
					end
				end
			end
			addNewSquad(customSquadTable)
		end
	end
end

-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Settings -- Adjust these
local useEggs = true -- Drop eggs (requires egg features from Beyond All Reason)
local useWaveMsg = true -- Show dropdown message whenever new wave is spawning
local spawnSquare = 90 -- size of the raptor spawn square centered on the burrow
local spawnSquareIncrement = 2 -- square size increase for each unit spawned
local burrowSize = 144
local bossFightWaveSizeScale = 10 -- Percentage
local defaultRaptorFirestate = 3 -- 0 - Hold Fire | 1 - Return Fire | 2 - Fire at Will | 3 - Fire at everything
-- How much of a dead player team is taken out of the team count:
-- 0 = it still counts in full (the others pick up the slack), 1 = it no longer counts
local teamDeathScaling = {
	waves = 0, -- wave size, minimum and maximum units, burrow limit
	limits = 1, -- turret limits, minimum burrows during grace
}
-- A hive that players destroy raises the aggression by angerBonus of the difficulty, any other building by this part of it
local buildingAngerShare = 0.1
local roundsAggression = false -- queen anger is rounded up: true with what aggression added to it, false before that is added

-- The units that spawn squads. The first one that tech anger allows and that passes its roll is placed.
-- chance: spawnChance of the difficulty when left out. minAnger and maxAnger are exclusive.
local burrowUnitsList = {
	raptor_hive = { minAnger = 0, maxAnger = 1000, chance = 1 },
}

-- Where hives are placed, by the mod option raptor_raptorstart, and turrets.
-- The steps are done in order, each with that many random places, until one is flat, without units and as the step asks.
-- area: "scum" and "spawnbox" can be anywhere on them, "startbox" is the start box that the host gave the raptors.
-- "spawnbox" is that box too, larger as burrowRules says. It is the whole map when the host chose "avoid", but not when
-- "avoid" is used because the players do not choose their places in game.
-- hideFrom: sensors of the players that must not see the place.
-- ownLos: true when the raptors must see the place, false when they must not.
local anySensor = { "los", "air", "radar" }
local placement = {
	initialbox = {
		{ area = "scum", tries = 100 },
		{ area = "startbox", tries = 100 },
		{ area = "spawnbox", tries = 100, hideFrom = anySensor, ownLos = true },
	},
	alwaysbox = {
		{ area = "startbox", tries = 100 },
		{ area = "spawnbox", tries = 100, hideFrom = anySensor, ownLos = true },
	},
	avoid = {
		{ area = "spawnbox", tries = 100, hideFrom = anySensor },
		{ area = "spawnbox", tries = 100, hideFrom = { "los", "air" } },
		{ area = "spawnbox", tries = 100, hideFrom = { "los" } },
	},
	turret = {
		{ area = "scum", tries = 55 },
	},
}
placement.initialbox_post = placement.initialbox -- what "initialbox" turns into after the grace period

local burrowRules = {
	-- By raptor_raptorstart: the spawnbox grows with tech anger, as if that was so many points higher. Without a number it does not.
	spawnBoxLead = { initialbox_post = 0 },
	neverOnScum = { avoid = true }, -- by raptor_raptorstart: true keeps hives off the scum all game, else they do so for most of the grace period
	avoidsShores = false, -- true: a place that is partly land and partly sea, or in deadly water, is not taken
	wholeMapDelay = 60, -- seconds without a place for the first hive in the start box, then they come anywhere on the map as with "avoid"
}

local bossRules = {
	isBurrow = false, -- true: squads come from a queen as from a hive, and she counts as one
	staggerDivisor = "count", -- the damage that staggers is divided by the number of queens, or by the square "root" of it
	extraPerLoop = 0, -- more queens each time an endless game starts over
	earlySpawnDelay = 0, -- seconds after the grace period, from then on a queen also comes when one hive or none is left
	minionBursts = 2, -- how many times she calls minions at once, multiplied by queenSpawnMult of the difficulty
	escorts = miniBosses, -- each hive sends one of these with the first queen, by spawnChance of the difficulty
}

local friendlyFire = false -- true: all raptors can hurt each other, false: only those in ALLOWFRIENDLYFIRE hurt others
local berserkSpread = 128 -- a BERSERK raptor goes to a place this near to its enemy, along x and z

-- The first type from the top that is off cooldown and passes a roll against spawnChance of the difficulty is the wave:
-- the order matters, a lower row comes less often. When none passes, or a row leaves a field out, defaultWave counts.
-- minAnger is exclusive: tech anger has to be above it.
-- firstCooldown and cooldown count waves, until the type can come for the first time and until it can come again.
-- A smaller waveTimeMultiplier brings the next wave sooner, waveSizeMultiplier is for the number of units.
-- { low, high } is rolled for each wave, percentages and cooldowns in whole numbers, multipliers in tenths.
local waveTypes = {
	{
		name = "airWave",
		minAnger = airStartAnger,
		firstCooldown = { 5, 15 },
		cooldown = { 0, 10 },
		waveSpecialPercentage = { 5, 25 },
		waveAirPercentage = 75,
		waveSizeMultiplier = 2,
		waveTimeMultiplier = 2,
	},
	{
		name = "specialWave",
		firstCooldown = { 5, 15 },
		cooldown = { 0, 10 },
		waveSpecialPercentage = 50,
		waveAirPercentage = { 5, 33 },
		waveSizeMultiplier = 2,
		waveTimeMultiplier = 2,
	},
	{
		name = "basicWave",
		firstCooldown = { 5, 15 },
		cooldown = { 0, 10 },
		waveSpecialPercentage = 0,
		waveAirPercentage = 0,
		waveSizeMultiplier = 2,
		waveTimeMultiplier = 2,
	},
	{
		name = "smallWave",
		firstCooldown = { 5, 15 },
		cooldown = { 0, 10 },
		waveSizeMultiplier = 0.5,
		waveTimeMultiplier = 0.5,
	},
	{
		name = "largerWave",
		firstCooldown = { 10, 30 },
		cooldown = { 0, 25 },
		waveSpecialPercentage = { 5, 20 },
		waveAirPercentage = { 5, 20 },
		waveSizeMultiplier = 1.5,
		waveTimeMultiplier = 1.5,
	},
	{
		name = "hugeWave",
		firstCooldown = { 15, 50 },
		cooldown = { 0, 50 },
		waveSpecialPercentage = { 5, 15 },
		waveAirPercentage = { 5, 15 },
		waveSizeMultiplier = 3,
		waveTimeMultiplier = 2,
	},
	{
		name = "epicWave",
		firstCooldown = { 20, 75 },
		cooldown = { 0, 100 },
		waveSpecialPercentage = { 5, 10 },
		waveAirPercentage = { 5, 10 },
		waveSizeMultiplier = 5,
		waveTimeMultiplier = 2.5,
	},
}

local waveRules = {
	baseCooldown = { 0, 2 }, -- waves until any type can come again
	healerChance = 1, -- of each burrow that sends squads to add healers, once per wave
	defaultWave = {
		waveSpecialPercentage = { 5, 25 },
		waveAirPercentage = { 5, 33 },
		waveSizeMultiplier = { 0.5, 2 },
		waveTimeMultiplier = { 0.5, 2 },
	},
	-- true: turrets and squads between the waves go by the tech anger of the last wave, false: by that of now
	keepsWaveAnger = false,
}

-- What a squad does. A unit named by several rows has the role of the last one. units, regroup and finishesOrders can be
-- left out.
-- order: MOVE runs past enemies, FIGHT stops for them (squadOrders in luarules/pve/squads.lua).
-- target: "squad" goes where its squad goes, "random" to another place with every order.
-- life: waves until the squad is removed, longer when it is fighting then.
-- regroup: this share of the squads gathers whenever they got scattered.
-- finishesOrders: with a new target, the squad goes on with its orders until one of its units is idle.
local spawnTimeMult = Spring.GetModOptions().raptor_spawntimemult
local squadRoles = {
	{ name = "raid", order = "MOVE", target = "squad", life = math.ceil(10 * spawnTimeMult), regroup = 0.8 },
	{ name = "assault", order = "FIGHT", target = "squad", life = math.ceil(10 * spawnTimeMult), regroup = 0.8 },
	{
		name = "healer",
		units = raptorBehaviours.HEALER,
		order = "FIGHT",
		target = "squad",
		life = math.ceil(100 * spawnTimeMult),
	},
	{
		name = "artillery",
		units = raptorBehaviours.ARTILLERY,
		order = "FIGHT",
		target = "squad",
		life = math.ceil(100 * spawnTimeMult),
	},
	{
		name = "kamikaze",
		units = raptorBehaviours.KAMIKAZE,
		order = "MOVE",
		target = "random",
		life = math.ceil(100 * spawnTimeMult),
	},
	{ name = "aircraft", units = "canFly", order = "FIGHT", target = "random", life = math.ceil(100 * spawnTimeMult) },
}
local squadRoleOdds = { raid = 60, assault = 40 } -- squads of units that no row names
local loneRoleOdds = { assault = 100 } -- the same for units without a squad
local randomTargetSpread = 0 -- a unit with a random target goes to a place this near to it, along x and z

-- Squads go for buildings and commanders, never for walls: the more a unit adds to the economy, the more often.
local targetWeights = {}
for unitDefID, unitDef in ipairs(UnitDefs) do
	local params = unitDef.customParams
	local isWall = unitDef.modCategories.object or params.objectify
	if not isWall and (not unitDef.canMove or params.iscommander) then
		local ecoValue = 1 + (unitDef.energyMake or 0)
		if unitDef.energyUpkeep and unitDef.energyUpkeep < 0 then
			ecoValue = ecoValue - unitDef.energyUpkeep
		end
		ecoValue = ecoValue + (unitDef.windGenerator or 0) * 0.75
		ecoValue = ecoValue + (unitDef.tidalGenerator or 0) * 15
		if unitDef.extractsMetal and unitDef.extractsMetal > 0 then
			ecoValue = ecoValue + 200
		end
		if params.energyconv_capacity then
			ecoValue = ecoValue + tonumber(params.energyconv_capacity) / 2
		end
		if params.decoyfor == "armfus" then
			ecoValue = ecoValue + 1000
		end
		local techLevel = tonumber(params.techlevel) or 1
		if techLevel > 1 then
			ecoValue = ecoValue * techLevel * 2 -- makes T2 economy extra risky
		end
		if params.unitgroup == "antinuke" or params.unitgroup == "nuke" then
			ecoValue = 1000 -- makes staying at T1 to save on antinukes risky
		end
		targetWeights[unitDefID] = ecoValue
	end
end

local config =
	{ -- Don't touch this! ---------------------------------------------------------------------------------------------------------------------------------------------
		useEggs = useEggs,
		difficulty = difficulty,
		difficulties = difficulties,
		raptorEggs = table.copy(raptorEggs),
		raptorSpawnMultiplier = Spring.GetModOptions().raptor_spawncountmult,
		burrowSpawnType = Spring.GetModOptions().raptor_raptorstart,
		spawnSquare = spawnSquare,
		spawnSquareIncrement = spawnSquareIncrement,
		raptorTurrets = table.copy(raptorTurrets),
		raptorMinions = raptorMinions,
		raptorBehaviours = raptorBehaviours,
		difficultyParameters = optionValues,
		useWaveMsg = useWaveMsg,
		burrowSize = burrowSize,
		squadSpawnOptionsTable = squadSpawnOptionsTable,
		airStartAnger = airStartAnger,
		waveTypes = waveTypes,
		waveRules = waveRules,
		squadRoles = squadRoles,
		squadRoleOdds = squadRoleOdds,
		loneRoleOdds = loneRoleOdds,
		randomTargetSpread = randomTargetSpread,
		targetWeights = targetWeights,
		bossFightWaveSizeScale = bossFightWaveSizeScale,
		defaultRaptorFirestate = defaultRaptorFirestate,
		teamDeathScaling = teamDeathScaling,
		buildingAngerShare = buildingAngerShare,
		roundsAggression = roundsAggression,
		burrowUnitsList = burrowUnitsList,
		placement = placement,
		burrowRules = burrowRules,
		bossRules = bossRules,
		friendlyFire = friendlyFire,
		berserkSpread = berserkSpread,
		economyScale = economyScale,
	}

for key, value in pairs(optionValues[difficulty]) do
	config[key] = value
end

return config

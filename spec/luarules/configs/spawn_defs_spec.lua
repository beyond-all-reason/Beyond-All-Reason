-- raptor_spawn_defs.lua and scav_spawn_defs.lua, the settings of the two horde modes

local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local PveConfig = require("luarules/pve/config")

local ALL_UNITS = PveSpawner.realDefs()
-- what a game with ruins and no PvE team loads: scavenger units, but no raptors
local RUINS_UNITS = PveSpawner.realDefs({ ruins = "enabled", zombies = "disabled" })

local MODES = {
	raptor = {
		pools = { "basic", "basicAir", "healer", "special", "specialAir" },
		-- the numbers of a difficulty row, then the boss fields
		rowNumbers = {
			"gracePeriod",
			"queenTime",
			"raptorSpawnRate",
			"burrowSpawnRate",
			"turretSpawnRate",
			"queenSpawnMult",
			"angerBonus",
			"maxXP",
			"spawnChance",
			"damageMod",
			"healthMod",
			"maxBurrows",
			"minRaptors",
			"maxRaptors",
			"raptorPerPlayerMultiplier",
			"queenResistanceMult",
		},
		bossName = "queenName",
		bossStagger = "queenStagger",
		bossTime = "queenTime",
		bossTimeOption = "raptor_queentimemult",
		spawnRate = "raptorSpawnRate",
		spawnMultiplier = "raptorSpawnMultiplier",
		startOption = "raptor_raptorstart",
		behaviours = "raptorBehaviours",
		behaviourFlags = { "HEALER", "ARTILLERY", "KAMIKAZE", "ALLOWFRIENDLYFIRE" },
		turrets = "raptorTurrets",
		turretAnger = { "minQueenAnger", "maxQueenAnger" },
		-- what the gadget reads outside the difficulty rows and no other test looks at
		settings = {
			"bossFightWaveSizeScale",
			"defaultRaptorFirestate",
			"difficulties",
			"raptorEggs",
			"useEggs",
		},
	},
	scav = {
		pools = {
			"basicAirLand",
			"basicAirSea",
			"basicLand",
			"basicSea",
			"commanders",
			"decoyCommanders",
			"healerLand",
			"healerSea",
			"specialAirLand",
			"specialAirSea",
			"specialLand",
			"specialSea",
		},
		rowNumbers = {
			"gracePeriod",
			"bossTime",
			"scavSpawnRate",
			"burrowSpawnRate",
			"turretSpawnRate",
			"bossSpawnMult",
			"angerBonus",
			"maxXP",
			"spawnChance",
			"damageMod",
			"healthMod",
			"maxBurrows",
			"minScavs",
			"maxScavs",
			"scavPerPlayerMultiplier",
			"bossResistanceMult",
		},
		bossName = "bossName",
		bossStagger = "bossStagger",
		bossTime = "bossTime",
		bossTimeOption = "scav_bosstimemult",
		spawnRate = "scavSpawnRate",
		spawnMultiplier = "scavSpawnMultiplier",
		startOption = "scav_scavstart",
		behaviours = "scavBehaviours",
		behaviourFlags = { "HEALER", "ARTILLERY", "KAMIKAZE", "ALWAYSMOVE", "ALWAYSFIGHT", "ALLOWFRIENDLYFIRE" },
		turrets = "scavTurrets",
		turretAnger = { "minBossAnger", "maxBossAnger" },
		settings = { "bossFightWaveSizeScale", "defaultScavFirestate", "difficulties" },
	},
}

local COMMANDER_POOLS = { commanders = true, decoyCommanders = true }

local function assertIsUnit(name)
	assert.is_table(ALL_UNITS.byName[name], "no unit named " .. tostring(name))
end

local function forEachSquadUnit(config, visit)
	for pool, squads in pairs(config.squadSpawnOptionsTable) do
		for key, squad in pairs(squads) do
			for _, entry in ipairs(squad.units or { { unit = key } }) do -- commanders are keyed by name
				visit(entry.unit, pool)
			end
		end
	end
end

for _, mode in ipairs({ "raptor", "scav" }) do
	local expected = MODES[mode]
	local function load(modOptions)
		return PveSpawner.loadConfig(mode, ALL_UNITS, modOptions)
	end

	describe(mode .. " spawn defs", function()
		it("load on every difficulty, with the row of that difficulty on top", function()
			local choices = PveSpawner.choices(mode .. "_difficulty")
			for rank, difficulty in ipairs(choices) do
				local config = load({ [mode .. "_difficulty"] = difficulty })
				assert.equal(rank, config.difficulty)
				assert.equal(#choices, #config.difficultyParameters)
				for key, value in pairs(config.difficultyParameters[rank]) do
					assert.equal(value, config[key], key)
				end
			end
		end)

		it("have every field the gadget reads, in every difficulty row and outside them", function()
			local config = load()
			for _, field in ipairs(expected.settings) do
				assert.is_not_nil(config[field], field)
			end
			for _, row in ipairs(config.difficultyParameters) do
				for _, field in ipairs(expected.rowNumbers) do
					assert.is_number(row[field], field)
					assert.is_true(row[field] > 0, field)
				end
				assertIsUnit(row[expected.bossName])
				assert.is_not_nil(ALL_UNITS.byName[row[expected.bossName]].customParams.ispvefinalboss) -- no revival in scum
				assert.is_true(row[expected.bossStagger].health > 0)
				assert.is_true(row[expected.bossStagger].time > 0)
			end
		end)

		it("take dead player teams out of the limits only", function()
			assert.same({ waves = 0, limits = 1 }, load().teamDeathScaling)
		end)

		it("load on every combination of the restrictions they read", function()
			for bits = 0, 7 do
				load({
					unit_restrictions_noair = bits % 2 == 1,
					unit_restrictions_nonukes = math.floor(bits / 2) % 2 == 1,
					unit_restrictions_nolrpc = bits >= 4,
				})
			end
		end)

		it("have no unknown unit name in any list", function()
			-- a name from the lists by tier is only looked up, and left out when there is no such unit
			local unknown = {}
			local units = PveSpawner.withUnits(ALL_UNITS, {})
			setmetatable(units.byName, {
				__index = function(_, name)
					unknown[name] = true
				end,
			})
			local config = PveSpawner.loadConfig(mode, units)
			forEachSquadUnit(config, function(name)
				unknown[name] = not ALL_UNITS.byName[name] or nil
			end)
			assert.are.same({}, table.sortedKeys(unknown))
		end)

		it("follow the start placement and the time and count multipliers", function()
			local base = load()
			local changed = load({
				[expected.bossTimeOption] = 2,
				[mode .. "_graceperiodmult"] = 0.5,
				[mode .. "_spawntimemult"] = 5,
				[mode .. "_spawncountmult"] = 3,
				[expected.startOption] = "avoid",
			})
			assert.near(2, changed[expected.bossTime] / base[expected.bossTime], 1e-5)
			assert.near(0.5, changed.gracePeriod / base.gracePeriod, 1e-5)
			for _, rate in ipairs({ expected.spawnRate, "burrowSpawnRate", "turretSpawnRate" }) do
				assert.near(1 / 5, changed[rate] / base[rate], 1e-5, rate)
			end
			assert.equal(3, changed[expected.spawnMultiplier])
			assert.equal("avoid", changed.burrowSpawnType)
		end)

		it("scale with the economy of the players, up to five times", function()
			local options = { multiplier_resourceincome = 10, multiplier_energyproduction = 10, startmetal = 10000 }
			local base, rich = load(), load(options)
			assert.near(1, base.economyScale, 1e-5)
			assert.equal(5, rich.economyScale)
			assert.near(1 / 5, rich[expected.spawnRate] / base[expected.spawnRate], 1e-5)
		end)

		it("never reach the anger of air waves when aircraft are restricted", function()
			assert.equal(0, load().airStartAnger)
			-- a wave is of aircraft only above airStartAnger, and anger ends at 999
			assert.equal(10000, load({ unit_restrictions_noair = true }).airStartAnger)
		end)

		it("have the squad pools the gadget picks from, each squad with units and an anger range", function()
			local pools = load().squadSpawnOptionsTable
			assert.are.same(expected.pools, table.sortedKeys(pools))
			for name, pool in pairs(pools) do
				assert.is_not_nil(next(pool), name)
				for key, squad in pairs(pool) do
					assert.is_true(squad.minAnger <= squad.maxAnger, name)
					if COMMANDER_POOLS[name] then
						assertIsUnit(key)
						assert.is_true(squad.maxAlive >= 1)
					else
						assert.is_number(key, name)
						assert.is_true(#squad.units > 0, name)
						for _, entry in ipairs(squad.units) do
							assert.is_string(entry.unit)
							assert.is_true(entry.count >= 1, entry.unit)
						end
					end
				end
			end
		end)

		it("have wave types and rules that the gadget accepts, on every difficulty", function()
			for _, difficulty in ipairs(PveSpawner.choices(mode .. "_difficulty")) do
				local config = load({ [mode .. "_difficulty"] = difficulty })
				local waveParameters = {}
				PveConfig.startWaveTypes(waveParameters, config)
				assert.is_true(#config.waveTypes > 0)
				assert.equal(#config.waveTypes, table.count(waveParameters)) -- all rows, none after a gap
				for _, waveType in pairs(config.waveTypes) do
					assert.is_true(waveParameters[waveType.name].cooldown >= 0)
				end
			end
		end)

		it("key the behaviours by unit def ID", function()
			local config = load()
			local behaviours = config[expected.behaviours]
			for _, kind in ipairs({ "SKIRMISH", "COWARD", "BERSERK" }) do
				for defID, row in pairs(behaviours[kind]) do
					assert.is_table(ALL_UNITS.byID[defID], kind)
					assert.is_number(row.chance)
					if kind ~= "BERSERK" or row.distance then -- a berserk row without one reacts at any distance
						assert.is_number(row.distance)
					end
					if row.teleport then
						assert.is_number(row.teleportcooldown)
					end
				end
			end
			for _, kind in ipairs(expected.behaviourFlags) do
				for defID, flag in pairs(behaviours[kind]) do
					assert.is_table(ALL_UNITS.byID[defID], kind)
					assert.is_true(flag)
				end
			end
		end)

		it("list turrets by unit name with an anger range and a limit", function()
			local minAnger, maxAnger = unpack(expected.turretAnger)
			local turrets = load()[expected.turrets]
			assert.is_not_nil(next(turrets))
			for name, turret in pairs(turrets) do
				assertIsUnit(name)
				assert.is_true(turret[minAnger] <= turret[maxAnger], name)
				assert.is_true(turret.spawnedPerWave > 0, name)
				assert.is_true(turret.maxExisting > 0, name)
			end
		end)
	end)
end

describe("raptor spawn defs", function()
	local function load(modOptions)
		return PveSpawner.loadConfig("raptor", ALL_UNITS, modOptions)
	end

	it("load with the units of a raptor game, which has no scavenger units and Legion only when enabled", function()
		local units = { byID = ALL_UNITS.byID, byName = {} }
		for name, def in pairs(ALL_UNITS.byName) do
			if not name:find("_scav$") and not name:find("^leg") then
				units.byName[name] = def
			end
		end
		assert.is_not_nil(next(PveSpawner.loadConfig("raptor", units).squadSpawnOptionsTable))
	end)

	it("name only units that exist", function()
		local config = load()
		for name in pairs(config.burrowUnitsList) do
			assertIsUnit(name)
		end
		assert.equal(ALL_UNITS.byName.raptor_land_swarmer_basic_t4_v1.id, config.raptorBehaviours.PROBE_UNIT)
		for _, pool in pairs(config.squadSpawnOptionsTable) do
			for _, squad in ipairs(pool) do
				for _, entry in ipairs(squad.units) do
					assertIsUnit(entry.unit)
				end
			end
		end
		assert.is_true(#config.bossRules.escorts > 0)
		for _, name in ipairs(config.bossRules.escorts) do
			assertIsUnit(name)
		end
		for spawner, minions in pairs(config.raptorMinions) do
			assertIsUnit(spawner)
			for _, name in ipairs(minions) do
				assertIsUnit(name)
			end
		end
	end)

	it("leave out the turrets of a restriction", function()
		local function assertRemoves(option, name)
			assert.is_table(load().raptorTurrets[name])
			assert.is_nil(load({ [option] = true }).raptorTurrets[name])
		end
		assertRemoves("unit_restrictions_noair", "raptor_turret_antiair_t2_v1")
		assertRemoves("unit_restrictions_nonukes", "raptor_turret_meteor_t4_v1")
		assertRemoves("unit_restrictions_nolrpc", "raptor_turret_basic_t4_v1")
	end)
end)

describe("scav spawn defs", function()
	local function load(modOptions)
		return PveSpawner.loadConfig("scav", ALL_UNITS, modOptions)
	end

	it("load for the ruins of a game without a scavenger team", function()
		local config = PveSpawner.loadConfig("scav", RUINS_UNITS, { ruins = "enabled" }, false)
		assert.is_not_nil(next(config.unprocessedScavTurrets[1]))
	end)

	it("spawn and command only the scavenger version of a unit", function()
		local config = load()
		local others = {}
		local function check(def, where)
			if def and not def.customParams.isscavenger then
				others[def.name .. " in " .. where] = true
			end
		end
		forEachSquadUnit(config, function(name, pool)
			check(ALL_UNITS.byName[name], pool)
		end)
		for name in pairs(config.scavTurrets) do
			check(ALL_UNITS.byName[name], "turrets")
		end
		for name in pairs(config.burrowUnitsList) do
			check(ALL_UNITS.byName[name], "beacons")
		end
		for kind, rows in pairs(config.scavBehaviours) do
			for defID in pairs(rows) do
				check(ALL_UNITS.byID[defID], kind)
			end
		end
		assert.are.same({}, table.sortedKeys(others))
	end)

	it("let every boss run away", function()
		local config = load()
		for _, row in ipairs(config.difficultyParameters) do
			assert.is_table(config.scavBehaviours.COWARD[ALL_UNITS.byName[row.bossName].id], row.bossName)
		end
	end)

	it("have flying constructors among the healers, unless aircraft are restricted", function()
		local function healersOf(config)
			local healers = { healerLand = {}, healerSea = {} }
			for pool, tiers in pairs(healers) do
				local tierOfAnger = {}
				for tier, settings in ipairs(config.tierConfiguration) do
					tierOfAnger[settings.minAnger], tiers[tier] = tier, {}
				end
				for _, squad in ipairs(config.squadSpawnOptionsTable[pool]) do
					for _, entry in ipairs(squad.units) do
						if ALL_UNITS.byName[entry.unit].canFly then
							assert.is_true(config.scavBehaviours.HEALER[ALL_UNITS.byName[entry.unit].id])
							tiers[tierOfAnger[squad.minAnger]][entry.unit] = true
						end
					end
				end
				for tier, names in ipairs(tiers) do
					tiers[tier] = table.sortedKeys(names)
				end
			end
			return { land = healers.healerLand, sea = healers.healerSea }
		end
		local t1 = { "armca_scav", "armfify_scav", "corca_scav", "legca_scav" }
		local t2 = { "armaca_scav", "coraca_scav", "legaca_scav" }
		local t2Sea = { "armcsa_scav", "corcsa_scav" }
		assert.are.same({
			land = { {}, t1, t1, t2, t2, t2, t2 },
			sea = { {}, t1, t1, t2Sea, t2Sea, t2Sea, t2Sea },
		}, healersOf(load()))
		local none = { {}, {}, {}, {}, {}, {}, {} }
		assert.are.same({ land = none, sea = none }, healersOf(load({ unit_restrictions_noair = true })))
	end)

	it("list the beacons by unit name with their anger range", function()
		local beacons = load().burrowUnitsList
		assert.is_not_nil(next(beacons))
		for name, beacon in pairs(beacons) do
			assertIsUnit(name)
			assert.is_true(beacon.minAnger <= beacon.maxAnger, name)
		end
	end)

	it("turn high value targets into unit def IDs of immobile units", function()
		local targets = load().highValueTargets
		assert.is_true(targets[ALL_UNITS.byName.armafus.id])
		for defID in pairs(targets) do
			assert.is_false(ALL_UNITS.byID[defID].canMove)
		end
	end)

	it("value the buildings of all three factions", function()
		local targets = load().highValueTargets
		for _, building in ipairs({ "fus", "ageo", "afus", "moho", "silo", { "amd", "fmd", "abm" } }) do
			for i, faction in ipairs({ "arm", "cor", "leg" }) do
				local name = faction .. (building[i] or building)
				assert.is_true(targets[ALL_UNITS.byName[name].id], name)
			end
		end
	end)

	it("limit turrets to whole numbers", function()
		for name, turret in pairs(load().scavTurrets) do
			assert.equal(math.floor(turret.maxExisting), turret.maxExisting, name)
		end
	end)

	it("spawn nothing that a restriction takes from the players", function()
		for _, option in ipairs({ "notacnukes", "nolrpc" }) do
			local function restricted(config)
				local found = {}
				local function check(name)
					local def = ALL_UNITS.byName[name]
					local options = def and def.customParams.restrictions_inclusion or ""
					if options:find("_" .. option .. "_", 1, true) then
						found[name] = true
					end
				end
				forEachSquadUnit(config, check)
				for name in pairs(config.scavTurrets) do
					check(name)
				end
				return table.sortedKeys(found)
			end
			assert.is_not_nil(next(restricted(load())))
			assert.are.same({}, restricted(load({ ["unit_restrictions_" .. option] = true })))
		end
	end)

	it("spawn no anti-nukes when players cannot build them", function()
		for _, option in ipairs({ "unit_restrictions_nonukes", "unit_restrictions_noantinuke" }) do
			local restrictedUnits = PveSpawner.realDefs({ forceallunits = true, [option] = true })
			local function antiNukesIn(config)
				local found = {}
				local function check(name)
					local base = name:gsub("_scav$", "")
					local isBlocked = restrictedUnits.byName[base].customParams.modoption_blocked
					if isBlocked and ALL_UNITS.byName[base].customParams.unitgroup == "antinuke" then
						found[name] = true
					end
				end
				forEachSquadUnit(config, check)
				for name in pairs(config.scavTurrets) do
					check(name)
				end
				return table.sortedKeys(found)
			end
			local antiNukes = { "armamd_scav", "armscab_scav", "corfmd_scav", "cormabm_scav" }
			assert.are.same(antiNukes, antiNukesIn(load()), option)
			assert.are.same({}, antiNukesIn(load({ [option] = true })), option)
		end
	end)

	it("keep the nukes when only anti-nukes are restricted", function()
		local all, restricted = load().scavTurrets, load({ unit_restrictions_noantinuke = true }).scavTurrets
		local missing = {}
		for name in pairs(all) do
			missing[name] = not restricted[name] or nil
		end
		assert.are.same({ armamd_scav = true, corfmd_scav = true }, missing)
	end)

	it("spawn no nuclear submarines when nukes are restricted", function()
		local function submarinesIn(config)
			local pools, counts = {}, {}
			forEachSquadUnit(config, function(name, pool)
				if name == "armseadragon_scav" or name == "cordesolator_scav" then
					pools[name .. " in " .. pool] = true
				end
			end)
			for name in pairs(config.scavTurrets) do
				assert.is_true(name ~= "armseadragon_scav" and name ~= "cordesolator_scav")
			end
			for pool, squads in pairs(config.squadSpawnOptionsTable) do
				counts[pool] = 0
				for _, squad in ipairs(squads) do
					assert.is_true(#squad.units > 0, pool)
					counts[pool] = counts[pool] + 1
				end
			end
			return table.sortedKeys(pools), counts
		end
		local pools, all = submarinesIn(load())
		assert.are.same({
			"armseadragon_scav in basicSea",
			"armseadragon_scav in specialSea",
			"cordesolator_scav in basicSea",
			"cordesolator_scav in specialSea",
		}, pools)
		local restricted
		pools, restricted = submarinesIn(load({ unit_restrictions_nonukes = true }))
		assert.are.same({}, pools)
		local isSmaller = table.toSet({ "basicSea", "specialSea", "basicLand", "specialLand" }) -- on land the anti-nukes
		for pool, count in pairs(all) do
			assert.equal(isSmaller[pool] or false, restricted[pool] < count, pool)
		end
	end)

	it("give every turret a surface, and leave out the types of a restriction", function()
		local surfaces = { land = true, sea = true, mixed = true }
		local config = load()
		local types = {}
		for tier = 1, 7 do -- ai_ruins reads the tiers by number
			for name, turret in pairs(config.unprocessedScavTurrets[tier]) do
				assert.is_true(surfaces[config.scavTurrets[name].surfaceType], name)
				types[turret.type] = types[turret.type] or {}
				types[turret.type][name] = true
			end
		end
		local removed = { noair = "antiair", nonukes = "nuke", notacnukes = "tacnuke", nolrpc = "lrpc" }
		for option, turretType in pairs(removed) do
			local turrets = load({ ["unit_restrictions_" .. option] = true }).scavTurrets
			for name in pairs(config.scavTurrets) do
				assert.equal(not types[turretType][name], turrets[name] ~= nil, name)
			end
		end
	end)
end)

-- A tweakdefs modder adds a unit to the spawn rosters through its custom params.
describe("custom squads", function()
	local CUSTOM = "customunit"

	-- the settings without the prefix of the mode; returns the squads per pool, the behaviours and the unit def ID
	local function customSquads(mode, params, raw)
		raw = raw or {}
		raw.customparams = {}
		for key, value in pairs(params) do
			raw.customparams[mode .. key] = value
		end
		local defs = PveSpawner.withUnits(ALL_UNITS, { [CUSTOM] = raw })
		local config = PveSpawner.loadConfig(mode, defs)
		local pools = {}
		for name, pool in pairs(config.squadSpawnOptionsTable) do
			for _, squad in ipairs(pool) do
				if squad.units[1].unit == CUSTOM then
					pools[name] = pools[name] or {}
					table.insert(pools[name], squad)
				end
			end
		end
		return pools, config[MODES[mode].behaviours], defs.byName[CUSTOM].id
	end

	local function poolNames(mode, params, raw)
		params.customsquad = true
		return table.sortedKeys((customSquads(mode, params, raw)))
	end

	for _, mode in ipairs({ "raptor", "scav" }) do
		it("of " .. mode .. "s have the anger range, size and weight asked for", function()
			local pools = customSquads(mode, {
				customsquad = true,
				squadunitsamount = 3,
				squadminanger = 10,
				squadmaxanger = 60,
				squadweight = 4,
				squadrarity = "basic",
				squadsurface = "land",
			})
			local name = mode == "raptor" and "basic" or "basicLand"
			local squad = { minAnger = 10, maxAnger = 60, weight = 4, units = { { count = 3, unit = CUSTOM } } }
			assert.are.same({ [name] = { squad, squad, squad, squad } }, pools)
		end)

		it("of " .. mode .. "s fall back to defaults for settings that are missing or not numbers", function()
			local default = { minAnger = 0, maxAnger = 999, weight = 1, units = { { count = 1, unit = CUSTOM } } }
			local broken = { squadunitsamount = "many", squadminanger = "x", squadmaxanger = "", squadweight = "often" }
			for _, params in ipairs({ {}, broken }) do
				params.customsquad = true
				local pools = customSquads(mode, params)
				assert.is_not_nil(next(pools))
				for _, squads in pairs(pools) do
					assert.are.same({ default }, squads)
				end
			end
		end)

		it("of " .. mode .. "s need the switch to be on", function()
			assert.are.same({}, (customSquads(mode, { squadrarity = "basic" })))
			assert.are.same({}, (customSquads(mode, { customsquad = false })))
			assert.are.same({}, (customSquads(mode, { customsquad = "yes" })))
		end)

		it("of " .. mode .. "s add the behaviour asked for", function()
			local tables = {
				raider = {},
				unheardof = {},
				berserk = { "BERSERK" },
				skirmisher = { "COWARD", "SKIRMISH" },
				healer = { "COWARD", "HEALER" },
				artillery = { "ARTILLERY", "COWARD", "SKIRMISH" },
				kamikaze = { "BERSERK", "KAMIKAZE" },
			}
			for behavior, kinds in pairs(tables) do
				local params = { customsquad = true, squadbehavior = behavior }
				params.squadbehaviorchance = 0.25
				params.squadbehaviordistance = 700
				local pools, behaviours, defID = customSquads(mode, params)
				assert.is_not_nil(next(pools), behavior)
				local found = {}
				for kind, rows in pairs(behaviours) do
					local row = kind ~= "PROBE_UNIT" and rows[defID]
					if row then
						found[#found + 1] = kind
						if row ~= true then
							assert.are.same({ chance = 0.25, distance = 700 }, row)
						end
					end
				end
				table.sort(found)
				assert.are.same(kinds, found, behavior)
			end
		end)
	end

	it("of raptors go to the pool of their rarity and medium", function()
		assert.are.same({ "special" }, poolNames("raptor", {}))
		assert.are.same({ "specialAir" }, poolNames("raptor", {}, { canfly = true }))
		assert.are.same({ "basicAir" }, poolNames("raptor", { squadrarity = "basic", squadforceair = true }))
		assert.are.same({ "special" }, poolNames("raptor", { squadforcesurface = true }, { canfly = true }))
		assert.are.same({ "healer" }, poolNames("raptor", { squadbehavior = "healer", squadrarity = "basic" }))
	end)

	it("of scavengers go to the pools of their rarity, medium and surface", function()
		assert.are.same({ "specialLand", "specialSea" }, poolNames("scav", {}))
		assert.are.same({ "specialLand", "specialSea" }, poolNames("scav", { squadsurface = "mixed" }))
		assert.are.same({ "specialSea" }, poolNames("scav", { squadsurface = "sea" }))
		assert.are.same({ "specialAirLand", "specialAirSea" }, poolNames("scav", {}, { canfly = true }))
		local forcedAir = { squadrarity = "basic", squadforceair = true, squadsurface = "land" }
		assert.are.same({ "basicAirLand" }, poolNames("scav", forcedAir))
		assert.are.same({ "healerLand", "healerSea" }, poolNames("scav", { squadbehavior = "healer" }))
		assert.are.same({}, poolNames("scav", { squadsurface = "space" }))
	end)
end)

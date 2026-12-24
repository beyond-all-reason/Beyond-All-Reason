local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local UNITS = PveSpawner.realDefs()
-- the shortest grace period and boss time a host can set; the grace period of this difficulty is two minutes
local OPTIONS = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 }
local GRACE_END = 12 * 30
local BOSS_LIMIT = 10 * 60 * 30

local function isBeacon(unit)
	return unit.name:find("^scavbeacon_") ~= nil
end

describe("scavenger spawner", function()
	local game ---@type PveSpawnerGame

	before_each(function()
		game = PveSpawner.newGame("scav", UNITS, OPTIONS)
	end)

	it("sets the rules params the interface reads before the first game frame", function()
		local params = game.rulesParams
		for _, name in ipairs({ "scavBossTime", "scavGracePeriod", "scavDifficulty", "ScavBossAngerGain_Base" }) do
			assert.is_number(params[name], name)
			assert.is_true(params[name] > 0, name)
		end
		for _, name in ipairs({
			"BossFightStarted",
			"scavBossAnger",
			"scavTechAnger",
			"ScavBossAngerGain_Aggression",
			"ScavBossAngerGain_Eco",
		}) do
			assert.equal(0, params[name], name)
		end
	end)

	it("places beacons during the grace period, and nothing else", function()
		game:runTo(GRACE_END)
		local beacons = game:unitsOf(PveSpawner.PVE_TEAM)
		assert.is_true(#beacons > 0)
		for _, unitID in ipairs(beacons) do
			assert.is_true(isBeacon(game.created[unitID]), game.created[unitID].name)
		end
	end)

	it("sends the first wave when the grace period is over", function()
		game:runTo(GRACE_END + 600)
		local scavengers, alive, ordered = 0, 0, 0
		for unitID, unit in ipairs(game.created) do
			if unit.team == PveSpawner.PVE_TEAM and not isBeacon(unit) then
				assert.is_true(unit.frame > GRACE_END)
				scavengers = scavengers + 1
				local living = game.units[unitID]
				if living and not living.isDead then
					alive = alive + 1
					ordered = ordered + (living.commands > 0 and 1 or 0)
				end
			end
		end
		assert.is_true(alive > 0)
		assert.is_true(ordered >= alive / 2)

		local announced = {}
		for _, event in ipairs(game.events) do
			local name, kind, count = unpack(event)
			assert.equal("ScavEvent", name)
			announced[kind] = announced[kind] or count or true
		end
		assert.is_true(announced.firstWave)
		assert.is_true(announced.wave > 0)
		assert.is_true(scavengers >= announced.wave)

		local params = game.rulesParams
		assert.equal(0, params.BossFightStarted)
		assert.is_true(params.scavTechAnger > 0)
		for _, name in ipairs({ "pveBossInfo", "scavBossHealth", "scavPlayerAggressionLevel" }) do
			assert.is_not_nil(params[name], name)
		end
	end)

	it("counts the beacons that are destroyed", function()
		game:runTo(GRACE_END)
		local beacons = game:unitsOf(PveSpawner.PVE_TEAM)
		game:destroyUnit(beacons[1], game.commanderID)
		assert.equal(1, game.rulesParams.scavKills)
		assert.equal(#beacons - 1, game.rulesParams.scav_hiveCount)
	end)

	it("loses the game when its boss is killed", function()
		local params = game.rulesParams
		while params.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, params.BossFightStarted)
		assert.is_true(params.scavBossHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		game:runTo(game.frame + 30)
	end)

	describe("orders", function()
		local squad

		before_each(function()
			game = PveSpawner.newGame("scav", UNITS, { scav_difficulty = "epic" }) -- two minutes without waves
			game:runTo(1) -- removes what the team started with
			game:createUnit("armfus", 512, 512, PveSpawner.PLAYER_TEAM) -- a target for squads
			squad = {}
			for i = 1, 5 do
				squad[i] = game:createUnit("armpw_scav", 3000 + i * 32, 3000, PveSpawner.PVE_TEAM)
			end
		end)

		local function runUntilOrdered(unitIDs)
			local limit = game.frame + 2000
			local ordered
			repeat
				game:runTo(game.frame + 1)
				ordered = true
				for _, unitID in ipairs(unitIDs) do
					ordered = ordered and game.units[unitID].commands > 0
				end
			until ordered or game.frame >= limit
			assert.is_true(ordered)
		end

		local function clearOrders(unitIDs)
			game.orders = {}
			for _, unitID in ipairs(unitIDs) do
				game.units[unitID].commands = 0
			end
		end

		it("go only to the unit of a squad that is idle", function()
			game.env.createSquad({ units = squad, role = "raid", regroupenabled = true, needsrefresh = true })
			runUntilOrdered(squad)
			clearOrders({ squad[2] })
			runUntilOrdered(squad)
			for _, order in ipairs(game.orders) do
				assert.equal(squad[2], order.unitID)
			end
		end)

		it("go to every unit of a squad with a new target", function()
			local squadID =
				game.env.createSquad({ units = squad, role = "raid", regroupenabled = false, needsrefresh = true })
			runUntilOrdered(squad)
			game.env.refreshSquad(squadID)
			clearOrders({ squad[2] })
			runUntilOrdered(squad)
			assert.equal(#squad, #game.orders)
		end)

		it("are not given to units that cannot move", function()
			local static = { [game:createUnit("corllt_scav", 3000, 3400, PveSpawner.PVE_TEAM)] = true }
			static[game:createUnit("armlab_scav", 3200, 3400, PveSpawner.PVE_TEAM)] = true
			game:runTo(2000)
			for unitID, unit in ipairs(game.created) do
				static[unitID] = static[unitID] or isBeacon(unit) or nil
			end
			for _, order in ipairs(game.orders) do
				assert.is_nil(static[order.unitID])
			end
		end)

		it("are given once to new factories, and not to new turrets", function()
			game = PveSpawner.newGame("scav", UNITS, OPTIONS)
			while game.rulesParams.scavTechAnger < 25 and game.frame < BOSS_LIMIT do -- factories come with anger
				game:runTo(game.frame + 30)
			end
			game.env.GG.IsPosInRaptorScum = function()
				return 1
			end
			game.orders = {}
			local before = #game.created
			for _ = 1, 100 do
				game.env.spawnCreepStructuresWave()
			end
			local factories = 0
			for _, order in ipairs(game.orders) do
				local def = game.units[order.unitID].def
				assert.is_true(def.isFactory, def.name)
				factories = factories + 1
			end
			assert.is_true(factories > 0)
			assert.is_true(#game.created - before > factories)
		end)
	end)

	describe("placement", function()
		it("gives a burrow on a shoreline the squads of the surface at its centre", function()
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetGroundHeight = function(x)
					return x < 3000 and -50 or 100
				end,
			})
			game:runTo(GRACE_END)
			local pools = PveSpawner.loadConfig("scav", UNITS, OPTIONS).squadSpawnOptionsTable
			for surface, x in pairs({ Sea = 2990, Land = 3010 }) do
				local allowed = {}
				for name, pool in pairs(pools) do
					for _, squad in ipairs(name:find(surface .. "$") and pool or {}) do
						for _, entry in ipairs(squad.units) do
							allowed[entry.unit] = true
						end
					end
				end
				local burrow = game:createUnit("scavbeacon_t1_scav", x, 2000, PveSpawner.PVE_TEAM)
				local before = #game.created
				for _ = 1, 5 do
					game.env.SpawnRandomOffWaveSquad(burrow)
				end
				game:runTo(game.frame + 60)
				assert.is_true(#game.created > before)
				for unitID = before + 1, #game.created do
					local name = game.created[unitID].name
					assert.is_true(allowed[name] or name:find("com") ~= nil, surface .. " " .. name)
				end
			end
		end)

		it("looks for units around a new turret only where there is scum", function()
			local queries = 0
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetUnitsInRectangle = function()
					queries = queries + 1
					return {}
				end,
			})
			game:runTo(GRACE_END)
			queries = 0
			for _ = 1, 20 do
				game.env.spawnCreepStructuresWave()
			end
			assert.equal(0, queries)
		end)

		it("runs the turret wave of dead beacons once, in the next frame", function()
			game:runTo(GRACE_END)
			local waves = 0
			game.env.spawnCreepStructuresWave = function()
				waves = waves + 1
			end
			for i = 1, 30 do
				game:destroyUnit(game:createUnit("scavbeacon_t1_scav", 3000, i * 100, PveSpawner.PVE_TEAM))
			end
			assert.equal(0, waves)
			game:runTo(game.frame + 2)
			assert.equal(1, waves)
		end)

		it("looks for a place for a beacon at most once per second", function()
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetGroundBlocked = function()
					return true
				end,
				GetUnitsInRectangle = function()
					return { 1 }
				end,
			})
			local searches = 0
			local spawnBurrow = game.env.SpawnBurrow
			game.env.SpawnBurrow = function(...)
				searches = searches + 1
				return spawnBurrow(...)
			end
			game:runTo(95 * 30) -- burrowSpawnRate of this difficulty is 90 seconds
			assert.is_true(searches > 0)
			assert.is_true(searches <= 95)
		end)
	end)

	describe("bosses", function()
		local bolts

		local function startWithBosses(units, count)
			local options = { scav_boss_count = count }
			for name, value in pairs(OPTIONS) do
				options[name] = value
			end
			game = PveSpawner.newGame("scav", units, options, { AddUnitDamage = function() end })
			while game.rulesParams.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
				game:runTo(game.frame + 30)
			end
			game:runTo(game.frame + 30 * count) -- one more boss per second
			bolts = 0
			game.env.GG.SpawnEnvironmentalLightning = function()
				bolts = bolts + 1
			end
		end

		local function hit(unitID, attackerID, damage)
			local unit, attacker = game.units[unitID], game.units[attackerID]
			return game.gadget:UnitPreDamaged(
				unitID,
				unit.def.id,
				unit.team,
				damage,
				false,
				1,
				1,
				attackerID,
				attacker.def.id,
				attacker.team
			)
		end

		it("keep their resistance and damage when a player owns them", function()
			startWithBosses(UNITS, 1)
			local config = PveSpawner.loadConfig("scav", UNITS, OPTIONS)
			local boss = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[config.bossName].id)[1]
			local target = game:createUnit("armfus", 600, 600, PveSpawner.PLAYER_TEAM)
			assert.same({ 1000, 1 }, { hit(target, game.commanderID, 1000) })

			game:transferUnit(boss, PveSpawner.PLAYER_TEAM)
			assert.not_equal(1000, (hit(boss, game.commanderID, 1000)))
			assert.not_equal(1000, (hit(target, boss, 1000)))
			game.gadget:UnitDamaged(
				boss,
				game.units[boss].def.id,
				PveSpawner.PLAYER_TEAM,
				50,
				false,
				1,
				1,
				game.commanderID,
				game.units[game.commanderID].def.id,
				PveSpawner.PLAYER_TEAM
			)
			game:runTo(game.frame + 30)
			local info = Json.decode(game.rulesParams.pveBossInfo)
			assert.equal(50, info.playerDamages[tostring(PveSpawner.PLAYER_TEAM)])
		end)

		it("share a limited number of lightning bolts when they are staggered", function()
			local bossName = PveSpawner.loadConfig("scav", UNITS, OPTIONS).bossName
			local units = PveSpawner.withUnits(UNITS, {})
			local boss = units.byName[bossName]
			local params = {}
			for key, value in pairs(boss.customParams) do
				params[key] = key ~= "ownstagger" and value or nil -- the boss of today staggers by its own script
			end
			units.byName[bossName] = setmetatable({ customParams = params }, { __index = boss })
			units.byID[boss.id] = units.byName[bossName]

			startWithBosses(units, 20)
			local bosses = game:unitsOf(PveSpawner.PVE_TEAM, boss.id)
			assert.equal(20, #bosses)
			hit(bosses[1], game.commanderID, 1e9)
			bolts = 0
			game:runTo(game.frame + 30)
			assert.equal(20 * 13 + 20 * 10, bolts) -- the start, then the first second
			bolts = 0
			game:runTo(game.frame + 30)
			assert.equal(20 * 10, bolts)
		end)
	end)

	it("does nothing for damage between players", function()
		local target = game:createUnit("armfus", 600, 600, PveSpawner.PLAYER_TEAM)
		local defID = game.units[target].def.id
		game.gadget:UnitDamaged(target, defID, 0, 50, false, 1, 1, game.commanderID, defID, 0)
		assert.is_nil(game.env.UnitReactionsTimeout[target])
		assert.is_nil(game.env.UnitLifetimeResetTimeout[target])
	end)

	describe("units of others", function()
		local SCAVS, PLAYER = PveSpawner.PVE_TEAM, PveSpawner.PLAYER_TEAM

		before_each(function()
			game:runTo(1) -- removes what the team started with
		end)

		local function createdSince(before)
			local found = {}
			for unitID = before + 1, #game.created do
				if not isBeacon(game.created[unitID]) then
					found[#found + 1] = game.created[unitID]
				end
			end
			return found
		end

		it("are replaced after every gadget has seen them appear on the team", function()
			local own = game:createUnit("armpw", 3000, 3100, SCAVS, 2)
			local captured = game:createUnit("corak", 3200, 3300, PLAYER, 1)
			game:transferUnit(captured, SCAVS)
			game.units[captured].health = 10
			local before = #game.created
			assert.is_nil(game.units[own].isDead)
			assert.is_nil(game.units[captured].isDead)

			game:runTo(game.frame + 2)
			assert.is_true(game.units[own] == nil or game.units[own].isDead)
			assert.is_true(game.units[captured] == nil or game.units[captured].isDead)
			local replacements = createdSince(before)
			assert.equal(2, #replacements)
			local first, second = replacements[1], replacements[2]
			assert.same(
				{ "armpw_scav", SCAVS, 3000, 3100, 2 },
				{ first.name, first.team, first.x, first.z, first.facing }
			)
			assert.same(
				{ "corak_scav", SCAVS, 3200, 3300, 1 },
				{ second.name, second.team, second.x, second.z, second.facing }
			)
			local replacement = game.units[game:unitsOf(SCAVS, UNITS.byName.corak_scav.id)[1]]
			assert.equal(replacement.def.health, replacement.health)
		end)

		it("are not replaced when they are gone before their turn", function()
			game:destroyUnit(game:createUnit("armpw", 3000, 3000, SCAVS))
			local given = game:createUnit("corak", 3200, 3200, SCAVS)
			game:transferUnit(given, PLAYER)
			local before = #game.created
			game:runTo(game.frame + 30)
			assert.same({}, createdSince(before))
			assert.is_nil(game.units[given].isDead)
		end)

		it("follow the override of their def", function()
			local function unit(override)
				return { health = 100, customparams = { scav_swap_override_created = override } }
			end
			local units = PveSpawner.withUnits(UNITS, {
				kept = unit("null"),
				removed = unit("delete"),
				other = unit("armpw_scav"),
				unknown = unit("no_such_unit"),
			})
			game = PveSpawner.newGame("scav", units, OPTIONS)
			game:runTo(1)
			local kept = game:createUnit("kept", 3000, 3000, SCAVS)
			local gone = {}
			for i, name in ipairs({ "removed", "other", "unknown" }) do
				gone[i] = game:createUnit(name, 3000 + i * 64, 3000, SCAVS)
				assert.is_nil(game.units[gone[i]].isDead)
			end
			local before = #game.created
			game:runTo(game.frame + 30)
			assert.is_nil(game.units[kept].isDead)
			for _, unitID in ipairs(gone) do
				assert.is_nil(game.units[unitID])
			end
			local replacements = createdSince(before)
			assert.equal(1, #replacements)
			assert.equal("armpw_scav", replacements[1].name)
		end)

		it("are replaced a few per frame", function()
			for i = 1, 30 do
				game:createUnit("armpw", 2500 + i * 32, 3000, SCAVS)
			end
			local before = #game.created
			game:runTo(game.frame + 30)
			local perFrame = {}
			for _, unit in ipairs(createdSince(before)) do
				perFrame[unit.frame] = (perFrame[unit.frame] or 0) + 1
				assert.is_true(perFrame[unit.frame] <= 3)
			end
			assert.equal(30, #createdSince(before))
		end)

		it("get closer to capture once in 28 frames while in scum", function()
			local visits = {}
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				SetUnitHealth = function(unitID, health)
					if type(health) == "table" and health.capture then
						visits[unitID] = (visits[unitID] or 0) + 1
					end
				end,
			})
			game.env.GG.IsPosInRaptorScum = function()
				return 1
			end
			game:runTo(28)
			local unitIDs = { game.commanderID }
			for i = 2, 9 do
				unitIDs[i] = game:createUnit("armsolar", i * 100, 500, PLAYER)
			end
			visits = {}
			game:runTo(28 * 4)
			for _, unitID in ipairs(unitIDs) do
				assert.equal(3, visits[unitID])
			end
			for remainder = 0, 3 do -- so that a pass looks at a quarter of the units only
				for unitID in pairs(game.env.capturableUnits[remainder]) do
					assert.equal(remainder, unitID % 4)
				end
			end
		end)
	end)

	describe("spawn queue", function()
		local beacon, before, squads

		before_each(function()
			game:runTo(GRACE_END)
			beacon = game:unitsOf(PveSpawner.PVE_TEAM)[1]
			before = #game.created

			squads = {}
			local createSquad = game.env.createSquad
			game.env.createSquad = function(squad)
				squads[#squads + 1] = { unpack(squad.units) }
				return createSquad(squad)
			end
			game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 20)
			game.env.SpawnRandomOffWaveSquad(beacon, "armrock_scav", 20)
		end)

		local function created(name)
			local unitIDs = {}
			for unitID = before + 1, #game.created do
				if game.created[unitID].name == name then
					unitIDs[#unitIDs + 1] = unitID
				end
			end
			return unitIDs
		end

		local function runUntilCreated(name)
			local limit = game.frame + 60
			while not created(name)[1] and game.frame < limit do
				game:runTo(game.frame + 1)
			end
			return created(name)[1]
		end

		it("creates at most two units per frame, and each squad once it is whole", function()
			game:runTo(GRACE_END + 60)
			local perFrame = {}
			for unitID = before + 1, #game.created do
				local frame = game.created[unitID].frame
				perFrame[frame] = (perFrame[frame] or 0) + 1
				assert.is_true(perFrame[frame] <= 2)
			end
			assert.same({ created("armpw_scav"), created("armrock_scav") }, squads)
		end)

		it("keeps the units of a half created squad when another squad is made", function()
			assert.is_number(runUntilCreated("armrock_scav"))
			game.env.createSquad({ units = {}, role = "raid" })
			game:runTo(GRACE_END + 60)
			assert.same(created("armrock_scav"), squads[#squads])
		end)

		it("leaves units that died before their squad was whole out of it", function()
			local first = runUntilCreated("armrock_scav")
			game:destroyUnit(first)
			game:runTo(GRACE_END + 60)
			local living = created("armrock_scav")
			table.remove(living, 1)
			assert.same(living, squads[#squads])
		end)

		it("drops the units of a beacon that died", function()
			runUntilCreated("armpw_scav")
			game:destroyUnit(beacon)
			local count = #created("armpw_scav")
			game:runTo(GRACE_END + 60)
			assert.equal(count, #created("armpw_scav"))
			assert.equal(0, #created("armrock_scav"))
		end)
	end)
end)

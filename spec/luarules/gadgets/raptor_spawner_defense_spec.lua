local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

local UNITS = PveSpawner.realDefs()
local HIVE = "raptor_hive"
-- the shortest grace period and queen time a host can set; the grace period of this difficulty is four minutes
local OPTIONS = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 }
local GRACE_END = 24 * 30
local BOSS_LIMIT = 10 * 60 * 30

describe("raptor spawner", function()
	local game ---@type PveSpawnerGame

	before_each(function()
		game = PveSpawner.newGame("raptor", UNITS, OPTIONS)
	end)

	it("sets the rules params the interface reads before the first game frame", function()
		local params = game.rulesParams
		for _, name in ipairs({
			"raptorQueenTime",
			"raptorGracePeriod",
			"raptorDifficulty",
			"RaptorQueenAngerGain_Base",
		}) do
			assert.is_number(params[name], name)
			assert.is_true(params[name] > 0, name)
		end
		for _, name in ipairs({
			"BossFightStarted",
			"raptorQueenAnger",
			"raptorTechAnger",
			"RaptorQueenAngerGain_Aggression",
			"RaptorQueenAngerGain_Eco",
		}) do
			assert.equal(0, params[name], name)
		end
	end)

	it("places hives in its start box during the grace period, and nothing else", function()
		game:runTo(GRACE_END)
		local hives = game:unitsOf(PveSpawner.PVE_TEAM)
		assert.is_true(#hives > 0)
		local minX, minZ, maxX, maxZ = unpack(PveSpawner.PVE_BOX)
		for _, unitID in ipairs(hives) do
			local hive = game.created[unitID]
			assert.equal(HIVE, hive.name)
			assert.is_true(hive.x >= minX and hive.x <= maxX and hive.z >= minZ and hive.z <= maxZ)
		end
	end)

	it("sends the first wave when the grace period is over", function()
		game:runTo(GRACE_END + 600)
		local raptors, alive, ordered = 0, 0, 0
		for unitID, unit in ipairs(game.created) do
			if unit.team == PveSpawner.PVE_TEAM and unit.name ~= HIVE then
				assert.is_true(unit.frame > GRACE_END)
				raptors = raptors + 1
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
			assert.equal("RaptorEvent", name)
			announced[kind] = announced[kind] or count or true
		end
		assert.is_true(announced.firstWave)
		assert.is_true(announced.wave > 0)
		assert.is_true(raptors >= announced.wave)

		local params = game.rulesParams
		assert.equal(0, params.BossFightStarted)
		assert.is_true(params.raptorTechAnger > 0)
		for _, name in ipairs({ "pveBossInfo", "raptorQueenHealth", "raptorPlayerAggressionLevel" }) do
			assert.is_not_nil(params[name], name)
		end
	end)

	it("counts the hives that are destroyed", function()
		game:runTo(GRACE_END)
		local hives = game:unitsOf(PveSpawner.PVE_TEAM)
		game:destroyUnit(hives[1], game.commanderID)
		assert.equal(1, game.rulesParams.raptorKills)
		assert.equal(1, game.rulesParams.raptor_hiveKills)
		assert.equal(#hives - 1, game.rulesParams.raptor_hiveCount)
	end)

	it("loses the game when its queen is killed", function()
		local params = game.rulesParams
		while params.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, params.BossFightStarted)
		assert.is_true(params.raptorQueenHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		game:runTo(game.frame + 30)
	end)

	describe("spawns and orders", function()
		local SWARMER = "raptor_land_swarmer_basic_t2_v1"
		local hiveID, squads

		-- Everything the hives send, in the order of its creation.
		local function spawned()
			local units = {}
			for unitID, unit in ipairs(game.created) do
				if unit.team == PveSpawner.PVE_TEAM and unit.name ~= HIVE then
					units[#units + 1] = { id = unitID, frame = unit.frame }
				end
			end
			return units
		end

		local function runToFirstSpawn()
			repeat
				game:runTo(game.frame + 1)
			until spawned()[1]
		end

		local function start(options, engine)
			game = PveSpawner.newGame("raptor", UNITS, options, engine)
			squads = {}
			local createSquad = game.env.createSquad
			game.env.createSquad = function(squad)
				squads[#squads + 1] = { frame = game.frame, units = { unpack(squad.units) } }
				return createSquad(squad)
			end
			repeat
				game:runTo(game.frame + 1)
				hiveID = game:unitsOf(PveSpawner.PVE_TEAM)[1]
			until hiveID
			game:runTo(game.frame + 10)
		end

		before_each(function()
			start({ raptor_difficulty = "epic" })
		end)

		it("creates two units per frame", function()
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			game:runTo(game.frame + 60)
			local units = spawned()
			assert.equal(count, #units)
			for i = 3, #units do
				assert.is_true(units[i].frame > units[i - 2].frame)
			end
		end)

		it("makes one squad of what was queued together", function()
			local env = game.env
			local first = env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 3)
			local second = env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 20) -- while the first is still being created
			env.createSquad({ units = {} }) -- as the queen does for herself
			game:runTo(game.frame + 80)

			assert.equal(3, #squads)
			assert.equal(0, #squads[1].units)
			assert.equal(first, #squads[2].units)
			assert.equal(second, #squads[3].units)
			local units = spawned()
			assert.equal(squads[2].frame, units[first].frame)
			assert.equal(squads[3].frame, units[first + second].frame)
		end)

		it("leaves units that died before their squad was complete out of it", function()
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			runToFirstSpawn()
			local dead = spawned()[1].id
			game:destroyUnit(dead)
			game:runTo(game.frame + 60)
			assert.equal(1, #squads)
			assert.equal(count - 1, #squads[1].units)
			for _, unitID in ipairs(squads[1].units) do
				assert.not_equal(dead, unitID)
			end
		end)

		it("does not spawn what a dead hive had queued", function()
			game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			runToFirstSpawn()
			local before = #spawned()
			game:destroyUnit(hiveID)
			game:runTo(game.frame + 30)
			assert.equal(before, #spawned())
			assert.equal(before, #squads[1].units)
		end)

		it("orders a squad in the frame it is complete", function()
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 60)
			local ordered = {}
			for _, order in ipairs(game.orders) do
				if order.frame == squads[1].frame then
					ordered[order.unitID] = true
				end
			end
			assert.equal(count, #squads[1].units)
			for _, unitID in ipairs(squads[1].units) do
				assert.is_true(ordered[unitID])
			end
		end)

		it("gives an idle unit an order and leaves its squad alone", function()
			game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 60)
			local idle = squads[1].units[2]
			game.units[idle].commands = 0
			local before = #game.orders
			game:runTo(game.frame + 600)
			assert.equal(before + 1, #game.orders)
			assert.equal(idle, game.orders[#game.orders].unitID)
		end)

		it("gives no orders to units that died in the last frame", function()
			game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			game:runTo(game.frame + 60)
			while (game.frame + 1) % 7 ~= 3 do -- the frames in which idle units are looked for
				game:runTo(game.frame + 1)
			end
			for _, unitID in ipairs(squads[1].units) do
				game:destroyUnit(unitID)
				game.units[unitID].commands = 0
			end
			local before = #game.orders
			game:runTo(game.frame + 1)
			assert.equal(before, #game.orders)
		end)

		it("gives a squad with a new target its orders at once", function()
			game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 60)
			local before = #game.orders
			game.env.refreshSquad(1)
			game:runTo(game.frame + 1)
			assert.equal(before + #squads[1].units, #game.orders)
		end)

		it("gives buildings no orders, only one to a new hive that can repair", function()
			local ordersOf = {}
			for _, order in ipairs(game.orders) do
				ordersOf[order.unitID] = (ordersOf[order.unitID] or 0) + 1
			end
			for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
				assert.equal(1, ordersOf[unitID])
			end

			game.env.GG.IsPosInRaptorScum = function()
				return true
			end
			local turrets = {}
			while #turrets == 0 and game.frame < 6000 do -- 6000 is still in the grace period
				game:runTo(game.frame + 30)
				game.env.spawnCreepStructuresWave()
				turrets = {}
				for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
					game.units[unitID].commands = 0
					if game.created[unitID].name ~= HIVE then
						turrets[#turrets + 1] = unitID
					end
				end
			end
			assert.is_true(#turrets > 0)
			game:runTo(game.frame + 600)
			ordersOf = {}
			for _, order in ipairs(game.orders) do
				ordersOf[order.unitID] = (ordersOf[order.unitID] or 0) + 1
			end
			assert.equal(1, ordersOf[hiveID])
			for _, unitID in ipairs(turrets) do
				assert.is_nil(ordersOf[unitID])
			end
		end)

		it("orders the fire state only where the unit def has another one", function()
			local fireStateOrders = {}
			local custom = PveSpawner.withUnits(UNITS, { tweaked_beast = { speed = 50, canmove = true } })
			game = PveSpawner.newGame("raptor", custom, nil, {
				GiveOrderToUnit = function(unitID, cmdID, params)
					if cmdID == game.env.CMD.FIRE_STATE then
						fireStateOrders[unitID] = params[1]
					end
				end,
			})
			for _, name in ipairs({ HIVE, SWARMER, "raptor_turret_basic_t2_v1", "raptor_queen_epic" }) do
				assert.equal(3, custom.byName[name].fireState)
				assert.is_nil(fireStateOrders[game:createUnit(name, 2000, 2000, PveSpawner.PVE_TEAM)])
			end
			assert.equal(3, fireStateOrders[game:createUnit("tweaked_beast", 2000, 2000, PveSpawner.PVE_TEAM)])
		end)

		it("creates a boosted wave in less than half of the time to the next one", function()
			start({
				raptor_difficulty = "epic",
				raptor_graceperiodmult = 0.1,
				raptor_firstwavesboost = 10,
				raptor_spawncountmult = 5,
				raptor_spawntimemult = 5,
			}, {
				GetTeamUnitCount = function() -- no unit cap
					return 0
				end,
			})
			game:runTo(GRACE_END + 1200)
			local waves = {}
			for _, event in ipairs(game.events) do
				if event[2] == "wave" then
					waves[#waves + 1] = event
				end
			end
			assert.is_true(#waves > 2)

			local units = spawned()
			for i = 1, #waves - 1 do
				local from, wait = waves[i].frame, waves[i + 1].frame - waves[i].frame
				local created = 0
				for _, unit in ipairs(units) do
					if unit.frame >= from and unit.frame <= from + wait / 2 then
						created = created + 1
					end
				end
				assert.is_true(created >= waves[i][3])
			end
		end)
	end)

	describe("placement", function()
		it("runs a turret wave in the frame after hives died, once for all of them", function()
			game:runTo(GRACE_END)
			local waves = 0
			game.env.spawnCreepStructuresWave = function()
				waves = waves + 1
			end
			for i = 1, 20 do
				game:destroyUnit(game:createUnit(HIVE, 2000 + i * 100, 2000, PveSpawner.PVE_TEAM))
			end
			assert.equal(0, waves)
			game:runTo(game.frame + 1)
			assert.equal(1, waves)
			game:runTo(game.frame + 10)
			assert.equal(1, waves)
		end)

		it("rejects a turret position without scum before it looks at the ground and at units", function()
			local calls = 0
			local function count(result)
				return function()
					calls = calls + 1
					return result
				end
			end
			game = PveSpawner.newGame("raptor", UNITS, OPTIONS, {
				GetGroundHeight = count(100),
				GetUnitsInRectangle = count({}),
			})
			game:runTo(GRACE_END)
			calls = 0
			assert.is_nil(game.env.spawnCreepStructure("raptor_turret_basic_t2_v1", 96))
			assert.equal(5, calls) -- the height of each of the five positions
		end)

		it("tries to place one hive per second while there is none", function()
			local tries = {}
			game.env.SpawnBurrow = function()
				tries[#tries + 1] = game.frame
				return false
			end
			game:runTo(100 * 30) -- past the burrow spawn rate of 90 seconds
			assert.equal(100, #tries)
			for i = 2, #tries do
				assert.equal(30, tries[i] - tries[i - 1])
			end
		end)

		it("publishes the number of hives as soon as they stand", function()
			game:runTo(GRACE_END)
			assert.equal(#game:unitsOf(PveSpawner.PVE_TEAM), game.rulesParams.raptor_hiveCount)
		end)
	end)

	describe("damage", function()
		local OTHER_TEAM = 2
		local BERSERK = "raptor_land_swarmer_brood_t2_v1" -- charges with a chance of 1

		local function preDamaged(unitID, damage, attackerID)
			local unit, attacker = game.units[unitID], game.units[attackerID]
			return game.gadget:UnitPreDamaged(
				unitID,
				unit.def.id,
				unit.team,
				damage,
				false,
				1,
				nil,
				attackerID,
				attacker.def.id,
				attacker.team
			)
		end

		local function damaged(unitID, attackerID)
			local unit, attacker = game.units[unitID], game.units[attackerID]
			game.gadget:UnitDamaged(
				unitID,
				unit.def.id,
				unit.team,
				100,
				false,
				1,
				nil,
				attackerID,
				attacker.def.id,
				attacker.team
			)
		end

		local function runToQueen()
			while game.rulesParams.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
				game:runTo(game.frame + 30)
			end
			for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
				if game.created[unitID].name == "raptor_queen_epic" then
					return unitID
				end
			end
		end

		it("ignores fights between other teams", function()
			game:runTo(100)
			local victim = game:createUnit("armpw", 500, 500, PveSpawner.PLAYER_TEAM)
			local attacker = game:createUnit("armpw", 600, 500, OTHER_TEAM)
			local damage, impulse = preDamaged(victim, 100, attacker)
			assert.equal(100, damage)
			assert.equal(1, impulse)
			damaged(victim, attacker)
			assert.is_nil(game.env.UnitReactionsTimeout[victim])
			assert.is_nil(game.env.UnitLifetimeResetTimeout[victim])
		end)

		it("still lets the raptor of another team charge", function()
			game = PveSpawner.newGame("raptor", UNITS, OPTIONS, {
				GetUnitSeparation = function()
					return 100
				end,
			})
			game:runTo(100)
			local victim = game:createUnit("armpw", 500, 500, PveSpawner.PLAYER_TEAM)
			local attacker = game:createUnit(BERSERK, 600, 500, OTHER_TEAM)
			damaged(victim, attacker)
			assert.equal(attacker, game.orders[#game.orders].unitID)
		end)

		it("still weakens the damage of and to a queen that was given away", function()
			local queenID = runToQueen()
			game:runTo(game.frame + 60) -- her health is known
			local queen = game.units[queenID]
			queen.team = OTHER_TEAM
			assert.not_equal(1000, (preDamaged(queenID, 1000, game.commanderID)))
			assert.not_equal(1000, (preDamaged(game.commanderID, 1000, queenID)))
			damaged(queenID, game.commanderID)
			game:runTo(game.frame + 30)
			assert.is_truthy(game.rulesParams.pveBossInfo:find("playerDamages[^}]*100"))
		end)

		it("shares the lightning of a stagger among the queens", function()
			local QUEENS = 40
			local options = { raptor_queen_count = QUEENS }
			for key, value in pairs(OPTIONS) do
				options[key] = value
			end
			game = PveSpawner.newGame("raptor", UNITS, options, {
				AddUnitDamage = function() end,
			})
			local queenID = runToQueen()
			game:runTo(game.frame + QUEENS * 30 + 30)
			local bolts = 0
			game.env.GG.SpawnEnvironmentalLightning = function()
				bolts = bolts + 1
			end
			for _ = 1, 200 do
				preDamaged(queenID, 1e6, game.commanderID)
			end
			game:runTo(game.frame + 30)
			assert.is_true(game.rulesParams.raptorQueenStaggerActive)
			assert.equal(QUEENS * 7 * 2, bolts) -- the burst and the first second
			game:runTo(game.frame + 30)
			assert.equal(QUEENS * 7 * 3, bolts)
		end)
	end)
end)

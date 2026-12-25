local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local OTHER_PLAYERS = { 3, 4, 5, 6, 7, 8, 9, 10 }
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local TURRET = "raptor_turret_basic_t2_v1"
local HIVE = "raptor_hive"
local LAST, SECOND_LAST = "epic", "veryhard"

-- Numbers of its own, so that the balance can change without this spec.
local ROWS = {
	[SECOND_LAST] = {
		gracePeriod = 300,
		queenTime = 3000,
		angerBonus = 4,
		damageMod = 1.25,
		minRaptors = 4,
		burrowSpawnRate = 111,
	},
	[LAST] = {
		gracePeriod = 200,
		queenTime = 2000,
		raptorSpawnRate = 30,
		burrowSpawnRate = 90,
		turretSpawnRate = 19.5,
		queenSpawnMult = 3,
		angerBonus = 8,
		maxXP = 2,
		spawnChance = 0.5,
		damageMod = 1.5,
		healthMod = 1.75,
		maxBurrows = 100,
		minRaptors = 8,
		maxRaptors = 40,
		raptorPerPlayerMultiplier = 0.25,
		queenResistanceMult = 2,
		queenStagger = { health = 1000, time = 30 },
	},
}

describe("pve anger", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local params ---@type table<string, any>

	---@param setup PveGameSetup|nil `config` changes the settings above
	local function newGame(setup)
		setup = setup or {}
		setup.files = { "anger" }
		setup.options = setup.options or {}
		setup.options.raptor_difficulty = setup.options.raptor_difficulty or LAST
		local adjust = setup.config
		setup.config = function(config)
			for name, row in pairs(ROWS) do
				table.mergeInPlace(config.difficultyParameters[config.difficulties[name]], row)
			end
			for key, value in pairs(config.difficultyParameters[config.difficulty]) do
				config[key] = value
			end
			config.raptorSpawnMultiplier = 2
			config.economyScale = 1
			config.bossFightWaveSizeScale = 10
			config.buildingAngerShare = 0.25
			config.teamDeathScaling = { waves = 0, limits = 1 }
			if adjust then
				adjust(config)
			end
		end
		game = PveSupport.newGame("raptors", setup)
		pve, params = game.pve, game.rulesParams
		game:runTo(1)
	end

	-- Anger is updated half a second after each second. What is between the two times is left out.
	local function jumpToSecond(second)
		game.frame = second * 30 + 15
		game:runTo(game.frame + 1)
	end

	local function kill(name, attackerID)
		local unitID = game:createUnit(name, 3000, 3000, PVE_TEAM)
		if name == HIVE then
			pve.burrows[unitID] = true
		end
		game:destroyUnit(unitID, attackerID)
		pve.burrows[unitID] = nil
	end

	local function assertNear(expected, actual, name)
		assert.near(expected, actual, math.abs(expected) * 1e-5 + 1e-9, name)
	end

	it("publishes nine rules params while it loads, all numbers", function()
		local world = PveSupport.newWorld("raptors", { files = { "anger" }, options = { raptor_difficulty = LAST } })
		world:load()
		local types = {}
		for name, value in pairs(world.rulesParams) do
			types[name] = type(value)
		end
		assert.same({
			raptorQueenTime = "number",
			raptorQueenAnger = "number",
			raptorTechAnger = "number",
			raptorGracePeriod = "number",
			raptorDifficulty = "number",
			RaptorQueenAngerGain_Base = "number",
			RaptorQueenAngerGain_Aggression = "number",
			RaptorQueenAngerGain_Eco = "number",
			BossFightStarted = "number",
		}, types)
	end)

	it("starts with the settings of the difficulty", function()
		newGame()
		assert.equal(2200, params.raptorQueenTime)
		assert.equal(200, params.raptorGracePeriod)
		assert.equal(6, params.raptorDifficulty)
		assertNear(0.05, params.RaptorQueenAngerGain_Base)
		for _, name in ipairs({
			"raptorQueenAnger",
			"raptorTechAnger",
			"RaptorQueenAngerGain_Aggression",
			"RaptorQueenAngerGain_Eco",
			"BossFightStarted",
		}) do
			assert.equal(0, params[name], name)
		end
		assert.equal(2200, pve.bossSecond)
		assert.equal(20 * 30, pve.turretInterval) -- 19.5 seconds, rounded up
		assert.equal(200, pve.maxBurrows) -- all of these twice, for the spawn multiplier
		assert.equal(80, pve.maxWaveSize)
		assert.equal(16, pve.minWaveSize)
		assert.equal(16, pve.currentMaxWaveSize)
		assert.same(
			{ Health = 1000, CurrentHealth = 999, Time = 30, CurrentTimer = 31, currentlyStaggered = false },
			pve.bossStagger
		)
	end)

	it("goes on from the grace period to the second round of an endless game", function()
		newGame({ options = { raptor_endless = true, raptor_graceperiodmult = 2, raptor_queentimemult = 0.5 } })
		local deaths = { -- by second
			[150] = { HIVE },
			[300] = { HIVE, HIVE, HIVE, TURRET, RAPTOR },
			[600] = { HIVE, HIVE, HIVE, HIVE, HIVE, HIVE, HIVE, HIVE },
			[1900] = { TURRET, TURRET },
		}
		local expected = {
			-- tech anger, boss anger, aggression, its gain, minimum of burrows, wave size
			[50] = { 0, 0, 0, 0, 2, 16 },
			[151] = { 2, 0, 3, 0, 4, 18 },
			[199] = { 3, 0, 3, 0, 4, 18 },
			[200] = { 3, 1, 3, 0.0560385, 1, 18 },
			[301] = { 5, 10, 14, 0.2666067, 1, 20 },
			[500] = { 10, 54, 5, 0.09832505, 1, 23 },
			[601] = { 12, 66, 35, 0.6323846, 1, 24 },
			[900] = { 19, 100, 7, 0.1412806, 1, 29 },
			[1299] = { 28, 100, 1, 0.01912017, 1, 34 },
			[1301] = { 28, 100, 1, 0.01892944, 4, 4 },
			[1499] = { 33, 100, 0, 0.007016294, 4, 4 },
			[1500] = { 0, 0, 0, 0.006981213, 4, 24 },
			[1501] = { 20, 1, 0, 0, 1, 24 },
			[1901] = { 26, 21, 1, 0.02388, 1, 49 },
			[2100] = { 28, 34, 0, 0.008806988, 1, 51 },
		}
		local QUEEN_AT, QUEEN_DEAD_AT = 1300, 1500
		for second = 1, 2100 do
			jumpToSecond(second)
			for _, name in ipairs(deaths[second] or {}) do
				kill(name, game.commanderID)
			end
			if second == QUEEN_AT then
				pve.nSpawnedBosses = 1
			elseif second == QUEEN_DEAD_AT then
				pve.nSpawnedBosses = 0
				pve.updateDifficultyForSurvival()
			end
			local row = expected[second]
			if row then
				local where = "second " .. second
				assert.equal(row[1], params.raptorTechAnger, where)
				assert.equal(row[2], params.raptorQueenAnger, where)
				assert.equal(row[3], params.raptorPlayerAggressionLevel, where)
				assertNear(row[4], params.RaptorQueenAngerGain_Aggression, where)
				assert.equal(row[5], pve.minBurrows, where)
				assert.equal(row[6], pve.currentMaxWaveSize, where)
				assert.equal(params.raptorTechAnger, pve.waveParameters.waveTechAnger, where)
			end
		end
	end)

	it("asks for more burrows in a boss fight only when the game is endless", function()
		for isEndless, minBurrows in pairs({ [false] = 1, [true] = 4 }) do
			newGame({ options = { raptor_endless = isEndless } })
			jumpToSecond(300)
			assert.equal(1, pve.minBurrows)
			pve.nSpawnedBosses = 1
			jumpToSecond(301)
			assert.equal(minBurrows, pve.minBurrows)
		end
	end)

	describe("in an endless game", function()
		it("takes the next difficulty while there is one, with the time to the boss of the round", function()
			newGame({ options = { raptor_difficulty = SECOND_LAST } })
			local config = pve.config
			assert.equal(3000, config.bossTime)
			config.maxXP = 5 -- it grows with every burrow that is destroyed
			jumpToSecond(600)
			pve.playerAggression, pve.bossAngerAggressionLevel, pve.nSpawnedBosses = 30, 4, 1
			pve.updateDifficultyForSurvival()

			assert.equal(6, pve.difficultyCounter)
			assert.equal(2, pve.endlessLoopCounter)
			assert.is_true(pve.pastFirstBoss)
			assert.equal(2000, config.bossTime) -- the third round has a third less
			assertNear(600 + 16 / 30 - 1, config.gracePeriod)
			assertNear(2000 + 600 + 16 / 30 - 1, pve.bossSecond)
			assert.equal(300, config.gracePeriodInitial)
			assertNear(0.05, params.RaptorQueenAngerGain_Base)
			for name, value in pairs({
				spawnMultiplier = 2, -- as before
				damageMod = 1.5,
				healthMod = 1.75,
				bossResistanceMult = 2,
				maxXP = 2,
				angerBonus = 8,
				burrowSpawnRate = 90,
				spawnRate = 30,
				bossSpawnMult = 3,
			}) do
				assert.equal(value, config[name], name)
			end
			assert.equal(20 * 30, pve.turretInterval)
			assert.equal(16, pve.minWaveSize)
			assert.equal(16, pve.currentMaxWaveSize)
			assert.equal(1000, pve.bossStagger.Health)
			for _, name in ipairs({ "bossAnger", "techAnger", "playerAggression", "bossAngerAggressionLevel" }) do
				assert.equal(0, pve[name], name)
			end
			assert.equal(0, pve.waveParameters.waveTechAnger)
			assert.equal(0, params.raptorQueenAnger)
			assert.equal(0, params.raptorTechAnger)
		end)

		it("makes the last difficulty harder each round after it", function()
			newGame()
			local config = pve.config
			local rows = table.copy(config.difficultyParameters)
			-- boss time, its share of anger per second, damageMod, healthMod, bossResistanceMult, spawnMultiplier,
			-- minWaveSize, maxWaveSize, maxBurrows
			local expected = {
				{ 2000, 0.05, 1.75, 2, 2.5, 3, 24, 120, 300 },
				{ 1334, 0.0749625, 2, 2.25, 3, 4, 32, 160, 400 },
				{ 1000, 0.1, 2.25, 2.5, 3.5, 5, 40, 200, 500 },
				{ 800, 0.125, 2.5, 2.75, 4, 6, 48, 240, 600 },
			}
			for round, row in ipairs(expected) do
				local now = 3000 * round
				jumpToSecond(now)
				config.maxXP = 7
				pve.bossStagger.CurrentHealth, pve.bossStagger.currentlyStaggered = 5, true
				pve.updateDifficultyForSurvival()

				local where = "round " .. round
				assert.equal(6, pve.difficultyCounter, where)
				assert.equal(round + 1, pve.endlessLoopCounter, where)
				assert.equal(row[1], config.bossTime, where)
				assertNear(now + 16 / 30 - 1, config.gracePeriod, where)
				assertNear(row[1] + config.gracePeriod, pve.bossSecond, where)
				assertNear(row[2], params.RaptorQueenAngerGain_Base, where)
				assert.equal(row[3], config.damageMod, where)
				assert.equal(row[4], config.healthMod, where)
				assert.equal(row[5], config.bossResistanceMult, where)
				assert.equal(row[6], config.spawnMultiplier, where)
				assert.equal(row[7], pve.minWaveSize, where)
				assert.equal(row[8], pve.maxWaveSize, where)
				assert.equal(row[9], pve.maxBurrows, where)
				assert.equal(2, config.maxXP, where)
				assert.equal(999, pve.bossStagger.CurrentHealth, where)
				assert.is_false(pve.bossStagger.currentlyStaggered, where)
			end
			assert.same(rows, config.difficultyParameters)
			assert.equal(2200, params.raptorQueenTime) -- of the first round
			assert.equal(200, params.raptorGracePeriod)
		end)
	end)

	describe("player teams", function()
		-- 0 and 4 are players, 1 the PvE team, 5 an ally of it, 3 another PvE AI, 2 Gaia
		local function manyTeams(deadTeams)
			return {
				GetTeamList = function(allyTeamID)
					return allyTeamID and { allyTeamID } or { 0, 1, 2, 3, 4, 5 }
				end,
				GetTeamInfo = function(teamID)
					local isAI = teamID == 1 or teamID == 3
					return teamID, 0, deadTeams[teamID] == true, isAI, "", teamID == 5 and 1 or teamID, 1
				end,
				GetTeamLuaAI = function(teamID)
					return teamID == 1 and "RaptorsAI" or teamID == 3 and "ScavengersAI" or nil
				end,
			}
		end
		local deadTeams ---@type table<number, boolean>

		before_each(function()
			deadTeams = {}
			newGame({ engine = manyTeams(deadTeams) })
		end)

		local function counts()
			return { pve.waveTeamCount, pve.limitTeamCount }
		end

		it("are those that are neither Gaia nor PvE", function()
			assert.same({ 2, 2 }, counts())
		end)

		it("count after their death as far as the config says", function()
			for _, teamID in ipairs({ 3, 5, 2, 4, 4 }) do
				game:callin("TeamDied", teamID)
			end
			assert.same({ 2, 1 }, counts())
			pve.config.teamDeathScaling.waves, pve.config.teamDeathScaling.limits = 0.5, 0
			game:callin("TeamDied", 0)
			assert.same({ 1, 2 }, counts())
		end)

		it("count the same after a reload", function()
			deadTeams[4], deadTeams[3] = true, true
			game:runTo(10)
			game:reload()
			pve = game.pve
			assert.same({ 2, 1 }, counts())
		end)
	end)

	describe("with player teams that die", function()
		local function assertTeams(waveTeams, minBurrows)
			local scale = 2 * (0.75 + 0.25 * waveTeams)
			assertNear(8 * scale, pve.minWaveSize)
			assertNear(40 * scale, pve.maxWaveSize)
			assertNear(100 * 2 * (0.75 + 0.25 * math.min(waveTeams, 8)), pve.maxBurrows)
			jumpToSecond(100) -- the middle of the grace period
			assert.equal(minBurrows, pve.minBurrows)
		end

		-- nine teams at the start, one after
		local function othersDie(scaling)
			newGame({
				engine = {
					GetTeamList = function(allyTeamID)
						return allyTeamID and { allyTeamID }
							or { PLAYER_TEAM, PVE_TEAM, PveSupport.GAIA_TEAM, unpack(OTHER_PLAYERS) }
					end,
				},
				config = scaling and function(config)
					config.teamDeathScaling = scaling
				end,
			})
			assertTeams(9, 9)
			for _, teamID in ipairs(OTHER_PLAYERS) do
				game.env.Spring.KillTeam(teamID)
			end
		end

		it("keeps the waves and the burrow limit by default, but not the burrows that have to stand", function()
			othersDie()
			assertTeams(9, 3)
		end)

		it("follows the living teams when the settings say so, also in the next round", function()
			othersDie({ waves = 1, limits = 1 })
			assertTeams(1, 3)
			pve.updateDifficultyForSurvival()
			assert.equal(24, pve.minWaveSize)
		end)
	end)

	describe("when a unit of the PvE team dies", function()
		before_each(function()
			newGame()
		end)

		it("counts the unit and the burrow", function()
			kill(RAPTOR)
			kill(HIVE)
			kill(HIVE, game.commanderID)
			game:destroyUnit(game:createUnit("armpw", 500, 500, PLAYER_TEAM), game.commanderID)
			assert.equal(3, params.raptorKills)
			assert.equal(2, params.raptor_hiveKills)
		end)

		it("rises with burrows that players destroy, and less with other buildings", function()
			kill(HIVE, game.commanderID)
			assert.equal(4, pve.playerAggression) -- 8 by a spawn multiplier of 2
			assertNear(2.02, pve.config.maxXP)
			kill(TURRET, game.commanderID)
			assert.equal(5, pve.playerAggression)
			kill(RAPTOR, game.commanderID)
			assert.equal(5, pve.playerAggression)
			assertNear(2.02, pve.config.maxXP)
			jumpToSecond(1)
			assertNear(4.975, pve.playerAggression)
			assert.equal(4, params.raptorPlayerAggressionLevel)
		end)

		it("does not rise when its own units or nobody destroyed it", function()
			local own = game:createUnit(TURRET, 3000, 3000, PVE_TEAM)
			for _, name in ipairs({ HIVE, TURRET }) do
				kill(name, own)
				kill(name)
			end
			assert.equal(0, pve.playerAggression)
			assert.equal(2, pve.config.maxXP)
		end)

		it("only counts the unit when the game is over", function()
			pve.gameOver = 1
			kill(HIVE, game.commanderID)
			assert.equal(1, params.raptorKills)
			assert.is_nil(params.raptor_hiveKills)
			assert.equal(0, pve.playerAggression)
		end)

		it("needs no param for the burrows", function()
			pve.names.rulesParams.burrowKills = nil
			kill(HIVE, game.commanderID)
			assert.equal(1, params.raptorKills)
			assert.is_nil(params.raptor_hiveKills)
			assert.equal(4, pve.playerAggression)
		end)
	end)

	it("scales the tech anger of the waves by what the mode says", function()
		newGame()
		local scale ---@type number?
		pve.mode.difficultyScale = function()
			return scale
		end
		jumpToSecond(1200)
		assert.equal(51, pve.techAnger) -- 1000.5 of 2000 seconds, rounded up
		assert.equal(0, pve.waveParameters.waveTechAnger) -- not known yet
		scale = 0.5
		jumpToSecond(1201)
		assert.equal(25.5, pve.waveParameters.waveTechAnger)
		scale = nil
		jumpToSecond(1300)
		assert.equal(25.5, pve.waveParameters.waveTechAnger)
		scale = 1.5
		jumpToSecond(20000)
		assert.equal(991, params.raptorTechAnger)
		assert.equal(999, pve.waveParameters.waveTechAnger)
	end)
end)

describe("pve anger of scavengers", function()
	local BEACON = "scavbeacon_t1_scav"
	local game ---@type PveGame
	local pve ---@type PveContext
	local params ---@type table<string, any>

	local function newGame(options, adjust, engine)
		game = PveSupport.newGame("scavengers", {
			files = { "anger" },
			options = options,
			config = adjust,
			engine = engine,
		})
		pve, params = game.pve, game.rulesParams
		game:runTo(1)
	end

	-- as in the other games above
	local function jumpToSecond(world, second)
		world.frame = second * 30 + 15
		world:runTo(world.frame + 1)
	end

	local function kill(name, attackerID)
		local unitID = game:createUnit(name, 3000, 3000, PVE_TEAM)
		if name == BEACON then
			pve.burrows[unitID] = true
		end
		game:destroyUnit(unitID, attackerID)
		pve.burrows[unitID] = nil
	end

	it("publishes the nine rules params that the interface knows while it loads, all numbers", function()
		local world = PveSupport.newWorld("scavengers", { files = { "anger" } })
		world:load()
		local types = {}
		for name, value in pairs(world.rulesParams) do
			types[name] = type(value)
		end
		assert.same({
			scavBossTime = "number",
			scavBossAnger = "number",
			scavTechAnger = "number",
			scavGracePeriod = "number",
			scavDifficulty = "number",
			ScavBossAngerGain_Base = "number",
			ScavBossAngerGain_Aggression = "number",
			ScavBossAngerGain_Eco = "number",
			BossFightStarted = "number",
		}, types)
	end)

	it("rounds boss anger with what aggression added to it, and never goes above 100", function()
		newGame(nil, function(config)
			config.gracePeriod, config.bossTime = 100, 1000
		end)
		jumpToSecond(game, 305) -- 20.55 by time
		assert.equal(21, params.scavBossAnger)
		pve.bossAngerAggressionLevel = 2.6
		jumpToSecond(game, 305)
		assert.equal(24, pve.bossAnger)
		pve.bossAngerAggressionLevel = 200
		jumpToSecond(game, 306)
		assert.equal(100, pve.bossAnger)
	end)

	it("rises with beacons that players destroy, and with no other building", function()
		newGame(nil, function(config)
			config.angerBonus = 5
		end)
		kill("armllt_scav", game.commanderID)
		kill("armpw_scav", game.commanderID)
		kill(BEACON)
		assert.equal(0, pve.playerAggression)
		kill(BEACON, game.commanderID)
		assert.equal(5, pve.playerAggression)
		assert.equal(4, params.scavKills)
		assert.is_nil(params.scav_hiveKills) -- the interface has no such number of scavengers
	end)

	it("leaves the anger of the waves to them, unless the config says otherwise", function()
		for _, keepsWaveAnger in ipairs({ true, false }) do
			newGame(nil, function(config)
				assert.is_true(config.waveRules.keepsWaveAnger)
				config.waveRules.keepsWaveAnger = keepsWaveAnger
			end)
			pve.mode.difficultyScale = function()
				return 0.5
			end
			pve.waveParameters.waveTechAnger = 7
			jumpToSecond(game, 1200)
			assert.is_true(pve.techAnger > 20)
			assert.equal(keepsWaveAnger and 7 or pve.techAnger * 0.5, pve.waveParameters.waveTechAnger)
		end
	end)

	-- To be removed together with luarules/gadgets/scav_spawner_defense.lua.
	describe("compared with the gadget they had before", function()
		local old ---@type PveSpawnerGame

		-- Reads a local of the old gadget through one of its functions, or sets it.
		local function oldLocal(fn, wanted, value)
			for i = 1, math.huge do
				local name, current = debug.getupvalue(fn, i)
				if assert(name, wanted) == wanted then
					if value ~= nil then
						debug.setupvalue(fn, i, value)
					end
					return current
				end
			end
		end

		local function assertSame(where)
			for _, name in ipairs({
				"scavBossTime",
				"scavBossAnger",
				"scavTechAnger",
				"scavGracePeriod",
				"scavPlayerAggressionLevel",
				"ScavBossAngerGain_Base",
				"ScavBossAngerGain_Aggression",
				"ScavBossAngerGain_Eco",
				"scavKills",
			}) do
				assert.equal(old.rulesParams[name], params[name], where .. name)
			end
			local gameFrame, wave, nextRound = old.gadget.GameFrame, old.env.Wave, old.env.updateDifficultyForSurvival
			assert.equal(oldLocal(gameFrame, "minBurrows"), pve.minBurrows, where .. "minBurrows")
			assert.equal(oldLocal(gameFrame, "maxBurrows"), pve.maxBurrows, where .. "maxBurrows")
			assert.equal(oldLocal(wave, "currentMaxWaveSize"), pve.currentMaxWaveSize, where .. "currentMaxWaveSize")
			assert.equal(oldLocal(wave, "limitTeamCount"), pve.limitTeamCount, where .. "limitTeamCount")
			assert.equal(oldLocal(nextRound, "minWaveSize"), pve.minWaveSize, where .. "minWaveSize")
			assert.equal(oldLocal(nextRound, "bossTime"), pve.bossSecond, where .. "bossSecond")
		end

		-- every number of the settings: the difficulty and what the game changed
		local function assertSameConfig(where)
			local count = 0
			for name, value in pairs(oldLocal(old.env.Wave, "config")) do
				if type(value) == "number" then
					local neutralName = pve.names.configNames[name] or name
					assert.equal(value, pve.config[neutralName], where .. neutralName)
					count = count + 1
				end
			end
			assert.is_true(count > 20)
			assert.same(oldLocal(old.env.updateDifficultyForSurvival, "bossStagger"), pve.bossStagger)
		end

		local function killBeacon(isByPlayer)
			kill(BEACON, isByPlayer and game.commanderID or nil)
			local unitID = old:createUnit(BEACON, 3000, 3000, PVE_TEAM)
			old.env.SetupBurrow(unitID, 3000, 100, 3000)
			old:destroyUnit(unitID, isByPlayer and old.commanderID or nil)
		end

		local function startBoth(options)
			local engine = {
				GetTeamList = function(allyTeamID)
					return allyTeamID and { allyTeamID }
						or { PLAYER_TEAM, PVE_TEAM, PveSupport.GAIA_TEAM, OTHER_PLAYERS[1], OTHER_PLAYERS[2] }
				end,
			}
			newGame(options, nil, engine)
			old = PveSpawner.newGame("scav", PveSupport.defs(), options, engine)
			old.env.SpawnBurrow = function() end
			old.env.SpawnBoss = function() end
			old:runTo(1)
		end

		for name, multipliers in pairs({
			["a short game"] = { grace = 0.2, boss = 0.1, count = 1 },
			["a game with a long grace period"] = { grace = 2, boss = 0.3, count = 3 },
		}) do
			it("is the same each second of " .. name .. ", through four more rounds", function()
				startBoth({
					scav_difficulty = "hard", -- two more difficulties, then harder rounds of the last one
					scav_endless = true,
					scav_graceperiodmult = multipliers.grace,
					scav_bosstimemult = multipliers.boss,
					scav_spawncountmult = multipliers.count,
				})
				assertSame("at load: ")
				assertSameConfig("at load: ")

				local rounds, second, bossUntil = 0, 0, nil
				local highestAggression = 0
				while rounds < 4 do
					second = second + 1
					assert.is_true(second < 20000)
					if second % 41 == 0 or second % 97 < 3 then
						killBeacon(second % 5 > 0)
					end
					if second == 300 then
						game.env.Spring.KillTeam(OTHER_PLAYERS[1])
						old.env.Spring.KillTeam(OTHER_PLAYERS[1])
					end
					jumpToSecond(game, second)
					jumpToSecond(old, second)
					assertSame(("round %d second %d: "):format(rounds, second))
					highestAggression = math.max(highestAggression, params.scavPlayerAggressionLevel)

					if not bossUntil and pve.bossAnger >= 100 then
						bossUntil = second + 60
						pve.nSpawnedBosses = 1
						oldLocal(old.env.updateSpawnBoss, "nSpawnedBosses", 1)
					elseif bossUntil == second then
						bossUntil = nil
						rounds = rounds + 1
						pve.nSpawnedBosses = 0
						pve.updateDifficultyForSurvival()
						old.env.updateDifficultyForSurvival()
						assertSame(("start of round %d: "):format(rounds))
						assertSameConfig(("start of round %d: "):format(rounds))
					end
				end
				assert.equal(6, pve.difficultyCounter)
				assert.equal(5, pve.endlessLoopCounter)
				assert.is_true(highestAggression > 0)
			end)
		end
	end)
end)

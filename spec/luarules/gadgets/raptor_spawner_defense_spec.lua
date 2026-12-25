local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local base64 = require("common/luaUtilities/base64")

local GADGET_PATH = "luarules/gadgets/raptor_spawner_defense.lua"

local UNITS = PveSpawner.realDefs()
local HIVE = "raptor_hive"
local QUEEN = "raptor_queen_epic"
local GAIA_TEAM = 2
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

	local function newGame(options, engine)
		for key, value in pairs(OPTIONS) do
			options[key] = value
		end
		game = PveSpawner.newGame("raptor", UNITS, options, engine)
	end

	local function reload()
		SpecEnv.include(game.env, GADGET_PATH)
		game:callin("Initialize")
	end

	-- For this reload and the ones after it.
	local function reloadWithConfig(adjust)
		local include = game.env.VFS.Include
		game.env.VFS.Include = function(path, ...)
			local result = include(path, ...)
			if path == "luarules/configs/raptor_spawn_defs.lua" then
				adjust(result)
			end
			return result
		end
		reload()
	end

	local function upvaluesOf(func)
		local values = {}
		for i = 1, math.huge do
			local name, value = debug.getupvalue(func, i)
			if not name then
				return values
			end
			values[name] = value
		end
	end

	local function runToQueen()
		while game.rulesParams.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, game.rulesParams.BossFightStarted)
		return game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[QUEEN].id)[1]
	end

	it("loses the game when its queen is killed", function()
		local params = game.rulesParams
		runToQueen()
		assert.is_true(params.raptorQueenHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.equal(1, params.raptorQueensKilled)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		game:runTo(game.frame + 30)
	end)

	it("starts again without killed queens in an endless game", function()
		newGame({ raptor_endless = true })
		local params = game.rulesParams
		game:destroyUnit(runToQueen(), game.commanderID)
		assert.equal(0, params.BossFightStarted)
		assert.equal(0, params.raptorQueenHealth)
		assert.equal(0, params.raptorQueensKilled)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])
	end)

	-- Gives the raptors this many hives without a unit, and counts from then on how often they try to place another one.
	local function hiveTries(hives)
		local tries = { count = 0 }
		for i = 1, hives do
			game.env.SetupBurrow(1e6 + i, 3000, 100, 3000)
		end
		game.env.SpawnBurrow = function()
			tries.count = tries.count + 1
			return false
		end
		return tries
	end

	it("may have more hives in the next round of an endless game", function()
		newGame({ raptor_endless = true })
		game:destroyUnit(runToQueen(), game.commanderID)
		game.env.Wave = function() end
		local tries = hiveTries(1500) -- a player allows 1000 in the first round
		game:runTo(game.frame + 100 * 30)
		assert.is_true(tries.count > 0)
	end)

	it("sends another queen when one is destroyed on her creation", function()
		local unitCreated, stillborn = game.gadget.UnitCreated, nil
		game.gadget.UnitCreated = function(self, unitID, unitDefID, unitTeam)
			unitCreated(self, unitID, unitDefID, unitTeam)
			if unitDefID == UNITS.byName[QUEEN].id and not stillborn then
				stillborn = unitID
				game:destroyUnit(unitID)
			end
		end
		local queenID = runToQueen()
		assert.is_number(stillborn)
		assert.not_equal(stillborn, queenID)
		assert.is_nil(game.units[queenID].isDead)
		game:runTo(game.frame + 300)
		game:destroyUnit(queenID, game.commanderID)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
	end)

	it("goes on when the engine knows no health for its queens, also when one dies", function()
		local unknown, getUnitHealth = true, nil
		newGame({ raptor_queen_count = 2 }, {
			GetUnitHealth = function(unitID)
				if type(unitID) == "number" or not unknown then -- the boss health is asked for with a string
					return getUnitHealth(tonumber(unitID))
				end
			end,
		})
		getUnitHealth = function(unitID)
			local unit = game.units[unitID]
			return unit.health, unit.def.health
		end
		local queenID = runToQueen()
		game:runTo(game.frame + 60)
		assert.equal(0, game.rulesParams.raptorQueenHealth)
		game:destroyUnit(queenID, game.commanderID)
		game:runTo(game.frame + 60)
		assert.equal(1, game.rulesParams.raptorQueensKilled)
		unknown = false
		game:runTo(game.frame + 30)
		assert.is_true(game.rulesParams.raptorQueenHealth > 0)
	end)

	it("puts a queen without a hive into its start box, even where players see her", function()
		newGame({}, {
			IsPosInLos = function()
				return true
			end,
		})
		game:runTo(1)
		assert.equal(0, #game:unitsOf(PveSpawner.PVE_TEAM))
		local minX, minZ, maxX, maxZ = unpack(PveSpawner.PVE_BOX)
		for _ = 1, 20 do
			local queenID = game.env.SpawnQueen()
			local queen = game.created[queenID]
			assert.is_true(queen.x >= minX and queen.x <= maxX and queen.z >= minZ and queen.z <= maxZ)
			game:destroyUnit(queenID)
			game:runTo(game.frame + 2)
		end
	end)

	describe("with a polygon start box", function()
		local CORNERS = { { 2048, 0 }, { 4096, 0 }, { 2048, 4096 } } -- half of its bounding box
		local seenUntil -- players see the map from its north edge to here

		before_each(function()
			local boxes = '{"startboxes":[{"poly":[{"x":0,"y":0},{"x":80,"y":200}]},'
				.. '{"poly":[{"x":100,"y":0},{"x":200,"y":0},{"x":100,"y":200}]}]}'
			seenUntil = 0
			newGame({ mapmetadata_startbox_override = base64.Encode(boxes) }, {
				IsPosInLos = function(_, _, z, allyTeamID)
					return allyTeamID == PveSpawner.PLAYER_TEAM and z < seenUntil
				end,
			})
			game:runTo(1)
		end)

		local function assertInBox(unit)
			local right = CORNERS[2][1] - unit.z * (CORNERS[2][1] - CORNERS[1][1]) / CORNERS[3][2]
			assert.is_true(unit.x >= CORNERS[1][1] and unit.x <= right)
		end

		it("finds a place for a hive at the first try", function()
			for _ = 1, 20 do
				assert.is_true(game.env.SpawnBurrow())
				local hiveID = #game.created
				assert.equal(HIVE, game.created[hiveID].name)
				assertInBox(game.created[hiveID])
				game:destroyUnit(hiveID)
				game:runTo(game.frame + 2)
			end
		end)

		local function assertQueens(minZ)
			game.env.SpawnBurrow = function() -- she would come to a hive
				return false
			end
			for _ = 1, 20 do
				local queenID = assert(game.env.SpawnQueen())
				assertInBox(game.created[queenID])
				assert.is_true(game.created[queenID].z >= minZ)
				game:destroyUnit(queenID)
				game:runTo(game.frame + 2)
			end
		end

		it("finds a place that no player sees for a queen without a hive at the first try", function()
			seenUntil = 1500 -- more than half of the box
			assertQueens(seenUntil)
		end)

		it("finds a place for a queen without a hive at the first try when players see all of it", function()
			seenUntil = 4096
			assertQueens(0)
		end)
	end)

	describe("player teams that die", function()
		local OTHER_PLAYERS = { 3, 4, 5, 6, 7, 8, 9, 10 }
		local LIMITED_TURRET, RARE_TURRET = "raptor_turret_basic_t2_v1", "raptor_turret_acid_t2_v1"

		-- nine player teams; `scaling` replaces the one of the config, `adjust` may change more of it
		local function start(options, scaling, adjust)
			options.raptor_difficulty = "epic"
			game = PveSpawner.newGame("raptor", UNITS, options, {
				GetTeamList = function(allyTeamID)
					return allyTeamID and { allyTeamID }
						or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, GAIA_TEAM, unpack(OTHER_PLAYERS) }
				end,
			})
			reloadWithConfig(function(config)
				config.teamDeathScaling = scaling or config.teamDeathScaling
				if adjust then
					adjust(config)
				end
			end)
			game:callin("GameStart")
		end

		local function otherPlayersDie()
			for _, teamID in ipairs(OTHER_PLAYERS) do
				game.env.Spring.KillTeam(teamID)
			end
		end

		-- That the size of the waves and the number of hives are those the difficulty asks for against so many teams.
		local function assertWavesAgainst(teamCount, spawnMultiplier)
			local config = PveSpawner.loadConfig("raptor", UNITS, { raptor_difficulty = "epic" })
			local perTeam = config.raptorPerPlayerMultiplier
			local actual = upvaluesOf(upvaluesOf(game.env.updateDifficultyForSurvival).updatePlayerScaling)
			for name, expected in pairs({
				maxWaveSize = config.maxRaptors * (1 - perTeam + perTeam * teamCount),
				minWaveSize = config.minRaptors * (1 - perTeam + perTeam * teamCount),
				maxBurrows = config.maxBurrows * (1 - perTeam + perTeam * math.min(teamCount, 8)),
			}) do
				expected = expected * (spawnMultiplier or 1)
				assert.near(expected, actual[name], expected * 1e-5, name)
			end
		end

		-- At anger 0 half of the limit may stand: 8 turrets with one player team, 22 with eight or more.
		-- The rare one is far from its limit: 4 per wave with one player team, 11 with eight or more.
		local function setTurrets(config)
			config.spawnChance = 2 -- it grows during the grace period, this is over 100% from its middle on
			config.turretSpawnRate = 1e9
			config.raptorPerPlayerMultiplier = 0.25
			config.raptorTurrets = {
				[LIMITED_TURRET] = {
					minQueenAnger = -100,
					maxQueenAnger = 1000,
					spawnedPerWave = 100,
					maxExisting = 16,
				},
				[RARE_TURRET] = { minQueenAnger = -100, maxQueenAnger = 1000, spawnedPerWave = 4, maxExisting = 1000 },
			}
		end

		local function turretsOf(name)
			return game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[name].id)
		end

		local function assertTurretWave(limited, rare)
			for _, name in ipairs({ LIMITED_TURRET, RARE_TURRET }) do
				for _, unitID in ipairs(turretsOf(name)) do
					game:destroyUnit(unitID)
				end
			end
			game.env.GG.IsPosInRaptorScum = function()
				return true
			end
			game:runTo(math.max(game.frame, 180 * 30) + 10) -- in the grace period of 240 seconds
			game.env.spawnCreepStructuresWave()
			assert.equal(limited + 1, #turretsOf(LIMITED_TURRET)) -- it stops above the limit
			assert.equal(rare, #turretsOf(RARE_TURRET))
		end

		it("leave the waves and the hive limit as they were, but lower the number of turrets", function()
			start({}, nil, setTurrets)
			assertWavesAgainst(9)
			assertTurretWave(22, 11)
			otherPlayersDie()
			assertWavesAgainst(9)
			assertTurretWave(8, 4)
		end)

		it("lower the number of turrets by the share in the config", function()
			start({}, { waves = 0, limits = 0.5 }, setTurrets)
			assertTurretWave(22, 11)
			otherPlayersDie()
			assertWavesAgainst(9)
			assertTurretWave(16, 8) -- as with five teams
		end)

		it("lower the number of hives that stand at the end of the grace period", function()
			local function hivesAtEnd(scaling, othersDie)
				start({}, scaling, function(config)
					config.gracePeriod = 60
					config.burrowSpawnRate = 1e9
				end)
				local hives = 0
				game.env.SpawnBurrow = function()
					hives = hives + 1
					game.env.SetupBurrow(1e6 + hives, 3000, 100, 3000)
					return true
				end
				if othersDie then
					otherPlayersDie()
				end
				game:runTo(60 * 30 - 1)
				return hives
			end
			assert.equal(16, hivesAtEnd(nil, false))
			assert.equal(4, hivesAtEnd(nil, true))
			assert.equal(10, hivesAtEnd({ waves = 0, limits = 0.5 }, true))
			assert.equal(16, hivesAtEnd({ waves = 1, limits = 0 }, true))
		end)

		it("shrink the waves by the share in the config, also in the next round of an endless game", function()
			for share, teamCount in pairs({ [0] = 9, [0.5] = 5, [0.75] = 3, [1] = 1 }) do
				start({}, { waves = share, limits = 1 })
				assertWavesAgainst(9)
				otherPlayersDie()
				assertWavesAgainst(teamCount)
				game.gadget:TeamDied(OTHER_PLAYERS[1]) -- counted once
				assertWavesAgainst(teamCount)
				game.env.updateDifficultyForSurvival()
				assertWavesAgainst(teamCount, 2)
			end
		end)

		it("change the size of real waves only when the config says so, early in the game and late", function()
			local function meanWave()
				game:runTo(game.frame + 60) -- the size is set once per second, from the anger of the second before
				local sum = 0
				for _ = 1, 100 do
					sum = sum + game.env.Wave()
				end
				return sum / 100
			end
			for _, share in ipairs({ 0, 1 }) do
				-- the late one is five minutes before the queen, when most of the size is what the anger adds
				for _, lateFrame in ipairs({ 0, 25 * 60 * 30 }) do
					start({
						raptor_graceperiodmult = 0.1,
						raptor_spawncountmult = 5, -- else a wave is little more than one squad of each hive
					}, { waves = share, limits = 1 })
					game:runTo(GRACE_END + 100)
					game.frame = math.max(game.frame, lateFrame)
					local before = meanWave()
					assert.equal(lateFrame > 0, game.rulesParams.raptorTechAnger > 75)
					assert.equal(0, game.rulesParams.BossFightStarted)
					otherPlayersDie()
					local ratio = meanWave() / before
					if share == 1 then
						assert.is_true(ratio < 0.6, ratio) -- a third, plus what the last squads are over it
					else
						assert.near(1, ratio, 0.2)
					end
				end
			end
		end)

		it("lower the number of hives that may stand only when the config says so", function()
			for _, share in ipairs({ 0, 1 }) do
				start({ raptor_spawncountmult = 5 }, { waves = share, limits = 1 })
				game:runTo(1)
				local tries = hiveTries(5500) -- nine players allow 13750, one 5000
				game:runTo(100 * 30) -- a hive every 90 seconds
				assert.is_true(tries.count > 0)
				otherPlayersDie()
				tries.count = 0
				game:runTo(200 * 30) -- still in the grace period
				assert.equal(share == 0, tries.count > 0)
			end
		end)

		it("count the same after a reload", function()
			for share, teamCount in pairs({ [0] = 9, [1] = 1 }) do
				start({}, { waves = share, limits = 1 }, setTurrets)
				otherPlayersDie()
				assertWavesAgainst(teamCount)
				assertTurretWave(8, 4)
				reload()
				assertWavesAgainst(teamCount)
				assertTurretWave(8, 4)
			end
		end)

		it("do not include another PvE AI or a team of the raptors' ally team, alive or dead", function()
			local OTHER_TEAM = 3
			for _, other in ipairs({
				{ luaAI = "RaptorsAI", allyTeamID = PveSpawner.PVE_TEAM },
				{ luaAI = "RaptorsAI", allyTeamID = OTHER_TEAM },
				{ luaAI = "ScavengersAI", allyTeamID = OTHER_TEAM },
				{ luaAI = "SimpleAI", allyTeamID = PveSpawner.PVE_TEAM },
			}) do
				local isDead = false
				newGame({}, {
					GetTeamList = function(allyTeamID)
						return allyTeamID and { allyTeamID }
							or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, GAIA_TEAM, OTHER_TEAM }
					end,
					GetTeamLuaAI = function(teamID)
						return teamID == PveSpawner.PVE_TEAM and "RaptorsAI"
							or teamID == OTHER_TEAM and other.luaAI
							or nil
					end,
					GetTeamInfo = function(teamID)
						local allyTeamID = teamID == OTHER_TEAM and other.allyTeamID or teamID
						return teamID,
							0,
							teamID == OTHER_TEAM and isDead,
							teamID == PveSpawner.PVE_TEAM,
							"",
							allyTeamID,
							1
					end,
				})
				assertWavesAgainst(1)
				game.gadget:TeamDied(OTHER_TEAM)
				isDead = true
				assertWavesAgainst(1)
				reload()
				assertWavesAgainst(1)
			end
		end)
	end)

	it("creates the whole escort of the first queen when more queens follow", function()
		newGame({ raptor_queen_count = 3 })
		game:runTo(GRACE_END - 10)
		local hives = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[HIVE].id)
		for i = 2, #hives do
			game:destroyUnit(hives[i]) -- she comes after the grace period when only one hive is left
		end
		game:runTo(GRACE_END + 6)
		local env = game.env
		local spawnSquad, escort = env.SpawnRandomOffWaveSquad, 0
		env.SpawnMinions = function() end
		env.SpawnRandomOffWaveSquad = function(burrowID)
			escort = escort + spawnSquad(burrowID, "raptor_land_swarmer_basic_t2_v1", 200)
		end
		local first = #game.created + 1
		game:runTo(GRACE_END + 600)
		assert.equal(3, #game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[QUEEN].id))
		assert.is_true(escort > 60) -- what is created before the second queen comes
		local created = 0
		for i = first, #game.created do
			created = created + (game.created[i].name == "raptor_land_swarmer_basic_t2_v1" and 1 or 0)
		end
		assert.equal(escort, created)
	end)

	it("hides its hives from the players after a reload too, on a map without start boxes", function()
		newGame({}, {
			GetAllyTeamStartBox = function()
				return 0, 0, 4096, 4096
			end,
			IsPosInLos = function()
				return true
			end,
		})
		game:runTo(300)
		assert.equal(0, #game:unitsOf(PveSpawner.PVE_TEAM))

		game.env.noRaptorStartbox = nil -- what the old Lua state knew is gone
		reload()
		game:runTo(600)
		assert.equal(0, #game:unitsOf(PveSpawner.PVE_TEAM))
	end)

	it("keeps its hives in the start box after a reload too", function()
		local minX, minZ, maxX, maxZ = unpack(PveSpawner.PVE_BOX)
		local rough = true -- no place for a hive in the start box
		newGame({}, {
			GetGroundHeight = function(x, z)
				return rough and x >= minX and x <= maxX and z >= minZ and z <= maxZ and x or 100
			end,
			IsPosInLos = function(_, _, _, allyTeamID)
				return allyTeamID == PveSpawner.PVE_TEAM -- where raptors see, hives need no start box
			end,
		})
		game:runTo(1)
		reload()
		for _ = 1, 5 do
			assert.is_false(game.env.SpawnBurrow())
		end
		rough = false
		assert.is_true(game.env.SpawnBurrow())
		local hive = game.created[#game.created]
		assert.is_true(hive.x >= minX and hive.x <= maxX and hive.z >= minZ and hive.z <= maxZ)
	end)

	it("removes the other AIs of its ally team, with or without units", function()
		local OTHER_AI = 3
		for units = 0, 2 do
			newGame({}, {
				GetTeamList = function(allyTeamID)
					if allyTeamID == PveSpawner.PVE_TEAM then
						return { PveSpawner.PVE_TEAM, OTHER_AI }
					end
					return allyTeamID and { allyTeamID }
						or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, GAIA_TEAM, OTHER_AI }
				end,
				GetTeamLuaAI = function(teamID)
					return (teamID == PveSpawner.PVE_TEAM or teamID == OTHER_AI) and "RaptorsAI" or nil
				end,
			})
			for i = 1, units do
				game:createUnit("armpw", 3000 + i * 64, 3000, OTHER_AI)
			end
			game:runTo(3)
			assert.is_true(game.deadTeams[OTHER_AI])
			assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])
			assert.equal(0, #game:unitsOf(OTHER_AI))
		end
	end)

	it("kills every team of its ally team when the last queen dies, each once", function()
		local ALLY, DEAD_ALLY = 3, 4 -- players
		local killed = {}
		newGame({}, {
			GetTeamList = function(allyTeamID)
				if allyTeamID == PveSpawner.PVE_TEAM then
					return { PveSpawner.PVE_TEAM, ALLY, DEAD_ALLY }
				end
				return allyTeamID and { allyTeamID }
					or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, GAIA_TEAM, ALLY, DEAD_ALLY }
			end,
			GetTeamInfo = function(teamID)
				local allyTeamID = (teamID == ALLY or teamID == DEAD_ALLY) and PveSpawner.PVE_TEAM or teamID
				local isDead = teamID == DEAD_ALLY or game.deadTeams[teamID] == true
				return teamID, 0, isDead, teamID == PveSpawner.PVE_TEAM, "", allyTeamID, 1
			end,
			KillTeam = function(teamID)
				killed[#killed + 1] = teamID
				game.deadTeams[teamID] = true
			end,
		})
		local queenID = runToQueen()
		assert.same({}, killed)
		game:destroyUnit(queenID, game.commanderID)
		table.sort(killed)
		assert.same({ PveSpawner.PVE_TEAM, ALLY }, killed)
	end)

	it("gets angrier and more experienced with each hive the players destroy, not with other ones it loses", function()
		newGame({})
		game:runTo(1)
		local config = upvaluesOf(game.env.setRaptorXP).config
		local maxXP = config.maxXP
		local function newHives()
			local hives = {}
			for i = 1, 20 do
				hives[i] = game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(hives[i], 3000, 100, 3000)
			end
			return hives
		end

		local ownUnitID = game:createUnit("raptor_land_swarmer_basic_t2_v1", 3000, 3000, PveSpawner.PVE_TEAM)
		for i, unitID in ipairs(newHives()) do
			if i <= 10 then
				game:transferUnit(unitID, PveSpawner.PLAYER_TEAM)
				game:destroyUnit(unitID, game.commanderID)
			else
				game:destroyUnit(unitID, i <= 15 and ownUnitID or nil)
			end
		end
		game:runTo(16) -- the aggression is updated once per second
		assert.equal(0, game.rulesParams.raptorPlayerAggressionLevel)
		assert.equal(maxXP, config.maxXP)

		for _, unitID in ipairs(newHives()) do
			game:destroyUnit(unitID, game.commanderID)
		end
		game:runTo(46)
		local aggression = 20 * config.angerBonus / config.raptorSpawnMultiplier
		assert.is_true(aggression > 0)
		assert.equal(math.floor(aggression * 0.995), game.rulesParams.raptorPlayerAggressionLevel)
		assert.near(maxXP * 1.01 ^ 20, config.maxXP, maxXP * 1e-5)
	end)

	describe("events", function()
		local widgetListens, relay, received

		before_each(function()
			widgetListens, received = true, {}
			local env = game.env
			env.gadget = {}
			env.gl = {}
			env.gadgetHandler = { -- without AddChatAction: there is no command to turn the events on
				IsSyncedCode = function()
					return false
				end,
				AddSyncAction = function(_, name, action)
					assert.equal("RaptorEvent", name)
					relay = action
				end,
			}
			env.Script = {
				LuaUI = setmetatable({}, {
					__call = function(_, name)
						return name == "RaptorEvent" and widgetListens
					end,
					__index = function(_, name)
						assert(name == "RaptorEvent" and widgetListens, "no widget has this callin")
						return function(event)
							received[#received + 1] = event
						end
					end,
				}),
			}
			SpecEnv.include(env, GADGET_PATH)
			env.gadget:Initialize()
		end)

		it("reach the widgets that listen for them", function()
			relay("RaptorEvent", "wave", 12)
			relay("RaptorEvent", "firstWave")
			relay("RaptorEvent", "queenResistance", 34, 2)
			assert.same({
				{ type = "wave", number = 12 },
				{ type = "firstWave" },
				{ type = "queenResistance", number = 34, tech = 2 },
			}, received)
		end)

		it("are not sent when no widget listens", function()
			widgetListens = false
			relay("RaptorEvent", "wave", 12)
			assert.same({}, received)
		end)
	end)

	-- Half a second after a second the anger, and what goes by it, is updated.
	describe("anger", function()
		local params

		-- The queen is due after 1100 seconds, or in half of that for the tech anger; nothing spawns.
		local function start(adjust)
			game = PveSpawner.newGame("raptor", UNITS, { raptor_graceperiodmult = 2, raptor_queentimemult = 0.5 })
			reloadWithConfig(function(config)
				config.gracePeriod, config.queenTime, config.economyScale = 100, 1000, 3
				config.difficultyParameters[config.difficulty].queenTime = 1000
				config.difficultyParameters[config.difficulty + 1] = nil -- the next round is of the same difficulty
				if adjust then
					adjust(config)
				end
			end)
			game:callin("GameStart")
			params = game.rulesParams
			game.env.Wave = function() end
			game.env.SpawnBurrow = function() end
			game.env.SpawnQueen = function() end
			game:runTo(1)
		end

		local function runToSecond(second)
			game.frame = second * 30 + 15
			game:runTo(game.frame + 1)
		end

		it("goes by the grace period, the queen time and the economy", function()
			start()
			runToSecond(300)
			assert.equal(24, params.raptorTechAnger) -- (300.5 - 50) / (2200 - 50), doubled by the economy
			assert.equal(21, params.raptorQueenAnger) -- (300.5 - 100) / (1100 - 100)
		end)

		it(
			"starts again in the next round of an endless game, tech anger from the end of the first grace period",
			function()
				start()
				runToSecond(600)
				game.env.updateDifficultyForSurvival() -- a grace period until 599.5, the queen after 1599.5
				runToSecond(800)
				assert.equal(46, params.raptorTechAnger) -- (800.5 - 100) / (3199 - 100), doubled
				assert.equal(21, params.raptorQueenAnger) -- (800.5 - 599.5) / 1000
			end
		)

		it("rises with aggression by the time to the queen without the grace period", function()
			start(function(config)
				config.angerBonus = 72.6
			end)
			runToSecond(303)
			local hiveID = game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM)
			game.env.SetupBurrow(hiveID, 3000, 100, 3000)
			game:destroyUnit(hiveID, game.commanderID)
			runToSecond(304)
			assert.near(2.6, params.RaptorQueenAngerGain_Aggression, 1e-3) -- 72.2 * 1% * 3600 / 1000
			runToSecond(305)
			assert.equal(23, params.raptorQueenAnger) -- 20.55 by time, rounded up, and 2.6
		end)
	end)

	it("sends waves of another size when a queen is there", function()
		newGame({})
		reloadWithConfig(function(config)
			config.minRaptors, config.maxRaptors, config.bossFightWaveSizeScale = 20, 50, 30
		end)
		game:callin("GameStart")
		game:runTo(60)
		assert.near(20, upvaluesOf(game.env.Wave).currentMaxWaveSize, 1e-3)
		runToQueen()
		local expected = math.ceil((20 + math.ceil(game.rulesParams.raptorTechAnger * 0.01 * 30)) * 0.3)
		game:runTo(game.frame + 30)
		assert.near(expected, upvaluesOf(game.env.Wave).currentMaxWaveSize, 1e-3)
	end)

	describe("squad targets", function()
		local first, second, target, refreshed

		local function makeSquads()
			game:runTo(game.frame + 1)
			game.env.getRandomEnemyPos = function()
				return { x = 600, y = 100, z = 600 }, target
			end
			local function newSquad()
				local unitID = game:createUnit("raptor_land_swarmer_basic_t2_v1", 3000, 3000, PveSpawner.PVE_TEAM)
				return game.env.createSquad({ units = { unitID }, role = "raid", needsrefresh = true })
			end
			target = nil
			first = newSquad()
			target = game:createUnit("armfus", 600, 600, PveSpawner.PLAYER_TEAM)
			second = newSquad()
			refreshed = {}
			local refreshSquad = game.env.refreshSquad
			game.env.refreshSquad = function(squadID)
				refreshed[#refreshed + 1] = squadID
				refreshSquad(squadID)
			end
		end

		before_each(function()
			game = PveSpawner.newGame("raptor", UNITS, { raptor_difficulty = "epic" }) -- four minutes without waves
			makeSquads()
		end)

		it("are replaced when they die, also behind a squad without a target", function()
			assert.is_true(first < second)
			game:destroyUnit(target)
			assert.same({ second }, refreshed)
		end)

		it("are looked for again by squads that found none", function()
			game:runTo(game.frame + 3000) -- one chance in 100 per frame
			assert.same({ first }, refreshed)
		end)

		it("are looked for again with one chance in 100 per frame, without a roll for squads that have one", function()
			local rolls = 0
			local random = game.env.math.random
			game.env.math.random = function(...)
				rolls = rolls + 1
				return random(...)
			end
			reload() -- the gadget takes it when it loads
			makeSquads()
			for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
				game:destroyUnit(unitID) -- orders would roll too
			end
			target, rolls = nil, 0
			for _ = 1, 30000 do
				game.env.manageAllSquads()
			end
			assert.equal(30000, rolls) -- one of the two squads has a target
			assert.near(300, #refreshed, 90)
		end)
	end)

	describe("squads at the end of their life", function()
		local SWARMER = "raptor_land_swarmer_basic_t2_v1"
		local squad

		local function addHives(count)
			for i = 1, count do
				local hiveID = game:createUnit(HIVE, 2100 + i * 300, 3400, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(hiveID, 2100 + i * 300, 100, 3400)
			end
		end

		local function addSquad(size, life)
			local units = {}
			for i = 1, size do
				units[i] = game:createUnit(SWARMER, 2100 + i * 32, 3000, PveSpawner.PVE_TEAM)
				squad[#squad + 1] = units[i]
			end
			game.env.createSquad({ units = units, role = "raid", life = life, needsrefresh = true })
		end

		local function living()
			local count = 0
			for _, unitID in ipairs(squad) do
				count = count + (game.units[unitID] and not game.units[unitID].isDead and 1 or 0)
			end
			return count
		end

		-- Those whose life is over die in the next frames.
		local function endWave()
			game.env.squadManagerKillerLoop()
			game:runTo(game.frame + 1)
		end

		before_each(function()
			game = PveSpawner.newGame("raptor", UNITS, { raptor_difficulty = "epic" }) -- four minutes without waves
			game:runTo(1) -- removes what the team started with
			squad = {}
		end)

		it("die when their number of waves is over", function()
			addHives(3)
			addSquad(3, 2)
			endWave()
			assert.equal(3, living())
			endWave()
			assert.equal(0, living())
		end)

		it("blow themselves up and leave no metal to their team", function()
			local destroyed = {}
			game = PveSpawner.newGame("raptor", UNITS, { raptor_difficulty = "epic" }, {
				DestroyUnit = function(unitID, selfDestruct, reclaimed)
					destroyed[unitID] = { selfDestruct = selfDestruct, reclaimed = reclaimed }
					game:destroyUnit(unitID)
				end,
			})
			game:runTo(1)
			addHives(3)
			addSquad(3, 1)
			endWave()
			for _, unitID in ipairs(squad) do
				assert.same({ selfDestruct = true, reclaimed = false }, destroyed[unitID])
			end
		end)

		it("die late when there were too few hives at that time", function()
			addHives(2)
			addSquad(3, 2)
			for _ = 1, 4 do
				endWave()
			end
			assert.equal(3, living())
			addHives(1)
			endWave()
			assert.equal(0, living())
		end)

		it("die also when most hives are gone before their turn", function()
			addHives(3)
			addSquad(30, 1)
			endWave()
			assert.equal(27, living())
			for _, hiveID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[HIVE].id)) do
				game:destroyUnit(hiveID)
			end
			game:runTo(game.frame + 9)
			assert.equal(0, living())
		end)

		it("die a few units per frame, but within 300 frames", function()
			addHives(3)
			for _, case in ipairs({
				{ squads = 8, perFrame = 3, frames = 107 },
				{ squads = 30, perFrame = 4, frames = 300 },
			}) do
				squad = {}
				for _ = 1, case.squads do
					addSquad(40, 1)
				end
				for _ = 1, 4 do -- the waves that come before all are dead change nothing
					game.env.squadManagerKillerLoop()
				end
				local left = living()
				assert.equal(case.squads * 40, left)
				for _ = 1, case.frames do
					game:runTo(game.frame + 1)
					local now = living()
					assert.is_true(left - now <= case.perFrame)
					left = now
				end
				assert.equal(0, left)
			end
		end)

		it("take only their own members with them", function()
			addHives(3)
			addSquad(9, 1)
			game.env.squadManagerKillerLoop()
			game:transferUnit(squad[7], PveSpawner.PLAYER_TEAM)
			game:destroyUnit(squad[8])
			local reused = game:createUnit(SWARMER, 3000, 3000, PveSpawner.PVE_TEAM)
			game.units[squad[8]] = game.units[reused] -- the engine gives the ID of a dead unit to a new one
			game.units[reused] = nil
			game.dead = {}
			game.env.createSquad({ units = { squad[8] }, role = "raid", life = 10, needsrefresh = true })
			game:runTo(game.frame + 10)
			assert.equal(2, living())
			assert.is_nil(game.units[squad[7]].isDead)
			assert.is_nil(game.units[squad[8]].isDead)
		end)

		it("stay when the game ends before their turn", function()
			addHives(3)
			addSquad(30, 1)
			endWave()
			assert.equal(27, living())
			game:callin("GameOver")
			game:runTo(game.frame + 60)
			assert.equal(27, living())
		end)
	end)

	describe("enemy positions", function()
		local neutral

		-- How often each unit def is chosen, with the given counts of units and of neutral ones.
		local function chosen(counts, neutralCounts)
			neutral = {}
			newGame({}, {
				GetUnitNeutral = function(unitID)
					return neutral[unitID] == true
				end,
			})
			local function create(units, isNeutral)
				for name, count in pairs(units) do
					for _ = 1, count do
						local unitID =
							game:createUnit(name, 600, 600, isNeutral and GAIA_TEAM or PveSpawner.PLAYER_TEAM)
						neutral[unitID] = isNeutral
					end
				end
			end
			create(counts, false)
			create(neutralCounts, true)
			local times = { none = 0 }
			for _ = 1, 4000 do
				local pos, unitID = game.env.getRandomEnemyPos()
				assert.is_number(pos.x)
				assert.is_not_true(neutral[unitID])
				local name = unitID and game.units[unitID].def.name or "none"
				times[name] = (times[name] or 0) + 1
			end
			return times
		end

		it("are chosen by the economic value of the units, also between neutral ones", function()
			local PLAYERS = { armsolar = 30, armmex = 4, armfus = 1, armllt = 20 }
			local VALUES = { armsolar = 21, armmex = 201, armfus = 3004, armllt = 1, armcom = 31 } -- 751 x 4 for T2
			local total = VALUES.armcom
			for name, count in pairs(PLAYERS) do
				total = total + VALUES[name] * count
			end
			for _, neutralCounts in ipairs({ {}, { corsolar = 30, cormex = 4, corfus = 1 } }) do
				local times = chosen(PLAYERS, neutralCounts)
				assert.equal(0, times.none)
				for name, count in pairs(PLAYERS) do
					assert.near(4000 * VALUES[name] * count / total, times[name], 150, name)
				end
			end
		end)

		it("are found also when nearly everything is neutral", function()
			local times = chosen({ armsolar = 1 }, { corfus = 20, corllt = 100 })
			assert.equal(0, times.none)
		end)
	end)

	describe("spawns and orders", function()
		local SWARMER = "raptor_land_swarmer_basic_t2_v1"
		local HEALER = "raptor_land_swarmer_heal_t2_v1"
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
				squads[#squads + 1] = {
					frame = game.frame,
					units = { unpack(squad.units) },
					role = squad.role,
					life = squad.life,
					regroups = squad.regroupenabled,
				}
				return createSquad(squad)
			end
			repeat
				game:runTo(game.frame + 1)
				hiveID = game:unitsOf(PveSpawner.PVE_TEAM)[1]
			until hiveID
			game:runTo(game.frame + 10)
		end

		-- A game in which every wave has far more than 400 units, as each hive sends at least a squad.
		local function startWithManyHives()
			start({ raptor_difficulty = "epic" }, {
				GetTeamUnitCount = function() -- no unit cap
					return 0
				end,
			})
			game.env.SpawnMinions = function() end
			for _ = 1, 400 do
				game.env.SetupBurrow(game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM), 3000, 100, 3000)
			end
		end

		before_each(function()
			start({ raptor_difficulty = "epic" })
		end)

		it("creates two units per frame", function()
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			game:runTo(game.frame + 60)
			local units = spawned()
			assert.equal(count, #units)
			for i = 2, #units do
				assert.equal(units[i - 1].frame + i % 2, units[i].frame)
			end
		end)

		it("creates a wave of more than 400 units in 200 frames", function()
			startWithManyHives()
			for _ = 1, 2 do
				local before = #spawned()
				local count = game.env.Wave()
				assert.is_true(count > 400)
				game:runTo(game.frame + 200)
				assert.equal(before + count, #spawned())
			end
		end)

		it("keeps squads apart when it creates many units per frame, and slows down again after the wave", function()
			startWithManyHives()
			local env = game.env
			env.Wave()
			local counts, first = {}, #squads
			for i, name in ipairs({ HEALER, SWARMER, HEALER, SWARMER }) do
				counts[i] = env.SpawnRandomOffWaveSquad(hiveID, name, 3)
			end
			game:runTo(game.frame + 250)
			assert.is_true(#squads > first + 4)
			local units = spawned()
			assert.equal(units[1].frame, units[3].frame)
			for i, count in ipairs(counts) do
				local squad = squads[#squads - 4 + i]
				assert.equal(count, #squad.units)
				assert.equal(i % 2 == 1 and "healer" or false, squad.role)
				assert.equal(i % 2 == 1 and 100 or 10, squad.life)
			end

			local before = #units
			env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 1)
			assert.equal(before + 2, #spawned())
		end)

		it("spawns nothing while its team has too many units", function()
			local units, turretWaves = 1600, 0
			start({ raptor_difficulty = "epic" }, {
				GetTeamUnitCount = function()
					return units
				end,
			})
			game.env.spawnCreepStructuresWave = function()
				turretWaves = turretWaves + 1
			end
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 10)
			for _ = 1, 20 do -- a hive that dies asks for turrets with a chance of 0.6 or more
				game:destroyUnit(game:createUnit(HIVE, 2000, 2000, PveSpawner.PVE_TEAM))
			end
			game:runTo(game.frame + 1200)
			assert.equal(0, #spawned())
			assert.equal(0, turretWaves)
			units = 1599
			game:runTo(game.frame + 10)
			assert.equal(count, #spawned())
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

		it("leaves units that were given away before their squad was complete out of it, alive or dead", function()
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			runToFirstSpawn()
			game:runTo(game.frame + 1)
			local dead, alive = spawned()[1].id, spawned()[2].id
			game:transferUnit(dead, GAIA_TEAM)
			game:transferUnit(alive, GAIA_TEAM)
			game:destroyUnit(dead)
			game:runTo(game.frame + 60)
			assert.equal(count - 2, #squads[1].units)
			for _, unitID in ipairs(squads[1].units) do
				assert.is_true(unitID ~= dead and unitID ~= alive)
			end
		end)

		it("leaves a unit that is destroyed on its creation out of its squad", function()
			local unitCreated, stillborn = game.gadget.UnitCreated, nil
			game.gadget.UnitCreated = function(self, unitID, unitDefID, unitTeam)
				unitCreated(self, unitID, unitDefID, unitTeam)
				if unitDefID == UNITS.byName[SWARMER].id and not stillborn then
					stillborn = unitID
					game:destroyUnit(unitID)
				end
			end
			local count = game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			game:runTo(game.frame + 60)
			assert.equal(count - 1, #squads[1].units)
			for _, unitID in ipairs(squads[1].units) do
				assert.not_equal(stillborn, unitID)
			end
		end)

		it("gives every raptor its experience", function()
			local experience = {}
			start(OPTIONS, {
				SetUnitExperience = function(unitID, value)
					experience[unitID] = value
				end,
			})
			game:runTo(GRACE_END + 2400)
			local units, highest = spawned(), 0
			assert.is_true(#units > 0)
			for _, unit in ipairs(units) do
				assert.is_number(experience[unit.id])
				highest = math.max(highest, experience[unit.id])
			end
			assert.is_true(highest > 0)
		end)

		it("lets one squad in five never regroup", function()
			game.env.SpawnMinions = function() end
			for _ = 1, 600 do
				game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 1)
			end
			game:runTo(game.frame + 310)
			assert.equal(600, #squads)
			local never = 0
			for _, squad in ipairs(squads) do
				never = never + (squad.regroups and 0 or 1)
			end
			assert.near(120, never, 45) -- one in three would be 200
		end)

		it("starts a squad with the default settings when the one before it died while it was created", function()
			local env = game.env
			local otherHiveID = game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM)
			env.SetupBurrow(otherHiveID, 3000, 100, 3000)
			env.SpawnRandomOffWaveSquad(hiveID, HEALER, 30)
			local count = env.SpawnRandomOffWaveSquad(otherHiveID, SWARMER, 10)
			runToFirstSpawn()
			for _, unit in ipairs(spawned()) do
				assert.equal(HEALER, game.created[unit.id].name)
				game:destroyUnit(unit.id)
			end
			game:destroyUnit(hiveID)
			game:runTo(game.frame + 30)
			assert.equal(1, #squads)
			assert.equal(count, #squads[1].units)
			assert.is_false(squads[1].role)
			assert.equal(10, squads[1].life)
		end)

		it("drops the rest of a squad when the queen comes", function()
			start(OPTIONS)
			game:runTo(GRACE_END - 10)
			local hives = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[HIVE].id)
			for i = 2, #hives do
				game:destroyUnit(hives[i]) -- she comes after the grace period when only one hive is left
			end
			game:runTo(GRACE_END + 6)
			squads = {}
			local count = game.env.SpawnRandomOffWaveSquad(hives[1], HEALER, 60) -- waves send healers too, but later
			assert.is_true(count > 22)
			game:runTo(GRACE_END + 60)
			assert.equal(1, game.rulesParams.BossFightStarted)
			local healers = {}
			for unitID, unit in ipairs(game.created) do
				if unit.name == HEALER then
					healers[#healers + 1] = unitID
				end
			end
			assert.equal(20, #healers) -- ten frames
			assert.same(healers, squads[2].units) -- after the squad of the queen
			assert.equal("healer", squads[2].role)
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

		it("forgets hives that were given away, without the anger of a kill", function()
			local hives = { hiveID }
			for i = 2, 20 do
				hives[i] = game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(hives[i], 3000, 100, 3000)
			end
			game.env.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			runToFirstSpawn()
			local before = #spawned()
			for _, unitID in ipairs(hives) do
				game:transferUnit(unitID, PveSpawner.PLAYER_TEAM)
			end
			assert.equal(0, game.rulesParams.raptor_hiveCount)
			assert.equal(0, game.env.Wave())
			for _, unitID in ipairs(hives) do
				game:destroyUnit(unitID, game.commanderID)
			end
			game:runTo(game.frame + 30)
			assert.equal(before, #spawned())
			assert.equal(0, game.rulesParams.raptorPlayerAggressionLevel)
			assert.is_nil(game.rulesParams.raptor_hiveKills)
		end)

		it("orders a squad in the frame it is complete, also when many are", function()
			startWithManyHives()
			game.env.Wave()
			game:runTo(game.frame + 200)
			local firstOrder = {}
			for _, order in ipairs(game.orders) do
				firstOrder[order.unitID] = firstOrder[order.unitID] or order.frame
			end
			assert.is_true(#squads > 200)
			for _, squad in ipairs(squads) do
				for _, unitID in ipairs(squad.units) do
					assert.is_true(firstOrder[unitID] <= squad.frame) -- an idle unit can get one before
				end
			end
		end)

		it("gives a squad the role of its units, and does not call the special ones together", function()
			local CMD = game.env.CMD
			local calls = 0
			game.env.SpawnMinions = function() end
			game.env.getRandomEnemyPos = function()
				calls = calls + 1
				return { x = calls * 1000, y = 100, z = 600 }, game.commanderID
			end
			local SQUADS = 8 -- any squad can be one of those that never regroup
			for name, expected in pairs({
				[HEALER] = { role = "healer", cmdID = CMD.FIGHT },
				raptor_allterrain_arty_basic_t2_v1 = { role = "artillery", cmdID = CMD.FIGHT },
				raptor_land_kamikaze_basic_t2_v1 = { role = "kamikaze", cmdID = CMD.MOVE, ownTargets = true },
				raptor_air_fighter_basic_t2_v1 = { role = "aircraft", cmdID = CMD.FIGHT, ownTargets = true },
			}) do
				squads = {}
				local before = #game.orders
				for _ = 1, SQUADS do
					game.env.SpawnRandomOffWaveSquad(hiveID, name, 4)
				end
				game:runTo(game.frame + 60)
				local last = {} -- an idle unit can get an order before its squad is complete
				for i = before + 1, #game.orders do
					last[game.orders[i].unitID] = game.orders[i]
				end
				assert.equal(SQUADS, #squads)
				for _, squad in ipairs(squads) do
					assert.equal(expected.role, squad.role)
					assert.equal(100, squad.life)
					local first = last[squad.units[1]]
					for i, unitID in ipairs(squad.units) do
						assert.equal(expected.cmdID, last[unitID].cmdID, name)
						if i > 1 then
							local distance = math.abs(last[unitID].params[1] - first.params[1])
							assert.equal(expected.ownTargets == true, distance > 512, name)
						end
					end
					game.units[squad.units[1]].x = 1e6
				end
				before = #game.orders
				game:runTo(game.frame + 200) -- each squad has had its turn
				assert.equal(before, #game.orders, name)
			end
		end)

		it("orders idle units without a squad, one in four every seventh frame", function()
			local IDLE_UNITS = 3000
			local first = #game.created + 1
			for _ = 1, IDLE_UNITS do
				game:createUnit(SWARMER, 3000, 3000, PveSpawner.PVE_TEAM)
			end
			game.env.SpawnMinions = function() end
			local before = #game.orders
			game:runTo(game.frame + 35)
			local ordered = #game.orders - before
			assert.near(IDLE_UNITS * (1 - 0.75 ^ 5), ordered, 130) -- 2288; one in five would be 2017
			for i = before + 1, #game.orders do
				assert.is_true(game.orders[i].unitID >= first)
				assert.equal(game.env.CMD.FIGHT, game.orders[i].cmdID)
			end
		end)

		it("orders an idle queen as soon as idle units are looked for", function()
			newGame({})
			local queenID = runToQueen()
			for _ = 1, 10 do
				game.units[queenID].commands = 0
				game:runTo(game.frame + 7)
				assert.equal(1, game.units[queenID].commands)
			end
		end)

		describe("squad orders", function()
			local TARGET = { x = 3500, y = 100, z = 3500 }

			local function newSquad(life)
				local units = {}
				for i = 1, 4 do
					units[i] = game:createUnit(SWARMER, 1000, 1000, PveSpawner.PVE_TEAM)
				end
				return units,
					game.env.createSquad({
						units = units,
						role = "assault",
						life = life or 100,
						regroupenabled = true,
						regrouping = false,
						needsregroup = false,
						needsrefresh = true,
					})
			end

			-- Expects that each of the units got its last order since the given one, to a place near x, z.
			local function assertOrdered(units, since, cmdID, x, z)
				local last = {}
				for i = since + 1, #game.orders do
					last[game.orders[i].unitID] = game.orders[i]
				end
				for _, unitID in ipairs(units) do
					local order = assert(last[unitID], "no order")
					assert.equal(cmdID, order.cmdID)
					assert.near(x, order.params[1], 256)
					assert.near(z, order.params[3], 256)
				end
			end

			before_each(function()
				game.env.getRandomEnemyPos = function()
					return TARGET, game.commanderID -- without a target unit it would look for another one
				end
			end)

			it("send an idle unit to the target with the order type of its squad, and only that unit", function()
				local units = newSquad() -- an assault squad fights its way, others would only move
				game:runTo(game.frame + 1)
				local since = #game.orders
				game.units[units[2]].commands = 0
				game:runTo(game.frame + 600)
				assertOrdered({ units[2] }, since, game.env.CMD.FIGHT, TARGET.x, TARGET.z)
				assert.equal(since + 1, #game.orders)
			end)

			it("call a scattered squad together, and send it on once it is together", function()
				local CMD = game.env.CMD
				local units = newSquad()
				local since = #game.orders
				game:runTo(game.frame + 1)
				assertOrdered(units, since, CMD.FIGHT, TARGET.x, TARGET.z)

				since = #game.orders
				game.units[units[1]].x = 3000
				game:runTo(game.frame + 3)
				assertOrdered(units, since, CMD.MOVE, 1500, 1000)
				assert.equal(since + 4, #game.orders)

				since = #game.orders
				game.units[units[1]].x = 1200
				game:runTo(game.frame + 3)
				assertOrdered(units, since, CMD.FIGHT, TARGET.x, TARGET.z)
				assert.equal(since + 4, #game.orders)
			end)

			it("send a scattered squad on when it may not regroup any more", function()
				local units = newSquad(3)
				game.units[units[1]].x = 3000
				game:runTo(game.frame + 3)
				local since = #game.orders
				game.env.squadManagerKillerLoop()
				game:runTo(game.frame + 3)
				assertOrdered(units, since, game.env.CMD.FIGHT, TARGET.x, TARGET.z)
			end)

			it("follow a scattered squad when its units are idle at the old meeting point, before its turn", function()
				local CMD = game.env.CMD
				local SQUADS = 100 -- each has its turn every 300 frames
				local units, squadID = newSquad()
				for _ = 2, SQUADS do
					newSquad()
				end
				game.units[units[1]].x = 3000
				local function runToTurn()
					repeat
						game:runTo(game.frame + 1)
					until (game.frame + 1) % (SQUADS * 3) == squadID * 3 % (SQUADS * 3)
				end
				game:runTo(game.frame + SQUADS)
				runToTurn()

				local since = #game.orders
				game.units[units[1]].x = 3800
				for i = 1, 3 do
					game.units[units[i]].commands = 0
				end
				game:runTo(game.frame + 250)
				assertOrdered(units, since, CMD.MOVE, 1700, 1000)

				runToTurn()
				since = #game.orders
				game.units[units[1]].x = 1000
				for i = 1, 3 do
					game.units[units[i]].commands = 0
				end
				game:runTo(game.frame + 250)
				assertOrdered(units, since, CMD.FIGHT, TARGET.x, TARGET.z)
			end)

			it("do not go to a raptor that was given away", function()
				local units, squadID = newSquad()
				game:runTo(game.frame + 1)
				local given = units[2]
				units = { units[1], units[3], units[4] }
				game:transferUnit(given, PveSpawner.PLAYER_TEAM)
				game.units[given].x = 3500 -- the others are still together
				local since = #game.orders
				game.env.refreshSquad(squadID)
				game:runTo(game.frame + 20)
				assertOrdered(units, since, game.env.CMD.FIGHT, TARGET.x, TARGET.z)
				assert.equal(since + #units, #game.orders)
			end)

			it("go to one squad per frame after new targets", function()
				local env = game.env
				local units = { (newSquad()), (newSquad()), (newSquad()) }
				game:runTo(game.frame + 10)
				for squadID = 1, 3 do
					env.refreshSquad(squadID)
				end
				local before = #game.orders
				for i = 1, 3 do
					local since = #game.orders
					game:runTo(game.frame + 1)
					assertOrdered(units[i], since, env.CMD.FIGHT, TARGET.x, TARGET.z)
					assert.equal(before + i * 4, #game.orders)
				end
			end)

			it("are looked for only when a squad needs some", function()
				local env = game.env
				local _, squadID = newSquad()
				game:runTo(game.frame + 10)
				local squadsTable
				for i = 1, 20 do
					local name, value = debug.getupvalue(env.manageAllSquads, i)
					squadsTable = name == "squadsTable" and value or squadsTable
				end
				local squad, reads = squadsTable[squadID], 0
				squadsTable[squadID] = setmetatable({}, {
					__index = function(_, key)
						reads = reads + 1
						return squad[key]
					end,
					__newindex = squad,
				})
				env.manageAllSquads()
				assert.equal(0, reads)
				local before = #game.orders
				env.refreshSquad(squadID)
				env.manageAllSquads()
				assert.is_true(reads > 0)
				assert.equal(before + 4, #game.orders)
			end)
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

		it("gives buildings no orders, only one to a new turret that can repair", function()
			local BUILDER = "raptor_turret_basic_t2_v1" -- as tweakdefs can make it
			local custom = PveSpawner.withUnits(UNITS, { [BUILDER] = { builder = true, workertime = 100 } })
			game = PveSpawner.newGame("raptor", custom, { raptor_difficulty = "epic" })
			game:runTo(3000)
			assert.is_true(#game:unitsOf(PveSpawner.PVE_TEAM) > 1) -- hives, which do not come in scum yet
			game.env.GG.IsPosInRaptorScum = function()
				return true
			end
			local builders, others = {}, {}
			while (#builders == 0 or #others < 3) and game.frame < 6000 do -- 6000 is still in the grace period
				game:runTo(game.frame + 30)
				game.env.spawnCreepStructuresWave()
				builders, others = {}, {}
				for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
					local units = game.created[unitID].name == BUILDER and builders or others
					units[#units + 1] = unitID
				end
			end
			assert.is_true(#builders > 0 and #others >= 3)
			for _, unitID in ipairs(others) do
				game.units[unitID].commands = 0
			end
			game:runTo(game.frame + 300)
			local ordersOf = {}
			for _, order in ipairs(game.orders) do
				ordersOf[order.unitID] = (ordersOf[order.unitID] or 0) + 1
				assert.equal(game.env.CMD.PATROL, order.cmdID)
			end
			for _, unitID in ipairs(builders) do
				assert.equal(1, ordersOf[unitID])
			end
			for _, unitID in ipairs(others) do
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

	describe("wave squads", function()
		local BASIC, BASIC_AIR = "raptor_land_swarmer_basic_t1_v1", "raptor_air_fighter_basic_t2_v1"
		local SPECIAL, SPECIAL_AIR = "raptor_allterrain_arty_basic_t2_v1", "raptor_air_bomber_basic_t2_v1"
		local HEALER = "raptor_land_swarmer_heal_t2_v1"
		local hiveID

		local function squadOf(unitName, minAnger, maxAnger)
			local units = { { unit = unitName, count = 1 } }
			return { { minAnger = minAnger or 0, maxAnger = maxAnger or 1000, weight = 1, units = units } }
		end

		-- One hive, nothing random but the picks, one kind of unit in each pool.
		local function start(adjust)
			game = PveSpawner.newGame("raptor", UNITS, { raptor_difficulty = "epic" })
			reloadWithConfig(function(config)
				config.spawnChance = 1
				config.minRaptors, config.maxRaptors = 0, 0
				config.waveTypes = {}
				config.squadSpawnOptionsTable = {
					basic = squadOf(BASIC),
					basicAir = squadOf(BASIC_AIR),
					special = squadOf(SPECIAL),
					specialAir = squadOf(SPECIAL_AIR),
					healer = squadOf(HEALER),
				}
				if adjust then
					adjust(config)
				end
			end)
			game:callin("GameStart")
			game:runTo(1)
			hiveID = game:createUnit(HIVE, 3000, 3000, PveSpawner.PVE_TEAM)
			game.env.SetupBurrow(hiveID, 3000, 100, 3000)
		end

		local function setTechAnger(anger)
			for i = 1, math.huge do
				local name = assert(debug.getupvalue(game.env.Wave, i))
				if name == "techAnger" then
					debug.setupvalue(game.env.Wave, i, anger)
					return
				end
			end
		end

		-- The names and number of all units that wait for their creation, which are then forgotten.
		local function takeQueue()
			local counts = {}
			local queue = upvaluesOf(game.gadget.GameFrame).spawnQueue
			for i, entry in ipairs(queue) do
				assert.equal(hiveID, entry.burrow)
				assert.equal(PveSpawner.PVE_TEAM, entry.team)
				counts[entry.unitName] = (counts[entry.unitName] or 0) + 1
				queue[i] = nil
			end
			return counts
		end

		local function setPercentages(special, air)
			upvaluesOf(game.env.Wave).config.waveRules.defaultWave = {
				waveSpecialPercentage = special,
				waveAirPercentage = air,
				waveSizeMultiplier = 1,
				waveTimeMultiplier = 1,
			}
		end

		it("are of the kind the wave asks for, with healers", function()
			start()
			setTechAnger(50)
			for _, case in ipairs({
				{ special = 0, air = 0, unit = BASIC },
				{ special = 0, air = 100, unit = BASIC_AIR },
				{ special = 100, air = 0, unit = SPECIAL },
				{ special = 100, air = 100, unit = SPECIAL_AIR },
			}) do
				setPercentages(case.special, case.air)
				assert.equal(2, game.env.Wave())
				assert.same({ [case.unit] = 1, [HEALER] = 1 }, takeQueue())
				-- the ones beside the waves are never aircraft, and bring no healers
				assert.equal(1, game.env.SpawnRandomOffWaveSquad(hiveID))
				assert.same({ [case.special == 100 and SPECIAL or BASIC] = 1 }, takeQueue())
			end
		end)

		it("are of a wave type of the config after its cooldowns, above its anger", function()
			local ownWave = {
				name = "ownWave",
				minAnger = 50,
				firstCooldown = 7,
				cooldown = 2,
				waveSpecialPercentage = 100,
				waveAirPercentage = 100,
			}
			start(function(config)
				config.waveTypes = { ownWave }
				config.waveRules.baseCooldown = 0
			end)
			setPercentages(0, 0)
			setTechAnger(51)
			for wave = 1, 12 do
				game.env.Wave()
				local isOwn = wave == 7 or wave == 9 or wave == 11
				assert.same({ [isOwn and SPECIAL_AIR or BASIC] = 1, [HEALER] = 1 }, takeQueue(), wave)
			end
			setTechAnger(50)
			for _ = 1, 3 do
				game.env.Wave()
				assert.same({ [BASIC] = 1, [HEALER] = 1 }, takeQueue())
			end
		end)

		it("have healers as often as the config says, or by the spawn chance", function()
			start()
			setTechAnger(50)
			setPercentages(0, 0)
			local config = upvaluesOf(game.env.Wave).config
			config.spawnChance = 0.5 -- so that the hive sends its squad on the first pass in half of the waves
			for healerChance, share in pairs({ [0] = 0, [1] = 0.5, [false] = 0.25 }) do
				config.waveRules.healerChance = healerChance or nil
				local healers = 0
				for _ = 1, 400 do
					game.env.Wave()
					healers = healers + (takeQueue()[HEALER] or 0)
				end
				assert.near(share, healers / 400, share == 0 and 0 or 0.12)
			end
		end)

		it("have the shares the wave asks for", function()
			start(function(config)
				config.minRaptors, config.maxRaptors = 1e6, 1e6
				config.raptorSpawnMultiplier = 50 -- a wave stops at 200 passes for each
			end)
			setTechAnger(50)
			setPercentages(30, 20)
			assert.equal(10001, game.env.Wave())
			local counts = takeQueue()
			assert.equal(1, counts[HEALER]) -- only on the first pass
			assert.near(5600, counts[BASIC], 250) -- five sigma
			assert.near(1400, counts[BASIC_AIR], 175)
			assert.near(2400, counts[SPECIAL], 215)
			assert.near(600, counts[SPECIAL_AIR], 120)
		end)

		it("are never aircraft before those may come", function()
			start(function(config)
				config.airStartAnger = 50
			end)
			setPercentages(0, 100)
			setTechAnger(50)
			game.env.Wave()
			assert.same({ [BASIC] = 1, [HEALER] = 1 }, takeQueue())
			setTechAnger(50.1)
			game.env.Wave()
			assert.same({ [BASIC_AIR] = 1, [HEALER] = 1 }, takeQueue())
		end)

		it("come up to 30 anger early in one of 100 special squads, and never when basic or healers", function()
			start(function(config)
				for _, pool in pairs(config.squadSpawnOptionsTable) do
					pool[1].minAnger = 45
				end
				config.minRaptors, config.maxRaptors = 1e6, 1e6
				config.raptorSpawnMultiplier = 20 -- 4000 passes
			end)
			local function assertSquads(anger, special, expected, tolerance)
				setTechAnger(anger)
				for _, air in ipairs({ 0, 100 }) do
					setPercentages(special, air)
					assert.near(expected, game.env.Wave(), tolerance)
				end
				local count = 0
				for _ = 1, 4000 do
					count = count + game.env.SpawnRandomOffWaveSquad(hiveID)
				end
				assert.near(expected, count, tolerance)
			end
			assertSquads(15, 100, 40, 32) -- five sigma
			assertSquads(15, 0, 0, 0)
			assertSquads(14.9, 100, 0, 0)
		end)

		it("are given up at once when none can come at this anger", function()
			start(function(config)
				for _, pool in pairs(config.squadSpawnOptionsTable) do
					pool[1].minAnger = 900
				end
			end)
			local rolls = 0
			local random = game.env.math.random
			game.env.math.random = function(...)
				rolls = rolls + 1
				return random(...)
			end
			reload()
			game.env.SetupBurrow(hiveID, 3000, 100, 3000)
			rolls = 0
			assert.equal(0, game.env.SpawnRandomOffWaveSquad(hiveID))
			assert.equal(1, rolls) -- special or not
		end)

		it("have one unit of each type at least, and the others with the odds of the spawn chance", function()
			local function meanCounts(spawnChance)
				start(function(config)
					config.spawnChance = spawnChance
					config.squadSpawnOptionsTable.basic[1].units =
						{ { unit = BASIC, count = 11 }, { unit = HEALER, count = 101 } }
				end)
				setPercentages(0, 0)
				game.env.Wave()
				takeQueue()
				local total = 0
				for _ = 1, 100 do
					total = total + game.env.SpawnRandomOffWaveSquad(hiveID)
				end
				local counts = takeQueue()
				assert.equal(total, counts[BASIC] + counts[HEALER])
				return counts[BASIC] / 100, counts[HEALER] / 100
			end
			local few, many = meanCounts(0)
			assert.same({ 1, 1 }, { few, many })
			few, many = meanCounts(1)
			assert.same({ 11, 101 }, { few, many })
			few, many = meanCounts(0.3)
			assert.near(4, few, 0.75) -- five sigma
			assert.near(31, many, 2.3)
		end)

		it("can be called by the name of a unit, which the game must have", function()
			local echoed = {}
			start()
			game.env.Spring.Echo = function(...)
				echoed[#echoed + 1] = table.concat({ ... }, " ")
			end
			assert.equal(4, game.env.SpawnRandomOffWaveSquad(hiveID, SPECIAL_AIR, 4))
			assert.equal(1, game.env.SpawnRandomOffWaveSquad(hiveID, BASIC))
			assert.same({ [SPECIAL_AIR] = 4, [BASIC] = 1 }, takeQueue())
			assert.same({}, echoed)
			assert.equal(0, game.env.SpawnRandomOffWaveSquad(hiveID, "raptor_of_another_game", 4))
			assert.same({}, takeQueue())
			assert.same({ "[ERROR] Invalid Raptor Unit Name raptor_of_another_game" }, echoed)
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

		it("rejects a hive position without scum or sight before it looks at the ground and at units", function()
			local heights, searches, occupied = 0, 0, false
			game = PveSpawner.newGame("raptor", UNITS, OPTIONS, {
				GetGroundHeight = function()
					heights = heights + 1
					return 100
				end,
				GetUnitsInRectangle = function()
					searches = searches + 1
					return occupied and { 1 } or {}
				end,
			})
			game:runTo(GRACE_END)
			heights, searches = 0, 0
			assert.is_true(game.env.SpawnBurrow())
			assert.equal(100 + 9, heights) -- one per position without scum, then one good position in the start box
			assert.equal(1, searches)

			heights, searches, occupied = 0, 0, true
			assert.is_false(game.env.SpawnBurrow())
			assert.equal(100 + 900 + 100, heights) -- also one per position that no raptor sees
			assert.equal(100, searches)
		end)

		describe("of hives in a game with scum west of the start box", function()
			local scumEnd, roughEnd

			local function start(spawnType)
				scumEnd, roughEnd = PveSpawner.PVE_BOX[1], 0
				newGame({ raptor_raptorstart = spawnType }, {
					GetGroundHeight = function(x)
						return x < roughEnd and x or 100
					end,
				})
				game.env.GG.IsPosInRaptorScum = function(x)
					return x < scumEnd
				end
			end

			-- Tries to place this many hives, returns how many it placed and the lowest x of them.
			local function tryHives(count)
				local placed, minX = 0, math.huge
				for _ = 1, count do
					if game.env.SpawnBurrow() then
						placed = placed + 1
						minX = math.min(minX, game.created[#game.created].x)
					end
				end
				return placed, minX
			end

			local function spawnHives(count)
				local first = #game.created + 1
				for _ = 1, count do
					assert.is_true(game.env.SpawnBurrow())
				end
				return first
			end

			it("avoids the scum during the grace period, without a failed try", function()
				start("initialbox")
				game:runTo(GRACE_END * 0.88)
				for i = spawnHives(6), #game.created do
					assert.is_true(game.created[i].x >= PveSpawner.PVE_BOX[1])
				end
			end)

			it("prefers the scum from the last tenth of the grace period on", function()
				start("initialbox")
				game:runTo(GRACE_END * 0.92)
				for i = spawnHives(3), #game.created do
					assert.is_true(game.created[i].x < PveSpawner.PVE_BOX[1])
				end
			end)

			it("avoids the scum in the start box during the grace period", function()
				start("initialbox")
				game:runTo(100)
				scumEnd = 3000 -- half of the box
				local placed, minX = tryHives(12)
				assert.is_true(placed > 0)
				assert.is_true(minX >= scumEnd)
			end)

			it("avoids the scum also after the grace period when they avoid the players", function()
				start("avoid")
				game:runTo(GRACE_END)
				local placed, minX = tryHives(12)
				assert.is_true(placed > 0)
				assert.is_true(minX >= scumEnd)
			end)

			it("takes only flat ground on the scum", function()
				start("initialbox")
				game:runTo(GRACE_END)
				roughEnd = scumEnd / 2
				local placed, minX = tryHives(8)
				assert.equal(8, placed)
				assert.is_true(minX >= roughEnd)
			end)

			it("stays in the start box when they always spawn there", function()
				start("alwaysbox")
				game:runTo(GRACE_END)
				for i = spawnHives(3), #game.created do
					assert.is_true(game.created[i].x >= PveSpawner.PVE_BOX[1])
				end
			end)
		end)

		it("puts hives where no unit is near when the start box has no room, also without fog of war", function()
			newGame({ disable_fogofwar = true }, {
				GetAllyTeamStartBox = function(allyTeamID)
					if allyTeamID == PveSpawner.PVE_TEAM then
						return 2500, 500, 2800, 800 -- too small for a hive
					end
					return 0, 0, 4096, 4096
				end,
			})
			assert.is_true(game.env.SpawnBurrow())
			local hiveID = #game.created
			assert.equal(HIVE, game.created[hiveID].name)
			assert.is_true(game.created[hiveID].x > 2000)
			game:destroyUnit(hiveID)
			game:runTo(2)

			game:createUnit("armpw", 2650, 1300, PveSpawner.PLAYER_TEAM)
			assert.is_false(game.env.SpawnBurrow())
		end)

		it("puts turrets only on flat ground without other units", function()
			local flat, occupied = true, false
			game = PveSpawner.newGame("raptor", UNITS, OPTIONS, {
				GetGroundHeight = function(x)
					return flat and 100 or x
				end,
				GetUnitsInRectangle = function()
					return occupied and { 1 } or {}
				end,
			})
			game:runTo(100)
			game.env.GG.IsPosInRaptorScum = function()
				return true
			end
			local function place()
				return game.env.spawnCreepStructure("raptor_turret_basic_t2_v1", 96)
			end
			assert.is_number(place())
			flat = false
			assert.is_nil(place())
			flat, occupied = true, true
			assert.is_nil(place())
		end)

		it("runs a turret wave at a fixed interval", function()
			local interval = math.ceil(PveSpawner.loadConfig("raptor", UNITS, OPTIONS).turretSpawnRate) * 30
			local waves, expected = {}, {}
			game.env.spawnCreepStructuresWave = function()
				waves[#waves + 1] = game.frame
			end
			game:runTo(interval * 4)
			for frame = interval, interval * 4, interval do
				if frame > 900 then
					expected[#expected + 1] = frame
				end
			end
			assert.is_true(#expected > 1)
			assert.same(expected, waves)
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

		it("announces only the hives that were placed", function()
			local occupied = true
			newGame({}, {
				GetUnitsInRectangle = function()
					return occupied and { 1 } or {}
				end,
			})
			local function announced()
				local count = 0
				for _, event in ipairs(game.events) do
					count = count + (event[2] == "burrowSpawn" and 1 or 0)
				end
				return count
			end
			game:runTo(200)
			assert.equal(0, announced())
			occupied = false
			game:runTo(GRACE_END)
			local hives = #game:unitsOf(PveSpawner.PVE_TEAM)
			assert.is_true(hives > 0)
			assert.equal(hives, announced())
		end)

		it("publishes the number of hives as soon as they stand", function()
			game:runTo(GRACE_END)
			assert.equal(#game:unitsOf(PveSpawner.PVE_TEAM), game.rulesParams.raptor_hiveCount)
		end)

		it("does not count a hive that is destroyed on its creation", function()
			local unitCreated, stillborn = game.gadget.UnitCreated, nil
			game.gadget.UnitCreated = function(self, unitID, unitDefID, unitTeam)
				unitCreated(self, unitID, unitDefID, unitTeam)
				if unitDefID == UNITS.byName[HIVE].id and not stillborn then
					stillborn = unitID
					game:destroyUnit(unitID)
				end
			end
			game:runTo(GRACE_END)
			assert.is_number(stillborn)
			assert.equal(#game:unitsOf(PveSpawner.PVE_TEAM), game.rulesParams.raptor_hiveCount)
		end)
	end)

	describe("damage", function()
		local OTHER_TEAM = GAIA_TEAM
		local BERSERK = "raptor_land_swarmer_brood_t2_v1" -- charges with a chance of 1
		local SKIRMISH = "raptor_land_swarmer_emp_t2_v1" -- retreats with a chance of 1
		local SPECTRE = "raptor_land_swarmer_spectre_t3_v1"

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

		it("lets only its own raptors charge or retreat after a hit", function()
			newGame({}, {
				GetUnitSeparation = function()
					return 100
				end,
			})
			game:runTo(100)
			for _, name in ipairs({ BERSERK, SKIRMISH }) do
				for _, team in ipairs({ OTHER_TEAM, PveSpawner.PVE_TEAM }) do
					local victim = game:createUnit("armpw", 500, 500, PveSpawner.PLAYER_TEAM)
					local attacker = game:createUnit(name, 600, 500, team)
					local before = #game.orders
					damaged(victim, attacker)
					local ordered = game.orders[before + 1]
					assert.equal(team == PveSpawner.PVE_TEAM and attacker or nil, ordered and ordered.unitID)
				end
				local before = #game.orders
				local friend = game:createUnit("armpw", 500, 500, PveSpawner.PVE_TEAM)
				damaged(friend, game:createUnit(name, 600, 500, PveSpawner.PVE_TEAM))
				assert.equal(before, #game.orders)
			end
		end)

		it("lets a retreating raptor teleport only to where no unit stands", function()
			local occupied, teleports = false, 0
			newGame({}, {
				GetUnitsInRectangle = function()
					return occupied and { 1 } or {}
				end,
				GetUnitSeparation = function()
					return 1e5 -- too far to charge
				end,
				SetUnitPosition = function()
					teleports = teleports + 1
				end,
			})
			game:runTo(100)
			for i = 1, 2 do
				occupied = i == 2
				local attacker = game:createUnit(SPECTRE, 2100, 2000, PveSpawner.PVE_TEAM)
				local before = #game.orders
				for _ = 1, 1000 do -- it retreats with a chance of 0.25; a victim has one reaction per two seconds
					damaged(game:createUnit("armpw", 2000, 2000, PveSpawner.PLAYER_TEAM), attacker)
					if #game.orders > before then
						break
					end
				end
				local CMD = game.env.CMD
				assert.equal(occupied and CMD.MOVE or CMD.STOP, game.orders[before + 1].cmdID)
				assert.equal(1, teleports)
			end
		end)

		it("staggers a queen faster with units that have a multiplier, and several queens slower", function()
			local units = PveSpawner.withUnits(UNITS, {
				hitter = {},
				staggerer = { customparams = { bossStaggerMultiplier = 3 } },
			})
			local damage = PveSpawner.loadConfig("raptor", UNITS, OPTIONS).queenStagger.health * 0.2
			local lost = {}
			for queens = 1, 2 do
				lost[queens] = {}
				local options = { raptor_queen_count = queens }
				for key, value in pairs(OPTIONS) do
					options[key] = value
				end
				game = PveSpawner.newGame("raptor", units, options)
				local queenID = runToQueen()
				game:runTo(game.frame + 60) -- her health is known
				local params = game.rulesParams
				for i, name in ipairs({ "hitter", "staggerer" }) do
					local before = params.raptorQueenStaggerPercentage
					preDamaged(queenID, damage, game:createUnit(name, 500, 500, PveSpawner.PLAYER_TEAM))
					game:runTo(game.frame + 30)
					lost[queens][i] = before - params.raptorQueenStaggerPercentage
				end
				assert.is_true(lost[queens][1] >= 5)
				assert.near(lost[queens][1] * 3, lost[queens][2], 2) -- whole percents
			end
			assert.near(lost[1][2] / 2, lost[2][2], 2)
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

			local before = #game.orders
			for _, name in ipairs({ BERSERK, SKIRMISH }) do -- raptors of players react to nothing
				damaged(queenID, game:createUnit(name, queen.x, queen.z, PveSpawner.PLAYER_TEAM))
			end
			assert.equal(before, #game.orders)
		end)

		it("of and to a queen goes by her health", function()
			local config = PveSpawner.loadConfig("raptor", UNITS, OPTIONS)
			local queenID = runToQueen()
			local queen = game.units[queenID]
			for _, case in ipairs({
				{ health = 1, taken = 2, dealt = 0.25 },
				{ health = 0.4, taken = 1, dealt = 0.5 },
				{ health = 0.2, taken = 0.75, dealt = 0.75 },
				{ health = 0.08, taken = 0.5, dealt = 1 },
				{ health = 0.03, taken = 0.25, dealt = 2 },
			}) do
				queen.health = queen.def.health * case.health
				game:runTo(game.frame + 30)
				assert.near(case.taken / config.healthMod, preDamaged(queenID, 1, game.commanderID), 1e-3)
				assert.near(case.dealt * config.damageMod, (preDamaged(game.commanderID, 1, queenID)), 1e-3)
			end
		end)

		it("makes a queen resist what hit her before, half as much while she is staggered", function()
			newGame({}, {
				AddUnitDamage = function() end,
			})
			local config = PveSpawner.loadConfig("raptor", UNITS, OPTIONS)
			local queenID = runToQueen()
			local queen = game.units[queenID]
			queen.health = queen.def.health
			game:runTo(game.frame + 30)

			local hit = queen.def.health * 0.01
			local unresisted = 2 / config.healthMod -- at full health
			local perHit = 5 * config.queenResistanceMult * unresisted * 0.01
			assert.is_true(perHit > 0.02 and perHit < 0.5)
			assert.near(1 - perHit, preDamaged(queenID, hit, game.commanderID) / hit / unresisted, 1e-3)
			-- the first hit counts once whole and once less what was resisted
			local resistance = perHit * (2 - perHit)
			assert.near(1 - resistance, preDamaged(queenID, hit, game.commanderID) / hit / unresisted, 1e-3)

			for _ = 1, 100 do
				preDamaged(queenID, 1e6, game.commanderID)
			end
			assert.near(0.05, preDamaged(queenID, hit, game.commanderID) / hit / unresisted, 1e-3)
			game:runTo(game.frame + 30)
			assert.is_true(game.rulesParams.raptorQueenStaggerActive)
			assert.near(1 - 0.95 / 2, preDamaged(queenID, hit, game.commanderID) / hit / unresisted, 1e-3)
		end)

		it("shares the lightning of a stagger among the queens", function()
			local cases = {
				{ queens = 1, burst = 50, perSecond = 10 },
				{ queens = 40, burst = 7, perSecond = 7 },
			}
			for _, case in ipairs(cases) do
				newGame({ raptor_queen_count = case.queens }, {
					AddUnitDamage = function() end,
				})
				local queenID = runToQueen()
				game:runTo(game.frame + case.queens * 30 + 30)
				local bolts = 0
				game.env.GG.SpawnEnvironmentalLightning = function()
					bolts = bolts + 1
				end
				for _ = 1, 200 do
					preDamaged(queenID, 1e6, game.commanderID)
				end
				game:runTo(game.frame + 30)
				assert.is_true(game.rulesParams.raptorQueenStaggerActive)
				assert.equal(case.queens * (case.burst + case.perSecond), bolts) -- both in the first second
				game:runTo(game.frame + 30)
				assert.equal(case.queens * (case.burst + case.perSecond * 2), bolts)
			end
		end)
	end)
end)

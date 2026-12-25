local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local base64 = require("common/luaUtilities/base64")

local GADGET_PATH = "luarules/gadgets/scav_spawner_defense.lua"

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

	local function runToBoss()
		while game.rulesParams.BossFightStarted == 0 and game.frame < BOSS_LIMIT do
			game:runTo(game.frame + 30)
		end
		assert.equal(1, game.rulesParams.BossFightStarted)
	end

	it("loses the game when its boss is killed", function()
		local params = game.rulesParams
		runToBoss()
		assert.is_true(params.scavBossHealth > 0)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])

		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		assert.equal(0, params.BossFightStarted)
		assert.is_true(game.deadTeams[PveSpawner.PVE_TEAM])
		assert.equal(1, params.scavBossesKilled)
		game:runTo(game.frame + 30)
	end)

	-- Loads the gadget again, with a config that `adjust` changes first, and formulas that `watch` can wrap.
	local function loadWith(adjust, watch)
		local env = game.env
		local include = env.VFS.Include
		env.VFS.Include = function(path, ...)
			local result = include(path, ...)
			if path == "luarules/configs/scav_spawn_defs.lua" then
				adjust(result)
			elseif watch and path == "luarules/pve/formulas.lua" then
				watch(result)
			end
			return result
		end
		SpecEnv.include(env, GADGET_PATH)
		env.VFS.Include = include
		game:callin("GameStart")
	end

	local function sizeOfWaves()
		local size = 0
		for _ = 1, 40 do -- the size of one is random
			size = size + game.env.Wave()
		end
		return size
	end

	it("starts again without killed bosses in an endless game", function()
		game = PveSpawner.newGame("scav", UNITS, {
			scav_difficulty = "epic",
			scav_graceperiodmult = 0.1,
			scav_bosstimemult = 0.1,
			scav_endless = true,
		})
		local params = game.rulesParams
		runToBoss()
		local boss = next(Json.decode(params.pveBossInfo).statuses)
		game:destroyUnit(tonumber(boss), game.commanderID)
		assert.equal(0, params.BossFightStarted)
		assert.equal(0, params.scavBossHealth)
		assert.equal(2, params.scavBossesTotal)
		assert.equal(0, params.scavBossesKilled)
		assert.is_nil(game.deadTeams[PveSpawner.PVE_TEAM])
	end)

	it("starts again with larger waves in an endless game", function()
		game = PveSpawner.newGame("scav", UNITS, {
			scav_difficulty = "epic",
			scav_graceperiodmult = 0.1,
			scav_bosstimemult = 0.1,
			scav_endless = true,
		})
		loadWith(function(config)
			config.difficultyParameters[config.difficulty].minScavs = 200 -- after the last difficulty it comes again
		end)
		game:runTo(GRACE_END)
		local before = sizeOfWaves()
		local wave = game.env.Wave
		game.env.Wave = function() end
		runToBoss()
		game.env.Wave = wave
		local boss = next(Json.decode(game.rulesParams.pveBossInfo).statuses)
		game:destroyUnit(tonumber(boss), game.commanderID)
		assert.is_true(sizeOfWaves() > before * 3)
	end)

	it("puts a boss without a beacon into its start box, even where players see it", function()
		game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
			IsPosInLos = function()
				return true
			end,
		})
		game:runTo(1)
		assert.equal(0, #game:unitsOf(PveSpawner.PVE_TEAM))
		local boss = game.created[game.env.SpawnBoss()]
		local xMin, zMin, xMax, zMax = unpack(PveSpawner.PVE_BOX)
		assert.is_true(boss.x >= xMin and boss.x <= xMax and boss.z >= zMin and boss.z <= zMax)
	end)

	it("puts a boss without a beacon on flat and free ground away from the map edge", function()
		game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
			GetAllyTeamStartBox = function(allyTeamID)
				if allyTeamID == PveSpawner.PVE_TEAM then
					return 2048, 0, 4096, 4096
				end
				return 256, 256, 1536, 3840
			end,
			GetGroundHeight = function(x) -- a slope up to 2700
				return math.min(x, 2700)
			end,
			GetUnitsInRectangle = function(_, _, _, zMax)
				return zMax > 2048 and { 1 } or {}
			end,
			IsPosInLos = function() -- leaves only the search that ignores what players see
				return true
			end,
		})
		for _ = 1, 50 do
			local boss = game.created[game.env.SpawnBoss()]
			assert.is_true(boss.x - 128 >= 2700 - 30 and boss.x + 128 < 4096, "x " .. boss.x)
			assert.is_true(boss.z - 128 > 0 and boss.z + 128 <= 2048, "z " .. boss.z)
		end
	end)

	it("reads its start box at the start of the game, or when it is loaded during the game", function()
		local reads
		local function load()
			SpecEnv.include(game.env, GADGET_PATH)
			reads = 0
			game.gadget.SetInitialSpawnBox = function()
				reads = reads + 1
			end
			game:callin("Initialize")
		end
		load()
		assert.equal(0, reads)
		game:callin("GameStart")
		assert.equal(1, reads)
		game:runTo(1)
		load()
		assert.equal(1, reads)
	end)

	it("goes on after the gadget is reloaded during the game", function()
		game:runTo(GRACE_END + 300)
		SpecEnv.include(game.env, GADGET_PATH)
		game:callin("Initialize")
		for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
			game:destroyUnit(unitID, game.commanderID)
		end
		local before = #game.created
		game:runTo(game.frame + 600) -- spawnChance can leave several tries without a beacon
		assert.is_true(#game.created > before)
		assert.is_true(isBeacon(game.created[before + 1]))
	end)

	it("removes the other AIs of its ally team, with or without units", function()
		for units = 0, 2 do
			local OTHER_AI = 3
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetTeamList = function(allyTeamID)
					if allyTeamID == PveSpawner.PVE_TEAM then
						return { PveSpawner.PVE_TEAM, OTHER_AI }
					end
					return allyTeamID and { allyTeamID } or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, OTHER_AI, 2 }
				end,
				GetTeamLuaAI = function(teamID)
					return (teamID == PveSpawner.PVE_TEAM or teamID == OTHER_AI) and "ScavengersAI" or nil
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

	describe("events", function()
		local widgetListens, chatActions, relay, received

		before_each(function()
			widgetListens, chatActions, received = true, 0, {}
			local env = game.env
			env.gadget = {}
			env.gadgetHandler = {
				IsSyncedCode = function()
					return false
				end,
				AddSyncAction = function(_, name, action)
					assert.equal("ScavEvent", name)
					relay = action
				end,
				AddChatAction = function()
					chatActions = chatActions + 1
				end,
			}
			env.Script = {
				LuaUI = setmetatable({}, {
					__call = function(_, name)
						return name == "ScavEvent" and widgetListens
					end,
					__index = function(_, name)
						assert(name == "ScavEvent" and widgetListens, "no widget has this callin")
						return function(event)
							received[#received + 1] = event
						end
					end,
				}),
			}
			SpecEnv.include(env, GADGET_PATH)
			env.gadget:Initialize()
		end)

		it("reach the widgets that listen for them, without asking for it", function()
			relay("ScavEvent", "wave", 12)
			relay("ScavEvent", "firstWave")
			relay("ScavEvent", "bossResistance", 34, 2)
			assert.same({
				{ type = "wave", number = 12 },
				{ type = "firstWave" },
				{ type = "bossResistance", number = 34, tech = 2 },
			}, received)
			assert.equal(0, chatActions)
		end)

		it("are not sent when no widget listens", function()
			widgetListens = false
			relay("ScavEvent", "wave", 12)
			assert.same({}, received)
		end)
	end)

	-- Half a second after a second the anger, and what goes by it, is updated.
	describe("anger", function()
		local params

		-- The boss is due after 1100 seconds, or in half of that for the tech anger; nothing spawns.
		local function start(adjust)
			game = PveSpawner.newGame("scav", UNITS, { scav_graceperiodmult = 2, scav_bosstimemult = 0.5 })
			loadWith(function(config)
				config.gracePeriod, config.bossTime, config.economyScale = 100, 1000, 3
				config.difficultyParameters[config.difficulty].bossTime = 1000
				config.difficultyParameters[config.difficulty + 1] = nil -- the next round is of the same difficulty
				if adjust then
					adjust(config)
				end
			end)
			params = game.rulesParams
			game.env.Wave = function() end
			game.env.SpawnBurrow = function() end
			game.env.SpawnBoss = function() end
			game:runTo(1)
		end

		local function runToSecond(second)
			game.frame = second * 30 + 15
			game:runTo(game.frame + 1)
		end

		it("goes by the grace period, the boss time and the economy", function()
			start()
			runToSecond(300)
			assert.equal(24, params.scavTechAnger) -- (300.5 - 50) / (2200 - 50), doubled by the economy
			assert.equal(21, params.scavBossAnger) -- (300.5 - 100) / (1100 - 100)
		end)

		it(
			"starts again in the next round of an endless game, tech anger from the end of the first grace period",
			function()
				start()
				runToSecond(600)
				game.env.updateDifficultyForSurvival() -- a grace period until 599.5, the boss after 1599.5
				runToSecond(800)
				assert.equal(46, params.scavTechAnger) -- (800.5 - 100) / (3199 - 100), doubled
				assert.equal(21, params.scavBossAnger) -- (800.5 - 599.5) / 1000
			end
		)

		it("rises with aggression by the time to the boss without the grace period", function()
			start(function(config)
				config.angerBonus = 72.6
			end)
			runToSecond(303)
			local beacon = game:createUnit("scavbeacon_t1_scav", 3000, 3000, PveSpawner.PVE_TEAM)
			game.env.SetupBurrow(beacon, 3000, 100, 3000)
			game:destroyUnit(beacon, game.commanderID)
			runToSecond(304)
			assert.near(2.6, params.ScavBossAngerGain_Aggression, 1e-3) -- 72.2 * 1% * 3600 / 1000
			runToSecond(305)
			assert.equal(24, params.scavBossAnger) -- 20.55 by time and 2.6, rounded up together
		end)
	end)

	it("sends waves of another size when a boss is there", function()
		loadWith(function(config)
			config.minScavs, config.maxScavs, config.bossFightWaveSizeScale = 20, 50, 30
		end)
		local wave = game.env.Wave
		local function maxWaveSize()
			for i = 1, math.huge do
				local name, value = debug.getupvalue(wave, i)
				if assert(name) == "currentMaxWaveSize" then
					return value
				end
			end
		end
		game:runTo(60)
		assert.near(20, maxWaveSize(), 1e-3)
		runToBoss()
		local expected = math.ceil((20 + math.ceil(game.rulesParams.scavTechAnger * 0.01 * 30)) * 0.3)
		game:runTo(game.frame + 30)
		assert.near(expected, maxWaveSize(), 1e-3)
	end)

	describe("squad targets", function()
		local first, second, target, refreshed

		before_each(function()
			game = PveSpawner.newGame("scav", UNITS, { scav_difficulty = "epic" }) -- two minutes without waves
			game:runTo(1) -- removes what the team started with; there is no unit to target
			target = nil
			game.env.getRandomEnemyPos = function()
				return { x = 600, y = 100, z = 600 }, target
			end
			first, second = nil, nil
			for i = 1, 2 do
				local unitID = game:createUnit("armpw_scav", 3000, 3000 + i * 100, PveSpawner.PVE_TEAM)
				first, second = second, game.env.createSquad({ units = { unitID }, role = "raid", needsrefresh = true })
				target = game:createUnit("armfus", 600, 600, PveSpawner.PLAYER_TEAM)
			end
			game.env.refreshSquad(second) -- the first squad stays without a target
			refreshed = {}
			local refreshSquad = game.env.refreshSquad
			game.env.refreshSquad = function(squadID)
				refreshed[#refreshed + 1] = squadID
				refreshSquad(squadID)
			end
		end)

		it("are replaced when they die, also behind a squad without a target", function()
			game:destroyUnit(target)
			assert.same({ second }, refreshed)
		end)

		it("are replaced when they are captured, also behind a squad without a target", function()
			game:transferUnit(target, PveSpawner.PVE_TEAM)
			assert.same({ second }, refreshed)
		end)

		it("are looked for again by squads that found none", function()
			game:runTo(game.frame + 3000) -- one chance in 100 per frame
			assert.same({ first }, refreshed)
		end)

		it("cost a random number only for squads without one", function()
			local env = game.env
			local rolls, result = {}, 1
			env.math.random = function(...)
				rolls[#rolls + 1] = { ... }
				return result
			end
			SpecEnv.include(env, GADGET_PATH)
			local target
			env.getRandomEnemyPos = function()
				return { x = 600, y = 100, z = 600 }, target
			end
			local without = {}
			for i = 1, 10 do
				target = i % 5 ~= 0 and game.commanderID or nil
				local squadID = env.createSquad({ units = { 1000 + i }, role = "raid", needsrefresh = true })
				without[#without + 1] = not target and squadID or nil
			end
			refreshed = {}
			env.refreshSquad = function(squadID)
				refreshed[#refreshed + 1] = squadID
			end
			for roll, expected in pairs({ [1] = without, [2] = {}, [100] = {} }) do
				rolls, result, refreshed = {}, roll, {}
				env.manageAllSquads()
				assert.same({ { 1, 100 }, { 1, 100 } }, rolls)
				assert.same(expected, refreshed)
			end
		end)
	end)

	describe("squads", function()
		local squad

		local function addBeacons(count)
			for i = 1, count do
				local beacon = game:createUnit("scavbeacon_t1_scav", 2100 + i * 300, 3400, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(beacon, 2100 + i * 300, 100, 3400)
			end
		end

		local function living()
			local count = 0
			for _, unitID in ipairs(squad) do
				count = count + (game.units[unitID] and not game.units[unitID].isDead and 1 or 0)
			end
			return count
		end

		before_each(function()
			game = PveSpawner.newGame("scav", UNITS, { scav_difficulty = "epic" }) -- two minutes without waves
			game:runTo(1) -- removes what the team started with
			squad = {}
			for i = 1, 3 do
				squad[i] = game:createUnit("armpw_scav", 3000 + i * 32, 3000, PveSpawner.PVE_TEAM)
			end
			game.env.createSquad({ units = { unpack(squad) }, role = "raid", life = 2, needsrefresh = true })
		end)

		-- Those whose life is over die in the next frames.
		local function endWave()
			game.env.squadManagerKillerLoop()
			game:runTo(game.frame + 1)
		end

		it("die when their number of waves is over", function()
			addBeacons(3)
			endWave()
			assert.equal(3, living())
			endWave()
			assert.equal(0, living())
		end)

		it("die late when there were too few beacons at the end of their life", function()
			addBeacons(2)
			for _ = 1, 4 do
				endWave()
			end
			assert.equal(3, living())
			addBeacons(1)
			endWave()
			assert.equal(0, living())
		end)

		it("die a few units per frame, but within 300 frames", function()
			addBeacons(3)
			endWave()
			endWave() -- the end of the first squad
			for _, case in ipairs({
				{ units = 320, perFrame = 3, frames = 107 },
				{ units = 1200, perFrame = 4, frames = 300 },
			}) do
				squad = {}
				for i = 1, case.units do
					squad[i] = game:createUnit("armpw_scav", 2100 + i, 3000, PveSpawner.PVE_TEAM)
					if i % 40 == 0 then
						local members = { unpack(squad, i - 39, i) }
						game.env.createSquad({ units = members, role = "raid", life = 1, needsrefresh = true })
					end
				end
				for _ = 1, 4 do -- the waves that come before all are dead change nothing
					game.env.squadManagerKillerLoop()
				end
				local left = living()
				assert.equal(case.units, left)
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
			addBeacons(3)
			for i = 4, 9 do
				squad[i] = game:createUnit("armpw_scav", 3000 + i * 32, 3000, PveSpawner.PVE_TEAM)
			end
			game.env.createSquad({ units = { unpack(squad) }, role = "raid", life = 1, needsrefresh = true })
			game.env.squadManagerKillerLoop()
			game:transferUnit(squad[7], PveSpawner.PLAYER_TEAM)
			game:destroyUnit(squad[8])
			local reused = game:createUnit("armpw_scav", 3000, 3000, PveSpawner.PVE_TEAM)
			game.units[squad[8]] = game.units[reused] -- the engine gives the ID of a dead unit to a new one
			game.units[reused] = nil
			game.dead = {}
			game.env.createSquad({ units = { squad[8] }, role = "raid", life = 10, needsrefresh = true })
			game:runTo(game.frame + 10)
			assert.equal(2, living())
			assert.is_nil(game.units[squad[7]].isDead)
			assert.is_nil(game.units[squad[8]].isDead)
		end)

		it("of kamikazes rush in with a move order, flying ones too", function()
			local kamikaze = {
				isscavenger = true,
				scavcustomsquad = true,
				scavsquadbehavior = "kamikaze",
			}
			local units = PveSpawner.withUnits(UNITS, {
				crawler_scav = { health = 100, speed = 60, canmove = true, customparams = kamikaze },
				flyer_scav = { health = 100, speed = 60, canmove = true, canfly = true, customparams = kamikaze },
			})
			for _, name in ipairs({ "crawler_scav", "flyer_scav", "armvadert4_scav" }) do
				game = PveSpawner.newGame("scav", units, OPTIONS)
				game:runTo(GRACE_END)
				local before = #game.created
				game.env.SpawnRandomOffWaveSquad(game:unitsOf(PveSpawner.PVE_TEAM)[1], name, 5)
				game:runTo(GRACE_END + 10)
				local ordered = 0
				for _, order in ipairs(game.orders) do
					if order.unitID > before and game.created[order.unitID].name == name then
						assert.equal(game.env.CMD.MOVE, order.cmdID)
						ordered = ordered + 1
					end
				end
				assert.is_true(ordered > 0, name)
			end
		end)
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

		it("send the idle unit of a scattered squad to the middle of the squad", function()
			for i, unitID in ipairs(squad) do
				game.units[unitID].x = 1500 + i * 400
			end
			game.env.createSquad({ units = squad, role = "raid", regroupenabled = true, needsrefresh = true })
			runUntilOrdered(squad)
			clearOrders({ squad[2] })
			runUntilOrdered(squad)
			assert.is_true(#game.orders > 0)
			for _, order in ipairs(game.orders) do
				assert.equal(squad[2], order.unitID)
				assert.near(2700, order.params[1], 256)
				assert.near(3000, order.params[3], 256)
			end
		end)

		it("are not given to units that cannot move, except the rally point of a factory, once", function()
			local rallies = 0
			local lab = game:createUnit("armlab_scav", 3200, 3400, PveSpawner.PVE_TEAM)
			local static = {}
			for i, name in ipairs({ "corllt_scav", "leghive_scav" }) do -- the second one has canMove, but no speed
				static[game:createUnit(name, 2900 + i * 100, 3400, PveSpawner.PVE_TEAM)] = true
			end
			game:runTo(2000)
			for _, order in ipairs(game.orders) do
				if order.unitID == lab and order.cmdID == game.env.CMD.MOVE then
					rallies = rallies + 1
				end
			end
			assert.equal(1, rallies)
			for unitID, unit in ipairs(game.created) do
				static[unitID] = static[unitID] or isBeacon(unit) or nil
			end
			for _, order in ipairs(game.orders) do
				assert.is_nil(static[order.unitID])
			end
		end)

		it("give each new factory one rally point, and nothing to new turrets", function()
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
				for _ = 1, 30 do -- more than there are in a wave
					game.env.placeTurrets()
				end
			end
			local expected, ordered = {}, {}
			for unitID = before + 1, #game.created do
				if game.units[unitID].def.isFactory then
					expected[#expected + 1] = { unitID, game.env.CMD.FIGHT }
				end
			end
			for i, order in ipairs(game.orders) do
				ordered[i] = { order.unitID, order.cmdID }
			end
			assert.is_true(#expected > 0)
			assert.is_true(#game.created - before > #expected)
			assert.same(expected, ordered)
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

		it("gives a burrow on a shoreline waves of the surface at its centre", function()
			local config = PveSpawner.loadConfig("scav", UNITS, OPTIONS)
			local isCommander = {}
			for _, group in ipairs({ "commanders", "decoyCommanders" }) do
				for name in pairs(config.squadSpawnOptionsTable[group]) do
					isCommander[name] = true
				end
			end
			for surface, x in pairs({ Sea = 2990, Land = 3010 }) do
				local allowed = {}
				for name, pool in pairs(config.squadSpawnOptionsTable) do
					for _, squad in ipairs(name:find(surface .. "$") and pool or {}) do
						for _, entry in ipairs(squad.units) do
							allowed[entry.unit] = true
						end
					end
				end
				game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
					GetGroundHeight = function(posX)
						return posX < 3000 and -50 or 100
					end,
				})
				game.env.SpawnMinions = function() end
				game.env.SpawnBurrow = function() -- the only beacon is the one on the shoreline
					if #game:unitsOf(PveSpawner.PVE_TEAM) == 0 then
						local beacon = game:createUnit("scavbeacon_t1_scav", x, 2000, PveSpawner.PVE_TEAM)
						game.env.SetupBurrow(beacon, x, 100, 2000)
						return true
					end
				end
				game:runTo(GRACE_END + 600)
				local units = 0
				for unitID = 2, #game.created do
					local name = game.created[unitID].name
					if not isBeacon(game.created[unitID]) and not isCommander[name] then
						assert.is_true(allowed[name], surface .. " " .. name)
						units = units + 1
					end
				end
				assert.is_true(units > 0)
			end
		end)

		-- Half of the square around the box is outside of it. The players see everything, so that only the
		-- searches that ignore it are left.
		describe("in a start box that is no rectangle", function()
			local function isInside(unit)
				return unit.x >= 2048 and unit.z >= 1024 and (unit.x - 2048) + (unit.z - 1024) <= 2048
			end

			local isSeen

			before_each(function()
				isSeen = function()
					return true
				end
				local options = {
					mapmetadata_startbox_override = base64.Encode(
						'{"startboxes":[{"poly":[{"x":0,"y":0},{"x":50,"y":200}]},'
							.. '{"poly":[{"x":100,"y":50},{"x":200,"y":50},{"x":100,"y":150}]}]}'
					),
				}
				for name, value in pairs(OPTIONS) do
					options[name] = value
				end
				game = PveSpawner.newGame("scav", UNITS, options, {
					IsPosInLos = function(x)
						return isSeen(x)
					end,
					GetUnitsInRectangle = function()
						return {}
					end,
				})
			end)

			it("finds a place for every beacon", function()
				for _ = 1, 30 do
					local before = #game.created
					assert.is_true(game.env.SpawnBurrow())
					if #game.created > before then -- spawnChance decides
						assert.is_true(isInside(game.created[#game.created]))
					end
				end
			end)

			it("finds a place for every boss", function()
				for _ = 1, 30 do
					local boss = game.env.SpawnBoss()
					assert.is_number(boss)
					assert.is_true(isInside(game.created[boss]))
				end
			end)

			it("puts every boss where players do not see it", function()
				isSeen = function(x)
					return x > 2700
				end
				for _ = 1, 30 do
					local boss = game.created[game.env.SpawnBoss()]
					assert.is_true(isInside(boss))
					assert.is_true(boss.x <= 2700, "x " .. boss.x)
				end
			end)
		end)

		it("puts a turret on its own surface only", function()
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetGroundHeight = function(x)
					return x < 2000 and -50 or 100
				end,
			})
			game.env.GG.IsPosInRaptorScum = function()
				return 1
			end
			local turrets = { land = { "corllt_scav", 0 }, sea = { "armtl_scav", 0 } }
			for surface, turret in pairs(turrets) do
				for _ = 1, 30 do
					local unitID = game.env.spawnCreepStructure(turret[1], { surfaceType = surface }, 128)
					if unitID then
						assert.equal(surface, game.created[unitID].x < 2000 and "sea" or "land")
						turret[2] = turret[2] + 1
					end
				end
				assert.is_true(turret[2] > 0)
			end
		end)

		it("gives up the search for a turret's place when the first free one is on the wrong surface", function()
			local SHORE = 1024 -- a quarter of the map is water
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetGroundHeight = function(x)
					return x < SHORE and -50 or 100
				end,
				GetUnitsInRectangle = function()
					return {}
				end,
			})
			local free, isWater
			game.env.GG.IsPosInRaptorScum = function(x)
				if math.abs(x - SHORE) > 128 then -- not flat enough otherwise
					free, isWater = free + 1, x < SHORE
					return 1
				end
			end
			for name, turret in pairs({ corllt_scav = { "land", 0.75 }, armtl_scav = { "sea", 0.25 } }) do
				local surface, share = unpack(turret)
				local count, searches = 0, 400
				for _ = 1, searches do
					free = 0
					local unitID = game.env.spawnCreepStructure(name, { surfaceType = surface }, 128)
					assert.is_true(free <= 1)
					assert.equal(free == 1 and isWater == (surface == "sea"), unitID ~= nil)
					count = count + (unitID and 1 or 0)
				end
				assert.near(share, count / searches, 0.1, surface)
			end
		end)

		it("looks for units around a new turret only where there is scum", function()
			local queries, positions = 0, 0
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetUnitsInRectangle = function()
					queries = queries + 1
					return {}
				end,
			})
			game.env.GG.IsPosInRaptorScum = function()
				positions = positions + 1
			end
			game:runTo(GRACE_END)
			queries, positions = 0, 0
			for _ = 1, 20 do
				game.env.spawnCreepStructuresWave()
			end
			for _ = 1, 200 do
				game.env.placeTurrets()
			end
			assert.is_true(positions > 0)
			assert.equal(0, queries)
		end)

		it("adds a beacon while there are too few, then one per spawn interval", function()
			local searches = {}
			game.env.SpawnBurrow = function()
				searches[#searches + 1] = game.frame
				local x = 2100 + #searches * 100
				game.env.SetupBurrow(game:createUnit("scavbeacon_t1_scav", x, 2000, PveSpawner.PVE_TEAM), x, 100, 2000)
				return true
			end
			game:runTo(GRACE_END)
			assert.equal(4, #searches)
			game:runTo(GRACE_END + 95 * 30) -- burrowSpawnRate of this difficulty is 90 seconds
			assert.equal(5, #searches)
			assert.is_true(searches[5] - searches[4] > 90 * 30)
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

	describe("turret waves", function()
		local TURRET = "corllt_scav"
		local config, hasScum, start, before

		-- Every wave adds `size` turrets of one kind, until more than `maxExisting` stand.
		local function startWithWaves(size, maxExisting, units, engine)
			game = PveSpawner.newGame("scav", units or UNITS, OPTIONS, engine)
			local env = game.env
			loadWith(function(loaded)
				config = loaded
				config.spawnChance = 1
				config.turretSpawnRate = 1e6
				config.scavTurrets = {
					[TURRET] = {
						minBossAnger = -100, -- half of the way to its limit at anger 0
						maxBossAnger = 1000,
						spawnedPerWave = size,
						maxExisting = maxExisting * 2,
						surfaceType = "land",
					},
				}
			end)
			hasScum = true
			env.GG.IsPosInRaptorScum = function()
				return hasScum and 1 or nil
			end
			env.Wave = function() end
			env.SpawnMinions = function() end
			game:runTo(GRACE_END + 10) -- during the grace period a wave is smaller
			start, before = game.frame, #game.created
		end

		-- Returns the number of new turrets, the most in one frame, and the frame of the last one after the start.
		local function placed()
			local count, most, last, perFrame = 0, 0, 0, {}
			for unitID = before + 1, #game.created do
				local unit = game.created[unitID]
				if unit.name == TURRET then
					count, last = count + 1, unit.frame - start
					perFrame[last] = (perFrame[last] or 0) + 1
					most = math.max(most, perFrame[last])
				end
			end
			return count, most, last
		end

		it("create one turret per frame", function()
			startWithWaves(10, 1000)
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 60)
			assert.same({ 10, 1, 10 }, { placed() })
		end)

		it("order a turret to patrol when tweakdefs made it a builder", function()
			local builder = { health = 100, builder = true, workertime = 100, customparams = { isscavenger = true } }
			startWithWaves(5, 1000, PveSpawner.withUnits(UNITS, { [TURRET] = builder }))
			game.orders = {}
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 60)
			local patrols = 0
			for _, order in ipairs(game.orders) do
				if game.created[order.unitID].name == TURRET then
					assert.equal(game.env.CMD.PATROL, order.cmdID)
					patrols = patrols + 1
				end
			end
			assert.equal(5, patrols)
		end)

		it("create two turrets per frame when more than 60 wait", function()
			startWithWaves(75, 1000)
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 60)
			assert.same({ 75, 2, 38 }, { placed() })
		end)

		it("begin in the frame they are due", function()
			startWithWaves(3, 1000)
			config.turretSpawnRate = 1
			local due = 930 -- the first whole second later than frame 900
			game:runTo(due - 1)
			assert.equal(0, (placed()))
			game:runTo(due)
			assert.equal(1, (placed()))
			game:runTo(due + 5)
			assert.equal(3, (placed()))
		end)

		it("together keep the limit of a kind", function()
			startWithWaves(10, 11)
			for _ = 1, 3 do
				game.env.spawnCreepStructuresWave()
			end
			game:runTo(start + 60)
			assert.equal(12, (placed()))
		end)

		it("are not cut short by the death of a beacon, which adds one", function()
			startWithWaves(10, 1000)
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 3)
			game:destroyUnit(game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName.scavbeacon_t1_scav.id)[1])
			game:runTo(start + 60)
			assert.same({ 20, 1, 20 }, { placed() })
		end)

		it("come for every beacon that dies, one after the other from the next frame on", function()
			startWithWaves(10, 1000)
			for i = 1, 3 do
				game:destroyUnit(game:createUnit("scavbeacon_t1_scav", 3000, i * 100, PveSpawner.PVE_TEAM))
			end
			assert.equal(0, (placed()))
			game:runTo(start + 60)
			assert.same({ 30, 1, 30 }, { placed() })
		end)

		it("come for a beacon that dies when another one is due, too", function()
			startWithWaves(3, 1000)
			config.turretSpawnRate = 1
			game:runTo(929)
			game:destroyUnit(game:createUnit("scavbeacon_t1_scav", 3000, 3000, PveSpawner.PVE_TEAM))
			game:runTo(950)
			assert.equal(6, (placed()))
		end)

		it("keep the unit type limit, also when it is reached after the wave", function()
			startWithWaves(10, 1000)
			local atLimit = true
			game.env.GG.UnitTypeLimits.IsAtLimit = function(team, unitDefID)
				return atLimit and team == PveSpawner.PVE_TEAM and unitDefID == UNITS.byName[TURRET].id
			end
			game.env.spawnCreepStructuresWave()
			atLimit = false
			game:runTo(start + 20)
			assert.equal(0, (placed()))

			game.env.spawnCreepStructuresWave()
			game:runTo(start + 24)
			atLimit = true
			game:runTo(start + 60)
			assert.equal(4, (placed()))
		end)

		it("keep a distance to other units that depends on the size of the turret", function()
			for footprint, distance in pairs({ [2] = 80, [8] = 224 }) do -- 32 and half the mean of width and depth
				local turret = {
					health = 100,
					footprintx = footprint,
					footprintz = 2 * footprint,
					customparams = { isscavenger = true },
				}
				local widths = {}
				startWithWaves(3, 1000, PveSpawner.withUnits(UNITS, { [TURRET] = turret }), {
					GetUnitsInRectangle = function(xMin, _, xMax)
						widths[#widths + 1] = xMax - xMin
						return {}
					end,
				})
				widths = {}
				game.env.spawnCreepStructuresWave()
				game:runTo(start + 60)
				assert.equal(3, (placed()))
				assert.same({ distance * 2, distance * 2, distance * 2 }, widths)
			end
		end)

		it("try 55 places for each turret", function()
			startWithWaves(3, 1000)
			local tries = 0
			game.env.GG.IsPosInRaptorScum = function()
				tries = tries + 1
			end
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 60)
			assert.equal(0, (placed()))
			assert.equal(3 * 55, tries)
		end)

		it("look for a place when it is the turn of a turret, and drop those without one", function()
			startWithWaves(10, 1000)
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 4)
			hasScum = false
			game:runTo(start + 8)
			hasScum = true
			game:runTo(start + 60)
			assert.same({ 6, 1, 10 }, { placed() })
		end)

		it("go on when the first boss comes", function()
			startWithWaves(10, 1000)
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 4)
			game.env.updateSpawnBoss()
			game:runTo(start + 60)
			assert.same({ 10, 1, 10 }, { placed() })
		end)

		it("create nothing after the last boss died", function()
			startWithWaves(10, 1000)
			game.env.updateSpawnBoss()
			game.env.spawnCreepStructuresWave()
			game:runTo(start + 4)
			local bosses = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[config.bossName].id)
			game:destroyUnit(bosses[1], game.commanderID)
			game:runTo(start + 60)
			assert.equal(4, (placed()))
		end)
	end)

	it("announces only the beacons that were placed", function()
		local occupied = true
		game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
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
		game:runTo(60)
		assert.equal(0, announced())
		occupied = false
		game:runTo(GRACE_END)
		local beacons = #game:unitsOf(PveSpawner.PVE_TEAM)
		assert.is_true(beacons > 0)
		assert.equal(beacons, announced())
		assert.equal(beacons, game.rulesParams.scav_hiveCount)
	end)

	describe("bosses", function()
		local bolts

		local function startWithBosses(units, count, engine)
			engine = engine or {}
			engine.AddUnitDamage = function() end
			local options = { scav_boss_count = count }
			for name, value in pairs(OPTIONS) do
				options[name] = value
			end
			game = PveSpawner.newGame("scav", units, options, engine)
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

		local function livingBeacons()
			local count = 0
			for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM)) do
				if isBeacon(game.created[unitID]) and not game.units[unitID].isDead then
					count = count + 1
				end
			end
			return count
		end

		it("are not counted as beacons", function()
			startWithBosses(UNITS, 3)
			for i = 1, 3 do
				local beacon = game:createUnit("scavbeacon_t1_scav", 2100 + i * 300, 3400, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(beacon, 2100 + i * 300, 100, 3400)
				if i == 3 then
					game:destroyUnit(beacon, game.commanderID)
				end
			end
			assert.equal(livingBeacons(), game.rulesParams.scav_hiveCount)
			local boss = next(Json.decode(game.rulesParams.pveBossInfo).statuses)
			game:destroyUnit(tonumber(boss), game.commanderID)
			assert.equal(livingBeacons(), game.rulesParams.scav_hiveCount)
			assert.equal(1, game.rulesParams.BossFightStarted)
		end)

		it("never have an anger above 100", function()
			game.env.SpawnBoss = function() end -- no place for one, so the anger goes on
			local highest = 0
			while game.frame < BOSS_LIMIT do
				game:runTo(game.frame + 30)
				highest = math.max(highest, game.rulesParams.scavBossAnger)
			end
			assert.equal(100, highest)
		end)

		it("take and deal damage by their health", function()
			startWithBosses(UNITS, 1)
			local config = PveSpawner.loadConfig("scav", UNITS, OPTIONS)
			local bossID = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[config.bossName].id)[1]
			local boss = game.units[bossID]
			local target = game:createUnit("armfus", 600, 600, PveSpawner.PLAYER_TEAM)
			for _, case in ipairs({
				{ health = 1, taken = 2, dealt = 0.25 },
				{ health = 0.4, taken = 1, dealt = 0.5 },
				{ health = 0.2, taken = 0.75, dealt = 0.75 },
				{ health = 0.08, taken = 0.5, dealt = 1 },
				{ health = 0.03, taken = 0.25, dealt = 2 },
			}) do
				boss.health = boss.def.health * case.health
				game:runTo(game.frame + 30)
				assert.near(case.taken / config.healthMod, hit(bossID, game.commanderID, 1), 1e-3)
				assert.near(case.dealt * config.damageMod, (hit(target, bossID, 1)), 1e-3)
			end
		end)

		it("resist what hit them before", function()
			startWithBosses(UNITS, 1)
			local config = PveSpawner.loadConfig("scav", UNITS, OPTIONS)
			local bossID = game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[config.bossName].id)[1]
			local boss = game.units[bossID]
			boss.health = boss.def.health
			game:runTo(game.frame + 30)
			local damage = boss.def.health * 0.01
			local unresisted = 2 / config.healthMod -- at full health
			local perHit = 5 * config.bossResistanceMult * unresisted * 0.01
			assert.is_true(perHit > 0.02 and perHit < 0.5)
			assert.near(1 - perHit, hit(bossID, game.commanderID, damage) / damage / unresisted, 1e-3)
			-- the first hit counts once whole and once less what was resisted
			local resistance = perHit * (2 - perHit)
			assert.near(1 - resistance, hit(bossID, game.commanderID, damage) / damage / unresisted, 1e-3)
		end)

		it("take the damage their resistance leaves over", function()
			startWithBosses(UNITS, 1)
			local info = Json.decode(game.rulesParams.pveBossInfo)
			local boss, status = next(info.statuses)
			boss = tonumber(boss)
			local function shareOf(damage)
				local left = hit(boss, game.commanderID, damage) / damage
				game:runTo(game.frame + 30)
				info = Json.decode(game.rulesParams.pveBossInfo)
				return left, info.resistances[tostring(UNITS.byName.armcom.id)].percent
			end
			local left, resistance = shareOf(1)
			assert.is_true(resistance < 0.01)
			local unresisted = left / (1 - resistance)
			local highest = 0
			for _ = 1, 100 do
				left, resistance = shareOf(status.maxHealth * 0.01)
				assert.near(unresisted * (1 - resistance), left, 1e-3)
				highest = math.max(highest, resistance)
			end
			assert.near(0.95, highest, 1e-5)
		end)

		describe("that are hit", function()
			local jumps, params, isFree, boss, unit, attacker

			before_each(function()
				jumps, params, isFree = {}, {}, true
				startWithBosses(UNITS, 1, {
					SetUnitPosition = function(unitID, x, z)
						jumps[#jumps + 1] = { unitID, x, z }
					end,
					GetUnitsInRectangle = function() -- at the place it jumps to
						return isFree and {} or { 1 }
					end,
					GetUnitRulesParam = function(_, name)
						return params[name]
					end,
				})
				boss = tonumber((next(Json.decode(game.rulesParams.pveBossInfo).statuses)))
				unit = game.units[boss]
				unit.x, unit.z, unit.health = 2000, 2000, unit.def.health * 0.5
				attacker = game:createUnit("armfus", 1500, 2000, PveSpawner.PLAYER_TEAM)
			end)

			-- One chance in 1000 per hit. No time passes, so it reacts once at most.
			local function hitOften()
				game.orders = {}
				for _ = 1, 20000 do
					local attackerDefID = UNITS.byName.armfus.id
					game.gadget:UnitDamaged(boss, unit.def.id, unit.team, 1, false, 1, 1, attacker, attackerDefID, 0)
				end
			end

			it("run away from their attacker when they are hurt", function()
				unit.health = unit.def.health * 0.9
				hitOften()
				assert.same({}, jumps)

				unit.health = unit.def.health * 0.5
				game:runTo(game.frame + 90)
				hitOften()
				assert.equal(1, #jumps)
				assert.equal(boss, jumps[1][1])
				assert.is_true(jumps[1][2] >= 2000 + 750 * 0.75 - 1 and jumps[1][2] <= 2000 + 750 * 1.25 + 1)
				assert.near(2000, jumps[1][3], 1)

				game:runTo(game.frame + 90) -- the next jump is possible ten seconds after the first
				hitOften()
				assert.equal(1, #jumps)
				assert.equal(1, #game.orders)
				assert.equal(game.env.CMD.MOVE, game.orders[1].cmdID)

				game:runTo(game.frame + 240)
				hitOften()
				assert.equal(2, #jumps)
			end)

			it("walk away when there is something where they would jump to", function()
				isFree = false
				hitOften()
				assert.same({}, jumps)
				assert.equal(1, #game.orders)
				assert.equal(game.env.CMD.MOVE, game.orders[1].cmdID)
			end)

			it("stay at their meal, from its announcement on", function()
				for _, eating in ipairs({
					{ scavboss_feed_state = 1 },
					{ scavboss_feed_state = 2, scavboss_eating = 1 },
					{ scavboss_feed_state = 0, scavboss_eating = 1 }, -- on the way to it
				}) do
					params = eating
					hitOften()
					assert.same({}, jumps)
					assert.same({}, game.orders)
					game:runTo(game.frame + 90)
				end
				params = { scavboss_feed_state = 0, scavboss_eating = 0 }
				hitOften()
				assert.equal(1, #jumps)
			end)
		end)

		it("do not stop the spawner when one is gone without having died", function()
			startWithBosses(UNITS, 2)
			local statuses = Json.decode(game.rulesParams.pveBossInfo).statuses
			local gone, left = next(statuses), nil
			left = next(statuses, gone)
			game.units[tonumber(gone)] = nil
			game:runTo(game.frame + 60)
			statuses = Json.decode(game.rulesParams.pveBossInfo).statuses
			assert.is_true(statuses[gone].isDead)
			assert.is_nil(statuses[left].isDead)
			assert.is_true(game.rulesParams.scavBossHealth > 0)
		end)

		local function withStaggeringBoss(added)
			local bossName = PveSpawner.loadConfig("scav", UNITS, OPTIONS).bossName
			local units = PveSpawner.withUnits(UNITS, added)
			local boss = units.byName[bossName]
			local params = {}
			for key, value in pairs(boss.customParams) do
				params[key] = key ~= "ownstagger" and value or nil -- the boss of today staggers by its own script
			end
			units.byName[bossName] = setmetatable({ customParams = params }, { __index = boss })
			units.byID[boss.id] = units.byName[bossName]
			return units, boss
		end

		it("are staggered faster by units with a multiplier, and slower when there are more bosses", function()
			local units = withStaggeringBoss({
				hitter = { health = 100, customparams = { techlevel = 1 } },
				staggerer = { health = 100, customparams = { techlevel = 1, bossStaggerMultiplier = 3 } },
			})
			local damage = PveSpawner.loadConfig("scav", UNITS, OPTIONS).bossStagger.health * 0.1
			local function lost(name, bosses)
				startWithBosses(units, bosses)
				local before = game.rulesParams.scavBossStaggerPercentage
				local bossID = tonumber((next(Json.decode(game.rulesParams.pveBossInfo).statuses)))
				hit(bossID, game:createUnit(name, 600, 600, PveSpawner.PLAYER_TEAM), damage)
				game:runTo(game.frame + 30)
				return before - game.rulesParams.scavBossStaggerPercentage
			end
			local one = lost("hitter", 1)
			assert.is_true(one > 5)
			assert.near(one * 3, lost("staggerer", 1), 3) -- whole percents
			assert.near(one * 3 / 2, lost("staggerer", 4), 2)
		end)

		it("lose less stagger to units they resist, and take more damage while they are staggered", function()
			startWithBosses(withStaggeringBoss({}), 1)
			local staggerHealth = PveSpawner.loadConfig("scav", UNITS, OPTIONS).bossStagger.health
			local attackerDefID = tostring(UNITS.byName.armcom.id)
			local boss, status = next(Json.decode(game.rulesParams.pveBossInfo).statuses)
			-- Returns the damage it takes, its resistance to that hit and the stagger it loses, in percent.
			local function hitFor(damage)
				local before = game.rulesParams.scavBossStaggerPercentage
				local taken = hit(tonumber(boss), game.commanderID, damage)
				game:runTo(game.frame + 30)
				local info = Json.decode(game.rulesParams.pveBossInfo)
				local lost = before - game.rulesParams.scavBossStaggerPercentage
				return taken, info.resistances[attackerDefID].percent, lost
			end
			local taken, resistance = hitFor(1)
			local unresisted = taken / (1 - resistance)
			local function hitWithout(share) -- a share of its stagger health, before any resistance
				return hitFor(staggerHealth * share / unresisted)
			end

			local lost
			repeat
				taken, resistance = hitWithout(0.03)
			until resistance > 0.65
			taken, resistance, lost = hitWithout(0.3)
			assert.is_true(resistance < 0.8)
			assert.near(30 * 2 * (1 - resistance), lost, 1.01) -- whole percents
			assert.is_false(game.rulesParams.scavBossStaggerActive)

			repeat
				taken, resistance = hitWithout(0.03)
			until resistance > 0.9
			assert.is_false(game.rulesParams.scavBossStaggerActive)
			taken, resistance, lost = hitWithout(0.4)
			assert.near(40 * 0.25, lost, 1.01)

			hitWithout(4)
			assert.is_true(game.rulesParams.scavBossStaggerActive)
			local damage = status.maxHealth * 0.01
			taken, resistance = hitFor(damage)
			assert.near(unresisted * (1 - resistance / 2), taken / damage, 1e-3)
		end)

		it("share a limited number of lightning bolts when they are staggered", function()
			local units, boss = withStaggeringBoss({})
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

		it("are replaced in the next frame when those before them in the queue are gone", function()
			for i = 1, 20 do
				game:destroyUnit(game:createUnit("armpw", 200 + i * 32, 3000, SCAVS))
			end
			game:createUnit("corak", 3200, 3200, SCAVS)
			local before = #game.created
			game:runTo(game.frame + 1)
			assert.equal(1, #createdSince(before))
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

		it("follow one override when they are created and another when they are captured", function()
			local units = PveSpawner.withUnits(UNITS, {
				mex = {
					health = 100,
					customparams = {
						techlevel = 1,
						scav_swap_override_created = "delete",
						scav_swap_override_captured = "armmex_scav",
					},
				},
			})
			game = PveSpawner.newGame("scav", units, OPTIONS)
			game:runTo(1)
			game:createUnit("mex", 3000, 3000, SCAVS)
			local captured = game:createUnit("mex", 3200, 3200, PLAYER)
			game:transferUnit(captured, SCAVS)
			local before = #game.created
			game:runTo(game.frame + 2)
			local replacements = createdSince(before)
			assert.equal(1, #replacements)
			assert.same({ "armmex_scav", 3200 }, { replacements[1].name, replacements[1].x })
		end)

		it("are replaced a few per frame, but within 27 frames", function()
			for _, case in ipairs({
				{ units = 30, perFrame = 3, frames = 10 },
				{ units = 120, perFrame = 5, frames = 27 },
			}) do
				for i = 1, case.units do
					game:createUnit("armpw", 200 + i * 32, 3000, SCAVS)
				end
				local before, start = #game.created, game.frame
				game:runTo(start + 30)
				local perFrame = {}
				for _, unit in ipairs(createdSince(before)) do
					perFrame[unit.frame] = (perFrame[unit.frame] or 0) + 1
					assert.is_true(perFrame[unit.frame] <= case.perFrame)
					assert.is_true(unit.frame - start <= case.frames)
				end
				assert.equal(case.units, #createdSince(before))
			end
		end)

		it("are left as they are once the game is over, and queued units are not created", function()
			local unitID = game:createUnit("armpw", 3000, 3000, SCAVS)
			local beacon = game:createUnit("scavbeacon_t1_scav", 3000, 3400, SCAVS)
			game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 5)
			game:callin("GameOver")
			local before = #game.created
			game:runTo(game.frame + 30)
			assert.equal(before, #game.created)
			assert.is_nil(game.units[unitID].isDead)
		end)

		local function isCapturable(unitID)
			local found = false
			for remainder = 0, 3 do
				if game.env.capturableUnits[remainder][unitID] then
					assert.equal(unitID % 4, remainder)
					found = true
				end
			end
			return found
		end

		it("can be captured while they live and belong to others", function()
			for i = 1, 4 do
				game:callin("UnitCreated", 5000 + i, UNITS.byName.armsolar.id, PLAYER) -- not finished yet
				assert.is_true(isCapturable(5000 + i))
				game:callin("UnitDestroyed", 5000 + i, UNITS.byName.armsolar.id, PLAYER)

				local unitID = game:createUnit("armpw_scav", 3000, 3000, PLAYER)
				assert.is_true(isCapturable(unitID))
				game:transferUnit(unitID, SCAVS)
				assert.is_false(isCapturable(unitID))
				game:transferUnit(unitID, PLAYER)
				assert.is_true(isCapturable(unitID))
				game:destroyUnit(unitID)
				assert.is_false(isCapturable(unitID))
			end
			assert.is_false(isCapturable(game:createUnit("armpw_scav", 3000, 3000, SCAVS)))
		end)

		it("are given to the scavengers at the end of the capture, and replaced", function()
			for _, refused in ipairs({ false, true }) do
				local level = 0.9
				local steps = {}
				local engine = {
					GetUnitHealth = function(unitID)
						local unit = game.units[tonumber(unitID)]
						if unit then
							return unit.health, unit.def.health, 0, unit.def.name == "armsolar" and level or 0, 1
						end
					end,
					SetUnitHealth = function(unitID, health)
						if type(health) == "table" and health.capture and game.units[unitID].def.name == "armsolar" then
							steps[#steps + 1] = health.capture - level
							level = health.capture
						end
					end,
				}
				if refused then
					engine.TransferUnit = function() end
				end
				game = PveSpawner.newGame("scav", UNITS, OPTIONS, engine)
				game.env.GG.IsPosInRaptorScum = function()
					return 1
				end
				game:runTo(1)
				local unitID = game:createUnit("armsolar", 600, 600, PLAYER)
				local health = game.units[unitID].def.health
				-- the speed at the lowest anger, see captureProgressBase
				local step = math.min(0.05, 0.016667 * (3 / math.ceil(math.sqrt(math.sqrt(health)))) * 0.1)
				game:runTo(1 + 28)
				assert.equal(1, #steps)
				assert.near(step, steps[1], 1e-5)

				level = 0.9899
				local before = #game.created
				game:runTo(game.frame + 28 + 27)
				local replacements = createdSince(before)
				if refused then
					assert.same({}, replacements)
					assert.equal(PLAYER, game.units[unitID].team)
					assert.is_true(isCapturable(unitID))
				else
					assert.equal(1, #replacements)
					assert.same({ "armsolar_scav", SCAVS }, { replacements[1].name, replacements[1].team })
					assert.is_nil(game.units[unitID])
				end
			end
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
		local beacon, before, squads, settings

		before_each(function()
			game:runTo(GRACE_END)
			beacon = game:unitsOf(PveSpawner.PVE_TEAM)[1]
			before = #game.created

			squads = {}
			settings = {}
			local createSquad = game.env.createSquad
			game.env.createSquad = function(squad)
				squads[#squads + 1] = { unpack(squad.units) }
				settings[#settings + 1] = {
					role = squad.role,
					life = squad.life,
					regroupenabled = squad.regroupenabled,
					burrow = squad.burrow,
				}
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

		it("orders every unit of a squad to its target as soon as it is whole, once", function()
			local target = { x = 600, y = 100, z = 700 }
			game.env.getRandomEnemyPos = function()
				return target, game.commanderID
			end
			local ordersBefore = {} -- a unit that idles before its squad is whole can have orders of its own
			local createSquad = game.env.createSquad
			game.env.createSquad = function(squad)
				ordersBefore[#ordersBefore + 1] = #game.orders
				return createSquad(squad)
			end
			game:runTo(GRACE_END + 60)
			assert.equal(2, #squads)
			for i, squad in ipairs(squads) do
				local ordered = {}
				for _, unitID in ipairs(squad) do
					ordered[unitID] = 0
				end
				-- the next squad shows that one is whole, the end of the queue that the last one is
				local complete = game.created[squad[#squad]].frame + (i < #squads and 1 or 0)
				for j = ordersBefore[i] + 1, #game.orders do
					local order = game.orders[j]
					if ordered[order.unitID] then
						ordered[order.unitID] = ordered[order.unitID] + 1
						assert.is_true(order.frame <= complete)
						assert.near(target.x, order.params[1], 256)
						assert.near(target.z, order.params[3], 256)
					end
				end
				for _, count in pairs(ordered) do
					assert.equal(1, count)
				end
			end
		end)

		it("starts every squad with the default settings", function()
			local other = game:createUnit("scavbeacon_t1_scav", 3000, 3000, PveSpawner.PVE_TEAM)
			game.env.SpawnRandomOffWaveSquad(other, "armrectr_scav", 1)
			game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 1)
			game.env.SpawnRandomOffWaveSquad(other, "armpw_scav", 1) -- of the last squad regrouping is random
			game:runTo(GRACE_END + 60)
			assert.equal(5, #settings)
			assert.same({ role = "healer", life = 20, regroupenabled = false, burrow = other }, settings[3])
			assert.same({ role = false, life = 10, regroupenabled = true, burrow = beacon }, settings[4])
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

		it("leaves units that died in the frame their squad was whole out of it", function()
			local first = runUntilCreated("armrock_scav")
			game:destroyUnit(first) -- a valid unit ID until the next frame is over
			for _ = 1, 20 do
				game.env.SpawnScavs()
			end
			local living = created("armrock_scav")
			table.remove(living, 1)
			assert.same(living, squads[#squads])
		end)

		it("leaves units that were given away before their squad was whole out of it", function()
			local first = runUntilCreated("armrock_scav")
			game:transferUnit(first, PveSpawner.PLAYER_TEAM)
			game:runTo(GRACE_END + 60)
			local others = created("armrock_scav")
			table.remove(others, 1)
			assert.same(others, squads[#squads])
		end)

		it("drops the units of a beacon that died", function()
			runUntilCreated("armpw_scav")
			game:destroyUnit(beacon)
			local count = #created("armpw_scav")
			game:runTo(GRACE_END + 60)
			assert.equal(count, #created("armpw_scav"))
			assert.equal(0, #created("armrock_scav"))
		end)

		it("loses no time to the units of a beacon that died", function()
			local other = game:createUnit("scavbeacon_t1_scav", 3000, 3000, PveSpawner.PVE_TEAM)
			game.env.SpawnRandomOffWaveSquad(other, "corak_scav", 1)
			game:destroyUnit(beacon)
			game:runTo(game.frame + 1)
			assert.equal(1, #created("corak_scav"))
		end)

		it("is emptied by the first boss", function()
			game.env.SpawnRandomOffWaveSquad(beacon, "corllt_scav", 5) -- in no squad
			game.env.updateSpawnBoss()
			assert.equal(1, game.rulesParams.BossFightStarted)
			game:runTo(GRACE_END + 60)
			assert.is_true(#game.created > before + 1)
			assert.same({}, created("corllt_scav"))
		end)

		it("keeps the escort of the first boss when the next boss comes", function()
			local options = { scav_boss_count = 3 }
			for name, value in pairs(OPTIONS) do
				options[name] = value
			end
			game = PveSpawner.newGame("scav", UNITS, options)
			game:runTo(GRACE_END)
			local escort = 0
			local spawnSquad = game.env.SpawnRandomOffWaveSquad
			game.env.SpawnRandomOffWaveSquad = function(burrowID)
				escort = escort + spawnSquad(burrowID, "corllt_scav", 20) -- in no squad, so only the escort has them
			end
			before = #game.created
			for _ = 1, 3 do
				game.env.updateSpawnBoss()
			end
			assert.is_true(escort > 0)
			game:runTo(GRACE_END + 300)
			assert.equal(escort, #created("corllt_scav"))
		end)

		it("creates nothing after the last boss died", function()
			game.env.updateSpawnBoss()
			assert.equal(1, game.rulesParams.BossFightStarted)
			game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 20)
			local bossName = PveSpawner.loadConfig("scav", UNITS, OPTIONS).bossName
			game:destroyUnit(game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[bossName].id)[1], game.commanderID)
			assert.equal(0, game.rulesParams.BossFightStarted)
			local count = #game.created
			game:runTo(GRACE_END + 60)
			assert.equal(count, #game.created)
		end)

		it("takes more units per frame when more than 400 wait", function()
			game:runTo(GRACE_END + 60)
			local count, start = #game.created, game.frame
			game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 1200)
			game:runTo(start + 200)
			local perFrame = {}
			for unitID = count + 1, #game.created do
				local unit = game.created[unitID]
				if unit.name == "armpw_scav" then
					perFrame[unit.frame] = (perFrame[unit.frame] or 0) + 1
					assert.is_true(perFrame[unit.frame] <= 6)
				end
			end
			local units = #created("armpw_scav")
			assert.is_true(units > 200 * 2)
			game:runTo(start + 230)
			assert.equal(units, #created("armpw_scav"))
		end)
	end)

	describe("waves", function()
		local full

		local function startWithBeacons(count, options)
			for name, value in pairs(OPTIONS) do
				options[name] = value
			end
			full = false
			game = PveSpawner.newGame("scav", UNITS, options, {
				GetTeamUnitCount = function()
					return full and 1600 or 0 -- 80% of Game.maxUnits
				end,
			})
			game:runTo(GRACE_END) -- the first wave comes five seconds later
			for i = 1, count do
				local beacon = game:createUnit("scavbeacon_t1_scav", 2100 + i * 16, 3000, PveSpawner.PVE_TEAM)
				game.env.SetupBurrow(beacon, 2100 + i * 16, 100, 3000)
			end
		end

		-- Returns the units, frames and most units per frame of one wave.
		local function runWave(frames)
			local before, start = #game.created, game.frame
			local size = game.env.Wave()
			game:runTo(start + frames)
			local units, last, most, perFrame = 0, start, 0, {}
			for unitID = before + 1, #game.created do
				local unit = game.created[unitID]
				if not isBeacon(unit) then
					units, last = units + 1, unit.frame
					perFrame[last] = (perFrame[last] or 0) + 1
					most = math.max(most, perFrame[last])
				end
			end
			assert.equal(size, units)
			return units, last - start, most
		end

		it("create two units per frame", function()
			startWithBeacons(100, {})
			local units, _, most = runWave(149)
			assert.is_true(units > 40)
			assert.equal(2, most)
		end)

		it("are created in a third of the time until the next one", function()
			startWithBeacons(100, { scav_spawntimemult = 5 }) -- 24 seconds, a tenth of that before anger rises
			local units, frames = runWave(149)
			assert.is_true(units > 24 * 2)
			assert.is_true(frames <= 24)
		end)

		it("of more than 400 units are created in 200 frames, however long the time until the next one", function()
			startWithBeacons(1, {})
			local wave = game.env.Wave
			game.env.Wave = function() end
			game.env.SpawnBoss = function() end
			while game.rulesParams.scavTechAnger < 20 do -- from here on the waves are a minute or more apart
				game:runTo(game.frame + 30)
			end
			wave()
			local before = #game.created
			local beacon = game:createUnit("scavbeacon_t1_scav", 3000, 3400, PveSpawner.PVE_TEAM)
			local queued = game.env.SpawnRandomOffWaveSquad(beacon, "corllt_scav", 1200)
			assert.is_true(queued > 400)
			game:runTo(game.frame + 200)
			local units = 0
			for unitID = before + 1, #game.created do
				units = units + (game.created[unitID].name == "corllt_scav" and 1 or 0)
			end
			assert.is_true(units >= queued)
		end)

		it("wait at the unit cap, and for the units of the wave before", function()
			startWithBeacons(0, {})
			local waves = 0
			local wave = game.env.Wave
			game.env.Wave = function()
				waves = waves + 1
				return wave()
			end
			full = true
			game.env.SpawnRandomOffWaveSquad(game:unitsOf(PveSpawner.PVE_TEAM)[1], "armpw_scav", 20)
			local before = #game.created
			game:runTo(GRACE_END + 900)
			assert.equal(before, #game.created)
			assert.equal(0, waves)
			full = false
			game:runTo(game.frame + 60)
			assert.is_true(#game.created > before)
			assert.is_true(waves > 0)
		end)
	end)

	describe("the squads for a beacon", function()
		local ISLAND = 3000 -- dry ground only for 16 elmos around it
		local config, percents, beacon, wave, units

		before_each(function()
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetGroundHeight = function(x)
					return math.abs(x - ISLAND) < 16 and 100 or -50
				end,
			})
			local env = game.env
			local random = env.math.random
			env.math.random = function(...)
				if not percents then
					return random(...)
				end
				local low, high = ...
				return low == 1 and high == 100 and table.remove(percents, 1) or low or 0
			end
			percents = nil

			-- Each pool has a unit of its own, after a super squad with another one.
			local names, taken = {}, 0
			for _, def in ipairs(UNITS.byID) do
				if def.name:find("_scav$") and def.canMove and def.speed > 0 and not def.canFly then
					names[#names + 1] = def.name
				end
			end
			units = {}
			loadWith(function(loaded)
				config = loaded
				config.bossTime = 10 -- anger 100 after 220 seconds
				config.spawnChance = 1
				config.minScavs, config.maxScavs = 1, 1
				config.waveTypes = {
					{
						name = "ownWave",
						minAnger = 1000, -- never, but for the tests that lower it
						firstCooldown = 7,
						cooldown = 2,
						waveSpecialPercentage = 100,
						waveAirPercentage = 100,
					},
				}
				config.waveRules = {
					baseCooldown = 0,
					defaultWave = {
						waveSpecialPercentage = 50,
						waveAirPercentage = 50,
						waveSizeMultiplier = 1,
						waveTimeMultiplier = 1,
					},
				}
				for name in pairs(config.squadSpawnOptionsTable) do
					if name:find("ommanders$") then
						config.squadSpawnOptionsTable[name] = {}
					else
						local regular, early = names[taken + 1], names[taken + 2]
						taken = taken + 2
						units[name], units["early " .. name] = regular, early
						config.squadSpawnOptionsTable[name] = {
							{ units = { { unit = early, count = 1 } }, minAnger = 110, maxAnger = 1000 },
							{ units = { { unit = regular, count = 1 } }, minAnger = 0, maxAnger = 1000 },
						}
					end
				end
			end)
			assert.equal(20, taken)
			wave = env.Wave
			env.Wave = function() end
			env.SpawnBoss = function() end
			env.SpawnBurrow = function() end
			env.SpawnMinions = function() end
			while game.rulesParams.scavTechAnger < 100 do
				game:runTo(game.frame + 30)
			end
			beacon = game:createUnit("scavbeacon_t1_scav", ISLAND, 3000, PveSpawner.PVE_TEAM)
			env.SetupBurrow(beacon, ISLAND, 100, 3000)
		end)

		-- Both of a wave and outside of one, with these rolls for air and for special squads.
		local function assertSquad(expected, x, air, special)
			local surface = x == ISLAND and "Land" or "Sea"
			game.units[beacon].x = x
			for _, send in ipairs({ wave, game.env.SpawnRandomOffWaveSquad }) do
				local before = #game.created
				percents = { air, special }
				send(beacon)
				assert.equal(0, #percents)
				percents = nil
				game:runTo(game.frame + 5)
				local created = {}
				for unitID = before + 1, #game.created do
					created[#created + 1] = game.created[unitID].name
				end
				assert.same({ units[expected .. surface], units["healer" .. surface] }, created)
			end
		end

		it("are for the ground its middle is on now, and for air and special squads by chance", function()
			for _, x in ipairs({ ISLAND, 1000, ISLAND }) do
				assertSquad("basicAir", x, 50, 51)
				assertSquad("specialAir", x, 50, 50)
				assertSquad("basic", x, 51, 51)
				assertSquad("special", x, 51, 50)
			end
		end)

		-- The units of one wave, with rolls of 50 for air and special squads.
		local function unitsOfWave()
			local before = #game.created
			percents = { 50, 50 }
			wave()
			percents = nil
			game:runTo(game.frame + 5)
			local created = {}
			for unitID = before + 1, #game.created do
				created[#created + 1] = game.created[unitID].name
			end
			return created
		end

		it("are of a wave type of the config after its cooldowns, above its anger", function()
			local ownWave, defaultWave = config.waveTypes[1], config.waveRules.defaultWave
			defaultWave.waveSpecialPercentage, defaultWave.waveAirPercentage = 0, 0
			local basic = { units.basicLand, units.healerLand }
			ownWave.minAnger = 80
			-- the anger of the wave before counts, about 85 at tech anger 100, and 0 before the first wave
			for number = 1, 12 do
				local isOwn = number == 7 or number == 9 or number == 11
				assert.same(isOwn and { units.specialAirLand, units.healerLand } or basic, unitsOfWave(), number)
			end
			ownWave.minAnger = 95
			for _ = 1, 3 do
				assert.same(basic, unitsOfWave())
			end
		end)

		it("are those of an early wave below a tech anger", function()
			local defaultWave = config.waveRules.defaultWave
			defaultWave.waveSpecialPercentage, defaultWave.waveAirPercentage = 0, 0
			local early = { multiplierPerAnger = 1, waveSpecialPercentage = 100, waveAirPercentage = 100 }
			config.waveRules.earlyWave = early
			for belowAnger, kind in pairs({ [95] = "basicLand", [105] = "specialAirLand" }) do
				early.belowAnger = belowAnger -- the wave before had an anger of about 85
				unitsOfWave()
				assert.same({ units[kind], units.healerLand }, unitsOfWave(), belowAnger)
			end
		end)

		it("are super squads once in 100 times, but not their healers", function()
			assertSquad("early specialAir", ISLAND, 50, 1)
			assertSquad("early special", 1000, 51, 1)
			assertSquad("special", 1000, 51, 2)
			config.waveRules.defaultWave.waveSpecialPercentage = 0
			assertSquad("early basicAir", 1000, 50, 1)
			assertSquad("early basic", ISLAND, 51, 1)
			assertSquad("basic", ISLAND, 51, 2)
		end)

		it("are not aircraft before the anger for them", function()
			config.airStartAnger = 90 -- against 100, less what the balance of power takes away
			assertSquad("basic", ISLAND, 1, 51)
			config.airStartAnger = 80
			assertSquad("basicAir", ISLAND, 1, 51)
		end)

		it("are one squad each, also when they have several kinds of units", function()
			table.insert(config.squadSpawnOptionsTable.basicLand[2].units, { unit = "armpw_scav", count = 2 })
			local sizes = {}
			local createSquad = game.env.createSquad
			game.env.createSquad = function(squad)
				sizes[#sizes + 1] = #squad.units
				return createSquad(squad)
			end
			percents = { 51, 51 }
			wave()
			percents = nil
			game:runTo(game.frame + 10)
			assert.same({ 3, 1 }, sizes) -- the second one are the healers
		end)

		it("have the first unit of each kind for sure, and the others by spawnChance", function()
			config.spawnChance = 0
			assert.equal(1, game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 20))
			config.spawnChance = 0.25
			assert.near(500, game.env.SpawnRandomOffWaveSquad(beacon, "armpw_scav", 2000), 100)
		end)

		it("have healers once per wave", function()
			config.waveRules.defaultWave.waveSizeMultiplier = 20
			local before = #game.created
			local size = wave()
			assert.is_true(size > 10)
			game:runTo(game.frame + 60)
			local healers = 0
			for unitID = before + 1, #game.created do
				healers = healers + (game.created[unitID].name == units.healerLand and 1 or 0)
			end
			assert.equal(1, healers)
		end)

		it("have healers as often as the config says, or by spawnChance", function()
			config.spawnChance = 0.5 -- so that the beacon sends its squad on the first pass in half of the waves
			for healerChance, share in pairs({ [0] = 0, [1] = 0.5, [false] = 0.25 }) do
				config.waveRules.healerChance = healerChance or nil
				local before = #game.created
				for _ = 1, 400 do
					wave()
				end
				game:runTo(game.frame + 700)
				local healers = 0
				for unitID = before + 1, #game.created do
					healers = healers + (game.created[unitID].name == units.healerLand and 1 or 0)
				end
				assert.near(share, healers / 400, share == 0 and 0 or 0.12)
			end
		end)
	end)

	describe("player teams that are lost", function()
		local TURRET = "corllt_scav"
		local OTHER_TEAM = 19
		local MAX_BEACONS = 10
		local config, waveSizes, beacons

		local function load(adjust)
			waveSizes, beacons = {}, {}
			loadWith(function(loaded)
				config = loaded
				config.maxBurrows = MAX_BEACONS
				adjust(config)
			end, function(formulas)
				local waveSize = formulas.waveSize
				formulas.waveSize = function(least, most, ...)
					waveSizes = { least = least, most = most }
					return waveSize(least, most, ...)
				end
			end)
		end

		-- 17 player teams; `share` replaces the settings for lost teams. Returns a function that loads it again.
		local function start(share, adjust)
			local teams = { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, 2 }
			for teamID = 3, 18 do
				teams[#teams + 1] = teamID
			end
			game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
				GetTeamList = function(allyTeamID)
					return allyTeamID and { allyTeamID } or teams
				end,
			})
			local function reload()
				load(function()
					config.teamDeathScaling = share or config.teamDeathScaling
					if adjust then
						adjust(config)
					end
				end)
			end
			reload()
			return reload
		end

		local function loseAllButOne()
			for teamID = 3, 18 do
				game.env.Spring.KillTeam(teamID)
			end
		end

		-- Adds a beacon per second for as long as the spawner asks for more. No waves and bosses come from then on.
		local function countBeacons()
			local env = game.env
			env.Wave = function() end
			env.SpawnBoss = function() end
			env.SpawnBurrow = function()
				-- not a unit called a beacon, whose death would add turrets
				local beacon = game:createUnit("armllt_scav", 3000, #beacons * 100, PveSpawner.PVE_TEAM)
				env.SetupBurrow(beacon, 3000, 100, #beacons * 100)
				beacons[#beacons + 1] = beacon
				return true
			end
			config.burrowSpawnRate = 0
			for _, beacon in ipairs(beacons) do
				game:destroyUnit(beacon)
			end
			beacons = {}
			local count
			repeat
				count = #beacons
				game:runTo(game.frame + 60)
			until #beacons == count
			return count
		end

		-- The waves and beacons that the difficulty of these games asks for against this many player teams.
		local function assertLimitsAgainst(teamCount)
			local expected = PveSpawner.loadConfig("scav", UNITS, OPTIONS)
			local perTeam = expected.scavPerPlayerMultiplier
			assert.equal(math.ceil(MAX_BEACONS * (1 - perTeam + perTeam * math.min(teamCount, 8))), countBeacons())
			local factor = 1 - perTeam + perTeam * teamCount
			assert.near(expected.maxScavs * factor, waveSizes.most, expected.maxScavs * factor * 1e-5)
			assert.near(expected.minScavs * factor, waveSizes.least, expected.minScavs * factor * 1e-5)
		end

		-- 8 turrets of a kind may stand against one player team, 22 against eight or more.
		local function limitTurrets()
			config.spawnChance = 1
			config.turretSpawnRate = 1e6
			config.scavPerPlayerMultiplier = 0.25
			config.scavTurrets = {
				[TURRET] = {
					minBossAnger = -100, -- half of the way to its limit at anger 0
					maxBossAnger = 1000,
					spawnedPerWave = 50,
					maxExisting = 16,
					surfaceType = "land",
				},
			}
		end

		local function countTurrets()
			local env = game.env
			for _, unitID in ipairs(game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[TURRET].id)) do
				game:destroyUnit(unitID)
			end
			env.GG.IsPosInRaptorScum = function()
				return 1
			end
			env.Wave = function() end
			env.SpawnMinions = function() end
			game:runTo(math.max(game.frame, GRACE_END) + 10)
			env.spawnCreepStructuresWave()
			game:runTo(game.frame + 60)
			return #game:unitsOf(PveSpawner.PVE_TEAM, UNITS.byName[TURRET].id)
		end

		it("leave the waves and the beacon limit as they were, but lower the turret limit", function()
			start(nil, limitTurrets)
			assertLimitsAgainst(17)
			assert.equal(23, countTurrets()) -- one more than the limit
			loseAllButOne()
			assertLimitsAgainst(17)
			assert.equal(9, countTurrets())
		end)

		it("lower the number of turrets per wave", function()
			start(nil, function()
				limitTurrets()
				config.scavTurrets[TURRET].spawnedPerWave = 4
				config.scavTurrets[TURRET].maxExisting = 1000
			end)
			assert.equal(11, countTurrets())
			loseAllButOne()
			assert.equal(4, countTurrets())
		end)

		-- Outside of waves they come until there are half as many.
		for _, case in ipairs({
			{ kind = "commanders", unit = "armcom_scav", population = "CommandersPopulation", perTeam = 1 },
			{ kind = "decoyCommanders", unit = "armdecom_scav", population = "DecoyCommandersPopulation", perTeam = 1 },
			{ kind = "commanders", unit = "armcom_scav", population = "CommandersPopulation", perTeam = 0.5 },
			{
				kind = "decoyCommanders",
				unit = "armdecom_scav",
				population = "DecoyCommandersPopulation",
				perTeam = 0.5,
			},
		}) do
			local isWave = case.perTeam == 1
			local name = case.kind .. (isWave and " in waves" or " outside of waves")
			it("lower the number of " .. name .. ", unless the config says otherwise", function()
				local function commandersAfterLoss(share)
					start(share, function()
						config.bossTime = 10 -- anger 100 after 220 seconds
						config.spawnChance = 1
						config.minScavs, config.maxScavs = 1, 1
						for _, squads in pairs(config.squadSpawnOptionsTable) do
							for _, squad in ipairs(squads) do
								squad.units = { { unit = "armpw_scav", count = 1 } }
							end
						end
						config.squadSpawnOptionsTable.commanders = {}
						config.squadSpawnOptionsTable.decoyCommanders = {}
						config.squadSpawnOptionsTable[case.kind] = {
							[case.unit] = { minAnger = 0, maxAnger = 1000, maxAlive = 1000 },
						}
					end)
					game.env.SpawnBoss = function() end
					game.env.squadManagerKillerLoop = function() end
					local wave = game.env.Wave
					game.env.Wave = function() end
					loseAllButOne()
					while game.rulesParams.scavTechAnger < 100 do
						game:runTo(game.frame + 30)
					end
					local beacon = game:createUnit("scavbeacon_t1_scav", 3000, 3400, PveSpawner.PVE_TEAM)
					for _ = 1, 60 do
						if isWave then
							wave()
						else
							config.spawnChance = -1
							wave() -- without units, but after it each commander can come again
							config.spawnChance = 1
							game.env.SpawnRandomOffWaveSquad(beacon)
						end
						game:runTo(game.frame + 60) -- until all of it is created
					end
					return game.env[case.population], game.rulesParams.scavTechAnger * 0.01
				end
				local count, anger = commandersAfterLoss({ waves = 1, limits = 0 })
				assert.near(17 * case.perTeam * anger, count, 1)
				count, anger = commandersAfterLoss()
				assert.near(case.perTeam * anger, count, 1)
			end)
		end

		it("lower the number of beacons at the end of the grace period, unless the config says otherwise", function()
			local function beaconsAtEnd(share, othersDie)
				start(share, function()
					config.gracePeriod = 60
					config.burrowSpawnRate = 1e6
				end)
				local count = 0
				game.env.SpawnBurrow = function()
					count = count + 1
					local x = 2100 + count * 50
					local beacon = game:createUnit("scavbeacon_t1_scav", x, 2000, PveSpawner.PVE_TEAM)
					game.env.SetupBurrow(beacon, x, 100, 2000)
					return true
				end
				if othersDie then
					loseAllButOne()
				end
				game:runTo(60 * 30 - 1)
				return count
			end
			assert.equal(16, beaconsAtEnd(nil, false))
			assert.equal(4, beaconsAtEnd(nil, true))
			assert.equal(16, beaconsAtEnd({ waves = 1, limits = 0 }, true))
		end)

		it("shrink the waves by the share in the config", function()
			for share, teamCount in pairs({ [0] = 17, [0.5] = 9, [0.75] = 5, [1] = 1 }) do
				start({ waves = share, limits = 1 })
				assertLimitsAgainst(17)
				loseAllButOne()
				assertLimitsAgainst(teamCount)
				game.env.Spring.KillTeam(3) -- counted once
				assertLimitsAgainst(teamCount)
			end
		end)

		it("change the size of real waves only when the config says so, early in the game and late", function()
			for _, share in ipairs({ 0, 1 }) do
				for _, anger in ipairs({ 0, 100 }) do
					start({ waves = share, limits = 1 }, function()
						config.bossTime = 10 -- anger 100 after 220 seconds
					end)
					game.env.SpawnBoss = function() end -- so that the anger goes on
					local wave = game.env.Wave
					game.env.Wave = function() end
					game:runTo(GRACE_END)
					while game.rulesParams.scavTechAnger < anger and game.frame < BOSS_LIMIT do
						game:runTo(game.frame + 30)
					end
					assert.is_true(game.rulesParams.scavTechAnger >= anger)
					game.env.Wave = wave
					local all = sizeOfWaves()
					loseAllButOne()
					game.env.Wave = function() end
					game:runTo(game.frame + 30)
					game.env.Wave = wave
					assert.equal(share == 1, sizeOfWaves() < all * 0.8, share .. " at anger " .. anger)
				end
			end
		end)

		it("count the same after the gadget is reloaded", function()
			for share, teamCount in pairs({ [0] = 17, [1] = 1 }) do
				local reload = start({ waves = share, limits = 1 }, limitTurrets)
				loseAllButOne()
				assertLimitsAgainst(teamCount)
				assert.equal(9, countTurrets())
				reload()
				assertLimitsAgainst(teamCount)
				assert.equal(9, countTurrets())
			end
		end)

		it("do not include other PvE AIs, and no team at all that is allied with the scavengers", function()
			for _, luaAI in ipairs({ "ScavengersAI", "RaptorsAI", "SimpleAI", false }) do
				for _, allyTeamID in ipairs({ PveSpawner.PVE_TEAM, OTHER_TEAM }) do
					game = PveSpawner.newGame("scav", UNITS, OPTIONS, {
						GetTeamList = function(ofAllyTeam)
							return ofAllyTeam and { ofAllyTeam }
								or { PveSpawner.PLAYER_TEAM, PveSpawner.PVE_TEAM, 2, OTHER_TEAM }
						end,
						GetTeamAllyTeamID = function(teamID)
							return teamID == OTHER_TEAM and allyTeamID or teamID
						end,
						GetTeamLuaAI = function(teamID)
							return teamID == PveSpawner.PVE_TEAM and "ScavengersAI"
								or teamID == OTHER_TEAM and luaAI
								or nil
						end,
					})
					load(function()
						config.teamDeathScaling = { waves = 1, limits = 1 }
					end)
					local isPlayer = allyTeamID == OTHER_TEAM and (luaAI == "SimpleAI" or not luaAI)
					assertLimitsAgainst(isPlayer and 2 or 1)
					game.env.Spring.KillTeam(OTHER_TEAM)
					assertLimitsAgainst(1)
				end
			end
		end)
	end)
end)

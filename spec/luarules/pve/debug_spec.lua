local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PVE_TEAM = PveSupport.PVE_TEAM
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local HIVE = "raptor_hive"

describe("pve debug commands", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local lines ---@type string[] what the caller reads
	local echoed ---@type string[] what everyone reads
	local callerID ---@type PlayerID
	local isCheating, isSpectator ---@type boolean, boolean

	local function newGame(modeName, files)
		lines, echoed, isCheating, isSpectator = {}, {}, true, false
		game = PveSupport.newGame(modeName or "raptors", {
			files = files or { "debug" },
			engine = {
				Echo = function(line)
					lines[#lines + 1] = line
					echoed[#echoed + 1] = line
				end,
				IsCheatingEnabled = function()
					return isCheating
				end,
				GetPlayerInfo = function()
					return "tester", true, isSpectator, 0, 0
				end,
				SendMessageToPlayer = function(playerID, message)
					assert.equal(callerID, playerID)
					lines[#lines + 1] = message
				end,
			},
		})
		game.env.BAR.Utilities.GetAccountID = function(playerID)
			return playerID + 1000
		end
		pve = game.pve
		pve.waveTeamCount, pve.limitTeamCount = 1, 1 -- as anger.lua counts them
		game:runTo(1) -- the start units are gone
	end

	-- as the action handler of the gadgets calls it; returns what the caller reads
	local function run(line, playerID)
		lines, echoed, callerID = {}, {}, playerID or 3
		assert.is_true(game.chatActions.pve("pve", line, string.split(line), callerID))
		return table.concat(lines, "\n")
	end

	local function assertRefused(line, playerID)
		assert.equal("[pve] needs /cheat or the devhelpers permission", run(line, playerID))
	end

	local function assertPrints(expected, line)
		local printed = run(line)
		assert.is_not_nil(printed:find(expected, 1, true), ("%q is not in\n%s"):format(expected, printed))
	end

	before_each(function()
		newGame()
	end)

	describe("run", function()
		it("only with cheats, or for a spectator who has the permission and did not play", function()
			assertPrints("boss anger", "status")
			isCheating = false
			assertRefused("status")

			isSpectator = true
			assertRefused("status")
			game.env.permissions = { devhelpers = { [1003] = true, tester = false } }
			assertPrints("boss anger", "status")
			assertRefused("status", 4)
			game.env.permissions.devhelpers = { tester = true }
			assertPrints("boss anger", "status")

			game.rulesParams.IsPlayerAccount1003 = true
			assertRefused("status")
			game.rulesParams.IsPlayerAccount1003 = nil
			isSpectator = false
			assertRefused("skip 5")
			assert.equal(0, pve.timeOffset)
		end)

		it("and answer the caller alone, unless they change the game", function()
			for _, line in ipairs({ "", "status", "queues", "squad 1", "squad unit 1", "preview 50", "skip", "wave" }) do
				assert.is_not.equal("", run(line), line)
				assert.same({}, echoed, line) -- "wave" is refused, there is no burrow
			end
			pve.burrows[1] = true
			for _, line in ipairs({ "skip 1", "wave", "boss", "burrow" }) do
				run(line)
				assert.equal(1, #echoed, line)
			end
		end)

		it("until the gadget is removed", function()
			game:callin("Shutdown")
			assert.is_nil(game.chatActions.pve)
		end)

		it("or print the usage", function()
			for _, line in ipairs({ "", "statsu", "squad" }) do
				assert.is_not.equal("", run(line), line)
			end
			assertPrints("preview <anger>", "")
			assertPrints("preview <anger>", "preview")
			assertPrints("epic", "preview 50 epicc")
			assertPrints("skip <minutes>", "skip")
			assertPrints("skip <minutes>", "skip -5")
		end)

		it("not after the game, when they would change it", function()
			for _, name in ipairs({ "Wave", "SpawnBoss", "SpawnBurrow" }) do
				pve[name] = function()
					error("called")
				end
			end
			pve.burrows[1] = true
			pve.gameOver = 5
			for _, line in ipairs({ "wave", "skip 1", "boss", "burrow" }) do
				assert.equal("[pve] the game is over", run(line), line)
			end
			assert.equal(0, pve.timeOffset)
			assertPrints("GAME OVER", "status")
		end)
	end)

	it("status: prints the state", function()
		pve.techAnger, pve.bossAnger, pve.playerAggression = 42, 17, 3.25
		pve.burrows[5], pve.burrows[6] = true, true
		pve.nSpawnedBosses, pve.bossHealthPercentage, pve.bossStagger.currentlyStaggered = 1, 73, true
		pve.bossIDs[7] = true
		game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assertPrints("tech anger 42", "status")
		assertPrints("boss anger 17, aggression 3.", "status")
		assertPrints("difficulty normal, round 1, player teams: 1 for waves", "status")
		assertPrints("burrows 2 (", "status")
		assertPrints("units 1 of 3500", "status")
		assertPrints("1 of 1 spawned, 0 killed, health 73%, staggered", "status")
	end)

	it("status: prints no boss health without a living boss", function()
		run("status")
		assert.equal("[pve] bosses: 0 of 1 spawned, 0 killed", lines[#lines])
		-- the end of the game, the last measured health stays
		pve.nSpawnedBosses, pve.nKilledBosses, pve.bossHealthPercentage, pve.gameOver = 1, 1, 11, 5
		pve.bossStagger.currentlyStaggered = true
		run("status")
		assert.equal("[pve] bosses: 1 of 1 spawned, 1 killed", lines[#lines])
	end)

	it("status: prints when the next wave can come", function()
		local config = pve.config
		config.gracePeriodInitial, config.spawnRate = 100, 300
		pve.waveParameters.waveTimeMultiplier = 0.5
		game:runTo(300)
		assertPrints("the next wave comes in 140 s at the earliest", "status")
		pve.timeOfLastWave = 100 + 10 - 300 -- as it is until the first wave
		assertPrints("the next wave comes in 95 s at the earliest", "status")
		run("skip 3")
		assertPrints("the next wave comes in 0 s at the earliest", "status")
		pve.timeOfLastWave = 180
		assertPrints("the next wave comes in 140 s at the earliest", "status")
	end)

	it("queues: prints what waits and how much is done per frame", function()
		local WorkQueue = VFS.Include("luarules/gadgets/include/work_queue.lua")
		local push = WorkQueue.push
		assert.is_nil(run("queues"):find("ofTheMode", 1, true))
		pve.mode.queues = { WorkQueue.newQueue("ofTheMode", 2, 10) }
		push(pve.mode.queues[1], 1)
		assertPrints("ofTheMode: 1 waiting, up to 2 per frame", "queues")
		for i = 1, 7 do
			push(pve.orderQueue, i)
			push(pve.deathQueue, i)
		end
		pve.deathQueue.minItems = 5
		local entry = {} --[[@as PveSpawnEntry]]
		pve.spawnQueue[1], pve.spawnQueue[2], pve.spawnQueue[3] = entry, entry, entry
		pve.spawnQueueIndex, pve.spawnPending, pve.waveSpawnsPerFrame = 2, 31, 6
		pve.searches[1] = {} --[[@as PvePositionSearch]]
		assertPrints("pveOrderQueue: 7 waiting, up to 100 per frame", "queues")
		assertPrints("pveDeathQueue: 7 waiting, up to 5 per frame", "queues")
		assertPrints("31 units in 2 squads, 6 per frame", "queues")
		assertPrints("searches: 1, 24 places", "queues")
	end)

	it("squad: prints the squad by its number or by a unit", function()
		local units = {} ---@type table<integer, UnitID>
		for i = 1, 3 do
			units[i] = game:createUnit(i == 3 and HIVE or RAPTOR, 2000, 2000, PVE_TEAM)
			pve.unitSquadTable[units[i]] = 1
		end
		game.units[units[1]].commands = 1
		pve.orderPending[units[2]] = true
		pve.unitTargetPool[1] = game.commanderID
		pve.squadsTable[1] = {
			squadUnits = units,
			squadRole = "raid",
			squadLife = 8,
			squadRegroupEnabled = true,
			squadRegrouping = false,
			target = { x = 900, y = 100, z = 2048 },
			orderRole = "raid",
			goalX = 901,
			goalY = 100,
			goalZ = 2049,
		}
		local printed = run("squad 1")
		assert.equal(printed, run("squad unit " .. units[2]))
		for _, expected in ipairs({
			"squad 1: raid, 8 waves left squadRegroupEnabled",
			"2 " .. RAPTOR,
			"1 " .. HIVE,
			"2 without an order, 1 in the order queue, 0 reacting",
			"target: unit " .. game.commanderID .. ", near 900, 2048",
			"order: raid to 901, 2049",
		}) do
			assert.is_not_nil(printed:find(expected, 1, true), expected)
		end
		assertPrints("no such squad, there are 1", "squad 2")
		assertPrints("no such squad, there are 1", "squad unit 9999")
	end)

	describe("preview", function()
		local SQUADS = {
			basic = {
				{
					units = { { unit = RAPTOR, count = 5 }, { unit = HIVE, count = 1 } },
					weight = 1,
					minAnger = 10,
					maxAnger = 50,
				},
				{ units = { { unit = RAPTOR, count = 1 } }, weight = 3, minAnger = 50, maxAnger = 60 },
				{ units = { { unit = HIVE, count = 9 } }, weight = 7, minAnger = 51, maxAnger = 60 },
			},
			healer = {},
		}

		before_each(function()
			local config = pve.config
			config.squadPools, config.spawnChance = SQUADS, 0.25
			config.minUnits, config.maxUnits, config.perPlayerMultiplier, config.spawnMultiplier = 10, 30, 0.5, 2
			pve.waveTeamCount = 3
		end)

		it("prints the squads that can come at an anger, with their odds", function()
			assertPrints("basic: 2 squads", "preview 50")
			assertPrints("25.0% 5 " .. RAPTOR .. " + 1 " .. HIVE .. " (3.0 units on average)", "preview 50")
			assertPrints("75.0% 1 " .. RAPTOR .. " (1.0 units", "preview 50")
			assertPrints("basic: 0 squads", "preview 9")
			assertPrints("healer: 0 squads", "preview 50")
		end)

		it("prints the wave size of the settings in use", function()
			-- 10 and 30 for one team are 20 and 60 for three, twice that with the multiplier
			assertPrints("a wave has 80 units, times 0.5-2", "preview 50")
			assertPrints("hugeWave: times 3", "preview 50")
			assert.is_nil(run("preview 0"):find("airWave", 1, true)) -- its minAnger is exclusive
		end)

		it("prints another difficulty by its name or number", function()
			local row = pve.config.difficultyParameters[pve.config.difficulties.epic]
			assertPrints("spawn chance " .. string.formatSI(row.spawnChance), "preview 50 epic")
			assert.equal(run("preview 50 epic"), run("preview 50 6"))
			assertPrints("spawn chance 0.25", "preview 50")
		end)

		it("prints the pools, the early wave and the commanders of scavengers", function()
			newGame("scavengers")
			assertPrints("early wave: times 0.3 at most", "preview 3")
			assertPrints("commanders: 3 of them, armcom_scav corcom_scav legcom_scav", "preview 3")
			assertPrints("decoyCommanders: 3 of them, armdecom_scav cordecom_scav legdecom_scav", "preview 3")
			assertPrints("basicAirSea: ", "preview 3")
			assert.is_nil(run("preview 3"):find("smallWave", 1, true))
			local later = run("preview 50")
			assert.is_nil(later:find("early wave", 1, true))
			assert.is_truthy(later:find("specialWave: times 1", 1, true))
		end)

		it("changes nothing", function()
			local before = table.copy(pve.config.squadPools)
			math.randomseed(5)
			local expected = math.random(1, 1000000)
			math.randomseed(5)
			run("preview 50")
			assert.equal(expected, math.random(1, 1000000))
			assert.same(before, pve.config.squadPools)
		end)
	end)

	describe("wave", function()
		local chosen ---@type table<integer, table<string, any>>

		before_each(function()
			local PveConfig = VFS.Include("luarules/pve/config.lua")
			chosen = {}
			pve.waveParameters.baseCooldown = 0
			PveConfig.startWaveTypes(pve.waveParameters, pve.config)
			pve.burrows[1] = true
			pve.Wave = function() -- as far as the wave type goes
				PveConfig.coolDownWaveTypes(pve.waveParameters, pve.config.waveTypes)
				PveConfig.chooseWaveType(pve.waveParameters, pve.config, 50, 50)
				chosen[#chosen + 1] = table.copy(pve.waveParameters)
				return 12
			end
		end)

		it("sends one, and starts the time to the next one again", function()
			game:runTo(900)
			assertPrints("a wave of 12 units", "wave")
			assert.equal(1, #chosen)
			assert.near(30, pve.timeOfLastWave, 0.001)
		end)

		it("sends one of a type, also when an early wave would be due", function()
			local rules = pve.config.waveRules
			rules.earlyWave =
				{ belowAnger = 100, multiplierPerAnger = 0, waveSpecialPercentage = 1, waveAirPercentage = 1 }
			for _ = 1, 20 do
				run("wave airWave")
				local wave = chosen[#chosen]
				assert.equal(75, wave.waveAirPercentage)
				assert.equal(2, wave.waveSizeMultiplier)
				assert.is_true(wave.waveSpecialPercentage >= 5 and wave.waveSpecialPercentage <= 25)
			end
			assert.equal(rules, pve.config.waveRules)
			assert.is_table(rules.earlyWave)
			assert.is_nil(rules.defaultWave.name)
			assert.equal(0, pve.waveParameters.baseCooldown)
		end)

		it("takes what a type leaves out from the default wave", function()
			local rules = pve.config.waveRules
			rules.defaultWave.waveSizeMultiplier = 1.25
			for _, waveType in ipairs(pve.config.waveTypes) do
				if waveType.name == "specialWave" then
					waveType.waveSizeMultiplier = nil
				end
			end
			run("wave specialWave")
			assert.equal(50, chosen[1].waveSpecialPercentage)
			assert.equal(1.25, chosen[1].waveSizeMultiplier)
		end)

		it("refuses an unknown type, a second one at once, and one without burrows", function()
			assertPrints("no wave type foo", "wave foo")
			pve.spawnPending = 4
			assertPrints("4 units", "wave")
			pve.spawnPending = 0
			pve.burrows[1] = nil
			assertPrints("no burrow", "wave")
			assert.equal(0, #chosen)
		end)
	end)

	it("skip: moves the game time", function()
		game:runTo(300)
		assertPrints("second 100", "skip 1.5")
		assert.near(100, pve.gameSeconds, 0.001)
		game:runTo(330)
		assert.near(101, pve.gameSeconds, 0.001)
		run("skip 1")
		assert.near(161, pve.gameSeconds, 0.001)
		assert.equal(150, pve.timeOffset)
	end)

	it("boss and burrow: call one", function()
		local calls = {}
		pve.SpawnBoss = function()
			calls[#calls + 1] = "boss"
		end
		pve.SpawnBurrow = function()
			calls[#calls + 1] = "burrow"
		end
		run("boss")
		run("burrow")
		assert.same({ "boss", "burrow" }, calls)
		pve.nSpawnedBosses = 1
		assertPrints("all 1 bosses", "boss")
		assert.equal(2, #calls)
	end)

	it("work in a whole game of scavengers", function()
		newGame(
			"scavengers",
			{ "squads", "anger", "burrows", "waves", "boss", "behaviours", "modes/scavengers", "debug" }
		)
		assertPrints("tech anger", "status")
		assertPrints("pveSwapQueue: 0 waiting, up to 3 per frame", "queues")
		pve.config.spawnChance = 1 -- so that no beacon fails its roll
		assertPrints("burrow requested", "burrow")
		game:runTo(60)
		local beacons = pve.burrows
		assert.equal(2, table.count(beacons)) -- the game sends one by itself
		assertPrints("boss requested", "boss")
		local bossID = assert(next(pve.bossIDs))
		assert.is_true(beacons[bossID])
		assertPrints("second", "skip 10")
		repeat
			game:runTo(game.frame + 1)
			assert.is_true(game.frame < 1000)
		until pve.spawnPending == 0 -- no wave can be called before the escort of the boss is there
		assertPrints("a wave of", "wave airWave")
		assert.equal(50, pve.waveParameters.waveAirPercentage)
		assert.is_true(pve.spawnPending > 0)
		game:runTo(game.frame + 2)
		assertPrints("squad 1:", "squad 1")
		assertPrints("bosses: 1 of 1 spawned", "status")
	end)
end)

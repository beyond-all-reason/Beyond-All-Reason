local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PVE_TEAM = PveSupport.PVE_TEAM
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local HIVE = "raptor_hive"

describe("pve debug commands", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local lines ---@type string[]
	local isCheating, isSpectator, messages

	local function newGame(options)
		lines, messages, isCheating, isSpectator = {}, {}, true, false
		game = PveSupport.newGame("raptors", {
			files = { "debug" },
			options = options,
			engine = {
				Echo = function(line)
					lines[#lines + 1] = line
				end,
				IsCheatingEnabled = function()
					return isCheating
				end,
				GetPlayerInfo = function()
					return "tester", true, isSpectator, 0, 0
				end,
				SendMessageToPlayer = function(playerID, message)
					messages[#messages + 1] = { playerID, message }
				end,
			},
		})
		game.env.BAR.Utilities.GetAccountID = function(playerID)
			return playerID + 1000
		end
		pve = game.pve
		game:runTo(1) -- the start units are gone
	end

	-- as the action handler of the gadgets calls it; returns what was printed
	local function run(line, playerID)
		lines = {}
		assert.is_true(pve.debugCommand("pve", line, string.split(line), playerID or 3))
		return table.concat(lines, "\n")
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
			assert.is_not.equal("", run("status"))
			isCheating = false
			assert.equal("", run("status"))
			assert.equal(3, messages[1][1])

			isSpectator = true
			assert.equal("", run("status"))
			game.env.permissions = { devhelpers = { [1003] = true, tester = false } }
			assert.is_not.equal("", run("status"))
			assert.equal("", run("status", 4))
			game.env.permissions.devhelpers = { tester = true }
			assert.is_not.equal("", run("status"))

			game.rulesParams.IsPlayerAccount1003 = true
			assert.equal("", run("status"))
			game.rulesParams.IsPlayerAccount1003 = nil
			isSpectator = false
			assert.equal("", run("skip 5"))
			assert.equal(0, pve.timeOffset)
		end)

		it("and answer", function()
			for _, line in ipairs({
				"status",
				"queues",
				"squad 1",
				"squad unit 1",
				"preview 50",
				"skip 1",
				"wave",
				"boss",
				"burrow",
			}) do
				assert.is_not.equal("", run(line), line)
			end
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
			pve.SpawnBurrow = function()
				error("called")
			end
			pve.gameOver = 5
			assertPrints("over", "burrow")
			assertPrints("GAME OVER", "status")
		end)
	end)

	it("status: prints the state", function()
		pve.techAnger, pve.bossAnger, pve.playerAggression = 42, 17, 3.25
		pve.burrows[5], pve.burrows[6] = 0, 0
		pve.nSpawnedBosses, pve.bossHealthPercentage, pve.bossStagger.currentlyStaggered = 1, 73, true
		game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		assertPrints("tech anger 42", "status")
		assertPrints("boss anger 17, aggression 3.", "status")
		assertPrints("difficulty normal, round 1, player teams: 1 for waves", "status")
		assertPrints("burrows 2 (", "status")
		assertPrints("units 1 of 3500", "status")
		assertPrints("1 of 1 spawned, 0 killed, health 73%, staggered", "status")
	end)

	it("queues: prints what waits and how much is done per frame", function()
		local push = VFS.Include("luarules/gadgets/include/work_queue.lua").push
		for i = 1, 7 do
			push(pve.orderQueue, i)
			push(pve.deathQueue, i)
		end
		pve.deathQueue.minItems = 5
		pve.spawnQueue[1], pve.spawnQueue[2], pve.spawnQueue[3] = {}, {}, {}
		pve.spawnQueueIndex, pve.spawnPending, pve.waveSpawnsPerFrame = 2, 31, 6
		pve.searches[1] = {}
		assertPrints("pveOrderQueue: 7 waiting, up to 100 per frame", "queues")
		assertPrints("pveDeathQueue: 7 waiting, up to 5 per frame", "queues")
		assertPrints("31 units in 2 squads, 6 per frame", "queues")
		assertPrints("searches: 1, 24 places", "queues")
	end)

	it("squad: prints the squad by its number or by a unit", function()
		local units = {}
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
			assertPrints(("spawn chance %g"):format(row.spawnChance), "preview 50 epic")
			assert.equal(run("preview 50 epic"), run("preview 50 6"))
			assertPrints("spawn chance 0.25", "preview 50")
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
		local chosen

		before_each(function()
			local PveConfig = VFS.Include("luarules/pve/config.lua")
			chosen = {}
			pve.waveParameters.baseCooldown = 0
			PveConfig.startWaveTypes(pve.waveParameters, pve.config)
			pve.burrows[1] = 0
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
end)

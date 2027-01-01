local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local PveFormulas = VFS.Include("luarules/pve/formulas.lua")

local PLAYER_TEAM, PVE_TEAM, GAIA_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM, PveSupport.GAIA_TEAM
local UNITS = PveSpawner.withUnits(PveSupport.defs(), {
	hitter = {},
	staggerer = { customparams = { bossStaggerMultiplier = 3 } },
	test_boss = { health = 10000, speed = 30, canmove = true },
	proud_boss = { health = 10000, speed = 30, canmove = true, customparams = { ownstagger = 1 } },
})
local HIVE = "raptor_hive"
local GRACE = 240

local function idOf(name)
	return UNITS.byName[name].id
end

describe("pve boss", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local calls ---@type table<string, table[]> the arguments of what boss.lua calls in other files

	-- What the first difficulty row and the settings of these specs have, whatever the balance of raptors is
	local function newGame(setup)
		setup = setup or {}
		setup.files = { "boss" }
		setup.defs = UNITS
		local adjust = setup.config
		setup.config = function(config)
			for _, row in pairs(config.difficultyParameters) do
				row.queenName = "test_boss"
			end
			config.queenName = "test_boss"
			config.queenResistanceMult = 1
			config.queenSpawnMult = 3
			config.gracePeriod = GRACE
			config.spawnChance = 1
			config.bossRules = {
				isBurrow = false,
				staggerDivisor = "count",
				extraPerLoop = 0,
				earlySpawnDelay = 0,
				minionBursts = 2,
				escorts = { "escort" },
			}
			if adjust then
				adjust(config)
			end
		end
		game = PveSupport.newGame("raptors", setup)
		pve = game.pve

		calls = {}
		local OTHERS = {
			"createSquad",
			"queueOrder",
			"startSearch",
			"clearSpawnQueue",
			"queueMinions",
			"SpawnRandomOffWaveSquad",
			"updateDifficultyForSurvival",
		}
		for _, name in ipairs(OTHERS) do
			calls[name] = {}
			pve[name] = function(...)
				calls[#calls + 1] = name
				table.insert(calls[name], { ... })
			end
		end
		local stagger = pve.bossStagger -- as anger.lua fills it
		stagger.Health, stagger.CurrentHealth = 1000, 999
		stagger.Time, stagger.CurrentTimer = 6, 7
		stagger.currentlyStaggered = false
		game:runTo(1)
	end

	-- Through createBoss, with a hive at the place
	local function spawnBoss()
		local hiveID = game:createUnit(HIVE, 3000, 3000, PVE_TEAM)
		pve.burrows[hiveID] = true
		pve.SpawnBoss()
		pve.burrows[hiveID] = nil
		return #game.created
	end

	local function atSecond(second)
		pve.frame, pve.gameSeconds = second * 30, second
	end

	local function eventsOf(type)
		local numbers = {}
		for _, event in ipairs(game.events) do
			if event[2] == type then
				numbers[#numbers + 1] = event[3] or true
			end
		end
		return numbers
	end

	before_each(function()
		newGame()
	end)

	it("comes with anger 100, or after the grace period when one burrow or none is left", function()
		local spawned = 0
		pve.SpawnBoss = function()
			spawned = spawned + 1
		end
		local function comes(anger, second, burrowCount)
			spawned = 0
			pve.bossAnger = anger
			atSecond(second)
			for i = 1, 5 do
				pve.burrows[1000 + i] = i <= burrowCount or nil
			end
			pve.updateSpawnBoss()
			return spawned == 1
		end
		assert.is_false(comes(99, GRACE + 1, 2))
		assert.is_true(comes(100, GRACE + 1, 2))
		assert.is_true(comes(100, 10, 5))
		assert.is_true(comes(0, GRACE + 1, 1))
		assert.is_true(comes(0, GRACE + 1, 0))
		assert.is_false(comes(0, GRACE, 0))

		pve.config.bossRules.earlySpawnDelay = 60
		assert.is_false(comes(0, GRACE + 60, 0))
		assert.is_true(comes(0, GRACE + 61, 0))

		pve.noBossBefore = GRACE + 100 -- after a reload
		assert.is_false(comes(0, GRACE + 99, 0))
		assert.is_true(comes(100, GRACE + 99, 0))
		assert.is_true(comes(0, GRACE + 100, 0))
	end)

	it("comes at a random burrow, never at another boss, and may use the reserved unit slots", function()
		local isBlocking = {}
		newGame({
			config = function(config)
				config.bossRules.isBurrow = true
			end,
			engine = {
				SetUnitBlocking = function(unitID, ...)
					isBlocking[unitID] = { ... }
				end,
			},
		})
		pve.nTotalBosses = 200
		local places, reserve = {}, 0
		local createUnit = pve.createUnit
		pve.createUnit = function(...)
			reserve = reserve + (select(6, ...) and 1 or 0)
			return createUnit(...)
		end
		for i = 1, 3 do
			pve.burrows[game:createUnit(HIVE, 1000 * i, 500, PVE_TEAM)] = true
		end
		for _ = 1, 60 do
			pve.SpawnBoss()
			local boss = game.created[#game.created]
			assert.equal("test_boss", boss.name)
			places[boss.x] = (places[boss.x] or 0) + 1
			assert.is_true(pve.burrows[#game.created])
			assert.same({ false, false }, isBlocking[#game.created]) -- it stands where the burrow is
			game.units[#game.created].x = 100 -- it walks on: a boss at a boss would come there
		end
		assert.equal(60, reserve)
		assert.is_true(places[1000] > 5 and places[2000] > 5 and places[3000] > 5)
		assert.equal(60, places[1000] + places[2000] + places[3000])
		assert.equal(0, #calls.startSearch)

		for unitID in pairs(pve.burrows) do
			pve.burrows[unitID] = pve.bossIDs[unitID]
		end
		pve.SpawnBoss() -- only bosses are left
		assert.equal(60, pve.nSpawnedBosses)
		assert.equal(1, #calls.startSearch)
	end)

	it("gets a squad, its health by tech anger, and is told to the interface", function()
		local visible, experience = {}, {}
		newGame({
			engine = {
				SetUnitAlwaysVisible = function(unitID, isVisible)
					visible[unitID] = isVisible
				end,
				SetUnitExperience = function(unitID, value)
					experience[unitID] = value
				end,
			},
		})
		game.rulesParams.BossFightStarted = 0
		atSecond(500)
		pve.techAnger = 60
		local bossID = spawnBoss()
		assert.same({ [bossID] = true }, pve.bossIDs)
		assert.equal(1, pve.nSpawnedBosses)
		assert.same({ { { units = { bossID }, role = "raid", life = 999999 } } }, calls.createSquad)
		assert.near(6000, game.units[bossID].health, 0.01)
		assert.equal(60, pve.bossHealthPercentage)
		assert.equal(10000, pve.aliveBossesMaxHealth)
		assert.equal(500, pve.timeOfLastWave)
		assert.equal(1, game.rulesParams.BossFightStarted)
		assert.equal(60, game.rulesParams.raptorQueenHealth) -- not a second later
		assert.same({ true }, eventsOf("queen"))
		assert.same({ [bossID] = true }, visible)
		assert.same({ [bossID] = 0 }, experience)
		assert.is_nil(pve.burrows[bossID]) -- raptors do not come from a queen

		pve.techAnger = 5
		assert.near(2000, game.units[spawnBoss()].health, 0.01)
		pve.techAnger = 300
		assert.equal(10000, game.units[spawnBoss()].health)
	end)

	it("brings an escort to every burrow when it is the first, after what was queued before is dropped", function()
		pve.nTotalBosses = 2
		local hives = {}
		for i = 1, 3 do
			hives[i] = game:createUnit(HIVE, 1000 * i, 500, PVE_TEAM)
			pve.burrows[hives[i]] = true
		end
		local turretSearch = { steps = {}, spread = 0, place = error }
		pve.searches[1] = turretSearch
		pve.SpawnBoss()
		assert.equal(turretSearch, pve.searches[1]) -- turrets still come
		assert.same({ "createSquad", "clearSpawnQueue", "SpawnRandomOffWaveSquad" }, { unpack(calls, 1, 3) })
		local byHive = {}
		for _, call in ipairs(calls.SpawnRandomOffWaveSquad) do
			byHive[call[1]] = byHive[call[1]] or {}
			table.insert(byHive[call[1]], { call[2], call[3] })
		end
		for _, hiveID in ipairs(hives) do
			assert.same({ { "escort", 1 }, {} }, byHive[hiveID])
		end

		pve.SpawnBoss()
		assert.equal(2, pve.nSpawnedBosses)
		assert.equal(1, #calls.clearSpawnQueue)
		assert.equal(6, #calls.SpawnRandomOffWaveSquad)
	end)

	it("brings only random squads when the mode names no escort, or the chance is missed", function()
		for _, adjust in ipairs({
			function(config)
				config.bossRules.escorts = nil
			end,
			function(config)
				config.spawnChance = 0
			end,
		}) do
			newGame({ config = adjust })
			local bossID = spawnBoss()
			assert.is_true(pve.bossIDs[bossID])
			assert.equal(1, #calls.SpawnRandomOffWaveSquad)
			assert.equal(1, #calls.SpawnRandomOffWaveSquad[1])
		end
	end)

	it("comes again a second later when there was no slot for it, one per second until all are there", function()
		pve.nTotalBosses = 2
		pve.bossAnger = 100
		pve.burrows[game:createUnit(HIVE, 3000, 3000, PVE_TEAM)] = true
		game.maxUnits = 0
		game:runTo(60)
		assert.equal(0, pve.nSpawnedBosses)
		assert.is_nil(next(pve.bossIDs))
		game.maxUnits = 100
		game:runTo(105)
		assert.equal(1, pve.nSpawnedBosses)
		game:runTo(106)
		assert.equal(2, pve.nSpawnedBosses)
		assert.equal(0, #calls.queueMinions)
		game:runTo(1000)
		assert.equal(2, pve.nSpawnedBosses)
	end)

	it("comes to a place in the start box when there is no burrow, with one search at a time", function()
		local burrowSize = pve.config.burrowSize
		pve.SpawnBoss()
		pve.SpawnBoss()
		assert.equal(1, #calls.startSearch)
		local search = calls.startSearch[1][1]
		local function hiddenFrom(...)
			return {
				area = "startbox",
				tries = 90,
				hideFrom = { ... },
				hideRadius = burrowSize,
				flatRadius = 128,
				freeRadius = burrowSize / 4,
				edgeRadius = 256,
			}
		end
		assert.same({
			hiddenFrom("los", "air", "radar"),
			hiddenFrom("los", "air"),
			{ area = "startbox", tries = 100, flatRadius = 128, freeRadius = 128, edgeRadius = 128 },
		}, search.steps)
		assert.equal(0, search.spread) -- the box is not made smaller for a boss

		search.fail()
		assert.equal(0, pve.nSpawnedBosses)
		pve.SpawnBoss()
		assert.equal(2, #calls.startSearch)
		calls.startSearch[2][1].place(2500, 100, 700)
		assert.equal(1, pve.nSpawnedBosses)
		assert.same({ "test_boss", 2500, 700 }, {
			game.created[#game.created].name,
			game.created[#game.created].x,
			game.created[#game.created].z,
		})
		pve.SpawnBoss()
		assert.equal(3, #calls.startSearch)
	end)

	it("calls minions by the spawn chance while it is not staggered", function()
		local bossID = spawnBoss()
		pve.bossAnger = 100
		for _ = 1, 3000 do
			pve.updateSpawnBoss()
		end
		-- twice queenSpawnMult at once, in one of 15 seconds
		assert.equal(0, #calls.queueMinions % 6)
		assert.near(200, #calls.queueMinions / 6, 60)
		assert.same({ bossID, idOf("test_boss") }, calls.queueMinions[1])

		calls.queueMinions = {}
		pve.bossStagger.currentlyStaggered = true
		for _ = 1, 300 do
			pve.updateSpawnBoss()
		end
		pve.bossStagger.currentlyStaggered = false
		pve.config.bossRules.minionBursts = 0
		for _ = 1, 300 do
			pve.updateSpawnBoss()
		end
		assert.equal(0, #calls.queueMinions)
	end)

	it("still calls minions after it was given away", function()
		local kept, given = spawnBoss(), spawnBoss()
		game:transferUnit(given, PLAYER_TEAM)
		pve.bossAnger = 100
		for _ = 1, 3000 do
			pve.updateSpawnBoss()
		end
		local calledBy = { [kept] = 0, [given] = 0 }
		for _, call in ipairs(calls.queueMinions) do
			calledBy[call[1]] = calledBy[call[1]] + 1
			assert.equal(idOf("test_boss"), call[2])
		end
		assert.near(200, calledBy[kept] / 6, 60)
		assert.near(200, calledBy[given] / 6, 60)
	end)

	it("is ordered when it is idle, unless it was given away", function()
		local bossID, given = spawnBoss(), spawnBoss()
		game:transferUnit(given, GAIA_TEAM)
		game.units[bossID].commands = 1
		pve.unitCowardCooldown[bossID] = 5000
		pve.updateBossHealth()
		assert.equal(0, #calls.queueOrder)
		assert.equal(5000, pve.unitCowardCooldown[bossID])
		game.units[bossID].commands = 0
		pve.updateBossHealth()
		assert.same({ { bossID } }, calls.queueOrder)
		assert.is_nil(pve.unitCowardCooldown[bossID])
	end)

	describe("health", function()
		it("counts all bosses, the dead ones without any left", function()
			pve.nTotalBosses = 3
			local first, second = spawnBoss(), spawnBoss()
			game.units[first].health, game.units[second].health = 10000, 5000
			pve.updateBossHealth()
			assert.equal(75, game.rulesParams.raptorQueenHealth)
			assert.equal(75, pve.bossHealthPercentage)
			assert.equal(20000, pve.aliveBossesMaxHealth)

			game:destroyUnit(second)
			pve.updateBossHealth()
			assert.equal(50, game.rulesParams.raptorQueenHealth)
			assert.equal(10000, pve.aliveBossesMaxHealth)
			local info = Json.decode(game.rulesParams.pveBossInfo)
			assert.same({ health = 0, maxHealth = 10000, isDead = true }, info.statuses[tostring(second)])
			assert.same({ health = 10000, maxHealth = 10000 }, info.statuses[tostring(first)])
		end)

		it("may be unknown to the engine, also when one dies", function()
			local isUnknown, getUnitHealth = false, nil
			newGame({
				engine = {
					GetUnitHealth = function(unitID)
						if not isUnknown then
							return getUnitHealth(tonumber(unitID))
						end
					end,
				},
			})
			getUnitHealth = function(unitID)
				local unit = game.units[unitID]
				return unit.health, unit.def.health
			end
			pve.nTotalBosses = 3
			local first, second = spawnBoss(), nil
			isUnknown = true
			pve.updateBossHealth()
			assert.equal(0, game.rulesParams.raptorQueenHealth)
			isUnknown = false
			second = spawnBoss()
			game:destroyUnit(first)
			game.units[second].health = 10000
			pve.updateBossHealth()
			assert.equal(50, game.rulesParams.raptorQueenHealth)
		end)

		it("is published every second, the info only when something in it changed", function()
			local encoded = 0
			local encode = game.env.Json.encode
			game.env.Json.encode = function(...)
				encoded = encoded + 1
				return encode(...)
			end
			local function encodesAfter(change)
				encoded = 0
				change()
				pve.updateBossHealth()
				pve.updateBossHealth()
				return encoded
			end
			local bossID
			assert.equal(1, encodesAfter(function() end), "before there is a boss")
			assert.equal(0, game.rulesParams.raptorQueenHealth)
			assert.is_string(game.rulesParams.pveBossInfo)
			assert.equal(
				1,
				encodesAfter(function()
					bossID = spawnBoss()
				end)
			)
			assert.equal(0, encodesAfter(function() end))
			assert.equal(
				1,
				encodesAfter(function()
					game.units[bossID].health = 900
				end)
			)
			assert.equal(
				1,
				encodesAfter(function()
					pve.resistDamage(bossID, 10, 5, idOf("hitter"))
				end)
			)
			assert.equal(
				1,
				encodesAfter(function()
					pve.onBossDamaged(bossID, 10, PLAYER_TEAM)
				end)
			)
		end)
	end)

	it("remembers how much damage each player team did", function()
		local bossID = spawnBoss()
		pve.onBossDamaged(bossID, 100, PLAYER_TEAM)
		pve.onBossDamaged(bossID, 50, PLAYER_TEAM)
		pve.onBossDamaged(bossID, 7, 3)
		pve.onBossDamaged(bossID, 1000, PVE_TEAM)
		pve.onBossDamaged(bossID, 1000, nil)
		assert.same({ ["0"] = 150, ["3"] = 7 }, pve.bosses.playerDamages)
	end)

	describe("resistance and stagger", function()
		local H, S = "hitter", "staggerer"
		-- A fight, second by second: the hits with the unit, the damage and what is left of it, then the percentage and
		-- the state of the stagger and the health of all queens
		local HISTORIES = {
			{
				{ { { H, 100, 180 }, { H, 100, 162 }, { S, 50, 95 } }, 30, false, 96 },
				{ { { H, 100, 145.8 }, { H, 100, 131.22 } }, 17, true, 93 },
				{ { { H, 100, 159.049 }, { S, 50, 95.125 } }, 34, true, 90 },
				{ { { S, 50, 92.746875 }, { S, 50, 90.428203 } }, 51, true, 88 },
				{ { { H, 100, 151.09655 }, { S, 2500, 4408.374902 } }, 75, true, 43 },
				{ {}, 92, true, 43 },
				{ { { S, 100, 52.5 }, { H, 100, 71.770861 } }, 100, false, 42 },
				{ {}, 100, false, 42 },
				{ { { H, 100, 39.953179 } }, 93, false, 41 },
			},
			{
				{ { { H, 100, 190 }, { H, 100, 180.5 }, { S, 50, 97.5 } }, 65, false, 98 },
				{ { { H, 100, 171.475 }, { H, 100, 162.90125 } }, 45, false, 96 },
				{ { { H, 100, 154.756188 }, { S, 50, 95.0625 } }, 20, false, 95 },
				{ { { S, 50, 92.685938 }, { S, 50, 90.368789 } }, 17, true, 94 },
				{ { { H, 100, 173.509189 }, { S, 2500, 4702.739233 } }, 42, true, 69 },
				{ {}, 59, true, 69 },
				{ { { S, 100, 105 }, { H, 100, 169.171459 } }, 76, true, 68 },
				{ {}, 92, true, 68 },
				{ {}, 100, false, 68 },
				{ {}, 100, false, 68 },
				{ { { H, 100, 129.884346 } }, 91, false, 67 },
			},
		}

		local function assertHistory(bossCount, history)
			pve.nTotalBosses = bossCount
			local bossID
			for _ = 1, bossCount do
				bossID = spawnBoss()
				game.units[bossID].health = 10000
			end
			pve.updateBossHealth()
			local params = game.rulesParams
			for second, row in ipairs(history) do
				for i, hit in ipairs(row[1]) do
					local damage = pve.resistDamage(bossID, hit[2], 5, idOf(hit[1]))
					assert.near(hit[3], damage, 1e-2, second .. "." .. i)
					local percent = pve.bosses.resistances[tostring(idOf(hit[1]))].percent -- for the interface
					local resisted = pve.bossStagger.currentlyStaggered and percent / 2 or percent
					local unresisted = hit[2] * PveFormulas.damageToBossMult(pve.bossHealthPercentage)
					assert.near(damage, unresisted * (1 - resisted), 1e-2, second .. "." .. i)
					game.units[bossID].health = game.units[bossID].health - damage
				end
				pve.updateBossHealth()
				assert.equal(row[2], params.raptorQueenStaggerPercentage, second)
				assert.equal(row[3], params.raptorQueenStaggerActive, second)
				assert.equal(row[4], params.raptorQueenHealth, second)
			end
		end

		for bossCount, history in ipairs(HISTORIES) do
			it("goes by what hit the bosses before, with " .. bossCount, function()
				assertHistory(bossCount, history)
				local told = eventsOf("queenResistance") -- once per unit type
				assert.equal(idOf(S), told[1])
				assert.equal(bossCount == 1 and idOf(H) or nil, told[2])
				assert.is_nil(told[3])
			end)
		end

		-- By the number of bosses. Their root divides the loss of stagger health, which HISTORIES divides by the number
		local ROOT_HISTORIES = {
			[2] = {
				{ { { H, 100, 190 }, { H, 100, 180.5 }, { S, 50, 97.5 } }, 51, false, 98 },
				{ { { H, 100, 171.475 }, { S, 60, 114.075 } }, 11, false, 96 },
				{ { { S, 60, 110.65275 }, { H, 150, 244.35188 } }, 17, true, 94 },
				{ { { H, 100, 175.34183 }, { S, 2500, 4736.1077 } }, 42, true, 70 },
				{ {}, 59, true, 70 },
				{ { { S, 100, 105 }, { H, 100, 170.95828 } }, 76, true, 69 },
				{ { { H, 3000, 5000.5298 } }, 100, false, 44 },
				{ {}, 100, false, 44 },
				{ { { S, 500, 25 } }, 76, false, 43 },
				{ { { H, 100, 5 } }, 75, false, 43 },
			},
			[3] = {
				{ { { H, 100, 193.33333 }, { H, 100, 186.88889 }, { S, 50, 98.333333 } }, 60, false, 98 },
				{ { { H, 100, 180.65926 }, { S, 60, 116.03333 } }, 28, false, 97 },
				{ { { S, 60, 113.71267 }, { H, 150, 261.95593 } }, 17, true, 96 },
				{ { { H, 100, 182.95271 }, { S, 2500, 4821.6336 } }, 42, true, 79 },
				{ {}, 59, true, 79 },
				{ { { S, 100, 112.50478 }, { H, 100, 179.9035 } }, 76, true, 79 },
				{ { { H, 3000, 5307.1532 } }, 100, false, 61 },
				{ {}, 100, false, 61 },
				{ { { S, 500, 106.29705 } }, 61, false, 60 },
				{ { { H, 100, 10 } }, 59, false, 60 },
			},
		}
		for bossCount, history in pairs(ROOT_HISTORIES) do
			it("divides by the root of the number of bosses when the rules say so, with " .. bossCount, function()
				newGame({
					config = function(config)
						config.bossRules.staggerDivisor = "root"
					end,
				})
				assertHistory(bossCount, history)
			end)
		end

		it("take off more with several bosses when the divisor is the root of their number", function()
			local lost = {}
			for _, divisor in ipairs({ "count", "root" }) do
				newGame({
					config = function(config)
						config.bossRules.staggerDivisor = divisor
					end,
				})
				local bossID = spawnBoss()
				game.units[bossID].health = 10000
				pve.updateBossHealth()
				pve.nTotalBosses = 4
				pve.resistDamage(bossID, 10, 5, idOf(S))
				lost[divisor] = 999 - pve.bossStagger.CurrentHealth
			end
			assert.near(20 * 3 / 4, lost.count, 1e-3)
			assert.near(20 * 3 / 2, lost.root, 1e-3)
		end)

		it("let hits without an attacker, and debris, do one damage at most", function()
			local bossID = spawnBoss()
			game.units[bossID].health = 10000
			pve.updateBossHealth()
			assert.equal(1, pve.resistDamage(bossID, 5000, 5, nil))
			assert.is_nil(next(pve.bosses.resistances))
			local debris = pve.resistDamage(bossID, 5000, -1, idOf(H))
			assert.near(2, debris, 0.01) -- at full health it takes twice the damage
		end)

		it("get longer and harder with each stagger", function()
			spawnBoss()
			local stagger = pve.bossStagger
			local lengths = {}
			for i = 1, 3 do
				stagger.CurrentHealth = -5
				local seconds = 0
				repeat
					pve.updateBossHealth()
					seconds = seconds + 1
				until not stagger.currentlyStaggered
				lengths[i] = seconds
				assert.near(1000 * 1.1 ^ i, stagger.Health, 0.01)
				assert.equal(stagger.Health, stagger.CurrentHealth)
			end
			assert.same({ 6, 11, 16 }, lengths)
		end)

		it("paralyzes every boss and shares the lightning among them", function()
			for _, case in ipairs({
				{ bosses = 1, burst = 50, perSecond = 10 },
				{ bosses = 40, burst = 7, perSecond = 7 },
			}) do
				local paralyzed, damaged = {}, {}
				newGame({
					engine = {
						AddUnitDamage = function(unitID, damage, paralyzeTime)
							assert.equal(0, damage)
							damaged[unitID] = (damaged[unitID] or 0) + paralyzeTime
						end,
						SetUnitHealth = function(unitID, health)
							if type(health) == "table" then
								paralyzed[unitID] = health.paralyze
							end
						end,
					},
				})
				local bolts = 0
				game.env.GG.SpawnEnvironmentalLightning = function(name, x, y, z)
					assert.equal("scavradiation", name)
					assert.is_true(math.abs(x - 3000) <= 1000 and math.abs(z - 3000) <= 1000 and y == 200)
					bolts = bolts + 1
				end
				for _ = 1, case.bosses do
					spawnBoss()
				end
				local function isEach(value)
					for bossID in pairs(pve.bossIDs) do
						if paralyzed[bossID] ~= value then
							return false
						end
					end
					return true
				end
				pve.updateBossHealth()
				assert.equal(0, bolts)
				assert.is_true(isEach(0))
				assert.same({}, damaged)

				pve.bossStagger.CurrentHealth = 0
				pve.updateBossHealth()
				assert.is_true(isEach(16000000))
				for bossID in pairs(pve.bossIDs) do
					assert.equal(2 * 1600000, damaged[bossID]) -- the burst and the first second
				end
				assert.equal(case.bosses * (case.burst + case.perSecond), bolts) -- both in the first second
				pve.updateBossHealth()
				assert.equal(case.bosses * (case.burst + case.perSecond * 2), bolts)
			end
		end)

		it("shows one bolt per frame for the hits on a boss while it is staggered", function()
			local bolts = 0
			game.env.GG.SpawnEnvironmentalLightning = function()
				bolts = bolts + 1
			end
			pve.nTotalBosses = 2
			local first, second = spawnBoss(), spawnBoss()
			local function hit(bossID)
				for _ = 1, 100 do
					pve.resistDamage(bossID, 1, 5, idOf(H))
				end
			end
			hit(first)
			assert.equal(0, bolts)
			pve.bossStagger.currentlyStaggered = true
			hit(first)
			assert.equal(1, bolts)
			hit(second)
			assert.equal(2, bolts)
			hit(first)
			assert.equal(2, bolts)
			pve.frame = pve.frame + 1
			hit(first)
			assert.equal(3, bolts)
			assert.near(300 * 2 * 0.95 * 0.0001, 7 - pve.bossStagger.CurrentTimer, 0.05) -- each hit shortens it
		end)

		it("are left to a boss that staggers itself", function()
			newGame({
				config = function(config)
					for _, row in pairs(config.difficultyParameters) do
						row.queenName = "proud_boss"
					end
					config.queenName = "proud_boss"
				end,
				engine = {
					AddUnitDamage = function()
						error("paralyzed")
					end,
				},
			})
			spawnBoss()
			pve.bossStagger.CurrentHealth = -1
			pve.updateBossHealth()
			assert.is_nil(game.rulesParams.raptorQueenStaggerPercentage)
			assert.is_nil(game.rulesParams.raptorQueenStaggerActive)
			assert.equal(20, game.rulesParams.raptorQueenHealth)
			assert.is_false(pve.bossStagger.currentlyStaggered)
		end)
	end)

	describe("death", function()
		it("ends nothing while another boss lives or has yet to come", function()
			pve.nTotalBosses = 3
			local first, second = spawnBoss(), spawnBoss()
			game.rulesParams.raptorQueenAnger = 100
			game:destroyUnit(first)
			game:destroyUnit(second)
			local params = game.rulesParams
			assert.equal(2, params.raptorQueensKilled)
			assert.equal(1, params.BossFightStarted)
			assert.equal(100, params.raptorQueenAnger)
			assert.is_false(pve.gameOver)
			assert.is_nil(next(pve.bossIDs))
			assert.is_nil(next(game.deadTeams))
		end)

		it("of the last boss kills the PvE team and every living team on its side, each once", function()
			local ALLY, DEAD_ALLY = 3, 4
			local killed, paramsThen = {}, nil
			newGame({
				engine = {
					GetTeamList = function(allyTeamID)
						if allyTeamID == PVE_TEAM then
							return { PVE_TEAM, ALLY, DEAD_ALLY }
						end
						return allyTeamID and { allyTeamID } or { PLAYER_TEAM, PVE_TEAM, GAIA_TEAM, ALLY, DEAD_ALLY }
					end,
					GetTeamInfo = function(teamID)
						local allyTeamID = (teamID == ALLY or teamID == DEAD_ALLY) and PVE_TEAM or teamID
						local isDead = teamID == DEAD_ALLY or game ~= nil and game.deadTeams[teamID] == true
						return teamID, 0, isDead, teamID == PVE_TEAM, "", allyTeamID, 1
					end,
					KillTeam = function(teamID)
						paramsThen = paramsThen or table.copy(game.rulesParams)
						assert.equal(pve.frame, pve.gameOver)
						killed[#killed + 1] = teamID
						game.deadTeams[teamID] = true
						for _, unitID in ipairs(game:unitsOf(teamID)) do
							game:destroyUnit(unitID)
						end
					end,
				},
			})
			pve.nTotalBosses = 2
			local first, second = spawnBoss(), spawnBoss()
			local extra = spawnBoss() -- one too many, it dies with its team
			atSecond(600)
			game:destroyUnit(first)
			assert.same({}, killed)
			game:destroyUnit(second)
			table.sort(killed)
			assert.same({ PVE_TEAM, ALLY }, killed)
			assert.is_nil(pve.bossIDs[extra])
			local expected = {
				raptorQueensKilled = 2,
				BossFightStarted = 0,
				raptorQueenAnger = 0,
				raptorQueenHealth = 0,
				raptorTechAnger = 0,
			}
			for name, value in pairs(expected) do
				assert.equal(value, paramsThen[name], name)
			end
			assert.equal(0, #calls.updateDifficultyForSurvival)
		end)

		it("of the last boss starts the next round of an endless game", function()
			for _, extraPerLoop in ipairs({ 0, 1 }) do
				newGame({
					options = { raptor_endless = true, raptor_queen_count = 2 },
					config = function(config)
						config.bossRules.extraPerLoop = extraPerLoop
					end,
				})
				local resistances, statuses = pve.bosses.resistances, pve.bosses.statuses
				local first, second = spawnBoss(), spawnBoss()
				pve.resistDamage(first, 100, 5, idOf("hitter"))
				pve.onBossDamaged(first, 100, PLAYER_TEAM)
				game:destroyUnit(first)
				game:destroyUnit(second)

				assert.equal(1, #calls.updateDifficultyForSurvival)
				assert.is_false(pve.gameOver)
				assert.is_nil(next(game.deadTeams))
				assert.equal(0, pve.nSpawnedBosses)
				assert.equal(0, pve.nKilledBosses)
				assert.equal(2 + extraPerLoop, pve.nTotalBosses)
				assert.equal(0, pve.aliveBossesMaxHealth)
				assert.equal(0, game.rulesParams.raptorQueensKilled)
				assert.equal(0, game.rulesParams.BossFightStarted)
				assert.equal(0, game.rulesParams.raptorQueenHealth)
				assert.equal(resistances, pve.bosses.resistances)
				assert.is_nil(next(resistances))
				assert.is_nil(next(statuses))
				assert.same({ ["0"] = 100 }, pve.bosses.playerDamages) -- of the whole game

				spawnBoss() -- the first of its round
				assert.equal(2, #calls.clearSpawnQueue)
			end
		end)

		it("does nothing more once the game is over", function()
			local bossID = spawnBoss()
			game:callin("GameOver")
			game:destroyUnit(bossID)
			assert.is_nil(next(game.deadTeams))
			assert.equal(0, #calls.updateDifficultyForSurvival)
		end)
	end)

	-- The other specs here use rules of their own
	it("has these rules for raptors", function()
		local rules = PveSpawner.loadConfig("raptor", UNITS).bossRules
		local escorts = rules.escorts
		rules.escorts = nil
		assert.same({
			isBurrow = false, -- no squads come from a queen, and she does not count as a hive
			staggerDivisor = "count", -- with three queens a hit staggers a third as much
			extraPerLoop = 0, -- an endless game keeps its number of queens
			earlySpawnDelay = 0, -- with one hive or none left a queen comes as soon as the grace period is over
			minionBursts = 2, -- times queenSpawnMult
		}, rules)
		assert.is_true(#escorts > 0) -- the first queen brings some
		for _, name in ipairs(escorts) do
			assert.is_table(UNITS.byName[name], name)
		end
	end)

	describe("of the scavengers", function()
		local BOSS, BEACON = "scavengerbossv5_scav", "scavbeacon_t1_scav"

		local function newScavGame(setup)
			setup.options = table.merge({ scav_difficulty = "epic", scav_graceperiodmult = 0.1 }, setup.options or {})
			game = PveSupport.newGame("scavengers", setup)
			pve = game.pve
			game:runTo(1)
		end

		local function addBeacon(x)
			local beaconID = game:createUnit(BEACON, x, 3000, PVE_TEAM)
			pve.burrows[beaconID] = true
			return beaconID
		end

		it("has these rules", function()
			assert.same({
				isBurrow = true, -- squads come from it as from a beacon
				staggerDivisor = "root", -- with four bosses a hit staggers half as much
				extraPerLoop = 1, -- each round of an endless game has one more
				earlySpawnDelay = 60, -- seconds after the grace period, with one beacon or none left
				minionBursts = 0, -- it has no minions
			}, PveSpawner.loadConfig("scav", UNITS).bossRules)
		end)

		it("comes at a beacon, sends squads like one, but is not counted as one", function()
			newScavGame({ files = { "burrows", "waves", "boss" }, options = { scav_boss_count = 2 } })
			local squads = {} ---@type table<UnitID, integer>
			pve.queueSquad = function(burrowID)
				squads[burrowID] = (squads[burrowID] or 0) + 1
				return 1
			end
			local first, second = addBeacon(3000), addBeacon(3300)
			pve.techAnger, pve.waveParameters.waveTechAnger = 50, 50
			pve.currentMaxWaveSize = 60
			pve.setRulesParam("burrowCount", 2)

			pve.SpawnBoss()
			local bossID = #game.created
			assert.equal(BOSS, game.created[bossID].name)
			assert.same({ [first] = true, [second] = true, [bossID] = true }, pve.burrows)
			local escorted = { [first] = true, [second] = true, [bossID] = true }
			for burrowID in pairs(squads) do
				assert.is_true(escorted[burrowID])
				escorted[burrowID] = nil
			end
			assert.is_nil(next(escorted)) -- each one, the boss too

			squads = {}
			for _ = 1, 5 do
				pve.Wave()
			end
			assert.is_true(squads[bossID] > 5)

			game:destroyUnit(first)
			assert.equal(1, game.rulesParams.scav_hiveCount)
			pve.updateDifficultyForSurvival = function() end
			pve.SpawnBoss() -- the next one, not at the first
			game:destroyUnit(bossID)
			assert.equal(1, game.rulesParams.scav_hiveCount)
			assert.is_nil(pve.burrows[bossID])
			assert.is_true(pve.burrows[second])
			assert.is_false(pve.gameOver)
		end)

		it("has a part of the health it was given when it was created, and leaves its stagger params alone", function()
			local MAP_HEALTH_SCALE = 3 -- as pve_boss_devour.lua does on a large map
			newScavGame({
				files = { "boss" },
				engine = {
					CreateUnit = function(unitDefID, x, _, z, facing, teamID)
						local unitID = game:createUnit(unitDefID, x, z, teamID, facing)
						local unit = game.units[unitID]
						local health = unit.def.health * MAP_HEALTH_SCALE
						unit.def, unit.health = setmetatable({ health = health }, { __index = unit.def }), health
						return unitID
					end,
					AddUnitDamage = function()
						error("paralyzed")
					end,
				},
			})
			addBeacon(3000)
			pve.techAnger = 40
			pve.SpawnBoss()
			local bossID = #game.created
			local health = UNITS.byName[BOSS].health * MAP_HEALTH_SCALE
			assert.near(health * 0.4, game.units[bossID].health, health * 1e-5)
			assert.equal(health, pve.aliveBossesMaxHealth)

			game.rulesParams.scavBossStaggerPercentage, game.rulesParams.scavBossStaggerActive = 73, true
			pve.bossStagger.Health, pve.bossStagger.CurrentHealth = 1000, -1
			pve.updateBossHealth()
			assert.equal(73, game.rulesParams.scavBossStaggerPercentage)
			assert.is_true(game.rulesParams.scavBossStaggerActive)
			assert.equal(40, game.rulesParams.scavBossHealth)
		end)

		it("comes without anger a minute after the grace period, when one beacon or none is left", function()
			for beacons = 0, 1 do
				newScavGame({ files = { "boss" } })
				local grace = pve.config.gracePeriod
				for i = 1, beacons do
					addBeacon(2500 + i * 300)
				end
				local spawned = 0
				pve.SpawnBoss = function()
					spawned = spawned + 1
				end
				atSecond(grace + 60)
				pve.updateSpawnBoss()
				assert.equal(0, spawned)
				atSecond(grace + 61)
				pve.updateSpawnBoss()
				assert.equal(1, spawned)
				addBeacon(3500)
				addBeacon(3800)
				pve.updateSpawnBoss()
				assert.equal(1, spawned)
			end
		end)
	end)

	it("never comes in a mode that has none", function()
		newGame({
			config = function(config)
				for _, row in pairs(config.difficultyParameters) do
					row.queenName, row.queenStagger = nil, nil
				end
				config.queenName, config.queenStagger, config.bossRules = nil, nil, nil
			end,
		})
		pve.bossAnger = 100
		game:runTo(200)
		assert.equal(0, pve.nSpawnedBosses)
		assert.equal(0, game.rulesParams.raptorQueenHealth)
	end)
end)

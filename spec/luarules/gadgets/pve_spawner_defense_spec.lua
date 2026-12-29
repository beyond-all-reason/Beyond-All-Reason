local lfs = require("lfs")

local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local base64 = require("common/luaUtilities/base64")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local UNITS = PveSupport.defs()
local RAPTOR = "raptor_land_swarmer_basic_t2_v1"
local HIVE = "raptor_hive"
local QUEEN = "raptor_queen_epic"

describe("pve spawner gadget", function()
	describe("runs", function()
		it("raptor and scavenger games", function()
			for _, modeName in ipairs({ "raptors", "scavengers" }) do
				local game = PveSupport.newWorld(modeName)
				assert.is_not_false(game:load())
				assert.is_function(game.gadget.GameFrame)
				assert.equal("PvE Spawner Defense", game.gadget:GetInfo().name)
				assert.equal(PVE_TEAM, game.pve.pveTeamID)
				assert.equal(modeName, game.pve.names.name)
			end
		end)

		it("as the only spawner, and not with two modes at once or with none", function()
			local spawners = {}
			for name in lfs.dir("luarules/gadgets") do
				if name:find("spawner_defense") then
					spawners[#spawners + 1] = "luarules/gadgets/" .. name
				end
			end
			for _, case in ipairs({
				{ raptors = true, scavengers = false, spawner = PveSupport.GADGET },
				{ raptors = false, scavengers = true, spawner = PveSupport.GADGET },
				{ raptors = true, scavengers = true },
				{ raptors = false, scavengers = false },
			}) do
				-- pve_rework chose the spawner once, a start script can still have it
				for _, oldKey in ipairs({ false, "0", "1" }) do
					for _, isSynced in ipairs({ true, false }) do
						local options = setmetatable(
							{ pve_rework = oldKey or nil },
							{ __index = PveSpawner.modOptions() }
						)
						local env = PveSupport.newWorld(case.scavengers and "scavengers" or "raptors", {
							gametypes = { IsRaptors = case.raptors, IsScavengers = case.scavengers },
							engine = {
								GetModOptions = function()
									return options
								end,
							},
						}).env
						env.gl = {}
						env.gadgetHandler.IsSyncedCode = function()
							return isSynced
						end
						local running = {}
						for _, path in ipairs(spawners) do
							env.gadget = {}
							if SpecEnv.include(env, path) ~= false then
								running[#running + 1] = path
								assert.is_function(env.gadget[isSynced and "GameFrame" or "Initialize"])
							end
						end
						local where = ("raptors %s, scavengers %s, key %s, synced %s"):format(
							tostring(case.raptors),
							tostring(case.scavengers),
							tostring(oldKey),
							tostring(isSynced)
						)
						assert.same({ case.spawner }, running, where)
					end
				end
			end
		end)

		it("not in a game with two modes, and says so", function()
			local logged = {}
			local game = PveSupport.newWorld("raptors", {
				gametypes = { IsScavengers = true },
				engine = {
					Log = function(section, level)
						logged[#logged + 1] = { section, level }
					end,
				},
			})
			assert.is_false(game:load())
			assert.same({ { "PvE Spawner Defense", game.env.LOG.WARNING } }, logged)
		end)
	end)

	local loaded = {}
	for _, file in ipairs({ "units", "squads", "anger", "burrows", "waves", "boss", "behaviours", "debug" }) do
		loaded[#loaded + 1] = file
		local files = { unpack(loaded) }
		it("gets every declared function from " .. file .. ".lua, which loads without the files after it", function()
			local pve = PveSupport.newGame("raptors", { files = files }).pve
			for _, name in ipairs(PveSupport.declaredFunctions(file)) do
				assert.is_function(pve[name], name)
			end
		end)
	end

	it("orders, creates and destroys units in units.lua alone", function()
		local ENGINE_CALLS = { "GiveOrder%w*", "CreateUnit", "DestroyUnit", "TransferUnit" }
		local files = { PveSupport.GADGET, "luarules/pve/modes/raptors.lua", "luarules/pve/modes/scavengers.lua" }
		for _, file in ipairs({ "units", "squads", "anger", "burrows", "waves", "boss", "behaviours", "debug" }) do
			files[#files + 1] = "luarules/pve/" .. file .. ".lua"
		end
		for _, path in ipairs(files) do
			local file = assert(io.open(path, "r"))
			local source = file:read("*a")
			file:close()
			for _, name in ipairs(ENGINE_CALLS) do
				local call = source:match("Spring%." .. name)
				assert.is_true(not call or path == "luarules/pve/units.lua", path .. ": " .. tostring(call))
			end
		end
	end)

	it("publishes the rules params of the interface before the first frame", function()
		local function assertPublished(modeName, options, expected)
			local game = PveSupport.newWorld(modeName, { options = options })
			game:load()
			local count = 0
			for name, value in pairs(expected) do
				count = count + 1
				assert.is_number(game.rulesParams[name], name)
				assert.near(value, game.rulesParams[name], 0.001, name)
			end
			assert.equal(count, table.count(game.rulesParams))
		end
		assertPublished(
			"raptors",
			{ raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_queentimemult = 0.1 },
			{
				raptorQueenTime = 4 * 6 + 30 * 6,
				raptorGracePeriod = 4 * 6,
				raptorDifficulty = 6,
				RaptorQueenAngerGain_Base = 100 / (30 * 6),
				raptorQueenAnger = 0,
				raptorTechAnger = 0,
				RaptorQueenAngerGain_Aggression = 0,
				RaptorQueenAngerGain_Eco = 0,
				BossFightStarted = 0,
			}
		)
		assertPublished( -- 180 s and 55 minutes in its settings
			"scavengers",
			{ scav_difficulty = "normal", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 },
			{
				scavBossTime = 18 + 55 * 6,
				scavGracePeriod = 18,
				scavDifficulty = 3,
				ScavBossAngerGain_Base = 100 / (55 * 6),
				scavBossAnger = 0,
				scavTechAnger = 0,
				ScavBossAngerGain_Aggression = 0,
				ScavBossAngerGain_Eco = 0,
				BossFightStarted = 0,
			}
		)
	end)

	it("runs a scavenger game to its boss and its end", function()
		local game = PveSupport.newGame("scavengers", {
			options = { scav_difficulty = "epic", scav_graceperiodmult = 0.1, scav_bosstimemult = 0.1 },
		})
		local pve = game.pve
		for i = 1, 6 do
			game:createUnit("armsolar", 300 * i, 900, PLAYER_TEAM)
		end
		while not next(pve.bossIDs) and game.frame < 12000 do
			game:runTo(game.frame + 30)
		end
		local bossID = assert(next(pve.bossIDs), "no boss came")
		assert.equal("scavengerbossv5_scav", game.units[bossID].def.name)
		assert.is_true(pve.burrows[bossID])
		local seen = {}
		for _, event in ipairs(game.events) do
			if event[1] == "ScavEvent" then
				seen[event[2]] = true
			end
		end
		assert.is_true(seen.burrowSpawn and seen.firstWave and seen.wave and seen.boss)
		game:runTo(game.frame + 60)
		game:destroyUnit(bossID, game.commanderID)
		assert.is_true(game.deadTeams[PVE_TEAM])
		assert.is_nil(game.deadTeams[PLAYER_TEAM])
	end)

	describe("whole game", function()
		local OPTIONS = {
			raptor_difficulty = "epic",
			raptor_graceperiodmult = 0.1,
			raptor_queentimemult = 0.1,
			raptor_firstwavesboost = 1,
			scav_difficulty = "epic",
			scav_graceperiodmult = 0.1,
			scav_bosstimemult = 0.1,
		}
		local game ---@type PveGame
		local pve ---@type PveContext

		local function start(changes, engine, modeName)
			local options = table.copy(OPTIONS)
			table.mergeInPlace(options, changes or {})
			game = PveSupport.newGame(modeName or "raptors", { options = options, engine = engine })
			pve = game.pve
			for i = 1, 6 do
				game:createUnit("armsolar", 300 * i, 900, PLAYER_TEAM)
			end
		end

		local function runToBoss()
			local limit = game.frame + 12000
			while pve.nSpawnedBosses < pve.nTotalBosses and game.frame < limit do
				game:runTo(game.frame + 30)
			end
			return assert(next(pve.bossIDs), "no boss came")
		end

		local function eventsOf(from)
			local seen = {}
			for i = from, #game.events do
				seen[game.events[i][2]] = true
			end
			return seen
		end

		for _, modeName in ipairs({ "raptors", "scavengers" }) do
			it("of " .. modeName .. " has waves, bosses, and starts over three times with the next settings", function()
				start({ raptor_endless = true, scav_endless = true }, nil, modeName)
				local params, events = pve.names.rulesParams, pve.names.eventTypes
				for round = 1, 3 do
					local firstEvent, bossTime, bossCount = #game.events + 1, pve.bossSecond, pve.nTotalBosses
					runToBoss()
					assert.equal(1, game.rulesParams.BossFightStarted)
					local seen = eventsOf(firstEvent)
					-- a later round can be over before one of the burrows it starts with is gone
					local hasBurrows = seen.burrowSpawn or round > 1 and table.count(pve.burrows) > bossCount
					assert.is_true(seen[events.boss] and seen.wave and hasBurrows, "round " .. round)
					assert.equal(bossCount, table.count(pve.bossIDs))
					for _, bossID in ipairs(table.sortedKeys(pve.bossIDs)) do
						assert.equal(round, pve.endlessLoopCounter)
						assert.equal(pve.config.bossRules.isBurrow, pve.burrows[bossID] or false)
						game:destroyUnit(bossID, game.commanderID)
					end
					assert.is_false(pve.gameOver)
					-- a boss that is a burrow angers them as one, the last one for the next round
					local config = pve.config
					local anger = config.bossRules.isBurrow and config.angerBonus / config.spawnMultiplier or 0
					assert.near(anger, pve.playerAggression, 1e-6)
					assert.is_nil(next(pve.bossIDs))
					assert.equal(round + 1, pve.endlessLoopCounter)
					assert.equal(bossCount + pve.config.bossRules.extraPerLoop, pve.nTotalBosses)
					if params.bossesTotal then
						assert.equal(pve.nTotalBosses, game.rulesParams[params.bossesTotal])
					end
					for _, name in ipairs({ "bossFightStarted", "bossesKilled", "bossAnger", "techAnger" }) do
						assert.equal(0, game.rulesParams[params[name]], name)
					end
					assert.is_true(pve.bossSecond > game.frame / 30 and pve.bossSecond ~= bossTime)
					local epicHealthMod = pve.config.difficultyParameters[6].healthMod -- the last difficulty
					assert.near(epicHealthMod + 0.25 * round, pve.config.healthMod, 0.0001)
				end
			end)
		end

		it("gets angrier once for the death of a boss that is a beacon too, when another one is left", function()
			start({ scav_boss_count = 2 }, nil, "scavengers")
			local bossID = runToBoss()
			assert.equal(2, table.count(pve.bossIDs))
			local config = pve.config
			local aggression, maxXP = pve.playerAggression, config.maxXP
			game:destroyUnit(bossID, game.commanderID)
			assert.is_false(pve.gameOver)
			assert.near(aggression + config.angerBonus / config.spawnMultiplier, pve.playerAggression, 1e-6)
			assert.near(maxXP * 1.01, config.maxXP, 1e-6)
		end)

		it("ends with the last boss: teams die once, and nothing is spawned afterwards but its egg", function()
			local eggs = {}
			start(nil, {
				CreateFeature = function(name)
					eggs[#eggs + 1] = name
				end,
			})
			local bossID = runToBoss()
			game:runTo(game.frame + 60) -- no other egg waits
			local eggsBefore = #eggs
			game:destroyUnit(bossID, game.commanderID)
			assert.is_number(pve.gameOver)
			assert.is_true(game.deadTeams[PVE_TEAM])
			assert.is_nil(game.deadTeams[PLAYER_TEAM])
			local created, orders = #game.created, #game.orders
			game:runTo(game.frame + 600)
			assert.equal(created, #game.created)
			assert.equal(orders, #game.orders)
			assert.equal(eggsBefore + 1, #eggs)
			assert.is_truthy(eggs[#eggs]:find("raptor_egg_l_", 1, true))
		end)

		for _, modeName in ipairs({ "raptors", "scavengers" }) do
			it("of " .. modeName .. " goes on after a reload with what stands on the map", function()
				start({ raptor_endless = true, scav_endless = true }, nil, modeName)
				local bossID = runToBoss()
				local solar = game:createUnit("armsolar", 700, 1200, PLAYER_TEAM)
				local candidates = pve.captureCandidates and table.toSet(pve.captureCandidates.list)
				local burrows, mobileUnits = table.copy(pve.burrows), table.toSet(pve.mobileUnits.list)
				assert.is_true(next(burrows) ~= nil and next(mobileUnits) ~= nil)
				game:reload()
				pve = game.pve
				assert.same(burrows, pve.burrows)
				assert.same(candidates, pve.captureCandidates and table.toSet(pve.captureCandidates.list))
				assert.same(mobileUnits, table.toSet(pve.mobileUnits.list))
				assert.same({ [bossID] = true }, pve.bossIDs)
				assert.equal(1, pve.nSpawnedBosses)
				assert.equal(1, pve.limitTeamCount)
				local targets = {}
				for _ = 1, 200 do
					targets[select(4, pve.getRandomEnemyPos())] = true
				end
				assert.is_true(targets[solar])

				for unitID in pairs(mobileUnits) do
					game.units[unitID].commands = 0
				end
				local created = #game.created
				game:runTo(game.frame + 1800)
				assert.is_true(#game.created > created) -- waves go on
				assert.equal(1, pve.nSpawnedBosses)
				local alive = 0
				for unitID in pairs(mobileUnits) do
					local unit = game.units[unitID]
					if unit then
						alive = alive + 1
						assert.is_true(unit.commands > 0, unit.def.name) -- they get orders again
					end
				end
				assert.is_true(alive > 10)
			end)
		end

		it("needs the death of every boss that it finds after a reload", function()
			start({ raptor_endless = true })
			local first = runToBoss()
			local second = game:createUnit("raptor_queen_epic", 3000, 3000, PVE_TEAM) -- with cheats
			game:reload()
			pve = game.pve
			assert.same({ [first] = true, [second] = true }, pve.bossIDs)
			game:runTo(game.frame + 60)
			game:destroyUnit(first, game.commanderID)
			assert.equal(1, pve.endlessLoopCounter)
			assert.equal(1, game.rulesParams.BossFightStarted)
			game:runTo(game.frame + 60)
			game:destroyUnit(second, game.commanderID)
			assert.equal(2, pve.endlessLoopCounter)
			assert.equal(0, game.rulesParams.BossFightStarted)
			game:runTo(game.frame + 60)
		end)

		it("does not count a hive or a boss that dies on its creation", function()
			start()
			local unitCreated, stillborn = game.gadget.UnitCreated, {}
			game.gadget.UnitCreated = function(self, unitID, unitDefID, unitTeam)
				unitCreated(self, unitID, unitDefID, unitTeam)
				local name = UNITS.byID[unitDefID].name
				if (name == HIVE or name == QUEEN) and not stillborn[name] then
					stillborn[name] = true
					game:destroyUnit(unitID)
				end
			end
			game:runTo(600)
			assert.is_true(stillborn[HIVE])
			local hiveCount = #game:unitsOf(PVE_TEAM, UNITS.byName[HIVE].id)
			assert.is_true(hiveCount > 0)
			assert.equal(hiveCount, game.rulesParams.raptor_hiveCount)
			local bossID = runToBoss()
			assert.is_true(stillborn[QUEEN])
			assert.equal(1, pve.nSpawnedBosses)
			game:destroyUnit(bossID, game.commanderID)
			assert.equal(1, game.rulesParams.raptorQueensKilled)
			assert.is_true(game.deadTeams[PVE_TEAM])
		end)

		it("puts a boss without a burrow into the start box, a polygon here, and out of sight when it can", function()
			local boxes = '{"startboxes":[{"poly":[{"x":0,"y":0},{"x":80,"y":200}]},'
				.. '{"poly":[{"x":100,"y":0},{"x":200,"y":0},{"x":100,"y":200}]}]}'
			for _, case in ipairs({ { seenTo = 1500, minZ = 1500 }, { seenTo = 4096, minZ = 0 } }) do
				start({ raptor_graceperiodmult = 1, mapmetadata_startbox_override = base64.Encode(boxes) }, {
					IsPosInLos = function(_, _, z, allyTeamID)
						return allyTeamID == PLAYER_TEAM and z < case.seenTo
					end,
				})
				pve.updateBurrows = function() end
				pve.nTotalBosses = 20
				game:runTo(1)
				for _ = 1, 20 do
					pve.SpawnBoss()
					game:runTo(game.frame + 20)
				end
				local bossIDs = game:unitsOf(PVE_TEAM, UNITS.byName[QUEEN].id)
				assert.equal(20, #bossIDs)
				for _, bossID in ipairs(bossIDs) do
					local place = game.created[bossID]
					assert.is_true(place.x >= 2048 and place.x <= 4096 - place.z / 2 and place.z >= case.minZ)
				end
			end
		end)

		it("reads the start box, also after a reload", function()
			for _, hasBox in ipairs({ true, false }) do
				game = PveSupport.newGame("raptors", {
					engine = {
						GetAllyTeamStartBox = function()
							return 0, 0, hasBox and 2048 or 4096, hasBox and 2048 or 4096
						end,
					},
				})
				local spawnType = hasBox and "initialbox" or "avoid"
				assert.equal(spawnType, game.pve.config.burrowSpawnType)
				game:runTo(10)
				game:reload()
				assert.equal(spawnType, game.pve.config.burrowSpawnType)
			end
		end)

		it("follows the player teams that die as far as the settings say", function()
			local CASES = {
				{ mode = "raptors", waves = 0, limits = 1 },
				{ mode = "raptors", waves = 1, limits = 1 },
				{ mode = "scavengers", waves = 0, limits = 1 },
			}
			for _, scaling in ipairs(CASES) do
				local TEAMS = { 0, 1, 2, 3, 4 } -- 1 is the PvE team, 2 is Gaia
				game = PveSupport.newGame(scaling.mode, {
					options = OPTIONS,
					config = function(config)
						config.teamDeathScaling = scaling
					end,
					engine = {
						GetTeamList = function(allyTeamID)
							return allyTeamID and { allyTeamID } or TEAMS
						end,
					},
				})
				pve = game.pve
				local waveSize, minWaveSize = pve.maxWaveSize, pve.minWaveSize
				game:callin("TeamDied", 4)
				local perTeam = pve.config.perPlayerMultiplier
				local expected = scaling.waves == 1 and (1 - perTeam + 2 * perTeam) / (1 - perTeam + 3 * perTeam) or 1
				assert.near(expected, pve.maxWaveSize / waveSize, 0.0001)
				assert.near(expected, pve.minWaveSize / minWaveSize, 0.0001)
				assert.equal(2, pve.limitTeamCount)
			end
		end)
	end)

	it("writes the params and events of the mode, and nothing for names it does not have", function()
		local game = PveSupport.newGame("raptors", { files = {} })
		local pve = game.pve
		pve.setRulesParam("burrowCount", 4)
		pve.setRulesParam("bossesTotal", 5)
		pve.setRulesParam("bossStaggerActive", false)
		assert.same({ raptor_hiveCount = 4, raptorQueenStaggerActive = false }, game.rulesParams)
		pve.sendEvent("boss")
		pve.sendEvent("wave", 12)
		assert.same({ "RaptorEvent", "queen" }, { unpack(game.events[1]) })
		assert.same({ "RaptorEvent", "wave", 12 }, { unpack(game.events[2]) })
	end)

	describe("settings", function()
		local MODE_ROW = VFS.Include("common/pve_modes.lua")[1]

		it("have their neutral names, also in every difficulty and turret", function()
			local raw = PveSpawner.loadConfig("raptor", UNITS)
			local config = PveSupport.newGame("raptors", { files = {} }).pve.config
			assert.equal(raw.queenTime, config.bossTime)
			assert.equal(raw.gracePeriod, config.gracePeriodInitial)
			assert.equal(#raw.difficultyParameters, #config.difficultyParameters)
			for i, row in ipairs(config.difficultyParameters) do
				for name, value in pairs(raw.difficultyParameters[i]) do
					assert.same(value, row[MODE_ROW.configNames[name] or name], name)
				end
				for name in pairs(MODE_ROW.configNames) do
					assert.is_nil(row[name], name)
				end
			end
			local count = 0
			for name, turret in pairs(config.turrets) do
				count = count + 1
				assert.equal(raw.raptorTurrets[name].minQueenAnger, turret.minAnger)
				assert.equal(raw.raptorTurrets[name].maxQueenAnger, turret.maxAnger)
				assert.is_nil(turret.minQueenAnger or turret.maxQueenAnger)
			end
			assert.equal(table.count(raw.raptorTurrets), count)
			assert.equal(53, #config.squadPools.basic)
			assert.has_error(function()
				return config.queenName
			end)
		end)

		it("give every unit the last role that names it", function()
			local kamikaze = UNITS.byName.raptor_land_kamikaze_basic_t2_v1.id
			local flyer = UNITS.byName.raptor_air_kamikaze_basic_t2_v1.id
			local config = PveSupport.newGame("raptors", {
				files = {},
				config = function(config)
					config.squadRoles = {
						{ name = "raid" },
						{ name = "kamikaze", units = config.raptorBehaviours.KAMIKAZE },
						{ name = "aircraft", units = "canFly" },
					}
				end,
			}).pve.config
			assert.equal("raid", config.roleByName.raid.name)
			assert.equal("kamikaze", config.roleOfDef[kamikaze].name)
			assert.equal("aircraft", config.roleOfDef[flyer].name)
			assert.is_nil(config.roleOfDef[UNITS.byName[RAPTOR].id])
		end)
	end)

	it("calls its parts in the order of the frame", function()
		local game = PveSupport.newGame("raptors", { files = {} })
		local pve, calls = game.pve, {}
		local EACH_SECOND = {
			"updateAnger",
			"updateSpawnBoss",
			"updateBossHealth",
			"updateBurrows",
			"tryWave",
			"updateSpawnBox",
			"SpawnMinions",
		}
		local BEFORE = { "mode", "announceFirstWave" }
		local AFTER = { "manageAllSquads", "updateIdleUnits", "searchPositions", "killQueued", "SpawnFromQueue" }
		for _, names in ipairs({ EACH_SECOND, BEFORE, AFTER, { "spawnCreepStructuresWave", "orderUnit" } }) do
			for _, name in ipairs(names) do
				local function record()
					calls[#calls + 1] = name
				end
				if name == "mode" then
					pve.mode.GameFrame = record
				else
					pve[name] = record
				end
			end
		end
		local WorkQueue = VFS.Include("luarules/gadgets/include/work_queue.lua")
		local function framesCalls(frame)
			game:runTo(frame - 1)
			calls = {}
			WorkQueue.push(pve.deathQueue, 1)
			WorkQueue.push(pve.orderQueue, 1)
			game:runTo(frame)
			return calls
		end
		local function joined(...)
			local all = {}
			for _, names in ipairs({ ... }) do
				table.append(all, names)
			end
			return all
		end
		local LAST = { "orderUnit" }
		local TURRETS = { "spawnCreepStructuresWave" }

		assert.same(joined(BEFORE, AFTER, LAST), framesCalls(100))
		assert.same(joined(BEFORE, EACH_SECOND, AFTER, LAST), framesCalls(106))
		pve.turretWaveRequested = true
		assert.same(joined(BEFORE, TURRETS, AFTER, LAST), framesCalls(110))
		pve.turretWaveRequested = false
		pve.turretInterval = 450
		assert.same(joined(BEFORE, AFTER, LAST), framesCalls(900))
		assert.same(joined(BEFORE, TURRETS, AFTER, LAST), framesCalls(1350))

		game:callin("GameOver")
		assert.equal(1350, pve.gameOver)
		assert.same({ "mode" }, framesCalls(1366))
	end)

	it("counts the game time on from what was skipped", function()
		local game = PveSupport.newGame("raptors", { files = {} })
		game:runTo(60)
		assert.equal(2, game.pve.gameSeconds)
		game.pve.timeOffset = 120
		game:runTo(90)
		assert.equal(90, game.pve.frame)
		assert.equal(123, game.pve.gameSeconds)
	end)

	describe("unit that dies", function()
		local game ---@type PveGame
		local pve ---@type PveContext
		local calls ---@type table[]

		before_each(function()
			game = PveSupport.newGame("raptors", { files = {} })
			pve, calls = game.pve, {}
			local function record(name)
				return function(unitID)
					calls[#calls + 1] = { name, unitID, pve.burrows[unitID] ~= nil }
				end
			end
			pve.mode.onUnitDestroyed = record("mode")
			for _, name in ipairs({ "onPveUnitDestroyed", "leaveSquad", "onBossDestroyed" }) do
				pve[name] = record(name)
			end
			pve.onBurrowDestroyed = function()
				calls[#calls + 1] = { "onBurrowDestroyed" }
			end
			pve.forgetBurrow = function(unitID)
				calls[#calls + 1] = { "forgetBurrow", unitID, true }
				pve.burrows[unitID] = nil
			end
		end)

		it("is told to every part, and forgotten before the last boss ends the game", function()
			local hive = game:createUnit(HIVE, 2000, 2000, PVE_TEAM)
			pve.burrows[hive] = true
			game:destroyUnit(hive, game.commanderID)
			local queen = game:createUnit(QUEEN, 2000, 2000, PVE_TEAM)
			pve.burrows[queen], pve.bossIDs[queen] = true, true -- as in a mode whose boss is a burrow
			game:destroyUnit(queen, game.commanderID)
			assert.same({
				{ "mode", hive, true },
				{ "onPveUnitDestroyed", hive, true },
				{ "onBurrowDestroyed" },
				{ "leaveSquad", hive, true },
				{ "forgetBurrow", hive, true },
				{ "mode", queen, true },
				{ "onPveUnitDestroyed", queen, true },
				{ "leaveSquad", queen, true },
				{ "forgetBurrow", queen, true },
				{ "onBossDestroyed", queen, false },
			}, calls)
		end)

		it("concerns the mode after the end of the game too", function()
			pve.gameOver = 5
			local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
			game:destroyUnit(raptor)
			assert.same({
				{ "mode", raptor, false },
				{ "onPveUnitDestroyed", raptor, false },
				{ "leaveSquad", raptor, false },
			}, calls)
		end)

		it("is only forgotten when it was a player's, unless it was a boss once", function()
			local queen = game:createUnit("raptor_queen_epic", 2000, 2000, PVE_TEAM)
			pve.bossIDs[queen] = true
			game:transferUnit(queen, PLAYER_TEAM)
			calls = {}
			game:destroyUnit(game.commanderID)
			game:destroyUnit(queen)
			assert.same({
				{ "leaveSquad", game.commanderID, false },
				{ "leaveSquad", queen, false },
				{ "onBossDestroyed", queen, false },
			}, calls)
		end)
	end)

	it("tells its parts about hits that concern the PvE team, and about every hit on a boss", function()
		local game = PveSupport.newGame("raptors", { files = {} })
		local pve, calls = game.pve, {}
		for _, name in ipairs({ "onUnitDamaged", "onUnitFought", "onBossDamaged" }) do
			pve[name] = function(...)
				calls[#calls + 1] = { name, ... }
			end
		end
		local raptor = game:createUnit(RAPTOR, 2000, 2000, PVE_TEAM)
		local queen = game:createUnit("raptor_queen_epic", 2000, 2000, PVE_TEAM)
		local tank = game:createUnit("armpw", 2000, 2000, PLAYER_TEAM)
		pve.bossIDs[queen] = true
		local function hit(unitID, attackerID)
			calls = {}
			local unit, attacker = game.units[unitID], game.units[attackerID]
			game:callin(
				"UnitDamaged",
				unitID,
				unit.def.id,
				unit.team,
				50,
				false,
				3,
				-1,
				attackerID,
				attacker.def.id,
				attacker.team
			)
			return calls
		end
		local function reactions(unitID, attackerID)
			local unit, attacker = game.units[unitID], game.units[attackerID]
			return { "onUnitDamaged", unitID, unit.def.id, unit.team, attackerID, attacker.def.id, attacker.team }, {
				"onUnitFought",
				unitID,
				attackerID,
			}
		end

		assert.same({ reactions(raptor, tank) }, hit(raptor, tank))
		assert.same({ reactions(tank, raptor) }, hit(tank, raptor))
		assert.same({}, hit(tank, game.commanderID))
		local reaction, fight = reactions(queen, tank)
		assert.same({ reaction, fight, { "onBossDamaged", queen, 50, PLAYER_TEAM } }, hit(queen, tank))
		game:transferUnit(queen, PLAYER_TEAM)
		assert.same({ { "onBossDamaged", queen, 50, PLAYER_TEAM } }, hit(queen, tank))
	end)

	it("lets a mode define only the functions that context.lua declares", function()
		local mode = PveSupport.newGame("raptors").pve.mode -- an unknown one in its file stops the load
		assert.is_function(mode.onUnitDestroyed)
		assert.has_error(function()
			mode.onUnitDied = function() end
		end)
	end)

	it("refuses units for the PvE team in the modes that say so", function()
		local game = PveSupport.newGame("raptors", { files = { "modes/raptors" } })
		assert.is_true(game.pve.mode.refuseTransfers)
		assert.is_false(game.gadget:AllowUnitTransfer(1, 1, PLAYER_TEAM, PVE_TEAM))
		assert.is_true(game.gadget:AllowUnitTransfer(1, 1, PVE_TEAM, PLAYER_TEAM))
		game:transferUnit(game.commanderID, PVE_TEAM)
		assert.equal(PLAYER_TEAM, game.units[game.commanderID].team)
		assert.is_nil(PveSupport.newGame("raptors", { files = {} }).gadget.AllowUnitTransfer)
	end)

	it("removes its start units and the other teams of its ally team at the start", function()
		local OTHER_AI, LUA_AI, killed, assigned = 7, 9, {}, {}
		local game = PveSupport.newGame("raptors", {
			files = {},
			engine = {
				GetTeamList = function(allyTeamID)
					return allyTeamID == PVE_TEAM and { PVE_TEAM, OTHER_AI, 8, LUA_AI }
						or allyTeamID and { allyTeamID }
						or { 0, 1, 2 }
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, teamID == PVE_TEAM or teamID == OTHER_AI, "", teamID > 2 and 1 or teamID, 1
				end,
				GetTeamLuaAI = function(teamID)
					return teamID == PVE_TEAM and "RaptorsAI" or teamID == LUA_AI and "SimpleAI" or nil
				end,
				GetPlayerList = function()
					return { 0, 1, 2 }
				end,
				GetPlayerInfo = function(playerID)
					if playerID == 1 then -- plays beside the PvE team
						return "ally", true, false, 8, PVE_TEAM
					end
					return "player", true, playerID == 2, PLAYER_TEAM, playerID == 2 and PVE_TEAM or PLAYER_TEAM
				end,
				AssignPlayerToTeam = function(playerID, teamID)
					assigned[playerID] = teamID
				end,
				KillTeam = function(teamID)
					killed[#killed + 1] = teamID
				end,
			},
		})
		local units = {}
		for i, teamID in ipairs({ PVE_TEAM, OTHER_AI, 8, LUA_AI }) do
			units[i] = game:createUnit("armcom", 3000, 1000 * i, teamID)
		end
		game:runTo(1)
		assert.same({ [1] = PVE_TEAM }, assigned)
		table.sort(killed)
		assert.same({ OTHER_AI, 8, LUA_AI }, killed)
		for _, unitID in ipairs(units) do
			assert.is_true(game.units[unitID].isDead)
			assert.same({ selfDestruct = false, reclaimed = true }, game.kills[unitID]) -- without an explosion
		end
		assert.is_nil(game.units[game.commanderID].isDead)
	end)

	for modeName, event in pairs({ raptors = "RaptorEvent", scavengers = "ScavEvent" }) do
		describe("events of " .. modeName, function()
			local gadget ---@type table
			local relay ---@type function
			local received, widgetListens, removed

			before_each(function()
				local game = PveSupport.newWorld(modeName)
				local env = game.env
				received, widgetListens = {}, true
				env.gl = {}
				env.gadgetHandler = {
					IsSyncedCode = function()
						return false
					end,
					AddSyncAction = function(_, name, action)
						assert.equal(event, name)
						relay = action
					end,
					RemoveSyncAction = function(_, name)
						removed = name
					end,
				}
				env.Script = {
					LuaUI = setmetatable({}, {
						__call = function(_, name)
							return name == event and widgetListens
						end,
						__index = function(_, name)
							assert(name == event and widgetListens, "no widget has this callin")
							return function(payload)
								received[#received + 1] = payload
							end
						end,
					}),
				}
				assert.is_not_false(game:load())
				gadget = game.gadget
				gadget:Initialize()
			end)

			it("reach the widgets that listen for them", function()
				relay(event, "wave", 12)
				relay(event, "bossResistance", 34, 2)
				widgetListens = false
				relay(event, "firstWave")
				assert.same({
					{ type = "wave", number = 12 },
					{ type = "bossResistance", number = 34, tech = 2 },
				}, received)
				gadget:Shutdown()
				assert.equal(event, removed)
			end)
		end)
	end

	it("gives raptors a hue of their own, and no other units", function()
		local game = PveSupport.newWorld("raptors")
		local env = game.env
		local shifts = {}
		env.gl = {
			SetUnitBufferUniforms = function(unitID, shift, offset)
				assert.equal(8, offset)
				shifts[unitID] = { unpack(shift) }
			end,
		}
		env.gadgetHandler.IsSyncedCode = function()
			return false
		end
		game:load()
		game.gadget:UnitCreated(5, UNITS.byName[RAPTOR].id, PVE_TEAM)
		game.gadget:UnitCreated(6, UNITS.byName.armpw.id, PLAYER_TEAM)
		assert.is_nil(shifts[6])
		assert.equal(3, #shifts[5])
		for i, limit in ipairs({ 0.01, 0.02, 0.02 }) do
			assert.is_true(math.abs(shifts[5][i]) <= limit + 1e-6)
		end
	end)
end)

local PveSupport = VFS.Include("spec/luarules/pve/support.lua")

local PLAYER_TEAM, PVE_TEAM = PveSupport.PLAYER_TEAM, PveSupport.PVE_TEAM
local UNITS = PveSupport.defs()
local HIVE = "raptor_hive"
local MATRIARCH, QUEEN = "raptor_matriarch_basic", "raptor_queen_epic"
local SWARMER, HEALER = "raptor_land_swarmer_basic_t2_v1", "raptor_land_swarmer_heal_t2_v1"
local FLYER, ARTILLERY = "raptor_air_fighter_basic_t2_v1", "raptor_allterrain_arty_basic_t2_v1"
local FLYING_ARTILLERY = "raptor_air_bomber_basic_t2_v1"
local EPIC = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1 }
local GRACE_END = 24 -- seconds

local function idOf(name)
	return UNITS.byName[name].id
end

describe("pve waves", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local hiveID ---@type integer
	local squads ---@type table<integer, { units: integer[], role: string|nil, frame: integer, finished: integer|nil }>
	local lifeLosses ---@type integer[] frames

	local function addHive(world, x, z)
		return world:createUnit(HIVE, x or 3000, z or 3000, PVE_TEAM)
	end

	-- What squads.lua and burrows.lua do, as far as waves.lua can see it.
	local function addStandIns()
		squads, lifeLosses = {}, {}
		pve.createSquad = function(newSquad)
			assert(newSquad.isFilling)
			squads[#squads + 1] = { units = { unpack(newSquad.units) }, role = newSquad.role, frame = game.frame }
			return #squads
		end
		pve.addToSquad = function(squadID, unitID)
			assert(not squads[squadID].finished, "a unit joins a finished squad")
			table.insert(squads[squadID].units, unitID)
		end
		pve.finishSquad = function(squadID)
			assert(not squads[squadID].finished, "finished twice")
			squads[squadID].finished = game.frame
		end
		pve.leaveSquad = function(unitID)
			for _, squad in ipairs(squads) do
				table.removeFirst(squad.units, unitID)
			end
		end
		pve.squadManagerKillerLoop = function()
			lifeLosses[#lifeLosses + 1] = game.frame
		end
		pve.forgetBurrow = function(unitID)
			pve.burrows[unitID] = nil
		end
	end

	-- A game with one hive, in which only what the specs call sends something.
	local function newGame(setup)
		setup = setup or {}
		setup.files = { "waves" }
		setup.options = setup.options or EPIC
		game = PveSupport.newGame("raptors", setup)
		game.maxUnits = 100000
		pve = game.pve
		addStandIns()
		game:runTo(1) -- the start units are gone
		hiveID = addHive(game)
		pve.burrows[hiveID] = true
	end

	local function squadOf(unitName, count)
		local units = { { unit = unitName, count = count or 1 } }
		return { { minAnger = 0, maxAnger = 1000, weight = 1, units = units } }
	end

	-- Nothing random but the kind of the squads, one kind of unit in each pool.
	local function newSimpleGame(adjust, engine)
		newGame({
			engine = engine,
			config = function(config)
				config.spawnChance = 1
				config.waveTypes = {}
				config.squadSpawnOptionsTable = {
					basic = squadOf(SWARMER),
					basicAir = squadOf(FLYER),
					special = squadOf(ARTILLERY),
					specialAir = squadOf(FLYING_ARTILLERY),
					healer = squadOf(HEALER),
				}
				if adjust then
					adjust(config)
				end
			end,
		})
		pve.waveParameters.waveTechAnger, pve.techAnger = 50, 50
	end

	local function setPercentages(special, air)
		pve.config.waveRules.defaultWave = {
			waveSpecialPercentage = special,
			waveAirPercentage = air,
			waveSizeMultiplier = 1,
			waveTimeMultiplier = 1,
		}
	end

	---The squads that wait for their creation as lists of unit names, which are then forgotten.
	---@return table<integer, string[]>
	local function takeQueue()
		local taken = {}
		for i = pve.spawnQueueIndex, #pve.spawnQueue do
			local entry = pve.spawnQueue[i]
			local names = {}
			for j, unitDefID in ipairs(entry.units) do
				names[j] = UNITS.byID[unitDefID].name
			end
			taken[#taken + 1] = names
		end
		pve.clearSpawnQueue()
		return taken
	end

	local function countUnits(queue)
		local counts = {}
		for _, names in ipairs(queue) do
			for _, name in ipairs(names) do
				counts[name] = (counts[name] or 0) + 1
			end
		end
		return counts
	end

	-- Everything the hives send, in the order of its creation.
	local function spawned(world)
		local units = {}
		for unitID, unit in ipairs((world or game).created) do
			if unit.team == PVE_TEAM and unit.name ~= HIVE then
				units[#units + 1] = { id = unitID, frame = unit.frame, name = unit.name }
			end
		end
		return units
	end

	local function idsOf(units, from, to)
		local ids = {}
		for i = from, to do
			ids[#ids + 1] = units[i].id
		end
		return ids
	end

	local function eventFrames(world, eventType)
		local frames, numbers = {}, {}
		for _, event in ipairs(world.events) do
			if event[2] == eventType then
				frames[#frames + 1], numbers[#numbers + 1] = event.frame, event[3]
			end
		end
		return frames, numbers
	end

	describe("in creation", function()
		before_each(function()
			newGame()
		end)

		it("come two units per frame, each in its squad at once", function()
			local count = pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			assert.is_true(count > 20)
			for i = 1, count do
				if i % 2 == 1 then
					game:runTo(game.frame + 1)
				end
				assert.equal(math.min(i + i % 2, count), #squads[1].units)
			end
			assert.equal(game.frame, squads[1].finished)
			assert.same(idsOf(spawned(), 1, count), squads[1].units)
			assert.equal(0, pve.spawnPending)
			assert.is_nil(pve.spawnQueue[pve.spawnQueueIndex])
		end)

		it("get experience", function()
			local experienced = {}
			pve.setPveXP = function(unitID)
				experienced[#experienced + 1] = unitID
			end
			pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 10)
			game:runTo(20)
			assert.same(squads[1].units, experienced)
		end)

		it("are one squad for each that was queued, with the role of its units", function()
			local expected = {}
			for _, name in ipairs({ HEALER, SWARMER, FLYER, SWARMER, ARTILLERY }) do
				expected[#expected + 1] = { name = name, count = pve.SpawnRandomOffWaveSquad(hiveID, name, 7) }
			end
			local units = { { unit = SWARMER, count = 1 }, { unit = HEALER, count = 1 }, { unit = SWARMER, count = 1 } }
			assert.equal(3, pve.queueSquad(hiveID, { units = units }))
			assert.equal(6, #pve.spawnQueue)
			local pending = 3
			for _, squad in ipairs(expected) do
				pending = pending + squad.count
			end
			assert.equal(pending, pve.spawnPending)

			game:runTo(100)
			assert.equal(6, #squads)
			local roles = {}
			for i, squad in ipairs(squads) do
				roles[i] = squad.role or "rolled"
				assert.is_number(squad.finished)
				if expected[i] then
					assert.equal(expected[i].count, #squad.units)
					for _, unitID in ipairs(squad.units) do
						assert.equal(expected[i].name, game.created[unitID].name)
					end
				end
			end
			assert.same({ "healer", "rolled", "aircraft", "rolled", "artillery", "healer" }, roles)
		end)

		it("have the role of their last unit that has one", function()
			local units = { { unit = HEALER, count = 1 }, { unit = FLYER, count = 1 }, { unit = SWARMER, count = 1 } }
			pve.queueSquad(hiveID, { units = units })
			units[1], units[2] = units[2], units[1]
			pve.queueSquad(hiveID, { units = units })
			assert.equal("aircraft", pve.spawnQueue[1].role)
			assert.equal("healer", pve.spawnQueue[2].role)
		end)

		it("are not queued when no whole unit is in them", function()
			assert.equal(0, pve.queueSquad(hiveID, { units = { { unit = SWARMER, count = 0.5 } } }))
			assert.is_nil(pve.spawnQueue[1])
		end)

		it("come within 200 frames as a big wave, and slowly again after it", function()
			newSimpleGame(function(config)
				config.squadSpawnOptionsTable.basic = squadOf(SWARMER, 1000)
				config.raptorSpawnRate = 1000
			end)
			setPercentages(0, 0)
			local count = pve.Wave()
			assert.equal(1001, count)
			game:runTo(game.frame + 1)
			assert.equal(6, pve.waveSpawnsPerFrame)
			game:runTo(game.frame + 199)
			assert.equal(count, #spawned())
			assert.equal(2, pve.waveSpawnsPerFrame)
		end)

		it("come within 200 frames beside the waves too, whatever is queued before the last ones came", function()
			newSimpleGame()
			local queuedIn, created = {}, 0 -- frame in which each unit was queued
			local function queue(count)
				for _ = 1, pve.queueSquad(hiveID, { units = { { unit = SWARMER, count = count } } }) do
					queuedIn[#queuedIn + 1] = game.frame
				end
			end
			local most = 0
			queue(900)
			for frame = 1, 700 do
				if frame == 150 or frame == 160 or frame == 300 then
					queue(500)
				end
				game:runTo(game.frame + 1)
				local before = created
				created = #spawned()
				most = math.max(most, created - before)
			end
			assert.equal(2400, created)
			for i, unit in ipairs(spawned()) do
				assert.is_true(unit.frame - queuedIn[i] <= 200, i)
			end
			assert.equal(6, most) -- 1100 are waiting when most do
			assert.equal(2, pve.waveSpawnsPerFrame)
		end)

		it("come two per frame while 400 or fewer are waiting", function()
			newSimpleGame()
			pve.queueSquad(hiveID, { units = { { unit = SWARMER, count = 400 } } })
			game:runTo(game.frame + 199)
			assert.equal(398, #spawned())
			game:runTo(game.frame + 1)
			assert.equal(400, #spawned())
		end)

		it("come within a third of the time to the next wave", function()
			newSimpleGame(function(config)
				config.squadSpawnOptionsTable.basic = squadOf(SWARMER, 449)
				config.raptorSpawnRate = 10 -- seconds
			end)
			setPercentages(0, 0)
			pve.config.waveRules.defaultWave.waveTimeMultiplier = 0.9
			assert.equal(450, pve.Wave())
			game:runTo(game.frame + 89)
			assert.is_true(#spawned() < 450)
			game:runTo(game.frame + 1)
			assert.equal(450, #spawned())
		end)

		it("stand near their burrow, on the map and where a unit has room", function()
			local tests = 0
			newGame({
				engine = {
					TestBuildOrder = function(unitDefID, x, _, _, facing)
						assert.equal(idOf("raptor_land_swarmer_basic_t4_v1"), unitDefID)
						assert.equal(1, facing)
						tests = tests + 1
						return x > 2990 and 2 or 0
					end,
				},
			})
			local square = pve.config.spawnSquare
			for _ = 1, 50 do
				local x, y, z = pve.getBurrowSpawnLoc(hiveID, idOf("raptor_land_swarmer_basic_t4_v1"))
				assert.is_true(x > 2990 and x < 3000 + 2 * square and math.abs(z - 3000) < 2 * square)
				assert.equal(100, y)
			end
			assert.is_true(tests > 60)
			assert.is_nil(pve.getBurrowSpawnLoc(99999, idOf(SWARMER)))
		end)

		it("stand where the probe unit of the mode has room, whatever they are", function()
			local probes = {}
			newGame({
				engine = {
					TestBuildOrder = function(unitDefID)
						probes[unitDefID] = true
						return 2
					end,
				},
			})
			pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 1)
			game:runTo(game.frame + 1)
			assert.equal(1, #spawned())
			assert.same({ [pve.config.behaviours.PROBE_UNIT] = true }, probes)
			assert.are_not.equal(idOf(SWARMER), pve.config.behaviours.PROBE_UNIT)
		end)

		it("take the last of 31 places when none is good", function()
			local tests = 0
			newGame({
				engine = {
					TestBuildOrder = function()
						tests = tests + 1
						return 0
					end,
				},
			})
			for _, corner in ipairs({ { 4090, 10 }, { 10, 4090 } }) do
				local cornerID = addHive(game, corner[1], corner[2])
				for _ = 1, 50 do
					local x, _, z = pve.getBurrowSpawnLoc(cornerID, idOf(SWARMER))
					assert.is_true(x > 0 and x < 4096 and z > 0 and z < 4096)
				end
			end
			assert.equal(100 * 31, tests)
		end)

		describe("whose squad ends early", function()
			local count, otherHiveID ---@type integer, integer

			before_each(function()
				count = pve.SpawnRandomOffWaveSquad(hiveID, HEALER, 60)
				assert.is_true(count > 10)
				otherHiveID = addHive(game, 2500, 2500)
				pve.burrows[otherHiveID] = true
				assert.equal(1, pve.SpawnRandomOffWaveSquad(otherHiveID, SWARMER, 1))
				game:runTo(game.frame + 3)
				assert.equal(6, #squads[1].units)
				assert.is_nil(squads[1].finished)
			end)

			local function assertNext()
				game:runTo(game.frame + 1)
				assert.equal(2, #squads)
				assert.equal(1, #squads[2].units)
				assert.is_nil(squads[2].role)
				assert.is_number(squads[1].finished)
				assert.is_number(squads[2].finished)
				assert.equal(0, pve.spawnPending)
				assert.is_nil(next(pve.spawnQueue))
			end

			it("keep it when their burrow dies", function()
				game:destroyUnit(hiveID)
				assertNext()
				assert.same(idsOf(spawned(), 1, 6), squads[1].units)
			end)

			it("keep it when their burrow is given away", function()
				game:transferUnit(hiveID, PLAYER_TEAM)
				assertNext()
				assert.equal(6, #squads[1].units)
			end)

			it("keep it when the first boss clears the queue", function()
				pve.clearSpawnQueue()
				assert.equal(game.frame, squads[1].finished)
				assert.equal(6, #squads[1].units)
				assert.equal(0, pve.spawnPending)
				assert.is_nil(next(pve.spawnQueue))
				pve.clearSpawnQueue() -- nothing is left to finish

				local escort = pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 5)
				game:runTo(game.frame + 10)
				assert.equal(2, #squads)
				assert.equal(escort, #squads[2].units)
				assert.equal(6, #squads[1].units)
			end)

			it("are counted out of the units that are still to come", function()
				local more = pve.SpawnRandomOffWaveSquad(otherHiveID, SWARMER, 20)
				game:destroyUnit(hiveID)
				game:runTo(game.frame + 1) -- the one of the second squad and one more
				assert.equal(more - 1, pve.spawnPending)
			end)

			it("leave nothing to the next squad when they all died", function()
				for _, unit in ipairs(spawned()) do
					game:destroyUnit(unit.id)
				end
				game:destroyUnit(hiveID)
				assertNext()
				assert.same({}, squads[1].units)
				assert.equal(SWARMER, game.created[squads[2].units[1]].name)
			end)
		end)

		it("are what fits under the unit cap, the others are dropped", function()
			game.maxUnits = 200 + 1 + 5 -- the reserve, the hive and five more
			local count = pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			pve.SpawnRandomOffWaveSquad(hiveID, HEALER, 1)
			game:runTo(game.frame + 4)
			game:destroyUnit(squads[1].units[1]) -- another one can come
			game:runTo(game.frame + count)
			assert.equal(6, #spawned())
			assert.equal(5, #squads[1].units)
			assert.is_number(squads[1].finished)
			assert.equal(1, #squads) -- nothing of the second was created
			assert.equal(0, pve.spawnPending)
			assert.is_nil(next(pve.spawnQueue))
		end)

		it("get no search for a place when the unit cap or their type limit refuses them", function()
			local searches = 0
			local getBurrowSpawnLoc = pve.getBurrowSpawnLoc
			pve.getBurrowSpawnLoc = function(...)
				searches = searches + 1
				return getBurrowSpawnLoc(...)
			end
			game.maxUnits = 200 + 1 + 5
			pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			game:runTo(game.frame + 60)
			assert.equal(5, #spawned())
			assert.equal(5, searches)

			game.maxUnits = 100000
			game.env.GG.UnitTypeLimits.IsAtLimit = function()
				return true
			end
			pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			game:runTo(game.frame + 60)
			assert.equal(0, pve.spawnPending)
			assert.equal(5, searches)
		end)

		it("are dropped one by one at their type limit", function()
			game.env.GG.UnitTypeLimits.IsAtLimit = function(_, unitDefID)
				return unitDefID == idOf(HEALER)
			end
			local units = { { unit = HEALER, count = 1 }, { unit = SWARMER, count = 1 }, { unit = HEALER, count = 1 } }
			pve.queueSquad(hiveID, { units = units })
			pve.SpawnRandomOffWaveSquad(hiveID, HEALER, 5)
			game:runTo(20)
			assert.equal(1, #squads)
			assert.equal(1, #squads[1].units)
			assert.is_number(squads[1].finished)
			assert.equal(0, pve.spawnPending)
		end)

		it("leave the queue at the same rate when their type limit refuses them", function()
			game.env.GG.UnitTypeLimits.IsAtLimit = function()
				return true
			end
			local count = pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 30)
			for frame = 1, 3 do
				game:runTo(game.frame + 1)
				assert.equal(count - 2 * frame, pve.spawnPending)
			end
			assert.equal(0, #squads)
		end)

		it("stop when the game is over, also in the middle of a frame", function()
			pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 60)
			local addToSquad = pve.addToSquad
			pve.addToSquad = function(...)
				addToSquad(...)
				if #spawned() == 3 then
					game:callin("GameOver")
				end
			end
			game:runTo(100)
			assert.equal(3, #spawned())
			pve.SpawnRandomOffWaveSquad(hiveID)
			pve.Wave()
			pve.SpawnFromQueue()
			game:runTo(3000)
			assert.equal(3, #spawned())
		end)
	end)

	describe("over time", function()
		local waves ---@type integer[]

		-- Waves of one squad, 10 seconds after each other.
		local function start(adjust)
			newSimpleGame(function(config)
				config.raptorSpawnRate = 10
				config.waveRules.healerChance = 0
				if adjust then
					adjust(config)
				end
			end)
			setPercentages(0, 0)
			waves = {}
			local Wave = pve.Wave
			pve.Wave = function()
				waves[#waves + 1] = game.frame
				return Wave()
			end
			assert.equal(1, pve.waveParameters.waveTimeMultiplier)
		end

		local function framesOfSeconds(...)
			local frames = {}
			for i, second in ipairs({ ... }) do
				frames[i] = second * 30 + 16
			end
			return frames
		end

		it("start ten seconds after the grace period", function()
			start()
			game:runTo(60 * 30)
			assert.same({ GRACE_END * 30 + 1 }, (eventFrames(game, "firstWave")))
			-- a second that is not over 10 yet does not count
			assert.same(framesOfSeconds(34, 45, 56), waves)
			assert.same(waves, lifeLosses)
			assert.same(waves, (eventFrames(game, "wave")))
			assert.equal(waves[3], pve.timeOfLastWave * 30)
			assert.equal(3, #squads)
		end)

		it("wait for a burrow, and the squads do not get older", function()
			start()
			game:runTo(35 * 30)
			game:destroyUnit(hiveID)
			game:runTo(65 * 30)
			assert.same(framesOfSeconds(34), waves)
			assert.same(waves, lifeLosses)

			hiveID = addHive(game)
			pve.burrows[hiveID] = true
			game:runTo(80 * 30)
			assert.same(framesOfSeconds(34, 65, 76), waves)
			assert.same(waves, lifeLosses)
		end)

		it("wait for the last units, while the squads get older", function()
			start()
			game:runTo(35 * 30)
			pve.budgets.spawns.maxDelay = 1200 -- frames
			assert.equal(2400, pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 2400))
			game:runTo(80 * 30)
			assert.same(framesOfSeconds(34, 75), waves)
			assert.same(framesOfSeconds(34, 45, 56, 67), lifeLosses)
		end)

		it("wait for room under the unit cap without a message, while the squads get older", function()
			start(function(config)
				config.minRaptors, config.maxRaptors = 20, 20
			end)
			game.maxUnits = 200 + 1 -- the reserve and the hive
			pve.currentMaxWaveSize = 20
			game:runTo(60 * 30)
			assert.same({}, waves)
			assert.same({}, (eventFrames(game, "wave")))
			assert.same(framesOfSeconds(34, 45, 56), lifeLosses)

			game.maxUnits = 200 + 1 + 5
			game:runTo(63 * 30)
			assert.equal(1, #waves)
			local frames, sizes = eventFrames(game, "wave")
			assert.same(waves, frames)
			assert.same({ 5 }, sizes) -- the others do not come
			assert.equal(5, #spawned())
		end)

		it("come later the larger the time multiplier of the last one is", function()
			start()
			pve.config.waveRules.defaultWave.waveTimeMultiplier = 1.5
			game:runTo(70 * 30)
			assert.same(framesOfSeconds(34, 50, 66), waves)
		end)

		it("come only when the mode knows how strong they should be", function()
			start(function(config)
				config.minRaptors, config.maxRaptors = 1000, 1000
			end)
			local scale
			pve.mode.difficultyScale = function()
				return scale
			end
			pve.currentMaxWaveSize = 100
			local cooldown = pve.waveParameters.baseCooldown
			assert.equal(0, pve.Wave())
			assert.equal(cooldown - 1, pve.waveParameters.baseCooldown)
			assert.is_nil(pve.spawnQueue[1])
			scale = 0.5
			assert.equal(51, pve.Wave())
			takeQueue()
			scale = 1
			assert.equal(101, pve.Wave())
		end)

		it("end after 200 passes over the burrows, times the spawn multiplier", function()
			for multiplier, passes in pairs({ [1] = 200, [2] = 400 }) do
				start(function(config)
					config.raptorSpawnMultiplier = multiplier
				end)
				pve.currentMaxWaveSize = 1e6
				assert.equal(passes, pve.Wave()) -- one unit from the hive each time
			end
		end)

		it("are larger at the start with the boost of the mod option", function()
			newSimpleGame()
			assert.equal(1, pve.waveParameters.firstWavesBoost)
			newGame({
				options = { raptor_difficulty = "epic", raptor_firstwavesboost = 3 },
				config = function(config)
					config.spawnChance = 1
					config.waveTypes = {}
					config.squadSpawnOptionsTable.basic = squadOf(SWARMER)
				end,
			})
			setPercentages(0, 0)
			pve.config.waveRules.healerChance = 0
			pve.currentMaxWaveSize = 10
			local sizes = {}
			for i = 1, 4 do
				sizes[i] = pve.Wave()
				takeQueue()
			end
			assert.same({ 31, 21, 11, 11 }, sizes)
		end)
	end)

	describe("squads", function()
		it("are of the kind the wave asks for, with healers", function()
			newSimpleGame()
			for _, case in ipairs({
				{ special = 0, air = 0, unit = SWARMER },
				{ special = 0, air = 100, unit = FLYER },
				{ special = 100, air = 0, unit = ARTILLERY },
				{ special = 100, air = 100, unit = FLYING_ARTILLERY },
			}) do
				setPercentages(case.special, case.air)
				assert.equal(2, pve.Wave())
				assert.same({ { case.unit }, { HEALER } }, takeQueue())
				-- the ones beside the waves are never aircraft, and bring no healers
				assert.equal(1, pve.SpawnRandomOffWaveSquad(hiveID))
				assert.same({ { case.special == 100 and ARTILLERY or SWARMER } }, takeQueue())
			end
		end)

		it("are for the land or the sea their burrow is on", function()
			local groundHeight
			newSimpleGame(function(config)
				local pools = config.squadSpawnOptionsTable
				pools.basicLand, pools.basicSea = squadOf(ARTILLERY), squadOf(FLYER)
			end, {
				GetGroundHeight = function()
					return groundHeight
				end,
			})
			setPercentages(0, 0)
			for height, unit in pairs({ [1] = ARTILLERY, [0] = FLYER, [-50] = FLYER }) do
				groundHeight = height
				pve.Wave()
				assert.same({ { unit }, { HEALER } }, takeQueue())
				pve.SpawnRandomOffWaveSquad(hiveID)
				assert.same({ { unit } }, takeQueue())
			end
		end)

		it("come before their anger only as special ones, and then rarely", function()
			newSimpleGame(function(config)
				local pools = config.squadSpawnOptionsTable
				local early =
					{ minAnger = 60, maxAnger = 1000, weight = 1, units = { { unit = MATRIARCH, count = 1 } } }
				table.insert(pools.basic, early)
				table.insert(pools.special, early)
			end)
			local function countEarly(special)
				pve.waveParameters.waveSpecialPercentage = special
				for _ = 1, 8000 do
					pve.SpawnRandomOffWaveSquad(hiveID)
				end
				return countUnits(takeQueue())[MATRIARCH] or 0
			end
			assert.equal(0, countEarly(0))
			assert.near(40, countEarly(100), 35) -- both can come in one of 100 squads
		end)

		it("between the waves can also be aircraft or bring healers when the config says so", function()
			newSimpleGame()
			setPercentages(0, 100)
			pve.Wave()
			takeQueue()
			pve.config.waveRules.offWave = { air = true }
			assert.equal(1, pve.SpawnRandomOffWaveSquad(hiveID))
			assert.same({ { FLYER } }, takeQueue())
			pve.config.waveRules.offWave = { healers = true }
			assert.equal(2, pve.SpawnRandomOffWaveSquad(hiveID))
			assert.same({ { SWARMER }, { HEALER } }, takeQueue())
		end)

		it("go by the anger for waves, aircraft only above the anger at which they start", function()
			newSimpleGame(function(config)
				config.airStartAnger = 50
			end)
			setPercentages(0, 100)
			pve.techAnger = 100
			pve.Wave()
			assert.same({ { SWARMER }, { HEALER } }, takeQueue())
			pve.waveParameters.waveTechAnger = 50.1
			pve.Wave()
			assert.same({ { FLYER }, { HEALER } }, takeQueue())
		end)

		it("are of a wave type of the config after its cooldowns, above its anger", function()
			newSimpleGame(function(config)
				config.waveTypes = {
					{ name = "ownWave", minAnger = 50, firstCooldown = 7, cooldown = 2, waveSpecialPercentage = 100 },
				}
				config.waveRules.baseCooldown = 0
			end)
			setPercentages(0, 0)
			pve.techAnger, pve.waveParameters.waveTechAnger = 40, 51
			for wave = 1, 12 do
				pve.Wave()
				local isOwn = wave == 7 or wave == 9 or wave == 11
				assert.same({ { isOwn and ARTILLERY or SWARMER }, { HEALER } }, takeQueue(), wave)
			end
			pve.techAnger, pve.waveParameters.waveTechAnger = 60, 50
			for _ = 1, 3 do
				pve.Wave()
				assert.same({ { SWARMER }, { HEALER } }, takeQueue())
			end
		end)

		it("have healers as often as the config says, or by the spawn chance", function()
			newSimpleGame()
			setPercentages(0, 0)
			pve.config.spawnChance = 0.5 -- so that the hive sends its squad on the first pass in half of the waves
			for healerChance, share in pairs({ [0] = 0, [1] = 0.5, [false] = 0.25 }) do
				pve.config.waveRules.healerChance = healerChance or nil
				local healers = 0
				for _ = 1, 400 do
					pve.Wave()
					healers = healers + (countUnits(takeQueue())[HEALER] or 0)
				end
				assert.near(share, healers / 400, share == 0 and 0 or 0.12)
			end
		end)

		it("have the shares the wave asks for", function()
			newSimpleGame(function(config)
				config.raptorSpawnMultiplier = 50 -- a wave stops at 200 passes for each
			end)
			setPercentages(30, 20)
			pve.currentMaxWaveSize = 1e6
			assert.equal(10001, pve.Wave())
			local counts = countUnits(takeQueue())
			assert.equal(1, counts[HEALER]) -- only on the first pass
			assert.near(5600, counts[SWARMER], 250) -- five sigma
			assert.near(1400, counts[FLYER], 175)
			assert.near(2400, counts[ARTILLERY], 215)
			assert.near(600, counts[FLYING_ARTILLERY], 120)
		end)

		it("have one unit of each type at least, and the others with the odds of the spawn chance", function()
			newSimpleGame()
			local units = { { unit = SWARMER, count = 11 }, { unit = HEALER, count = 101 } }
			local function meanCounts(spawnChance)
				pve.config.spawnChance = spawnChance
				local total = 0
				for _ = 1, 100 do
					total = total + pve.queueSquad(hiveID, { units = units })
				end
				local counts = countUnits(takeQueue())
				assert.equal(total, counts[SWARMER] + counts[HEALER])
				return counts[SWARMER] / 100, counts[HEALER] / 100
			end
			assert.same({ 1, 1 }, { meanCounts(0) })
			assert.same({ 11, 101 }, { meanCounts(1) })
			local few, many = meanCounts(0.3)
			assert.near(4, few, 0.75) -- five sigma
			assert.near(31, many, 2.3)
		end)

		it("can be called by the name of a unit, which the game must have", function()
			local echoed = {}
			newSimpleGame()
			game.env.Spring.Echo = function(...)
				echoed[#echoed + 1] = table.concat({ ... }, " ")
			end
			assert.equal(4, pve.SpawnRandomOffWaveSquad(hiveID, FLYER, 4))
			assert.equal(1, pve.SpawnRandomOffWaveSquad(hiveID, SWARMER))
			assert.same({ { FLYER, FLYER, FLYER, FLYER }, { SWARMER } }, takeQueue())
			assert.same({}, echoed)
			assert.equal(0, pve.SpawnRandomOffWaveSquad(hiveID, "raptor_of_another_game", 4))
			assert.is_nil(pve.spawnQueue[1])
			assert.same({ "[ERROR] Invalid PvE Unit Name raptor_of_another_game" }, echoed)
		end)
	end)

	describe("minions", function()
		it("are called at the same rate for each type, whatever the number of callers", function()
			for _, spawnChance in ipairs({ 0.6, 0.2 }) do
				newGame({
					config = function(config)
						config.spawnChance = spawnChance
					end,
				})
				pve.burrows[hiveID] = nil
				local callers = { [MATRIARCH] = 5, [QUEEN] = 1 }
				for name, count in pairs(callers) do
					for _ = 1, count do
						game:createUnit(name, 3000, 3000, PVE_TEAM)
					end
				end
				local calls, byCaller = {}, {}
				pve.queueMinions = function(unitID, unitDefID)
					assert.equal(unitDefID, game.units[unitID].def.id)
					local name = game.units[unitID].def.name
					calls[name] = (calls[name] or 0) + 1
					byCaller[unitID] = true
				end
				local seconds = 20000
				for _ = 1, seconds do
					pve.SpawnMinions()
				end
				local expected = seconds * 0.13 * spawnChance
				for name in pairs(callers) do
					assert.near(expected, calls[name], 5 * math.sqrt(expected), name)
				end
				assert.equal(2, table.count(calls))
				assert.equal(6, table.count(byCaller))
			end
		end)

		it("are four of one type of the caller, one of them at least", function()
			newSimpleGame()
			local callerID = game:createUnit(MATRIARCH, 3000, 3000, PVE_TEAM)
			local seen = {}
			for _ = 1, 200 do
				pve.queueMinions(callerID, idOf(MATRIARCH))
				assert.equal(callerID, pve.spawnQueue[1].burrow)
				local names = takeQueue()[1]
				assert.same({ [names[1]] = 4 }, countUnits({ names }))
				seen[names[1]] = true
			end
			assert.same(table.toSet(pve.config.minions[MATRIARCH]), seen)
			pve.queueMinions(callerID, idOf(SWARMER))
			assert.is_nil(pve.spawnQueue[1])
		end)

		it("still come out of a boss that was given away, but of no other caller", function()
			newSimpleGame()
			local bossID = game:createUnit(QUEEN, 1000, 1000, PVE_TEAM)
			local matriarchID = game:createUnit(MATRIARCH, 1000, 1000, PVE_TEAM)
			pve.bossIDs[bossID] = true
			local before = #spawned()
			game:transferUnit(bossID, PLAYER_TEAM)
			game:transferUnit(matriarchID, PLAYER_TEAM)
			pve.queueMinions(matriarchID, idOf(MATRIARCH))
			game:runTo(game.frame + 5)
			assert.equal(before, #spawned())

			pve.queueMinions(bossID, idOf(QUEEN))
			game:runTo(game.frame + 5)
			local units = spawned() ---@type { id: integer }[]
			assert.equal(before + 4, #units)
			assert.is_true(math.abs(game.created[units[#units].id].x - 1000) < 500)
		end)

		it("come out of the caller each second in a game", function()
			newSimpleGame()
			pve.burrows[hiveID] = nil
			game:createUnit(MATRIARCH, 1000, 1000, PVE_TEAM)
			local before = #spawned()
			game:runTo(200 * 30)
			local units = spawned() ---@type { id: integer }[]
			assert.is_true(#units > before)
			for i = before + 1, #units do
				local unit = game.created[units[i].id]
				assert.is_true(math.abs(unit.x - 1000) < 500 and math.abs(unit.z - 1000) < 500)
			end
		end)
	end)

	describe("commanders", function()
		local COMMANDERS = { "armcom", "corcom", "legcom" }
		local DECOYS = { "armdecom", "cordecom" }

		local function start(adjust)
			newSimpleGame(function(config)
				local options = config.squadSpawnOptionsTable
				options.commanders, options.decoyCommanders = { not_in_this_game = {} }, {}
				for _, name in ipairs(COMMANDERS) do
					options.commanders[name] = { minAnger = 40, maxAnger = 60, maxAlive = 1 }
				end
				for _, name in ipairs(DECOYS) do
					options.decoyCommanders[name] = { minAnger = 0, maxAnger = 1000, maxAlive = 1 }
				end
				config.raptorSpawnMultiplier = 1 -- 200 passes
				config.waveRules.healerChance = 0
				if adjust then
					adjust(config)
				end
			end)
			setPercentages(0, 0)
			pve.currentMaxWaveSize = 1e6
			pve.limitTeamCount = 100
		end

		local function commandersIn(queue)
			local counts = {}
			for _, names in ipairs(queue) do
				if names[1] ~= SWARMER then
					assert.equal(1, #names) -- a squad of its own
					counts[names[1]] = (counts[names[1]] or 0) + 1
				end
			end
			return counts
		end

		it("come once each in a wave", function()
			start()
			for _ = 1, 3 do
				assert.equal(205, pve.Wave())
				local all = { armcom = 1, corcom = 1, legcom = 1, armdecom = 1, cordecom = 1 }
				assert.same(all, commandersIn(takeQueue()))
			end
		end)

		it("come only at their anger, and not while enough of their kind live", function()
			start()
			pve.waveParameters.waveTechAnger = 39
			pve.Wave()
			assert.same({ armdecom = 1, cordecom = 1 }, commandersIn(takeQueue()))
			pve.waveParameters.waveTechAnger = 61
			pve.Wave()
			assert.same({ armdecom = 1, cordecom = 1 }, commandersIn(takeQueue()))
			pve.waveParameters.waveTechAnger = 60
			game:createUnit("corcom", 3000, 3000, PVE_TEAM)
			pve.Wave()
			local all = { armcom = 1, legcom = 1, armdecom = 1, cordecom = 1 }
			assert.same(all, commandersIn(takeQueue()))
		end)

		it("are as many of each list as the player teams and the anger allow, living ones included", function()
			start()
			local function countsAt(teams, techAnger)
				pve.limitTeamCount, pve.techAnger = teams, techAnger
				pve.Wave()
				local counts = commandersIn(takeQueue())
				local real = (counts.armcom or 0) + (counts.corcom or 0) + (counts.legcom or 0)
				return { real, (counts.armdecom or 0) + (counts.cordecom or 0) }
			end
			assert.same({ 2, 2 }, countsAt(2, 100))
			assert.same({ 1, 1 }, countsAt(2, 50))
			assert.same({ 1, 1 }, countsAt(4, 25))
			assert.same({ 0, 0 }, countsAt(4, 0))
			game:createUnit("corcom", 3000, 3000, PVE_TEAM)
			assert.same({ 1, 2 }, countsAt(2, 100))
			assert.same({ 0, 1 }, countsAt(1, 100))
		end)

		it("are half as many beside the waves, and not those of the last wave", function()
			start()
			pve.limitTeamCount, pve.techAnger = 4, 100
			pve.waveParameters.waveSpecialPercentage = 0
			local count = 0
			for _ = 1, 400 do
				count = count + pve.SpawnRandomOffWaveSquad(hiveID)
			end
			assert.equal(404, count) -- two of each list, there are only two decoys
			local counts = commandersIn(takeQueue())
			assert.equal(4, table.count(counts))
			assert.same({ 1, 1 }, { counts.armdecom, counts.cordecom })

			pve.limitTeamCount = 100
			pve.Wave()
			takeQueue()
			for _ = 1, 400 do
				pve.SpawnRandomOffWaveSquad(hiveID)
			end
			assert.same({}, commandersIn(takeQueue()))
		end)

		it("never come as minions or with a squad that was called by name", function()
			start()
			for _ = 1, 100 do
				pve.queueMinions(hiveID, idOf(MATRIARCH))
				pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 1)
			end
			local counts = countUnits(takeQueue())
			for _, names in ipairs({ COMMANDERS, DECOYS }) do
				for _, name in ipairs(names) do
					assert.is_nil(counts[name])
				end
			end
		end)
	end)
end)

describe("pve waves after a reload", function()
	local game ---@type PveGame
	local pve ---@type PveContext
	local waves ---@type { frame: integer, size: number, boost: number }[]

	local function recordWaves()
		pve = game.pve
		local Wave = pve.Wave
		pve.Wave = function()
			local boost = pve.waveParameters.firstWavesBoost
			waves[#waves + 1] = { frame = game.frame, size = pve.currentMaxWaveSize, boost = boost }
			return Wave()
		end
	end

	-- A game with one burrow, which goes on at the frame. Its anger is of that time, reloaded or not.
	local function startAt(frame, modeName, burrowName, options, isReloaded)
		game = PveSupport.newGame(modeName, { files = { "waves", "anger", "modes/" .. modeName }, options = options })
		game:runTo(1)
		pve, waves = game.pve, {}
		pve.burrows[game:createUnit(burrowName, 3000, 3000, PVE_TEAM)] = true
		game.frame = frame
		pve.frame, pve.gameSeconds = frame, frame / 30
		if isReloaded then
			game:reload()
		else
			pve.updateAnger()
		end
		recordWaves()
	end

	for _, case in ipairs({
		{
			mode = "raptors",
			burrow = HIVE,
			options = { raptor_difficulty = "epic", raptor_graceperiodmult = 0.1, raptor_firstwavesboost = 3 },
			boosts = { 3, 2, 1, 1 },
		},
		{
			mode = "scavengers",
			burrow = "scavbeacon_t1_scav",
			options = { scav_difficulty = "epic", scav_graceperiodmult = 0.1 },
			boosts = { 1, 1, 1, 1 },
		},
	}) do
		local function start(second, isReloaded)
			startAt(second * 30, case.mode, case.burrow, case.options, isReloaded)
		end

		it("have the time and the size of the first one, " .. case.mode, function()
			start(1, false)
			local grace = pve.config.gracePeriodInitial
			game:runTo((grace + 12) * 30)
			local first = waves[1]
			assert.near(grace + 10.5, first.frame / 30, 0.5)
			for _, second in ipairs({ 1, grace / 2, grace + 1, grace + 9 }) do
				start(second, true)
				game:runTo((grace + 12) * 30)
				assert.same({ first }, waves, second)
			end
		end)

		it("have the size of their time in mid game, " .. case.mode, function()
			start(1, false)
			local second = math.floor(pve.bossSecond / 2)
			start(second, false)
			game:runTo(second * 30 + 30)
			local expected = waves[1]
			assert.is_true(expected.size > pve.minWaveSize)

			start(second, true)
			game:runTo(second * 30 + 30)
			assert.equal(1, #waves) -- at once, for the time of the last one is lost
			assert.equal(expected.size, waves[1].size)
			assert.equal(1, waves[1].boost)
		end)

		it("have the boost that is left after the waves there can have been, " .. case.mode, function()
			start(1, false)
			local first, interval = pve.config.gracePeriodInitial + 10, pve.config.spawnRate
			for i, boost in ipairs(case.boosts) do
				start(first + (i - 1.5) * interval, true)
				assert.equal(boost, pve.waveParameters.firstWavesBoost)
			end
		end)
	end
end)

describe("pve waves of scavengers", function()
	local SHORE = 3000 -- land is left of it
	local POOL_KINDS = { "basic", "special", "healer" }
	local game ---@type PveGame
	local pve ---@type PveContext
	local beacons ---@type table<string, integer> by surface

	local function newGame(adjust)
		game = PveSupport.newGame("scavengers", {
			files = { "waves" },
			options = { scav_difficulty = "epic", scav_graceperiodmult = 0.1 },
			seaFrom = SHORE,
			config = adjust,
		})
		pve = game.pve
		game:runTo(1)
		beacons = {
			land = game:createUnit("scavbeacon_t1_scav", SHORE - 10, 2000, PVE_TEAM),
			sea = game:createUnit("scavbeacon_t1_scav", SHORE + 10, 2000, PVE_TEAM),
		}
	end

	local function setAnger(techAnger, difficultyScale)
		pve.techAnger = techAnger
		pve.waveParameters.waveTechAnger = math.min(999, techAnger * difficultyScale)
		pve.mode.difficultyScale = function()
			return difficultyScale
		end
	end

	local function isCommander(name)
		local options = pve.config.squadSpawnOptionsTable
		return options.commanders[name] ~= nil or options.decoyCommanders[name] ~= nil
	end

	-- The units that wait for their creation, squad by squad.
	local function takeSquads()
		local taken = {}
		for i = pve.spawnQueueIndex, #pve.spawnQueue do
			local entry = pve.spawnQueue[i]
			local names = {}
			for j, unitDefID in ipairs(entry.units) do
				names[j] = UNITS.byID[unitDefID].name
			end
			taken[#taken + 1] = { burrow = entry.burrow, names = names }
		end
		pve.clearSpawnQueue()
		return taken
	end

	it("are announced with the names the interface knows", function()
		newGame()
		pve.burrows[beacons.land] = true
		game:runTo(125 * 30) -- the first interval of 120 seconds is over
		local events = {}
		for _, event in ipairs(game.events) do
			events[#events + 1] = { event[1], event[2] }
		end
		assert.same({ "ScavEvent", "firstWave" }, events[1])
		assert.same({ "ScavEvent", "wave" }, events[2])
	end)

	it("are of the land or the sea that a burrow or a boss stands on", function()
		newGame()
		local bossID = game:createUnit("scavengerbossv5_scav", SHORE + 1, 2000, PVE_TEAM)
		local surfaceOf = { [beacons.land] = "Land", [beacons.sea] = "Sea", [bossID] = "Sea" }
		local allowed = { Land = {}, Sea = {} }
		for surface, names in pairs(allowed) do
			for _, kind in ipairs(POOL_KINDS) do
				for _, pool in ipairs({ kind .. surface, kind .. "Air" .. surface }) do
					for _, squad in ipairs(pve.config.squadSpawnOptionsTable[pool] or {}) do
						for _, entry in ipairs(squad.units) do
							names[entry.unit] = true
						end
					end
				end
			end
		end
		local seen = {}
		for burrowID in pairs(surfaceOf) do
			pve.burrows[burrowID] = true
		end
		for _, techAnger in ipairs({ 1, 30, 60, 100 }) do
			setAnger(techAnger, 1)
			pve.currentMaxWaveSize = 200
			pve.Wave()
			for burrowID in pairs(surfaceOf) do
				pve.SpawnRandomOffWaveSquad(burrowID)
			end
			for _, squad in ipairs(takeSquads()) do
				local surface = surfaceOf[squad.burrow]
				for _, name in ipairs(squad.names) do
					assert.is_true(allowed[surface][name] or isCommander(name), surface .. " " .. name)
				end
				seen[squad.burrow] = true
			end
		end
		assert.equal(3, table.count(seen))
	end)

	it("have the size and the anger that the mode allows, and none while it does not know them", function()
		newGame(function(config)
			config.spawnChance = 1
			config.waveTypes = {}
		end)
		pve.burrows[beacons.land] = true
		pve.currentMaxWaveSize = 1000
		for _, scale in ipairs({ 0.85, 1.05 }) do
			setAnger(60, scale)
			assert.is_true(pve.Wave() > 1000 * scale)
			assert.near(scale, pve.waveParameters.waveSizeMultiplier, 1e-6)
			takeSquads()
		end
		pve.mode.difficultyScale = function() end
		local cooldown = pve.waveParameters.baseCooldown
		assert.equal(0, pve.Wave())
		assert.equal(cooldown - 1, pve.waveParameters.baseCooldown)
		assert.is_nil(pve.spawnQueue[1])
	end)

	it("take the anger of their time after their type, and what is between them keeps it", function()
		newGame(function(config)
			config.spawnChance = 1
			config.waveTypes = {
				{ name = "late", minAnger = 50, firstCooldown = 0, cooldown = 0, waveSizeMultiplier = 3 },
			}
		end)
		pve.burrows[beacons.land] = true
		pve.mode.difficultyScale = function()
			return 0.9
		end
		pve.techAnger = 60
		for _, size in ipairs({ 1, 3 }) do
			pve.waveParameters.baseCooldown = 0
			pve.Wave()
			assert.near(size * 0.9, pve.waveParameters.waveSizeMultiplier, 1e-6)
			assert.equal(54, pve.waveParameters.waveTechAnger)
			takeSquads()
		end
		pve.techAnger = 90
		assert.equal(54, pve.waveParameters.waveTechAnger)
	end)

	it("have at most the anger up to which squads come", function()
		newGame(function(config)
			config.spawnChance = 1
			config.waveTypes = {}
			local options = config.squadSpawnOptionsTable
			for _, kind in ipairs(POOL_KINDS) do
				for _, pool in ipairs({ kind .. "Land", kind .. "AirLand" }) do
					options[pool] = {
						{ minAnger = 0, maxAnger = 999, weight = 1, units = { { count = 1, unit = "armpw_scav" } } },
					}
				end
			end
		end)
		pve.burrows[beacons.land] = true
		pve.currentMaxWaveSize = 20
		pve.techAnger = 999
		pve.mode.difficultyScale = function()
			return 1.05
		end
		pve.Wave()
		assert.equal(999, pve.waveParameters.waveTechAnger)
		local fromPools = 0
		for _, squad in ipairs(takeSquads()) do
			fromPools = fromPools + (squad.names[1] == "armpw_scav" and 1 or 0)
		end
		assert.is_true(fromPools > 0)
	end)

	it("are small and come fast at the start of the game, one tenth more for each point of tech anger", function()
		newGame()
		pve.burrows[beacons.land] = true
		for techAnger, multiplier in pairs({ [0] = 0.1, [1] = 0.1, [4] = 0.4 }) do
			setAnger(techAnger, 0.85)
			pve.waveParameters.baseCooldown = 0
			pve.Wave()
			assert.near(multiplier * 0.85, pve.waveParameters.waveSizeMultiplier, 1e-6)
			assert.near(multiplier, pve.waveParameters.waveTimeMultiplier, 1e-6)
			assert.equal(0, pve.waveParameters.waveSpecialPercentage)
			assert.equal(20, pve.waveParameters.waveAirPercentage)
		end
	end)

	it("can be aircraft and bring healers between the waves too", function()
		newGame(function(config)
			config.spawnChance = 1
		end)
		setAnger(60, 1)
		pve.waveParameters.waveAirPercentage = 100
		local healerOfDef = pve.config.behaviours.HEALER
		for _ = 1, 20 do
			pve.SpawnRandomOffWaveSquad(beacons.land)
			local squads = takeSquads()
			assert.is_true(UNITS.byName[squads[1].names[1]].canFly)
			assert.is_truthy(healerOfDef[idOf(squads[2].names[1])], squads[2].names[1])
		end
	end)

	it("can also be basic squads that come before their anger, one in 100, but healers never do", function()
		newGame(function(config)
			local function squadOf(unit, minAnger)
				return { minAnger = minAnger, maxAnger = 1000, weight = 1, units = { { unit = unit, count = 1 } } }
			end
			config.spawnChance = 1
			config.squadSpawnOptionsTable = {
				basicLand = { squadOf("armpw_scav", 60) },
				healerLand = { squadOf("armrectr_scav", 60) },
			}
		end)
		setAnger(50, 1)
		pve.waveParameters.waveSpecialPercentage = 0
		pve.waveParameters.waveAirPercentage = 0
		local count = 0
		for _ = 1, 8000 do
			count = count + pve.SpawnRandomOffWaveSquad(beacons.land)
		end
		assert.near(80, count, 45) -- five sigma
		for _, squad in ipairs(takeSquads()) do
			assert.same({ "armpw_scav" }, squad.names)
		end
	end)

	it("have commanders of their anger, one of each kind and as many as the player teams allow", function()
		newGame()
		pve.burrows[beacons.land], pve.burrows[beacons.sea] = true, true
		pve.currentMaxWaveSize = 1000
		local options = pve.config.squadSpawnOptionsTable
		local function countCommanders()
			local counts = { commanders = 0, decoyCommanders = 0 }
			local seen = {}
			for _, squad in ipairs(takeSquads()) do
				local name = squad.names[1]
				for list in pairs(counts) do
					local option = options[list][name]
					if option then
						assert.equal(1, #squad.names)
						assert.is_nil(seen[name], name)
						assert.is_true(option.minAnger <= 45 and option.maxAnger >= 45, name)
						seen[name] = true
						counts[list] = counts[list] + 1
					end
				end
			end
			return counts
		end

		setAnger(50, 0.9)
		pve.limitTeamCount = 4 -- at half of the tech anger this is two of each list, and one besides the waves
		local most = { commanders = 0, decoyCommanders = 0 }
		for _ = 1, 100 do
			pve.Wave()
			for list, count in pairs(countCommanders()) do
				most[list] = math.max(most[list], count)
			end
		end
		assert.same({ commanders = 2, decoyCommanders = 2 }, most)

		game:createUnit("armdecom_scav", 3000, 3000, PVE_TEAM)
		game:createUnit("legdecom_scav", 3000, 3000, PVE_TEAM)
		most = { commanders = 0, decoyCommanders = 0 }
		for _ = 1, 100 do
			pve.Wave()
			for list, count in pairs(countCommanders()) do
				most[list] = math.max(most[list], count)
			end
		end
		assert.same({ commanders = 2, decoyCommanders = 0 }, most)
	end)

	it("have this size, these shares and so many commanders", function()
		local WAVES = 400
		local NAMES = {
			basic = "armpw_scav",
			special = "armfboy_scav",
			basicAir = "armfig_scav",
			specialAir = "armblade_scav",
			healer = "armrectr_scav",
		}
		-- By tech anger: the mean number in a wave and its standard deviation, of 6000 waves
		local EXPECTED = {
			[5] = { -- an early wave
				all = { 44.9, 1.8 },
				basic = { 34.3, 5.2 },
				basicAir = { 8.65, 4.9 },
				healer = { 1, 1.35 },
				decoys = { 0.97, 0.17 },
			},
			[30] = {
				all = { 87.7, 1.7 },
				basic = { 51.8, 7.8 },
				special = { 14.9, 5.5 },
				basicAir = { 13, 6 },
				specialAir = { 3.7, 2.9 },
				healer = { 1, 1.35 },
				commanders = { 1.98, 0.14 },
				decoys = { 1.96, 0.19 },
			},
			[90] = { -- too late for decoys
				all = { 87.7, 1.7 },
				basic = { 51.8, 7.8 },
				special = { 14.9, 5.5 },
				basicAir = { 13, 6 },
				specialAir = { 3.7, 2.9 },
				healer = { 1, 1.35 },
				commanders = { 2.76, 0.47 },
			},
		}
		newGame(function(config)
			config.spawnChance = 0.5
			config.waveTypes = {}
			config.airStartAnger = 0
			config.waveRules.defaultWave = {
				waveSpecialPercentage = 30,
				waveAirPercentage = 20,
				waveSizeMultiplier = 1,
				waveTimeMultiplier = 1,
			}
			config.waveRules.earlyWave.belowAnger = 10
			local pools = { commanders = {}, decoyCommanders = {} }
			for kind, name in pairs(NAMES) do
				local count = kind:find("basic") and 5 or 3
				local squad = { minAnger = 0, maxAnger = 1000, weight = 1, units = { { unit = name, count = count } } }
				pools[kind .. "Land"], pools[kind .. "Sea"] = { squad }, { squad }
			end
			for _, name in ipairs({ "armcom_scav", "corcom_scav", "legcom_scav" }) do
				pools.commanders[name] = { minAnger = 20, maxAnger = 1000, maxAlive = 2 }
			end
			for _, name in ipairs({ "armdecom_scav", "cordecom_scav" }) do
				pools.decoyCommanders[name] = { minAnger = 0, maxAnger = 60, maxAlive = 2 }
			end
			config.squadSpawnOptionsTable = pools
		end)
		pve.burrows[beacons.land], pve.burrows[beacons.sea] = true, true
		pve.limitTeamCount, pve.currentMaxWaveSize = 6, 100
		local kindOf = table.invert(NAMES)
		for techAnger, expected in pairs(EXPECTED) do
			setAnger(techAnger, 0.85)
			for _ = 1, 20 do -- the first wave types wait
				pve.Wave()
				takeSquads()
			end
			local counts = { all = 0 }
			for _ = 1, WAVES do
				pve.Wave()
				for _, squad in ipairs(takeSquads()) do
					for _, name in ipairs(squad.names) do
						local kind = kindOf[name] or name:find("decom") and "decoys" or "commanders"
						counts[kind] = (counts[kind] or 0) + 1
						counts.all = counts.all + 1
					end
				end
			end
			assert.same(table.sortedKeys(expected), table.sortedKeys(counts))
			for kind, count in pairs(counts) do
				local mean, deviation = unpack(expected[kind])
				assert.near(mean, count / WAVES, 5.5 * deviation / math.sqrt(WAVES), kind .. " at " .. techAnger)
			end
		end
	end)
end)

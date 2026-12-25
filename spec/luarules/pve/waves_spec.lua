local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")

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

---@return table<string, any>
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

local function setUpvalue(func, wanted, value)
	for i = 1, math.huge do
		local name = assert(debug.getupvalue(func, i), wanted)
		if name == wanted then
			debug.setupvalue(func, i, value)
			return
		end
	end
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
			assert.equal(6, pve.waveSpawnsPerFrame)
			game:runTo(game.frame + 200)
			assert.equal(count, #spawned())
			assert.equal(2, pve.waveSpawnsPerFrame)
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

		it("start after the grace period", function()
			start()
			game:runTo(60 * 30)
			assert.same({ GRACE_END * 30 + 1 }, (eventFrames(game, "firstWave")))
			-- a second that is not over 10 yet does not count
			assert.same(framesOfSeconds(29, 40, 51), waves)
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
			assert.same(framesOfSeconds(29), waves)
			assert.same(waves, lifeLosses)

			hiveID = addHive(game)
			pve.burrows[hiveID] = true
			game:runTo(80 * 30)
			assert.same(framesOfSeconds(29, 65, 76), waves)
			assert.same(waves, lifeLosses)
		end)

		it("wait for the last units, while the squads get older", function()
			start()
			game:runTo(35 * 30)
			assert.equal(2400, pve.SpawnRandomOffWaveSquad(hiveID, SWARMER, 2400)) -- 1200 frames
			game:runTo(80 * 30)
			assert.same(framesOfSeconds(29, 75), waves)
			assert.same(framesOfSeconds(29, 40, 51, 62, 73), lifeLosses)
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
			assert.same(framesOfSeconds(29, 40, 51), lifeLosses)

			game.maxUnits = 200 + 1 + 5
			game:runTo(63 * 30)
			assert.equal(1, #waves)
			local frames, sizes = eventFrames(game, "wave")
			assert.same(waves, frames)
			assert.same({ 5 }, sizes) -- the others do not come
			assert.equal(5, #spawned())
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
		it("are called at the rate of the old spawner, whatever the number of callers", function()
			-- it looked every 7 frames, with one chance in 33 for all units of a type together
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
				local expected = seconds * 30 / 7 / 33 * spawnChance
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

	-- luarules/gadgets/raptor_spawner_defense.lua in the same world. Goes with that file.
	describe("compared with the old spawner", function()
		local old ---@type PveSpawnerGame

		local function oldUnits()
			local units = {}
			local queue = upvaluesOf(upvaluesOf(old.env.SpawnRandomOffWaveSquad).queueSquad).spawnQueue
			for i, entry in ipairs(queue) do
				if entry.squadID == 1 then
					units[#units + 1] = {}
				end
				table.insert(units[#units], entry.unitName)
				queue[i] = nil
			end
			return units
		end

		it("are the same squads with the same random numbers", function()
			local options = { raptor_difficulty = "epic", raptor_firstwavesboost = 4 }
			newGame({ options = options })
			old = PveSpawner.newGame("raptor", UNITS, options)
			old:runTo(1)
			old.env.SetupBurrow(addHive(old), 3000, 100, 3000)
			for i = 1, 6 do
				pve.burrows[addHive(game, 2000 + i * 100)] = true
				old.env.SetupBurrow(addHive(old, 2000 + i * 100), 2000 + i * 100, 100, 3000)
			end
			local oldParameters = upvaluesOf(old.env.Wave).waveParameters
			for name, value in pairs(oldParameters) do
				pve.waveParameters[name] = type(value) == "table" and table.copy(value) or value
			end

			local sizes, types = 0, {}
			for wave = 1, 160 do
				local anger, size = wave, 5 + wave * 0.7
				setUpvalue(old.env.Wave, "techAnger", anger)
				setUpvalue(old.env.Wave, "currentMaxWaveSize", size)
				pve.techAnger, pve.waveParameters.waveTechAnger, pve.currentMaxWaveSize = anger, anger, size

				math.randomseed(wave)
				local oldSize = old.env.Wave()
				local oldRandom = math.random()
				math.randomseed(wave)
				assert.equal(oldSize, pve.Wave())
				assert.equal(oldRandom, math.random())
				assert.equal(upvaluesOf(old.env.Wave).waveSpawnsPerFrame, pve.waveSpawnsPerFrame)
				assert.same(oldUnits(), takeQueue())
				sizes = sizes + oldSize
				types[oldParameters.waveSizeMultiplier] = true
				for name, value in pairs(oldParameters) do
					if name ~= "waveCounter" then
						assert.same(value, pve.waveParameters[name], name)
					end
				end

				math.randomseed(wave)
				oldSize = old.env.SpawnRandomOffWaveSquad(hiveID)
				math.randomseed(wave)
				assert.equal(oldSize, pve.SpawnRandomOffWaveSquad(hiveID))
				assert.same(oldUnits(), takeQueue())
			end
			assert.is_true(sizes > 5000)
			assert.is_true(table.count(types) > 10)
		end)

		it("come at the same time and in the same number over a game", function()
			local options = {
				raptor_difficulty = "epic",
				raptor_graceperiodmult = 0.1,
				raptor_spawntimemult = 5, -- a wave every 6 seconds
			}
			local LAST_FRAME = (GRACE_END + 402) * 30 - 1
			local waveSettings = {
				waveSpecialPercentage = 20,
				waveAirPercentage = 30,
				waveSizeMultiplier = 1.5,
				waveTimeMultiplier = 1.3,
			}
			local function noUnitCap()
				return 0
			end

			old = PveSpawner.newGame("raptor", UNITS, options, { GetTeamUnitCount = noUnitCap })
			old.env.squadCommanderGiveOrders = function() end
			local oldConfig = upvaluesOf(old.env.Wave).config
			oldConfig.waveTypes, oldConfig.waveRules.defaultWave = {}, waveSettings
			local seconds = {} ---@type table<integer, { techAnger: number, currentMaxWaveSize: number, burrowCount: integer }> what anger.lua and burrows.lua have to know
			while old.frame < LAST_FRAME do
				old:runTo(old.frame + 30)
				local values = upvaluesOf(old.env.Wave)
				seconds[#seconds + 1] = {
					techAnger = values.techAnger,
					currentMaxWaveSize = values.currentMaxWaveSize,
					burrowCount = table.count(values.burrows),
				}
			end

			newGame({ options = options, engine = { GetTeamUnitCount = noUnitCap } })
			pve.burrows[hiveID] = nil
			pve.timeOfLastWave = pve.config.gracePeriodInitial + 10 - pve.config.spawnRate -- set with the first burrow
			pve.config.waveTypes, pve.config.waveRules.defaultWave = {}, waveSettings
			pve.updateAnger = function()
				local second = seconds[math.floor(game.frame / 30) + 1]
				pve.techAnger, pve.currentMaxWaveSize = second.techAnger, second.currentMaxWaveSize
				pve.waveParameters.waveTechAnger = second.techAnger
				while table.count(pve.burrows) < second.burrowCount do
					pve.burrows[addHive(game)] = 0
				end
			end
			game:runTo(LAST_FRAME)

			local function summary(world)
				local waveFrames, sizes = eventFrames(world, "wave")
				local size, counts = 0, { flyer = 0, healer = 0, other = 0 }
				for _, waveSize in ipairs(sizes) do
					size = size + waveSize
				end
				local units = spawned(world)
				for _, unit in ipairs(units) do
					local kind = UNITS.byName[unit.name].canFly and "flyer"
						or unit.name:find("heal") and "healer"
						or "other"
					counts[kind] = counts[kind] + 1
				end
				for kind, count in pairs(counts) do
					counts[kind] = count / #units
				end
				return waveFrames, size / #sizes, counts
			end
			local oldFrames, oldSize, oldShares = summary(old)
			local newFrames, newSize, newShares = summary(game)
			assert.is_true(#newFrames > 40)
			assert.same(oldFrames, newFrames)
			assert.near(oldSize, newSize, oldSize * 0.1)
			for kind, share in pairs(oldShares) do
				assert.near(share, newShares[kind], 0.05, kind)
			end
		end)
	end)
end)

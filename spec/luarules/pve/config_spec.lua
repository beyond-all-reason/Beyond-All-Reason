-- luarules/pve/config.lua with the real spawn_defs files

local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ALL_UNITS = PveSpawner.realDefs()
local WAVE_TYPES = { "airWave", "specialWave", "basicWave", "smallWave", "largerWave", "hugeWave", "epicWave" }

-- The wave type choice as both gadgets had it inline at 799ad92066: what waveTypes and waveRules have to repeat.
local OLD_WAVE = {}

function OLD_WAVE.raptor(waveParameters, config, mRandom, techAnger)
	waveParameters.baseCooldown = waveParameters.baseCooldown - 1
	waveParameters.airWave.cooldown = waveParameters.airWave.cooldown - 1
	waveParameters.basicWave.cooldown = waveParameters.basicWave.cooldown - 1
	waveParameters.specialWave.cooldown = waveParameters.specialWave.cooldown - 1
	waveParameters.smallWave.cooldown = waveParameters.smallWave.cooldown - 1
	waveParameters.largerWave.cooldown = waveParameters.largerWave.cooldown - 1
	waveParameters.hugeWave.cooldown = waveParameters.hugeWave.cooldown - 1
	waveParameters.epicWave.cooldown = waveParameters.epicWave.cooldown - 1

	waveParameters.waveSpecialPercentage = mRandom(5, 25)
	waveParameters.waveAirPercentage = mRandom(5, 33)

	waveParameters.waveSizeMultiplier = mRandom(5, 20) * 0.1
	waveParameters.waveTimeMultiplier = mRandom(5, 20) * 0.1

	if waveParameters.baseCooldown <= 0 then
		-- special waves
		if
			techAnger > config.airStartAnger
			and waveParameters.airWave.cooldown <= 0
			and mRandom() <= config.spawnChance
		then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.airWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = mRandom(5, 25)
			waveParameters.waveAirPercentage = 75
			waveParameters.waveSizeMultiplier = 2
			waveParameters.waveTimeMultiplier = 2
		elseif waveParameters.specialWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.specialWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = 50
			waveParameters.waveAirPercentage = mRandom(5, 33)

			waveParameters.waveSizeMultiplier = 2
			waveParameters.waveTimeMultiplier = 2
		elseif waveParameters.basicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.basicWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = 0
			waveParameters.waveAirPercentage = 0

			waveParameters.waveSizeMultiplier = 2
			waveParameters.waveTimeMultiplier = 2
		elseif waveParameters.smallWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.smallWave.cooldown = mRandom(0, 10)

			waveParameters.waveSizeMultiplier = 0.5
			waveParameters.waveTimeMultiplier = 0.5
		elseif waveParameters.largerWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.largerWave.cooldown = mRandom(0, 25)

			waveParameters.waveSizeMultiplier = 1.5
			waveParameters.waveTimeMultiplier = 1.5

			waveParameters.waveAirPercentage = mRandom(5, 20)
			waveParameters.waveSpecialPercentage = mRandom(5, 20)
		elseif waveParameters.hugeWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.hugeWave.cooldown = mRandom(0, 50)

			waveParameters.waveSizeMultiplier = 3
			waveParameters.waveTimeMultiplier = 2

			waveParameters.waveAirPercentage = mRandom(5, 15)
			waveParameters.waveSpecialPercentage = mRandom(5, 15)
		elseif waveParameters.epicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.epicWave.cooldown = mRandom(0, 100)

			waveParameters.waveSizeMultiplier = 5
			waveParameters.waveTimeMultiplier = 2.5

			waveParameters.waveAirPercentage = mRandom(5, 10)
			waveParameters.waveSpecialPercentage = mRandom(5, 10)
		end
	end
end

function OLD_WAVE.scav(waveParameters, config, mRandom, techAnger)
	waveParameters.baseCooldown = waveParameters.baseCooldown - 1
	waveParameters.airWave.cooldown = waveParameters.airWave.cooldown - 1
	waveParameters.basicWave.cooldown = waveParameters.basicWave.cooldown - 1
	waveParameters.specialWave.cooldown = waveParameters.specialWave.cooldown - 1
	waveParameters.smallWave.cooldown = waveParameters.smallWave.cooldown - 1
	waveParameters.largerWave.cooldown = waveParameters.largerWave.cooldown - 1
	waveParameters.hugeWave.cooldown = waveParameters.hugeWave.cooldown - 1
	waveParameters.epicWave.cooldown = waveParameters.epicWave.cooldown - 1

	waveParameters.waveSpecialPercentage = mRandom(5, 50)
	waveParameters.waveAirPercentage = mRandom(10, 25)

	waveParameters.waveSizeMultiplier = 1
	waveParameters.waveTimeMultiplier = 1

	if waveParameters.baseCooldown <= 0 or math.max(1, techAnger) < config.tierConfiguration[2].minAnger then
		-- special waves
		if math.max(1, techAnger) < config.tierConfiguration[2].minAnger then
			waveParameters.waveSizeMultiplier =
				math.min(waveParameters.waveSizeMultiplier, math.max(1, techAnger) * 0.1)
			waveParameters.waveTimeMultiplier =
				math.min(waveParameters.waveTimeMultiplier, math.max(1, techAnger) * 0.1)

			waveParameters.waveAirPercentage = 20
			waveParameters.waveSpecialPercentage = 0
		elseif
			waveParameters.waveTechAnger > config.airStartAnger
			and waveParameters.airWave.cooldown <= 0
			and mRandom() <= config.spawnChance
		then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.airWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = 0
			waveParameters.waveAirPercentage = 50
			waveParameters.waveSizeMultiplier = 2
			waveParameters.waveTimeMultiplier = 0.5
		elseif waveParameters.specialWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.specialWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = 50
			waveParameters.waveAirPercentage = 0
		elseif waveParameters.basicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.basicWave.cooldown = mRandom(0, 10)

			waveParameters.waveSpecialPercentage = 0
			waveParameters.waveAirPercentage = 0
		elseif waveParameters.smallWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.smallWave.cooldown = mRandom(0, 10)

			waveParameters.waveSizeMultiplier = 0.5
			waveParameters.waveTimeMultiplier = 0.5
		elseif waveParameters.largerWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.largerWave.cooldown = mRandom(0, 25)

			waveParameters.waveSizeMultiplier = 1.5
			waveParameters.waveTimeMultiplier = 1.25

			waveParameters.waveAirPercentage = mRandom(5, 20)
			waveParameters.waveSpecialPercentage = mRandom(5, 40)
		elseif waveParameters.hugeWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.hugeWave.cooldown = mRandom(0, 50)

			waveParameters.waveSizeMultiplier = 3
			waveParameters.waveTimeMultiplier = 1.5

			waveParameters.waveAirPercentage = mRandom(5, 15)
			waveParameters.waveSpecialPercentage = mRandom(5, 25)
		elseif waveParameters.epicWave.cooldown <= 0 and mRandom() <= config.spawnChance then
			waveParameters.baseCooldown = mRandom(0, 2)
			waveParameters.epicWave.cooldown = mRandom(0, 100)

			waveParameters.waveSizeMultiplier = 5
			waveParameters.waveTimeMultiplier = 2.5

			waveParameters.waveAirPercentage = mRandom(5, 10)
			waveParameters.waveSpecialPercentage = mRandom(5, 10)
		end
	end
end

-- A game's math.random that writes down every call. Its own generator, so both sides get the same numbers.
local function newDice(seed)
	local dice = { calls = {} }
	local state = seed
	function dice.random(low, high)
		state = (state * 171) % 30269
		local value = state / 30269
		if low then
			value = low + math.floor(value * (high - low + 1))
		end
		dice.calls[#dice.calls + 1] = ("%s..%s=%.9g"):format(tostring(low), tostring(high), value)
		return value
	end
	return dice
end

local function newWaveParameters()
	local waveParameters = {
		baseCooldown = 5,
		waveSizeMultiplier = 1,
		waveTimeMultiplier = 1,
		waveAirPercentage = 20,
		waveSpecialPercentage = 33,
		waveTechAnger = 0,
	}
	for _, name in ipairs(WAVE_TYPES) do
		waveParameters[name] = { cooldown = 10 }
	end
	return waveParameters
end

-- every field in a fixed order, numbers to the last bit
local function written(waveParameters)
	local fields = {}
	for name, value in pairs(waveParameters) do
		value = type(value) == "table" and value.cooldown or value
		fields[#fields + 1] = ("%s=%.17g"):format(name, value)
	end
	table.sort(fields)
	return table.concat(fields, " ")
end

local function loadPveConfig(random, echo)
	local env = SpecEnv.new({
		math = { random = random },
		UnitDefNames = ALL_UNITS.byName,
		Spring = { Echo = echo },
	})
	return SpecEnv.include(env, "luarules/pve/config.lua")
end

for _, mode in ipairs({ "raptor", "scav" }) do
	describe(mode .. " wave types", function()
		-- around airStartAnger (0 or 10000), around the anger the early wave of scavengers ends at (5), and the ends
		local ANGERS = { 0, 0.001, 0.5, 1, 1.7, 3, 4.999, 5, 5.001, 30, 99.9, 500, 999, 9999, 10000, 10001 }

		---Both versions over the same waves, each with its own state and dice. Returns how often each type was chosen.
		local function assertSameWaves(config, waves, seed)
			local situation = newDice(seed + 1000)
			local oldDice, sharedDice = newDice(seed), newDice(seed)
			local PveConfig = loadPveConfig(sharedDice.random)
			local old, new = newWaveParameters(), newWaveParameters()
			local chosen = { early = 0, none = 0 }
			for wave = 1, waves do
				local techAnger = ANGERS[situation.random(1, #ANGERS)]
				-- the scavengers' air wave goes by the anger of the last wave, which has their difficulty in it
				local anger = mode == "scav" and ANGERS[situation.random(1, #ANGERS)] or techAnger
				old.waveTechAnger, new.waveTechAnger = anger, anger
				if situation.random(1, 4) == 1 then -- else they run on, as in a game
					old.baseCooldown = situation.random(-1, 3)
					new.baseCooldown = old.baseCooldown
					for _, name in ipairs(WAVE_TYPES) do
						old[name].cooldown = situation.random(-2, 4)
						new[name].cooldown = old[name].cooldown
					end
				end
				oldDice.calls, sharedDice.calls = {}, {}

				OLD_WAVE[mode](old, config, oldDice.random, techAnger)
				PveConfig.coolDownWaveTypes(new, config.waveTypes)
				local ready = {}
				for _, name in ipairs(WAVE_TYPES) do
					ready[name] = new[name].cooldown
				end
				PveConfig.chooseWaveType(new, config, anger, techAnger)

				local where = ("wave %d, anger %s, tech anger %s"):format(wave, anger, techAnger)
				assert.equal(table.concat(oldDice.calls, " "), table.concat(sharedDice.calls, " "), where)
				assert.equal(written(old), written(new), where)

				local choice = mode == "scav" and techAnger < 5 and "early" or "none"
				for _, name in ipairs(WAVE_TYPES) do
					if new[name].cooldown ~= ready[name] then
						choice = name
					end
				end
				chosen[choice] = (chosen[choice] or 0) + 1
			end
			return chosen
		end

		for rank, difficulty in ipairs(PveSpawner.choices(mode .. "_difficulty")) do
			it("roll and write what the old code did, on " .. difficulty, function()
				local config = PveSpawner.loadConfig(mode, ALL_UNITS, { [mode .. "_difficulty"] = difficulty })
				local chosen = assertSameWaves(config, 3000, rank)
				for _, name in ipairs(WAVE_TYPES) do
					assert.is_true((chosen[name] or 0) >= 5, name)
				end
				assert.is_true(chosen.none > 0)
				assert.equal(mode == "scav", chosen.early > 0)
			end)
		end

		it("roll and write what the old code did when aircraft are restricted", function()
			local config = PveSpawner.loadConfig(mode, ALL_UNITS, { unit_restrictions_noair = true })
			local chosen = assertSameWaves(config, 3000, 7)
			assert.is_true(chosen.airWave > 0) -- only at an anger above 10000, which no game has
			assert.is_true(chosen.airWave < chosen.specialWave / 2)
		end)
	end)
end

describe("wave types of any config", function()
	local function choose(config, waveParameters, techAnger, random)
		local PveConfig = loadPveConfig(random)
		PveConfig.chooseWaveType(waveParameters, config, techAnger, techAnger)
		return waveParameters
	end

	it("roll the whole range of a multiplier in tenths, also of ends that are no exact fractions", function()
		local ranges = {}
		local config = {
			spawnChance = 1,
			waveTypes = {},
			waveRules = {
				baseCooldown = 0,
				defaultWave = {
					waveSpecialPercentage = 1,
					waveAirPercentage = 2,
					waveSizeMultiplier = { 0.7, 2.3 },
					waveTimeMultiplier = { 0.3, 1.1 },
				},
			},
		}
		local waveParameters = newWaveParameters()
		choose(config, waveParameters, 50, function(low, high)
			ranges[#ranges + 1] = { low, high }
			return high
		end)
		assert.are.same({ { 7, 23 }, { 3, 11 } }, ranges)
		assert.near(2.3, waveParameters.waveSizeMultiplier, 1e-6)
		assert.near(1.1, waveParameters.waveTimeMultiplier, 1e-6)
	end)
end)

describe("squad pools", function()
	-- what the gadgets ask for: each kind, and whether it exists as aircraft
	local REQUESTS = {
		{ kind = "basic", isAir = false },
		{ kind = "basic", isAir = true },
		{ kind = "special", isAir = false },
		{ kind = "special", isAir = true },
		{ kind = "healer", isAir = false },
	}
	local SURFACES = { "land", "sea" }

	-- The condition both gadgets had on a random row of the config, specialRandom <= 1 as allowEarly.
	local function couldSpawn(potentialSquad, techAnger, allowEarly)
		return (potentialSquad.minAnger <= techAnger and potentialSquad.maxAnger >= techAnger)
			or (
				allowEarly
				and math.max(10, potentialSquad.minAnger - 30) <= techAnger
				and math.max(40, potentialSquad.maxAnger - 30) >= techAnger
			)
	end

	local function poolName(mode, request, surface)
		local name = request.kind .. (request.isAir and "Air" or "")
		if mode == "scav" then
			name = name .. (surface == "land" and "Land" or "Sea")
		end
		return name
	end

	---How many of the possible rolls give each squad, by its units table, and how many rolls there are.
	local function newOdds(PveConfig, dice)
		return function(pools, kind, isAir, surface, anger, allowEarly)
			local odds = {}
			dice.ticket, dice.sides, dice.calls = 1, 0, 0
			local squad = PveConfig.pickSquad(pools, kind, isAir, surface, anger, allowEarly)
			local sides = dice.sides
			assert(dice.calls == (squad and 1 or 0), "a pick is one random call")
			for ticket = 1, sides do
				dice.ticket = ticket
				squad = PveConfig.pickSquad(pools, kind, isAir, surface, anger, allowEarly)
				odds[squad.units] = (odds[squad.units] or 0) + 1
			end
			return odds, sides
		end
	end

	local function newTicketDice()
		local dice = { ticket = 1, sides = 0, calls = 0 }
		function dice.random(low, high)
			assert(low == 1 and high >= 1, "a roll among nothing")
			dice.sides = high
			dice.calls = dice.calls + 1
			return dice.ticket
		end
		return dice
	end

	-- every squad with its units and anger, in an order of its own
	local function squadList(options)
		local list = {}
		for name, squads in pairs(options) do
			for _, squad in ipairs(squads) do
				local units = {}
				for _, entry in ipairs(squad.units) do
					units[#units + 1] = entry.count .. " " .. entry.unit
				end
				list[#list + 1] = ("%s %g %g %s"):format(
					name,
					squad.minAnger,
					squad.maxAnger,
					table.concat(units, ", ")
				)
			end
		end
		table.sort(list)
		return table.concat(list, "\n")
	end

	-- every whole anger in a mixed order, then some between, then the ends the others do not reach
	local ANGERS = {}
	for i = 0, 999 do
		ANGERS[#ANGERS + 1] = (i * 617) % 1000
	end
	for i = 0, 99 do
		ANGERS[#ANGERS + 1] = i * 1.37 + 0.01
	end
	ANGERS[#ANGERS + 1] = 999.99
	ANGERS[#ANGERS + 1] = 1000

	for _, mode in ipairs({ "raptor", "scav" }) do
		local function forEachConfig(visit)
			for _, difficulty in ipairs(PveSpawner.choices(mode .. "_difficulty")) do
				visit({ [mode .. "_difficulty"] = difficulty })
			end
			visit({ unit_restrictions_noair = true })
		end

		it("give every " .. mode .. " squad the odds it has in the config, at every anger", function()
			local dice = newTicketDice()
			local PveConfig = loadPveConfig(dice.random, function(...)
				error(table.concat({ ... }, " ")) -- no squad of the real configs has an invalid unit
			end)
			local oddsOf = newOdds(PveConfig, dice)
			local checked = {}
			forEachConfig(function(modOptions)
				local options = PveSpawner.loadConfig(mode, ALL_UNITS, modOptions).squadSpawnOptionsTable
				local list = squadList(options)
				local pools = PveConfig.buildSquadPools(options)
				assert.equal(list, squadList(options))

				local reached = {}
				for _, request in ipairs(REQUESTS) do
					for _, surface in ipairs(SURFACES) do
						local name = poolName(mode, request, surface)
						local rows = options[name]
						reached[name] = true
						local key = surface .. squadList({ [name] = rows })
						local angers = checked[key] and {} or ANGERS -- difficulties share most pools
						checked[key] = true
						local possible = 0
						for _, anger in ipairs(angers) do
							for _, allowEarly in ipairs({ false, true }) do -- both at one anger, as in a wave
								local expected, total = {}, 0
								for _, row in ipairs(rows) do
									if couldSpawn(row, anger, allowEarly) then
										expected[row.units] = (expected[row.units] or 0) + 1
										total = total + 1
									end
								end
								local odds, sides =
									oddsOf(pools, request.kind, request.isAir, surface, anger, allowEarly)
								local where = ("%s, anger %s, early %s"):format(name, anger, tostring(allowEarly))
								assert(sides == total, where)
								for units, weight in pairs(expected) do
									assert(odds[units] == weight, where)
								end
								for units in pairs(odds) do
									assert(expected[units], where)
								end
								possible = possible + math.min(total, 1)
							end
						end
						assert.is_true(possible > 1.8 * #angers or #angers == 0, name)
					end
				end
				for name in pairs(options) do -- all of them are picked from, but for the commanders
					assert.equal(reached[name] or false, pools[name] ~= nil, name)
					assert.is_true(reached[name] or name == "commanders" or name == "decoyCommanders", name)
				end
			end)
		end)

		it("give the " .. mode .. " gadget no aircraft when they are restricted", function()
			local dice = newTicketDice()
			local PveConfig = loadPveConfig(dice.random)
			local oddsOf = newOdds(PveConfig, dice)
			local function countAircraft(modOptions)
				local config = PveSpawner.loadConfig(mode, ALL_UNITS, modOptions)
				local pools = PveConfig.buildSquadPools(config.squadSpawnOptionsTable)
				local aircraft, squads = 0, 0
				for _, request in ipairs(REQUESTS) do
					for _, surface in ipairs(SURFACES) do
						for anger = 0, 999, 3 do
							if not request.isAir or anger > config.airStartAnger then -- the gadgets' condition
								for units in pairs(oddsOf(pools, request.kind, request.isAir, surface, anger, true)) do
									squads = squads + 1
									for _, entry in ipairs(units) do
										if ALL_UNITS.byName[entry.unit].canFly then
											aircraft = aircraft + 1
										end
									end
								end
							end
						end
					end
				end
				assert.is_true(squads > 0)
				return aircraft
			end
			assert.is_true(countAircraft({}) > 0)
			assert.equal(0, countAircraft({ unit_restrictions_noair = true }))
		end)
	end

	it("are picked from as often as the weights say", function()
		local dice = newDice(4711)
		local PveConfig = loadPveConfig(dice.random)
		for _, case in ipairs({ { "raptor", "special", 60 }, { "scav", "basic", 30 } }) do
			local mode, kind, anger = unpack(case)
			local options = PveSpawner.loadConfig(mode, ALL_UNITS).squadSpawnOptionsTable
			local expected, total = {}, 0
			for _, row in ipairs(options[poolName(mode, { kind = kind }, "land")]) do
				if couldSpawn(row, anger, false) then
					expected[row.units] = (expected[row.units] or 0) + 1
					total = total + 1
				end
			end
			local pools = PveConfig.buildSquadPools(options)
			local DRAWS = 20000
			local picked = {}
			for _ = 1, DRAWS do
				local units = PveConfig.pickSquad(pools, kind, false, "land", anger, false).units
				picked[units] = (picked[units] or 0) + 1
			end
			for units, weight in pairs(expected) do
				local share = weight / total
				local deviation = math.sqrt(DRAWS * share * (1 - share))
				assert.near(DRAWS * share, picked[units] or 0, 5 * deviation, units[1].unit)
			end
		end
	end)

	it("give nothing, without a roll, when no squad can come", function()
		local PveConfig = loadPveConfig(function()
			error("rolled")
		end)
		local pools = PveConfig.buildSquadPools({
			basic = { { units = { { count = 1, unit = "armpw" } }, minAnger = 100, maxAnger = 200 } },
			healer = {},
		})
		assert.is_nil(PveConfig.pickSquad(pools, "basic", false, nil, 50, true))
		assert.is_nil(PveConfig.pickSquad(pools, "basic", false, nil, 99, false))
		assert.is_nil(PveConfig.pickSquad(pools, "basic", false, nil, 201, true))
		assert.is_nil(PveConfig.pickSquad(pools, "healer", false, nil, 50, true))
	end)

	it("leave out units the game does not have, and report each once", function()
		local echoed = {}
		local dice = newTicketDice()
		local PveConfig = loadPveConfig(dice.random, function(...)
			echoed[#echoed + 1] = table.concat({ ... }, " ")
		end)
		local gone = { { count = 2, unit = "no_such_unit" } }
		local mixed = { { count = 2, unit = "no_such_unit" }, { count = 3, unit = "armpw" }, { unit = "armck" } }
		local whole = { { count = 4, unit = "armpw" } }
		local options = {
			basic = {
				{ units = gone, minAnger = 0, maxAnger = 100, weight = 2 },
				{ units = gone, minAnger = 0, maxAnger = 100, weight = 2 },
				{ units = mixed, minAnger = 0, maxAnger = 100, weight = 2 },
				{ units = mixed, minAnger = 0, maxAnger = 100, weight = 2 },
				{ units = whole, minAnger = 0, maxAnger = 100, weight = 1 },
				{ units = whole, minAnger = 50, maxAnger = 150, weight = 1 },
			},
			commanders = { no_such_commander = { minAnger = 0, maxAnger = 100, maxAlive = 1 } },
		}
		local before = table.copy(options)
		local pools = PveConfig.buildSquadPools(options)
		assert.are.same(before, options)
		assert.are.same({
			"[ERROR] Invalid Squad Unit Name no_such_unit",
			"[ERROR] Invalid Squad Unit Count armck",
		}, echoed)
		assert.is_nil(pools.commanders)
		assert.are.same({
			{ units = { { count = 3, unit = "armpw" } }, minAnger = 0, maxAnger = 100, weight = 2 },
			{ units = whole, minAnger = 0, maxAnger = 100, weight = 1 },
			{ units = whole, minAnger = 50, maxAnger = 150, weight = 1 }, -- the same units at another anger
		}, { unpack(pools.basic) })
	end)

	it("are picked from without allocating", function()
		local PveConfig = loadPveConfig(function()
			return 1
		end)
		for mode, surface in pairs({ raptor = false, scav = "sea" }) do
			local pools = PveConfig.buildSquadPools(PveSpawner.loadConfig(mode, ALL_UNITS).squadSpawnOptionsTable)
			local function pickAtEveryAnger()
				for anger = 0, 999 do
					for _, request in ipairs(REQUESTS) do
						PveConfig.pickSquad(pools, request.kind, request.isAir, surface or nil, anger, anger % 2 == 0)
						PveConfig.pickSquad(pools, request.kind, request.isAir, surface or nil, anger, anger % 2 == 1)
					end
				end
			end
			pickAtEveryAnger()
			collectgarbage("collect")
			collectgarbage("stop")
			local before = collectgarbage("count")
			pickAtEveryAnger()
			local after = collectgarbage("count")
			collectgarbage("restart")
			assert.near(before, after, 1, mode) -- in KB, for 10000 picks
		end
	end)
end)

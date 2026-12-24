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

local function loadPveConfig(random)
	local env = SpecEnv.new({ math = { random = random } })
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

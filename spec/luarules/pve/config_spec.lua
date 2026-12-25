-- luarules/pve/config.lua: wave types with small configs, squad pools and the checks with the real spawn_defs files

local PveSupport = VFS.Include("spec/luarules/pve/support.lua")
local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ALL_UNITS = PveSpawner.realDefs()

local function loadPveConfig(random, echo)
	local env = SpecEnv.new({
		math = { random = random },
		UnitDefNames = ALL_UNITS.byName,
		Spring = { Echo = echo },
	})
	return SpecEnv.include(env, "luarules/pve/config.lua")
end

describe("wave types", function()
	local waveParameters, config ---@type table<string, any>, table<string, any>
	local rolls, results ---@type string[], number[]
	local PveConfig = loadPveConfig(function(low, high)
		rolls[#rolls + 1] = low and low .. " to " .. high or "chance"
		return assert(table.remove(results, 1), "a roll too many")
	end)

	-- The next results of the dice; what they were asked for is written into rolls.
	local function setRolls(...)
		rolls, results = {}, { ... }
	end

	before_each(function()
		waveParameters = { baseCooldown = 1 }
		config = {
			spawnChance = 0.5,
			waveTypes = {
				{
					name = "raid",
					minAnger = 20,
					firstCooldown = { 5, 15 },
					cooldown = { 1, 9 },
					waveSpecialPercentage = { 40, 60 },
					waveAirPercentage = { 70, 90 },
					waveSizeMultiplier = { 1.5, 2.5 },
					waveTimeMultiplier = { 0.3, 0.7 },
				},
				{ name = "siege", firstCooldown = 7, cooldown = 4, waveSizeMultiplier = 3 },
			},
			waveRules = {
				baseCooldown = { 0, 2 },
				defaultWave = {
					waveSpecialPercentage = { 5, 25 },
					waveAirPercentage = { 10, 30 },
					waveSizeMultiplier = { 0.5, 2 },
					waveTimeMultiplier = 1,
				},
			},
		}
	end)

	local function start(raidCooldown, siegeCooldown)
		setRolls(raidCooldown)
		config.waveTypes[2].firstCooldown = siegeCooldown
		PveConfig.startWaveTypes(waveParameters, config)
	end

	local function assertWave(special, air, size, time)
		assert.equal(special, waveParameters.waveSpecialPercentage)
		assert.equal(air, waveParameters.waveAirPercentage)
		assert.near(size, waveParameters.waveSizeMultiplier, 1e-6)
		assert.near(time, waveParameters.waveTimeMultiplier, 1e-6)
	end

	local function assertCooldowns(base, raid, siege)
		assert.same(
			{ base, raid, siege },
			{ waveParameters.baseCooldown, waveParameters.raid.cooldown, waveParameters.siege.cooldown }
		)
	end

	it("start with the first cooldown of each row, and count down with every wave", function()
		start(12, 7)
		assert.same({ "5 to 15" }, rolls)
		assertCooldowns(1, 12, 7)
		PveConfig.coolDownWaveTypes(waveParameters, config.waveTypes)
		PveConfig.coolDownWaveTypes(waveParameters, config.waveTypes)
		assertCooldowns(-1, 10, 5)
	end)

	it("are the first ready one that passes the spawn chance, rolled in a fixed order", function()
		start(0, 0)
		waveParameters.baseCooldown = 0
		-- the default wave, the chance of raids, their two cooldowns, their settings
		setRolls(6, 11, 5, 0.5, 2, 8, 80, 50, 21, 4)
		PveConfig.chooseWaveType(waveParameters, config, 21, 21)
		assert.same({
			"5 to 25",
			"10 to 30",
			"5 to 20",
			"chance",
			"0 to 2",
			"1 to 9",
			"70 to 90",
			"40 to 60",
			"15 to 25",
			"3 to 7",
		}, rolls)
		assertWave(50, 80, 2.1, 0.4)
		assertCooldowns(2, 8, 0)
	end)

	it("leave the next row its turn when one fails, and what a row does not set as in the default wave", function()
		start(0, 0)
		waveParameters.baseCooldown = 0
		setRolls(6, 11, 5, 0.51, 0.1, 1)
		PveConfig.chooseWaveType(waveParameters, config, 21, 21)
		assertWave(6, 11, 3, 1)
		assertCooldowns(1, 0, 4)
	end)

	it("do not come when all fail", function()
		start(0, 0)
		waveParameters.baseCooldown = 0
		setRolls(6, 11, 5, 0.51, 0.51)
		PveConfig.chooseWaveType(waveParameters, config, 21, 21)
		assertWave(6, 11, 0.5, 1)
		assertCooldowns(0, 0, 0)
	end)

	it("do not come before their cooldown, the one of all, and an anger above minAnger", function()
		for _, case in ipairs({
			{ base = 0, raid = 0, siege = 1, anger = 20, chances = 0 },
			{ base = 0, raid = 0, siege = 1, anger = 20.01, chances = 1 },
			{ base = 0, raid = 1, siege = 1, anger = 21, chances = 0 },
			{ base = 0, raid = -3, siege = 0, anger = 21, chances = 2 },
			{ base = 1, raid = 0, siege = 0, anger = 21, chances = 0 },
		}) do
			waveParameters = { baseCooldown = case.base }
			start(case.raid, 0)
			waveParameters.siege.cooldown = case.siege
			setRolls(6, 11, 5, 1, 1)
			PveConfig.chooseWaveType(waveParameters, config, case.anger, 0) -- tech anger is for the early wave only
			assert.equal(3 + case.chances, #rolls)
		end
	end)

	it("do not come instead of an early wave, which tech anger limits", function()
		config.waveRules.earlyWave = {
			belowAnger = 5,
			multiplierPerAnger = 0.2,
			waveSpecialPercentage = 3,
			waveAirPercentage = 4,
		}
		start(0, 0)
		waveParameters.baseCooldown = 0
		for _, case in ipairs({
			{ techAnger = 4, rolled = 20, size = 0.8, time = 0.8 },
			{ techAnger = 4, rolled = 7, size = 0.7, time = 0.8 }, -- a limit, not a factor
			{ techAnger = 0, rolled = 20, size = 0.2, time = 0.2 }, -- counts as 1
		}) do
			setRolls(6, 11, case.rolled)
			PveConfig.chooseWaveType(waveParameters, config, 999, case.techAnger)
			assertWave(3, 4, case.size, case.time)
			assertCooldowns(0, 0, 0)
		end
		setRolls(6, 11, 20, 1, 1)
		PveConfig.chooseWaveType(waveParameters, config, 999, 5)
		assertWave(6, 11, 2, 1)
	end)

	it("roll multipliers in tenths, never outside of a range", function()
		local defaultWave = config.waveRules.defaultWave
		start(0, 0)
		waveParameters.baseCooldown = 1
		for i = 1, 200 do -- a tenth is no exact number
			defaultWave.waveSizeMultiplier = { i / 10, i / 10 + 3 }
			setRolls(6, 11, i)
			PveConfig.chooseWaveType(waveParameters, config, 0, 0)
			assert.equal(i .. " to " .. i + 30, rolls[3])
		end
		defaultWave.waveSizeMultiplier = { 0.52, 1.97 }
		setRolls(6, 11, 19)
		PveConfig.chooseWaveType(waveParameters, config, 0, 0)
		assert.equal("6 to 19", rolls[3])
		assert.near(1.9, waveParameters.waveSizeMultiplier, 1e-6)
	end)

	it("stop the load with the name of the row when the config is wrong", function()
		local function assertRejected(message, adjust)
			local wrong = table.copy(config)
			adjust(wrong.waveTypes[1], wrong.waveRules, wrong.waveTypes)
			setRolls(5)
			local ok, err = pcall(PveConfig.startWaveTypes, { commanders = {} }, wrong)
			assert.is_false(ok, message)
			assert.is_truthy(err:find(message, 1, true), err)
		end
		assertRejected("raid has an unknown field waveAirPercent", function(row)
			row.waveAirPercent = 5
		end)
		assertRejected("raid has an unknown field minanger", function(row)
			row.minAnger, row.minanger = nil, 5
		end)
		assertRejected("raid has no cooldown", function(row)
			row.cooldown = nil
		end)
		assertRejected("raid has no firstCooldown", function(row)
			row.firstCooldown = nil
		end)
		assertRejected("wave type 1 has no name", function(row)
			row.name = nil
		end)
		assertRejected("the wave type name siege is already used", function(row)
			row.name = "siege"
		end)
		assertRejected("the wave type name commanders is already used", function(row)
			row.name = "commanders"
		end)
		for _, range in ipairs({ "5", { 5 }, { 1, 5, 9 }, { 9, 5 }, { 0.5, 2 }, { 1, "5" }, -1 }) do
			assertRejected("raid has a wrong cooldown", function(row)
				row.cooldown = range
			end)
		end
		for _, range in ipairs({ { 0.52, 0.58 }, { 2, 0.5 }, "2" }) do -- no tenth between the first two
			assertRejected("raid has a wrong waveSizeMultiplier", function(row)
				row.waveSizeMultiplier = range
			end)
		end
		assertRejected("waveRules has an unknown field healersChance", function(_, rules)
			rules.healersChance = 1
		end)
		assertRejected("waveRules has no baseCooldown", function(_, rules)
			rules.baseCooldown = nil
		end)
		assertRejected("defaultWave has no waveAirPercentage", function(_, rules)
			rules.defaultWave.waveAirPercentage = nil
		end)
		assertRejected("earlyWave has no belowAnger", function(_, rules)
			rules.earlyWave = { multiplierPerAnger = 1, waveSpecialPercentage = 0, waveAirPercentage = 0 }
		end)
		assertRejected("offWave has an unknown field healer", function(_, rules)
			rules.offWave = { air = true, healer = true }
		end)
		assertRejected("offWave has a wrong air", function(_, rules)
			rules.offWave = { air = 5, healers = true }
		end)
		assertRejected("waveRules has a wrong earlyBasicSquads", function(_, rules)
			rules.earlyBasicSquads = 1
		end)
		config.waveRules.offWave = { air = true, healers = false }
		config.waveRules.earlyBasicSquads = true
		start(5, 7)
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

	-- Super squads come up to 30 anger before their time, but not below 10, and until 40 at least.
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
		local state = 4711
		local PveConfig = loadPveConfig(function(low, high)
			state = (state * 171) % 30269
			return low + math.floor(state / 30269 * (high - low + 1))
		end)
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

	it("have a squad from its minAnger to its maxAnger, and as a super squad up to 30 before", function()
		local PveConfig = loadPveConfig(math.random)
		for _, case in ipairs({
			{ minAnger = 50, maxAnger = 100, regular = { 50, 100 }, early = { 20, 100 } },
			{ minAnger = 35, maxAnger = 36, regular = { 35, 36 }, early = { 10, 40 } },
		}) do
			local pools = PveConfig.buildSquadPools({
				special = {
					{
						units = { { count = 1, unit = "armpw" } },
						minAnger = case.minAnger,
						maxAnger = case.maxAnger,
					},
				},
			})
			for anger = 0, 120 do
				for allowEarly, span in pairs({ [false] = case.regular, [true] = case.early }) do
					local comes = PveConfig.pickSquad(pools, "special", false, nil, anger, allowEarly) ~= nil
					assert.equal(anger >= span[1] and anger <= span[2], comes, anger)
				end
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

describe("settings of a mode", function()
	local function load(modeName, change)
		return PveSupport.newGame(modeName, { files = {}, config = change }).pve.config
	end

	it("load for both modes, on every difficulty", function()
		for modeName, prefix in pairs({ raptors = "raptor", scavengers = "scav" }) do
			for _, difficulty in ipairs(PveSpawner.choices(prefix .. "_difficulty")) do
				local options = { [prefix .. "_difficulty"] = difficulty }
				local config = PveSupport.newGame(modeName, { files = {}, options = options }).pve.config
				assert.equal(difficulty, table.getKeyOf(config.difficulties, config.difficulty))
			end
		end
	end)

	it("of scavengers have their neutral names, and pools by surface", function()
		local raw = PveSpawner.loadConfig("scav", ALL_UNITS)
		local config = load("scavengers")
		assert.equal(raw.scavSpawnRate, config.spawnRate)
		assert.equal(raw.maxScavs, config.maxUnits)
		assert.equal(raw.scavPerPlayerMultiplier, config.difficultyParameters[config.difficulty].perPlayerMultiplier)
		local turret = config.turrets.armllt_scav
		assert.same({ 0, 1000, "land" }, { turret.minAnger, turret.maxAnger, turret.surfaceType })
		assert.are.same({
			"basicAirLand",
			"basicAirSea",
			"basicLand",
			"basicSea",
			"healerLand",
			"healerSea",
			"specialAirLand",
			"specialAirSea",
			"specialLand",
			"specialSea",
		}, table.sortedKeys(config.squadPools))
		assert.is_table(config.unprocessedScavTurrets) -- for ai_ruins.lua, with its old names
	end)

	it("of scavengers give the units the roles that their own spawner gives them", function()
		local spawnTimeMult = 2
		local config = PveSupport.newGame(
			"scavengers",
			{ files = {}, options = { scav_spawntimemult = spawnTimeMult } }
		).pve.config
		local ROLES = {
			squadarmpwt4_scav = { "artillery", 10, "squad" },
			armvadert4_scav = { "kamikaze", 100, "squad" },
			armfig_scav = { "aircraft", 100, "random" },
			armrectr_scav = { "healer", 20, "random" },
			armca_scav = { "healer", 20, "random" }, -- flies
			armcom_scav = { "healer", 20, "random" },
			cormandot4_scav = { "roamer", 10, "random" },
		}
		for name, expected in pairs(ROLES) do
			local role = config.roleOfDef[ALL_UNITS.byName[name].id]
			assert.same(
				{ expected[1], expected[2] * spawnTimeMult, expected[3] },
				{ role.name, role.life, role.target },
				name
			)
			assert.is_nil(role.regroup)
		end
		assert.is_nil(config.roleOfDef[ALL_UNITS.byName.armpw_scav.id])
		assert.equal(20, config.roleByName.raid.life)
	end)

	it("stop the load with the reason when one is missing or wrong", function()
		local function assertRejected(message, change)
			for _, modeName in ipairs({ "raptors", "scavengers" }) do
				local ok, err = pcall(load, modeName, change)
				assert.is_false(ok, message)
				assert.is_truthy(err:find(message, 1, true), err)
			end
		end
		for _, name in ipairs({ "squadRoles", "placement", "burrowRules", "bossRules", "targetWeights", "friendlyFire" }) do
			assertRejected("the setting " .. name .. " is missing", function(config)
				config[name] = nil
			end)
		end
		assertRejected("the setting berserkSpread is wrong", function(config)
			config.berserkSpread = "far"
		end)
		assertRejected("the setting highValueChance is missing", function(config)
			config.highValueTargets, config.highValueChance, config.highValueChanceMax = {}, nil, 1
		end)
		assertRejected("bossRules has a wrong staggerDivisor", function(config)
			config.bossRules.staggerDivisor = "roots"
		end)
		assertRejected("bossRules has no earlySpawnDelay", function(config)
			config.bossRules.earlySpawnDelay = nil
		end)
		assertRejected("burrowRules has an unknown field avoidShores", function(config)
			config.burrowRules.avoidShores = true
		end)
		assertRejected("burrowUnitsList has an unknown unit hive", function(config)
			config.burrowUnitsList.hive = { minAnger = 0, maxAnger = 5 }
		end)
		assertRejected("armpw has no maxAnger", function(config)
			config.burrowUnitsList.armpw = { minAnger = 0 }
		end)
		assertRejected("the setting randomTargetSpread is missing", function(config)
			config.randomTargetSpread = nil
		end)
		assertRejected("burrowOrder does not have the same units as burrowUnitsList", function(config)
			config.burrowOrder = { "scavbeacon_t1_scav", "raptor_hive", "armpw" }
		end)
		assertRejected("placement has no steps for avoid", function(config)
			config.placement.avoid = {}
		end)
		assertRejected("step 2 of the placement avoid has a wrong area", function(config)
			config.placement.avoid[2].area = "box"
		end)
		assertRejected("step 1 of the placement avoid has a wrong hideFrom", function(config)
			config.placement.avoid[1].hideFrom = { "los", "sonar" }
		end)
		assertRejected("step 1 of the placement turret has an unknown field try", function(config)
			config.placement.turret[1].try = 5
		end)
	end)

	it("need no rules for a boss without a boss", function()
		load("raptors", function(config)
			config.queenName, config.bossRules = nil, nil
		end)
	end)
end)

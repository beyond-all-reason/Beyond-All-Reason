-- luarules/pve/formulas.lua against the inline code both gadgets had at 799ad92066, and against hand-made numbers

local PveSpawner = VFS.Include("spec/support/pve_spawner.lua")
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ALL_UNITS = PveSpawner.realDefs()
local MODES = {
	raptor = {
		bossTime = "queenTime",
		perPlayer = { "maxBurrows", "maxRaptors", "minRaptors" },
		share = "raptorPerPlayerMultiplier",
		turrets = "raptorTurrets",
		turretAnger = { "minQueenAnger", "maxQueenAnger" },
	},
	scav = {
		bossTime = "bossTime",
		perPlayer = { "maxBurrows", "maxScavs", "minScavs" },
		share = "scavPerPlayerMultiplier",
		turrets = "scavTurrets",
		turretAnger = { "minBossAnger", "maxBossAnger" },
	},
}

local function clamp(value, low, high) -- an engine addition to the math library
	return math.min(math.max(value, low), high)
end

local PveFormulas = SpecEnv.include(SpecEnv.new({ math = { clamp = clamp } }), "luarules/pve/formulas.lua")

-- The inline code, one version where the gadgets differed only in the names.
local old = {}

function old.scaleByPlayers(base, perPlayerMultiplier, teams)
	return (base * (1 - perPlayerMultiplier)) + (base * perPlayerMultiplier) * teams
end

function old.techAnger(t, gracePeriodInitial, graceperiodmult, bossTime, bosstimemult, pastFirstBoss, economyScale)
	local techAnger
	if pastFirstBoss or graceperiodmult <= 1 then
		techAnger = (t - gracePeriodInitial) / ((bossTime / bosstimemult) - gracePeriodInitial) * 100
	else
		techAnger = (t - (gracePeriodInitial / graceperiodmult))
			/ ((bossTime / bosstimemult) - (gracePeriodInitial / graceperiodmult))
			* 100
	end
	techAnger = math.ceil(techAnger * ((economyScale * 0.5) + 0.5))
	techAnger = clamp(techAnger, 0, 999)
	return techAnger
end

function old.raptorQueenAnger(t, gracePeriod, queenTime, queenAngerAggressionLevel)
	return clamp(math.ceil((t - gracePeriod) / (queenTime - gracePeriod) * 100) + queenAngerAggressionLevel, 0, 100)
end

function old.scavBossAnger(t, gracePeriod, bossTime, bossAngerAggressionLevel)
	local bossAnger = math.ceil((t - gracePeriod) / (bossTime - gracePeriod) * 100 + bossAngerAggressionLevel)
	bossAnger = clamp(bossAnger, 0, 100)
	return bossAnger
end

function old.aggressionGain(playerAggression, bossTime)
	return (playerAggression * 0.01) / (bossTime / 3600)
end

function old.waveSize(minWaveSize, maxWaveSize, techAnger, nSpawnedBosses, bossFightWaveSizeScale)
	if nSpawnedBosses == 0 then
		return (minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
	else
		return math.ceil(
			(minWaveSize + math.ceil((techAnger * 0.01) * (maxWaveSize - minWaveSize)))
				* (bossFightWaveSizeScale * 0.01)
		)
	end
end

function old.allowedTurrets(maxExisting, minBossAnger, maxBossAnger, techAnger)
	if techAnger <= 100 then
		return math.ceil(
			maxExisting * ((techAnger - minBossAnger) / (math.min(100 - minBossAnger, maxBossAnger - minBossAnger)))
		)
	else
		return math.ceil(maxExisting * (techAnger * 0.01))
	end
end

function old.damageToBoss(damage, healthPercentage)
	if healthPercentage > 50 then
		damage = damage * 2
	elseif healthPercentage > 25 then
	elseif healthPercentage > 10 then
		damage = damage * 0.75
	elseif healthPercentage > 5 then
		damage = damage * 0.5
	elseif healthPercentage <= 5 then
		damage = damage * 0.25
	end
	return damage
end

function old.damageByBoss(damage, healthPercentage)
	if healthPercentage > 50 then
		damage = damage * 0.25
	elseif healthPercentage > 25 then
		damage = damage * 0.5
	elseif healthPercentage > 10 then
		damage = damage * 0.75
	elseif healthPercentage > 5 then
	elseif healthPercentage <= 5 then
		damage = damage * 2
	end
	return damage
end

function old.resistanceGain(damage, resistMult)
	return damage * 5 * resistMult
end

function old.resistancePercent(resistanceDamage, aliveBossesMaxHealth)
	return math.min(resistanceDamage / aliveBossesMaxHealth, 0.95)
end

function old.resistedDamage(damage, resistPercent, currentlyStaggered)
	if currentlyStaggered then
		damage = damage - (damage * resistPercent * 0.5)
	else
		damage = damage - (damage * resistPercent)
	end
	return damage
end

function old.raptorStaggerLoss(damage, resistPercent, staggerMultiplier, nTotalQueens)
	return math.max(damage * 0.25, math.min(damage * (1 - resistPercent) * 2, damage))
		/ nTotalQueens
		* staggerMultiplier
end

function old.scavStaggerLoss(damage, resistPercent, staggerMult, nTotalBosses)
	local staggerDamage = math.max(damage * 0.25, math.min(damage * (1 - resistPercent) * 2, damage))
	return staggerDamage * staggerMult / math.sqrt(nTotalBosses)
end

-- to the last bit; 0 / 0 on both sides is the same
local function assertSame(expected, actual, ...)
	if expected ~= actual and (expected == expected or actual == actual) then
		error(("%.17g, was %.17g for %s"):format(actual, expected, table.concat({ ... }, ", ")), 2)
	end
end

local DAMAGES = { 0, 0.0001, 0.3, 1, 7.7, 33.3, 99.9, 1234.5, 40000, 1.6e6, 3.3e8 }
local RESISTANCES = { 0, 0.001, 0.1, 0.25, 0.49999, 0.5, 0.50001, 0.6, 0.7, 0.87499, 0.875, 0.87501, 0.9, 0.95 }
local TEAM_COUNTS = 32

for _, mode in ipairs({ "raptor", "scav" }) do
	local names = MODES[mode]
	describe(mode .. " formulas give what the inline code gave:", function()
		local config
		local rows = {}

		setup(function()
			config = PveSpawner.loadConfig(mode, ALL_UNITS)
			for _, row in pairs(config.difficultyParameters) do
				rows[#rows + 1] = row
			end
			assert(#rows >= 6)
		end)

		it("player scaling, from no team to 32, with lost teams that count in part", function()
			local shares = { config[names.share], 0, 0.1, 1 }
			local bases = {}
			for _, row in ipairs(rows) do
				for _, field in ipairs(names.perPlayer) do
					bases[#bases + 1] = row[field]
				end
			end
			for _, turret in pairs(config[names.turrets]) do
				bases[#bases + 1] = turret.spawnedPerWave
				bases[#bases + 1] = turret.maxExisting
			end
			for _, base in ipairs(bases) do
				for _, share in ipairs(shares) do
					for teams = 0, TEAM_COUNTS, 0.25 do -- teamDeathScaling can be a fraction
						local expected = old.scaleByPlayers(base, share, teams)
						assertSame(expected, PveFormulas.scaleByPlayers(base, share, teams), base, share, teams)
					end
				end
			end
		end)

		it("tech anger, over the times a host can set", function()
			for _, row in ipairs(rows) do
				for _, graceMult in ipairs({ 0.1, 0.5, 1, 1.1, 1.7, 3 }) do
					for _, bossMult in ipairs({ 0.1, 0.7, 1, 1.3, 2 }) do
						local grace = row.gracePeriod * graceMult
						local bossSecond = row[names.bossTime] * bossMult + grace
						for _, economyScale in ipairs({ 0.67, 1, 1.33, 5 }) do
							for _, past in ipairs({ false, true }) do
								local start = PveFormulas.techAngerStart(grace, graceMult, past)
								local bossDue = bossSecond / bossMult
								local function compare(t)
									local expected =
										old.techAnger(t, grace, graceMult, bossSecond, bossMult, past, economyScale)
									local actual = PveFormulas.techAnger(t, start, bossDue, economyScale)
									assertSame(expected, actual, t, grace, graceMult, bossMult, economyScale)
								end
								for step = 0, 60 do
									compare(math.floor(step / 25 * bossSecond) + 16 / 30)
									compare(start + step / 50 * (bossDue - start)) -- on whole numbers, where the last bit decides
								end
							end
						end
					end
				end
			end
		end)

		it("boss anger and its gain, with and without aggression", function()
			local oldAnger = mode == "raptor" and old.raptorQueenAnger or old.scavBossAnger
			for _, row in ipairs(rows) do
				local bossTime, grace = row[names.bossTime], row.gracePeriod
				local function compare(t)
					for _, level in ipairs({ 0, 0.0001, 0.49, 0.5, 3.3, 57.9, 99.99, 250 }) do
						local expected = oldAnger(t, grace, bossTime + grace, level)
						local actual = PveFormulas.bossAnger(t, grace, bossTime + grace, level, mode == "scav")
						assertSame(expected, actual, t, grace, bossTime, level)
					end
				end
				for second = -5, bossTime * 1.2, 11 do -- in an endless game scavengers ask before the grace period ends
					compare(grace + second + 16 / 30)
				end
				for percent = 0, 100 do
					compare(grace + percent / 100 * bossTime) -- on whole numbers, where the last bit decides
				end
				for aggression = 0, 300, 0.7 do
					local expected = old.aggressionGain(aggression, bossTime)
					assertSame(expected, PveFormulas.aggressionGain(aggression, bossTime), aggression, bossTime)
				end
			end
		end)

		it("wave size, at every tech anger", function()
			local _, maxSize, minSize = unpack(names.perPlayer)
			for _, row in ipairs(rows) do
				for _, teams in ipairs({ 0, 1, 2.5, 3, 6, 11, 15.3, 16 }) do
					local low = old.scaleByPlayers(row[minSize], config[names.share], teams)
					local high = old.scaleByPlayers(row[maxSize], config[names.share], teams)
					for techAnger = 0, 999 do
						local calm = old.waveSize(low, high, techAnger, 0, 1)
						assertSame(calm, PveFormulas.waveSize(low, high, techAnger, nil), low, high, techAnger)
						for _, scale in ipairs({ config.bossFightWaveSizeScale, 0, 7, 55, 150 }) do
							local fight = old.waveSize(low, high, techAnger, 1, scale)
							local actual = PveFormulas.waveSize(low, high, techAnger, scale)
							assertSame(fight, actual, low, high, techAnger, scale)
						end
					end
				end
			end
		end)

		it("allowed turrets, for every turret at every anger it comes at", function()
			local minAnger, maxAnger = unpack(names.turretAnger)
			local compared = 0
			local function compare(first, last, maxExisting)
				for anger = first, math.min(last, 999) do
					local expected = old.allowedTurrets(maxExisting, first, last, anger)
					assertSame(
						expected,
						PveFormulas.allowedTurrets(maxExisting, first, last, anger),
						first,
						last,
						anger
					)
					compared = compared + 1
				end
			end
			for _, turret in pairs(config[names.turrets]) do
				local last = turret[maxAnger] or turret[minAnger] + 100
				for _, teams in ipairs({ 1, 3, 6.7, 8 }) do
					compare(turret[minAnger], last, old.scaleByPlayers(turret.maxExisting, config[names.share], teams))
				end
			end
			for maxExisting = 1, 40 do -- more numbers than the config has
				compare(maxExisting, maxExisting + 100, maxExisting)
				compare(10, 999, maxExisting)
			end
			compare(100, 100, 5) -- 0 / 0
			compare(0.3, 57.7, 9.75) -- fractions, as scavenger anger has
			assert.is_true(compared > 1000)
		end)
	end)
end

describe("boss damage formulas give what the inline code gave:", function()
	it("the health brackets", function()
		for tenths = 0, 1010 do
			for _, damage in ipairs(DAMAGES) do
				local health = tenths / 10
				local taken = old.damageToBoss(damage, health)
				assertSame(taken, damage * PveFormulas.damageToBossMult(health), damage, health)
				local dealt = old.damageByBoss(damage, health)
				assertSame(dealt, damage * PveFormulas.damageByBossMult(health), damage, health)
			end
		end
	end)

	it("resistance", function()
		for _, damage in ipairs(DAMAGES) do
			for _, mult in ipairs({ 0.33, 0.5, 1, 1.33, 1.67, 3.5, 17.5 }) do
				assertSame(old.resistanceGain(damage, mult), PveFormulas.resistanceGain(damage, mult), damage, mult)
			end
			for _, maxHealth in ipairs({ 0, 1, 77000, 1.25e6, 3e8 }) do -- 0 until the first count of the bosses' health
				local expected = old.resistancePercent(damage, maxHealth)
				assertSame(expected, PveFormulas.resistancePercent(damage, maxHealth), damage, maxHealth)
			end
			for _, resistance in ipairs(RESISTANCES) do
				for _, isStaggered in ipairs({ false, true }) do
					local expected = old.resistedDamage(damage, resistance, isStaggered)
					local actual = PveFormulas.resistedDamage(damage, resistance, isStaggered)
					assertSame(expected, actual, damage, resistance, tostring(isStaggered))
				end
			end
		end
	end)

	it("stagger loss, each way of sharing it between the bosses", function()
		for _, damage in ipairs(DAMAGES) do
			for _, resistance in ipairs(RESISTANCES) do
				for _, mult in ipairs({ 0, 0.1, 0.7, 1, 3 }) do
					for bosses = 1, 100 do
						local byCount = old.raptorStaggerLoss(damage, resistance, mult, bosses)
						local actual = PveFormulas.staggerLossByCount(damage, resistance, mult, bosses)
						assertSame(byCount, actual, damage, resistance, mult, bosses)
						local byRoot = old.scavStaggerLoss(damage, resistance, mult, bosses)
						actual = PveFormulas.staggerLossByRoot(damage, resistance, mult, bosses)
						assertSame(byRoot, actual, damage, resistance, mult, bosses)
					end
				end
			end
		end
	end)
end)

describe("horde formulas", function()
	local CLOSE = 1e-4

	---Tech anger as the gadgets ask for it.
	local function techAngerAt(mode, seconds, options, economyScale)
		options = options or {}
		options[mode .. "_difficulty"] = "normal"
		local config = PveSpawner.loadConfig(mode, ALL_UNITS, options)
		local graceMult = options[mode .. "_graceperiodmult"] or 1
		local start = PveFormulas.techAngerStart(config.gracePeriod, graceMult, false)
		local bossSecond = config[MODES[mode].bossTime] + config.gracePeriod
		return PveFormulas.techAnger(seconds, start, bossSecond, economyScale or 1)
	end

	it("raise tech anger from the end of the grace period to 100 when the boss is due", function()
		-- raptors on normal: 7 minutes of grace, then 45 to the queen, so 50 is at 420 + 1350 = 1770 s
		assert.equal(0, techAngerAt("raptor", 0))
		assert.equal(0, techAngerAt("raptor", 420))
		assert.equal(1, techAngerAt("raptor", 421))
		assert.equal(49, techAngerAt("raptor", 1743))
		assert.equal(50, techAngerAt("raptor", 1757)) -- 49.52, rounded up
		assert.equal(50, techAngerAt("raptor", 1770))
		assert.equal(51, techAngerAt("raptor", 1771))
		assert.equal(100, techAngerAt("raptor", 3120))
		assert.equal(999, techAngerAt("raptor", 100000))
		-- scavengers on normal: 3 minutes, then 55
		assert.equal(50, techAngerAt("scav", 1830))
		assert.equal(51, techAngerAt("scav", 1831))
	end)

	it("let a longer grace period hold back the boss, not tech anger", function()
		-- 14 minutes of grace: tech anger still starts at 420 s, and is 100 at 840 + 2700 = 3540 s
		assert.equal(50, techAngerAt("raptor", 1980, { raptor_graceperiodmult = 2 }))
		assert.equal(0, PveFormulas.techAnger(840, PveFormulas.techAngerStart(840, 2, true), 3540, 1))
		-- half the grace: from 210 s to 2910 s
		assert.equal(50, techAngerAt("raptor", 1560, { raptor_graceperiodmult = 0.5 }))
	end)

	it("count half of the economy scale in tech anger", function()
		assert.equal(100, techAngerAt("raptor", 1770, nil, 3))
	end)

	it("round boss anger with or without the aggression in it", function()
		assert.near(50.3, PveFormulas.bossAnger(1770, 420, 3120, 0.3, false), CLOSE)
		assert.equal(51, PveFormulas.bossAnger(1770, 420, 3120, 0.3, true))
		assert.equal(0, PveFormulas.bossAnger(420, 420, 3120, 0, false))
		assert.equal(100, PveFormulas.bossAnger(1770, 420, 3120, 80, false))
	end)

	it("scale the aggression gain to a boss time of an hour", function()
		assert.near(0.05, PveFormulas.aggressionGain(5, 3600), CLOSE)
		assert.near(0.1, PveFormulas.aggressionGain(5, 1800), CLOSE)
	end)

	it("keep the config number for one team and add its share for every other", function()
		assert.near(20, PveFormulas.scaleByPlayers(20, 0.25, 1), CLOSE)
		assert.near(35, PveFormulas.scaleByPlayers(20, 0.25, 4), CLOSE)
	end)

	it("grow a wave with tech anger and shrink it in a boss fight", function()
		assert.equal(5, PveFormulas.waveSize(5, 35, 0))
		assert.equal(20, PveFormulas.waveSize(5, 35, 50))
		assert.equal(65, PveFormulas.waveSize(5, 35, 200))
		assert.equal(2, PveFormulas.waveSize(5, 35, 50, 10))
	end)

	it("allow more turrets towards anger 100 or the end of their range", function()
		assert.equal(0, PveFormulas.allowedTurrets(10, 40, 140, 40))
		assert.equal(5, PveFormulas.allowedTurrets(10, 40, 140, 70))
		assert.equal(5, PveFormulas.allowedTurrets(10, 40, 60, 50))
		assert.equal(10, PveFormulas.allowedTurrets(10, 40, 140, 100))
		assert.equal(12, PveFormulas.allowedTurrets(10, 40, 140, 120))
	end)

	it("make bosses tougher and stronger the less health they have", function()
		local expected = { -- health, damage taken, damage dealt
			{ 100, 2, 0.25 },
			{ 51, 2, 0.25 },
			{ 50, 1, 0.5 },
			{ 26, 1, 0.5 },
			{ 25, 0.75, 0.75 },
			{ 11, 0.75, 0.75 },
			{ 10, 0.5, 1 },
			{ 6, 0.5, 1 },
			{ 5, 0.25, 2 },
			{ 0, 0.25, 2 },
		}
		for _, row in ipairs(expected) do
			local health, taken, dealt = unpack(row)
			assert.equal(taken, PveFormulas.damageToBossMult(health), health)
			assert.equal(dealt, PveFormulas.damageByBossMult(health), health)
		end
	end)

	it("let 40% through a resistance of 0.6, and 70% while staggered", function()
		assert.near(500, PveFormulas.resistanceGain(100, 1), CLOSE)
		assert.near(0.6, PveFormulas.resistancePercent(600, 1000), CLOSE)
		assert.near(0.95, PveFormulas.resistancePercent(5000, 1000), CLOSE)
		assert.near(40, PveFormulas.resistedDamage(100, 0.6, false), CLOSE)
		assert.near(70, PveFormulas.resistedDamage(100, 0.6, true), CLOSE)
	end)

	it("stagger by a quarter to all of the damage, shared between the bosses", function()
		assert.near(100, PveFormulas.staggerLossByCount(100, 0.5, 1, 1), CLOSE)
		assert.near(80, PveFormulas.staggerLossByCount(100, 0.6, 1, 1), CLOSE)
		assert.near(25, PveFormulas.staggerLossByCount(100, 0.95, 1, 1), CLOSE)
		assert.near(40, PveFormulas.staggerLossByCount(100, 0.6, 2, 4), CLOSE)
		assert.near(80, PveFormulas.staggerLossByRoot(100, 0.6, 2, 4), CLOSE)
	end)
end)

-- luarules/pve/formulas.lua against numbers worked out by hand

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function clamp(value, low, high) -- an engine addition to the math library
	return math.min(math.max(value, low), high)
end

local PveFormulas = SpecEnv.include(SpecEnv.new({ math = { clamp = clamp } }), "luarules/pve/formulas.lua")

local CLOSE = 1e-4

describe("horde formulas", function()
	it("keep the config number for one team and add its share for every other", function()
		assert.near(20, PveFormulas.scaleByPlayers(20, 0.25, 1), CLOSE)
		assert.near(35, PveFormulas.scaleByPlayers(20, 0.25, 4), CLOSE)
		assert.near(32.5, PveFormulas.scaleByPlayers(20, 0.25, 3.5), CLOSE) -- lost teams can count in part
	end)

	it("raise tech anger from its start to 100 when the boss is due", function()
		-- from 100 s to 1100 s: 1 per 10 s, rounded up
		assert.equal(0, PveFormulas.techAnger(0, 100, 1100, 1))
		assert.equal(0, PveFormulas.techAnger(100, 100, 1100, 1))
		assert.equal(1, PveFormulas.techAnger(101, 100, 1100, 1))
		assert.equal(50, PveFormulas.techAnger(600, 100, 1100, 1))
		assert.equal(51, PveFormulas.techAnger(601, 100, 1100, 1))
		assert.equal(100, PveFormulas.techAnger(1100, 100, 1100, 1))
		assert.equal(999, PveFormulas.techAnger(100000, 100, 1100, 1))
	end)

	it("count half of the economy scale in tech anger", function()
		assert.equal(100, PveFormulas.techAnger(600, 100, 1100, 3))
		assert.equal(41, PveFormulas.techAnger(600, 100, 1100, 0.62)) -- 40.5
	end)

	it("start tech anger as if the grace period was not made longer, but not in an endless game", function()
		assert.equal(400, PveFormulas.techAngerStart(800, 2, false))
		assert.equal(800, PveFormulas.techAngerStart(800, 2, true))
		assert.equal(800, PveFormulas.techAngerStart(800, 1, false))
		assert.equal(200, PveFormulas.techAngerStart(200, 0.5, false)) -- a shorter one counts as it is
	end)

	it("raise boss anger from 0 at the end of the grace period to 100 when the boss is due", function()
		assert.near(-5, PveFormulas.bossAngerByTime(50, 100, 1100), CLOSE)
		assert.near(0, PveFormulas.bossAngerByTime(100, 100, 1100), CLOSE)
		assert.near(50.3, PveFormulas.bossAngerByTime(603, 100, 1100), CLOSE)
		assert.near(120, PveFormulas.bossAngerByTime(1300, 100, 1100), CLOSE)
	end)

	it("scale the aggression gain to a boss time of an hour", function()
		assert.near(0.05, PveFormulas.aggressionGain(5, 3600), CLOSE)
		assert.near(0.1, PveFormulas.aggressionGain(5, 1800), CLOSE)
	end)

	it("grow a wave with tech anger and shrink it in a boss fight, each rounded up", function()
		assert.equal(5, PveFormulas.waveSize(5, 35, 0))
		assert.equal(20, PveFormulas.waveSize(5, 35, 50))
		assert.equal(21, PveFormulas.waveSize(5, 35, 51)) -- 5 + 15.3
		assert.equal(65, PveFormulas.waveSize(5, 35, 200))
		assert.equal(2, PveFormulas.waveSize(5, 35, 50, 10))
		assert.equal(3, PveFormulas.waveSize(5, 35, 51, 10)) -- 2.1
	end)

	it("allow more turrets towards anger 100 or the end of their range", function()
		assert.equal(0, PveFormulas.allowedTurrets(10, 40, 140, 40))
		assert.equal(1, PveFormulas.allowedTurrets(10, 40, 140, 41))
		assert.equal(5, PveFormulas.allowedTurrets(10, 40, 140, 70))
		assert.equal(5, PveFormulas.allowedTurrets(10, 40, 60, 50))
		assert.equal(10, PveFormulas.allowedTurrets(10, 40, 60, 60))
		assert.equal(10, PveFormulas.allowedTurrets(10, 40, 140, 100))
		assert.equal(12, PveFormulas.allowedTurrets(10, 40, 140, 120))
		assert.equal(13, PveFormulas.allowedTurrets(10, 40, 140, 121))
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
		assert.near(1500, PveFormulas.resistanceGain(100, 3), CLOSE)
		assert.near(0.6, PveFormulas.resistancePercent(600, 1000), CLOSE)
		assert.near(0.95, PveFormulas.resistancePercent(5000, 1000), CLOSE)
		assert.near(0.95, PveFormulas.resistancePercent(5000, 0), CLOSE) -- before the health of the bosses is counted
		assert.near(40, PveFormulas.resistedDamage(100, 0.6, false), CLOSE)
		assert.near(70, PveFormulas.resistedDamage(100, 0.6, true), CLOSE)
	end)

	it("stagger by a quarter to all of the damage", function()
		assert.near(100, PveFormulas.staggerDamage(100, 0), CLOSE)
		assert.near(100, PveFormulas.staggerDamage(100, 0.5), CLOSE)
		assert.near(80, PveFormulas.staggerDamage(100, 0.6), CLOSE)
		assert.near(25, PveFormulas.staggerDamage(100, 0.875), CLOSE)
		assert.near(25, PveFormulas.staggerDamage(100, 0.95), CLOSE)
	end)
end)

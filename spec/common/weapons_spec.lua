local Weapons = require("common/weapons")

local EPS = 1e-3

local function weaponDef(overrides)
	local def = {
		type = "Cannon",
		projectiles = 1,
		salvoSize = 1,
		salvoDelay = 0.1,
		reload = 1,
		beamtime = 1,
		minIntensity = 0,
		stockpile = false,
		stockpileTime = 30,
		customParams = {},
	}
	for key, value in pairs(overrides) do
		def[key] = value
	end
	return def
end

describe("weapons", function()
	describe("GetFiringCycle", function()
		local function assertCycle(shots, period, overrides, reload)
			local actualShots, actualPeriod = Weapons.GetFiringCycle(weaponDef(overrides), reload)
			assert.near(shots, actualShots, EPS)
			assert.near(period, actualPeriod, EPS)
		end

		it("uses the reload when the burst is shorter", function()
			assertCycle(1, 2, { reload = 2 })
			assertCycle(4, 2, { reload = 2, salvoSize = 4 })
			assertCycle(6, 2, { reload = 2, salvoSize = 2, projectiles = 3 })
		end)

		it("uses the burst when the reload is shorter", function()
			assertCycle(12, 0.4, { reload = 1 / 30, salvoSize = 12, salvoDelay = 1 / 30 })
			assertCycle(1, 2, { type = "BeamLaser", beamtime = 2 })
		end)

		it("counts a beamburst as a salvo", function()
			assertCycle(4, 2, { type = "BeamLaser", beamburst = true, salvoSize = 4, reload = 2 })
		end)

		it("takes the sweepfire timings from the custom params", function()
			assertCycle(10, 3, {
				type = "BeamLaser",
				beamtime = 0.1,
				reload = 0.1,
				customParams = { sweepfire_firetime = "1", sweepfire_reloadtime = "3" },
			})
		end)

		it("counts the reload in whole frames", function()
			assertCycle(1, 29 / 30, { reload = 0.99 })
		end)

		it("returns a frame-aligned reload unchanged", function()
			for frames = 1, 300 do
				local reload = frames / 30
				local _, period = Weapons.GetFiringCycle(weaponDef({ reload = reload, salvoDelay = 1 / 30 }), reload)
				assert.equal(reload, period)
			end
		end)

		it("prefers the reload argument over the weapon def", function()
			assertCycle(1, 1, { reload = 2 }, 1)
		end)

		it("returns the sustained and the unstocked period of a stockpile weapon", function()
			local def = weaponDef({ reload = 2, stockpile = true, stockpileTime = 2250 })
			local shots, sustained, intensityMin, unstocked = Weapons.GetFiringCycle(def)
			assert.equal(1, shots)
			assert.near(75, sustained, EPS)
			assert.equal(1, intensityMin)
			assert.near(2, unstocked, EPS)
		end)

		it("keeps the reload of a stockpile weapon that stocks faster than it fires", function()
			assertCycle(1, 2, { reload = 2, stockpile = true, stockpileTime = 30 })
		end)

		it("ignores the stockpile time of a weapon without a stockpile", function()
			local _, sustained, _, unstocked = Weapons.GetFiringCycle(weaponDef({ reload = 2, stockpileTime = 2250 }))
			assert.near(2, sustained, EPS)
			assert.near(2, unstocked, EPS)
		end)
	end)

	describe("GetDamagePerSecond", function()
		local function assertDamage(minDamage, maxDamage, damage, overrides)
			local actualMin, actualMax = Weapons.GetDamagePerSecond(weaponDef(overrides), damage)
			assert.near(minDamage, actualMin, EPS)
			assert.near(maxDamage, actualMax, EPS)
		end

		it("spreads a long burst over its own length", function()
			assertDamage(480, 480, 16, { reload = 1 / 30, salvoSize = 12, salvoDelay = 1 / 30 })
		end)

		it("floors the minimum intensity of beams at one half", function()
			assertDamage(50, 100, 100, { type = "BeamLaser", beamtime = 0.1, minIntensity = 0.25 })
			assertDamage(40, 50, 100, { type = "BeamLaser", beamtime = 2, minIntensity = 0.8 })
			assertDamage(100, 100, 100, { minIntensity = 0.25 })
		end)

		it("gives the sustained rate of a stockpile weapon", function()
			assertDamage(4000 / 75, 4000 / 75, 4000, { reload = 2, stockpile = true, stockpileTime = 2250 })
		end)
	end)

	describe("GetDamagePerBurst", function()
		it("counts at most one second of a burst", function()
			local _, short = Weapons.GetDamagePerBurst(weaponDef({ salvoSize = 2, projectiles = 3 }), 100)
			assert.near(600, short, EPS)
			local _, long = Weapons.GetDamagePerBurst(weaponDef({ salvoSize = 10, salvoDelay = 0.2 }), 100)
			assert.near(1000 * 30 / 55, long, EPS)
		end)
	end)

	describe("GetBurstTime", function()
		local function assertBurstTime(seconds, overrides)
			assert.near(seconds, Weapons.GetBurstTime(weaponDef(overrides)), EPS)
		end

		it("includes the delay after the last shot", function()
			assertBurstTime(0.4, { salvoSize = 4 })
			assertBurstTime(0.1, {})
		end)

		it("ignores the reload and stockpile times", function()
			assertBurstTime(0.4, { salvoSize = 4, reload = 2, stockpile = true, stockpileTime = 2250 })
		end)

		it("uses the beam time of a continuous beam", function()
			assertBurstTime(0.5, { type = "BeamLaser", beamtime = 0.5 })
		end)

		it("counts a beamburst as a salvo", function()
			assertBurstTime(0.4, { type = "BeamLaser", beamburst = true, salvoSize = 4 })
		end)

		it("uses the sweepfire reload time", function()
			assertBurstTime(3, {
				type = "BeamLaser",
				beamtime = 0.1,
				customParams = { sweepfire_firetime = "1", sweepfire_reloadtime = "3" },
			})
		end)
	end)
end)

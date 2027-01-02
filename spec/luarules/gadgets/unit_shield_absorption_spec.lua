local SpecEnv = require("spec/support/spec_env")

describe("Personal shield damage absorption", function()
	local gadget ---@type table
	local power = 0 ---@type number
	local pendingDamage = 0 ---@type number
	local state = 1
	local watchingDamage, removed = true, false

	local function loadGadget(unitDefs, units)
		watchingDamage, removed = true, false
		local env = SpecEnv.new({
			COBSCALE = 65536,
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				UpdateCallIn = function(_, name)
					if name == "UnitPreDamaged" then
						watchingDamage = true
					end
				end,
				RemoveCallIn = function(_, name)
					if name == "UnitPreDamaged" then
						watchingDamage = false
					end
				end,
				RemoveGadget = function()
					removed = true
				end,
			},
			UnitDefs = unitDefs,
			GG = {
				Shields = {
					GetUnitShieldState = function()
						return state, power - pendingDamage
					end,
					AddShieldDamage = function(_, damage)
						pendingDamage = pendingDamage + damage
					end,
				},
			},
			Spring = {
				GetAllUnits = function()
					return units
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitShieldState = function()
					return state, power
				end,
				SetUnitShieldState = function(_, value)
					power = value
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/unit_shield_absorption.lua")
		env.gadget:Initialize()
		gadget = env.gadget
	end

	local defs = {
		[1] = { customParams = { shield_absorbs_damage = true } },
		[2] = { customParams = {} },
		[3] = { customParams = { shield_absorbs_damage = true } },
	}

	before_each(function()
		pendingDamage, state = 0, 1
		loadGadget(defs, { 7 })
	end)

	it("watches damage only while eligible commanders are present, including after reload", function()
		assert.is_true(watchingDamage)
		gadget:UnitCreated(8, 3)
		gadget:UnitDestroyed(7)
		assert.is_true(watchingDamage)
		power = 1000
		assert.equal(0, (gadget:UnitPreDamaged(8, 3, 0, 1)))
		gadget:UnitDestroyed(8)
		assert.is_false(watchingDamage)
		gadget:UnitCreated(9, 2)
		assert.is_false(watchingDamage)
		gadget:UnitCreated(10, 1)
		assert.is_true(watchingDamage)
	end)

	it("stays idle until the first unit with shield absorption spawns", function()
		loadGadget({ [3] = defs[3] }, {})
		assert.is_false(removed)
		assert.is_false(watchingDamage)
		gadget:UnitCreated(8, 3)
		assert.is_true(watchingDamage)
	end)

	it("removes the gadget when no eligible commander is defined", function()
		loadGadget({ [2] = defs[2] }, {})
		assert.is_true(removed)
	end)

	it("drains consecutive hits from the full level 10 charge without changing impulse", function()
		power = 57000
		local damage, impulse = gadget:UnitPreDamaged(7, 1, 0, 1)
		assert.equal(0, damage)
		assert.equal(1, impulse)
		assert.near(56999.031, power - pendingDamage, 0.005)
		assert.equal(57000, power)
		assert.equal(0, (gadget:UnitPreDamaged(7, 1, 0, 1)))
		assert.near(56998.062, power - pendingDamage, 0.005)
	end)

	it("counts shield damage already queued this frame before absorbing a body hit", function()
		power, pendingDamage = 611, 1
		assert.equal(1, (gadget:UnitPreDamaged(7, 1, 0, 1)))
		assert.equal(1, pendingDamage)
		assert.equal(611, power)
	end)

	it("passes hits through a disabled shield that still holds charge", function()
		power, state = 57000, 0
		assert.equal(1, (gadget:UnitPreDamaged(7, 1, 0, 1)))
		assert.equal(0, pendingDamage)
	end)

	it("passes hits at the threshold and absorbs the whole hit just above it", function()
		power = 610.3515625
		assert.equal(1, (gadget:UnitPreDamaged(7, 1, 0, 1)))
		assert.equal(0, pendingDamage)

		power = 611
		assert.equal(0, (gadget:UnitPreDamaged(7, 1, 0, 1000)))
		assert.equal(611, pendingDamage)
		assert.equal(1, (gadget:UnitPreDamaged(7, 1, 0, 1)))
	end)

	it("truncates the remaining damage to hundredths before charging the shield", function()
		power = 1000
		assert.equal(0, (gadget:UnitPreDamaged(7, 1, 0, 1.009)))
		assert.near(999.031, power - pendingDamage, 0.001)
	end)

	it("does not turn negative damage into shield charge", function()
		power = 1000
		assert.equal(-1, (gadget:UnitPreDamaged(7, 1, 0, -1)))
		assert.equal(0, pendingDamage)
	end)

	it("leaves ordinary shield units alone", function()
		power = 1900
		gadget:UnitCreated(8, 2)
		assert.equal(1, (gadget:UnitPreDamaged(8, 2, 0, 1)))
		assert.equal(0, pendingDamage)
	end)
end)

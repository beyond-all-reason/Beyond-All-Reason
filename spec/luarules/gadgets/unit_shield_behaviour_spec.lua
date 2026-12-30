local SpecEnv = require("spec/support/spec_env")

local PROJECTILE = 7

describe("Shield Behaviour scripted weapons", function()
	local gadget ---@type table
	local register ---@type fun(projectiles: table, callback: function?)
	local calls ---@type string[]

	local function callbackNamed(name)
		return function()
			calls[#calls + 1] = name
		end
	end

	local function callsOnHit()
		calls = {}
		gadget:ShieldPreDamaged(PROJECTILE)
		return calls
	end

	before_each(function()
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				UpdateCallIn = function() end,
			},
			Game = { gameSpeed = 30, armorTypes = { shields = 1 } },
			UnitDefs = {},
			WeaponDefs = { [0] = {} },
			Spring = {
				GetModOptions = function()
					return { experimentalshields = "bounceplasma" }
				end,
			},
			math = {
				round = function(value)
					return math.floor(value + 0.5)
				end,
			},
			table = {
				new = function()
					return {}
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/unit_shield_behaviour.lua")
		gadget = env.gadget
		gadget:Initialize()
		register = env.GG.Shields.RegisterShieldPreDamaged
	end)

	it("replaces the callback of a table that registers again", function()
		local first, second = { [PROJECTILE] = true }, { [PROJECTILE] = true }
		register(first, callbackNamed("first"))
		register(second, callbackNamed("second"))
		register(first, callbackNamed("first again"))

		assert.are.same({ "first again", "second" }, callsOnHit())
	end)

	it("drops a table that unregisters", function()
		local first, second = { [PROJECTILE] = true }, { [PROJECTILE] = true }
		register(first, callbackNamed("first"))
		register(second, callbackNamed("second"))
		register(first, nil)
		register({}, nil)

		assert.are.same({ "second" }, callsOnHit())
	end)
end)

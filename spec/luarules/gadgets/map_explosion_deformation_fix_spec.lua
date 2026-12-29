local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/map_explosion_deformation_fix.lua"

local FACTORY_DEF_ID = 1
local UNLEVELLED_DEF_ID = 2
local TANK_DEF_ID = 3

local FLAG_COUNT = 7 -- the last one blocks height changes

local UNIT_DEFS = {
	[FACTORY_DEF_ID] = { isBuilding = true, levelGround = true },
	[UNLEVELLED_DEF_ID] = { isBuilding = true, levelGround = false },
	[TANK_DEF_ID] = { isBuilding = false, levelGround = true },
}

describe("map_explosion_deformation_fix", function()
	local units ---@type table<integer, boolean[]>
	local calls ---@type integer
	local gadget ---@type table

	before_each(function()
		units, calls = {}, 0
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			UnitDefs = UNIT_DEFS,
			Spring = {
				-- The engine leaves a flag alone when its argument is nil.
				SetUnitBlocking = function(unitID, ...)
					calls = calls + 1
					for flag = 1, FLAG_COUNT do
						local value = select(flag, ...)
						if value ~= nil then
							units[unitID][flag] = value
						end
					end
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
	end)

	it("lets craters form under a factory and changes no other blocking flag", function()
		units[1] = { true, true, false, true, false, true, true }

		gadget:UnitCreated(1, FACTORY_DEF_ID, 0)

		assert.same({ true, true, false, true, false, true, false }, units[1])
	end)

	it("skips the units the engine never sets the flag for", function()
		units[1], units[2] = {}, {}

		gadget:UnitCreated(1, TANK_DEF_ID, 0)
		gadget:UnitCreated(2, UNLEVELLED_DEF_ID, 0)

		assert.equal(0, calls)
	end)
end)

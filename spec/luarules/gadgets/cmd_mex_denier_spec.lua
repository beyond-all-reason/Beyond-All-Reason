local SpecEnv = require("spec/support/spec_env")

local MEX_DEF_ID = 5
local SPOT = { x = 100, z = 100 }

describe("Deny Invalid Mex Orders", function()
	local finder ---@type table
	local gadget ---@type table
	local processed ---@type number[]
	local onOrder

	local function allowsOrder(x, z)
		return gadget:AllowCommand(1, 1, 0, -MEX_DEF_ID, { x, 0, z })
	end

	local function allowsCreation(x, z)
		return (gadget:AllowUnitCreation(MEX_DEF_ID, 1, 0, x, 0, z))
	end

	before_each(function()
		processed = {}
		onOrder = function(_) end
		finder = {
			isMetalMap = false,
			metalSpotsList = { SPOT },
			IsMexPositionValid = function(spot, x, z)
				return spot.x == x and spot.z == z
			end,
		}
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				RegisterAllowCommand = function() end,
			},
			GG = { resource_spot_finder = finder },
			Game = { extractorRadius = 80 },
			UnitDefs = { [MEX_DEF_ID] = { extractsMetal = 0.001, customParams = {} } },
			Spring = {
				GetUnitDefID = function()
					return MEX_DEF_ID
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitPosition = function(id)
					processed[#processed + 1] = id
					return 108, 0, 100
				end,
				GetUnitAllyTeam = function()
					return 0
				end,
				GetUnitIsBeingBuilt = function()
					return true
				end,
				GetUnitCommandCount = function()
					return 1
				end,
				GetUnitCurrentCommand = function()
					return -MEX_DEF_ID, 0, 42, 100, 0, 100
				end,
				GiveOrderToUnit = function(_, cmd)
					onOrder(cmd)
				end,
				GetTeamAllyTeamID = function()
					return 0
				end,
				GetUnitsInCylinder = function()
					return {}
				end,
			},
		})
		SpecEnv.include(env, "luarules/gadgets/cmd_mex_denier.lua")
		gadget = env.gadget
		gadget:Initialize()
	end)

	it("defers a mex created during order redirection to the next frame", function()
		onOrder = function(cmd)
			if cmd == CMD.INSERT then
				gadget:UnitCreated(7777, MEX_DEF_ID)
			end
		end
		assert.is_true(allowsOrder(100, 100))
		gadget:UnitCreated(8888, MEX_DEF_ID)
		gadget:GameFrame()
		assert.same({ 8888 }, processed)
		gadget:GameFrame()
		gadget:GameFrame()
		assert.same({ 8888, 7777 }, processed)
	end)

	it("allows extractors on a metal spot only", function()
		assert.is_true(allowsOrder(100, 100))
		assert.is_false(allowsOrder(900, 900))
	end)

	it("allows extractors anywhere while the map is a metal map", function()
		finder.isMetalMap, finder.metalSpotsList = true, false

		assert.is_true(allowsOrder(900, 900))
		assert.is_true(allowsCreation(900, 900))
	end)

	it("follows the new spots once the map stops being a metal map", function()
		finder.metalSpotsList = { { x = 500, z = 500 } }

		assert.is_true(allowsOrder(500, 500))
		assert.is_false(allowsOrder(100, 100))
	end)
end)

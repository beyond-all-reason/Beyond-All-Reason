local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local RECLAIM = 90
local MAX_UNITS = 32000
local MOBILE, TURRET = 1, 2

describe("Smart Area Reclaim", function()
	---@type any, any, any, any, any, any, any
	local widget, env, units, features, ground, orders, traced

	before_each(function()
		units, features, orders, ground, traced = {}, {}, {}, 10, nil
		widget = {}
		env = SpecEnv.new({
			widget = widget,
			WG = {},
			CMD = { RECLAIM = RECLAIM, MOVE = 10, INSERT = 1, OPT_SHIFT = 32, OPT_ALT = 128 },
			Game = { maxUnits = MAX_UNITS, mapSizeX = 8192, mapSizeZ = 8192 },
			UnitDefs = {
				{ canReclaim = true, canMove = true, buildDistance = 100 },
				{ canReclaim = true, canMove = false, buildDistance = 400 },
			},
			Spring = {
				GetSelectedUnits = function()
					local ids = {}
					for id in pairs(units) do
						ids[#ids + 1] = id
					end
					table.sort(ids)
					return ids
				end,
				GetUnitDefID = function(id)
					return units[id].def
				end,
				GetUnitCommands = function()
					return {}
				end,
				GetUnitPosition = function(id)
					return units[id].x, 0, units[id].z
				end,
				GetFeaturePosition = function(id)
					local f = features[id]
					return f.x, f.y or 10, f.z
				end,
				GetFeatureResources = function(id)
					return features[id].metal or 0, 100, features[id].energy or 0, 100
				end,
				GetFeaturesInCylinder = function()
					local ids = {}
					for id in pairs(features) do
						ids[#ids + 1] = id
					end
					table.sort(ids)
					return ids
				end,
				GetGroundHeight = function()
					return ground
				end,
				GetUnitsInCylinder = function()
					return {}
				end,
				ValidFeatureID = function(id)
					return features[id] ~= nil
				end,
				GetActiveCommand = function()
					return 1, RECLAIM
				end,
				TraceScreenRay = function(_, _, onlyCoords)
					if onlyCoords then
						return "ground", { 0, 0, 0 }
					end
					return "feature", traced
				end,
				GiveOrderToUnit = function(id, _, params)
					orders[id] = orders[id] or {}
					table.insert(orders[id], params[1] - MAX_UNITS)
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_smart_area_reclaim.lua")
	end)

	local function reclaim()
		return widget:CommandNotify(RECLAIM, { 0, 0, 0, 500 }, {})
	end

	it("gives each unit its own nearest-next route", function()
		units[11] = { def = MOBILE, x = 0, z = 0 }
		units[12] = { def = MOBILE, x = 400, z = 0 }
		features[1] = { x = 600, z = 0, metal = 1 }
		features[2] = { x = 100, z = 0, metal = 1 }
		features[3] = { x = 300, z = 0, metal = 1 }
		assert.is_true(reclaim())
		assert.same({ 2, 3, 1 }, orders[11])
		assert.same({ 3, 2, 1 }, orders[12])
	end)

	it("keeps a turret's targets that lie in the same direction", function()
		units[11] = { def = TURRET, x = 0, z = 0 }
		features[1] = { x = 0, z = 100, metal = 1 }
		features[2] = { x = 0, z = 200, metal = 1 }
		features[3] = { x = 100, z = 0, metal = 1 }
		features[4] = { x = 0, z = 300, metal = 1 }
		assert.is_true(reclaim())
		table.sort(orders[11])
		assert.same({ 1, 2, 3, 4 }, orders[11])
	end)

	it("leaves the order to the engine when the centre feature selects nothing", function()
		units[11] = { def = MOBILE, x = 0, z = 0 }
		features[1] = { x = 0, z = 0 }
		features[2] = { x = 50, z = 0, metal = 1 }
		assert.is_false(reclaim())

		features[1].metal = 1
		ground = -5
		assert.is_false(reclaim())
		assert.same({}, orders)
	end)

	it("reclaims by the wreck or tree clicked on, also when its base is away from the area's center", function()
		units[11] = { def = MOBILE, x = 0, z = 0 }
		features[1] = { x = 200, z = 0, metal = 1 }
		features[2] = { x = 10, z = 0, energy = 1 }
		traced = 1
		widget:MousePress(0, 0, 1)
		assert.is_true(reclaim())
		assert.same({ 1 }, orders[11])

		-- an order from elsewhere goes by what lies at the center
		orders = {}
		assert.is_true(reclaim())
		assert.same({ 2 }, orders[11])
	end)

	it("does not when that would take features under the shroud", function()
		units[11] = { def = MOBILE, x = 0, z = 0 }
		features[1] = { x = 0, z = 0 }
		features[2] = { x = 50, z = 0, metal = 1 }
		env.WG.shroud = {
			active = true,
			isFeatureHidden = function(id)
				return id == 2
			end,
		}
		assert.is_true(reclaim())
		assert.same({}, orders)
	end)
end)

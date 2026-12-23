local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local REPAIR, RECLAIM, GUARD = 40, 90, 25
local MAX_UNITS = 32000
local TURRET, BUILDER = 1, 2

describe("Construction Turrets Range Assist", function()
	local widget ---@type table<string, any>
	local unitDefIDs ---@type table<integer, integer>
	local unitX ---@type table<integer, number>
	local featureX ---@type table<integer, number>
	local sent ---@type table[]

	before_each(function()
		widget, sent = {}, {}
		unitDefIDs = { TURRET, TURRET, BUILDER }
		-- units 50 and 51 are targets; turret 1 stands at 0, turret 2 at 1000
		unitX = { 0, 1000, 1000, [50] = 420, [51] = 421 }
		featureX = { [0] = 100, [7] = 430, [8] = 431, [50] = 1000 }

		local env = SpecEnv.new({
			widget = widget,
			WG = {},
			CMD = { REPAIR = REPAIR, RECLAIM = RECLAIM, GUARD = GUARD },
			Game = { maxUnits = MAX_UNITS },
			UnitDefs = {
				[TURRET] = { isBuilder = true, canMove = false, buildDistance = 400 },
				[BUILDER] = { isBuilder = true, canMove = true, buildDistance = 100 },
			},
			Spring = {
				GetSelectedUnits = function()
					return { 1, 2, 3 }
				end,
				GetUnitDefID = function(unitID)
					return unitDefIDs[unitID]
				end,
				GetUnitPosition = function(unitID)
					if unitX[unitID] then
						return unitX[unitID], 0, 0
					end
				end,
				GetUnitBuildeeRadius = function()
					return 20
				end,
				GetFeaturePosition = function(featureID)
					if featureX[featureID] then
						return featureX[featureID], 0, 0
					end
				end,
				GetFeatureRadius = function(featureID)
					return featureX[featureID] and 30
				end,
				GiveOrderToUnitArray = function(units, id, params)
					sent[#sent + 1] = { units, id, params }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_nanoturrets_assist_range.lua")
	end)

	-- the units that got the order from the widget
	local function reclaim(targetID)
		sent = {}
		assert.is_true(widget:CommandNotify(RECLAIM, { targetID }, {}))
		assert.are.equal(1, #sent)
		assert.same({ RECLAIM, { targetID } }, { sent[1][2], sent[1][3] })
		return sent[1][1]
	end

	it("leaves out the turrets that cannot reach a wreck", function()
		assert.same({ 1, 3 }, reclaim(MAX_UNITS)) -- feature 0
		assert.same({ 2, 3 }, reclaim(MAX_UNITS + 50)) -- not the unit with that ID
	end)

	it("counts the radius of the wreck", function()
		unitX[2] = 5000
		assert.same({ 1, 3 }, reclaim(MAX_UNITS + 7))
		assert.same({ 3 }, reclaim(MAX_UNITS + 8))
	end)

	it("lets the order through when the wreck is gone", function()
		assert.is_false(widget:CommandNotify(RECLAIM, { MAX_UNITS + 9 }, {}))
		assert.same({}, sent)
	end)

	it("checks unit targets by their unit ID", function()
		unitX[2] = 5000
		assert.same({ 1, 3 }, reclaim(50))
		assert.same({ 3 }, reclaim(51))
	end)
end)

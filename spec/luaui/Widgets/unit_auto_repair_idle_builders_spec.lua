local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local BUILDER, WALL = 1, 2

describe("Auto Repair Idle Builders", function()
	it("checks a unit once for all builders and still gives each its closest target", function()
		-- [unitID] = { def, x, health }
		local units = { [1] = { BUILDER, 0, 100 }, [2] = { BUILDER, 90, 100 } }
		units[11], units[12], units[13] = { WALL, 20, 50 }, { WALL, 70, 50 }, { WALL, 45, 100 }
		local healthCalls, targets = {}, {}
		local widget = {}
		local env = SpecEnv.new({
			widget = widget,
			WG = {},
			CMD = { REPAIR = 40, MOVE = 10, RECLAIM = 90, OPT_INTERNAL = 8, OPT_SHIFT = 32 },
			CMDTYPE = { ICON_MODE = 5 },
			Game = { gameSpeed = 30 },
			UnitDefs = {
				{
					isBuilder = true,
					canAssist = true,
					canMove = true,
					canReclaim = true,
					repairable = true,
					speed = 1,
					buildDistance = 100,
					radius = 10,
				},
				{ repairable = true, speed = 0, radius = 10 },
			},
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetSpectatingState = function()
					return false
				end,
				IsReplay = function()
					return false
				end,
				GetGameFrame = function()
					return 30
				end,
				GetTeamUnits = function()
					return { 1, 2 }
				end,
				GetUnitDefID = function(id)
					return units[id][1]
				end,
				GetUnitPosition = function(id)
					return units[id][2], 0, 0
				end,
				GetUnitVelocity = function()
					return 0, 0, 0
				end,
				GetUnitHealth = function(id)
					healthCalls[id] = (healthCalls[id] or 0) + 1
					return units[id][3], 100
				end,
				GetUnitStates = function()
					return { movestate = 0 }
				end,
				GetUnitCommandCount = function()
					return 0
				end,
				GetUnitWorkerTask = function() end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetUnitIsDead = function()
					return false
				end,
				ValidUnitID = function()
					return true
				end,
				GetUnitsInCylinder = function()
					return { 1, 2, 11, 12, 13 }
				end,
				GetUnitRulesParam = function() end,
				GiveOrderArrayToUnit = function(id, orders)
					targets[id] = orders[1][2]
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/unit_auto_repair_idle_builders.lua")
		widget:Initialize()
		widget:GameFrame(30)
		assert.same({ [1] = 11, [2] = 12 }, targets)
		assert.same({ [1] = 1, [2] = 1, [11] = 1, [12] = 1, [13] = 1 }, healthCalls)
	end)
end)

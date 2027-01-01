local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CMD = {
	STOP = 0,
	INSERT = 1,
	MOVE = 10,
	PATROL = 15,
	FIGHT = 16,
	ATTACK = 20,
	GUARD = 25,
	REPAIR = 40,
	LOAD_UNITS = 75,
	UNLOAD_UNITS = 80,
	UNLOAD_UNIT = 81,
	RECLAIM = 90,
	MANUALFIRE = 105,
	RESTORE = 110,
	RESURRECT = 125,
	CAPTURE = 130,
	OPT_RIGHT = 16,
	OPT_SHIFT = 32,
	OPT_CTRL = 64,
	OPT_ALT = 128,
}

local SPACE = { meta = true }
local SPACE_SHIFT = { meta = true, shift = true }
local ALT = { "alt" }

describe("Command insert", function()
	local env ---@type table<string, any>
	local widget ---@type table<string, any>
	local queues ---@type table<integer, table[]>
	local positions ---@type table<integer, number[]>
	local radii ---@type table<integer, number>
	local defs ---@type table<integer, integer>
	local selection ---@type integer[]
	local sent ---@type table[]
	local modifier ---@type table<string, function>

	local function load(name)
		local loaded = {}
		env.widget = loaded
		SpecEnv.include(env, "luaui/Widgets/" .. name .. ".lua")
		return loaded
	end

	-- the insert key, as the keybind action gives it
	local function hold(mode)
		modifier.p(nil, nil, { mode })
	end

	before_each(function()
		queues, sent, modifier = {}, {}, {}
		selection = { 1 }
		defs = { [1] = 1, [2] = 1, [3] = 2, [4] = 3, [50] = 9, [60] = 8, [61] = 8 }
		radii = { [50] = 20, [51] = 20 }
		positions = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, [50] = { 500, 0, 0 }, [51] = { 100, 0, 0 } }
		env = SpecEnv.new({
			WG = {},
			CMD = CMD,
			GameCMD = { UNIT_SET_TARGET = 34923, UNIT_CANCEL_TARGET = 34924 },
			Game = { maxUnits = 32000 },
			WeaponDefs = { { type = "AircraftBomb" }, { type = "Cannon" } },
			UnitDefs = {
				{ weapons = { { weaponDef = 1 } }, customParams = {} }, -- bomber
				{ weapons = { { weaponDef = 2 } }, customParams = {} }, -- fighter
				{ isBuilder = true, canMove = false, buildDistance = 400, customParams = {} }, -- turret
				[8] = { customParams = {} },
				[9] = { isBuilding = true, customParams = {} },
				[10] = { customParams = { objectify = true } }, -- wall
			},
			widgetHandler = {
				AddAction = function(_, _, func, _, kind)
					modifier[kind] = func
				end,
				UpdateCallIn = function() end,
			},
			Spring = {
				ENEMY_UNITS = -4,
				IsReplay = function()
					return false
				end,
				GetGameFrame = function()
					return 0
				end,
				GetSelectedUnits = function()
					return selection
				end,
				GetUnitPosition = function(id)
					local p = positions[id]
					if p then
						return p[1], p[2], p[3]
					end
				end,
				GetUnitDefID = function(id)
					return defs[id]
				end,
				GetUnitNeutral = function(id)
					return defs[id] == 10
				end,
				GetUnitBuildeeRadius = function(id)
					return radii[id]
				end,
				GetUnitCommandCount = function(id)
					return #(queues[id] or {})
				end,
				GetUnitCurrentCommand = function(id, index)
					local cmd = (queues[id] or {})[index or 1]
					if cmd then
						return cmd[1], 0, index, unpack(cmd, 2)
					end
				end,
				GetUnitsInCylinder = function()
					return { 60, 70, 61 }
				end,
				GiveOrder = function(...)
					sent[#sent + 1] = { "selection", ... }
				end,
				GiveOrderToUnit = function(...)
					sent[#sent + 1] = { ... }
				end,
				GiveOrderToUnitArray = function(...)
					sent[#sent + 1] = { ... }
				end,
				GiveOrderArrayToUnitArray = function(units, orders)
					sent[#sent + 1] = { "array", units, orders }
				end,
			},
		})
		defs[70] = 10
		widget = load("cmd_commandinsert")
		widget:Initialize()
	end)

	it("reads the position of the order the engine puts in front of an area order", function()
		hold("prepend_between")
		-- reclaiming 7 at the far end of the map would be read as standing at x = 7
		queues[1] = { { CMD.RECLAIM, 7, 1000, 0, 0, 300 }, { CMD.RECLAIM, 1000, 0, 0, 300 }, { CMD.MOVE, 2000, 0, 0 } }
		widget:CommandNotify(CMD.MOVE, { 500, 0, 0 }, SPACE_SHIFT)
		assert.same({ { 1, CMD.INSERT, { 0, CMD.MOVE, CMD.OPT_SHIFT, 500, 0, 0 }, ALT } }, sent)
	end)

	it("keeps x, y, z for a return fight and a named unload, which have as many params", function()
		hold("prepend_between")
		for _, first in ipairs({ { CMD.FIGHT, 1000, 0, 0, 0, 0, 0 }, { CMD.UNLOAD_UNIT, 1000, 0, 0, 5, 1 } }) do
			sent = {}
			queues[1] = { first, { CMD.MOVE, 1000, 0, 2000 } }
			widget:CommandNotify(CMD.MOVE, { 1000, 0, 1000 }, SPACE_SHIFT)
			assert.equal(1, sent[1][3][1])
		end
	end)

	it("inserts capture, load, unload and restore by position, but not patrol", function()
		hold("prepend_between")
		queues[1] = { { CMD.MOVE, 1000, 0, 0 } }
		for _, id in ipairs({ CMD.LOAD_UNITS, CMD.UNLOAD_UNIT, CMD.UNLOAD_UNITS, CMD.RESTORE, CMD.CAPTURE }) do
			sent = {}
			assert.is_true(widget:CommandNotify(id, { 50 }, SPACE_SHIFT))
			assert.same({ { 1, CMD.INSERT, { 0, id, CMD.OPT_SHIFT, 50 }, ALT } }, sent)
		end
		sent = {}
		assert.is_false(widget:CommandNotify(CMD.PATROL, { 500, 0, 0 }, SPACE_SHIFT))
		assert.same({}, sent)
	end)

	it("walks the route through queued patrols", function()
		hold("prepend_between")
		queues[1] = { { CMD.PATROL, 1000, 0, 0 }, { CMD.PATROL, 1000, 0, 1000 } }
		widget:CommandNotify(CMD.MOVE, { 1000, 0, 500 }, SPACE_SHIFT)
		assert.equal(1, sent[1][3][1])
	end)

	it("queues normally when the target is gone", function()
		hold("prepend_between")
		assert.is_false(widget:CommandNotify(CMD.GUARD, { 999 }, SPACE_SHIFT))
	end)

	it("says where the orders of a widget go", function()
		local groups = {
			{ units = { 1, 2 }, orders = { { -9, { 500, 0, 0 } }, { -9, { 600, 0, 0 } } } },
			{ units = { 3 }, orders = { { -9, { 700, 0, 0 } } } },
		}
		local getPositions = env.WG.CommandInsert.GetPositions
		assert.is_nil(getPositions(groups, true))
		hold("prepend_between")
		queues[1] = { { CMD.MOVE, 400, 0, 0 }, { CMD.MOVE, 1000, 0, 0 } }
		assert.same({ [1] = 0, [2] = 0, [3] = 0 }, getPositions(groups, false))
		assert.same({ [1] = 1, [2] = false, [3] = false }, getPositions(groups, true))
		hold("prepend_queue")
		assert.same({ [1] = 0, [2] = 0, [3] = 0 }, getPositions(groups, true))
		assert.same({ [1] = 2, [2] = 2, [3] = 2 }, getPositions(groups, true))
	end)

	describe("with widgets that replace orders", function()
		it("orders bombers to the ground once and the others to the building", function()
			local bomber = load("cmd_bomber_attack_building_ground")
			selection = { 1, 2, 3 }
			local options = { shift = true }
			assert.is_true(bomber:CommandNotify(CMD.ATTACK, { 50 }, options))
			assert.same({
				{ { 1, 2 }, CMD.ATTACK, { 500, 0, 0 }, options },
				{ { 3 }, CMD.ATTACK, { 50 }, options },
			}, sent)
			selection = { 3 }
			assert.is_false(bomber:CommandNotify(CMD.ATTACK, { 50 }, options))
		end)

		it("inserts the bombers' order", function()
			local bomber = load("cmd_bomber_attack_building_ground")
			selection = { 1, 3 }
			hold("prepend_between")
			assert.is_true(bomber:CommandNotify(CMD.ATTACK, { 50 }, SPACE))
			assert.same({
				{ { 1 }, CMD.INSERT, { 0, CMD.ATTACK, 0, 500, 0, 0 }, ALT },
				{ { 3 }, CMD.INSERT, { 0, CMD.ATTACK, 0, 50 }, ALT },
			}, sent)
		end)

		it("inserts the ground order given instead of one on a unit", function()
			env.Spring.GetMouseState = function() end
			env.Spring.GetModKeyState = function() end
			env.Spring.IsUnitAllied = function()
				return true
			end
			env.Spring.TraceScreenRay = function()
				return "ground", { 500, 0, 0 }
			end
			hold("prepend_between")
			for name, id in pairs({
				cmd_dgun_no_ally = CMD.MANUALFIRE,
				["cmd_dgun_no_ground enemies"] = CMD.MANUALFIRE,
				cmd_attack_no_ally = CMD.ATTACK,
			}) do
				sent = {}
				assert.is_true(load(name):CommandNotify(id, { 50 }, SPACE))
				assert.same({ { "selection", CMD.INSERT, { 0, id, 0, 500, 0, 0 }, ALT } }, sent)
			end
		end)

		it("only replaces a turret order when a turret is out of range", function()
			local turrets = load("cmd_nanoturrets_assist_range")
			selection = { 2, 4 }
			assert.is_false(turrets:CommandNotify(CMD.REPAIR, { 51 }, {}))
			assert.same({}, sent)
			assert.is_true(turrets:CommandNotify(CMD.REPAIR, { 50 }, {}))
			assert.same({ { { 2 }, CMD.REPAIR, { 50 }, {} } }, sent)
			sent = {}
			hold("prepend_between")
			assert.is_true(turrets:CommandNotify(CMD.REPAIR, { 50 }, SPACE))
			assert.same({ { { 2 }, CMD.INSERT, { 0, CMD.REPAIR, 0, 50 }, ALT } }, sent)
		end)

		it("takes a radar dot without a known radius as a turret target", function()
			local turrets = load("cmd_nanoturrets_assist_range")
			radii = {}
			selection = { 2, 4 }
			assert.is_true(turrets:CommandNotify(CMD.RECLAIM, { 50 }, {}))
			assert.same({ { { 2 }, CMD.RECLAIM, { 50 }, {} } }, sent)
		end)

		it("inserts the targets left of an area attack over walls, without a stop", function()
			env.Script = {
				GetCallInList = function()
					return {}
				end,
			}
			local walls = load("cmd_exclude_walls_area_attacks")
			selection = { 1, 2 }
			local area = { 500, 0, 0, 300 }
			assert.is_true(walls:CommandNotify(CMD.ATTACK, area, {}))
			assert.same({ { CMD.ATTACK, { 60 }, 0 }, { CMD.ATTACK, { 61 }, CMD.OPT_SHIFT } }, sent[1][3])
			sent = {}
			hold("prepend_between")
			assert.is_true(walls:CommandNotify(CMD.ATTACK, area, SPACE))
			assert.same({
				{ { 1, 2 }, CMD.INSERT, { 0, CMD.ATTACK, 0, 60 }, ALT },
				{ { 1, 2 }, CMD.INSERT, { 1, CMD.ATTACK, 0, 61 }, ALT },
			}, sent)
			sent = {}
			queues[1] = { { CMD.MOVE, 400, 0, 0 }, { CMD.MOVE, 600, 0, 0 } }
			assert.is_true(walls:CommandNotify(CMD.ATTACK, area, SPACE_SHIFT))
			assert.same({
				{ 1, CMD.INSERT, { 1, CMD.ATTACK, CMD.OPT_SHIFT, 60 }, ALT },
				{ 1, CMD.INSERT, { 2, CMD.ATTACK, CMD.OPT_SHIFT, 61 }, ALT },
				{ 2, CMD.ATTACK, { 60 }, { "shift" } },
				{ 2, CMD.ATTACK, { 61 }, { "shift" } },
			}, sent)
		end)
	end)
end)

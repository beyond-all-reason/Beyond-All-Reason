---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/unit_areaattack.lua"

local CMD_ATTACK = 20
local CMD_INSERT = 1
local CMD_REMOVE = 2
local CMD_OPT_INTERNAL = 8
local CMD_AREA_ATTACK_GROUND = 39999
local WEAPON_DEF_ID = 5
local UNIT_DEF_ID = 1
local STATIC_DEF_ID = 2
local UNIT_ID = 7
local RANGE = 1000

local function loadGadget(commands, weaponState, unitX, springOverrides)
	local orders = {}
	local moveGoals = {}
	local finishedUnits = {}
	local currentFrame = 1
	local commandLookups = 0
	local env = {
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RegisterCMDID = function() end,
			RegisterAllowCommand = function() end,
		},
		GameCMD = { AREA_ATTACK_GROUND = CMD_AREA_ATTACK_GROUND },
		CMD = {
			ATTACK = CMD_ATTACK,
			INSERT = CMD_INSERT,
			REMOVE = CMD_REMOVE,
			OPT_INTERNAL = CMD_OPT_INTERNAL,
		},
		CMDTYPE = { ICON_AREA = 5 },
		Game = { Commands = { ReissueOrder = function() end } },
		UnitDefs = {
			[UNIT_DEF_ID] = {
				weapons = { { weaponDef = WEAPON_DEF_ID } },
				customParams = { canareaattack = true },
			},
			[STATIC_DEF_ID] = {
				weapons = { { weaponDef = WEAPON_DEF_ID } },
				customParams = { canareaattack = true },
				isImmobile = true,
			},
		},
		WeaponDefs = { [WEAPON_DEF_ID] = { range = RANGE } },
		math = setmetatable({
			bit_and = function(a, b)
				return a % (b * 2) >= b and b or 0
			end,
		}, { __index = math }),
		Script = { SetWatchProjectile = function() end },
		Spring = {
			GetGameFrame = function()
				return currentFrame
			end,
			GetUnitCurrentCommand = function(_, index)
				commandLookups = commandLookups + 1
				local command = commands[index or 1]
				if command then
					return command.id, command.options.coded, command.tag, unpack(command.params)
				end
			end,
			GetUnitDefID = function()
				return UNIT_DEF_ID
			end,
			GetUnitWeaponState = function(_, _, stateName)
				return weaponState[stateName]
			end,
			GetUnitPosition = function()
				return unitX or 0, 0, 0
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetUnitWeaponTestRange = function(_, _, x, _, z)
				return math.sqrt((x - (unitX or 0)) ^ 2 + z * z) <= RANGE + 0.01
			end,
			GetUnitWeaponHaveFreeLineOfFire = function()
				return true
			end,
			GiveOrderToUnit = function(...)
				orders[#orders + 1] = { ... }
			end,
			UnitFinishCommand = function(unitID)
				finishedUnits[#finishedUnits + 1] = unitID
			end,
			InsertUnitCmdDesc = function() end,
			SetUnitMoveGoal = function(...)
				moveGoals[#moveGoals + 1] = { ... }
			end,
		},
	}
	setmetatable(env, { __index = _G })
	for name, stub in pairs(springOverrides or {}) do
		env.Spring[name] = stub
	end

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()

	return env.gadget,
		orders,
		finishedUnits,
		function(frame)
			currentFrame = frame
		end,
		function()
			return commandLookups
		end,
		moveGoals
end

local function generatedAreaCommands()
	return {
		{
			id = CMD_ATTACK,
			tag = 43,
			params = { 5, 0, 5 },
			options = { coded = CMD_OPT_INTERNAL, internal = true },
		},
		{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 0, 0, 0, 10 }, options = { coded = 0 } },
	}
end

describe("unit_areaattack", function()
	it("changes area target after one complete salvo", function()
		local commands = generatedAreaCommands()
		local weaponState = { salvoLeft = 1, nextSalvo = 2 }
		local gadget, _, finishedUnits, setFrame = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:GameFramePost(1)
		assert.equals(0, #finishedUnits)

		weaponState.salvoLeft = 0
		setFrame(2)
		gadget:GameFramePost(2)
		assert.same({ UNIT_ID }, finishedUnits)
	end)

	it("does not process every projectile in a burst", function()
		local commands = generatedAreaCommands()
		local weaponState = { salvoLeft = 2, nextSalvo = 2 }
		local gadget, _, _, _, getCommandLookups = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:ProjectileCreated(2, UNIT_ID, WEAPON_DEF_ID)
		gadget:ProjectileCreated(3, UNIT_ID, WEAPON_DEF_ID)

		assert.equals(2, getCommandLookups())
	end)

	it("finishes after a canceled final shot without another projectile", function()
		local commands = generatedAreaCommands()
		local weaponState = { salvoLeft = 1, nextSalvo = 2 }
		local gadget, _, finishedUnits = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:GameFramePost(1)
		weaponState.salvoLeft = 0
		gadget:GameFramePost(2)

		assert.same({ UNIT_ID }, finishedUnits)
	end)

	it("follows a delayed next-salvo frame", function()
		local commands = generatedAreaCommands()
		local weaponState = { salvoLeft = 1, nextSalvo = 2 }
		local gadget, _, finishedUnits = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:GameFramePost(1)
		weaponState.nextSalvo = 4
		gadget:GameFramePost(2)
		weaponState.salvoLeft = 0
		gadget:GameFramePost(3)
		assert.equals(0, #finishedUnits)
		gadget:GameFramePost(4)

		assert.same({ UNIT_ID }, finishedUnits)
	end)

	it("ignores unrelated weapon projectiles", function()
		local commands = generatedAreaCommands()
		local gadget, orders, finishedUnits = loadGadget(commands, {})

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID + 1)
		gadget:GameFramePost(1)

		assert.equals(0, #finishedUnits)
		assert.equals(0, #orders)
	end)

	it("ignores player-issued ground attacks", function()
		local commands = generatedAreaCommands()
		commands[1].options = { coded = 0, internal = false }
		local weaponState = { salvoLeft = 0, nextSalvo = 1 }
		local gadget, orders, finishedUnits = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:GameFramePost(1)

		assert.equals(0, #finishedUnits)
		assert.equals(0, #orders)
	end)

	it("keeps a generated attack persistent without its area command", function()
		local commands = { generatedAreaCommands()[1] }
		local weaponState = { salvoLeft = 0, nextSalvo = 1 }
		local gadget, orders, finishedUnits = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		gadget:GameFramePost(1)

		assert.equals(0, #finishedUnits)
		assert.equals(0, #orders)
	end)

	for _, nextCommandID in ipairs({ CMD_ATTACK, 10 }) do
		it("ignores an internal ground attack followed by command " .. nextCommandID, function()
			local commands = generatedAreaCommands()
			table.insert(commands, 2, {
				id = nextCommandID,
				tag = 45,
				params = { 100, 0, 200 },
				options = { coded = 0 },
			})
			local gadget, orders, finishedUnits = loadGadget(commands, { salvoLeft = 0, nextSalvo = 1 })

			gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
			gadget:GameFramePost(1)

			assert.equals(0, #finishedUnits)
			assert.equals(0, #orders)
		end)
	end

	it("marks generated area shots internal so repeat does not retain them", function()
		local commands = {}
		local gadget, orders = loadGadget(commands, {})

		gadget:CommandFallback(UNIT_ID, UNIT_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 10 }, {})
		gadget:GameFrame(1)

		assert.equals(CMD_INSERT, orders[1][2])
		assert.equals(CMD_OPT_INTERNAL, orders[1][3][3])
	end)

	-- The weapon range is 1000.
	for _, case in ipairs({
		{ radius = 1000, unitX = 0 },
		{ radius = 1000, unitX = 900 },
		{ radius = 1500, unitX = 0 },
		{ radius = 1500, unitX = 400 },
		{ radius = 1500, unitX = 1500 },
	}) do
		it("attacks reachable points of a radius " .. case.radius .. " area from " .. case.unitX, function()
			local gadget, orders, _, _, _, moveGoals = loadGadget({}, {}, case.unitX)

			for _ = 1, 100 do
				gadget:CommandFallback(UNIT_ID, UNIT_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, case.radius }, {})
				gadget:GameFrame(1)
			end

			assert.equals(100, #orders)
			assert.equals(0, #moveGoals)
			for _, order in ipairs(orders) do
				local x, z = order[3][4], order[3][6]
				assert.is_true(math.sqrt(x * x + z * z) <= case.radius + 0.01)
				assert.is_true(math.sqrt((x - case.unitX) ^ 2 + z * z) <= 1000.01)
			end
		end)
	end

	it("moves to the edge of an area wider than its range", function()
		local gadget, orders, _, _, _, moveGoals = loadGadget({}, {}, 1501)

		gadget:CommandFallback(UNIT_ID, UNIT_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 1500 }, {})
		gadget:GameFrame(1)

		assert.equals(0, #orders)
		assert.same({ { UNIT_ID, 0, 0, 0, 1500 } }, moveGoals)
	end)

	it("moves until an area narrower than its range is fully covered", function()
		local gadget, orders, _, _, _, moveGoals = loadGadget({}, {}, 701)

		gadget:CommandFallback(UNIT_ID, UNIT_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 300 }, {})
		gadget:GameFrame(1)

		assert.equals(0, #orders)
		assert.same({ { UNIT_ID, 0, 0, 0, 700 } }, moveGoals)
	end)

	for _, case in ipairs({
		{ radius = 300, unitX = 0 },
		{ radius = 300, unitX = 900 },
		{ radius = 500, unitX = 1450 },
		{ radius = 3000, unitX = 0 },
		{ radius = 3000, unitX = 3900 },
	}) do
		it("static gun at " .. case.unitX .. " shells the part in range, radius " .. case.radius, function()
			local gadget, orders, _, _, _, moveGoals = loadGadget({}, {}, case.unitX)

			for _ = 1, 100 do
				gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, case.radius }, {})
				gadget:GameFrame(1)
			end

			assert.equals(100, #orders)
			assert.equals(0, #moveGoals)
			for _, order in ipairs(orders) do
				local x, z = order[3][4], order[3][6]
				assert.is_true(math.sqrt(x * x + z * z) <= case.radius + 0.01)
				assert.is_true(math.sqrt((x - case.unitX) ^ 2 + z * z) <= RANGE + 0.01)
			end
		end)
	end

	it("gives a static gun no order for an area out of range", function()
		local gadget, orders, _, _, _, moveGoals = loadGadget({}, {}, 1501)

		gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 500 }, {})
		gadget:GameFrame(1)

		assert.equals(0, #orders)
		assert.equals(0, #moveGoals)
	end)

	it("gives a static gun no order for points the weapon cannot reach", function()
		local gadget, orders = loadGadget({}, {}, 0, {
			GetUnitWeaponTestRange = function()
				return false
			end,
		})

		gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 300 }, {})
		gadget:GameFrame(1)

		assert.equals(0, #orders)
	end)

	it("lets the weapon decide for a static gun that reaches past its nominal range", function()
		local gadget, orders = loadGadget({}, {}, 1501, {
			GetUnitWeaponTestRange = function()
				return true
			end,
		})

		gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 500 }, {})
		gadget:GameFrame(1)

		assert.equals(1, #orders)
	end)

	it("aims a static gun at the water surface over sea", function()
		local gadget, orders = loadGadget({}, {}, 900, {
			GetGroundHeight = function()
				return -200
			end,
			-- Firing down at the seabed would reach further than the weapon can fire at the surface.
			GetUnitWeaponTestRange = function(_, _, x, y, z)
				return math.sqrt((x - 900) ^ 2 + z * z) <= RANGE - y
			end,
		})

		for _ = 1, 100 do
			gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 300 }, {})
			gadget:GameFrame(1)
		end

		assert.equals(100, #orders)
		for _, order in ipairs(orders) do
			local x, y, z = order[3][4], order[3][5], order[3][6]
			assert.equals(0, y)
			assert.is_true(math.sqrt((x - 900) ^ 2 + z * z) <= RANGE + 0.01)
		end
	end)

	it("skips points a static gun has no free line of fire to", function()
		local gadget, orders = loadGadget({}, {}, 0, {
			GetUnitWeaponHaveFreeLineOfFire = function(_, _, _, _, _, x)
				return x >= 0
			end,
		})

		for _ = 1, 100 do
			gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 300 }, {})
			gadget:GameFrame(1)
		end

		assert.is_true(#orders > 50)
		for _, order in ipairs(orders) do
			assert.is_true(order[3][4] >= 0)
		end
	end)

	for _, case in ipairs({ { stillFireable = true, finished = {} }, { stillFireable = false, finished = { UNIT_ID } } }) do
		it("keeps a pending static-gun shot only while it stays fireable: " .. tostring(case.stillFireable), function()
			local commands = {}
			local fireable = true
			local gadget, _, finishedUnits = loadGadget(commands, {}, 0, {
				GiveOrderToUnit = function(_, _, params)
					table.insert(commands, 1, {
						id = CMD_ATTACK,
						tag = 50,
						params = { params[4], params[5], params[6] },
						options = { coded = CMD_OPT_INTERNAL },
					})
				end,
				GetUnitWeaponTestRange = function()
					return fireable
				end,
			})

			gadget:CommandFallback(UNIT_ID, STATIC_DEF_ID, 0, CMD_AREA_ATTACK_GROUND, { 0, 0, 0, 300 }, {})
			gadget:GameFrame(1)
			fireable = case.stillFireable
			gadget:GameFramePost(1)
			assert.equals(0, #finishedUnits)
			gadget:GameFramePost(16)

			assert.same(case.finished, finishedUnits)
		end)
	end

	it("removes only the generated shot if another command moves ahead of it", function()
		local commands = generatedAreaCommands()
		local generatedAttack = commands[1]
		local weaponState = { salvoLeft = 0, nextSalvo = 1 }
		local gadget, orders, finishedUnits = loadGadget(commands, weaponState)

		gadget:ProjectileCreated(1, UNIT_ID, WEAPON_DEF_ID)
		commands[1] = { id = 10, tag = 99, params = { 0, 0, 0 }, options = { coded = 0 } }
		gadget:GameFramePost(1)

		assert.equals(0, #finishedUnits)
		assert.same({ UNIT_ID, CMD_REMOVE, { generatedAttack.tag }, 0 }, orders[1])
	end)
end)

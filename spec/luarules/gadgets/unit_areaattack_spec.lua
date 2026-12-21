---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/unit_areaattack.lua"

local CMD_ATTACK = 20
local CMD_INSERT = 1
local CMD_REMOVE = 2
local CMD_OPT_INTERNAL = 8
local CMD_OPT_SHIFT = 32
local CMD_AREA_ATTACK_GROUND = 39999

local WEAPON_SLOW = 1
local WEAPON_RAPID = 2
local WEAPON_AA = 3
local WEAPON_SHIELD = 4
local WEAPON_STOCKPILE = 5
local WEAPON_DGUN = 6

local DEF_ARTY = 1
local DEF_TANK = 2
local DEF_RAPID_BOT = 3
local DEF_AA = 4
local DEF_SHIELD = 5
local DEF_NUKE = 6
local DEF_BOMBER = 7
local DEF_SUB = 8
local DEF_COMMANDER = 9

local UNIT_ID = 7

local function defaultDefs()
	local weaponDefs = {
		[WEAPON_SLOW] = { range = 1000, type = "Cannon" },
		[WEAPON_RAPID] = { range = 250, type = "LaserCannon" },
		[WEAPON_AA] = { range = 700, type = "MissileLauncher", canAttackGround = false },
		[WEAPON_SHIELD] = { range = 400, type = "Shield" },
		[WEAPON_STOCKPILE] = { range = 5000, type = "StarburstLauncher", stockpile = true },
		[WEAPON_DGUN] = { range = 250, type = "DGun", manualFire = true },
	}
	local unitDefs = {
		[DEF_ARTY] = {
			canAttack = true,
			isBuilding = true,
			speed = 0,
			weapons = { { weaponDef = WEAPON_SLOW } },
			customParams = { canareaattack = true },
		},
		[DEF_TANK] = {
			canAttack = true,
			speed = 60,
			modCategories = { surface = true, notsub = true },
			weapons = { { weaponDef = WEAPON_SLOW, onlyTargets = { notsub = true } } },
			customParams = {},
		},
		[DEF_RAPID_BOT] = {
			canAttack = true,
			speed = 70,
			modCategories = { surface = true, notsub = true },
			weapons = { { weaponDef = WEAPON_RAPID, onlyTargets = { notsub = true } } },
			customParams = {},
		},
		[DEF_AA] = {
			canAttack = true,
			speed = 50,
			weapons = { { weaponDef = WEAPON_AA, onlyTargets = { vtol = true } } },
			customParams = {},
		},
		[DEF_SHIELD] = {
			canAttack = true,
			isBuilding = true,
			weapons = { { weaponDef = WEAPON_SHIELD } },
			customParams = {},
		},
		[DEF_NUKE] = {
			canAttack = true,
			isBuilding = true,
			weapons = { { weaponDef = WEAPON_STOCKPILE } },
			customParams = {},
		},
		[DEF_BOMBER] = {
			canAttack = true,
			canFly = true,
			hoverAttack = false,
			speed = 200,
			weapons = { { weaponDef = WEAPON_SLOW } },
			customParams = {},
		},
		[DEF_SUB] = {
			canAttack = true,
			speed = 40,
			modCategories = { underwater = true },
			weapons = { { weaponDef = WEAPON_SLOW, onlyTargets = { underwater = true } } },
			customParams = {},
		},
		[DEF_COMMANDER] = {
			canAttack = true,
			canManualFire = true,
			speed = 40,
			weapons = {
				{ weaponDef = WEAPON_RAPID },
				{ weaponDef = WEAPON_DGUN },
			},
			customParams = {},
		},
	}
	return unitDefs, weaponDefs
end

local function loadSyncedGadget(opts)
	opts = opts or {}
	local unitDefs, weaponDefs = defaultDefs()
	local commands = opts.commands or {}
	local weaponStates = opts.weaponStates or { [1] = { salvoLeft = 0, nextSalvo = 0, reloadFrame = 0 } }
	local unitPos = opts.unitPos or { 0, 0, 0 }
	local orders = {}
	local finishedUnits = {}
	local insertedDescs = {}
	local reissued = {}
	local nextTag = 100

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
			OPT_SHIFT = CMD_OPT_SHIFT,
		},
		CMDTYPE = { ICON_AREA = 5 },
		Game = {
			gameSpeed = 30,
			mapSizeX = 4096,
			mapSizeZ = 4096,
			Commands = {
				ReissueOrder = function(...)
					reissued[#reissued + 1] = { ... }
				end,
			},
		},
		UnitDefs = unitDefs,
		WeaponDefs = weaponDefs,
		math = setmetatable({
			bit_and = function(a, b)
				return a % (b * 2) >= b and b or 0
			end,
		}, { __index = math }),
		Spring = {
			GetGroundHeight = opts.getGroundHeight or function()
				return 0
			end,
			GetUnitCurrentCommand = function(_, index)
				local command = commands[index or 1]
				if command then
					return command.id, command.options.coded, command.tag, unpack(command.params)
				end
			end,
			GetUnitDefID = function()
				return opts.unitDefID or DEF_ARTY
			end,
			GetUnitWeaponState = function(_, weaponNum, stateName)
				local state = weaponStates[weaponNum]
				return state and state[stateName]
			end,
			GetUnitWeaponTestRange = opts.getUnitWeaponTestRange,
			GetUnitWeaponTryTarget = opts.getUnitWeaponTryTarget,
			GetUnitIsStunned = opts.getUnitIsStunned,
			GetUnitPosition = function()
				return unitPos[1], unitPos[2], unitPos[3]
			end,
			GiveOrderToUnit = function(unitID, cmdID, params, cmdOpts)
				orders[#orders + 1] = { unitID, cmdID, params, cmdOpts }
				if cmdID == CMD_INSERT and params[1] == 0 then
					nextTag = nextTag + 1
					table.insert(commands, 1, {
						id = params[2],
						tag = nextTag,
						params = { params[4], params[5], params[6] },
						options = { coded = params[3] },
					})
				end
			end,
			UnitFinishCommand = function(unitID)
				finishedUnits[#finishedUnits + 1] = unitID
				table.remove(commands, 1)
			end,
			InsertUnitCmdDesc = function(unitID, desc)
				insertedDescs[#insertedDescs + 1] = { unitID = unitID, desc = desc }
			end,
		},
	}
	setmetatable(env, { __index = _G })

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()

	return {
		gadget = env.gadget,
		commands = commands,
		weaponStates = weaponStates,
		unitPos = unitPos,
		orders = orders,
		finishedUnits = finishedUnits,
		insertedDescs = insertedDescs,
		reissued = reissued,
	}
end

local function loadUnsyncedGadget(opts)
	opts = opts or {}
	local unitDefs, weaponDefs = defaultDefs()
	local selectedUnits = opts.selectedUnits or { 1 }
	local unitDefByID = opts.unitDefByID or { [1] = DEF_TANK }
	local enemies = opts.enemies or {}
	local activeCommand = opts.activeCommand or CMD_ATTACK
	local traceType = opts.traceType or "ground"
	local orders = {}

	local env = {
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return false
			end,
		},
		GameCMD = { AREA_ATTACK_GROUND = CMD_AREA_ATTACK_GROUND },
		CMD = {
			ATTACK = CMD_ATTACK,
			OPT_SHIFT = CMD_OPT_SHIFT,
		},
		CMDTYPE = { ICON_UNIT_OR_AREA = 16 },
		UnitDefs = unitDefs,
		WeaponDefs = weaponDefs,
		CallAsTeam = function(_, fn)
			return fn()
		end,
		Spring = {
			ENEMY_UNITS = -4,
			GetActiveCommand = function()
				return 1, activeCommand
			end,
			GetLocalTeamID = function()
				return 0
			end,
			GetMouseState = function()
				return 0, 0, true, false, false
			end,
			GetSelectedUnits = function()
				return selectedUnits
			end,
			GetUnitDefID = function(unitID)
				return unitDefByID[unitID]
			end,
			GetUnitsInCylinder = function()
				return enemies
			end,
			GiveOrderToUnitArray = function(units, cmdID, params, cmdOpts)
				orders[#orders + 1] = { units = units, cmdID = cmdID, params = params, opts = cmdOpts }
			end,
			SetCustomCommandDrawData = function() end,
			TraceScreenRay = function()
				return traceType
			end,
			WorldToScreenCoords = function()
				return 100, 100
			end,
		},
	}
	setmetatable(env, { __index = _G })

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()

	return env.gadget, orders, function(newType)
		traceType = newType
	end
end

describe("unit_areaattack (synced)", function()
	it("enables area attack for all ground-attack units and excludes non-ground/special units", function()
		local ctx = loadSyncedGadget()
		local g = ctx.gadget

		assert.is_true(g:AllowCommand(1, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 1))
		assert.is_true(g:AllowCommand(2, DEF_TANK, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 2))
		assert.is_true(g:AllowCommand(3, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 3))
		assert.is_true(g:AllowCommand(4, DEF_BOMBER, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 4))
		assert.is_true(g:AllowCommand(5, DEF_COMMANDER, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 5))

		assert.is_false(g:AllowCommand(6, DEF_AA, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 6))
		assert.is_false(g:AllowCommand(7, DEF_SHIELD, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 7))
		assert.is_false(g:AllowCommand(8, DEF_NUKE, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 }, {}, 8))
	end)

	it("does not insert a duplicate Area Attack button on fixed-wing bombers", function()
		local ctx = loadSyncedGadget()
		ctx.gadget:UnitCreated(1, DEF_TANK, 0)
		ctx.gadget:UnitCreated(2, DEF_BOMBER, 0)
		ctx.gadget:UnitCreated(3, DEF_AA, 0)

		assert.equals(1, #ctx.insertedDescs)
		assert.equals(1, ctx.insertedDescs[1].unitID)
	end)

	it("converts zero/tiny radius orders to regular attack", function()
		local ctx = loadSyncedGadget()
		assert.is_false(ctx.gadget:AllowCommand(1, DEF_TANK, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 1 }, {}, 5))
		assert.equals(1, #ctx.reissued)
		assert.equals(CMD_ATTACK, ctx.reissued[1][2])
	end)

	it("marks generated shots internal and caps depth from near edge for mobile units far from large areas", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_RAPID_BOT, -- range 250, bufferedRange 225
			unitPos = { 2000, 0, 500 }, -- 1500 from center, r=600 -> near edge at (2000, 1400)
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 2000, 0, 2000, 600 }, options = { coded = 0 } },
			},
		})

		for i = 1, 20 do
			ctx.gadget:CommandFallback(UNIT_ID, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 2000, 0, 2000, 600 })
			ctx.gadget:GameFrame(i)
			local params = ctx.orders[i][3]
			assert.equals(CMD_INSERT, ctx.orders[i][2])
			assert.equals(CMD_OPT_INTERNAL, params[3])
			local tx, tz = params[4], params[6]
			local distToCenter = math.sqrt((tx - 2000) ^ 2 + (tz - 2000) ^ 2)
			local distToNearEdge = math.sqrt((tx - 2000) ^ 2 + (tz - 1400) ^ 2)
			assert.is_true(distToCenter <= 600 + 1e-6)
			assert.is_true(distToNearEdge <= 225 + 1e-6)
			table.remove(ctx.commands, 1)
		end
	end)

	it("picks only from the reachable overlap when a mobile unit is already in range of part of the circle", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_RAPID_BOT, -- range 250, bufferedRange 225
			unitPos = { 2000, 0, 1250 }, -- 750 from center, r=600 -> 150 from edge (< 225)
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 2000, 0, 2000, 600 }, options = { coded = 0 } },
			},
		})

		for i = 1, 20 do
			ctx.gadget:CommandFallback(UNIT_ID, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 2000, 0, 2000, 600 })
			ctx.gadget:GameFrame(i)
			local params = ctx.orders[i][3]
			local tx, tz = params[4], params[6]
			local distToCenter = math.sqrt((tx - 2000) ^ 2 + (tz - 2000) ^ 2)
			local distToUnit = math.sqrt((tx - 2000) ^ 2 + (tz - 1250) ^ 2)
			assert.is_true(distToCenter <= 600 + 1e-6)
			assert.is_true(distToUnit <= 225 + 1e-6)
			table.remove(ctx.commands, 1)
		end
	end)

	it("does not apply standoff cap when unit is inside the circle or is a fixed-wing bomber", function()
		local insideCtx = loadSyncedGadget({
			unitDefID = DEF_RAPID_BOT,
			unitPos = { 2000, 0, 1800 }, -- inside circle (2000, 2000, r=600)
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 2000, 0, 2000, 600 }, options = { coded = 0 } },
			},
		})
		local sawFarPoint = false
		for i = 1, 40 do
			insideCtx.gadget:CommandFallback(UNIT_ID, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 2000, 0, 2000, 600 })
			insideCtx.gadget:GameFrame(i)
			local params = insideCtx.orders[i][3]
			local tx, tz = params[4], params[6]
			if math.sqrt((tx - 2000) ^ 2 + (tz - 1800) ^ 2) > 250 then
				sawFarPoint = true
			end
			table.remove(insideCtx.commands, 1)
		end
		assert.is_true(sawFarPoint)

		local bomberCtx = loadSyncedGadget({
			unitDefID = DEF_BOMBER, -- range 1000, bomber ignores standoff cap
			unitPos = { 2000, 0, 100 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 2000, 0, 2000, 1500 }, options = { coded = 0 } },
			},
		})
		local sawDeepPoint = false
		for i = 1, 40 do
			bomberCtx.gadget:CommandFallback(UNIT_ID, DEF_BOMBER, 0, CMD_AREA_ATTACK_GROUND, { 2000, 0, 2000, 1500 })
			bomberCtx.gadget:GameFrame(i)
			local params = bomberCtx.orders[i][3]
			local tx, tz = params[4], params[6]
			if math.sqrt((tx - 2000) ^ 2 + (tz - 500) ^ 2) > 1000 then
				sawDeepPoint = true
			end
			table.remove(bomberCtx.commands, 1)
		end
		assert.is_true(sawDeepPoint)
	end)

	it("skips inserting an unreachable shot for immobile units out of range", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			unitPos = { 0, 0, 0 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 3000, 0, 3000, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 3000, 0, 3000, 50 })
		ctx.gadget:GameFrame(1)

		assert.equals(0, #ctx.orders)
	end)

	it("uses full weapon range without standoff buffer for immobile units", function()
		-- DEF_ARTY has range 1000; circle at (1040, 0) with radius 60 overlaps [980, 1000] (past mobile buffer 952).
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			unitPos = { 0, 0, 0 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 1040, 0, 0, 60 }, options = { coded = 0 } },
			},
		})

		for i = 1, 10 do
			ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 1040, 0, 0, 60 })
			ctx.gadget:GameFrame(i)
			assert.equals(i, #ctx.orders)
			local params = ctx.orders[i][3]
			local dist = math.sqrt(params[4] ^ 2 + params[6] ^ 2)
			assert.is_true(dist >= 980 - 1e-6 and dist <= 1000 + 1e-6)
			table.remove(ctx.commands, 1)
		end
	end)

	it("samples into height-bonus range past flat weaponDef.range for immobile and mobile units", function()
		local function heightBonusRange(_, _, tx, _, tz)
			return math.sqrt(tx * tx + tz * tz) <= 1400
		end

		-- Immobile unit (flat range 1000, actual height-bonus range 1400) overlapping [850, 1450].
		local artyCtx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			unitPos = { 0, 200, 0 },
			getUnitWeaponTestRange = heightBonusRange,
			getUnitWeaponTryTarget = heightBonusRange,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 1150, 0, 0, 300 }, options = { coded = 0 } },
			},
		})
		local sawHeightBonusArty = false
		for i = 1, 30 do
			artyCtx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 1150, 0, 0, 300 })
			artyCtx.gadget:GameFrame(i)
			local params = artyCtx.orders[i][3]
			local dist = math.sqrt(params[4] ^ 2 + params[6] ^ 2)
			assert.is_true(dist <= 1400 + 1e-6)
			if dist > 1000 then
				sawHeightBonusArty = true
			end
			table.remove(artyCtx.commands, 1)
		end
		assert.is_true(sawHeightBonusArty)

		-- Mobile unit on high ground (flat range 250, actual height-bonus range 450) with circle [350, 650].
		local function mobileHeightRange(_, _, tx, _, tz)
			return math.sqrt(tx * tx + tz * tz) <= 450
		end
		local mobileCtx = loadSyncedGadget({
			unitDefID = DEF_RAPID_BOT,
			unitPos = { 0, 200, 0 },
			getUnitWeaponTestRange = mobileHeightRange,
			getUnitWeaponTryTarget = mobileHeightRange,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 500, 0, 0, 150 }, options = { coded = 0 } },
			},
		})
		for i = 1, 20 do
			mobileCtx.gadget:CommandFallback(UNIT_ID, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 500, 0, 0, 150 })
			mobileCtx.gadget:GameFrame(i)
			local params = mobileCtx.orders[i][3]
			local dist = math.sqrt(params[4] ^ 2 + params[6] ^ 2)
			assert.is_true(dist >= 350 - 1e-6 and dist <= 450 + 1e-6)
			table.remove(mobileCtx.commands, 1)
		end
	end)

	it("samples continuously across all consecutive queued areas when no order follows them", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			unitPos = { 500, 0, 500 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 200, 0, 500, 50 }, options = { coded = 0 } },
				{ id = CMD_AREA_ATTACK_GROUND, tag = 45, params = { 800, 0, 500, 50 }, options = { coded = 0 } },
			},
		})

		local hitArea1, hitArea2 = false, false
		for i = 1, 40 do
			ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 200, 0, 500, 50 })
			ctx.gadget:GameFrame(i)
			local params = ctx.orders[i][3]
			local tx, tz = params[4], params[6]
			if math.sqrt((tx - 200) ^ 2 + (tz - 500) ^ 2) <= 50 + 1e-6 then
				hitArea1 = true
			elseif math.sqrt((tx - 800) ^ 2 + (tz - 500) ^ 2) <= 50 + 1e-6 then
				hitArea2 = true
			end
			table.remove(ctx.commands, 1)
		end

		assert.is_true(hitArea1)
		assert.is_true(hitArea2)
	end)

	it("fires once per area circle in sequence when another order is queued after them", function()
		local CMD_MOVE = 10
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			unitPos = { 500, 0, 500 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 200, 0, 500, 50 }, options = { coded = 0 } },
				{ id = CMD_AREA_ATTACK_GROUND, tag = 45, params = { 800, 0, 500, 50 }, options = { coded = 0 } },
				{ id = CMD_MOVE, tag = 46, params = { 500, 0, 500 }, options = { coded = 0 } },
			},
		})

		-- First circle: must sample only from area 1, then finish area 1 after one salvo.
		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 200, 0, 500, 50 })
		ctx.gadget:GameFrame(1)
		local p1 = ctx.orders[1][3]
		assert.is_true(math.sqrt((p1[4] - 200) ^ 2 + (p1[6] - 500) ^ 2) <= 50 + 1e-6)

		ctx.weaponStates[1].reloadFrame = 120
		ctx.gadget:GameFramePost(2)
		assert.equals(CMD_AREA_ATTACK_GROUND, ctx.commands[1].id)
		assert.equals(45, ctx.commands[1].tag)

		-- Second circle: must sample only from area 2, then finish area 2 and leave MOVE at queue front.
		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 800, 0, 500, 50 })
		ctx.gadget:GameFrame(120)
		local p2 = ctx.orders[2][3]
		assert.is_true(math.sqrt((p2[4] - 800) ^ 2 + (p2[6] - 500) ^ 2) <= 50 + 1e-6)

		ctx.weaponStates[1].reloadFrame = 240
		ctx.gadget:GameFramePost(121)
		assert.equals(1, #ctx.commands)
		assert.equals(CMD_MOVE, ctx.commands[1].id)
	end)

	it("falls back to other reachable queued areas when one queued area is out of range", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY, -- range 1000
			unitPos = { 0, 0, 0 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 3000, 0, 3000, 50 }, options = { coded = 0 } },
				{ id = CMD_AREA_ATTACK_GROUND, tag = 45, params = { 400, 0, 0, 50 }, options = { coded = 0 } },
			},
		})

		for i = 1, 10 do
			ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 3000, 0, 3000, 50 })
			ctx.gadget:GameFrame(i)
			assert.equals(i, #ctx.orders)
			local params = ctx.orders[i][3]
			local tx, tz = params[4], params[6]
			assert.is_true(math.sqrt((tx - 400) ^ 2 + tz ^ 2) <= 50 + 1e-6)
			table.remove(ctx.commands, 1)
		end
	end)

	it("changes target right after one complete salvo for slow weapons", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 200, 0, 200, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 200, 0, 200, 50 })
		ctx.gadget:GameFrame(1)
		ctx.gadget:GameFramePost(1)
		assert.equals(0, #ctx.finishedUnits)

		-- Starts firing a 2-shot burst with a long reload (> 30 frames).
		ctx.weaponStates[1].reloadFrame = 120
		ctx.weaponStates[1].salvoLeft = 1
		ctx.weaponStates[1].nextSalvo = 4
		ctx.gadget:GameFramePost(2)
		assert.equals(0, #ctx.finishedUnits)

		-- Delayed nextSalvo does not finish early.
		ctx.weaponStates[1].salvoLeft = 0
		ctx.gadget:GameFramePost(3)
		assert.equals(0, #ctx.finishedUnits)

		ctx.gadget:GameFramePost(4)
		assert.same({ UNIT_ID }, ctx.finishedUnits)
	end)

	it("keeps firing at the same spot for ~1s with rapid-fire weapons before switching", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_RAPID_BOT,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 100, 0, 100, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_RAPID_BOT, 0, CMD_AREA_ATTACK_GROUND, { 100, 0, 100, 50 })
		ctx.gadget:GameFrame(10)
		ctx.gadget:GameFramePost(10)

		-- Rapid weapon fires every 8 frames (< 30 frame window).
		ctx.weaponStates[1].reloadFrame = 18
		ctx.gadget:GameFramePost(11)
		assert.equals(0, #ctx.finishedUnits)

		ctx.weaponStates[1].reloadFrame = 26
		ctx.gadget:GameFramePost(18)
		assert.equals(0, #ctx.finishedUnits)

		ctx.weaponStates[1].reloadFrame = 34
		ctx.gadget:GameFramePost(26)
		assert.equals(0, #ctx.finishedUnits)

		ctx.weaponStates[1].reloadFrame = 42
		ctx.gadget:GameFramePost(34)
		assert.equals(0, #ctx.finishedUnits)

		-- At frame 11 + 30 = 41, the 1-second window ends.
		ctx.gadget:GameFramePost(41)
		assert.same({ UNIT_ID }, ctx.finishedUnits)
	end)

	it("removes only the generated shot if another command moves ahead of it", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 200, 0, 200, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 200, 0, 200, 50 })
		ctx.gadget:GameFrame(1)
		local generatedTag = ctx.commands[1].tag

		-- Start firing, then another command moves ahead of the generated shot.
		ctx.weaponStates[1].reloadFrame = 120
		ctx.weaponStates[1].salvoLeft = 1
		ctx.weaponStates[1].nextSalvo = 3
		ctx.gadget:GameFramePost(2)

		table.insert(ctx.commands, 1, { id = 10, tag = 999, params = { 0, 0, 0 }, options = { coded = 0 } })
		ctx.weaponStates[1].salvoLeft = 0
		ctx.gadget:GameFramePost(3)

		assert.equals(0, #ctx.finishedUnits)
		assert.same({ UNIT_ID, CMD_REMOVE, { generatedTag }, 0 }, ctx.orders[2])
	end)

	it("keeps a generated attack persistent if the area command behind it is removed", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_ARTY,
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 200, 0, 200, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_ARTY, 0, CMD_AREA_ATTACK_GROUND, { 200, 0, 200, 50 })
		ctx.gadget:GameFrame(1)
		table.remove(ctx.commands, 2) -- remove CMD_AREA_ATTACK_GROUND

		ctx.weaponStates[1].reloadFrame = 120
		ctx.gadget:GameFramePost(2)

		assert.equals(0, #ctx.finishedUnits)
		assert.equals(1, #ctx.orders)
	end)

	it("re-rolls a blocked spot after stall timeout without timing out while moving", function()
		local ctx = loadSyncedGadget({
			unitDefID = DEF_TANK,
			unitPos = { 0, 0, 0 },
			commands = {
				{ id = CMD_AREA_ATTACK_GROUND, tag = 44, params = { 1000, 0, 1000, 50 }, options = { coded = 0 } },
			},
		})

		ctx.gadget:CommandFallback(UNIT_ID, DEF_TANK, 0, CMD_AREA_ATTACK_GROUND, { 1000, 0, 1000, 50 })
		ctx.gadget:GameFrame(1)

		-- Moving every second prevents stall timeout.
		for frame = 1, 300 do
			if frame % 30 == 0 then
				ctx.unitPos[1] = ctx.unitPos[1] + 50
			end
			ctx.gadget:GameFramePost(frame)
		end
		assert.equals(0, #ctx.finishedUnits)

		-- Once stationary and unable to fire for 8 seconds (240 frames), it finishes to re-roll.
		for frame = 301, 550 do
			ctx.gadget:GameFramePost(frame)
		end
		assert.same({ UNIT_ID }, ctx.finishedUnits)
	end)
end)

describe("unit_areaattack (unsynced)", function()
	it("converts area attack with zero targets to AREA_ATTACK_GROUND for capable units", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1, 2 },
			unitDefByID = { [1] = DEF_TANK, [2] = DEF_AA },
			enemies = {},
		})

		local handled = g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, { shift = true })
		assert.is_true(handled)
		assert.equals(1, #orders)
		assert.same({ 1 }, orders[1].units)
		assert.equals(CMD_AREA_ATTACK_GROUND, orders[1].cmdID)
		assert.same({ 500, 0, 500, 150 }, orders[1].params)
		assert.equals(CMD_OPT_SHIFT, orders[1].opts)
	end)

	it("leaves normal area attack to engine when valid targets exist", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK, [50] = DEF_TANK },
			enemies = { 50 },
		})

		assert.is_false(g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, {}))
		assert.equals(0, #orders)
	end)

	it("treats radar blips outside LOS as valid targets", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK }, -- enemy 50 has nil unitDefID (radar blip)
			enemies = { 50 },
		})

		assert.is_false(g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, {}))
		assert.equals(0, #orders)
	end)

	it("triggers area ground attack when enemies in area cannot be targeted by selected units", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK, [50] = DEF_SUB },
			enemies = { 50 },
		})

		assert.is_true(g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, {}))
		assert.equals(1, #orders)
		assert.equals(CMD_AREA_ATTACK_GROUND, orders[1].cmdID)
	end)

	it("forces AREA_ATTACK_GROUND with Alt when drag starts on ground even with targets present", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK, [50] = DEF_TANK },
			enemies = { 50 },
			traceType = "ground",
		})

		g:MousePress(100, 100, 1)
		local handled = g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, { alt = true })
		assert.is_true(handled)
		assert.equals(1, #orders)
		assert.equals(CMD_AREA_ATTACK_GROUND, orders[1].cmdID)
		assert.equals(0, orders[1].opts)
	end)

	it("does not intercept Alt area attack when drag starts on a unit", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK, [50] = DEF_TANK },
			enemies = { 50 },
			traceType = "unit",
		})

		g:MousePress(100, 100, 1)
		assert.is_false(g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, { alt = true }))
		assert.equals(0, #orders)
	end)

	it("does not intercept Ctrl area attack so engine queued-attack removal still works", function()
		local g, orders = loadUnsyncedGadget({
			selectedUnits = { 1 },
			unitDefByID = { [1] = DEF_TANK },
			enemies = {},
		})

		assert.is_false(g:CommandNotify(CMD_ATTACK, { 500, 0, 500, 150 }, { ctrl = true }))
		assert.equals(0, #orders)
	end)
end)

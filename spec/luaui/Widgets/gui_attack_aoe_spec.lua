local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_attack_aoe.lua"

local LIGHTNING, DIRECT, COMMANDER, CANNON, SCATTER_CANNON = 1, 2, 3, 4, 5
local CMD_ATTACK, CMD_MANUALFIRE = 20, 105

local function weaponDef(overrides)
	local def = {
		name = "weapon",
		type = "LaserCannon",
		canAttackGround = true,
		damageAreaOfEffect = 60,
		edgeEffectiveness = 0.5,
		accuracy = 0,
		sprayAngle = 0,
		range = 1000,
		projectilespeed = 10,
		customParams = {},
	}
	for key, value in pairs(overrides or {}) do
		def[key] = value
	end
	return def
end

local function unitDef(weaponDefID, overrides)
	local def = {
		name = "unit",
		modelname = "Units/UNIT.s3o",
		cost = 100,
		speed = 50,
		weapons = { { weaponDef = weaponDefID } },
	}
	for key, value in pairs(overrides or {}) do
		def[key] = value
	end
	return def
end

describe("luaui.Widgets.gui_attack_aoe", function()
	---@type any, any, any, any, any, any
	local env, widget, selection, activeCommand, target, traces
	---@type any, any, any, any, any, any
	local listCalls, vertices, circles, lines, positions, drawing
	local alpha, outlineAlpha -- current color, and the color of the last list drawn: the AoE outline

	-- Draws one frame and returns what it put on screen.
	local function draw()
		listCalls, vertices, circles, lines, traces = {}, 0, 0, {}, 0
		widget:DrawWorldPreUnit()
		return listCalls
	end

	local function select(units)
		selection = units
		widget:SelectionChanged()
		widget:Update(1)
	end

	before_each(function()
		selection, positions, drawing = {}, {}, nil
		activeCommand = CMD_ATTACK
		target = { 500, 10, 500 }
		local noop = function() end
		local nextList = 0
		env = SpecEnv.new({
			WG = {},
			-- the engine's LuaMathExtra, and what common/numberfunctions.lua builds on it
			math = {
				tau = 2 * math.pi,
				mix = function(a, b, t)
					return a + (b - a) * t
				end,
				diag = function(x, y)
					return math.sqrt(x * x + y * y)
				end,
				distance2d = function(x1, z1, x2, z2)
					return math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2)
				end,
				distance3d = function(x1, y1, z1, x2, y2, z2)
					return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2 + (z1 - z2) ^ 2)
				end,
				normalize = function(x, y, z)
					local length = math.sqrt(x * x + y * y + z * z)
					return x / length, y / length, z / length
				end,
			},
			CMD = { ATTACK = CMD_ATTACK, MANUALFIRE = CMD_MANUALFIRE },
			GameCMD = { UNIT_SET_TARGET = 1, UNIT_SET_TARGET_NO_GROUND = 2, MANUAL_LAUNCH = 3 },
			Game = { gameSpeed = 30, gravity = 100, mapSizeX = 4096, mapSizeZ = 4096 },
			GL = {
				LINES = "lines",
				LINE_LOOP = "loop",
				LINE_STRIP = "strip",
				TRIANGLE_STRIP = "tris",
				TRIANGLE_FAN = "fan",
			},
			UnitDefs = {
				[LIGHTNING] = unitDef(1),
				[DIRECT] = unitDef(2),
				[COMMANDER] = unitDef(
					3,
					{ name = "corcomlvl2_scav", modelname = "Units/CORCOM.s3o", canManualFire = true }
				),
				[CANNON] = unitDef(4),
				[SCATTER_CANNON] = unitDef(5),
			},
			WeaponDefs = {
				[1] = weaponDef({ type = "LightningCannon", customParams = { spark_range = "60" } }),
				[2] = weaponDef({ sprayAngle = 0.05 }),
				[3] = weaponDef({ type = "DGun", manualFire = true, energyCost = 0, range = 250 }),
				[4] = weaponDef({ type = "Cannon", projectilespeed = 20 }),
				[5] = weaponDef({ type = "Cannon", projectilespeed = 20, sprayAngle = 0.1 }),
			},
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetGroundExtremes = function()
					return 0, 0, 0, 0
				end,
				GetActiveCommand = function()
					return 1, activeCommand
				end,
				GetCameraPosition = function()
					return 500, 1010, 500
				end,
				GetMouseState = function()
					return 10, 10
				end,
				GetSelectedUnitsSorted = function()
					return selection
				end,
				GetUnitPosition = function(unitID)
					local position = positions[unitID] or { 100, 0, 500 }
					return position[1], position[2], position[3]
				end,
				GetUnitStates = function()
					return 1, 1, false, false, false, false, false
				end,
				GetUnitRadius = function()
					return 20
				end,
				GetUnitWeaponTestRange = function()
					return true
				end,
				GetTeamResources = function()
					return 1000
				end,
				TraceScreenRay = function()
					traces = traces + 1
					return "ground", target
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				IsAboveMiniMap = function()
					return false
				end,
			},
			gl = {
				LuaShader = { CheckShaderUpdates = noop },
				BeginEnd = function(mode, func, ...)
					drawing = mode
					func(...)
					drawing = nil
				end,
				Vertex = function(x, _, z)
					vertices = (vertices or 0) + 1
					if drawing == "lines" and lines then
						lines[#lines + 1] = { x, z }
					end
				end,
				CreateList = function(func, ...)
					local before = vertices
					func(...)
					vertices = before
					nextList = nextList + 1
					return nextList
				end,
				CallList = function(list)
					listCalls[#listCalls + 1] = list
					outlineAlpha = alpha
				end,
				Color = function(_, _, _, a)
					alpha = a
				end,
				DrawGroundCircle = function()
					circles = circles + 1
				end,
				DeleteList = noop,
				DepthTest = noop,
				LineWidth = noop,
				PopMatrix = noop,
				PushMatrix = noop,
				Rotate = noop,
				Scale = noop,
				Translate = noop,
			},
		})
		env.widget = {}
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("draws the AoE of many units of one type once, without per-frame vertices", function()
		select({ [LIGHTNING] = { 1 } })
		draw()
		local single = draw()
		assert.are.equal(13, #single) -- 12 pulse bands and the outline
		assert.are.equal(0, vertices)

		local units = {}
		for i = 1, 50 do
			units[i] = i
		end
		select({ [LIGHTNING] = units })
		draw()
		assert.are.equal(#single, #draw())
		assert.are.equal(0, vertices)
	end)

	it("keeps one scatter cone per unit", function()
		select({ [DIRECT] = { 1 } })
		local single = #draw()
		assert.are.equal(4, vertices)
		select({ [DIRECT] = { 1, 2, 3 } })
		assert.are.equal(single, #draw())
		assert.are.equal(12, vertices)
	end)

	it("draws a cannon's AoE once after the scatter of all its units", function()
		select({ [CANNON] = { 1 } })
		local single = #draw()
		assert.is_true(single > 0)
		select({ [CANNON] = { 1, 2, 3 } })
		assert.are.equal(single, #draw())
	end)

	it("fades a cannon's shared AoE by the weakest scatter", function()
		positions = { [1] = { 460, 0, 500 }, [2] = { 100, 0, 500 }, [3] = { 300, 0, 500 } }
		local function aoeAlpha(units)
			select({ [SCATTER_CANNON] = units })
			draw()
			return outlineAlpha
		end
		local near, far = aoeAlpha({ 1 }), aoeAlpha({ 2 })
		assert.is_true(far < near)
		assert.near(near, aoeAlpha({ 1, 2, 3 }), 1e-9)
	end)

	it("traces the cursor once a frame", function()
		select({ [LIGHTNING] = { 1 } })
		draw()
		assert.are.equal(1, traces)
	end)

	it("offsets the D-gun line of every commander that uses a known model", function()
		activeCommand = CMD_MANUALFIRE
		select({ [COMMANDER] = { 1 } })
		draw()
		assert.are.equal(1, circles)
		-- the two lines run 60 elmos to either side of their centre, which is the barrel and not the unit
		local offsetX = (lines[1][1] + lines[3][1]) / 2 - 100
		local offsetZ = (lines[1][2] + lines[3][2]) / 2 - 500
		assert.near(14, math.sqrt(offsetX * offsetX + offsetZ * offsetZ), 0.01)
	end)
end)

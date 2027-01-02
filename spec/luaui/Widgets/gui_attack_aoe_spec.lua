local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_attack_aoe.lua"

local LIGHTNING, DIRECT, COMMANDER, CANNON, SCATTER_CANNON, ROCKET, SILO, EMP, JUNO = 1, 2, 3, 4, 5, 6, 7, 8, 9
local PRECISE, SECTOR = 10, 11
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

local function rocketDef(overrides)
	local def = weaponDef({
		type = "StarburstLauncher",
		startvelocity = 5,
		weaponAcceleration = 0.5,
		uptime = 2,
		turnRate = 0.05,
	})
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

---@class (private) DrawnBlast
---@field [integer] number radius, alpha, style
---@field x number
---@field z number
---@field phase number
---@field strength number

describe("luaui.Widgets.gui_attack_aoe", function()
	---@type any, any, any, any, any, any
	local env, widget, selection, activeCommand, target, traces
	---@type any, any, any, any, any, any
	local listCalls, vertices, circles, lines, positions, drawing
	local weaponReach, groundHit, pathColors, pathEnd, color
	local moves, scales, callins -- of the matrix, and the widget's callins that were toggled
	local queues = {} ---@type table<integer, number[][]>
	local globals = {} ---@type table<string, function>
	local commandReads, guiHidden = 0, false
	local blasts = {} ---@type DrawnBlast[]

	-- Draws one frame and returns what it put on screen.
	local function draw()
		listCalls, vertices, circles, lines, traces, blasts = {}, 0, 0, {}, 0, {}
		widget:DrawWorldPreUnit()
		return blasts
	end

	---@return DrawnBlast
	local function blastAt(index)
		return (assert(blasts[index]))
	end

	-- Draws one frame and returns the color of the missile's path, where it ends, and the number of blast areas.
	local function drawPath()
		local blastCount = #draw()
		pathColors = {}
		widget:DrawWorld()
		return pathColors[#pathColors], pathEnd, blastCount
	end

	local function select(units)
		selection = units
		widget:SelectionChanged()
		widget:Update(1)
		widget:Update(0)
	end

	before_each(function()
		queues, commandReads, globals, guiHidden = {}, 0, {}, false
		selection, positions, drawing = {}, {}, nil
		activeCommand = CMD_ATTACK
		target = { 500, 10, 500 }
		moves, scales, callins = {}, {}, {}
		weaponReach, groundHit, pathColors, pathEnd, color = 1000, nil, {}, nil, nil
		local noop = function() end
		local uploaded = {} ---@type number[]
		local shader = {
			Initialize = function()
				return true
			end,
		}
		for _, name in ipairs({ "Activate", "Deactivate", "SetUniform", "Finalize" }) do
			shader[name] = noop
		end
		local shaderLibrary = setmetatable({
			CheckShaderUpdates = noop,
			GetEngineUniformBufferDefs = function()
				return ""
			end,
		}, {
			__call = function()
				return shader
			end,
		})
		local nextList = 0
		env = SpecEnv.new({
			WG = {},
			widgetHandler = {
				RegisterGlobal = function(_, name, callback)
					globals[name] = callback
				end,
				UpdateCallIn = function(_, name)
					callins[#callins + 1] = "+" .. name
				end,
				RemoveCallIn = function(_, name)
					callins[#callins + 1] = "-" .. name
				end,
			},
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
			Game = { gameSpeed = 30, gravity = 100, maxUnits = 32000, mapSizeX = 4096, mapSizeZ = 4096 },
			GL = {
				LINES = "lines",
				LINE_LOOP = "loop",
				LINE_STRIP = "strip",
				TRIANGLE_STRIP = "tris",
				TRIANGLE_FAN = "fan",
			},
			UnitDefs = {
				[PRECISE] = unitDef(9),
				[SECTOR] = unitDef(10),
				[LIGHTNING] = unitDef(1),
				[DIRECT] = unitDef(2),
				[COMMANDER] = unitDef(
					3,
					{ name = "corcomlvl2_scav", modelname = "Units/CORCOM.s3o", canManualFire = true }
				),
				[CANNON] = unitDef(4),
				[SCATTER_CANNON] = unitDef(5),
				[ROCKET] = unitDef(6, { weapons = { { weaponDef = 6, maxAngleDif = -1 } } }),
				[SILO] = unitDef(6, { speed = 0, weapons = { { weaponDef = 6, maxAngleDif = -1 } } }),
				[EMP] = unitDef(7, { weapons = { { weaponDef = 7, maxAngleDif = -1 } } }),
				[JUNO] = unitDef(8, { weapons = { { weaponDef = 8, maxAngleDif = -1 } } }),
			},
			WeaponDefs = {
				[9] = weaponDef({ damageAreaOfEffect = 4 }),
				[10] = weaponDef({
					type = "Cannon",
					customParams = { speceffect = "sector_fire", spread_angle = "12", max_range_reduction = "0.3" },
				}),
				[1] = weaponDef({ type = "LightningCannon", customParams = { spark_range = "60" } }),
				[2] = weaponDef({ sprayAngle = 0.05 }),
				[3] = weaponDef({ type = "DGun", manualFire = true, energyCost = 0, range = 250 }),
				[4] = weaponDef({ type = "Cannon", projectilespeed = 20 }),
				[5] = weaponDef({ type = "Cannon", projectilespeed = 20, sprayAngle = 0.1 }),
				[6] = rocketDef(),
				[7] = rocketDef({ paralyzer = true }),
				[8] = rocketDef({ customParams = { junotype = "base" }, damageAreaOfEffect = 700 }),
			},
			Spring = {
				GetUnitCommandCount = function(unitID)
					return queues[unitID] and #queues[unitID] or 0
				end,
				GetUnitCurrentCommand = function(unitID, index)
					commandReads = commandReads + 1
					return unpack(queues[unitID][index])
				end,
				IsGUIHidden = function()
					return guiHidden
				end,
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
				GetUnitWeaponTestRange = function(unitID, _, x, _, z)
					local position = positions[unitID] or { 100, 0, 500 }
					return math.sqrt((x - position[1]) ^ 2 + (z - position[3]) ^ 2) <= weaponReach
				end,
				GetUnitWeaponVectors = function(unitID)
					local position = positions[unitID] or { 100, 0, 500 }
					return position[1], 20, position[3], 0, 1, 0
				end,
				GetGameRulesParam = noop,
				GetCameraFOV = function()
					return 45
				end,
				TraceRayGroundBetweenPositions = function(x, y, z)
					if groundHit then
						local dx, dy, dz = groundHit[1] - x, groundHit[2] - y, groundHit[3] - z
						return math.sqrt(dx * dx + dy * dy + dz * dz), groundHit[1], groundHit[2], groundHit[3]
					end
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
				GetMiniMapRotation = function()
					return 0
				end,
				IsUnitAllied = function()
					return false
				end,
			},
			gl = {
				LuaShader = shaderLibrary,
				Blending = noop,
				Culling = noop,
				Texture = noop,
				GetVBO = function()
					return {
						Define = noop,
						Upload = function(_, data)
							uploaded = data
						end,
					}
				end,
				GetVAO = function()
					return {
						AttachInstanceBuffer = noop,
						DrawArrays = function(_, _, _, _, count)
							for i = 0, count - 1 do
								local offset = i * 20
								blasts[#blasts + 1] = {
									uploaded[offset + 4],
									uploaded[offset + 8],
									uploaded[offset + 9],
									x = assert(uploaded[offset + 1]),
									z = assert(uploaded[offset + 3]),
									phase = assert(uploaded[offset + 11]),
									strength = assert(uploaded[offset + 12]),
								}
							end
						end,
					}
				end,
				BeginEnd = function(mode, func, ...)
					drawing = mode
					func(...)
					drawing = nil
				end,
				Vertex = function(x, _, z)
					vertices = (vertices or 0) + 1
					if drawing == "strip" then
						pathEnd = { x, z }
					end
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
					pathColors[#pathColors + 1] = color
				end,
				Color = function(red, green, blue)
					color = { red, green, blue }
				end,
				Billboard = noop,
				DrawGroundCircle = function()
					circles = circles + 1
				end,
				DeleteList = noop,
				DepthTest = noop,
				LineWidth = noop,
				PopMatrix = noop,
				PushMatrix = noop,
				Rotate = noop,
				Scale = function(...)
					scales[#scales + 1] = { ... }
				end,
				Translate = function(...)
					moves[#moves + 1] = { ... }
				end,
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
		assert.are.equal(1, #single)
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
			return blastAt(1)[2]
		end
		local near, far = aoeAlpha({ 1 }), aoeAlpha({ 2 })
		assert.is_true(far < near)
		assert.is_true(far > 0.5) -- still visible
		assert.near(near, aoeAlpha({ 1, 2, 3 }), 1e-9)
	end)

	it("colors a missile's path by whether it lands, and ends it where the weapon reaches", function()
		local DAMAGE, BLOCKED, GREY = { 1, 0.33, 0.25 }, { 1, 0.72, 0.1 }, { 0.72, 0.72, 0.72 }
		select({ [ROCKET] = { 1 } })
		local pathColor, finish, inRangeBlasts = drawPath()
		assert.are.same(DAMAGE, pathColor)
		assert.are.same({ 500, 500 }, finish)

		groundHit = { 400, 60, 500 }
		target = { 510, 10, 500 }
		pathColor, finish = drawPath()
		assert.are.same(BLOCKED, pathColor)
		assert.are.same({ 400, 500 }, finish)

		groundHit = nil
		target = { 1500, 10, 500 }
		local blastCount
		pathColor, finish, blastCount = drawPath()
		assert.are.same(GREY, pathColor)
		assert.near(1100, finish[1], 1)
		assert.are.equal(inRangeBlasts, blastCount) -- the unit will drive there, so the AoE stays at the cursor

		select({ [SILO] = { 1 } })
		pathColor, finish, blastCount = drawPath()
		assert.are.same(GREY, pathColor)
		assert.near(1100, finish[1], 1)
		assert.are.equal(0, blastCount)
	end)

	it("colors the path by the kind of weapon", function()
		select({ [EMP] = { 1 } })
		assert.are.same({ 0.72, 0.84, 1 }, (drawPath()))
		select({ [JUNO] = { 1 } })
		assert.are.same({ 0.55, 1, 0.4 }, (drawPath()))
	end)

	it("draws no path once the command ends", function()
		select({ [ROCKET] = { 1 } })
		drawPath()
		activeCommand = 0
		assert.is_nil((drawPath()))
	end)

	it("traces the cursor once a frame", function()
		select({ [LIGHTNING] = { 1 } })
		draw()
		assert.are.equal(1, traces)
	end)

	it("rings the blast area on the minimap, only while aiming", function()
		callins = {}
		select({ [CANNON] = { 1, 2 } })
		widget:Update(1)
		assert.same({ "+DrawInMiniMap" }, callins)
		draw()
		moves, scales = {}, {}
		widget:DrawInMiniMap(1024, 1024)
		assert.same({ { 125, 899, 0 } }, moves)
		assert.same({ { 15, 15, 1 } }, scales)
		local _, _, radius = env.WG.attackAoe.GetAimRing()
		assert.are.equal(60, radius)

		activeCommand = 0
		widget:Update(1)
		assert.same({ "+DrawInMiniMap", "-DrawInMiniMap" }, callins)
		assert.is_nil(env.WG.attackAoe.GetAimRing())
	end)

	it("aims where a PIP points, and at the enemy its click would attack", function()
		local enemy
		env.WG.pip0 = {
			ScreenToWorld = function()
				return 300, 400
			end,
			ResolveDefaultCommand = function()
				return CMD_ATTACK, enemy
			end,
		}
		select({ [CANNON] = { 1 } })
		draw()
		assert.are.equal(0, traces)
		local x, z = env.WG.attackAoe.GetAimRing()
		assert.same({ 300, 400 }, { x, z })

		enemy, positions = 9, { [9] = { 320, 0, 410 } }
		draw()
		x, z = env.WG.attackAoe.GetAimRing()
		assert.same({ 320, 410 }, { x, z })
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

	it("pulses only the active ground attack and skips unit and area attacks", function()
		activeCommand = 0
		queues[1] = {
			{ CMD_ATTACK, 0, 1, 1200, 0, 3107, 0 },
			{ CMD_ATTACK, 0, 2, 1400, 0, 3107 },
			{ CMD_ATTACK, 0, 3, 1600, 0, 3107, 100 },
			{ CMD_ATTACK, 0, 4, 999 },
		}
		queues[2] = queues[1]
		select({ [CANNON] = { 1, 2 } })
		assert.are.equal(2, #draw())
		local active, queued = blastAt(1), blastAt(2)
		assert.are.same({ 1200, 1400 }, { active.x, queued.x })
		widget:Update(0.25)
		widget:Update(0)
		draw()
		assert.are_not.equal(active.phase, blastAt(1).phase)
		assert.are.equal(queued.phase, blastAt(2).phase)

		table.remove(queues[1], 1)
		widget:Update(0.25)
		widget:Update(0)
		assert.are.equal(1, #draw())
		assert.are.equal(1400, blastAt(1).x)
		assert.is_true(blastAt(1).phase < 1)
		guiHidden = true
		assert.are.equal(0, #draw())
	end)

	it("keeps adjacent ground positions distinct alongside the cursor preview", function()
		queues[1] = { { CMD_ATTACK, 0, 1, 3200, 0, 500 }, { CMD_ATTACK, 0, 2, 3200, 0, 501 } }
		select({ [CANNON] = { 1 } })
		assert.are.equal(3, #draw())
		assert.are.same({ 500, 501 }, { blastAt(2).z, blastAt(3).z })

		target = nil
		assert.are.equal(2, #draw())
		assert.is_nil(env.WG.attackAoe.GetAimRing())
	end)

	it("shares a marker for precise weapons, manual fire and Juno", function()
		activeCommand = 0
		queues[1] = { { CMD_ATTACK, 0, 1, 400, 0, 500 } }
		queues[2] = { { CMD_MANUALFIRE, 0, 1, 400, 0, 500 }, { CMD_MANUALFIRE, 0, 2, 600, 0, 500 } }
		queues[3] = queues[1]
		select({ [PRECISE] = { 1 }, [COMMANDER] = { 2 }, [JUNO] = { 3 } })
		assert.are.equal(2, #draw())
		for _, blast in ipairs(blasts) do
			assert.are.equal(20, blast[1])
			assert.are.equal(blast.x == 400 and 1 or 0.5, blast.strength)
		end
	end)

	it("draws a sector only for the active order and a single impact outline for the next", function()
		activeCommand = 0
		queues[1] = { { CMD_ATTACK, 0, 1, 400, 0, 500 }, { CMD_ATTACK, 0, 2, 600, 0, 500 } }
		select({ [SECTOR] = { 1 } })
		assert.are.equal(1, #draw())
		assert.is_true(vertices > 0)
		local queued = blastAt(1)
		assert.are.same({ 600, 60, 6 }, { queued.x, queued[1], queued[3] })
	end)

	it("limits the queue scan per update and draws at most 64 outlines for dense orders", function()
		activeCommand = 0
		local units = {}
		for unitID = 1, 150 do
			units[unitID] = unitID
			queues[unitID] = { { CMD_ATTACK, 0, 1, 1000 + unitID, 0, 500 } }
		end
		select({ [CANNON] = units })
		assert.are.equal(128, commandReads)
		widget:Update(0.01)
		assert.are.equal(150, commandReads)
		assert.are.equal(64, #draw())
		for _, blast in ipairs(blasts) do
			assert.are.equal(6, blast[3])
		end
	end)

	local function setTargetGadget()
		local function team()
			return 0
		end
		local rules = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return false
				end,
			},
			gl = {},
			GL = {},
			Script = {
				LuaUI = setmetatable(globals, {
					__call = function(_, name)
						return globals[name] ~= nil
					end,
				}),
			},
			Spring = {
				GetLocalAllyTeamID = team,
				GetLocalTeamID = team,
				GetUnitAllyTeam = function(unitID)
					return unitID == 2 and 1 or 0
				end,
				GetSpectatingState = function()
					return false, false
				end,
			},
		})
		SpecEnv.include(rules, "luarules/gadgets/unit_target_on_the_move.lua")
		local function refresh()
			widget:Update(0.25)
			rules.gadget:Update()
			widget:Update(0)
			return draw()
		end
		return rules, refresh
	end

	it("keeps the active Set Target beyond the queued position limit", function()
		activeCommand = 0
		local rules, refresh = setTargetGadget()
		local entries = {}
		for i = 1, 16 do
			entries[2 * i - 1] = true
			entries[2 * i] = { 100 * i, 0, 500 }
		end
		rules.handleTargetListEvent(nil, 1, 1, entries)
		rules.handleTargetIndexEvent(nil, 1, 16, true)
		select({ [CANNON] = { 1 } })
		assert.are.equal(13, #refresh())
		assert.are.equal(1600, blastAt(1).x)
		assert.are.equal(1200, blastAt(13).x)
		rules.handleTargetListEvent(nil, 1, 0)
		assert.are.equal(0, #refresh())
	end)

	it("reads only selected allied ground targets across Set Target replacements, drops and clears", function()
		activeCommand = 0
		local rules, refresh = setTargetGadget()
		local a, b = { 400, 0, 500 }, { 600, 0, 500 }
		rules.handleTargetListEvent(nil, 2, 1, { true, a })
		rules.handleTargetListEvent(nil, 3, 1, { true, b })
		select({ [CANNON] = { 1, 2 } })
		assert.are.equal(0, #refresh())
		select({ [CANNON] = { 3 } })
		assert.are.equal(1, #refresh())
		assert.are.equal(600, blastAt(1).x)
		select({ [CANNON] = { 1 } })
		rules.handleTargetListEvent(nil, 1, 1, { true, 99, true, a, false, b, true, b })
		rules.handleTargetIndexEvent(nil, 1, 4, true)
		assert.are.equal(2, #refresh())
		for _, blast in ipairs(blasts) do
			assert.are.equal(blast.x == 600, blast.phase < 1)
		end
		rules.handleTargetListEvent(nil, 1, 2, { true, b })
		assert.are.equal(1, #refresh())
		assert.are.equal(600, blastAt(1).x)
		rules.handleTargetDropEvent(nil, 1, 2)
		assert.are.equal(0, #refresh())
		rules.handleTargetListEvent(nil, 1, 1, { true, a })
		assert.are.equal(1, #refresh())
		rules.handleTargetListEvent(nil, 1, 0)
		assert.are.equal(0, #refresh())
	end)
end)

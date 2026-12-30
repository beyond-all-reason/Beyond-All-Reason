local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_defenserange_gl4.lua"
local GUARD, PLATFORM, PLATFORM_SCAV = 1, 2, 3
local FIRST_RAPTOR = 4

-- the raptor turrets as their unit files describe them
local raptorTurrets = {}
for _, path in ipairs(VFS.DirList("units/other/raptors/Structures/", "raptor_turret_*.lua")) do
	for name, def in pairs(VFS.Include(path)) do
		local _, weapon = next(def.weapondefs or {})
		if weapon and name ~= "raptor_turret_burrow_t2_v1" then -- (no spawner uses that one)
			local class = "cannon"
			if weapon.interceptor then
				class = "nuke"
			elseif def.weapons[1].onlytargetcategory == "VTOL" then
				class = "air"
			end
			raptorTurrets[#raptorTurrets + 1] = { name = name, class = class, weapon = weapon }
		end
	end
end

describe("luaui.Widgets.gui_defenserange_gl4", function()
	---@type any, any, any, any, any, any, any, any
	local env, widget, vbos, drawn, gameFrame, activeCommand, buildFacing, cursor

	local function defs(names)
		local byID, byName = {}, {}
		for id, name in pairs(names) do
			byID[id] = { id = id, name = name, weapons = { { weaponDef = 1 } } }
			byName[name] = byID[id]
		end
		return byID, byName
	end

	-- the x, turret height, z of the only ring of a class
	local function onlyRing(class)
		local _, ring = next(vbos[class].rings)
		return ring and { ring[1], ring[2], ring[3] }
	end

	-- the classes a frame draws rings of
	local function drawnClasses()
		drawn = {}
		widget:DrawWorld()
		return drawn
	end

	before_each(function()
		vbos, drawn, gameFrame, activeCommand, buildFacing = {}, {}, 0, nil, 2
		cursor = { 100, 5, 200 }

		local unitDefs, unitDefNames = defs({
			[GUARD] = "armguard",
			[PLATFORM] = "armgplat",
			[PLATFORM_SCAV] = "armgplat_scav",
		})
		local weaponDefs = { [1] = { type = "Cannon", range = 520, projectilespeed = 10 } }
		for i, turret in ipairs(raptorTurrets) do
			local id = FIRST_RAPTOR + i - 1
			unitDefs[id] = { id = id, name = turret.name, weapons = { { weaponDef = id } } }
			unitDefNames[turret.name] = unitDefs[id]
			weaponDefs[id] =
				{ range = turret.weapon.range, coverageRange = turret.weapon.coverage or 0, projectilespeed = 10 }
		end
		local shader = {
			Activate = function() end,
			Deactivate = function() end,
			SetUniform = function() end,
		}
		local noop = function() end
		env = SpecEnv.new({
			Game = { gravity = 120, mapSizeX = 8192, mapSizeZ = 8192 },
			UnitDefs = unitDefs,
			UnitDefNames = unitDefNames,
			FeatureDefNames = {},
			WeaponDefs = weaponDefs,
			GL = {},
			WG = { unittrackerapi = { visibleUnits = {} } },
			math = {
				clamp = function(value, low, high)
					return math.max(low, math.min(high, value))
				end,
			},
			Spring = {
				Echo = noop,
				GetSpectatingState = function()
					return false, false
				end,
				GetLocalAllyTeamID = function()
					return 0
				end,
				GetAllyTeamList = function()
					return { 0, 1, 2 }
				end,
				GetUnitAllyTeam = function(unitID)
					return unitID >= 100 and 1 or 0
				end,
				GetUnitTeam = function() end,
				GetUnitDefID = function() end,
				GetUnitIsDead = function() end,
				GetUnitPosition = function()
					return 50, 0, 60, 50, 10, 60
				end,
				GetUnitWeaponVectors = function()
					return 50, 30, 60
				end,
				GetUnitDefDimensions = function()
					return { midy = 12 }
				end,
				GetPositionLosState = function()
					return true, false, false
				end,
				GetActiveCommand = function()
					return 1, activeCommand
				end,
				GetGameFrame = function()
					return gameFrame
				end,
				GetBuildFacing = function()
					return buildFacing
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetMouseState = function()
					return 1, 2
				end,
				TraceScreenRay = function(_, _, onlyCoords, useMiniMap)
					assert.is_true(onlyCoords and useMiniMap)
					return "ground", cursor
				end,
				Pos2BuildPos = function(_, x, y, z, facing)
					return x + facing, y, z
				end,
				GetCameraPosition = function()
					return 0, 1000, 0
				end,
				IsGUIHidden = function()
					return false
				end,
			},
			widget = {},
			widgetHandler = { AddAction = noop, RemoveWidget = noop },
			gl = setmetatable({
				LuaShader = {
					CheckShaderUpdates = function(cache)
						return cache.shaderName == "Defense Range GL4" and shader or nil
					end,
				},
				InstanceVBOTable = {
					makeCircleVBO = noop,
					makeVAOandAttach = noop,
					fillVAOSlots = function()
						return {}
					end,
					makeInstanceVBOTable = function(_, _, name)
						local class = name:gsub("_defenserange_gl4", "")
						local vbo = setmetatable({ rings = {} }, {
							__index = function(self, key)
								if key == "usedElements" then
									local count = 0
									for _ in pairs(self.rings) do
										count = count + 1
									end
									return count
								elseif key == "instanceIDtoIndex" then
									return self.rings
								elseif key == "VAO" then
									return nil
								end
							end,
							__newindex = function(self, key, value)
								if key == "VAO" then
									value.DrawArrays = function()
										drawn[class] = true
									end
								end
								rawset(self, key, value)
							end,
						})
						vbos[class] = vbo
						return vbo
					end,
					clearInstanceTable = function(vbo)
						vbo.rings = {}
					end,
					uploadAllElements = noop,
					pushElementInstance = function(vbo, data, instanceID)
						vbo.rings[instanceID] = { data[1], data[2], data[3], data[4] }
					end,
					popElementInstance = function(vbo, instanceID)
						vbo.rings[instanceID] = nil
					end,
				},
			}, {
				__index = function()
					return noop
				end,
			}),
			includes = {
				["luaui/Include/range_coverage_mask_gl4.lua"] = {},
			},
		})
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("remembers scouted defenses in the fog when an option changes", function()
		widget:VisibleUnitAdded(100, GUARD, 1)
		widget:VisibleUnitRemoved(100)
		env.WG.defrange.setEnemyGround(false)
		assert.is_nil(drawnClasses().enemycannon)
		env.WG.defrange.setEnemyGround(true)
		assert.is_true(drawnClasses().enemycannon)
	end)

	it("can show defenses seen while their class was switched off", function()
		env.WG.defrange.setEnemyGround(false)
		widget:VisibleUnitAdded(100, GUARD, 1)
		assert.is_nil(drawnClasses().enemycannon)
		env.WG.defrange.setEnemyGround(true)
		assert.is_true(drawnClasses().enemycannon)
	end)

	it("shows only the ally rings of a switched off class while placing one", function()
		env.WG.defrange.setEnemyGround(false)
		widget:VisibleUnitAdded(100, GUARD, 1)
		activeCommand = -GUARD
		widget:Update(0)
		assert.same({ allycannon = true }, drawnClasses())
		activeCommand = nil
		gameFrame = 1
		widget:Update(0)
		assert.same({}, drawnClasses())
	end)

	it("previews the unit picked before the game starts, and not after", function()
		env.WG["pregame-build"] = {
			getPreGameDefID = function()
				return GUARD
			end,
		}
		widget:Update(0)
		assert.same({ 102, 12, 200 }, onlyRing("allycannon"))
		gameFrame = 1
		widget:Update(0)
		assert.is_nil(onlyRing("allycannon"))
	end)

	it("places the ring under the cursor of a PIP, and nowhere off the map", function()
		activeCommand = -GUARD
		env.WG.pip1 = {
			ScreenToWorld = function()
				return 1000, 2000
			end,
		}
		widget:Update(0)
		assert.same({ 1002, 12, 2000 }, onlyRing("allycannon"))
		env.WG.pip1 = nil
		cursor = { -10, 0, 50 }
		widget:Update(0)
		assert.is_nil(onlyRing("allycannon"))
	end)

	it("knows the gun platforms and their scavenger variants", function()
		widget:VisibleUnitAdded(100, PLATFORM, 1)
		widget:VisibleUnitAdded(101, PLATFORM_SCAV, 1)
		assert.equal(2, vbos.enemycannon.usedElements)
	end)

	it("knows every raptor turret by what it shoots at, but not the ones that reach the whole map", function()
		local expected, found = {}, {}
		for i, turret in ipairs(raptorTurrets) do
			local reach = turret.class == "nuke" and turret.weapon.coverage or turret.weapon.range
			expected[turret.name] = reach < 10000 and turret.class .. " " .. reach or "none"
			found[turret.name] = "none"
			widget:VisibleUnitAdded(100 + i, FIRST_RAPTOR + i - 1, 1)
			for class, vbo in pairs(vbos) do
				local ring = vbo.rings[1000000 + 100 + i]
				if ring then
					found[turret.name] = class:gsub("^enemy", "") .. " " .. ring[4]
				end
			end
		end
		assert.same(expected, found)
		assert.equal("nuke 1500", found.raptor_turret_antinuke_t2_v1)
		assert.equal("cannon 750", found.raptor_turret_acid_t2_v1)
		assert.equal("none", found.raptor_turret_basic_t4_v1)
	end)
end)

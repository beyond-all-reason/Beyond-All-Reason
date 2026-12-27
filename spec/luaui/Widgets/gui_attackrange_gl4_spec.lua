local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_attackrange_gl4.lua"
local TURRET, SWITCHABLE, SWITCHABLE_MOBILE = 1, 2, 3
local CMD_ONOFF = 85

local function unitDef(name, fields)
	local def = {
		name = name,
		buildOptions = {},
		weapons = { { weaponDef = 1, maxAngleDif = -1 } },
		maxWeaponRange = 500,
		moveDef = {},
		customParams = {},
	}
	for key, value in pairs(fields or {}) do
		def[key] = value
	end
	return def
end

describe("luaui.Widgets.gui_attackrange_gl4", function()
	---@type any, any, any, any, any, any, any, any, any
	local env, widget, vbos, selection, inactive, beingBuilt, hovered, allyTeamID, teamID

	-- the unitIDs that have rings in the instance tables
	local function ringedUnits()
		local units = {}
		for _, vbo in pairs(vbos) do
			for _, unitID in pairs(vbo.units) do
				units[unitID] = (units[unitID] or 0) + 1
			end
		end
		return units
	end

	local function select(...)
		selection = { ... }
		widget:SelectionChanged(selection)
	end

	local function update(times)
		for _ = 1, times or 1 do
			widget:Update(0.01)
		end
	end

	before_each(function()
		vbos, selection, inactive, beingBuilt = {}, {}, {}, {}
		hovered, allyTeamID, teamID = nil, 0, 0

		local shader = {}
		env = SpecEnv.new({
			Game = { armorTypes = { vtol = 1, default = 0 }, gravity = 120, mapSizeX = 8192, mapSizeZ = 8192 },
			UnitDefs = {
				[TURRET] = unitDef("turret"),
				[SWITCHABLE] = unitDef("switchable", { onOffable = true, activateWhenBuilt = true, isImmobile = true }),
				[SWITCHABLE_MOBILE] = unitDef("switchable_mobile", { onOffable = true, activateWhenBuilt = true }),
			},
			WeaponDefs = {
				[1] = { type = "BeamLaser", range = 500, damages = { [0] = 10 }, customParams = {}, name = "laser" },
			},
			CMD = { ONOFF = CMD_ONOFF },
			GL = {},
			WG = {},
			Spring = {
				GetLocalTeamID = function()
					return teamID
				end,
				GetLocalAllyTeamID = function()
					return allyTeamID
				end,
				GetUnitRulesParam = function() end,
				GetUnitDefID = function(unitID)
					return unitID >= 2000 and SWITCHABLE_MOBILE or unitID >= 1000 and SWITCHABLE or TURRET
				end,
				GetUnitPosition = function()
					return 0, 0, 0, 0, 10, 0
				end,
				GetUnitWeaponVectors = function()
					return 0, 20, 0
				end,
				GetUnitAllyTeam = function()
					return 0
				end,
				GetUnitIsActive = function(unitID)
					return not inactive[unitID]
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return beingBuilt[unitID] == true
				end,
				GetTeamUnits = function()
					return {}
				end,
				GetSelectedUnits = function()
					return selection
				end,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetActiveCommand = function() end,
				GetMouseState = function()
					return 0, 0, false, false, false, false, false
				end,
				TraceScreenRay = function()
					if hovered then
						return "unit", hovered
					end
				end,
				Echo = function() end,
			},
			widget = {},
			widgetHandler = {
				AddAction = function() end,
				RegisterUnitCommand = function() end,
				ModalAllows = function()
					return true
				end,
			},
			gl = {
				LuaShader = {
					CheckShaderUpdates = function()
						return shader
					end,
				},
				InstanceVBOTable = {
					makeCircleVBO = function() end,
					makeVAOandAttach = function() end,
					MakeTexRectVAO = function() end,
					fillVAOSlots = function() end,
					makeInstanceVBOTable = function(_, _, name)
						vbos[name] = { units = {}, usedElements = 0 }
						return vbos[name]
					end,
					pushElementInstance = function(vbo, _, instanceID, _, _, unitID)
						vbo.units[instanceID] = unitID
					end,
					popElementInstance = function(vbo, instanceID)
						vbo.units[instanceID] = nil
					end,
				},
			},
			includes = {
				["luaui/Include/minimap_utils.lua"] = { ROTATION = {} },
				["luaui/Include/range_coverage_mask_gl4.lua"] = {
					Acquire = function() end,
					Release = function() end,
				},
			},
		})
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
		widget:Initialize()
	end)

	it("follows the selection while no sim frames pass", function()
		for frame = 0, 2 do
			widget:GameFrame(frame)
			select(10 + frame)
			update()
			assert.same({ [10 + frame] = 1 }, ringedUnits())
		end
	end)

	it("polls the hovered unit while no sim frames pass", function()
		widget:GameFrame(2)
		hovered = 5
		update(3)
		assert.same({ [5] = 1 }, ringedUnits())
	end)

	it("gives rings to what is left of a selection that was too large", function()
		local many = {}
		for unitID = 1, 400 do
			many[unitID] = unitID
		end
		select(unpack(many))
		update()
		assert.same({}, ringedUnits())
		select(3, 4)
		update()
		assert.same({ [3] = 1, [4] = 1 }, ringedUnits())
	end)

	it("keeps the rings of a selected unit that finishes", function()
		beingBuilt[1000], inactive[1000] = true, true
		select(1000)
		update()
		assert.same({ [1000] = 1 }, ringedUnits())
		beingBuilt[1000], inactive[1000] = nil, nil
		widget:VisibleUnitRemoved(1000, SWITCHABLE, 0, "UnitFinished")
		widget:VisibleUnitAdded(1000, SWITCHABLE, 0, "UnitFinished")
		update()
		assert.same({ [1000] = 1 }, ringedUnits())
	end)

	it("restores the rings of a selected unit that changes team, and drops those of a dead one", function()
		select(7, 8)
		update()
		widget:VisibleUnitRemoved(7, TURRET, 0, "UnitGiven")
		widget:VisibleUnitAdded(7, TURRET, 1, "UnitGiven")
		widget:VisibleUnitRemoved(8, TURRET, 0, "UnitDestroyed")
		selection = { 7 }
		update()
		assert.same({ [7] = 1 }, ringedUnits())
	end)

	it("removes the hover ring when cursor range is switched off or the unit dies", function()
		hovered = 5
		update(3)
		env.WG.attackrange.setCursorUnitRange(false)
		assert.same({}, ringedUnits())
		env.WG.attackrange.setCursorUnitRange(true)
		update(3)
		assert.same({ [5] = 1 }, ringedUnits())
		widget:VisibleUnitRemoved(5, TURRET, 0, "UnitDestroyed")
		assert.same({}, ringedUnits())
	end)

	it("removes the hover ring when shift is released", function()
		env.WG.attackrange.setShiftOnly(true)
		widget:KeyPress(304)
		hovered = 5
		update(6)
		assert.same({ [5] = 1 }, ringedUnits())
		widget:KeyRelease(304)
		update(3)
		assert.same({}, ringedUnits())
	end)

	it("keeps the rings of the selection when an option changes", function()
		select(7)
		update()
		env.WG.attackrange.setCursorUnitRange(false)
		env.WG.attackrange.setShiftOnly(true)
		env.WG.attackrange.setShiftOnly(false)
		assert.same({ [7] = 1 }, ringedUnits())
	end)

	it("reads the on/off state of a unit it saw no command for", function()
		inactive[1000] = true
		select(1000)
		update()
		assert.same({}, ringedUnits())
	end)

	it("hides the rings of a hovered unit that is switched off, unless it is an enemy", function()
		inactive[1000] = true
		hovered = 1000
		update(3)
		assert.same({}, ringedUnits())
		allyTeamID = 1
		widget:PlayerChanged(0)
		update(3)
		assert.same({ [1000] = 1 }, ringedUnits())
	end)

	it("keeps the rings of a mobile unit that is switched off", function()
		inactive[2000] = true
		select(2000)
		update()
		assert.same({ [2000] = 1 }, ringedUnits())
		widget:UnitCommand(2000, SWITCHABLE_MOBILE, 0, CMD_ONOFF, { 0 })
		assert.same({ [2000] = 1 }, ringedUnits())
	end)

	it("follows on/off commands of the watched team, for selected units only", function()
		teamID = 3
		widget:PlayerChanged(0)
		select(1000)
		update()
		widget:UnitCommand(1000, SWITCHABLE, 3, CMD_ONOFF, { 0 })
		assert.same({}, ringedUnits())
		widget:UnitCommand(1000, SWITCHABLE, 3, CMD_ONOFF, { 1 })
		widget:UnitCommand(1001, SWITCHABLE, 3, CMD_ONOFF, { 1 })
		assert.same({ [1000] = 1 }, ringedUnits())
	end)

	it("moves the rings to the other side when the watched ally team changes", function()
		select(7)
		update()
		assert.is_not_nil(next(vbos.allyground_attackrange_gl4.units))
		allyTeamID = 1
		widget:PlayerChanged(0)
		update()
		assert.is_nil(next(vbos.allyground_attackrange_gl4.units))
		assert.is_not_nil(next(vbos.enemyground_attackrange_gl4.units))
	end)
end)

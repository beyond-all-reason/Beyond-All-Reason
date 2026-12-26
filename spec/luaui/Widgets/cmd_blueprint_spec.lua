local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local BUILDER_ID, BUILDING_ID = 1, 2
local TARGET_ID = 5

describe("Blueprint", function()
	---@type any, any, any
	local widget, env, placed
	local activeCommand, mouse, target, modKeys

	before_each(function()
		placed = {}
		activeCommand, mouse, target, modKeys = nil, { 100, 200 }, nil, {}
		widget = {}
		local modes = { SINGLE = "SINGLE", LINE = "LINE", AROUND = "AROUND" }
		local blueprint = { name = "", spacing = 0, facing = 0, units = { { unitDefID = BUILDING_ID } } }
		env = SpecEnv.new({
			widget = widget,
			widgetHandler = { actionHandler = { AddAction = function() end } },
			GameCMD = { BLUEPRINT_PLACE = 1, BLUEPRINT_CREATE = 2 },
			CMDTYPE = {},
			Json = {
				decode = function()
					return { savedBlueprints = { {} } }
				end,
			},
			VFS = {
				FileExists = function(path)
					return path:find("%.json$") ~= nil or VFS.FileExists(path)
				end,
				LoadFile = function()
					return "{}"
				end,
			},
			includes = {
				["luaui/configs/keyboard_layouts.lua"] = {},
				["luaui/Include/action_hotkeys.lua"] = {},
			},
			UnitDefs = {
				[BUILDER_ID] = { name = "armck", buildOptions = { BUILDING_ID }, customParams = {} },
				[BUILDING_ID] = { name = "armsolar", isBuilding = true, customParams = {} },
			},
			Spring = {
				Echo = function() end,
				PlaySoundFile = function() end,
				GetConfigString = function() end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetSelectionBox = function() end,
				GetSelectedUnits = function()
					return { 10 }
				end,
				GetUnitDefID = function()
					return BUILDER_ID
				end,
				GetActiveCommand = function()
					return 0, activeCommand
				end,
				GetMouseState = function()
					return mouse[1], mouse[2], false
				end,
				GetModKeyState = function()
					return modKeys.alt or false, modKeys.ctrl or false, false, modKeys.shift or false
				end,
				TraceScreenRay = function(x, y, onlyCoords)
					if not onlyCoords and target then
						return "unit", target
					end
					if x then
						return "ground", { x, 50, y }
					end
				end,
			},
			WG = {
				api_blueprint = {
					BUILD_MODES = modes,
					setActiveBlueprint = function() end,
					setActiveBuilders = function() end,
					setBlueprintPositions = function() end,
					createBlueprintFromSerialized = function()
						return blueprint
					end,
					getBlueprintDimensions = function()
						return 32, 32
					end,
					getBuildingDimensions = function()
						return 32, 32
					end,
					snapBlueprint = function(_, pos)
						return pos
					end,
					calculateBuildPositions = function(_, mode, first)
						if mode == modes.AROUND then
							return { { "around", first } }
						end
						return first and { { first[1], 0, first[3] } } or {}
					end,
					placeBlueprint = function(_, buildPositions)
						placed[#placed + 1] = buildPositions
					end,
				},
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_blueprint.lua")
		widget:Initialize()
	end)

	local function place(shift)
		return widget:CommandNotify(1, {}, { shift = shift })
	end

	it("places at the mouse when the order comes before the first Update", function()
		activeCommand = 1
		assert.is_true(place(false))
		assert.are.same({ { { 100, 0, 200 } } }, placed)
	end)

	it("places around the unit under the mouse when the order comes before the first Update", function()
		target, modKeys = TARGET_ID, { shift = true, ctrl = true }
		assert.is_true(place(true))
		assert.are.same({ { { "around", TARGET_ID } } }, placed)
	end)

	it("places nothing before the first Update with the mouse off the map", function()
		mouse = {}
		assert.is_true(place(false))
		assert.are.same({ {} }, placed)
	end)

	it("does not keep the positions of an order that came before Update for the next one", function()
		place(true)
		mouse = { 300, 400 }
		place(true)
		assert.are.same({ { { 100, 0, 200 } }, { { 300, 0, 400 } } }, placed)
	end)

	it("places at the positions Update shows once it has run", function()
		activeCommand = 1
		widget:Update(1)
		mouse = { 300, 400 }
		place(true)
		assert.are.same({ { { 100, 0, 200 } } }, placed)
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local buildFunctions = VFS.Include("common/springUtilities/buildFunctions.lua")

local SQUARE_SIZE = 8
local TARGET_ID = 5

describe("Blueprint API", function()
	local api ---@type table<string, any>
	local ordered ---@type table[]
	local unitDefs = {
		{ name = "armwall", xsize = 4, zsize = 2 },
		{ name = "corwall", xsize = 4, zsize = 2 },
		{ name = "armblock", xsize = 4, zsize = 4 },
	}
	-- the parts of the substitution logic a load needs: legwall is of a faction that is not in the game
	local logic = {
		getAvailableEquivalentDefID = function(name)
			return name == "legwall" and 2 or nil
		end,
	}

	before_each(function()
		ordered = {}
		local widget = {}
		local unitDefNames = {}
		for id, def in ipairs(unitDefs) do
			unitDefNames[def.name] = { id = id }
		end
		local nextID = 0
		local env = SpecEnv.new({
			widget = widget,
			BAR = {
				Utilities = {
					IsDevMode = function()
						return false
					end,
					GetFootprintSize = buildFunctions.GetFootprintSize,
				},
			},
			Game = { squareSize = SQUARE_SIZE, footprintScale = 2 },
			Platform = { isHeadless = true },
			gl = { InstanceVBOTable = {} },
			UnitDefs = unitDefs,
			UnitDefNames = unitDefNames,
			includes = { ["luaui/Include/blueprint_substitution/logic.lua"] = logic },
			Spring = {
				GetGroundHeight = function()
					return 0
				end,
				GetUnitDefID = function()
					return 3
				end,
				GetUnitBuildFacing = function()
					return 0
				end,
				GetUnitPosition = function()
					return 1000, 0, 1000
				end,
				Pos2BuildPos = function(unitDefID, x, y, z)
					assert(type(unitDefID) == "number", "the engine wants a number")
					return x, y, z
				end,
			},
			WG = {
				cmd_blueprint = {
					nextBlueprintUnitID = function()
						nextID = nextID + 1
						return nextID
					end,
				},
				api_build_orders = {
					groupBuilders = function(builders)
						return builders
					end,
					distributeBuildOrders = function(_, buildings)
						ordered = buildings
					end,
				},
			},
		})
		SpecEnv.include(env, "luaui/Widgets/api_blueprint.lua")
		widget:Initialize()
		api = env.WG.api_blueprint
	end)

	local function load(...)
		local units = {}
		for i, name in ipairs({ ... }) do
			units[i] = { unitName = name, position = { (i - 1) * 32, 0, 0 }, facing = 0 }
		end
		return api.createBlueprintFromSerialized({ name = "", spacing = 0, facing = 0, units = units })
	end

	it("loads a unit of a missing faction as one that is in the game, and keeps the saved name", function()
		local unit = load("legwall").units[1]
		assert.are.equal(2, unit.unitDefID)
		assert.are.equal("legwall", unit.originalName)
	end)

	it("places a blueprint without the units that are not in the game", function()
		api.placeBlueprint(load("armwall", "unknown", "corwall"), { { 100, 0, 100 } }, { 1 }, false, {})
		local placed = {}
		for i, building in ipairs(ordered) do
			placed[i] = building.unitDefID
		end
		assert.are.same({ 1, 2 }, placed)
	end)

	for _, facing in ipairs({ 1, 3 }) do
		it("builds around a unit without overlaps at blueprint facing " .. facing, function()
			local blueprint = load("armwall")
			blueprint.facing = facing
			local positions = api.calculateBuildPositions(blueprint, api.BUILD_MODES.AROUND, TARGET_ID)
			api.placeBlueprint(blueprint, positions, { 1 }, false, {})

			local rects = { { x = 1000, z = 1000, width = 32, depth = 32 } }
			for _, building in ipairs(ordered) do
				local width, depth = api.getBuildingDimensions(building.unitDefID, building.facing)
				rects[#rects + 1] = { x = building.position[1], z = building.position[3], width = width, depth = depth }
			end
			assert.is_true(#rects > 4)
			for i, a in ipairs(rects) do
				for j = i + 1, #rects do
					local b = rects[j]
					local overlaps = math.abs(a.x - b.x) < (a.width + b.width) / 2 - 0.01
						and math.abs(a.z - b.z) < (a.depth + b.depth) / 2 - 0.01
					assert.is_false(overlaps, i .. " and " .. j)
				end
				-- every copy touches the unit
				if i > 1 then
					local gapX = math.abs(a.x - 1000) - (a.width + 32) / 2
					local gapZ = math.abs(a.z - 1000) - (a.depth + 32) / 2
					assert.is_true(math.abs(math.max(gapX, gapZ)) < 0.01, "gap at " .. i)
				end
			end
		end)
	end
end)

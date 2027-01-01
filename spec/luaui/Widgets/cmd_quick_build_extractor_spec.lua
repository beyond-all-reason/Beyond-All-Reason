local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Quick Mex right mouse gestures", function()
	---@type table<string, any>
	local quick
	---@type table<string, any>
	local env
	---@type table<string, any>
	local area
	---@type table[]
	local orders
	local queue = {} ---@type number[][]
	local removed = {} ---@type table[]
	---@type table<integer, boolean>
	local cloaked
	local builderZ
	local areaDraws
	local cursorOverrides = {}
	---@type table<integer, boolean>
	local blockedMexes = {}
	local hoveredDef = 0
	---@type table<table, { x: number, y: number, z: number }[]>
	local optionsBySpot
	local x, shift = 102, false
	local occupied = false
	local overMinimap = false
	local activeCommand
	local mouseOwner = true
	local cameraShift = 0
	local geoSpot = { x = 300, y = 0, z = 300 }
	local spots = {
		{ x = 100, y = 0, z = 100, worth = 1 },
		{ x = 150, y = 0, z = 100, worth = 1 },
		{ x = 250, y = 0, z = 100, worth = 1 },
	}

	before_each(function()
		area, optionsBySpot, queue, cloaked = {}, {}, {}, {}
		quick, orders, cursorOverrides = {}, {}, {}
		x, shift, hoveredDef, builderZ, occupied = 102, false, 0, 100, false
		removed = {}
		overMinimap, cameraShift = false, 0
		areaDraws = {}
		blockedMexes = {}
		activeCommand, mouseOwner = nil, true
		local constructors = {
			[11] = { building = { -7 } },
			[14] = { building = { -7, -8 } },
			[15] = { building = { -9 } },
			[16] = { building = { -8, -12 } },
		}
		local geoConstructors = { [11] = { building = { -11 } } }
		local function empty() end
		env = SpecEnv.new({
			UnitDefs = {
				[5] = { buildOptions = { 7 }, canCloak = true, customParams = {} },
				[6] = { buildOptions = {}, buildDistance = 0, customParams = {} },
				[7] = {
					buildOptions = {},
					xsize = 2,
					zsize = 2,
					buildeeBuildRadius = 0,
					customParams = { techlevel = "2" },
				},
				[8] = { buildOptions = {}, customParams = {} },
				[9] = { buildOptions = {}, xsize = 2, zsize = 2, customParams = { techlevel = "2" } },
				[10] = { buildOptions = {}, customParams = {} },
				[11] = { buildOptions = {}, customParams = { techlevel = "2" } },
				[12] = { buildOptions = {}, customParams = {} },
				[13] = { buildOptions = {}, customParams = { techlevel = "2" } },
			},
			Game = { squareSize = 8, extractorRadius = 80 },
			GameCMD = { AREA_MEX = 30100 },
			widget = area,
			includes = {
				["modules/graphics/area_command_preview.lua"] = {
					New = function()
						return {
							Delete = empty,
							DrawWorld = function(_, ...)
								areaDraws[#areaDraws + 1] = { ... }
							end,
						}
					end,
				},
			},
			CMD = { REMOVE = 2 },
			widgetHandler = {
				ModalAllows = function()
					return true
				end,
				IsMouseOwner = function()
					return mouseOwner
				end,
			},
			WG = {
				DrawUnitShapeGL4 = function()
					return 1
				end,
				StopDrawUnitShapeGL4 = empty,
				resource_spot_finder = {
					metalSpotsList = spots,
					allMetalSpots = spots,
					GetClosestMexSpot = function(mx, mz)
						return math.getClosestPosition(mx, mz, spots)
					end,
					IsMexPositionValid = function(spot, mx, mz)
						return spot.x == mx and spot.z == mz
					end,
					GetClosestGeoSpot = function()
						return geoSpot
					end,
				},
				resource_spot_builder = {
					GetMexConstructors = function()
						return constructors
					end,
					GetGeoConstructors = function()
						return geoConstructors
					end,
					GetMexBuildings = function()
						return { [7] = 1, [8] = 0.25, [9] = 0.75, [12] = 0.25 }
					end,
					GetGeoBuildings = function()
						return { [10] = 300, [11] = 1250, [13] = 750 }
					end,
					GetBestExtractorFromBuilders = function(units, builders)
						if builders == constructors then
							return units[1] == 16 and 8 or 7
						end
						return 11
					end,
					ExtractorCanBeUpgraded = function()
						return true
					end,
					ExtractorCanBeBuiltOnSpot = function()
						return true
					end,
					SpotHasExtractor = function()
						return occupied
					end,
					SpotHasExtractorQueued = function()
						return false
					end,
					GetExtractorBuildOptions = function(spot, mex)
						if blockedMexes[mex] then
							return nil
						end
						return optionsBySpot[spot] or { spot }, 1
					end,
					PreviewExtractorCommand = function(pos, mex)
						if not occupied and blockedMexes[mex] then
							return nil
						end
						return { mex, pos[1], 0, pos[3], 0, 1 }
					end,
					ApplyPreviewCmds = function(cmds, _, append)
						for _, cmd in ipairs(cmds) do
							orders[#orders + 1] = { cmd[1], cmd[2], cmd[4], append }
						end
					end,
				},
			},
			Spring = {
				GetBuildFacing = function()
					return 0
				end,
				GetConfigInt = function(_, default)
					return default
				end,
				GetUnitCommandCount = function()
					return #queue
				end,
				GetUnitCurrentCommand = function(_, i)
					return unpack(queue[i])
				end,
				GiveOrderToUnit = function(id, cmd, params)
					assert.equal(2, cmd)
					removed[#removed + 1] = { id, params[1] }
				end,
				GetSelectedUnits = function()
					return { 11 }
				end,
				GetUnitDefID = function(id)
					if id == 13 then
						return 5
					end
					return id == 11 and 6 or hoveredDef
				end,
				GetUnitStates = function(id)
					return false, false, false, false, cloaked[id] or false
				end,
				GetUnitPosition = function()
					return 90, 0, builderZ
				end,
				GetUnitCommands = function()
					local commands = {}
					for i, cmd in ipairs(queue) do
						commands[i] = { id = cmd[1], tag = cmd[3], params = { unpack(cmd, 4) } }
					end
					return commands
				end,
				GetModKeyState = function()
					return false, false, false, shift
				end,
				GetMouseState = function()
					return x, 100
				end,
				Pos2BuildPos = function(_, px, py, pz)
					return px, py, pz
				end,
				TraceScreenRay = function(mx, _, onlyCoords)
					if hoveredDef ~= 0 and not onlyCoords then
						return "unit", 12
					end
					return "ground", { mx + cameraShift, 0, 100 }
				end,
				TestBuildOrder = function(unitDefID)
					return blockedMexes[unitDefID] and 0 or 2
				end,
				SetMouseCursor = function(cursor)
					cursorOverrides[#cursorOverrides + 1] = cursor
				end,
				IsAboveMiniMap = function()
					return overMinimap
				end,
				GetActiveCommand = function()
					return 0, activeCommand
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_area_mex.lua")
		area:Initialize()
		area:SelectionChanged({ 11 })
		env.widget = quick
		SpecEnv.include(env, "luaui/Widgets/cmd_quick_build_extractor.lua")
		quick:Initialize()
		quick:SelectionChanged({ 11 })
	end)

	it("hides its hover ghost while a queued building is being dragged", function()
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		env.WG.WaypointDragger = {
			GetBuildPreview = function()
				return { 7, 100, 0, 100, 0 }
			end,
		}
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		env.WG.WaypointDragger = nil
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
	end)

	it("uses the animated cursor for a buildable T1 to T2 mex upgrade", function()
		hoveredDef = 8
		quick:Update(1)
		assert.same({ "upgmex" }, cursorOverrides)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
	end)

	it("places one mex on release and leaves the default cursor in place", function()
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		quick:Update(1)
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:Update(1)
		assert.same({}, cursorOverrides)
		assert.same({}, orders)
		shift = true
		x = x + 2
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 104, 100, true } }, orders)
	end)

	it("falls back to the best buildable mex from the selected builders", function()
		quick:SelectionChanged({ 11, 14, 15 })
		blockedMexes[7] = true

		assert.is_true(quick:MousePress(x, 100, 3))
		assert.same({}, orders)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 9, 102, 100, false } }, orders)
	end)

	it("can use a builder's second mex option and leaves the click alone if none fit", function()
		quick:SelectionChanged({ 11, 14 })
		blockedMexes[7] = true

		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 8, 102, 100, false } }, orders)

		blockedMexes[8] = true
		assert.is_false(quick:MousePress(x, 100, 3))
		assert.equal(1, #orders)
	end)

	it("leaves a right-click alone when the replacement cannot be placed on the existing mex", function()
		occupied = true
		hoveredDef = 8
		blockedMexes[7] = true

		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.same({}, cursorOverrides)
		assert.is_false(quick:MousePress(x, 100, 3))
		assert.is_false(quick:MouseRelease(x, 100, 3))
		assert.same({}, orders)
	end)

	it("leaves a T1 mex alone when the only replacement is an armed mex with the same yield", function()
		quick:SelectionChanged({ 16 })
		occupied, hoveredDef = true, 8
		env.WG.resource_spot_builder.ExtractorCanBeUpgraded = function(_, candidate)
			return candidate == 12
		end

		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))
		assert.is_false(quick:MouseRelease(x, 100, 3))
		assert.same({}, orders)
	end)

	it("leaves a T2 geo alone when the replacement only increases energy yield", function()
		occupied, hoveredDef = true, 13
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))
		assert.is_false(quick:MouseRelease(x, 100, 3))
		assert.same({}, orders)
	end)

	it("orders a T1 to T2 geo upgrade on right release", function()
		occupied, hoveredDef = true, 10
		assert.is_true(quick:MousePress(x, 100, 3))
		assert.same({}, orders)
		assert.is_true(quick:MouseRelease(x, 100, 3))
		assert.same({ { 11, 90, 100, false } }, orders)
	end)

	it("upgrades with the first eligible mex that fits the occupied position", function()
		quick:SelectionChanged({ 11, 14, 15 })
		occupied, hoveredDef = true, 8
		blockedMexes[7] = true
		env.WG.resource_spot_builder.ExtractorCanBeUpgraded = function(_, candidate)
			return candidate ~= 8
		end
		quick:Update(1)
		assert.same({ "upgmex" }, cursorOverrides)
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 9, 90, 100, false } }, orders)
		blockedMexes[9] = true
		assert.is_false(quick:MousePress(x, 100, 3))
	end)

	it("clears the upgrade preview as soon as another command is active", function()
		hoveredDef = 8
		quick:Update(1)
		activeCommand = 10 -- CMD.MOVE
		quick:Update(0)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.same({ "upgmex" }, cursorOverrides)
		assert.is_false(quick:MousePress(x, 100, 3))
	end)

	it("accepts a fresh press after losing mouse ownership during a drag", function()
		assert.is_true(quick:MousePress(x, 100, 3))
		mouseOwner, x = false, 205
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		x = 102
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 102, 100, false } }, orders)
	end)

	it("can place a snapped extractor after its shape renderer is unloaded", function()
		env.WG.resource_spot_builder.PreviewExtractorCommand = function(_, mex)
			return { mex, 100, 0, 100, 0, 1 }
		end
		quick:Update(1)
		env.WG.DrawUnitShapeGL4, env.WG.StopDrawUnitShapeGL4 = nil, nil
		x = 108
		quick:Update(1)
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 100, 100, false } }, orders)
		quick:Shutdown()
	end)

	it("starts only within the fixed distance from the spot center", function()
		x = 206
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())

		x = 205
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))
		assert.is_false(quick:MouseRelease(x, 100, 3))
		assert.same({}, orders)
	end)

	it("upgrades an extractor already on the spot only when hovering it", function()
		occupied = true
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))

		hoveredDef = 8
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 90, 100, false } }, orders)
	end)

	it("moves the placement beyond that distance while the button is held", function()
		assert.is_true(quick:MousePress(x, 100, 3))
		x = 53
		quick:MouseMove(x, 100, -49, 0, 3)
		assert.equal(53, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		assert.same({}, orders)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 53, 100, false } }, orders)
	end)

	it("cancels only the off-center mex on release after a manual drag", function()
		shift = true
		assert.is_true(quick:MousePress(250, 100, 3))
		quick:MouseRelease(320, 100, 3)
		assert.same({ { 7, 320, 100, true } }, orders)
		queue = {
			{ -7, 0, 41, 400, 0, 100, 0 },
			{ -7, 0, 42, 320, 0, 100, 0 },
			{ -7, 0, 43, 700, 0, 100, 0 },
		}
		orders, shift = {}, false
		assert.is_false(quick:MousePress(329, 100, 3))
		assert.is_true(quick:MousePress(321, 100, 3))
		assert.same({}, removed)
		quick:MouseRelease(321, 100, 3)
		assert.same({ { 11, 42 } }, removed)
		assert.same({}, orders)
	end)

	it("only removes a mex on Shift-right-click and leaves a drag available for placement", function()
		shift = true
		queue = { { -7, 0, 31, 100, 0, 100, 0 }, { -11, 0, 32, 100, 0, 100, 0 } }
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(125, 100, 3)
		assert.same({}, removed)
		assert.same({ { 7, 125, 100, true } }, orders)
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 11, 31 } }, removed)
		assert.equal(1, #orders)
	end)

	it("removes the matching tag per builder and leaves other builders alone", function()
		local constructors = env.WG.resource_spot_builder.GetMexConstructors()
		constructors[12], constructors[13] = constructors[11], constructors[11]
		quick:SelectionChanged({ 11, 12, 13 })
		local tags = {}
		env.Spring.GetUnitCommandCount = function()
			return 1
		end
		env.Spring.GetUnitCurrentCommand = function(id)
			return -7, 0, id + 40, id == 12 and 150 or 100, 0, 100, 0
		end
		env.Spring.GiveOrderToUnit = function(id, cmd, params)
			assert.equal(2, cmd)
			tags[id] = params[1]
		end
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(x, 100, 3)
		assert.same({ [11] = 51, [13] = 53 }, tags)
		assert.same({}, orders)
	end)

	it("cancels a drag from empty ground if the spot becomes occupied", function()
		assert.is_true(quick:MousePress(x, 100, 3))
		occupied, x = true, 53
		quick:MouseRelease(x, 100, 3)
		assert.same({}, orders)
	end)

	it("leaves the right-click alone while any selected builder is cloaked", function()
		quick:SelectionChanged({ 11, 13 })
		cloaked[13] = true
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))

		cloaked[13] = false
		assert.is_true(quick:MousePress(x, 100, 3))
		cloaked[13] = true
		quick:MouseRelease(x, 100, 3)
		assert.same({}, orders)
	end)

	it("shows no preview over a PIP", function()
		local overPip = true
		env.WG.guiPip = {
			IsAbove = function()
				return overPip
			end,
		}
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		overPip = false
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
	end)

	it("shows no preview and leaves the right-click alone over the minimap", function()
		overMinimap = true
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.is_false(quick:MousePress(x, 100, 3))

		overMinimap = false
		quick:Update(1)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		assert.is_true(quick:MousePress(x, 100, 3))
		overMinimap = true
		quick:MouseRelease(x, 100, 3)
		assert.same({}, orders)
	end)

	it("follows the ground when the camera moves under a resting cursor", function()
		quick:Update(1)
		assert.equal(102, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		cameraShift = 10
		quick:Update(1)
		assert.equal(112, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
	end)

	it("rebuilds a resting preview after a few updates", function()
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		occupied = true
		quick:Update(1)
		assert.is_not_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		for _ = 1, 4 do
			quick:Update(1)
		end
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
	end)

	it("shows the extractor at the cursor only while the preview snaps away from it", function()
		local shapes = {}
		env.WG.DrawUnitShapeGL4 = function(_, px, _, _, _, alpha)
			shapes[#shapes + 1] = { px, alpha }
			return #shapes
		end
		quick:Update(1)
		assert.same({ { 102, 0.66 } }, shapes)

		env.WG.resource_spot_builder.PreviewExtractorCommand = function(_, mex)
			return { mex, 100, 0, 100, 0, 1 }
		end
		x = 104
		quick:Update(1)
		assert.same({ { 102, 0.66 }, { 100, 0.66 }, { 104, 0.4 } }, shapes)
		local vertices = {}
		env.GL = { LINE_STRIP = 3 }
		env.gl = {
			DepthTest = function() end,
			LineWidth = function() end,
			Color = function() end,
			BeginEnd = function(mode, draw, ...)
				assert.equal(env.GL.LINE_STRIP, mode)
				draw(...)
			end,
			Vertex = function(...)
				vertices[#vertices + 1] = { ... }
			end,
		}
		quick:DrawWorld()
		assert.same({ { 104, 0, 100 }, { 100, 0, 100 } }, vertices)
	end)

	it("animates the cursor only while a valid T1 to T2 mex upgrade is targeted", function()
		hoveredDef = 8
		quick:Update(1)
		assert.same({ "upgmex" }, cursorOverrides)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:Update(1)
		assert.same({ "upgmex", "upgmex" }, cursorOverrides)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 90, 100, false } }, orders)

		hoveredDef, x = 0, x + 1
		quick:Update(1)
		assert.same({ "upgmex", "upgmex" }, cursorOverrides)
	end)

	it("shows the building preview for a same-tier mex replacement and a geo upgrade", function()
		hoveredDef = 9
		quick:Update(1)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		hoveredDef, x = 10, x + 1
		quick:Update(1)
		assert.equal(11, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		assert.same({}, cursorOverrides)
	end)

	it("keeps the default cursor when the upgrade cannot be built", function()
		hoveredDef = 8
		env.WG.resource_spot_builder.PreviewExtractorCommand = function() end
		quick:Update(1)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.same({}, cursorOverrides)
	end)

	it("replaces the single preview with an area and queues only the spots inside it", function()
		quick:MousePress(x, 100, 3)
		x = 190
		quick:MouseMove(x, 100, 88, 0, 3)
		quick:Update(1)
		quick:DrawWorld()
		assert.same({ { 30100, 100, 0, 100, 90 } }, areaDraws)
		assert.same({ "areamex" }, cursorOverrides)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.same({}, orders)
		shift = true
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 100, 100, true }, { 7, 150, 100, true } }, orders)
	end)

	it("removes only the off-center middle build after a three-spot area drag", function()
		optionsBySpot[spots[2]] = { { x = 200, y = 0, z = 100 } }
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseMove(260, 100, 158, 0, 3)
		quick:MouseRelease(260, 100, 3)
		assert.same({ { 7, 100, 100, false }, { 7, 200, 100, false }, { 7, 250, 100, false } }, orders)
		for i, order in ipairs(orders) do
			queue[i] = { -order[1], 0, 40 + i, order[2], 0, order[3], 0 }
		end
		orders = {}
		assert.is_true(quick:MousePress(201, 100, 3))
		assert.same({}, removed)
		quick:MouseRelease(201, 100, 3)
		assert.same({ { 11, 42 } }, removed)
		assert.same({}, orders)
	end)

	it("uses the fallback extractor for all spots in the drag when the preferred mex cannot be placed", function()
		local selection = { 11, 15, 16 }
		local constructors = env.WG.resource_spot_builder.GetMexConstructors()
		constructors[16] = constructors[15]
		area:SelectionChanged(selection)
		quick:SelectionChanged(selection)
		blockedMexes[7] = true

		assert.is_true(quick:MousePress(x, 100, 3))
		assert.equal(9, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		x = 190
		quick:MouseMove(x, 100, 88, 0, 3)
		quick:Update(1)
		assert.same({ "areamex" }, cursorOverrides)
		assert.same({}, orders)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 9, 100, 100, false }, { 9, 150, 100, false } }, orders)
	end)

	it("moves the single preview and restores it when the circle shrinks back to one spot", function()
		assert.is_true(quick:MousePress(x, 100, 3))
		x = 120
		quick:MouseMove(x, 100, 18, 0, 3)
		quick:Update(1)
		assert.equal(120, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		assert.same({}, cursorOverrides)

		x = 180
		quick:MouseMove(x, 100, 60, 0, 3)
		quick:Update(1)
		assert.same({ "areamex" }, cursorOverrides)

		x = 125
		quick:MouseMove(x, 100, -55, 0, 3)
		quick:Update(1)
		assert.equal(125, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		assert.same({ "areamex" }, cursorOverrides)
		assert.same({}, orders)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 125, 100, false } }, orders)
	end)

	it("ignores blocked and shift-queued spots when deciding whether to show an area", function()
		optionsBySpot[spots[2]] = {}
		assert.is_true(quick:MousePress(x, 100, 3))
		x = 180
		quick:MouseMove(x, 100, 78, 0, 3)
		quick:Update(1)
		assert.equal(180, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		assert.same({}, cursorOverrides)

		optionsBySpot[spots[2]] = nil
		env.WG.resource_spot_builder.SpotHasExtractorQueued = function(spot)
			return spot == spots[2]
		end
		shift = true
		quick:Update(1)
		assert.equal(180, env.WG.QuickBuildExtractor.GetPreviewCommand()[2])
		assert.same({}, cursorOverrides)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 180, 100, true } }, orders)
	end)

	it("starts a Shift-drag route near the end of the existing queue", function()
		queue = { { 10, 0, 1, 155, 0, 100 } }
		shift = true
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(190, 100, 3)
		assert.same({ { 7, 150, 100, true }, { 7, 100, 100, true } }, orders)
	end)

	it("orders a geo on release like a mex", function()
		hoveredDef = 10
		assert.is_true(quick:MousePress(x, 100, 3))
		assert.same({}, orders)
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 11, 90, 100, false } }, orders)
	end)

	it("cancels when the selection changes before release", function()
		quick:MousePress(x, 100, 3)
		quick:SelectionChanged({})
		quick:MouseRelease(190, 100, 3)
		assert.same({}, orders)
	end)
end)

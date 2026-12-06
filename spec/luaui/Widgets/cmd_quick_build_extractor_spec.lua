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
	local queue
	local builderZ
	local cursorOverrides = {}
	local hoveredDef = 0
	---@type table<table, { x: number, y: number, z: number }[]>
	local optionsBySpot
	local x, shift = 102, false
	local spots = {
		{ x = 100, y = 0, z = 100, worth = 1 },
		{ x = 150, y = 0, z = 100, worth = 1 },
		{ x = 250, y = 0, z = 100, worth = 1 },
	}

	before_each(function()
		area, optionsBySpot, queue = {}, {}, {}
		quick, orders, cursorOverrides = {}, {}, {}
		x, shift, hoveredDef, builderZ = 102, false, 0, 100
		local constructors = { [11] = { building = { -7 } } }
		local geoConstructors = { [11] = { building = { -11 } } }
		local function empty() end
		env = SpecEnv.new({
			UnitDefs = {
				[6] = { buildOptions = {}, buildDistance = 0, customParams = {} },
				[7] = {
					buildOptions = {},
					xsize = 2,
					zsize = 2,
					buildeeBuildRadius = 0,
					customParams = { techlevel = "2" },
				},
				[8] = { buildOptions = {}, customParams = {} },
				[9] = { buildOptions = {}, customParams = { techlevel = "2" } },
				[10] = { buildOptions = {}, customParams = {} },
				[11] = { buildOptions = {}, customParams = { techlevel = "2" } },
			},
			Game = { squareSize = 8, extractorRadius = 80 },
			GameCMD = { AREA_MEX = 30100 },
			widget = area,
			WG = {
				DrawUnitShapeGL4 = function()
					return 1
				end,
				StopDrawUnitShapeGL4 = empty,
				resource_spot_finder = {
					metalSpotsList = spots,
					GetClosestMexSpot = function(mx, mz)
						return math.getClosestPosition(mx, mz, spots)
					end,
					IsMexPositionValid = function(spot, mx, mz)
						return spot.x == mx and spot.z == mz
					end,
					GetClosestGeoSpot = function()
						return { x = 300, y = 0, z = 300 }
					end,
					GetMexPlacementRadiusSquared = function()
						return 400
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
						return { [7] = 1, [8] = 0.25, [9] = 0.75 }
					end,
					GetGeoBuildings = function()
						return { [10] = 1, [11] = 2 }
					end,
					GetBestExtractorFromBuilders = function(_, builders)
						if builders == constructors then
							return 7
						end
						return 11
					end,
					ExtractorCanBeUpgraded = function()
						return true
					end,
					ExtractorCanBeBuiltOnSpot = function()
						return true
					end,
					SpotHasExtractorQueued = function()
						return false
					end,
					GetExtractorBuildOptions = function(spot)
						return optionsBySpot[spot] or { spot }, 1
					end,
					PreviewExtractorCommand = function(pos, mex)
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
				GetSelectedUnits = function()
					return { 11 }
				end,
				GetUnitDefID = function(id)
					return id == 11 and 6 or hoveredDef
				end,
				GetUnitPosition = function()
					return 90, 0, builderZ
				end,
				GetUnitCommands = function()
					return queue
				end,
				GetModKeyState = function()
					return false, false, false, shift
				end,
				GetMouseState = function()
					return x, 100
				end,
				TraceScreenRay = function(mx)
					if hoveredDef ~= 0 then
						return "unit", 12
					end
					return "ground", { mx, 0, 100 }
				end,
				SetMouseCursor = function(cursor)
					cursorOverrides[#cursorOverrides + 1] = cursor
				end,
				IsAboveMiniMap = function()
					return false
				end,
				GetActiveCommand = empty,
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
		assert.same({ "areamex" }, cursorOverrides)
		assert.is_nil(env.WG.QuickBuildExtractor.GetPreviewCommand())
		assert.same({}, orders)
		shift = true
		quick:MouseRelease(x, 100, 3)
		assert.same({ { 7, 100, 100, true }, { 7, 150, 100, true } }, orders)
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

	it("uses Build Split only when Area Mex has multiple selected mex constructors", function()
		local constructors = env.WG.resource_spot_builder.GetMexConstructors()
		constructors[12] = constructors[11]
		local splitOrders = {}
		env.WG.build_split = {
			isActive = function()
				return true
			end,
			trySplitExtractorOrders = function(builders, buildings, _)
				splitOrders = { builders, buildings[1].position[1], buildings[2].position[1] }
				return true
			end,
		}
		local params = { 100, 0, 100, 80 }
		area:CommandNotify(30100, params, { shift = true })
		assert.same({}, splitOrders)
		assert.same({ { 7, 100, 100, true }, { 7, 150, 100, true } }, orders)

		orders = {}
		area:SelectionChanged({ 11, 12 })
		area:CommandNotify(30100, params, { shift = true })
		assert.same({ { 11, 12 }, 100, 150 }, splitOrders)
		assert.same({}, orders)
	end)

	it("starts from the builder rather than the center of the area", function()
		area:CommandNotify(30100, { 250, 0, 100, 160 }, { shift = false })
		assert.same({ { 7, 100, 100, false }, { 7, 150, 100, false }, { 7, 250, 100, false } }, orders)
	end)

	it("starts a Shift-drag route near the end of the existing queue", function()
		queue = { { params = { 155, 0, 100 } } }
		shift = true
		assert.is_true(quick:MousePress(x, 100, 3))
		quick:MouseRelease(190, 100, 3)
		assert.same({ { 7, 150, 100, true }, { 7, 100, 100, true } }, orders)
	end)

	it("places the first mex on the builder side when it shortens the route", function()
		builderZ = 50
		optionsBySpot[spots[1]] = { spots[1], { x = 100, y = 0, z = 80 } }
		optionsBySpot[spots[2]] = { spots[2] }
		area:CommandNotify(30100, { 150, 0, 100, 80 }, { shift = false })
		assert.same({ { 7, 100, 80, false }, { 7, 150, 100, false } }, orders)
	end)

	it("uses build range to place the first mex where the builder can start immediately", function()
		builderZ = 50
		env.UnitDefs[6].buildDistance = 35
		optionsBySpot[spots[1]] = { { x = 110, y = 0, z = 85 }, { x = 85, y = 0, z = 80 } }
		area:CommandNotify(30100, { 150, 0, 100, 80 }, { shift = false })
		assert.same({ { 7, 85, 80, false }, { 7, 150, 100, false } }, orders)
	end)

	it("chooses the first placement using both its approach and the remaining route", function()
		optionsBySpot[spots[1]] = { spots[1], { x = 103, y = 0, z = 103 } }
		optionsBySpot[spots[2]] = { { x = 150, y = 0, z = 130 } }
		quick:MousePress(x, 100, 3)
		quick:MouseRelease(190, 100, 3)
		assert.same({ { 7, 103, 103, false }, { 7, 150, 130, false } }, orders)
	end)

	it("matches the shortest of all placement combinations along a three-spot route", function()
		optionsBySpot[spots[1]] = { spots[1], { x = 108, y = 0, z = 110 } }
		optionsBySpot[spots[2]] = { spots[2], { x = 148, y = 0, z = 114 } }
		optionsBySpot[spots[3]] = { { x = 246, y = 0, z = 136 }, { x = 240, y = 0, z = 145 } }
		local function distance(ax, az, bx, bz)
			return math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		end
		local shortest = math.huge
		for _, a in ipairs(optionsBySpot[spots[1]]) do
			for _, b in ipairs(optionsBySpot[spots[2]]) do
				for _, c in ipairs(optionsBySpot[spots[3]]) do
					local length = distance(90, 100, a.x, a.z)
						+ distance(a.x, a.z, b.x, b.z)
						+ distance(b.x, b.z, c.x, c.z)
					shortest = math.min(shortest, length)
				end
			end
		end
		area:CommandNotify(30100, { 100, 0, 100, 180 }, { shift = false })
		assert.equal(3, #orders)
		local px, pz, length = 90, 100, 0.0
		for _, order in ipairs(orders) do
			length = length + distance(px, pz, order[2], order[3])
			px, pz = order[2], order[3]
		end
		assert.near(shortest, length, 1e-7)
	end)

	it("uses the queue end for the approach and skips the already queued starting spot", function()
		queue = { { params = { 200, 0, 100 } } }
		env.WG.resource_spot_builder.SpotHasExtractorQueued = function(spot)
			return spot == spots[1]
		end
		optionsBySpot[spots[2]] = { spots[2], { x = 160, y = 0, z = 100 } }
		area:CommandNotify(30100, { 100, 0, 100, 80 }, { shift = true })
		assert.same({ { 7, 160, 100, true } }, orders)
	end)

	it("keeps room for a fixed upgrade on a neighboring spot", function()
		optionsBySpot[spots[1]] = { { x = 100, y = 0, z = 120 }, { x = 138, y = 0, z = 100 } }
		optionsBySpot[spots[2]] = { { x = 145, y = 0, z = 100 } }
		area:CommandNotify(30100, { 100, 0, 100, 80 }, { shift = false })
		assert.same({ { 7, 100, 120, false }, { 7, 145, 100, false } }, orders)
	end)

	it("preserves a later spot when the shorter route blocks its only placement", function()
		optionsBySpot[spots[1]] = { { x = 136, y = 0, z = 100 }, { x = 100, y = 0, z = 140 } }
		optionsBySpot[spots[2]] = { { x = 145, y = 0, z = 100 } }
		area:CommandNotify(30100, { 100, 0, 100, 80 }, { shift = false })
		assert.same({ { 7, 100, 140, false }, { 7, 145, 100, false } }, orders)
	end)

	it("moves a later reservation when the first spot has only one possible placement", function()
		optionsBySpot[spots[1]] = { { x = 140, y = 0, z = 100 } }
		optionsBySpot[spots[2]] = { spots[2], { x = 170, y = 0, z = 100 } }
		area:CommandNotify(30100, { 100, 0, 100, 80 }, { shift = false })
		assert.same({ { 7, 140, 100, false }, { 7, 170, 100, false } }, orders)
	end)

	it("cancels when the selection changes before release", function()
		quick:MousePress(x, 100, 3)
		quick:SelectionChanged({})
		quick:MouseRelease(190, 100, 3)
		assert.same({}, orders)
	end)
end)

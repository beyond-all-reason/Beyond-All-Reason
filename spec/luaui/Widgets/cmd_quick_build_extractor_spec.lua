local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Quick Build cursor", function()
	---@type table<string, any>
	local quick
	---@type table<string, any>
	local env
	local cursorOverrides = {}
	local hoveredDef = 0
	local x = 102
	local spots = {
		{ x = 100, y = 0, z = 100, worth = 1 },
		{ x = 150, y = 0, z = 100, worth = 1 },
		{ x = 250, y = 0, z = 100, worth = 1 },
	}

	before_each(function()
		quick, cursorOverrides = {}, {}
		x, hoveredDef = 102, 0
		local constructors = { [11] = { building = { -7 } } }
		local geoConstructors = { [11] = { building = { -11 } } }
		local function empty() end
		env = SpecEnv.new({
			UnitDefs = {
				[7] = { buildOptions = {}, xsize = 2, zsize = 2, customParams = { techlevel = "2" } },
				[8] = { buildOptions = {}, customParams = {} },
				[9] = { buildOptions = {}, customParams = { techlevel = "2" } },
				[10] = { buildOptions = {}, customParams = {} },
				[11] = { buildOptions = {}, customParams = { techlevel = "2" } },
			},
			widget = quick,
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
					PreviewExtractorCommand = function(pos, mex)
						return { mex, pos[1], 0, pos[3], 0, 1 }
					end,
				},
			},
			Spring = {
				GetSelectedUnits = function()
					return { 11 }
				end,
				GetUnitDefID = function()
					return hoveredDef
				end,
				GetUnitPosition = function()
					return 90, 0, 100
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
				GetActiveCommand = empty,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_quick_build_extractor.lua")
		quick:Initialize()
		quick:SelectionChanged({ 11 })
	end)

	it("uses the animated cursor for a buildable T1 to T2 mex upgrade", function()
		hoveredDef = 8
		quick:Update(1)
		assert.same({ "upgmex" }, cursorOverrides)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
	end)

	it("keeps the normal cursor for new mexes, same-tier replacements and geo upgrades", function()
		quick:Update(1)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])

		hoveredDef, x = 9, x + 1
		quick:Update(1)
		assert.equal(7, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])

		hoveredDef, x = 10, x + 1
		quick:Update(1)
		assert.equal(11, env.WG.QuickBuildExtractor.GetPreviewCommand()[1])
		assert.same({}, cursorOverrides)
	end)
end)

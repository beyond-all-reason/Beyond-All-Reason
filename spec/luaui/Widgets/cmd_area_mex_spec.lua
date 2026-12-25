local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Area Mex placement", function()
	---@type table<string, any>
	local env
	---@type table<string, any>
	local area
	local builderZ, queue
	---@type table[]
	local orders
	---@type table<table, { x: number, y: number, z: number }[]>
	local optionsBySpot
	local spots = {
		{ x = 100, y = 0, z = 100, worth = 1 },
		{ x = 150, y = 0, z = 100, worth = 1 },
		{ x = 250, y = 0, z = 100, worth = 1 },
	}
	before_each(function()
		area, builderZ, queue, orders, optionsBySpot = {}, 100, {}, {}, {}
		env = SpecEnv.new({
			widget = area,
			Game = { squareSize = 8, extractorRadius = 80 },
			GameCMD = { AREA_MEX = 30100 },
			UnitDefs = { [6] = { buildDistance = 0 }, [7] = { xsize = 2, zsize = 2, buildeeBuildRadius = 0 } },
			Spring = {
				GetUnitPosition = function()
					return 90, 0, builderZ
				end,
				GetUnitCommands = function()
					return queue
				end,
				GetUnitDefID = function()
					return 6
				end,
				GetBuildFacing = function()
					return 0
				end,
			},
			WG = {
				resource_spot_finder = { metalSpotsList = spots },
				resource_spot_builder = {
					GetMexConstructors = function()
						return { [11] = { building = { -7 } } }
					end,
					GetMexBuildings = function()
						return { [7] = 1 }
					end,
					GetBestExtractorFromBuilders = function()
						return 7
					end,
					SpotHasExtractorQueued = function()
						return false
					end,
					GetExtractorBuildOptions = function(spot)
						return optionsBySpot[spot] or { spot }, 1
					end,
					ApplyPreviewCmds = function(cmds, _, append)
						for _, cmd in ipairs(cmds) do
							orders[#orders + 1] = { cmd[1], cmd[2], cmd[4], append }
						end
					end,
				},
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_area_mex.lua")
		area:Initialize()
		area:SelectionChanged({ 11 })
	end)

	it("starts from the builder rather than the center of the area", function()
		area:CommandNotify(30100, { 250, 0, 100, 160 }, { shift = false })
		assert.same({ { 7, 100, 100, false }, { 7, 150, 100, false }, { 7, 250, 100, false } }, orders)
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
		area:CommandNotify(30100, { 100, 0, 100, 90 }, { shift = false })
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

	describe("with a mex type picked in the build menu", function()
		local activeCommand

		before_each(function()
			activeCommand = 0
			env.UnitDefs[8] = { xsize = 2, zsize = 2, buildeeBuildRadius = 0 }
			env.Spring.GetActiveCommand = function()
				return 1, activeCommand
			end
			env.Spring.GetMapDrawMode = function()
				return "metal"
			end
			env.Spring.SendCommands = function() end
			env.WG.resource_spot_builder.GetMexConstructors = function()
				return { [11] = { building = { -7, -8 } }, [12] = { building = { -7 } } }
			end
			SpecEnv.include(env, "luaui/Widgets/cmd_area_mex.lua")
			area:Initialize()
			area:SelectionChanged({ 11 })
		end)

		local function update(cmdID)
			activeCommand = cmdID
			area:Update(0)
		end

		local function orderedMex()
			area:CommandNotify(30100, { 100, 0, 100, 10 }, { shift = false })
			return orders[1] and orders[1][1]
		end

		it("builds the picked type", function()
			update(-8)
			env.WG.areamex.setAreaMexType(-8)
			update(30100)
			assert.equals(8, orderedMex())
		end)

		it("keeps the picked type for the next area while shift is held", function()
			env.WG.areamex.setAreaMexType(-8)
			update(30100)
			area:CommandNotify(30100, { 100, 0, 100, 10 }, { shift = true })
			area:CommandNotify(30100, { 250, 0, 100, 10 }, { shift = true })
			assert.same({ { 8, 100, 100, true }, { 8, 250, 100, true } }, orders)
		end)

		it("forgets the picked type when the command is cancelled", function()
			env.WG.areamex.setAreaMexType(-8)
			update(30100)
			update(0)
			update(30100)
			assert.equals(7, orderedMex())
		end)

		it("falls back to the best mex when the selection cannot build the picked type", function()
			env.WG.areamex.setAreaMexType(-8)
			area:SelectionChanged({ 12 })
			assert.equals(7, orderedMex())
		end)
	end)
end)

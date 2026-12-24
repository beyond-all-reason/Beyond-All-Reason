local SpecEnv = require("spec/support/spec_env")

local function flat()
	return 0
end

local function load(options)
	local env = SpecEnv.new({
		GG = { resource_spot_finder = { metalSpotsList = options.spots or {} } },
		math = {
			clamp = function(value, min, max)
				return math.min(math.max(value, min), max)
			end,
		},
		Spring = {
			GetGroundHeight = options.height or flat,
			GetMetalAmount = options.metal or flat,
			GetMetalMapSize = function()
				return 512, 512
			end,
		},
		includes = {
			["luarules/gadgets/include/startbox_utilities.lua"] = {
				GetConfig = function()
					return { [0] = options.polygon and { boxes = { options.polygon } } }, nil, options.polygon ~= nil
				end,
			},
		},
	})
	SpecEnv.include(env, "common/lib_startpoint_guesser.lua")

	return env
end

local function spot(x, z)
	return { x = x, z = z }
end

local function assertPoint(x, z, foundX, foundZ)
	assert.near(x, foundX, 0.05)
	assert.near(z, foundZ, 0.05)
end

local function guessTeams(env, count, xmin, zmin, xmax, zmax)
	local startPoints = {}
	for teamID = 0, count - 1 do
		env.GuessStartSpot(teamID, 0, xmin, zmin, xmax, zmax, startPoints)
	end

	return startPoints
end

local function assertApart(startPoints, count)
	for a = 0, count - 2 do
		for b = a + 1, count - 1 do
			local dx = startPoints[a][1] - startPoints[b][1]
			local dz = startPoints[a][2] - startPoints[b][2]
			assert.is_true(math.sqrt(dx * dx + dz * dz) > 350)
		end
	end
end

describe("lib_startpoint_guesser", function()
	describe("IsSteep", function()
		it("sees a cliff on each side", function()
			local cliffs = {
				function(x)
					return x > 1000 and 100 or 0
				end,
				function(x)
					return x < 1000 and 100 or 0
				end,
				function(_, z)
					return z > 1000 and 100 or 0
				end,
				function(_, z)
					return z < 1000 and 100 or 0
				end,
			}
			for _, height in ipairs(cliffs) do
				assert.is_true(load({ height = height }).IsSteep(1000, 1000))
			end
			assert.is_false(load({}).IsSteep(1000, 1000))
		end)
	end)

	describe("without a metal spot in the box", function()
		local near, far = spot(2050, 5000), spot(2700, 7000)

		it("starts next to the nearest walkable spot, whatever the list order", function()
			for _, spots in ipairs({ { near, far }, { far, near } }) do
				assertPoint(2000, 5000, load({ spots = spots }).GuessOne(0, 0, 0, 0, 2000, 10000, {}))
			end
		end)

		it("skips a steep point", function()
			local function height(x, z)
				return z < 6000 and x * 3 or 0
			end
			assertPoint(
				2000,
				7000,
				load({ spots = { near, far }, height = height }).GuessOne(0, 0, 0, 0, 2000, 10000, {})
			)
		end)

		it("gives up when every point is steep, also with a team in the map corner", function()
			local function height(x)
				return x > 1000 and x * 3 or 0
			end
			local env = load({ spots = { near, far }, height = height })
			for _, startPoints in ipairs({ {}, { [1] = { 100, 100 } } }) do
				assertPoint(-1, -1, env.GuessOne(0, 0, 0, 0, 2000, 10000, startPoints))
			end
		end)

		it("keeps teams apart next to one walkable spot", function()
			local startPoints = guessTeams(load({ spots = { spot(2700, 5000) } }), 2, 0, 4000, 2000, 6000)
			assertPoint(2000, 5000, unpack(startPoints[0]))
			assertApart(startPoints, 2)
		end)
	end)

	describe("with metal spots in the box", function()
		it("starts diagonally beside a lone spot", function()
			assertPoint(6084.85, 1084.85, load({ spots = { spot(6000, 1000) } }).GuessOne(0, 0, 0, 0, 8000, 8000, {}))
			assertPoint(1084.85, 6084.85, load({ spots = { spot(1000, 6000) } }).GuessOne(0, 0, 0, 0, 8000, 8000, {}))
		end)

		it("starts towards the nearest other spot", function()
			local cases = {
				{ other = spot(1000, 1000), expected = { 1228, 1304 } },
				{ other = spot(1300, 1000), expected = { 1300, 1280 } },
				{ other = spot(1000, 1400), expected = { 1180, 1400 } },
			}
			for _, case in ipairs(cases) do
				local env = load({ spots = { case.other, spot(1300, 1400) } })
				assertPoint(case.expected[1], case.expected[2], env.GuessOne(0, 0, 0, 0, 8000, 8000, {}))
			end
		end)

		it("handles a spot listed twice", function()
			local env = load({ spots = { spot(1000, 1000), spot(1000, 1000) } })
			assertPoint(1084.85, 1084.85, env.GuessOne(0, 0, 0, 0, 8000, 8000, {}))
		end)

		it("starts on the spot when the offset leaves the box", function()
			assertPoint(1950, 1000, load({ spots = { spot(1950, 1000) } }).GuessOne(0, 0, 0, 0, 2000, 2000, {}))

			local triangle = { { 0, 0 }, { 2000, 0 }, { 0, 2000 } }
			local env = load({ spots = { spot(950, 950) }, polygon = triangle })
			assertPoint(950, 950, env.GuessOne(0, 0, 0, 0, 2000, 2000, {}))
		end)
	end)

	describe("on a map without metal", function()
		it("keeps teams apart and in the box, the first one in the middle", function()
			local startPoints = guessTeams(load({}), 5, 500, 4000, 3000, 7000)
			assertPoint(1750, 5500, unpack(startPoints[0]))
			assertApart(startPoints, 5)
			for teamID = 0, 4 do
				local x, z = unpack(startPoints[teamID])
				assert.is_true(x > 500 and x < 3000 and z > 4000 and z < 7000)
			end
		end)

		it("keeps teams inside the shape of the box", function()
			local triangle = { { 0, 0 }, { 3000, 0 }, { 0, 3000 } }
			local startPoints = guessTeams(load({ polygon = triangle }), 4, 0, 0, 3000, 3000)
			assertApart(startPoints, 4)
			for teamID = 0, 3 do
				local x, z = unpack(startPoints[teamID])
				assert.is_true(x + z <= 3000)
			end
		end)

		it("does not move a team onto a slope", function()
			local function height(x)
				return x > 2000 and x * 3 or 0
			end
			local env = load({ height = height })
			local startPoints = guessTeams(env, 4, 500, 4000, 3000, 7000)
			assertApart(startPoints, 4)
			for teamID = 0, 3 do
				assert.is_false(env.IsSteep(unpack(startPoints[teamID])))
			end
		end)

		it("uses the middle again when a 400 elmo step leaves the box", function()
			local startPoints = guessTeams(load({}), 2, 1000, 1000, 1600, 1600)
			assertPoint(1300, 1300, unpack(startPoints[0]))
			assertPoint(1300, 1300, unpack(startPoints[1]))
		end)
	end)

	describe("on a map with continuous metal", function()
		local function metalAround(x)
			return (x * 16 > 1000 and x * 16 < 1480) and 5 or 0
		end

		it("prefers a point that is not steep", function()
			local env = load({
				metal = metalAround,
				height = function(x)
					return x < 1500 and (1500 - x) * 3 or 0
				end,
			})
			local x, z = env.GuessTwo(0, 0, 500, 500, 3000, 3000, {})
			assert.is_true(x > 500 and x < 3000 and z > 500 and z < 3000)
			assert.is_false(env.IsSteep(x, z))
		end)

		it("takes a steep point when no other has metal", function()
			local env = load({
				metal = metalAround,
				height = function(x)
					return x * 3
				end,
			})
			local x, z = env.GuessTwo(0, 0, 500, 500, 3000, 3000, {})
			assert.is_true(x > 500 and x < 3000 and z > 500 and z < 3000)
			assert.is_true(env.IsSteep(x, z))
		end)
	end)
end)

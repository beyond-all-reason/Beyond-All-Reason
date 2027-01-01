local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MAP_X, MAP_Z = 1000, 800
local env = SpecEnv.new({
	Game = { mapSizeX = MAP_X, mapSizeZ = MAP_Z },
	Spring = {
		GetGroundHeight = function(x)
			return x / 10
		end,
		GetGroundNormal = function()
			return 0, 1, 0, 0
		end,
	},
	FeatureDefNames = { tree = { radius = 20 } },
})
local Scatter = SpecEnv.include(env, "common/feature_scatter.lua")
local BrushShapes = require("common/brush_shapes")

local SHAPES = { "circle", "square", "hexagon", "octagon", "triangle" }

local function generate(distribution, shape, count, seed)
	return Scatter.generateLocal({
		distribution = distribution,
		shape = shape,
		count = count,
		radius = 600,
		defNames = { "tree" },
	}, seed or 1)
end

local function entry(dx, dz)
	return { dx = dx, dz = dz, defName = "tree", heading = 0 }
end

describe("feature_scatter", function()
	describe("generateLocal", function()
		it("gives the same layout for the same seed", function()
			for _, distribution in ipairs({ "random", "clustered", "regular" }) do
				assert.are.same(generate(distribution, "circle", 20, 7), generate(distribution, "circle", 20, 7))
			end
		end)

		it("keeps random and clustered entries inside the shape", function()
			for _, shape in ipairs(SHAPES) do
				for _, distribution in ipairs({ "random", "clustered" }) do
					for _, e in ipairs(generate(distribution, shape, 50)) do
						assert.is_true((BrushShapes.isInside(e.dx, e.dz, 600, shape)))
					end
				end
			end
		end)

		it("never comes back short for a small count", function()
			local function assertFull(distribution, shape)
				for _, count in ipairs({ 1, 2, 5 }) do
					local short = 0
					for seed = 1, 500 do
						if #generate(distribution, shape, count, seed) ~= count then
							short = short + 1
						end
					end
					assert.equal(0, short, ("%s %s %d"):format(distribution, shape, count))
				end
			end
			for _, shape in ipairs(SHAPES) do
				assertFull("random", shape)
				assertFull("clustered", shape)
			end
			assertFull("regular", "triangle")
		end)

		it("keeps trying when a small cluster starts with a run of misses", function()
			for _, seed in ipairs({ 1225, 2119, 2432 }) do
				assert.equal(1, #generate("clustered", "triangle", 1, seed))
			end
			assert.equal(2, #generate("clustered", "triangle", 2, 2526))
		end)

		it("puts a single regular hexagon entry at the center", function()
			local layout = generate("regular", "hexagon", 1)
			assert.equal(1, #layout)
			assert.equal(0, layout[1].dx)
			assert.equal(0, layout[1].dz)
		end)

		it("fills hexagons and octagons for every count", function()
			for count = 1, 500 do
				assert.is_true(#generate("regular", "hexagon", count) > 0)
				assert.is_true(#generate("regular", "octagon", count) > 0)
			end
			assert.equal(4, #generate("regular", "hexagon", 5))
			assert.equal(20, #generate("regular", "octagon", 20))
		end)
	end)

	describe("resolve", function()
		local function positions(layout, x, z, extraRotDeg)
			local list = {}
			for _, p in ipairs(Scatter.resolve(layout, x, z, {}, extraRotDeg)) do
				list[#list + 1] = { p.x, p.z, p.y }
			end
			return list
		end

		it("keeps entries on the border and drops the ones past it", function()
			local layout = { entry(-50, 0), entry(-51, 0), entry(950, 0), entry(951, 0), entry(0, -51), entry(0, 750) }
			assert.are.same({ { 0, 50, 0 }, { 1000, 50, 100 }, { 50, 800, 5 } }, positions(layout, 50, 50))
		end)

		it("tests the turned position", function()
			-- 90 degrees turns +Z onto +X
			local placed = positions({ entry(0, -100), entry(-100, 0) }, 50, 50, 90)
			assert.equal(1, #placed)
			assert.near(50, placed[1][1], 1e-3)
			assert.near(150, placed[1][2], 1e-3)
		end)

		it("gives nothing without a layout", function()
			assert.are.same({}, Scatter.resolve(nil, 50, 50, {}))
			assert.are.same({}, Scatter.resolve({}, 50, 50, {}))
		end)
	end)
end)

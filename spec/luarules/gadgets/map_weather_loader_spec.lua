local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local BrushShapes = require("common/brush_shapes")

local CENTER, RADIUS = 2000, 300

-- The effect offsets of 100 bursts and the number of random draws they took.
local function run(spawner)
	spawner.x, spawner.z, spawner.radius = CENTER, CENTER, RADIUS
	spawner.cegs, spawner.count, spawner.interval = { "mist" }, 20, 1

	local offsets, draws, state = {}, 0, 1
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		Game = { mapSizeX = 4096, mapSizeZ = 4096, gameSpeed = 30 },
		math = {
			random = function()
				draws = draws + 1
				state = (state * 171) % 30269
				return state / 30269
			end,
		},
		VFS = { MAP = "m" },
		Spring = {
			GetModOptions = function()
				return { map_atmosphere = true }
			end,
			GetGroundHeight = function()
				return 0
			end,
			SpawnCEG = function(_, x, _, z)
				offsets[#offsets + 1] = { x - CENTER, z - CENTER }
			end,
		},
		includes = { ["mapconfig/weather.lua"] = { spawners = { spawner } } },
	})
	SpecEnv.include(env, "luarules/gadgets/map_weather_loader.lua")
	env.gadget:Initialize()
	for frame = 200, 299 do
		env.gadget:GameFrame(frame)
	end

	return offsets, draws
end

describe("map weather loader", function()
	it("reaches the corners of a turned square and stays inside it", function()
		for _, angle in ipairs({ 0, 22.5, 45 }) do
			local offsets = run({ shape = "square", angleDeg = angle })
			assert.equal(2000, #offsets)
			local reach = 0
			for _, offset in ipairs(offsets) do
				-- the effect lands on a whole elmo below the sampled point
				assert.is_true((BrushShapes.isInside(offset[1], offset[2], RADIUS + 2, "square", angle)))
				reach = math.max(reach, math.abs(offset[1]))
			end
			local extent = BrushShapes.extent(RADIUS, angle)
			assert.is_true(reach > extent * 0.95)
		end
	end)

	it("draws two random numbers per effect on an unturned square", function()
		local _, draws = run({ shape = "square" })
		assert.equal(4000, draws)
	end)

	it("fills a stretched area without wasting draws on its short side", function()
		local offsets, draws = run({ shape = "square", lengthScale = 3 })
		assert.equal(2000, #offsets)
		assert.equal(4000, draws)
	end)
end)

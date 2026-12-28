local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local BrushShapes = require("common/brush_shapes")

local SQ, SIZE = 16, 64
local CENTER = SIZE * SQ / 2
local SHAPES = { "circle", "square", "hexagon", "octagon", "triangle" }

local function loadGadget()
	local metal, searches = {}, {}
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			UpdateCallIn = function() end,
		},
		Game = { metalMapSquareSize = SQ, mapSizeX = SIZE * SQ, mapSizeZ = SIZE * SQ, extractorRadius = 1000 },
		UnitDefs = {},
		Spring = {
			GetModOptions = function()
				return {}
			end,
			IsCheatingEnabled = function()
				return true
			end,
			GetGameFrame = function()
				return 0
			end,
			SendLuaUIMsg = function() end,
			SetGameRulesParam = function() end,
			GetMetalAmount = function(mx, mz)
				return metal[mz * SIZE + mx] or 0
			end,
			SetMetalAmount = function(mx, mz, amount)
				metal[mz * SIZE + mx] = amount
			end,
			GetUnitsInRectangle = function(minX)
				searches[#searches + 1] = CENTER - minX
				return {}
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/cmd_metal_brush.lua")

	return env.gadget, metal, searches
end

local function assertFills(metal, radius, shape, angle, label)
	local wrong = 0
	for mz = 0, SIZE - 1 do
		for mx = 0, SIZE - 1 do
			local dx, dz = (mx + 0.5) * SQ - CENTER, (mz + 0.5) * SQ - CENTER
			local inside, dist = BrushShapes.isInside(dx, dz, radius, shape, angle)
			if math.abs(dist - 1) > 1e-6 and inside ~= ((metal[mz * SIZE + mx] or 0) > 0) then
				wrong = wrong + 1
			end
		end
	end
	assert.equal(0, wrong, label)
end

describe("metal brush", function()
	it("paints and stamps every square of the outline and no other", function()
		for _, shape in ipairs(SHAPES) do
			for _, angle in ipairs({ 0, 22.5, 45 }) do
				local label = shape .. " " .. angle
				local gadget, metal = loadGadget()
				gadget:RecvLuaMsg(("$metal_paint$1 %d %d 200 %s %g 1.0 10 2.0"):format(CENTER, CENTER, shape, angle))
				assertFills(metal, 200, shape, angle, label)

				gadget, metal = loadGadget()
				gadget:RecvLuaMsg(("$metal_stamp$%d %d 200 200 %s %g 1"):format(CENTER, CENTER, shape, angle))
				assertFills(metal, 200, shape, angle, label)
			end
		end
	end)

	it("undoes the corners of a turned square and rescans the same extractors", function()
		for _, message in ipairs({
			"$metal_paint$1 %d %d 200 square 45 1.0 10 2.0",
			"$metal_stamp$%d %d 200 200 square 45 1",
		}) do
			local gadget, metal, searches = loadGadget()
			gadget:RecvLuaMsg(message:format(CENTER, CENTER))
			gadget:RecvLuaMsg("$metal_undo$")
			for _, amount in pairs(metal) do
				assert.equal(0, amount)
			end
			assert.equal(2, #searches)
			assert.near(200 * math.sqrt(2) + 1000 + SQ, searches[1], 1e-3)
			assert.equal(searches[1], searches[2])
		end
	end)
end)

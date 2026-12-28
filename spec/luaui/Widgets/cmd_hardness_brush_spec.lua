local SpecEnv = VFS.Include("spec/support/spec_env.lua")

-- A map of 64 x 64 cells; the brush at its middle covers whole cells evenly.
describe("Hardness Brush", function()
	---@type table
	local brush
	---@type table
	local sent
	local middle = 512
	local cheats
	---@type function
	local answer

	---@return number
	local function levelAt(cellX, cellZ)
		local index = cellZ * 64 + cellX
		for start, length, level in brush.getRuns():gmatch("(%d+) (%d+) (%d+)") do
			local first = tonumber(start) or 0
			if index >= first and index < first + (tonumber(length) or 0) then
				return tonumber(level) or 0
			end
		end
		return 0
	end

	before_each(function()
		sent, cheats = {}, true
		local widget = {} ---@type table
		local WG = {} ---@type table
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				RegisterGlobal = function(_, _, fn)
					answer = fn
				end,
			},
			WG = WG,
			Game = { mapSizeX = 1024, mapSizeZ = 1024 },
			Spring = {
				SendLuaRulesMsg = function(message)
					sent[#sent + 1] = message
				end,
				IsCheatingEnabled = function()
					return cheats
				end,
				GetActiveCommand = function()
					return nil, nil
				end,
			},
		})
		VFS.Include("luaui/Widgets/cmd_hardness_brush.lua", env)
		---@diagnostic disable-next-line: undefined-field
		widget:Initialize()
		brush = WG.HardnessBrush
		brush.setRadius(256)
	end)

	it("asks what the ground has already, again until it is told", function()
		brush.activate()
		assert.are.same({ "$tf_hard$$c$?", "$tf_hard$$c$?" }, sent)
		assert.is_nil(brush.getRuns())
		answer("0 2 16")
		assert.are.equal("0 2 16", brush.getRuns())
		brush.activate()
		answer("5 1 3")
		assert.are.equal(2, #sent)
		assert.are.equal("0 2 16", brush.getRuns())
	end)

	it("clears and undoes nothing before it is told or without cheats", function()
		brush.clearAll()
		assert.are.equal(1, #sent)
		answer("0 2 16")
		cheats = false
		brush.clearAll()
		brush.undo()
		assert.are.equal("0 2 16", brush.getRuns())
	end)

	it("paints a hard core and a rim that fades out", function()
		answer("")
		brush.setSoftEdge(0.5)
		brush.dabAt(middle, middle)
		assert.are.equal(16, levelAt(32, 32))
		assert.are.equal(16, levelAt(38, 32), "inside the inner half")
		local last = 16 ---@type number
		for cell = 39, 48 do
			local level = levelAt(cell, 32)
			assert.is_true(level <= last, "never up again")
			assert.is_true(last - level <= 3, "no cut: " .. last .. " to " .. level)
			last = level
		end
		assert.are.equal(0, last)
	end)

	it("paints a sharp edge when asked, at the hardness set", function()
		answer("")
		brush.setSoftEdge(0)
		brush.setStrength(0.5)
		brush.dabAt(middle, middle)
		assert.are.equal(8, levelAt(47, 32))
		assert.are.equal(0, levelAt(48, 32))
	end)

	it("never softens what it hardens again, and softens on the other button", function()
		answer("")
		brush.setSoftEdge(0)
		brush.dabAt(middle, middle)
		brush.setStrength(0.25)
		brush.dabAt(middle, middle)
		assert.are.equal(16, levelAt(32, 32))
		brush.setStrength(1)
		brush.dabAt(middle, middle, true)
		assert.are.equal("", brush.getRuns())
	end)

	it("smooths a sharp edge into steps", function()
		answer("")
		brush.setSoftEdge(0)
		brush.dabAt(middle, middle)
		brush.setSubMode("smooth")
		brush.setRadius(500)
		for _ = 1, 30 do
			brush.dabAt(middle, middle)
		end
		local steepest = 0 ---@type number
		for cell = 33, 62 do
			steepest = math.max(steepest, math.abs(levelAt(cell, 32) - levelAt(cell - 1, 32)))
		end
		assert.is_true(steepest <= 2, "steepest step " .. steepest)
	end)

	it("undoes and redoes a stroke, on the ground too", function()
		answer("")
		brush.dabAt(middle, middle)
		local painted = brush.getRuns()
		sent = {}
		brush.undo()
		assert.are.equal("", brush.getRuns())
		assert.is_truthy(sent[1]:find("^%$tf_hard%$%$c%$= %d+ %d+ 0"))
		brush.redo()
		assert.are.equal(painted, brush.getRuns())
		brush.clearAll()
		assert.are.equal("", brush.getRuns())
		brush.undo()
		assert.are.equal(painted, brush.getRuns())
	end)

	it("takes a saved mask back", function()
		answer("")
		brush.dabAt(middle, middle)
		local saved = brush.getRuns()
		brush.clearAll()
		brush.setRuns(saved)
		assert.are.equal(saved, brush.getRuns())
		assert.are.equal(0, brush.getState().historyMax)
	end)
end)

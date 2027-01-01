local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Commander Selector", function()
	---@type any, any, any
	local select, commanders, selected

	before_each(function()
		selected = {}
		local widget = {}
		local env = SpecEnv.new({
			widget = widget,
			UnitDefs = { { customParams = { iscommander = true } } },
			widgetHandler = {
				AddAction = function(_, _, func)
					select = func
				end,
			},
			Spring = {
				GetLocalTeamID = function()
					return 0
				end,
				GetSelectedUnitsSorted = function()
					return { selected }
				end,
				GetTeamUnitsByDefs = function()
					return { unpack(commanders) }
				end,
				SelectUnit = function(unitID, append)
					selected = append and { unitID, unpack(selected) } or { unitID }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_comselect.lua")
		widget:Initialize()
	end)

	local function press(count, ...)
		local order = {}
		for i = 1, count do
			select(nil, nil, { ... })
			order[i] = selected[1]
		end
		return order
	end

	it("reaches every commander", function()
		commanders = { 30, 10, 20 }
		assert.same({ 10, 20, 30, 10, 20, 30 }, press(6))
	end)

	it("reaches both of two commanders with includeselected", function()
		commanders = { 10, 20 }
		assert.same({ 10, 20, 10, 20 }, press(4, "includeselected"))
	end)

	it("moves on when the last one selected is gone", function()
		commanders = { 10, 20, 30 }
		press(2)
		commanders = { 10, 30 }
		selected = {}
		assert.same({ 30, 10 }, press(2))
	end)

	it("keeps selecting a single commander", function()
		commanders = { 10 }
		assert.same({ 10, 10 }, press(2))
	end)
end)

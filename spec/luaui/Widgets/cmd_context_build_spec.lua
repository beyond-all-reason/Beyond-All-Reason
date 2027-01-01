local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local LAND, WATER = 10, -10

describe("Context Build", function()
	---@type any, any, any, any, any, any, any, any
	local widget, active, height, mouseX, traces, buildable, echoes, env
	local names = { "armsolar", "armtide", "legap", "legsplab", "armwin", "legsolar" }

	before_each(function()
		widget, active, height, mouseX, traces, echoes = {}, 0, LAND, 0, 0, {}
		buildable = { armsolar = true, armtide = true, legap = true, legsplab = true, armwin = true }
		local unitDefs, unitDefNames = {}, {}
		for id, name in ipairs(names) do
			unitDefs[id] = { id = id, name = name }
			unitDefNames[name] = unitDefs[id]
		end
		env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveWidget = function() end },
			BAR = { Lava = { isLavaMap = false, isVoidWater = false } },
			UnitDefs = unitDefs,
			UnitDefNames = unitDefNames,
			WG = {},
			Game = { mapSizeX = 1000, mapSizeZ = 1000 },
			Spring = {
				Echo = function(message)
					echoes[#echoes + 1] = message
				end,
				GetModOptions = function()
					return { map_waterlevel = 0, experimentallegionfaction = false }
				end,
				GetGroundExtremes = function()
					return -100, 100
				end,
				GetGroundHeight = function(x)
					return x < 500 and WATER or LAND
				end,
				GetGameFrame = function()
					return 100
				end,
				IsReplay = function()
					return false
				end,
				GetKeyCode = function(name)
					return name
				end,
				GetActiveCommand = function()
					return 1, -active
				end,
				SetActiveCommand = function(command)
					local name = command:match("^buildunit_(.*)")
					if buildable[name] then
						active = unitDefNames[name].id
						return true
					end
					return false
				end,
				GetMouseState = function()
					return mouseX, 0, false
				end,
				GetCameraPosition = function()
					return 0, 1000, 0
				end,
				GetCameraDirection = function()
					return 0, -1, 0
				end,
				TraceScreenRay = function()
					traces = traces + 1
					return "ground", { mouseX, height, 0 }
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/cmd_context_build.lua")
		widget:Initialize()
	end)

	local function moveTo(newHeight)
		height, mouseX = newHeight, mouseX + 1
		widget:DrawWorld()
	end

	it("swaps on the first frame over water and back over land", function()
		active = 1
		moveTo(WATER)
		assert.are.equal(2, active)
		moveTo(LAND)
		assert.are.equal(1, active)
	end)

	it("swaps a Legion pair whenever its units exist, without the Legion modoption", function()
		active = 3
		moveTo(WATER)
		assert.are.equal(4, active)
		moveTo(LAND)
		assert.are.equal(3, active)
	end)

	it("skips a Legion pair with a missing unit, without a message", function()
		active = 6
		moveTo(WATER)
		assert.are.equal(6, active)
		assert.are.equal(0, traces)
		for _, message in ipairs(echoes) do
			assert.is_nil(message:find("add leg", 1, true))
		end
	end)

	it("traces the ground once while nothing changes", function()
		active = 1
		for _ = 1, 5 do
			widget:DrawWorld()
		end
		assert.are.equal(1, traces)
		moveTo(LAND)
		assert.are.equal(2, traces)
	end)

	it("tries a refused swap once, and again for another selection", function()
		buildable.armtide = false
		active = 1
		moveTo(WATER)
		widget:DrawWorld()
		assert.are.equal(1, active)
		assert.are.equal(1, traces)
		buildable.armtide = true
		widget:SelectionChanged()
		widget:DrawWorld()
		assert.are.equal(2, active)
	end)

	it("judges the place shown in a PIP, not the ground behind it", function()
		local pipX = 700
		env.WG.pip0 = {
			ScreenToWorld = function()
				return pipX, 100
			end,
		}
		active = 1
		moveTo(WATER)
		assert.are.equal(1, active)
		pipX = 200 -- the PIP's own camera moved, the cursor did not
		widget:DrawWorld()
		assert.are.equal(2, active)
		assert.are.equal(0, traces)
	end)

	it("does nothing for a building without a pair", function()
		active = 5
		moveTo(WATER)
		assert.are.equal(5, active)
		assert.are.equal(0, traces)
	end)
end)

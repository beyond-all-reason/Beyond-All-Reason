local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("ReclaimInfo area total", function()
	---@type any, any, any, any, any, any, any, any
	local widget, WG, mouse, cursor, printed, scans, rotation, cameraX
	local hoveredUnit

	-- engine minimap: 100x100 pixels at the screen's corner, map 1000x1000
	before_each(function()
		widget, printed, scans, rotation, cameraX = {}, nil, {}, 0, 0
		mouse, cursor, hoveredUnit = { 0, 0, false, false, false }, "", nil
		local font = {
			Begin = function() end,
			End = function() end,
			SetOutlineColor = function() end,
			SetTextColor = function() end,
			GetTextWidth = function(_, text)
				return #text
			end,
			Print = function(_, text, x, y, size)
				printed = { text = text, x = x, y = y, size = size }
			end,
		}
		local Spring = {
			GetViewGeometry = function()
				return 1920, 1080, 0, 0
			end,
			GetActiveCommand = function()
				return 1, CMD.RECLAIM
			end,
			GetMouseState = function()
				return unpack(mouse)
			end,
			GetMouseCursor = function()
				return cursor
			end,
			GetMiniMapGeometry = function()
				return 0, 0, 100, 100, false, false
			end,
			GetMiniMapRotation = function()
				return rotation
			end,
			GetGroundHeight = function()
				return 0
			end,
			TraceScreenRay = function(x, y, onlyCoords)
				if hoveredUnit and not onlyCoords then
					return "unit", hoveredUnit
				end
				return "ground", { x + cameraX, 0, y }
			end,
			GetUnitHealth = function()
				return 100
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetUnitIsBeingBuilt = function()
				return false, 1
			end,
			GetFeaturesInCylinder = function(x, z, radius)
				scans[#scans + 1] = { x = x, z = z, radius = radius }
				return {}
			end,
		}
		WG = {
			fonts = {
				getFont = function()
					return font
				end,
			},
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				GetViewSizes = function()
					return 1920, 1080
				end,
			},
			Spring = Spring,
			Game = { mapSizeX = 1000, mapSizeZ = 1000 },
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			UnitDefs = { { metalCost = 50, reclaimable = true } },
			WG = WG,
		})
		SpecEnv.include(env, "luaui/Widgets/gui_reclaiminfo.lua")
		widget:Initialize()
		for _ = 1, 30 do -- the minimap geometry is read every 30th frame
			widget:DrawScreen()
		end
	end)

	local function drag(x1, y1, x2, y2)
		mouse = { x1, y1, true, false, false }
		widget:DrawScreen()
		mouse = { x2, y2, true, false, false }
		widget:DrawScreen()
	end

	it("follows the minimap's rotation", function()
		drag(20, 90, 30, 90)
		assert.near(200, scans[1].x, 0.01)
		assert.near(100, scans[1].z, 0.01)

		mouse = { 0, 0, false, false, false }
		widget:DrawScreen()
		rotation = math.pi
		drag(20, 90, 30, 90)
		assert.near(800, scans[2].x, 0.01)
		assert.near(900, scans[2].z, 0.01)
		assert.near(100, scans[2].radius, 0.01)
	end)

	it("counts again when the camera moves under a still mouse", function()
		drag(500, 500, 600, 500)
		widget:DrawScreen()
		assert.equal(1, #scans)
		assert.near(100, scans[1].radius, 0.01)

		cameraX = 0.2 -- less than an elmo is no reason to
		widget:DrawScreen()
		assert.equal(1, #scans)

		cameraX = 50
		widget:DrawScreen()
		assert.equal(2, #scans)
		assert.near(150, scans[2].radius, 0.01)
	end)

	it("counts nothing for a drag that starts in a PIP, with either button", function()
		WG.guiPip = {
			IsAbove = function(x)
				return x < 550
			end,
		}
		drag(500, 500, 600, 500)
		mouse = { 0, 0, false, false, false }
		widget:DrawScreen()
		cursor = "Reclaim"
		for x = 500, 600, 20 do
			mouse = { x, 500, false, false, true }
			widget:DrawScreen()
		end
		assert.equal(0, #scans)
	end)

	it("shows the metal of the unit under the cursor, but not of one behind a PIP", function()
		WG.guiPip = {
			IsAbove = function(x)
				return x < 550
			end,
		}
		cursor, hoveredUnit = "Reclaim", 7
		mouse = { 500, 500, false, false, false }
		widget:DrawScreen()
		assert.is_nil(printed)

		mouse = { 600, 500, false, false, false }
		widget:DrawScreen()
		assert.equal(600, printed.x)
	end)

	it("keeps the text on the screen at the size it is printed", function()
		drag(1500, 500, 1900, 1075)
		local textWidth = printed.size * #printed.text
		assert.equal(1900 - textWidth - 10, printed.x)
		assert.equal(1075 - printed.size, printed.y)
	end)
end)

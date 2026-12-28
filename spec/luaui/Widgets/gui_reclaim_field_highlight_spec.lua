local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WRECK_METAL = 5000 -- above every always-show threshold
local CONSTRUCTOR, RESBOT = 1, 2

describe("Reclaim Field Highlight", function()
	---@type any, any, any, any, any, any, any, any, any, any
	local widget, env, features, camera, frame, clock, labels, removed, callins, selection

	local noop = function() end

	local function draw(frames)
		for _ = 1, frames or 1 do
			frame, clock = frame + 1, clock + 1 / 30
			labels = {}
			if callins.Update ~= false then
				widget:Update(1 / 30)
				widget:DrawWorldPreUnit()
				widget:DrawWorld()
			end
		end
	end

	local function wreck(id, x, z, resources)
		features[id] = { x = x, z = z, metal = WRECK_METAL, energy = 0 }
		table.mergeInPlace(features[id], resources or {})
		widget:FeatureCreated(id)
	end

	local function start(config)
		widget = {}
		env = SpecEnv.new({
			widget = widget,
			widgetHandler = {
				RemoveWidget = function()
					removed = true
				end,
				GetViewSizes = function()
					return 1920, 1080
				end,
				AddAction = noop,
				RemoveCallIn = function(_, name)
					callins[name] = false
				end,
				UpdateCallIn = function(_, name)
					callins[name] = true
				end,
			},
			WG = {
				fonts = {
					getFont = function()
						return {
							Begin = noop,
							End = noop,
							SetTextColor = noop,
							SetOutlineColor = noop,
							Print = function(_, text)
								labels[#labels + 1] = text
							end,
						}
					end,
				},
			},
			tracy = { ZoneBeginN = noop, ZoneEnd = noop, ZoneText = noop },
			os = {
				clock = function()
					return clock
				end,
			},
			math = {
				clamp = function(x, low, high)
					return math.min(math.max(x, low), high)
				end,
			},
			GL = {},
			Game = { mapSizeX = 16384, mapSizeZ = 16384 },
			UnitDefs = { { canReclaim = true }, { canReclaim = true, canResurrect = true } },
			includes = {
				["luaui/Include/reclaim_field_renderer_gl4.lua"] = {
					Init = function()
						return true
					end,
					BeginSync = noop,
					EndSync = function()
						return false
					end,
					Touch = noop,
					Release = noop,
					SetAnim = noop,
					Draw = noop,
				},
			},
			gl = setmetatable({}, {
				__index = function()
					return noop
				end,
			}),
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetModOptions = function()
					return {}
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetCameraPosition = function()
					return camera.x, camera.y, camera.z
				end,
				GetCameraDirection = function()
					return 0, -1, 0
				end,
				GetCameraFOV = function()
					return camera.fov, math.deg(2 * math.atan(math.tan(math.rad(camera.fov) / 2) * 16 / 9))
				end,
				GetCameraRotation = function()
					return 0, 0, 0
				end,
				GetCameraVectors = function()
					return { up = { 0, 0, -1 } }
				end,
				TraceScreenRay = noop,
				GetActiveCommand = noop,
				GetMapDrawMode = function()
					return "normal"
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetSelectedUnits = function()
					return {}
				end,
				GetUnitDefID = function(unitID)
					return selection[unitID]
				end,
				IsGUIHidden = function()
					return false
				end,
				GetAllFeatures = function()
					local ids = {}
					for id in pairs(features) do
						ids[#ids + 1] = id
					end
					return ids
				end,
				ValidFeatureID = function(id)
					return features[id] ~= nil
				end,
				GetFeaturePosition = function(id)
					local f = features[id]
					if f then
						return f.x, 0, f.z
					end
				end,
				GetFeatureResources = function(id)
					local f = features[id]
					if f then
						return f.metal, 1, f.energy
					end
				end,
				GetFeatureRadius = function()
					return 20
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_reclaim_field_highlight.lua")
		widget:SetConfigData(config or { showOption = 1, showEnergyOption = 6 })
		widget:Initialize()
	end

	before_each(function()
		features, labels, callins, selection = {}, {}, {}, {}
		removed = false
		frame, clock = 100, 100
		camera = { x = 8192, y = 2000, z = 8192, fov = 45 }
	end)

	it("keeps the energy fields when metal fields are disabled", function()
		start({ showOption = 6, showEnergyOption = 1 })
		wreck(1, 8192, 8192, { energy = 700 })
		draw(90)
		assert.is_false(removed)
		assert.are.equal(1, #labels)
		env.WG.reclaimfieldhighlight.setShowOption(1)
		draw(90)
		assert.are.equal(2, #labels)
	end)

	it("shows a new big field from full zoom", function()
		camera.y = 9000
		start()
		for id = 1, 200 do
			wreck(id, 8192 + id % 10, 8192)
		end
		draw(120)
		assert.are.equal(1, #labels)
	end)

	it("lets wrecks out of view wait when far fields are not shown, and forgets the dead ones", function()
		camera.y = 9000
		start()
		env.WG.reclaimfieldhighlight.setAlwaysShowFields(false)
		wreck(1, 8192, 8192)
		draw(120)
		assert.are_not.equal(false, callins.Update)
		features[1] = nil
		widget:FeatureDestroyed(1)
		draw(20)
		assert.is_false(callins.Update) -- nothing left: asleep
	end)

	describe("with the overlay hidden, forgets wrecks that die out of view", function()
		local COUNT = 1000

		local function destroyAll()
			for id = 1, COUNT do
				features[id] = nil
				widget:FeatureDestroyed(id)
			end
		end

		before_each(function()
			camera.y = 9000
			start({ showOption = 3, showEnergyOption = 6 })
			for id = 1, COUNT do
				wreck(id, 8192 + id % 100 * 40, 8192 + math.floor(id / 100) * 40)
			end
			draw(600)
		end)

		it("and sleeps", function()
			assert.are_not.equal(false, callins.Update)
			destroyAll()
			draw(300)
			assert.is_false(callins.Update)
		end)

		it("and shows no field for them", function()
			wreck(COUNT + 1, 1000, 1000) -- one survivor keeps the widget awake
			draw(60)
			destroyAll()
			draw(300)
			selection = { CONSTRUCTOR }
			widget:SelectionChanged({ 1 })
			for _ = 1, 90 do
				draw()
				assert.is_true(#labels <= 1)
			end
			assert.are.equal(0, #labels) -- the survivor is off screen
			camera.x, camera.z = 1000, 1000
			draw()
			assert.are.equal(1, #labels)
		end)

		it("also when far fields were switched off meanwhile", function()
			env.WG.reclaimfieldhighlight.setAlwaysShowFields(false)
			destroyAll()
			draw(300)
			assert.is_false(callins.Update)
		end)
	end)

	describe("with both kinds of field disabled", function()
		local tracking = { "Update", "DrawWorldPreUnit", "DrawWorld", "FeatureCreated", "SelectionChanged" }

		it("tracks nothing, and catches up when an option is switched back on", function()
			start({ showOption = 1, showEnergyOption = 6 })
			wreck(1, 8192, 8192, { energy = 700 })
			draw(90)
			assert.are.equal(1, #labels)
			env.WG.reclaimfieldhighlight.setShowOption(6)
			draw(90)
			assert.are.equal(0, #labels)
			for _, name in ipairs(tracking) do
				assert.is_false(callins[name], name)
			end
			-- while nobody is listening
			features[1] = nil
			features[2] = { x = 8192, z = 8192, metal = 300, energy = 700 }
			env.WG.reclaimfieldhighlight.setShowOption(1)
			for _, name in ipairs(tracking) do
				assert.is_true(callins[name], name)
			end
			draw(90)
			assert.are.same({ "300" }, labels)
			env.WG.reclaimfieldhighlight.setShowOption(6)
			draw(90)
			assert.is_false(callins.Update)
			env.WG.reclaimfieldhighlight.setShowEnergyOption(1)
			draw(90)
			assert.are.same({ "700" }, labels)
		end)

		it("still shows metal fields before the game starts", function()
			frame = 0
			start({ showOption = 6, showEnergyOption = 6 })
			wreck(1, 8192, 8192)
			draw(90)
			assert.are.equal(1, #labels)
			widget:GameStart()
			draw(90)
			assert.are.equal(0, #labels)
			assert.is_false(callins.FeatureCreated)
		end)
	end)

	it("finds the resurrection bot behind a constructor in the selection", function()
		start({ showOption = 4, showEnergyOption = 6 })
		wreck(1, 8192, 8192)
		selection = { CONSTRUCTOR }
		widget:SelectionChanged({ 1 })
		draw(90)
		assert.are.equal(0, #labels)
		selection = { CONSTRUCTOR, RESBOT }
		widget:SelectionChanged({ 1, 2 })
		draw(90)
		assert.are.equal(1, #labels)
	end)

	describe("labels", function()
		-- on the ground 2000 below the camera, 16:9 at 45 degrees: 828 up, 1473 right
		local small = { metal = 100 }

		it("show in the screen corners, and leave out big fields off screen", function()
			start()
			wreck(1, 8192 + 1430, 8192 + 800, small)
			wreck(2, 8192 + 3500, 8192)
			draw(90)
			assert.are.same({ "100" }, labels)
			camera.x = 8192 + 3500
			draw()
			assert.are.equal(1, #labels)
			assert.are_not.equal("100", labels[1])
		end)

		it("follow the camera's field of view", function()
			start()
			wreck(1, 8192 + 3500, 8192, small)
			draw(90)
			assert.are.equal(0, #labels)
			camera.fov = 90
			draw()
			assert.are.equal(1, #labels)
		end)
	end)
end)

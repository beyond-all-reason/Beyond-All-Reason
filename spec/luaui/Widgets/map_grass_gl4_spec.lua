local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PATCH = 32
-- 3 x 3 tiles of 16 patches, the last column and row are cut short
local COLS, ROWS = 40, 36

describe("Map grass", function()
	---@type table<string, any>
	local grass
	---@type table<string, any>
	local env
	---@type table<string, boolean>
	local callins
	---@type table<string, function>
	local actions
	---@type table<integer, number>
	local gpuSizes
	---@type table[]
	local draws
	---@type any, any
	local grassAt, heightAt
	local clock ---@type number
	---@type any, any, any, any
	local unitScans, heightQueries, instanceUploads, instanceDefines

	local function newVBO()
		return {
			Define = function(self, _, layout)
				self.isInstance = type(layout) == "table" and layout[1].id == 7
				if self.isInstance then
					instanceDefines = instanceDefines + 1
				end
			end,
			Upload = function(self, data, _, elemOffset, first, last)
				if not self.isInstance then
					return
				end
				instanceUploads = instanceUploads + 1
				first, last = first or 1, last or #data
				assert(first >= 1 and last <= #data and first <= last, "bad upload range")
				for i = first, last, 4 do
					gpuSizes[(elemOffset or 0) + (i - first) / 4] = data[i + 3]
				end
			end,
			BindBufferRange = function() end,
			UnbindBufferRange = function() end,
		}
	end

	local function start()
		local noop = function() end
		grass = {}
		callins, actions, gpuSizes, draws = {}, {}, {}, {}
		clock = 0
		unitScans, heightQueries, instanceUploads, instanceDefines = 0, 0, 0, 0
		env = SpecEnv.new({
			widget = grass,
			WG = {},
			Platform = { gpuMemorySize = 8000000, gpuVendor = "Nvidia" },
			UnitDefs = {},
			os = {
				clock = function()
					return clock
				end,
			},
			math = {
				clamp = function(value, low, high)
					return math.min(math.max(value, low), high)
				end,
			},
			WeaponDefs = {
				[0] = { damageAreaOfEffect = 100, edgeEffectiveness = 1, type = "Cannon" },
			},
			Game = {
				mapName = "spec",
				mapSizeX = COLS * PATCH,
				mapSizeZ = ROWS * PATCH,
				waterDamage = 0,
			},
			tracy = { LuaTracyPlot = noop },
			widgetHandler = {
				AddAction = function(_, name, action)
					actions[name] = action
				end,
				RemoveCallIn = function(_, name)
					callins[name] = false
				end,
				UpdateCallIn = function(_, name)
					callins[name] = true
				end,
			},
			GL = setmetatable({}, {
				__index = function()
					return 0
				end,
			}),
			gl = setmetatable({
				GetViewSizes = function()
					return 1920, 1080
				end,
				GetVBO = newVBO,
				GetVAO = function()
					return {
						AttachVertexBuffer = noop,
						AttachIndexBuffer = noop,
						AttachInstanceBuffer = noop,
						DrawElements = function(_, _, _, _, count, _, first)
							draws[#draws + 1] = { first, count }
						end,
					}
				end,
				LuaShader = {
					CheckShaderUpdates = function()
						return { Activate = noop, Deactivate = noop, SetUniform = noop, SetUniformInt = noop }
					end,
				},
			}, {
				__index = function()
					return noop
				end,
			}),
			Spring = {
				Echo = noop,
				GetKeyCode = noop,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetMouseState = function()
					return 0, 0, false, false, false, false
				end,
				TraceScreenRay = noop,
				GetGroundExtremes = function()
					return 0, 100
				end,
				GetGroundHeight = function(x, z)
					heightQueries = heightQueries + 1
					return heightAt(x, z)
				end,
				GetGrass = function(x, z)
					return grassAt(math.floor(x / PATCH), math.floor(z / PATCH))
				end,
				GetAllUnits = function()
					return {}
				end,
				GetVisibleUnits = function()
					unitScans = unitScans + 1
					return {}
				end,
				GetGameRulesParam = noop,
				GetMapDrawMode = function()
					return "normal"
				end,
				GetCameraPosition = function()
					return 600, 400, 600
				end,
				GetCameraRotation = function()
					return 0, 0, 0
				end,
				GetCameraFOV = function()
					return 45, 70
				end,
				GetGameSpeed = function()
					return 1, 1, false
				end,
				GetGameFrame = function()
					return 1
				end,
				GetWind = function()
					return 1, 0, 1, 1
				end,
				IsSphereInView = function()
					return true
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/map_grass_gl4.lua")
		grass:Initialize()
	end

	before_each(function()
		math.randomseed(1)
		grassAt = function()
			return 100
		end
		heightAt = function()
			return 50
		end
	end)

	local function draw()
		draws = {}
		grass:DrawWorldPreUnit()
		return draws
	end

	local function drawnPatches()
		local drawn, total = {}, 0
		for _, range in ipairs(draw()) do
			assert(range[2] > 0, "a draw without instances")
			for elem = range[1], range[1] + range[2] - 1 do
				assert(not drawn[elem], "patch drawn twice")
				drawn[elem] = true
			end
			total = total + range[2]
		end
		return drawn, total
	end

	local function checkAllGrassDrawn()
		local drawn = drawnPatches()
		for elem = 0, COLS * ROWS - 1 do
			assert(gpuSizes[elem] <= 0 or drawn[elem], "patch with grass not drawn: " .. elem)
		end
	end

	local function elementAt(x, z)
		local gx, gz = math.floor(x / PATCH), math.floor(z / PATCH)
		local lx, lz = gx % 16, gz % 16
		local tileW, tileH = math.min(16, COLS - gx + lx), math.min(16, ROWS - gz + lz)
		return (gz - lz) * COLS + (gx - lx) * tileH + lz * tileW + lx
	end

	it("skips tiles without grass", function()
		grassAt = function(gx)
			return (gx < 16 or gx >= 32) and 100 or 0
		end
		start()
		local _, total = drawnPatches()
		assert.equal(6, #draws)
		assert.equal((16 + 8) * ROWS, total)
	end)

	it("stops drawing grass that explosions removed", function()
		start()
		drawnPatches()
		for x = 16, COLS * PATCH, PATCH do
			for z = 16, ROWS * PATCH, PATCH do
				env.WG.grassgl4.removeGrass(x, z, 64)
			end
		end
		assert.equal(0, #draw())
	end)

	it("keeps drawing all grass through random edits", function()
		grassAt = function()
			return math.random() < 0.05 and 100 or 0
		end
		heightAt = function(x, z)
			return (x * 7 + z * 13) % 100
		end
		start()
		local api = env.WG.grassgl4
		for step = 1, 400 do
			local x, z = math.random() * COLS * PATCH, math.random() * ROWS * PATCH
			local action = math.random(6)
			if action <= 2 then
				api.removeGrass(x, z, math.random(32, 200))
			elseif action <= 4 then
				api.setDensityAt(x, z, math.random(), true)
			elseif action == 5 then
				api.setDensityAt(x, z, 0, true)
			elseif step % 40 == 0 then
				api.removeGrassBelowHeight(step / 8)
			end
			checkAllGrassDrawn()
			local size = api.getDensityAt(x, z) * api.getConfig().grassMaxSize
			assert.near(gpuSizes[elementAt(x, z)], size, 1e-5, "buffer and widget disagree")
		end
	end)

	it("keeps drawing all grass while the brush animates it", function()
		grassAt = function()
			return 0
		end
		start()
		local api = env.WG.grassgl4
		api.enableEditMode()
		api.setExternalBrush(true)
		grass:Update()
		for _ = 1, 60 do
			clock = clock + 0.03
			api.setDensityAt(math.random() * COLS * PATCH, math.random() * ROWS * PATCH, 1)
			grass:Update()
			checkAllGrassDrawn()
		end
		api.setExternalBrush(false)
		checkAllGrassDrawn()
		api.clearGrass()
		assert.equal(0, #draw())
	end)

	it("saves and loads under the map's name when the command gives none", function()
		start()
		local saved, loaded = {}, {}
		env.BAR = {
			Utilities = {
				NewTGA = function(width, height)
					local texture = { width = width, height = height, channels = 1 }
					for y = 1, height do
						texture[y] = {}
					end
					return texture
				end,
				SaveTGA = function(texture, filename)
					saved[#saved + 1] = filename
					saved.texture = texture
				end,
				LoadTGA = function(filename)
					loaded[#loaded + 1] = filename
					return saved.texture
				end,
			},
		}
		actions.savegrass(nil, nil, {})
		actions.savegrass(nil, nil, { "mine.tga" })
		assert.same({ "spec_grassDist.tga", "mine.tga" }, { saved[1], saved[2] })
		env.WG.grassgl4.clearGrass()
		assert.equal(0, #draw())
		actions.loadgrass(nil, nil, {})
		assert.same({ "spec_grassDist.tga" }, loaded)
		checkAllGrassDrawn()
		assert(#draw() > 0)
	end)

	it("tells the open map project about edits, and only about real ones", function()
		start()
		local marks = 0
		env.WG.MapProject = {
			markDirty = function()
				marks = marks + 1
			end,
		}
		local api = env.WG.grassgl4
		api.setDensityAt(100, 100, 0, true)
		assert.equal(1, marks)
		api.setDensityAt(100, 100, 0, true)
		api.removeGrass(300, 300, 64) -- a building or an explosion, not the mapper
		assert.equal(1, marks)
	end)

	describe("below rising lava", function()
		before_each(function()
			heightAt = function(x)
				return x
			end
		end)

		it("uploads only what was newly covered, into the same buffer", function()
			start()
			local defines = instanceDefines
			env.WG.grassgl4.removeGrassBelowHeight(100)
			assert.equal(defines, instanceDefines)
			for z = 16, ROWS * PATCH, PATCH do
				for x = 16, COLS * PATCH, PATCH do
					assert.equal(x > 100, env.WG.grassgl4.getDensityAt(x, z) > 0)
				end
			end
			checkAllGrassDrawn()

			instanceUploads = 0
			env.WG.grassgl4.removeGrassBelowHeight(101)
			assert.equal(0, instanceUploads)
		end)

		it("asks no height for patches that are gone", function()
			start()
			env.WG.grassgl4.removeGrassBelowHeight(16 * PATCH)
			heightQueries = 0
			env.WG.grassgl4.removeGrassBelowHeight(16 * PATCH + 1)
			assert.equal(24 * ROWS, heightQueries)
		end)

		it("spreads the height checks over the frames until the next one", function()
			start()
			env.Spring.GetGameRulesParam = function()
				return 600
			end
			for frame = 30, 59 do
				heightQueries = 0
				grass:GameFrame(frame)
				assert(heightQueries < 2 * 16 * 16, "more than one tile in a frame")
			end
			for x = 16, COLS * PATCH, PATCH do
				assert.equal(x > 600, env.WG.grassgl4.getDensityAt(x, 16) > 0)
				assert.equal(x > 600, env.WG.grassgl4.getDensityAt(x, ROWS * PATCH - 16) > 0)
			end
			checkAllGrassDrawn()
		end)
	end)

	describe("without grass on the map", function()
		before_each(function()
			grassAt = function()
				return 0
			end
			start()
		end)

		it("has no per-frame callins and scans no units", function()
			assert.is_false(callins.GameFrame)
			assert.is_false(callins.DrawWorldPreUnit)
			assert.is_false(callins.VisibleExplosion)
			assert.is_nil(callins.Update)
			grass:GameFrame(1)
			assert.equal(0, unitScans)
		end)

		it("gets the callins back for editing", function()
			env.WG.grassgl4.enableEditMode()
			assert.is_true(callins.GameFrame)
			assert.is_true(callins.DrawWorldPreUnit)
			assert.is_true(callins.VisibleExplosion)
			grass:GameFrame(1)
			assert.equal(1, unitScans)
		end)

		it("gets them back after clearing, too", function()
			env.WG.grassgl4.clearGrass()
			assert.is_true(callins.DrawWorldPreUnit)
		end)
	end)
end)

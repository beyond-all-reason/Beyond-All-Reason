---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/gfx_environmental_lightning_gl4.lua"

-- Loads the unsynced half. world.lights and world.radii get the x and the light radius of every burst built from
-- a config with a light, world.bolts gets the start x of every bolt uploaded for the current frame.
local function loadUnsynced(world)
	local function noop() end
	local shader = { Activate = noop, Deactivate = noop }
	local buffer = { Define = noop, Upload = noop, Delete = noop }
	local env = {
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return false
			end,
			AddSyncAction = function(_, _, callback)
				world.request = function(...)
					callback(nil, ...)
				end
			end,
		},
		GG = world.GG,
		GL = {},
		Script = {
			LuaUI = setmetatable({
				EnvLightningPointLight = function(x, _, _, radius)
					world.lights[#world.lights + 1] = x
					world.radii[#world.radii + 1] = radius
				end,
			}, {
				__call = function(_, name)
					return name == "EnvLightningPointLight"
				end,
			}),
		},
		Spring = {
			GetGameFrame = function()
				return world.frame
			end,
			GetCameraPosition = function()
				return 0, 1000, 0
			end,
			GetLocalAllyTeamID = function()
				return 0
			end,
			GetSpectatingState = function()
				return true, true
			end,
			IsAABBInView = function()
				return true
			end,
		},
	}
	env.gl = setmetatable({
		GetVBO = function()
			return buffer
		end,
		LuaShader = {
			CheckShaderUpdates = function()
				return shader
			end,
		},
		InstanceVBOTable = {
			makeInstanceVBOTable = function(_, maxElements)
				return {
					instanceData = {},
					maxElements = maxElements,
					instanceStep = 24,
					usedElements = 0,
					instanceVBO = buffer,
					makeVAOandAttach = function()
						return { DrawElements = noop, Delete = noop }
					end,
					Draw = noop,
				}
			end,
			uploadAllElements = function(vbo)
				for i = 0, vbo.usedElements - 1 do
					world.bolts[#world.bolts + 1] = vbo.instanceData[i * 24 + 1]
				end
			end,
		},
	}, {
		__index = function()
			return noop
		end,
	})
	setmetatable(env, { __index = _G })

	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()
	env.gadget:Initialize()
	world.gadget = env.gadget
end

describe("environmental lightning", function()
	local world ---@type table

	-- Runs one frame: the requests, then the draw, optionally some sim frames later. Returns how many lit bursts
	-- were built in it.
	local function step(requests, framesBeforeDraw)
		world.frame = world.frame + 1
		world.bolts = {}
		local before = #world.lights
		if requests then
			requests()
		end
		world.frame = world.frame + (framesBeforeDraw or 0)
		world.gadget:DrawWorld()
		return #world.lights - before
	end

	local function storm(count, effect)
		return function()
			for i = 1, count do
				world.request(effect or "scavradiation", i, 100, 0, 1, 1, -1)
			end
		end
	end

	local function spawnCommander(x)
		world.request("commanderspawn", x, 100, 0, 1, 1, -1)
	end

	local function spawnManyCommanders()
		for i = 1, 1000 do
			spawnCommander(i)
		end
	end

	local function boltsNear(x)
		local count = 0
		for i = 1, #world.bolts do
			if math.abs(world.bolts[i] - x) < 5000 then
				count = count + 1
			end
		end
		return count
	end

	-- The number of frames until bolts of an effect at x are drawn, with the given requests in every frame.
	local function framesUntilDrawn(x, requests)
		for i = 1, 200 do
			step(requests)
			if boltsNear(x) > 0 then
				return i
			end
		end
	end

	local function kilobytesUsed(requests)
		collectgarbage("collect")
		collectgarbage("stop")
		local before = collectgarbage("count")
		requests()
		local grown = collectgarbage("count") - before
		collectgarbage("restart")
		return grown
	end

	before_each(function()
		math.randomseed(1)
		world = { frame = 100, lights = {}, radii = {}, bolts = {}, GG = {} }
		loadUnsynced(world)
	end)

	it("draws a few requests in the same frame", function()
		assert.equal(24, step(storm(24)))
	end)

	it("spreads a storm over frames, oldest request first, and refuses what exceeds the cap", function()
		local built = { step(storm(5000)) }
		for i = 2, 40 do
			built[i] = step()
		end

		for i = 1, 8 do
			assert.equal(24, built[i])
		end
		for i = 9, 40 do
			assert.equal(0, built[i])
		end
		for i = 1, 192 do
			assert.equal(i, world.lights[i])
		end
	end)

	it("counts new and waiting requests against one budget", function()
		step(storm(30))

		assert.equal(24, step(storm(30)))
		assert.equal(12, step())
	end)

	it("keeps the size of a request that has to wait", function()
		step(function()
			storm(24)()
			world.request("scavradiation", 9000, 100, 0, 3, 1, -1)
		end)
		step()

		assert.equal(9000, world.lights[25])
		for i = 1, 24 do
			assert.is_true(world.radii[25] > world.radii[i])
		end
	end)

	it("keeps building waiting bursts while requests keep coming", function()
		step(storm(40))
		step(function()
			world.request("scavradiation", 9000, 100, 0, 1, 1, -1)
		end)
		for _ = 1, 5 do
			assert.equal(24, step(storm(100)))
		end

		assert.equal(9000, world.lights[41])
	end)

	it("shows a strike at the first draw after it when there are 3 sim frames per draw", function()
		step(function()
			world.request("scavradiation", 9000, 100, 0, 1, 1, -1)
		end, 2)

		assert.is_true(boltsNear(9000) > 0)
	end)

	it("shows a strike that waited longer than it lasts", function()
		step(function()
			storm(180)()
			world.request("scavradiation", 100000, 100, 0, 1, 1, -1)
		end)
		-- 7 draws build what is ahead of it, 21 sim frames
		local isDrawn = false
		for _ = 1, 12 do
			step(nil, 2)
			isDrawn = isDrawn or boltsNear(100000) > 0
		end

		assert.is_true(isDrawn)
	end)

	it("creates no garbage for a refused request", function()
		step(storm(5000))

		assert.is_true(kilobytesUsed(storm(1000)) < 1)
	end)

	it("accepts strikes again once the storm fades", function()
		step(storm(5000))
		for _ = 1, 60 do
			step()
		end

		assert.equal(1, step(storm(1)))
	end)

	it("draws a strike of another effect while a flood keeps running", function()
		for _ = 1, 40 do
			step(storm(30))
		end
		step(function()
			storm(30)()
			world.request("zombiestrike", 100000, 100, 0, 1, 1, -1)
		end)

		assert.is_true(framesUntilDrawn(100000, storm(30)) <= 4)
	end)

	it("draws a commander spawn on time during a storm", function()
		-- zombie strikes have no lower cap of their own, so these fill the queue
		step(function()
			storm(5000, "zombiestrike")()
			spawnCommander(100000)
		end)

		-- due 18 frames after the request, visible once its arms have grown
		assert.is_true(framesUntilDrawn(100000, storm(1000, "zombiestrike")) <= 20)
	end)

	it("draws every commander of a large game start", function()
		step(function()
			for i = 1, 40 do
				spawnCommander(i * 20000)
			end
		end)
		local drawn = {}
		for _ = 1, 25 do
			step()
			for i = 1, 40 do
				drawn[i] = drawn[i] or boltsNear(i * 20000) > 0
			end
		end

		for i = 1, 40 do
			assert.is_true(drawn[i])
		end
	end)

	it("refuses commander spawns once enough are scheduled", function()
		spawnManyCommanders()

		assert.is_true(kilobytesUsed(spawnManyCommanders) < 1)
	end)

	it("accepts a strike while many commander spawns are scheduled", function()
		spawnManyCommanders()

		assert.equal(1, step(storm(1)))
	end)
end)

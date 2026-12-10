local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_mission_camera_areas.lua"
local CHECK_SECONDS = 0.25
-- One to see the camera, then a second of it standing still.
local SETTLE_CHECKS = 5

-- The gadget in unsynced code, or what its file returns in synced code.
local function load(world, synced)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return synced == true
			end,
			RemoveGadget = function()
				world.removed = true
			end,
		},
		Spring = {
			GetGameRulesParam = function(name)
				return world.rulesParams[name]
			end,
			GetSpectatingState = function()
				return world.spectating
			end,
			GetGameFrame = function()
				return world.frame
			end,
			GetGroundHeight = function()
				return world.groundHeight
			end,
			-- The view is a box on the map from x and z 0 to 2000, from the ground up to 100.
			IsSphereInView = function(x, y, z)
				world.pointsChecked[#world.pointsChecked + 1] = { x, y, z }
				return x >= 0 and x <= 2000 and z >= 0 and z <= 2000 and y <= 100
			end,
			SendLuaRulesMsg = function(message)
				world.luaRulesMessages[#world.luaRulesMessages + 1] = message
			end,
			GetCameraPosition = function()
				return world.camera[1], world.camera[2], world.camera[3]
			end,
			GetCameraDirection = function()
				return world.camera[4], world.camera[5], world.camera[6]
			end,
			GetTimer = function()
				return world.now
			end,
			DiffTimers = function(a, b)
				return a - b
			end,
		},
	})
	local returned = SpecEnv.include(env, GADGET_PATH)
	if synced then
		return returned
	end
	env.gadget:Initialize()
	return env.gadget
end

describe("api_mission_camera_areas", function()
	local world ---@type table

	local function publish(areas)
		world.rulesParams.missionCameraAreas = Json.encode(areas)
	end

	-- One check per quarter second of real time.
	local function check(gadget, times)
		for _ = 1, times or 1 do
			world.now = world.now + CHECK_SECONDS
			gadget:Update()
		end
	end

	before_each(function()
		world = {
			rulesParams = {},
			spectating = false,
			removed = false,
			groundHeight = 0,
			pointsChecked = {},
			luaRulesMessages = {},
			now = 0,
			frame = 1,
			-- Above the middle of the view, looking straight down.
			camera = { 1000, 1000, 1000, 0, -1, 0 },
		}
	end)

	it("does not load in synced code", function()
		assert.is_false(load(world, true))
	end)

	it("removes itself when the mission waits for no camera", function()
		load(world)
		assert.is_true(world.removed)
	end)

	it("sends that an area came into view once the camera has settled on it", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget, SETTLE_CHECKS - 1)
		assert.are.same({}, world.luaRulesMessages, "not still for a second yet")
		check(gadget)
		assert.is_false(world.removed)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("sends nothing while the camera moves or turns", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget)
		for step = 1, 4 do
			world.camera[1] = 1000 + step * 100
			check(gadget)
		end
		world.camera[4], world.camera[5] = math.sin(math.rad(10)), -math.cos(math.rad(10))
		check(gadget, SETTLE_CHECKS - 1)
		assert.are.same({}, world.luaRulesMessages)
		check(gadget)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("takes a drift a still camera makes as settled", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget)
		world.camera[1] = 1005
		check(gadget, SETTLE_CHECKS - 1)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("keeps an area in view while the camera moves on, until it leaves the screen", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget, SETTLE_CHECKS)
		world.camera[1] = 1500
		check(gadget)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
		publish({ { x = 1000, z = 1000, radius = 1500 } })
		check(gadget)
		assert.are.same({ "MissionCameraArea:1:1", "MissionCameraArea:1:0" }, world.luaRulesMessages)
	end)

	it("sends nothing for an area that is only partly in view", function()
		publish({ { x1 = 1500, z1 = 1500, x2 = 2500, z2 = 1800 } })
		check(load(world), SETTLE_CHECKS)
		assert.are.same({}, world.luaRulesMessages)
	end)

	it("checks a circle's centre and 8 points pushed out to hold its rim, at ground height", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		world.groundHeight = 50
		check(load(world), SETTLE_CHECKS)
		assert.are.equal(9, #world.pointsChecked)
		assert.are.same({ 1000, 50, 1000 }, world.pointsChecked[1])
		local rimRadius = 200 / math.cos(math.pi / 8)
		for i = 2, 9 do
			local point = world.pointsChecked[i] ---@type [number, number, number]
			-- In elmos: the engine's Lua may hold numbers as floats.
			assert.is_true(math.abs(math.sqrt((point[1] - 1000) ^ 2 + (point[3] - 1000) ^ 2) - rimRadius) < 0.01)
		end
	end)

	it("checks a point under water at the water's surface", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		world.groundHeight = -300
		check(load(world), SETTLE_CHECKS)
		assert.are.same({ 100, 0, 100 }, world.pointsChecked[1])
	end)

	it("sends nothing for an area whose ground rises above the view", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		world.groundHeight = 150
		check(load(world), SETTLE_CHECKS)
		assert.are.same({}, world.luaRulesMessages)
	end)

	it("sends a change only, once the area goes out of view", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		local gadget = load(world)
		check(gadget, SETTLE_CHECKS + 1)
		publish({ { x1 = 100, z1 = 100, x2 = 3000, z2 = 300 } })
		check(gadget, 2)
		assert.are.same({ "MissionCameraArea:1:1", "MissionCameraArea:1:0" }, world.luaRulesMessages)
	end)

	it("looks at the view only every quarter second of real time, and once the camera has settled", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget)
		assert.are.equal(0, #world.pointsChecked)
		check(gadget, SETTLE_CHECKS - 1)
		world.now = world.now + 0.1
		gadget:Update()
		assert.are.equal(9, #world.pointsChecked)
	end)

	it("counts an area name with no area as out of view", function()
		publish({ false, { x = 1000, z = 1000, radius = 200 } })
		check(load(world), SETTLE_CHECKS)
		assert.are.same({ "MissionCameraArea:2:1" }, world.luaRulesMessages)
	end)

	it("looks at nothing before the game starts", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		world.frame = 0
		local gadget = load(world)
		check(gadget, 3)
		assert.are.same({}, world.pointsChecked)
		world.frame = 1
		check(gadget, SETTLE_CHECKS)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("counts a long gap between two checks as half a second of standing still", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget)
		world.now = world.now + 10
		gadget:Update()
		assert.are.same({}, world.luaRulesMessages)
		check(gadget, 2)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("does not take a camera that moved over a long gap as still", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		check(gadget, SETTLE_CHECKS - 1)
		world.camera[1] = 1300
		world.now = world.now + 10
		gadget:Update()
		check(gadget, SETTLE_CHECKS - 2)
		assert.are.same({}, world.luaRulesMessages)
		check(gadget)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("sends nothing for a spectator", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		world.spectating = true
		check(load(world), SETTLE_CHECKS)
		assert.are.same({}, world.luaRulesMessages)
	end)
end)

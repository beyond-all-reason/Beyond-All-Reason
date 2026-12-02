local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_mission_camera_areas.lua"
local CHECK_FRAMES = 15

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

	before_each(function()
		world = {
			rulesParams = {},
			spectating = false,
			removed = false,
			groundHeight = 0,
			pointsChecked = {},
			luaRulesMessages = {},
		}
	end)

	it("does not load in synced code", function()
		assert.is_false(load(world, true))
	end)

	it("removes itself when the mission waits for no camera", function()
		load(world)
		assert.is_true(world.removed)
	end)

	it("sends that an area came into view", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		local gadget = load(world)
		gadget:GameFrame(CHECK_FRAMES)
		assert.is_false(world.removed)
		assert.are.same({ "MissionCameraArea:1:1" }, world.luaRulesMessages)
	end)

	it("sends nothing for an area that is only partly in view", function()
		publish({ { x1 = 1500, z1 = 1500, x2 = 2500, z2 = 1800 } })
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.same({}, world.luaRulesMessages)
	end)

	it("checks a circle's centre and 8 points pushed out to hold its rim, at ground height", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		world.groundHeight = 50
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.equal(9, #world.pointsChecked)
		assert.are.same({ 1000, 50, 1000 }, world.pointsChecked[1])
		local rimRadius = 200 / math.cos(math.pi / 8)
		for i = 2, 9 do
			local point = world.pointsChecked[i] ---@type [number, number, number]
			assert.is_true(math.abs(math.sqrt((point[1] - 1000) ^ 2 + (point[3] - 1000) ^ 2) - rimRadius) < 1e-6)
		end
	end)

	it("checks a point under water at the water's surface", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		world.groundHeight = -300
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.same({ 100, 0, 100 }, world.pointsChecked[1])
	end)

	it("sends nothing for an area whose ground rises above the view", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		world.groundHeight = 150
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.same({}, world.luaRulesMessages)
	end)

	it("sends a change only, once the area goes out of view", function()
		publish({ { x1 = 100, z1 = 100, x2 = 300, z2 = 300 } })
		local gadget = load(world)
		gadget:GameFrame(CHECK_FRAMES)
		gadget:GameFrame(CHECK_FRAMES * 2)
		publish({ { x1 = 100, z1 = 100, x2 = 3000, z2 = 300 } })
		gadget:GameFrame(CHECK_FRAMES * 3)
		gadget:GameFrame(CHECK_FRAMES * 4)
		assert.are.same({ "MissionCameraArea:1:1", "MissionCameraArea:1:0" }, world.luaRulesMessages)
	end)

	it("checks only every half second", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		load(world):GameFrame(CHECK_FRAMES + 1)
		assert.are.same({}, world.pointsChecked)
	end)

	it("counts an area name with no area as out of view", function()
		publish({ false, { x = 1000, z = 1000, radius = 200 } })
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.same({ "MissionCameraArea:2:1" }, world.luaRulesMessages)
	end)

	it("sends nothing for a spectator", function()
		publish({ { x = 1000, z = 1000, radius = 200 } })
		world.spectating = true
		load(world):GameFrame(CHECK_FRAMES)
		assert.are.same({}, world.luaRulesMessages)
	end)
end)

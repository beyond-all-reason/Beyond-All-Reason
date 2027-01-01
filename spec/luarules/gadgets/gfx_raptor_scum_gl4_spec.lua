local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/gfx_raptor_scum_gl4.lua"

local PVE_TEAM = 9
local PLAYER_TEAM = 0

local HIVE_DEF_ID = 1 -- scum of 800 elmos, growing 0.8 per frame and shrinking ten times as fast
local BEACON_DEF_ID = 2 -- scum of 1000 elmos, growing 1 per frame

local HIVE_GROWN = 1000 -- frames
local MARGIN = 128 -- a position counts only this far inside the edge
local LAND = 100

local function distance(x1, z1, x2, z2)
	return math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2)
end

describe("gfx_raptor_scum_gl4 synced", function()
	local frame ---@type integer
	local frameReads ---@type integer
	local units ---@type table<integer, table>
	local groundHeight ---@type number
	local messages ---@type table[] what the drawing half was told, in order
	local env ---@type table
	local gadget ---@type table

	before_each(function()
		frame, frameReads, units, groundHeight, messages = 0, 0, {}, LAND, {}
		env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			BAR = {
				Utilities = {
					GetScavTeamID = function() end,
					GetRaptorTeamID = function()
						return PVE_TEAM
					end,
				},
			},
			Game = { mapSizeX = 8192, mapSizeZ = 6144 },
			UnitDefs = {},
			UnitDefNames = { raptor_hive = { id = HIVE_DEF_ID }, scavbeacon_t3_scav = { id = BEACON_DEF_ID } },
			SendToUnsynced = function(...)
				messages[#messages + 1] = { ... }
			end,
			math = {
				clamp = function(value, low, high)
					return math.max(low, math.min(high, value))
				end,
			},
			Spring = {
				GetGameFrame = function()
					frameReads = frameReads + 1
					return frame
				end,
				GetGroundHeight = function()
					return groundHeight
				end,
				GetAllUnits = function()
					local unitIDs = {}
					for unitID in pairs(units) do
						unitIDs[#unitIDs + 1] = unitID
					end
					return unitIDs
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].defID
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, LAND, units[unitID].z
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		gadget:Initialize()
	end)

	local function runTo(lastFrame)
		while frame < lastFrame do
			frame = frame + 1
			gadget:GameFrame(frame)
		end
	end

	local function create(unitID, defID, x, z)
		units[unitID] = { defID = defID, team = PVE_TEAM, x = x, z = z }
		gadget:UnitCreated(unitID, defID, PVE_TEAM)
	end

	local function destroy(unitID)
		local unit = units[unitID]
		units[unitID] = nil
		gadget:UnitDestroyed(unitID, unit.defID, unit.team)
	end

	local function give(unitID, newTeam)
		local unit = units[unitID]
		local oldTeam = unit.team
		unit.team = newTeam
		gadget:UnitGiven(unitID, unit.defID, newTeam, oldTeam)
	end

	local function scumAt(x, z, y)
		return env.GG.IsPosInRaptorScum(x, y or LAND, z)
	end

	describe("IsPosInRaptorScum", function()
		it("follows the scum of a hive as it grows, stops growing and shrinks away", function()
			create(7, HIVE_DEF_ID, 4000, 3000)

			runTo(500) -- 400 elmos
			assert.equal(7, scumAt(4000 + 400 - MARGIN - 2, 3000))
			assert.is_nil(scumAt(4000 + 400 - MARGIN + 2, 3000))

			runTo(HIVE_GROWN + 500)
			assert.equal(7, scumAt(4000, 3000 - 800 + MARGIN + 2))
			assert.is_nil(scumAt(4000, 3000 - 800 + MARGIN - 2))
			assert.same({ { "ScumCreated", 4000, 3000, 800, 0.8, 0, 7 } }, messages)

			destroy(7)
			runTo(frame + 50) -- 400 elmos left
			assert.equal(7, scumAt(4000 - 400 + MARGIN + 2, 3000))
			assert.is_nil(scumAt(4000 - 400 + MARGIN - 2, 3000))

			runTo(frame + 50)
			assert.is_nil(scumAt(4000, 3000))
			assert.equal(2, #messages)
			assert.same({ "ScumRemoved", 7 }, messages[2])
		end)

		it("covers the full circle of a grown scum, map edges included", function()
			create(1, BEACON_DEF_ID, 7700, 5800)
			create(2, HIVE_DEF_ID, 300, 200)
			runTo(HIVE_GROWN)

			local wrong = {}
			for x = 0, 8192, 64 do
				for z = 0, 6144, 64 do
					local expected = distance(x, z, 7700, 5800) < 1000 - MARGIN
						or distance(x, z, 300, 200) < 800 - MARGIN
					if (scumAt(x, z) ~= nil) ~= expected then
						wrong[#wrong + 1] = x .. "," .. z
					end
				end
			end
			assert.same({}, wrong)
			assert.is_nil(scumAt(-1, 200))
			assert.is_nil(scumAt(8193, 5800))
			assert.is_nil(scumAt(7700, 6145))
		end)

		it("stays covered by a second hive when the first is gone", function()
			create(1, HIVE_DEF_ID, 4000, 3000)
			create(2, HIVE_DEF_ID, 4100, 3000)
			runTo(HIVE_GROWN)
			destroy(1)
			runTo(frame + 100)

			assert.equal(2, scumAt(4000, 3000))
		end)

		it("no longer looks at a scum that is gone", function()
			create(1, HIVE_DEF_ID, 4000, 3000)
			runTo(HIVE_GROWN)
			destroy(1)
			runTo(frame + 100)

			frameReads = 0
			assert.is_nil(scumAt(4000, 3000))
			assert.equal(0, frameReads) -- the age of a scum is only read when one is near
		end)

		it("grows new scum where a recycled unit ID stands now", function()
			create(1, HIVE_DEF_ID, 1000, 1000)
			runTo(HIVE_GROWN)
			destroy(1)
			runTo(frame + 100)
			create(1, HIVE_DEF_ID, 6000, 4000)
			runTo(frame + HIVE_GROWN)

			assert.is_nil(scumAt(1000, 1000))
			assert.equal(1, scumAt(6000, 4000))
		end)

		it("forgets a hive that is destroyed within its first frames", function()
			create(1, HIVE_DEF_ID, 1000, 1000)
			runTo(5)
			destroy(1) -- after this frame's removals, with less than a frame of shrinking left
			runTo(frame + 1)
			create(1, HIVE_DEF_ID, 6000, 4000) -- only an ID without scum starts one at its own position
			runTo(frame + HIVE_GROWN)

			assert.is_nil(scumAt(1000, 1000))
			assert.equal(1, scumAt(6000, 4000))
		end)

		it("shrinks when a hive is given away and regrows when it comes back in time", function()
			create(1, HIVE_DEF_ID, 4000, 3000)
			runTo(HIVE_GROWN)
			give(1, PLAYER_TEAM)
			runTo(frame + 90) -- 80 elmos left, ten frames before it is gone
			assert.is_nil(scumAt(4000, 3000))

			give(1, PVE_TEAM)
			runTo(frame + HIVE_GROWN)
			assert.equal(1, scumAt(4000, 3000))
		end)

		it("ignores scum under water unless the position is under water too", function()
			create(1, HIVE_DEF_ID, 4000, 3000)
			runTo(HIVE_GROWN)
			groundHeight = -50

			assert.is_nil(scumAt(4000, 3000, 0))
			assert.equal(1, scumAt(4000, 3000, -50))
		end)
	end)

	it("grows scum for units that were there before the gadget loaded", function()
		units[1] = { defID = HIVE_DEF_ID, team = PVE_TEAM, x = 2000, z = 2000 }
		units[2] = { defID = HIVE_DEF_ID, team = PLAYER_TEAM, x = 6000, z = 4000 }
		create(3, HIVE_DEF_ID, 4000, 5000) -- has its scum before the first frame
		messages = {}
		runTo(HIVE_GROWN)

		assert.equal(1, scumAt(2000, 2000))
		assert.is_nil(scumAt(6000, 4000))
		assert.same({ { "ScumCreated", 2000, 2000, 800, 0.8, 1, 1 } }, messages)
	end)
end)

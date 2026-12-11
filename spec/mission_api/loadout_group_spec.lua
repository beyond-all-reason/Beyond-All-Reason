local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local TEAM_ID = 2
local CENTER = { x = 1000, y = 500, z = 1000 }

-- Sizes in map squares, twice the footprint a unitdef file gives. A tank's cell is 48 elmos.
local unitDefNames = {
	bot = { id = 1, xsize = 4, zsize = 4 },
	tank = { id = 2, xsize = 6, zsize = 6 },
}

---@type table<integer, table>
local created
-- How many of the next CreateUnit calls fail, as they do at the unit limit.
local refusedCount = 0

local function groundHeight(x, z)
	return x + z
end

local env = MissionSpecEnv.new({
	Game = { squareSize = 8, footprintScale = 2 },
	UnitDefNames = unitDefNames,
	Spring = {
		GetGroundHeight = groundHeight,
		GetHeadingFromFacing = function(facing)
			return ({ [0] = 0, [1] = 16384, [2] = 32767, [3] = -16384 })[facing]
		end,
		CreateUnit = function(unitDefName, x, y, z, facing, teamID)
			if refusedCount > 0 then
				refusedCount = refusedCount - 1
				return nil
			end
			created[#created + 1] = { unitDefName = unitDefName, x = x, y = y, z = z, facing = facing, teamID = teamID }
			return #created
		end,
	},
})
env.BAR = { Utilities = MissionSpecEnv.include(env, "common/springUtilities/facingFunctions.lua") }

local missionApi = MissionApiBuilder.new():Install(env)

local loadout = MissionSpecEnv.include(env, "luarules/mission_api/loadout.lua")

local function sortedPositions(records)
	local xs, zs = {}, {}
	for _, record in ipairs(records) do
		xs[record.x] = true
		zs[record.z] = true
	end
	xs, zs = table.keys(xs), table.keys(zs)
	table.sort(xs)
	table.sort(zs)
	return xs, zs
end

local function countPositions(records)
	local positions = {}
	for _, record in ipairs(records) do
		positions[record.x .. "," .. record.z] = true
	end
	return table.count(positions)
end

describe("mission_api.loadout group", function()
	before_each(function()
		created = {}
		refusedCount = 0
	end)

	it("puts units of several unit defs on one grid, in the order of their names", function()
		loadout.SpawnUnitGroup({ tank = 1, bot = 2 }, CENTER, TEAM_ID)

		assert.are.same({
			{ unitDefName = "bot", x = 976, y = 1952, z = 976, facing = 0, teamID = TEAM_ID },
			{ unitDefName = "bot", x = 976, y = 2000, z = 1024, facing = 0, teamID = TEAM_ID },
			{ unitDefName = "tank", x = 1024, y = 2000, z = 976, facing = 0, teamID = TEAM_ID },
		}, created)
	end)

	it("returns the IDs of the units it created", function()
		assert.are.same({ 1, 2, 3 }, loadout.SpawnUnitGroup({ tank = 1, bot = 2 }, CENTER, TEAM_ID))
	end)

	it("spaces units of one unit def by their own size", function()
		loadout.SpawnUnitGroup({ bot = 2 }, CENTER, TEAM_ID)

		local xs, zs = sortedPositions(created)
		assert.are.same({ 1000 }, xs)
		assert.are.same({ 984, 1016 }, zs)
	end)

	-- Cells of 48 elmos, and a quantity short of a square fills fewer columns.
	for _, case in ipairs({
		{ counts = { bot = 1, tank = 1 }, xs = { 1000 }, zs = { 976, 1024 } },
		{ counts = { bot = 2, tank = 1 }, xs = { 976, 1024 }, zs = { 976, 1024 } },
		{ counts = { bot = 3, tank = 2 }, xs = { 976, 1024 }, zs = { 952, 1000, 1048 } },
		{ counts = { bot = 5, tank = 3 }, xs = { 952, 1000, 1048 }, zs = { 952, 1000, 1048 } },
	}) do
		local quantity = case.counts.bot + case.counts.tank
		it(("gives each of %d units its own cell, centered on the point"):format(quantity), function()
			loadout.SpawnUnitGroup(case.counts, CENTER, TEAM_ID)

			local xs, zs = sortedPositions(created)
			assert.are.equal(quantity, countPositions(created))
			assert.are.same(case.xs, xs)
			assert.are.same(case.zs, zs)
		end)
	end

	it("faces every unit the way given", function()
		loadout.SpawnUnitGroup({ tank = 1, bot = 1 }, CENTER, TEAM_ID, "east")

		assert.are.same({ "east", "east" }, { created[1].facing, created[2].facing })
	end)

	it("gives every unit the unit name", function()
		local unitIDs = loadout.SpawnUnitGroup({ tank = 1, bot = 1 }, CENTER, TEAM_ID, nil, "groupSpecWave")

		assert.are.same({ [unitIDs[1]] = true, [unitIDs[2]] = true }, missionApi.trackedUnitIDs.groupSpecWave)
	end)

	it("leaves out a unit that the engine does not create", function()
		refusedCount = 1

		assert.are.same({ 1, 2 }, loadout.SpawnUnitGroup({ tank = 1, bot = 2 }, CENTER, TEAM_ID))
	end)
end)

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local TEAM_ID = 2
local CENTER = { x = 1000, y = 500, z = 1000 }
local HEADING_EAST = 16384
-- Pos2BuildPos stand-in offset, so a spec can tell its result was used.
local SNAP_OFFSET = 8

-- Sizes in map squares, twice the footprint a unitdef file gives. A tank's cell is 48 elmos.
local unitDefNames = {
	bot = { id = 1, xsize = 4, zsize = 4 },
	tank = { id = 2, xsize = 6, zsize = 6 },
	rover = { id = 3, xsize = 4, zsize = 6 },
	turret = { id = 4, xsize = 4, zsize = 4, isImmobile = true },
}

---@type table<integer, table>
local created
---@type table<integer, integer>
local turned
-- How many of the next CreateUnit calls fail, as they do at the unit limit.
local refusedCount = 0

-- Differs from the point's height everywhere, so a spec can tell which height a unit was given.
local function groundHeight(x, z)
	return x + z
end

local env = MissionSpecEnv.new({
	Game = { squareSize = 8, footprintScale = 2 },
	UnitDefNames = unitDefNames,
	Spring = {
		GetGroundHeight = groundHeight,
		GetHeadingFromFacing = function(facing)
			return ({ [0] = 0, [1] = HEADING_EAST, [2] = 32767, [3] = -HEADING_EAST })[facing]
		end,
		GetFacingFromHeading = function(heading)
			return math.floor((heading + HEADING_EAST / 2) % (4 * HEADING_EAST) / HEADING_EAST)
		end,
		Pos2BuildPos = function(_, x, y, z)
			return x + SNAP_OFFSET, y, z + SNAP_OFFSET
		end,
		GetUnitVectors = function()
			return { 0, 0, 1 }, { 0, 1, 0 }, { 1, 0, 0 }
		end,
		SetUnitHeadingAndUpDir = function(unitID, heading)
			turned[unitID] = heading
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
		turned = {}
		refusedCount = 0
	end)

	it("puts units of several unit defs on one grid, in the order of their names", function()
		loadout.SpawnUnitGroup({ tank = 1, bot = 2 }, CENTER, TEAM_ID)

		assert.are.same({
			{ unitDefName = "bot", x = 976, y = 500, z = 976, facing = 0, teamID = TEAM_ID },
			{ unitDefName = "bot", x = 976, y = 500, z = 1024, facing = 0, teamID = TEAM_ID },
			{ unitDefName = "tank", x = 1024, y = 500, z = 976, facing = 0, teamID = TEAM_ID },
		}, created)
	end)

	it("creates every unit at the point's height, as SpawnUnits does", function()
		loadout.SpawnUnitGroup({ tank = 2, bot = 3 }, CENTER, TEAM_ID)

		for _, record in ipairs(created) do
			assert.are.equal(CENTER.y, record.y)
		end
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

	it("turns a non-square unit's cell with its facing", function()
		-- 32 elmos wide and 48 deep facing south; facing east, the rows step by its 32 elmo width.
		loadout.SpawnUnitGroup({ rover = 2 }, CENTER, TEAM_ID, "east")

		local xs, zs = sortedPositions(created)
		assert.are.same({ 1000 }, xs)
		assert.are.same({ 984, 1016 }, zs)
	end)

	it("puts a building where Pos2BuildPos puts it", function()
		loadout.SpawnUnitGroup({ turret = 1 }, CENTER, TEAM_ID)

		assert.are.same({ CENTER.x + SNAP_OFFSET, CENTER.z + SNAP_OFFSET }, { created[1].x, created[1].z })
	end)

	it("turns a mobile unit to a direction, and leaves a building on its facing", function()
		loadout.SpawnUnitGroup({ bot = 1, turret = 1 }, CENTER, TEAM_ID, { angle = 90 })

		assert.are.same({ [1] = HEADING_EAST }, turned)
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

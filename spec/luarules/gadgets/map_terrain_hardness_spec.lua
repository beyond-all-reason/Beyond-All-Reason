local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local CellRuns = VFS.Include("common/luaUtilities/cell_runs.lua")

describe("Terrain Hardness", function()
	---@type table
	local gadget
	local cells = {} ---@type table cell index -> terrain type
	local types = {} ---@type table terrain type -> its data
	local rules = {} ---@type table
	local mapFile ---@type string?

	local function mapTypes()
		return {
			[0] = { "Default", 1, 1, 1, 1, 1, true },
			[1] = { "Road", 2, 2, 1, 1, 1, true },
			[250] = { "terrainmesh", 1000, 1, 1, 1, 1, false },
		}
	end

	-- A map of 4 x 4 cells; cell 5 is road, twice as fast for tanks. `reload` keeps the ground.
	local function load(reload)
		gadget = {}
		if not reload then
			cells, rules, types = { [5] = 1 }, {}, mapTypes()
		end
		local env = SpecEnv.new({
			gadget = gadget,
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			Game = { mapSizeX = 64, mapSizeZ = 64 },
			Spring = {
				GetModOptions = function()
					return { mapeditor = "1" }
				end,
				IsCheatingEnabled = function()
					return false
				end,
				GetGameRulesParam = function(name)
					return rules[name]
				end,
				GetGroundInfo = function(x, z)
					return cells[z / 16 * 4 + x / 16] or 0
				end,
				SetMapSquareTerrainType = function(x, z, typeIndex)
					cells[z / 16 * 4 + x / 16] = typeIndex
				end,
				GetTerrainTypeData = function(index)
					local data = types[index] or { "Default", 1, 1, 1, 1, 1, true }
					return index, unpack(data)
				end,
				SetTerrainTypeData = function(index, tank, kbot, hover, ship, hardness, tracks, name)
					types[index] = { name, hardness, tank, kbot, hover, ship, tracks }
				end,
			},
		})
		env.VFS = {
			MAP = "m",
			Include = function()
				return CellRuns
			end,
			LoadFile = function()
				return mapFile
			end,
		}
		VFS.Include("luarules/gadgets/map_terrain_hardness.lua", env)
		gadget:Initialize()
	end

	before_each(function()
		mapFile = nil
		load()
	end)

	it("hardens cells and keeps each one's speeds", function()
		gadget:RecvLuaMsg("$tf_hard$$c$= 4 2 16")
		assert.are.equal(1000, types[cells[4]][2])
		assert.are.same({ "hard 16 1", 2000, 2, 1, 1, 1, true }, types[cells[5]])
		assert.is_nil(cells[6])
	end)

	it("puts the cells' own types back", function()
		gadget:RecvLuaMsg("$tf_hard$$c$= 4 2 16")
		gadget:RecvLuaMsg("$tf_hard$$c$= 5 1 0")
		assert.are.equal(1, cells[5])
		gadget:RecvLuaMsg("$tf_hard$$c$c")
		assert.are.equal(0, cells[4])
	end)

	it("leaves a hole or a terrain mesh alone until it lets go", function()
		cells[4], cells[6], rules.tf_holes_type = 250, 255, 255
		gadget:RecvLuaMsg("$tf_hard$$c$= 4 3 16")
		assert.are.equal(250, cells[4])
		assert.are.equal(255, cells[6])
		cells[4], cells[6] = 0, 0
		gadget:GameFrame(30)
		assert.are.equal("hard 16 0", types[cells[4]][1])
		assert.are.equal("hard 16 0", types[cells[6]][1])
	end)

	it("reads the map's painted mask, and refuses one of another size", function()
		mapFile = 'return { cell = 16, width = 4, height = 4, runs = "0 1 16 15 9 16" }'
		load()
		assert.are.equal("hard 16 0", types[cells[0]][1])
		assert.are.equal("hard 16 0", types[cells[15]][1])
		mapFile = 'return { cell = 16, width = 8, height = 4, runs = "0 1 16" }'
		load()
		assert.is_nil(cells[0])
	end)

	it("takes no orders from a player without the right", function()
		gadget:RecvLuaMsg("$tf_hard$= 4 2 16")
		assert.is_nil(cells[4])
	end)

	it("makes craters shallower from level to level, gently at both ends", function()
		gadget:RecvLuaMsg("$tf_hard$$c$= 0 1 4 1 1 8 2 1 12 3 1 15")
		local depths = {}
		for index = 0, 3 do
			depths[index + 1] = math.floor(1000 / types[cells[index]][2] + 0.5)
		end
		assert.are.same({ 844, 500, 156, 11 }, depths)
	end)

	it("falls back on the nearest level when the map has no type left", function()
		for slot = 1, 239 do
			types[slot] = types[slot] or { "Taken", 1, 1, 1, 1, 1, true }
		end
		gadget:RecvLuaMsg("$tf_hard$$c$= 0 1 8 1 1 10")
		assert.are.equal(240, cells[0])
		assert.are.equal(240, cells[1])
	end)

	it("knows its hard ground after a reload, and leaves the map's mask out of it", function()
		mapFile = 'return { cell = 16, width = 4, height = 4, runs = "0 1 16" }'
		load()
		gadget:RecvLuaMsg("$tf_hard$$c$= 0 1 0 4 2 16")
		load(true)
		assert.are.equal(0, cells[0])
		gadget:RecvLuaMsg("$tf_hard$$c$= 5 1 8")
		assert.are.equal("hard 8 1", types[cells[5]][1])
		assert.are.equal(4, types[cells[5]][2])
		gadget:RecvLuaMsg("$tf_hard$$c$c")
		assert.are.equal(0, cells[4])
		assert.are.equal(1, cells[5])
	end)

	it("writes its types again when a loaded save has the map's own", function()
		gadget:RecvLuaMsg("$tf_hard$$c$= 4 2 16")
		types = mapTypes()
		gadget:RecvLuaMsg("$tf_hard$$c$= 7 1 8")
		assert.are_not.equal(cells[4], cells[7])
		assert.are_not.equal(cells[5], cells[7])
		gadget:GameFrame(30)
		assert.are.equal("hard 16 0", types[cells[4]][1])
		assert.are.same({ "hard 16 1", 2000, 2, 1, 1, 1, true }, types[cells[5]])
	end)

	it("takes no type the map uses without a name", function()
		cells[9] = 240
		gadget:RecvLuaMsg("$tf_hard$$c$= 0 1 16")
		assert.are.equal(239, cells[0])
	end)

	it("writes levels as runs and reads them back", function()
		local levels = { [0] = 16, [1] = 16, [2] = 3, [7] = 1, [15] = 9 }
		local runs = CellRuns.encode(levels, 16)
		assert.are.equal("0 2 16 2 1 3 7 1 1 15 1 9", runs)
		local back = {}
		CellRuns.each(runs, 16, function(index, level)
			back[index] = level
		end)
		assert.are.same(levels, back)
	end)
end)

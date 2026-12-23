-- Arrangement resolution and the whole-map fill for allyteams the arrangement does not
-- reach. Modoptions go through the spec helper's zlib and base64 stubs.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local base64 = require("common/luaUtilities/base64")

local MODULE_PATH = "luarules/gadgets/include/startbox_utilities.lua"
local MAP_SIZE_X, MAP_SIZE_Z = 4096, 4096
local GAIA_TEAM_ID = 99
local GAIA_ALLY_TEAM_ID = 50

local function rect(x1, z1, x2, z2)
	return string.format('{"poly":[{"x":%d,"y":%d},{"x":%d,"y":%d}]}', x1, z1, x2, z2)
end

local function arrangement(...)
	return '{"startboxes":[' .. table.concat({ ... }, ",") .. "]}"
end

local function set(arrangementsByTeamCount)
	local parts = {}
	for _, entry in ipairs(arrangementsByTeamCount) do
		parts[#parts + 1] = string.format('"%s":%s', entry[1], entry[2])
	end

	return "{" .. table.concat(parts, ",") .. "}"
end

-- Slices of the 200x200 arrangement space, one per team, so every box is real and none of
-- them covers the map.
local function evenArrangement(numBoxes)
	local boxes = {}
	local width = math.floor(200 / numBoxes)
	for i = 1, numBoxes do
		boxes[i] = rect((i - 1) * width, 0, ((i - 1) * width) + 10, 200)
	end

	return arrangement(unpack(boxes))
end

local SHORT_SET = set({
	{ "2", evenArrangement(2) },
	{ "3", evenArrangement(3) },
	{ "4", evenArrangement(4) },
})

local function makeEnv(numAllyTeams, modoptions, rulesParams)
	local allyTeamList = {}
	for i = 1, numAllyTeams do
		allyTeamList[i] = i - 1
	end
	allyTeamList[numAllyTeams + 1] = GAIA_ALLY_TEAM_ID

	return SpecEnv.new({
		Game = { mapSizeX = MAP_SIZE_X, mapSizeZ = MAP_SIZE_Z },
		Json = require("common/luaUtilities/json"),
		Spring = {
			GetAllyTeamList = function()
				return allyTeamList
			end,
			GetGaiaTeamID = function()
				return GAIA_TEAM_ID
			end,
			GetTeamAllyTeamID = function(teamID)
				if teamID == GAIA_TEAM_ID then
					return GAIA_ALLY_TEAM_ID
				end

				return teamID
			end,
			GetAllyTeamStartBox = function()
				return 0, 0, MAP_SIZE_X, MAP_SIZE_Z
			end,
			GetModOptions = function()
				local encoded = {}
				for key, json in pairs(modoptions) do
					encoded[key] = base64.Encode(VFS.ZlibCompress(json))
				end

				return encoded
			end,
			GetGameRulesParam = function(name)
				return rulesParams and rulesParams[name]
			end,
		},
	})
end

-- Freshly included every time: the library caches its parse for the life of the module.
local function load(numAllyTeams, modoptions)
	local lib = SpecEnv.include(makeEnv(numAllyTeams, modoptions), MODULE_PATH)

	return lib, lib.ParseBoxes()
end

describe("startbox_utilities", function()
	describe("an arrangement that covers every allyteam", function()
		it("gives every allyteam its own box", function()
			local _, config, source, explicit =
				load(5, { mapmetadata_startboxes_set = set({ { "5", evenArrangement(5) } }) })

			assert.are.equal("modoption_set", source)
			assert.is_true(explicit)
			for allyTeamID = 0, 4 do
				assert.is_not_nil(config[allyTeamID])
				assert.is_nil(config[allyTeamID].wholeMap)
			end
		end)
	end)

	describe("an arrangement smaller than the allyteam count", function()
		it("leaves the arranged allyteams alone", function()
			local _, config = load(5, { mapmetadata_startboxes_set = SHORT_SET })

			for allyTeamID = 0, 3 do
				assert.is_nil(config[allyTeamID].wholeMap)
			end
		end)

		it("gives the unarranged allyteam the whole map", function()
			local lib, config = load(5, { mapmetadata_startboxes_set = SHORT_SET })

			assert.is_true(config[4].wholeMap)
			assert.are.equal(1, #config[4].boxes)

			local xmin, zmin, xmax, zmax = lib.GetBounds(4)
			assert.are.equal(0, xmin)
			assert.are.equal(0, zmin)
			assert.are.equal(MAP_SIZE_X, xmax)
			assert.are.equal(MAP_SIZE_Z - 1, zmax)
		end)

		it("counts a whole-map box as no box at all", function()
			local lib = load(5, { mapmetadata_startboxes_set = SHORT_SET })

			assert.is_true(lib.HasStartbox(0))
			assert.is_false(lib.HasStartbox(4))
		end)

		it("puts nowhere out of bounds for the unarranged allyteam", function()
			local lib = load(5, { mapmetadata_startboxes_set = SHORT_SET })

			assert.is_true(lib.IsInside(4, 10, 10))
			assert.is_true(lib.IsInside(4, MAP_SIZE_X - 10, MAP_SIZE_Z - 10))
			assert.is_false(lib.IsInside(0, MAP_SIZE_X - 10, MAP_SIZE_Z - 10))
		end)

		it("skips the gaia allyteam", function()
			local _, config = load(5, { mapmetadata_startboxes_set = SHORT_SET })

			assert.is_nil(config[GAIA_ALLY_TEAM_ID])
		end)
	end)

	describe("the FFA start box shuffle", function()
		local RAPTOR_ALLY_TEAM_ID = 3
		local SHUFFLED = { [0] = 2, [1] = 0, [2] = 1 }

		local function loadShuffled()
			local rulesParams = {}
			local env = makeEnv(4, { mapmetadata_startboxes_set = SHORT_SET }, rulesParams)
			local lib = SpecEnv.include(env, MODULE_PATH)
			for allyTeamID, boxID in pairs(SHUFFLED) do
				rulesParams[lib.SHUFFLED_BOX_PARAM .. allyTeamID] = boxID
			end

			return lib
		end

		-- evenArrangement places box N at N quarters of the map width.
		local function boxOf(lib, allyTeamID)
			return lib.GetBounds(allyTeamID) / (MAP_SIZE_X / 4)
		end

		it("gives every allyteam the published box", function()
			local lib = loadShuffled()

			for allyTeamID, boxID in pairs(SHUFFLED) do
				assert.are.equal(boxID, boxOf(lib, allyTeamID))
			end
			local parsed = lib.ParseBoxes()
			assert.are.same(lib.GetConfig(), parsed)
		end)

		it("leaves an allyteam without a published box alone", function()
			assert.are.equal(3, boxOf(loadShuffled(), RAPTOR_ALLY_TEAM_ID))
		end)

		it("moves nothing when no shuffle is published", function()
			local lib = load(4, { mapmetadata_startboxes_set = SHORT_SET })

			for allyTeamID = 0, 3 do
				assert.are.equal(allyTeamID, boxOf(lib, allyTeamID))
			end
		end)
	end)

	describe("no arrangement at all", function()
		it("keeps the hardcoded fallback to two boxes", function()
			local _, config, source, explicit = load(5, {})

			assert.are.equal("fallback", source)
			assert.is_false(explicit)
			assert.is_not_nil(config[0])
			assert.is_not_nil(config[1])
			assert.is_nil(config[2])
		end)
	end)
end)

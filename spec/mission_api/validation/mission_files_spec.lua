---
--- Validates the test mission files.
---

local V = require("mission_api.validation.validation_spec_helper")
local lfs = require("lfs")

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")

local missionDirectory = "singleplayer/mission-api-tests/"

--- validation_test.lua is deliberately full of errors, so it is checked separately.
local invalidMission = "validation_test.lua"

--- Def name lookups accept any name because the real UnitDefs are not available here;
--- each unit can carry any other.
local function mockDefNames()
	local anyDefName = setmetatable({}, {
		__index = function()
			return { id = 1 }
		end,
	})
	V.env.UnitDefNames = setmetatable({}, {
		__index = function()
			return {
				id = 1,
				xsize = 2,
				mass = 1,
				isTransport = true,
				transportCapacity = 100,
				transportSize = 100,
				transportMass = 100,
			}
		end,
	})
	V.env.FeatureDefNames = anyDefName
	V.env.WeaponDefNames = anyDefName
end

--- The engine CMD table maps both ways: name -> id and id -> name.
local function mockCommands()
	V.env.CMD = {}
	for index, name in ipairs({
		"STOP",
		"MOVE",
		"PATROL",
		"FIGHT",
		"ATTACK",
		"AREA_ATTACK",
		"GUARD",
		"RECLAIM",
		"REPAIR",
		"RESTORE",
		"RESURRECT",
		"CAPTURE",
		"DGUN",
		"SELFD",
		"CLOAK",
		"ONOFF",
		"FIRE_STATE",
		"MOVE_STATE",
		"LOAD_UNITS",
		"UNLOAD_UNITS",
		"INTERNAL",
		"GATHERWAIT",
	}) do
		V.env.CMD[name] = index
		V.env.CMD[index] = name
	end
	-- The ANY/BUILD qualifiers used by the Command parameter type, per common/constants.lua.
	V.env.CMD.ANY = "a"
	V.env.CMD.a = "ANY"
	V.env.CMD.BUILD = "b"
	V.env.CMD.b = "BUILD"
	-- The state values mission files name.
	for name, value in pairs({
		MOVESTATE_HOLDPOS = 0,
		MOVESTATE_MANEUVER = 1,
		MOVESTATE_ROAM = 2,
		FIRESTATE_HOLDFIRE = 0,
		FIRESTATE_RETURNFIRE = 1,
		FIRESTATE_FIREATWILL = 2,
		FIRESTATE_FIREATNEUTRAL = 3,
	}) do
		V.env.CMD[name] = value
	end
	V.env.GameCMD = { AREA_ATTACK_GROUND = 100, [100] = "AREA_ATTACK_GROUND" }
end

-- Sound file validation reads the .wav header through these, which spec_helper does not mock.
V.env.VFS.LoadFile = V.env.VFS.LoadFile
	or function(path)
		local file = io.open(path, "rb")
		if not file then
			return nil
		end
		local data = file:read("*a")
		file:close()
		return data
	end
V.env.VFS.UnpackU16 = V.env.VFS.UnpackU16
	or function(bytes)
		local b1, b2 = bytes:byte(1, 2)
		return b1 + b2 * 256
	end
V.env.VFS.UnpackU32 = V.env.VFS.UnpackU32
	or function(bytes)
		local b1, b2, b3, b4 = bytes:byte(1, 4)
		return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	end

local function getMissionFileNames()
	local fileNames = {}
	for fileName in lfs.dir(missionDirectory) do
		if fileName:match("%.lua$") then
			fileNames[#fileNames + 1] = fileName
		end
	end
	table.sort(fileNames)
	return fileNames
end

local function validateMissionFile(fileName)
	-- Mission files read the definitions from GG when they are included.
	MissionApiBuilder.new()
		:WithActionDefinitions(V.definitions.ActionDefinitions)
		:WithConditionDefinitions(V.definitions.ConditionDefinitions)
		:Install()
	-- As for a mission started with no options in its startscript.
	GG["MissionAPI"].Options = {}

	local mission = V.env.VFS.Include(missionDirectory .. fileName)
	-- As api_missions.lua sets them before it validates, with no saved values.
	V.missionAPI().Variables = V.missionAPI().Modules.Variables
		.GetStartingValues(mission.Variables, mission.PersistentVariables, {})
	return V.validate(mission)
end

describe("mission_api mission files", function()
	local fileNames = getMissionFileNames()

	before_each(function()
		V.mockEngineGlobals()
		mockDefNames()
		mockCommands()
		V.env.Spring.GetAllyTeamList = function()
			return { 0, 1 }
		end
		-- The named teams of tools/StartScripts/startscript_mission_api_test_quicksilver.txt, neither run by an AI,
		-- and Gaia's team after them.
		V.missionAPI().Teams = { player = 0, enemy = 1, gaia = 4, [0] = "player", [1] = "enemy", [4] = "gaia" }
		V.missionAPI().Alliances = { players = 0, enemies = 1, [0] = "players", [1] = "enemies" }
		V.missionAPI().DummyTeams = { [0] = 2, [1] = 3 }
		V.env.Spring.GetTeamInfo = function(teamID)
			return teamID, 0, false, false
		end
		-- The campaign AI missions run with startscript_mission_api_campaign_ai_quicksilver.txt, where an AI runs the enemy.
		V.env.Spring.GetAIInfo = function(teamID)
			if teamID == 1 then
				return 0, "Enemy", 0
			end
		end
	end)

	it("finds the mission files", function()
		assert.is_true(#fileNames > 0)
		assert.is_true(table.contains(fileNames, invalidMission))
	end)

	for _, fileName in ipairs(fileNames) do
		if fileName ~= invalidMission then
			-- Warnings are allowed:
			it(fileName .. " passes validation", function()
				local result = validateMissionFile(fileName)

				assert.are.same({}, result.errors)
				assert.is_true(result.ok)
			end)
		end
	end

	it(invalidMission .. " fails validation, since it exercises the error cases", function()
		local result = validateMissionFile(invalidMission)

		assert.is_false(result.ok)
		assert.is_true(#result.errors > 0)
		assert.is_true(#result.warnings > 0)

		-- An unexpected error means validation aborted early instead of reporting.
		V.assertNoMessageContaining(result, "Validation failed unexpectedly")
	end)
end)

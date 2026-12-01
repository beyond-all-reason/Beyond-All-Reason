local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- unit_query.lua keeps the engine calls it makes at load, so the stubs read these tables instead.
local unitDefIDs = {}
local unitTeams = {}
env.Spring.GetUnitDefID = function(unitID)
	return unitDefIDs[unitID]
end
env.Spring.GetUnitTeam = function(unitID)
	return unitTeams[unitID]
end
env.UnitDefNames = { armpw = { id = 1 }, armcom = { id = 2 } }

describe("mission_api.unit_query", function()
	local missionApi, unitQuery ---@type table, table

	before_each(function()
		missionApi = MissionApiBuilder.new():WithTrackedUnit("commander", 100):Install(env)
		unitQuery = missionApi.Modules.UnitQuery
		unitDefIDs[100], unitTeams[100] = 2, 0
		unitDefIDs[101], unitTeams[101] = 1, 0
	end)

	after_each(function()
		missionApi.nameOfUnitBeingSpawned = nil
		missionApi.unitIDBeingSpawned = nil
	end)

	describe("IsUnitIncluded", function()
		it("matches a unit that meets every criterion", function()
			local unitFilter = { unitName = "commander", unitDefName = { [2] = true }, teamName = 0 }
			assert.is_true(unitQuery.IsUnitIncluded(100, { includeUnit = unitFilter }))
		end)

		it("matches on a team alone", function()
			assert.is_true(unitQuery.IsUnitIncluded(101, { includeUnit = { teamName = 0 } }))
			assert.is_false(unitQuery.IsUnitIncluded(101, { includeUnit = { teamName = 1 } }))
		end)

		it("rejects a unit without the name", function()
			assert.is_false(unitQuery.IsUnitIncluded(101, { includeUnit = { unitName = "commander" } }))
		end)

		it("rejects a unit of another unit def", function()
			assert.is_false(
				unitQuery.IsUnitIncluded(
					100,
					{ includeUnit = { unitName = "commander", unitDefName = { [1] = true } } }
				)
			)
		end)

		it("rejects a unit on another team, though it meets the other criteria", function()
			assert.is_false(unitQuery.IsUnitIncluded(100, { includeUnit = { unitName = "commander", teamName = 1 } }))
		end)

		it("treats a unit being spawned as having its loadout name", function()
			missionApi.nameOfUnitBeingSpawned = "pawn"
			missionApi.unitIDBeingSpawned = 101
			assert.is_true(unitQuery.IsUnitIncluded(101, { includeUnit = { unitName = "pawn" } }))
		end)

		it("treats no other unit as having the loadout name while one is spawned", function()
			missionApi.nameOfUnitBeingSpawned = "pawn"
			missionApi.unitIDBeingSpawned = 101
			assert.is_false(unitQuery.IsUnitIncluded(100, { includeUnit = { unitName = "pawn" } }))
		end)
	end)

	describe("with a dummy team", function()
		-- Teams 0 and 7 are in alliance 0, team 7 its dummy team; team 1 is alone in alliance 1.
		local TEAMS_OF_ALLIANCE = { [0] = { 0, 7 }, [1] = { 1 } }
		local UNITS_OF_TEAM = { [0] = { 100, 101 }, [1] = { 300 }, [7] = { 200 } }
		local springBefore

		before_each(function()
			springBefore = {
				GetAllyTeamList = env.Spring.GetAllyTeamList,
				GetTeamList = env.Spring.GetTeamList,
				GetTeamUnits = env.Spring.GetTeamUnits,
				GetTeamUnitsByDefs = env.Spring.GetTeamUnitsByDefs,
			}
			env.Spring.GetAllyTeamList = function()
				return { 0, 1 }
			end
			env.Spring.GetTeamList = function(allyTeamID)
				return allyTeamID and TEAMS_OF_ALLIANCE[allyTeamID] or { 0, 1, 7 }
			end
			env.Spring.GetTeamUnits = function(teamID)
				return UNITS_OF_TEAM[teamID]
			end
			env.Spring.GetTeamUnitsByDefs = function(teamID)
				return UNITS_OF_TEAM[teamID]
			end
			unitDefIDs[200], unitTeams[200] = 1, 7
			unitDefIDs[300], unitTeams[300] = 1, 1

			missionApi = MissionApiBuilder.new():WithDummyTeam(0, 7):Install(env)
			unitQuery = missionApi.Modules.UnitQuery
		end)

		after_each(function()
			for name, stub in pairs(springBefore) do
				env.Spring[name] = stub
			end
		end)

		it("includes no unit on the dummy team, with or without a filter", function()
			assert.is_false(unitQuery.IsUnitIncluded(200, {}))
			assert.is_false(unitQuery.IsUnitIncluded(200, { includeUnit = { allianceName = 0 } }))
		end)

		it("includes no unit whose team the caller gives as the dummy team", function()
			assert.is_false(unitQuery.IsUnitIncluded(101, {}, 1, 7))
		end)

		it("still includes the units of every other team", function()
			assert.is_true(unitQuery.IsUnitIncluded(101, {}))
			assert.is_true(unitQuery.IsUnitIncluded(101, { includeUnit = { allianceName = 0 } }))
		end)

		it("lists an alliance's units without its dummy team's", function()
			assert.are.same({ 100, 101 }, unitQuery.GetIncludedUnits({ includeUnit = { allianceName = 0 } }))
		end)

		it("lists every team's units without the dummy team's", function()
			assert.are.same({ 100, 101, 300 }, unitQuery.GetIncludedUnits({ includeUnit = {} }))
		end)

		it("matches a unit def on every team but the dummy team", function()
			assert.are.same({ 100, 101, 300 }, unitQuery.GetMatchingUnits(nil, "armpw"))
		end)

		it("tells a unit on the dummy team from the others", function()
			assert.is_true(unitQuery.IsOnDummyTeam(200))
			assert.is_false(unitQuery.IsOnDummyTeam(101))
		end)

		it("takes the dummy team's units out of a list, in order", function()
			assert.are.same({ 300, 100 }, unitQuery.WithoutDummyTeamUnits({ 300, 200, 100 }))
		end)
	end)

	describe("without a dummy team", function()
		it("hands a list back as it is", function()
			local unitIDs = { 100, 101 }
			assert.are.equal(unitIDs, unitQuery.WithoutDummyTeamUnits(unitIDs))
		end)

		it("has no unit on a dummy team", function()
			assert.is_false(unitQuery.IsOnDummyTeam(101))
		end)
	end)
end)

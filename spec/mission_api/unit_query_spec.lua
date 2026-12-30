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

	describe("with a sight unit", function()
		-- Teams 0 and 7 are in alliance 0, team 7 its dummy team, holding sight unit 200; team 1 is alone in alliance 1.
		local TEAMS_OF_ALLIANCE = { [0] = { 0, 7 }, [1] = { 1 } }
		local UNITS_OF_TEAM = { [0] = { 100, 101 }, [1] = { 300 }, [7] = { 200, 201 } }
		local SIGHT_UNIT_DEF_ID = MissionSpecEnv.SIGHT_UNIT_DEF_ID
		local springBefore = {}

		before_each(function()
			springBefore = {
				GetAllyTeamList = env.Spring.GetAllyTeamList,
				GetTeamList = env.Spring.GetTeamList,
				GetTeamUnits = env.Spring.GetTeamUnits,
				GetTeamUnitsByDefs = env.Spring.GetTeamUnitsByDefs,
				GetTeamUnitDefCount = env.Spring.GetTeamUnitDefCount,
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
			local function unitsOfDef(teamID, unitDefID)
				local wantedDefIDs = type(unitDefID) == "table" and unitDefID or { unitDefID }
				local units = {}
				for _, unitID in ipairs(UNITS_OF_TEAM[teamID]) do
					if table.contains(wantedDefIDs, unitDefIDs[unitID]) then
						units[#units + 1] = unitID
					end
				end
				return units
			end
			env.Spring.GetTeamUnitsByDefs = unitsOfDef
			env.Spring.GetTeamUnitDefCount = function(teamID, unitDefID)
				return #unitsOfDef(teamID, unitDefID)
			end
			unitDefIDs[200], unitTeams[200] = SIGHT_UNIT_DEF_ID, 7
			unitDefIDs[201], unitTeams[201] = 1, 7
			unitDefIDs[300], unitTeams[300] = 1, 1
		end)

		after_each(function()
			for name, stub in pairs(springBefore) do
				env.Spring[name] = stub
			end
			env.UnitDefNames.vision_grant = nil
			unitDefIDs = {}
		end)

		it("is never included, with or without a filter", function()
			assert.is_false(unitQuery.IsUnitIncluded(200, {}, SIGHT_UNIT_DEF_ID, 7))
			assert.is_false(unitQuery.IsUnitIncluded(200, { includeUnit = { teamName = 7 } }, SIGHT_UNIT_DEF_ID))
		end)

		it("leaves the other units on its dummy team included", function()
			assert.is_true(unitQuery.IsUnitIncluded(201, { includeUnit = { teamName = 7 } }))
			assert.is_true(unitQuery.IsUnitIncluded(201, {}, 1, 7))
		end)

		it("is left out of an alliance's units, its team-mates kept", function()
			assert.are.same({ 100, 101, 201 }, unitQuery.GetIncludedUnits({ includeUnit = { allianceName = 0 } }))
		end)

		it("is left out of every team's units", function()
			assert.are.same({ 100, 101, 300, 201 }, unitQuery.GetIncludedUnits({ includeUnit = {} }))
		end)

		it("matches a unit def on every team, the dummy team too", function()
			assert.are.same({ 101, 201, 300 }, unitQuery.GetMatchingUnits(nil, "armpw"))
		end)

		it("is not matched by its own unit def", function()
			env.UnitDefNames.vision_grant = { id = SIGHT_UNIT_DEF_ID }

			assert.are.same({}, unitQuery.GetMatchingUnits(nil, "vision_grant"))
			assert.are.same({}, unitQuery.GetMatchingUnits(nil, "vision_grant", 7))
			assert.are.same(
				{},
				unitQuery.GetIncludedUnits({ includeUnit = { unitDefName = { [SIGHT_UNIT_DEF_ID] = true } } })
			)
		end)

		it("is taken out of a list of units, the list kept in order", function()
			assert.are.same({ 100, 201, 300 }, unitQuery.RemoveSightUnits({ 100, 200, 201, 300 }))
		end)

		it("is taken out of a list without looking up the units known to be none", function()
			local lookedUp = {}
			unitDefIDs = setmetatable({}, {
				__index = function(_, unitID)
					lookedUp[#lookedUp + 1] = unitID
					return unitID == 200 and SIGHT_UNIT_DEF_ID or 1
				end,
			})

			assert.are.same({ 100, 201 }, unitQuery.RemoveSightUnits({ 100, 200, 201 }, { [100] = true }))
			assert.are.same({ 200, 201 }, lookedUp)
		end)
	end)
end)

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/campaign_ai/squad_settings.lua")
local setSquadRetreatThreshold = actions[1]
local setSquadGatherPoint = actions[2]
local setSquadTarget = actions[3]
local setSquadEscort = actions[4]
local setSquadRoute = actions[5]
local setSquadPatrol = actions[6]
local setSquadRegatherDelay = actions[7]
local setSquadGroupRange = actions[8]

local summarizeSchema = require("mission_api.schema_spec_helper")

local TEAM_ID = 3
local ALLY_TEAM_ID = 4
local OTHER_TEAM_ID = 5

describe("mission_api.actions.squad_settings", function()
	local squads ---@type table
	local sent ---@type table[]
	local logged ---@type string[]
	local unitTeams ---@type table<integer, integer>

	local function assembledSquad(squadName)
		local squadID = squads.Define(squadName, TEAM_ID)
		squads.Assemble(TEAM_ID, squadID)
		return squadID
	end

	before_each(function()
		squads = MissionSpecEnv.include(env, "luarules/mission_api/squads.lua")
		MissionApiBuilder.new()
			:WithModule("Squads", squads)
			:WithTrackedUnit("convoy", 202)
			:WithTrackedUnit("convoy", 201)
			:Install()

		logged = {}
		unitTeams = { [201] = TEAM_ID, [202] = TEAM_ID }
		env.Spring.Log = function(_, _, message)
			logged[#logged + 1] = message
		end
		env.Spring.GetUnitTeam = function(unitID)
			return unitTeams[unitID]
		end
		env.Spring.AreTeamsAllied = function(teamID, otherTeamID)
			return teamID ~= OTHER_TEAM_ID and otherTeamID ~= OTHER_TEAM_ID
		end

		sent = {}
		GG.CampaignAI = {
			SetSquadRetreat = function(...)
				sent[#sent + 1] = { "retreat", ... }
			end,
			SetSquadGatherPoint = function(...)
				sent[#sent + 1] = { "gather point", ... }
			end,
			SetSquadTarget = function(...)
				sent[#sent + 1] = { "target", ... }
			end,
			SetSquadEscort = function(...)
				sent[#sent + 1] = { "escort", ... }
			end,
			SetSquadRoute = function(...)
				sent[#sent + 1] = { "route", ... }
			end,
			SetSquadPatrol = function(...)
				sent[#sent + 1] = { "patrol", ... }
			end,
			SetSquadRegatherDelay = function(...)
				sent[#sent + 1] = { "regather delay", ... }
			end,
			SetSquadGroupRange = function(...)
				sent[#sent + 1] = { "group range", ... }
			end,
		}
	end)

	after_each(function()
		GG.CampaignAI = nil
	end)

	describe("SetSquadRetreatThreshold", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetSquadRetreatThreshold", squadName = "SquadName!", threshold = "Fraction" },
				summarizeSchema(setSquadRetreatThreshold)
			)
		end)

		it("sets the threshold of a squad that is still gathering", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadRetreatThreshold.actionFunction("raiders", 0.3)
			assert.are.same({ { "retreat", squadID, 0.3, false, TEAM_ID } }, sent)
		end)

		it("tells the AI when the squad has its units, which then take the threshold at once", function()
			local squadID = assembledSquad("raiders")
			setSquadRetreatThreshold.actionFunction("raiders", 0)
			assert.are.same({ { "retreat", squadID, 0, true, TEAM_ID } }, sent)
		end)

		it("goes back to the AI's own setting when no threshold is given", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadRetreatThreshold.actionFunction("raiders")
			assert.are.same({ { "retreat", squadID, -1, false, TEAM_ID } }, sent)
		end)

		it("sends nothing for a squad that is not live", function()
			setSquadRetreatThreshold.actionFunction("raiders", 0.3)
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadGatherPoint", function()
		it("declares its type and parameters", function()
			assert.are.same({
				type = "SetSquadGatherPoint",
				squadName = "SquadName!",
				position = "Position",
				gatherRange = "Quantity",
				requiresOneOf = { "position", "gatherRange" },
			}, summarizeSchema(setSquadGatherPoint))
		end)

		it("moves where a squad that is still gathering gathers", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadGatherPoint.actionFunction("raiders", { x = 4300, z = 1600 }, 600)
			assert.are.same({ { "gather point", squadID, 4300, 1600, 600, false, TEAM_ID } }, sent)
		end)

		it("tells the AI when the squad has its units", function()
			local squadID = assembledSquad("raiders")
			setSquadGatherPoint.actionFunction("raiders", { x = 4300, z = 1600 }, 600)
			assert.are.same({ { "gather point", squadID, 4300, 1600, 600, true, TEAM_ID } }, sent)
		end)

		it("keeps the gather range when only a position is given", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadGatherPoint.actionFunction("raiders", { x = 4300, z = 1600 })
			assert.are.same({ { "gather point", squadID, 4300, 1600, nil, false, TEAM_ID } }, sent)
		end)

		it("keeps the position when only a gather range is given", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadGatherPoint.actionFunction("raiders", nil, 600)
			assert.are.same({ { "gather point", squadID, nil, nil, 600, false, TEAM_ID } }, sent)
		end)

		it("sends nothing for a squad that is not live", function()
			setSquadGatherPoint.actionFunction("raiders", { x = 4300, z = 1600 }, 600)
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadTarget", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetSquadTarget", squadName = "SquadName!", unitName = "UnitName!" },
				summarizeSchema(setSquadTarget)
			)
		end)

		it("gives an assembled squad the named unit with the lowest ID as its target", function()
			local squadID = assembledSquad("raiders")
			setSquadTarget.actionFunction("raiders", "convoy")
			assert.are.same({ { "target", squadID, 201, TEAM_ID } }, sent)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			setSquadTarget.actionFunction("raiders", "convoy")
			assert.are.same({}, sent)
		end)

		it("sends nothing for a name no unit has", function()
			assembledSquad("raiders")
			setSquadTarget.actionFunction("raiders", "ghost")
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadEscort", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetSquadEscort", squadName = "SquadName!", unitName = "UnitName!" },
				summarizeSchema(setSquadEscort)
			)
		end)

		it("has an assembled squad escort the named unit with the lowest ID", function()
			local squadID = assembledSquad("raiders")
			setSquadEscort.actionFunction("raiders", "convoy")
			assert.are.same({ { "escort", squadID, 201, TEAM_ID } }, sent)
		end)

		it("has a squad escort a unit of an allied team", function()
			local squadID = assembledSquad("raiders")
			unitTeams[201] = ALLY_TEAM_ID
			setSquadEscort.actionFunction("raiders", "convoy")
			assert.are.same({ { "escort", squadID, 201, TEAM_ID } }, sent)
		end)

		it("sends nothing, with a warning, for a unit that is no ally of the squad", function()
			assembledSquad("raiders")
			unitTeams[201] = OTHER_TEAM_ID
			setSquadEscort.actionFunction("raiders", "convoy")
			assert.are.same({}, sent)
			assert.are.same(
				{ "[Mission API] Squad escorts only a unit of its team or an ally, not convoy: raiders" },
				logged
			)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			setSquadEscort.actionFunction("raiders", "convoy")
			assert.are.same({}, sent)
		end)

		it("sends nothing for a name no unit has", function()
			assembledSquad("raiders")
			setSquadEscort.actionFunction("raiders", "ghost")
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadRoute", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetSquadRoute", squadName = "SquadName!", positions = "Positions!" },
				summarizeSchema(setSquadRoute)
			)
		end)

		it("sends an assembled squad the x and z of each position in order", function()
			local squadID = assembledSquad("raiders")
			setSquadRoute.actionFunction("raiders", { { x = 4300, z = 1600 }, { x = 4500, y = 90, z = 1800 } })
			assert.are.same({ { "route", squadID, { 4300, 1600, 4500, 1800 }, TEAM_ID } }, sent)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			setSquadRoute.actionFunction("raiders", { { x = 4300, z = 1600 }, { x = 4500, z = 1800 } })
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadPatrol", function()
		it("declares its type and parameters", function()
			assert.are.same(
				{ type = "SetSquadPatrol", squadName = "SquadName!", positions = "Positions!" },
				summarizeSchema(setSquadPatrol)
			)
		end)

		it("sends an assembled squad the x and z of each position in order", function()
			local squadID = assembledSquad("raiders")
			setSquadPatrol.actionFunction("raiders", { { x = 4300, z = 1600 }, { x = 4500, y = 90, z = 1800 } })
			assert.are.same({ { "patrol", squadID, { 4300, 1600, 4500, 1800 }, TEAM_ID } }, sent)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			setSquadPatrol.actionFunction("raiders", { { x = 4300, z = 1600 }, { x = 4500, z = 1800 } })
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadRegatherDelay", function()
		it("declares its type and parameters", function()
			assert.are.same({
				type = "SetSquadRegatherDelay",
				squadName = "SquadName!",
				seconds = "Quantity!",
				variance = "Quantity",
			}, summarizeSchema(setSquadRegatherDelay))
		end)

		it("sets the delay and its variance of a squad that is still gathering", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadRegatherDelay.actionFunction("raiders", 20, 5)
			assert.are.same({ { "regather delay", squadID, 20, 5, TEAM_ID } }, sent)
		end)

		it("sets the delay of an assembled squad", function()
			local squadID = assembledSquad("raiders")
			setSquadRegatherDelay.actionFunction("raiders", 20, 5)
			assert.are.same({ { "regather delay", squadID, 20, 5, TEAM_ID } }, sent)
		end)

		it("waits exactly the delay when no variance is given", function()
			local squadID = squads.Define("raiders", TEAM_ID)
			setSquadRegatherDelay.actionFunction("raiders", 20)
			assert.are.same({ { "regather delay", squadID, 20, 0, TEAM_ID } }, sent)
		end)

		it("sends nothing for a squad that is not live", function()
			setSquadRegatherDelay.actionFunction("raiders", 20, 5)
			assert.are.same({}, sent)
		end)
	end)

	describe("SetSquadGroupRange", function()
		it("declares its type and parameters, the range a distance", function()
			assert.are.same(
				{ type = "SetSquadGroupRange", squadName = "SquadName!", range = "PositiveQuantity" },
				summarizeSchema(setSquadGroupRange)
			)
		end)

		it("sends an assembled squad the range as given", function()
			local squadID = assembledSquad("raiders")
			setSquadGroupRange.actionFunction("raiders", 300)
			assert.are.same({ { "group range", squadID, 300, TEAM_ID } }, sent)
		end)

		it("hands the range back to the AI when none is given", function()
			local squadID = assembledSquad("raiders")
			setSquadGroupRange.actionFunction("raiders")
			assert.are.same({ { "group range", squadID, -1, TEAM_ID } }, sent)
		end)

		it("sends nothing to a squad that is still gathering", function()
			squads.Define("raiders", TEAM_ID)
			setSquadGroupRange.actionFunction("raiders", 300)
			assert.are.same({}, sent)
		end)
	end)
end)

local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local env = MissionSpecEnv.new()

local PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM = 0, 7
local position = { x = 1000, y = 50, z = 2000 }

-- Every call GG.Sight received; Add gives no grant while atUnitLimit is set.
local sightCalls, nextGrantID, atUnitLimit = {}, 0, false
local sightBefore = env.GG.Sight
local sight = {
	UnitDefID = sightBefore.UnitDefID,
	Add = function(...)
		sightCalls[#sightCalls + 1] = { "Add", ... }
		if atUnitLimit then
			return nil
		end
		nextGrantID = nextGrantID + 1
		return nextGrantID
	end,
	Remove = function(...)
		sightCalls[#sightCalls + 1] = { "Remove", ... }
	end,
}

-- The action file keeps the tables it finds at load, and every Install() refills those same tables.
MissionApiBuilder.new():WithDummyTeam(PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM):Install()
local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/map/reveal_location.lua")

local function actionOf(actionType)
	for _, action in ipairs(actions) do
		if action.type == actionType then
			return action
		end
	end
end
local revealLocation = actionOf("RevealLocation").actionFunction
local unrevealLocation = actionOf("UnrevealLocation").actionFunction

describe("mission_api.actions.reveal_location", function()
	---@type { revealNames: table<string, integer> }
	local missionApi

	before_each(function()
		missionApi = MissionApiBuilder.new():WithDummyTeam(PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM):Install()
		sightCalls, nextGrantID, atUnitLimit = {}, 0, false
		env.GG.Sight = sight
	end)

	after_each(function()
		env.GG.Sight = sightBefore
	end)

	it("declares RevealLocation with a required alliance and an optional duration, both above 0", function()
		assert.are.same({
			type = "RevealLocation",
			revealName = "RevealName!",
			position = "Position!",
			radius = "PositiveQuantity!",
			allianceName = "AllianceName!",
			duration = "PositiveQuantity",
		}, summarizeSchema(actionOf("RevealLocation")))
	end)

	it("declares UnrevealLocation by reveal name", function()
		assert.are.same({
			type = "UnrevealLocation",
			revealName = "RevealName!",
		}, summarizeSchema(actionOf("UnrevealLocation")))
	end)

	describe("RevealLocation", function()
		it("reveals the position through the alliance's dummy team", function()
			revealLocation("cache", position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.same({ { "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300, 10 } }, sightCalls)
		end)

		it("keeps the grant under its name", function()
			revealLocation("cache", position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.equal(1, missionApi.revealNames.cache)
		end)

		it("replaces a reveal under the same name", function()
			revealLocation("cache", position, 300, PLAYERS_ALLIANCE)
			revealLocation("cache", position, 500, PLAYERS_ALLIANCE)

			assert.are.same({
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300 },
				{ "Remove", 1 },
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 500 },
			}, sightCalls)
			assert.are.equal(2, missionApi.revealNames.cache)
		end)

		it("keeps no name when the dummy team takes no sight unit", function()
			atUnitLimit = true

			revealLocation("cache", position, 300, PLAYERS_ALLIANCE)

			assert.is_nil(next(missionApi.revealNames))
		end)

		it("reveals nothing for an alliance without a dummy team", function()
			revealLocation("cache", position, 300, PLAYERS_ALLIANCE + 1)

			assert.are.same({}, sightCalls)
			assert.is_nil(missionApi.revealNames.cache)
		end)
	end)

	describe("UnrevealLocation", function()
		it("removes the named reveal and forgets its name", function()
			revealLocation("cache", position, 300, PLAYERS_ALLIANCE)
			revealLocation("depot", position, 300, PLAYERS_ALLIANCE)

			unrevealLocation("depot")

			assert.are.same({ "Remove", 2 }, sightCalls[#sightCalls])
			assert.is_nil(missionApi.revealNames.depot)
			assert.are.equal(1, missionApi.revealNames.cache)
		end)

		it("does nothing for a name with no reveal", function()
			unrevealLocation("cache")

			assert.are.same({}, sightCalls)
		end)
	end)
end)

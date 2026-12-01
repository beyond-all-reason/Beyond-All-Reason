local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local env = MissionSpecEnv.new()

-- Action files read GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/map/vision.lua")
local function actionOf(actionType)
	for _, action in ipairs(actions) do
		if action.type == actionType then
			return action
		end
	end
end
local grantVision = actionOf("GrantVision").actionFunction
local removeVision = actionOf("RemoveVision").actionFunction

local PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM = 0, 7
local position = { x = 1000, y = 50, z = 2000 }

describe("mission_api.actions.vision", function()
	---@type { visionGrants: table<string, integer> }
	local missionApi
	-- Every call GG.Sight received, and every log line.
	local grantCalls, logged
	local nextGrantID, atUnitLimit
	local sightBefore, logBefore

	before_each(function()
		missionApi = MissionApiBuilder.new():WithDummyTeam(PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM):Install()
		grantCalls, logged = {}, {}
		nextGrantID, atUnitLimit = 0, false
		sightBefore, logBefore = env.GG.Sight, env.Spring.Log
		env.GG.Sight = {
			Add = function(...)
				grantCalls[#grantCalls + 1] = { "Add", ... }
				if atUnitLimit then
					return nil
				end
				nextGrantID = nextGrantID + 1
				return nextGrantID
			end,
			Remove = function(...)
				grantCalls[#grantCalls + 1] = { "Remove", ... }
			end,
		}
		env.Spring.Log = function(...)
			logged[#logged + 1] = { ... }
		end
	end)

	after_each(function()
		env.GG.Sight, env.Spring.Log = sightBefore, logBefore
	end)

	it("declares GrantVision with a required alliance and an optional duration", function()
		assert.are.same({
			type = "GrantVision",
			visionName = "String!",
			position = "Position!",
			radius = "Quantity!",
			allianceName = "AllianceName!",
			duration = "Quantity",
		}, summarizeSchema(actionOf("GrantVision")))
	end)

	it("declares RemoveVision by vision name", function()
		assert.are.same({
			type = "RemoveVision",
			visionName = "String!",
		}, summarizeSchema(actionOf("RemoveVision")))
	end)

	describe("GrantVision", function()
		it("grants sight at the position through the alliance's dummy team", function()
			grantVision("cache", position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.same({ { "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300, 10 } }, grantCalls)
		end)

		it("keeps the grant under its name", function()
			grantVision("cache", position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.equal(1, missionApi.visionGrants.cache)
		end)

		it("replaces a grant under the same name", function()
			grantVision("cache", position, 300, PLAYERS_ALLIANCE)
			grantVision("cache", position, 500, PLAYERS_ALLIANCE)

			assert.are.same({
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300 },
				{ "Remove", 1 },
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 500 },
			}, grantCalls)
			assert.are.equal(2, missionApi.visionGrants.cache)
		end)

		it("warns and keeps no name when no sight could be granted", function()
			atUnitLimit = true

			grantVision("cache", position, 300, PLAYERS_ALLIANCE)

			assert.are.equal(1, #logged)
			assert.are.equal(LOG.WARNING, logged[1][2])
			assert.is_truthy(logged[1][3]:find("no sight for cache", 1, true))
			assert.is_nil(missionApi.visionGrants.cache)
		end)

		it("warns and keeps no name without GG.Sight", function()
			env.GG.Sight = nil

			grantVision("cache", position, 300, PLAYERS_ALLIANCE)

			assert.are.equal(1, #logged)
			assert.is_truthy(logged[1][3]:find("no sight for cache", 1, true))
			assert.is_nil(missionApi.visionGrants.cache)
		end)

		it("warns and grants nothing for an alliance without a dummy team", function()
			grantVision("cache", position, 300, PLAYERS_ALLIANCE + 1)

			assert.are.same({}, grantCalls)
			assert.are.equal(1, #logged)
			assert.is_nil(missionApi.visionGrants.cache)
		end)
	end)

	describe("RemoveVision", function()
		it("removes the named grant and forgets its name", function()
			grantVision("cache", position, 300, PLAYERS_ALLIANCE)
			grantVision("depot", position, 300, PLAYERS_ALLIANCE)

			removeVision("depot")

			assert.are.same({ "Remove", 2 }, grantCalls[#grantCalls])
			assert.is_nil(missionApi.visionGrants.depot)
			assert.are.equal(1, missionApi.visionGrants.cache)
		end)

		it("does nothing for a name with no grant", function()
			removeVision("cache")

			assert.are.same({}, grantCalls)
		end)
	end)
end)

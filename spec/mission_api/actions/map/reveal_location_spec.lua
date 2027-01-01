local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")
local summarizeSchema = require("mission_api.schema_spec_helper")

local env = MissionSpecEnv.new()

local PLAYERS_ALLIANCE, PLAYERS_DUMMY_TEAM = 0, 7
local position = { x = 1000, y = 50, z = 2000 }

-- Every call GG.Sight received; Add gives no grant while atUnitLimit is set.
local sightCalls, nextGrantID, atUnitLimit = {}, 0, false
local follows = {} ---@type table<integer, fun(): number?, number?>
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
	Follow = function(grantID, getPosition)
		follows[grantID] = getPosition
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
		follows = {}
		env.GG.Sight = sight
	end)

	after_each(function()
		env.GG.Sight = sightBefore
	end)

	it("declares RevealLocation with a unit name or a position, and a radius and duration above 0", function()
		assert.are.same({
			type = "RevealLocation",
			revealName = "RevealName!",
			unitName = "UnitName",
			position = "Position",
			radius = "PositiveQuantity!",
			allianceName = "AllianceName!",
			duration = "PositiveQuantity",
			requiresOneOf = { "unitName", "position" },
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
			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.same({ { "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300, 10 } }, sightCalls)
		end)

		it("keeps the grant under its name", function()
			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE, 10)

			assert.are.equal(1, missionApi.revealNames.cache)
		end)

		it("replaces a reveal under the same name", function()
			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE)
			revealLocation("cache", nil, position, 500, PLAYERS_ALLIANCE)

			assert.are.same({
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300 },
				{ "Remove", 1 },
				{ "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 500 },
			}, sightCalls)
			assert.are.equal(2, missionApi.revealNames.cache)
		end)

		it("keeps no name when the dummy team takes no sight unit", function()
			atUnitLimit = true

			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE)

			assert.is_nil(next(missionApi.revealNames))
		end)

		it("reveals nothing for an alliance without a dummy team", function()
			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE + 1)

			assert.are.same({}, sightCalls)
			assert.is_nil(missionApi.revealNames.cache)
		end)
	end)

	describe("RevealLocation on a unit name", function()
		local places ---@type table<integer, number[]>
		local centroidBefore, isDeadBefore

		before_each(function()
			places = { [11] = { 100, 200 }, [12] = { 300, 400 } }
			centroidBefore, isDeadBefore = env.Spring.GetUnitArrayCentroid, env.Spring.GetUnitIsDead
			env.Spring.GetUnitIsDead = function(unitID)
				return not places[unitID]
			end
			env.Spring.GetUnitArrayCentroid = function(unitIDs)
				if #unitIDs == 0 then
					return nil, nil, nil
				end
				local x, z = 0.0, 0.0
				for _, unitID in ipairs(unitIDs) do
					local place = assert(places[unitID])
					x, z = x + place[1], z + place[2]
				end
				return x / #unitIDs, 5, z / #unitIDs
			end
			env.GG.MissionAPI.trackedUnitIDs.queen = { [11] = true }
		end)

		after_each(function()
			env.Spring.GetUnitArrayCentroid = centroidBefore
			env.Spring.GetUnitIsDead = isDeadBefore
			env.GG.MissionAPI.trackedUnitIDs.queen = nil
		end)

		it("starts over the unit and follows it", function()
			revealLocation("sight", "queen", nil, 300, PLAYERS_ALLIANCE, 10)

			assert.are.same({ { "Add", PLAYERS_DUMMY_TEAM, 100, 5, 200, 300, 10 } }, sightCalls)
			places[11] = { 400, 600 }
			assert.are.same({ 400, 5, 600 }, { follows[1]() })
		end)

		it("follows the middle of the units still alive", function()
			env.GG.MissionAPI.trackedUnitIDs.queen[12] = true
			revealLocation("sight", "queen", nil, 300, PLAYERS_ALLIANCE)

			assert.are.same({ 200, 5, 300 }, { follows[1]() })
			places[11] = nil
			assert.are.same({ 300, 5, 400 }, { follows[1]() })
			places[12] = nil
			assert.is_nil(follows[1]())
		end)

		it("does not move on to a later unit of the same name", function()
			revealLocation("sight", "queen", nil, 300, PLAYERS_ALLIANCE)
			places[11] = nil
			assert.is_nil(follows[1]())

			places[11], places[12] = { 700, 800 }, { 300, 400 }
			env.GG.MissionAPI.trackedUnitIDs.queen = { [11] = true, [12] = true }
			assert.is_nil(follows[1]())
		end)

		it("keeps the reveal already under its name while no unit has the unit name", function()
			revealLocation("sight", nil, position, 300, PLAYERS_ALLIANCE)
			revealLocation("sight", "nobody", nil, 300, PLAYERS_ALLIANCE)

			assert.are.equal(1, #sightCalls)
			assert.are.equal(1, missionApi.revealNames.sight)
		end)

		it("stays at the position when both are given", function()
			revealLocation("sight", "queen", position, 300, PLAYERS_ALLIANCE)

			assert.are.same({ { "Add", PLAYERS_DUMMY_TEAM, 1000, 50, 2000, 300 } }, sightCalls)
			assert.are.same({}, follows)
		end)

		it("follows nothing when the dummy team takes no sight unit", function()
			atUnitLimit = true
			revealLocation("sight", "queen", nil, 300, PLAYERS_ALLIANCE)

			assert.are.same({}, follows)
			assert.is_nil(missionApi.revealNames.sight)
		end)
	end)

	describe("UnrevealLocation", function()
		it("removes the named reveal and forgets its name", function()
			revealLocation("cache", nil, position, 300, PLAYERS_ALLIANCE)
			revealLocation("depot", nil, position, 300, PLAYERS_ALLIANCE)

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

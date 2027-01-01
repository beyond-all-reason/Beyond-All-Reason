local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

GG["MissionAPI"] = GG["MissionAPI"] or {}
GG["MissionAPI"].Modules = GG["MissionAPI"].Modules or {}
GG["MissionAPI"].Modules.ParameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")

-- Mock tracking; action only calls tracking.TrackUnit at runtime.
local trackedUnitIDs = {}
local trackedUnitNames = {}
GG["MissionAPI"].trackedUnitIDs = trackedUnitIDs
GG["MissionAPI"].trackedUnitNames = trackedUnitNames
GG["MissionAPI"].Modules.Tracking = {
	TrackUnit = function(name, id)
		trackedUnitIDs[name] = trackedUnitIDs[name] or {}
		trackedUnitIDs[name][id] = true
		trackedUnitNames[id] = trackedUnitNames[id] or {}
		trackedUnitNames[id][name] = true
	end,
}

-- Mock Spring unit query functions
env.Spring.GetTeamUnits = function(teamID)
	return {}
end
env.Spring.GetTeamUnitsByDefs = function(teamID, defID)
	return {}
end
env.Spring.GetTeamUnitDefCount = function(teamID, unitDefID)
	local count = 0
	for _, unitID in ipairs(env.Spring.GetTeamUnits(teamID)) do
		if env.Spring.GetUnitDefID(unitID) == unitDefID then
			count = count + 1
		end
	end
	return count
end
env.Spring.GetAllyTeamList = function()
	return {}
end
env.Spring.GetTeamList = function(allyTeamID)
	return {}
end
-- The area queries go through area_tracking.lua, which binds Spring's query functions when it loads.
local unitsInRectangle, unitsInCylinder = {}, {}
env.Spring.GetUnitsInRectangle = function(...)
	return unitsInRectangle
end
env.Spring.GetUnitsInCylinder = function(...)
	return unitsInCylinder
end
-- The units listed here are GG.Sight's hidden units.
local sightUnits = {}
env.Spring.GetUnitDefID = function(unitID)
	return sightUnits[unitID] and env.GG.Sight.UnitDefID or 1
end
GG["MissionAPI"].areaNames = {}
GG["MissionAPI"].areaReshapes = {}
GG["MissionAPI"].Modules.Areas = MissionSpecEnv.include(env, "luarules/mission_api/areas.lua")
GG["MissionAPI"].Modules.UnitQuery = MissionSpecEnv.include(env, "luarules/mission_api/unit_query.lua")
GG["MissionAPI"].Modules.AreaTracking = MissionSpecEnv.include(env, "luarules/mission_api/area_tracking.lua")

local actions = MissionSpecEnv.include(env, "luarules/mission_api/actions/units/name_units.lua")
local action = actions[1]
local summarizeSchema = require("mission_api.schema_spec_helper")

local function clearTracking()
	for k in pairs(trackedUnitIDs) do
		trackedUnitIDs[k] = nil
	end
	for k in pairs(trackedUnitNames) do
		trackedUnitNames[k] = nil
	end
end

describe("mission_api.actions.name_units", function()

	before_each(function()
		clearTracking()
		env.Spring.GetTeamUnits = function()
			return {}
		end
		env.Spring.GetTeamUnitsByDefs = function()
			return {}
		end
		env.Spring.GetAllyTeamList = function()
			return {}
		end
		env.Spring.GetTeamList = function()
			return {}
		end
		unitsInRectangle = {}
		unitsInCylinder = {}
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "NameUnits",
			unitName = "UnitName!",
			teamName = "TeamName",
			unitDefName = "UnitDefNames",
			area = "Area",
			requiresOneOf = { "teamName", "unitDefName", "area" },
		}, summarizeSchema(action))
	end)

	describe("actionFunction - teamID only", function()
		it("tracks all units returned by GetTeamUnits", function()
			env.Spring.GetTeamUnits = function(teamID)
				return { 10, 11, 12 }
			end
			action.actionFunction("bots", 1, nil, nil)
			assert.is_not_nil(trackedUnitIDs["bots"])
			assert.is_true(trackedUnitIDs["bots"][10] == true)
			assert.is_true(trackedUnitIDs["bots"][11] == true)
			assert.is_true(trackedUnitIDs["bots"][12] == true)
		end)

		it("tracks nothing when the team has no units", function()
			env.Spring.GetTeamUnits = function()
				return {}
			end
			action.actionFunction("empty", 1, nil, nil)
			assert.is_nil(trackedUnitIDs["empty"])
		end)
	end)

	describe("actionFunction - unitDefName filter", function()
		it("tracks units matching the unitDefName from all teams when teamID is nil", function()
			env.Spring.GetTeamList = function()
				return { 1, 2 }
			end
			local unitsByTeam = { { 50 }, { 51 } }
			env.Spring.GetTeamUnitsByDefs = function(teamID, defIDs)
				assert.are.same({ 7 }, defIDs)
				return unitsByTeam[teamID]
			end
			action.actionFunction("bots", nil, { [7] = true }, nil)
			assert.is_true(trackedUnitIDs["bots"][50] == true)
			assert.is_true(trackedUnitIDs["bots"][51] == true)
		end)

		it("tracks units by def within a specific team when teamID is also provided", function()
			env.Spring.GetTeamUnitsByDefs = function(teamID, defID)
				return { 100 }
			end
			action.actionFunction("tanks", 2, { [3] = true }, nil)
			assert.is_true(trackedUnitIDs["tanks"][100] == true)
		end)

		it("tracks the units of every type in the list", function()
			local unitsByDef = { [3] = { 100, 101 }, [7] = { 50 }, [9] = { 60 } }
			env.Spring.GetTeamUnitsByDefs = function(_, defIDs)
				local units = {}
				for _, defID in ipairs(defIDs) do
					table.append(units, unitsByDef[defID])
				end
				return units
			end
			action.actionFunction("mixed", 2, { [3] = true, [7] = true }, nil)
			assert.are.same({ [50] = true, [100] = true, [101] = true }, trackedUnitIDs["mixed"])
		end)
	end)

	describe("actionFunction - area filter (rectangle)", function()
		it("tracks units returned by GetUnitsInRectangle", function()
			unitsInRectangle = { 200, 201 }
			local area = { x1 = 0, z1 = 0, x2 = 10, z2 = 10 }
			action.actionFunction("zone", nil, nil, area)
			assert.is_true(trackedUnitIDs["zone"][200] == true)
			assert.is_true(trackedUnitIDs["zone"][201] == true)
		end)
	end)

	describe("actionFunction - a sight unit", function()
		local getTeamUnitsBefore

		before_each(function()
			getTeamUnitsBefore = env.Spring.GetTeamUnits
			sightUnits = { [99] = true }
		end)

		after_each(function()
			env.Spring.GetTeamUnits = getTeamUnitsBefore
			sightUnits = {}
		end)

		it("is left unnamed in an area", function()
			unitsInRectangle = { 20, 99, 21 }

			action.actionFunction("zone", nil, nil, { x1 = 0, z1 = 0, x2 = 10, z2 = 10 })

			assert.are.same({ [20] = true, [21] = true }, trackedUnitIDs.zone)
		end)

		it("is left unnamed on its team, which keeps its other units", function()
			env.Spring.GetTeamUnits = function()
				return { 20, 99 }
			end

			action.actionFunction("dummies", 7, nil, nil)

			assert.are.same({ [20] = true }, trackedUnitIDs.dummies)
		end)

		it("is left unnamed when its unit def is asked for", function()
			env.Spring.GetTeamUnitsByDefs = function(_, defIDs)
				return #defIDs > 0 and { 99 } or {}
			end

			action.actionFunction("sights", 7, { [env.GG.Sight.UnitDefID] = true }, nil)

			assert.is_nil(trackedUnitIDs.sights)
		end)
	end)

	describe("actionFunction - area filter (circle)", function()
		it("tracks units returned by GetUnitsInCylinder", function()
			unitsInCylinder = { 300 }
			local area = { x = 5, z = 5, radius = 100 }
			action.actionFunction("circle", nil, nil, area)
			assert.is_true(trackedUnitIDs["circle"][300] == true)
		end)
	end)

	describe("actionFunction - unitDefName and area together", function()
		local area = { x1 = 0, z1 = 0, x2 = 10, z2 = 10 }

		it("tracks only the units of the type inside the area", function()
			env.Spring.GetTeamUnitsByDefs = function()
				return { 100, 101 }
			end
			unitsInRectangle = { 101, 200 }
			action.actionFunction("tanks", 2, { [3] = true }, area)
			assert.are.same({ [101] = true }, trackedUnitIDs["tanks"])
		end)

		it("tracks nothing when the area holds none of the type", function()
			env.Spring.GetTeamUnitsByDefs = function()
				return { 100, 101 }
			end
			unitsInRectangle = {}
			action.actionFunction("tanks", 2, { [3] = true }, area)
			assert.is_nil(trackedUnitIDs["tanks"])
		end)

		it("tracks nothing when there are no units of the type", function()
			unitsInRectangle = { 200, 201 }
			action.actionFunction("tanks", 2, { [3] = true }, area)
			assert.is_nil(trackedUnitIDs["tanks"])
		end)
	end)

end)

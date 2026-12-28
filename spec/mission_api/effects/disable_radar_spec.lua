local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

GG["MissionAPI"] = GG["MissionAPI"] or {}
GG["MissionAPI"].Modules = GG["MissionAPI"].Modules or {}

-- One of GG.Sight's hidden units, and how often area tracking asked for a unit's def.
local SIGHT_UNIT = 999
local defLookups = {}
env.Spring.GetUnitDefID = function(unitID)
	defLookups[unitID] = (defLookups[unitID] or 0) + 1
	return unitID == SIGHT_UNIT and env.GG.Sight.UnitDefID or 1
end

local unitsInArea = {}
env.Spring.GetUnitsInCylinder = function()
	return { unpack(unitsInArea) }
end
GG["MissionAPI"].Modules.UnitQuery = MissionSpecEnv.include(env, "luarules/mission_api/unit_query.lua")
local areaTracking = MissionSpecEnv.include(env, "luarules/mission_api/area_tracking.lua")
GG["MissionAPI"].Modules.AreaTracking = areaTracking

local effect = MissionSpecEnv.include(env, "luarules/mission_api/effects/disable_radar.lua")

describe("mission_api.effects.disable_radar", function()
	local AREA = { x = 100, z = 100, radius = 50 }
	local multipliers, createdIDs

	local function create()
		local id = effect.Create(AREA, 1)
		createdIDs[#createdIDs + 1] = id
		return id
	end

	local function hasRadarRemoved(unitID)
		return next(multipliers[unitID] or {}) ~= nil
	end

	before_each(function()
		unitsInArea = {}
		multipliers = {}
		createdIDs = {}
		GG.UnitAttributes.SetUnitModifier = function(unitID, attribute, multiplier, source)
			assert.are.equal("radarRadius", attribute)
			multipliers[unitID] = multipliers[unitID] or {}
			multipliers[unitID][source] = multiplier
		end
	end)

	after_each(function()
		for _, id in ipairs(createdIDs) do
			effect.Remove(id)
		end
	end)

	it("removes the radar of units already inside its area", function()
		unitsInArea = { 100, 101 }
		create()
		assert.is_true(hasRadarRemoved(100))
		assert.is_true(hasRadarRemoved(101))
	end)

	it("never has a sight unit enter its area", function()
		unitsInArea = { 100, SIGHT_UNIT }
		create()
		assert.is_true(hasRadarRemoved(100))
		assert.is_false(hasRadarRemoved(SIGHT_UNIT))
	end)

	it("looks up a unit's def once while it stays inside", function()
		defLookups = {}
		unitsInArea = { 100, SIGHT_UNIT }
		create()
		areaTracking.UpdateTrackedAreas()
		areaTracking.UpdateTrackedAreas()
		assert.are.equal(1, defLookups[100])
	end)

	it("lists the units in an area without a sight unit", function()
		unitsInArea = { 100, SIGHT_UNIT, 101 }
		assert.are.same({ 100, 101 }, areaTracking.GetUnitsInArea(AREA))
	end)

	it("scales radar to zero", function()
		unitsInArea = { 100 }
		create()
		local _, multiplier = next(multipliers[100])
		assert.are.equal(0, multiplier)
	end)

	it("follows units as they enter and leave", function()
		create()
		unitsInArea = { 100 }
		areaTracking.UpdateTrackedAreas()
		assert.is_true(hasRadarRemoved(100))

		unitsInArea = {}
		areaTracking.UpdateTrackedAreas()
		assert.is_false(hasRadarRemoved(100))
	end)

	it("restores every unit inside when it is removed", function()
		unitsInArea = { 100, 101 }
		effect.Remove(create())
		assert.is_false(hasRadarRemoved(100))
		assert.is_false(hasRadarRemoved(101))
	end)

	it("keeps a unit's radar removed until every overlapping effect is gone", function()
		unitsInArea = { 100 }
		local first = create()
		local second = create()
		effect.Remove(first)
		assert.is_true(hasRadarRemoved(100))
		effect.Remove(second)
		assert.is_false(hasRadarRemoved(100))
	end)
end)

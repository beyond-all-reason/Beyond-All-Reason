local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/game_team_power_watcher.lua"

local HUMAN, HUMAN_ALLY, AI, SCAVENGERS, RAPTORS, GAIA = 0, 1, 2, 3, 4, 5
local TEAM_LIST = { HUMAN, HUMAN_ALLY, AI, SCAVENGERS, RAPTORS, GAIA }
local ALLY_TEAMS = { [HUMAN] = 0, [HUMAN_ALLY] = 0, [AI] = 1, [SCAVENGERS] = 2, [RAPTORS] = 3, [GAIA] = 4 }
local IS_AI = { [AI] = true, [SCAVENGERS] = true, [RAPTORS] = true }

local CHEAP, MEDIUM, EXPENSIVE = 1, 2, 3
local UNIT_DEFS = { [CHEAP] = { power = 100 }, [MEDIUM] = { power = 9000 }, [EXPENSIVE] = { power = 50000 } }

---@param world table  units: unitID -> { defID, team, beingBuilt, dead }
---@return table gadget
---@return table powerLib
local function loadGadget(world)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		GG = {},
		BAR = {
			Utilities = {
				GetScavTeamID = function()
					return SCAVENGERS
				end,
				GetRaptorTeamID = function()
					return RAPTORS
				end,
			},
		},
		UnitDefs = UNIT_DEFS,
		Spring = {
			GetTeamList = function()
				return TEAM_LIST
			end,
			GetTeamInfo = function(teamID)
				return teamID, 0, false, IS_AI[teamID] or false, "", ALLY_TEAMS[teamID]
			end,
			GetAllUnits = function()
				local unitIDs = {}
				for unitID in pairs(world.units) do
					unitIDs[#unitIDs + 1] = unitID
				end
				table.sort(unitIDs)
				return unitIDs
			end,
			GetUnitIsBeingBuilt = function(unitID)
				local beingBuilt = world.units[unitID].beingBuilt or false
				return beingBuilt, beingBuilt and 0.5 or 1
			end,
			GetUnitIsDead = function(unitID)
				return world.units[unitID].dead or false
			end,
			GetUnitDefID = function(unitID)
				return world.units[unitID].defID
			end,
			GetUnitTeam = function(unitID)
				return world.units[unitID].team
			end,
		},
	})
	SpecEnv.include(env, GADGET_PATH)
	env.gadget:Initialize()
	return env.gadget, env.GG.PowerLib
end

local function finishUnit(gadget, world, unitID, defID, team)
	world.units[unitID] = { defID = defID, team = team }
	gadget:UnitFinished(unitID, defID, team)
end

local function killUnit(gadget, world, unitID)
	local unit = world.units[unitID]
	unit.dead = true
	gadget:UnitDestroyed(unitID, unit.defID, unit.team)
end

local function transferUnit(gadget, world, unitID, newTeam)
	local unit = world.units[unitID]
	unit.team = newTeam
	gadget:MetaUnitAdded(unitID, unit.defID, newTeam)
end

describe("game_team_power_watcher", function()
	local world ---@type table
	local gadget ---@type table
	local powerLib ---@type table

	before_each(function()
		world = { units = {} }
		gadget, powerLib = loadGadget(world)
	end)

	local function buildArmies()
		finishUnit(gadget, world, 1, EXPENSIVE, HUMAN)
		finishUnit(gadget, world, 2, CHEAP, HUMAN)
		finishUnit(gadget, world, 3, MEDIUM, HUMAN_ALLY)
		finishUnit(gadget, world, 4, MEDIUM, AI)
		finishUnit(gadget, world, 5, CHEAP, AI)
		finishUnit(gadget, world, 6, EXPENSIVE, SCAVENGERS)
		finishUnit(gadget, world, 7, MEDIUM, RAPTORS)
		finishUnit(gadget, world, 8, CHEAP, GAIA)
		world.units[20] = { defID = EXPENSIVE, team = HUMAN, beingBuilt = true }
		world.units[21] = { defID = MEDIUM, team = AI, beingBuilt = true }
		world.units[22] = { defID = MEDIUM, team = SCAVENGERS, beingBuilt = true }
		world.units[23] = { defID = MEDIUM, team = GAIA, beingBuilt = true }
	end

	it("has the same powers after a load mid-game as when the units finished one by one", function()
		buildArmies()
		assert.equal(50100, powerLib.TeamPower(HUMAN))

		local _, reloadedLib = loadGadget(world)

		assert.same(powerLib.TeamPowers, reloadedLib.TeamPowers)
		assert.same(powerLib.PeakTeamPowers, reloadedLib.PeakTeamPowers)
	end)

	it("counts a unit for the team that holds it now", function()
		buildArmies()
		transferUnit(gadget, world, 4, HUMAN_ALLY)

		local _, reloadedLib = loadGadget(world)

		assert.same(powerLib.TeamPowers, reloadedLib.TeamPowers)
		assert.equal(18000, reloadedLib.TeamPower(HUMAN_ALLY))
	end)

	it("leaves out a unit that is still in its death animation", function()
		buildArmies()
		killUnit(gadget, world, 1)

		local _, reloadedLib = loadGadget(world)

		assert.equal(100, reloadedLib.TeamPower(HUMAN))
		assert.same(powerLib.TeamPowers, reloadedLib.TeamPowers)
	end)

	it("keeps tracking the units it found on load", function()
		buildArmies()
		local reloadedGadget, reloadedLib = loadGadget(world)

		for _, watcher in ipairs({ gadget, reloadedGadget }) do
			transferUnit(watcher, world, 3, SCAVENGERS)
			killUnit(watcher, world, 6)
			killUnit(watcher, world, 20)
			finishUnit(watcher, world, 21, MEDIUM, AI)
		end

		assert.same(powerLib.TeamPowers, reloadedLib.TeamPowers)
		assert.same(powerLib.PeakTeamPowers, reloadedLib.PeakTeamPowers)
		assert.equal(9000, reloadedLib.TeamPower(SCAVENGERS))
		assert.equal(59000, reloadedLib.TeamPeakPower(SCAVENGERS))
		assert.equal(50100, reloadedLib.TeamPower(HUMAN))
		assert.equal(18100, reloadedLib.TeamPower(AI))
	end)
end)

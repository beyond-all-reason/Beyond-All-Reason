---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/api_mission_hide_radar.lua"

local SIGHT_DEF_ID = 99

-- player 2 is a spectator
local PLAYERS = {
	[0] = { spectator = false, allyTeamID = 0 },
	[1] = { spectator = false, allyTeamID = 0 },
	[2] = { spectator = true, allyTeamID = 1 },
}

-- world.units[unitID] = allyTeamID; world.sight[unitID][allyTeamID] = true when in sight.
-- world.icon and world.noMinimap record what the gadget set.
local function loadGadget(world)
	local gadget = {}
	world.callins = {}
	world.icon, world.noMinimap, world.sight, world.defs = {}, {}, world.sight or {}, world.defs or {}
	world.losWrites = 0
	local env = {
		gadget = gadget,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function()
				world.removed = true
			end,
			UpdateCallIn = function(_, name)
				world.callins[name] = true
			end,
			RemoveCallIn = function(_, name)
				world.callins[name] = nil
			end,
		},
		GG = { Sight = { UnitDefID = SIGHT_DEF_ID } },
		Spring = {
			GetGameRulesParam = function(name)
				return name == "inMission" and world.inMission or nil
			end,
			GetPlayerList = function()
				return { 0, 1, 2 }
			end,
			GetPlayerInfo = function(playerID)
				local player = PLAYERS[playerID]
				return "p" .. playerID, true, player.spectator, playerID, player.allyTeamID
			end,
			GetAllUnits = function()
				local unitIDs = {}
				for unitID in pairs(world.units) do
					unitIDs[#unitIDs + 1] = unitID
				end
				table.sort(unitIDs)
				return unitIDs
			end,
			GetUnitAllyTeam = function(unitID)
				return world.units[unitID]
			end,
			GetUnitDefID = function(unitID)
				return world.defs[unitID] or 1
			end,
			ValidUnitID = function(unitID)
				return world.units[unitID] ~= nil
			end,
			IsUnitInLos = function(unitID, allyTeamID)
				return world.sight[unitID] ~= nil and world.sight[unitID][allyTeamID] == true
			end,
			SetUnitIconDraw = function(unitID, draw)
				world.icon[unitID] = draw
			end,
			SetUnitNoMinimap = function(unitID, noMinimap)
				world.noMinimap[unitID] = noMinimap
			end,
			SetUnitLosState = function()
				world.losWrites = world.losWrites + 1
			end,
			SetUnitLosMask = function()
				world.losWrites = world.losWrites + 1
			end,
		},
	}
	setmetatable(env, { __index = _G })
	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()
	return gadget, env.GG
end

describe("api_mission_hide_radar", function()
	local world ---@type table
	local gadget ---@type table
	local gg ---@type table

	before_each(function()
		-- 10 and 11 enemies (alliance 1), 12 the players' own; 11 is in the players' sight
		world = { inMission = 1, units = { [10] = 1, [11] = 1, [12] = 0 }, sight = { [11] = { [0] = true } } }
		gadget, gg = loadGadget(world)
		gadget:Initialize()
	end)

	it("removes itself outside a mission", function()
		world = { units = {} }
		local outside, outsideGG = loadGadget(world)
		outside:Initialize()
		assert.is_true(world.removed)
		assert.is_nil(outsideGG.MissionRadar)
	end)

	it("hides the icon and minimap dot of an enemy out of sight", function()
		gg.MissionRadar.Hide()
		assert.is_false(world.icon[10])
		assert.is_true(world.noMinimap[10])
	end)

	it("never touches sight or radar state", function()
		gg.MissionRadar.Hide()
		gadget:UnitLeftLos(11, 1, 0)
		gadget:GameFrame(1)
		gg.MissionRadar.Show()
		assert.are.equal(0, world.losWrites)
	end)

	it("leaves an enemy in sight and the players' own units alone", function()
		gg.MissionRadar.Hide()
		assert.is_nil(world.icon[11])
		assert.is_nil(world.icon[12])
	end)

	it("does not count the spectators' alliance as players", function()
		world.units[13] = 0 -- the players' own, unseen by the spectators
		gg.MissionRadar.Hide()
		assert.is_nil(world.icon[13])
	end)

	it("leaves the sight unit's own hiding alone", function()
		world.units[14], world.defs[14] = 1, SIGHT_DEF_ID
		gg.MissionRadar.Hide()
		gg.MissionRadar.Show()
		assert.is_nil(world.icon[14])
	end)

	it("draws them again on Show", function()
		gg.MissionRadar.Hide()
		gg.MissionRadar.Show()
		assert.is_true(world.icon[10])
		assert.is_false(world.noMinimap[10])
	end)

	it("draws them again on game over", function()
		gg.MissionRadar.Hide()
		gadget:GameOver()
		assert.is_true(world.icon[10])
	end)

	it("watches units and sight only while hiding", function()
		assert.are.same({}, world.callins)
		gg.MissionRadar.Hide()
		assert.is_true(world.callins.UnitEnteredLos)
		gg.MissionRadar.Show()
		assert.are.same({}, world.callins)
	end)

	it("draws an enemy that comes into sight, on the next frame", function()
		gg.MissionRadar.Hide()
		world.sight[10] = { [0] = true }
		gadget:UnitEnteredLos(10, 1, 0)
		assert.is_false(world.icon[10])
		gadget:GameFrame(1)
		assert.is_true(world.icon[10])
	end)

	it("hides an enemy that leaves sight", function()
		gg.MissionRadar.Hide()
		world.sight[11] = nil
		gadget:UnitLeftLos(11, 1, 0)
		gadget:GameFrame(1)
		assert.is_false(world.icon[11])
	end)

	it("hides units made while hidden", function()
		gg.MissionRadar.Hide()
		world.units[13] = 1
		gadget:UnitCreated(13)
		gadget:GameFrame(1)
		assert.is_false(world.icon[13])
	end)

	it("draws a unit given to the players", function()
		gg.MissionRadar.Hide()
		world.units[10] = 0
		gadget:UnitGiven(10)
		gadget:GameFrame(1)
		assert.is_true(world.icon[10])
	end)

	it("forgets a destroyed unit", function()
		gg.MissionRadar.Hide()
		gadget:UnitDestroyed(10)
		world.units[10] = nil
		gg.MissionRadar.Show()
		assert.is_false(world.icon[10])
	end)
end)

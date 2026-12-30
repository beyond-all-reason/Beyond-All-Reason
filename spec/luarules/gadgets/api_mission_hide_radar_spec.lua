---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/api_mission_hide_radar.lua"

-- world.units[unitID] = allyTeamID; world.sight[unitID] = true when in this client's sight.
-- world.noIcon and world.noMinimap hold what is drawn, whoever set it.
local function loadGadget(world, synced)
	local gadget = {}
	world.callins = {}
	local env = {
		gadget = gadget,
		gadgetHandler = {
			IsSyncedCode = function()
				return synced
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
		GG = {},
		Spring = {
			GetGameRulesParam = function(name)
				return world.params[name]
			end,
			SetGameRulesParam = function(name, value)
				world.params[name] = value
			end,
			GetSpectatingState = function()
				return world.fullView, world.fullView
			end,
			GetMyAllyTeamID = function()
				return 0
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
			ValidUnitID = function(unitID)
				return world.units[unitID] ~= nil
			end,
			GetUnitIsDead = function(unitID)
				return world.dead[unitID] == true
			end,
			GetUnitMoveTypeData = function(unitID)
				return { aircraftState = world.crashing[unitID] and "crashing" or "flying" }
			end,
			GetUnitNoMinimap = function(unitID)
				return world.noMinimap[unitID] == true
			end,
			UnitIconGetDraw = function(unitID)
				return world.noIcon[unitID] ~= true
			end,
			IsUnitInLos = function(unitID, allyTeamID)
				return allyTeamID == 0 and world.sight[unitID] == true
			end,
			SetUnitIconDraw = function(unitID, draw)
				world.noIcon[unitID] = not draw
			end,
			SetUnitNoMinimap = function(unitID, noMinimap)
				world.noMinimap[unitID] = noMinimap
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

	before_each(function()
		-- 10 and 11 enemies (alliance 1), 12 the player's own; 11 is in sight
		world = {
			params = { inMission = 1 },
			units = { [10] = 1, [11] = 1, [12] = 0 },
			sight = { [11] = true },
			noIcon = {},
			noMinimap = {},
			dead = {},
			crashing = {},
			fullView = false,
		}
		gadget = loadGadget(world, false)
		gadget:Initialize()
	end)

	local function hide(on)
		world.params.missionRadarHidden = on and 1 or 0
		gadget:GameFrame()
	end

	it("sets the param widgets and clients follow, in synced code", function()
		local synced, gg = loadGadget(world, true)
		synced:Initialize()
		gg.MissionRadar.Hide()
		assert.are.equal(1, world.params.missionRadarHidden)
		gg.MissionRadar.Show()
		assert.are.equal(0, world.params.missionRadarHidden)
		gg.MissionRadar.Hide()
		synced:GameOver()
		assert.are.equal(0, world.params.missionRadarHidden)
	end)

	it("starts shown after a reload", function()
		world.params.missionRadarHidden = 1
		loadGadget(world, true):Initialize()
		assert.are.equal(0, world.params.missionRadarHidden)
	end)

	it("removes itself outside a mission", function()
		world.params = {}
		loadGadget(world, false):Initialize()
		assert.is_true(world.removed)
	end)

	it("hides an enemy out of sight and draws it again after", function()
		hide(true)
		assert.is_true(world.noIcon[10])
		assert.is_true(world.noMinimap[10])
		hide(false)
		assert.is_false(world.noIcon[10])
		assert.is_false(world.noMinimap[10])
	end)

	it("leaves an enemy in sight and the player's own units alone", function()
		hide(true)
		assert.is_nil(world.noIcon[11])
		assert.is_nil(world.noIcon[12])
	end)

	it("hides nothing from a spectator who sees everything", function()
		world.fullView = true
		hide(true)
		assert.are.same({}, world.noIcon)
	end)

	it("leaves a unit alone that the game hides already", function()
		world.noIcon[10], world.noMinimap[10] = true, true
		hide(true)
		hide(false)
		assert.is_true(world.noIcon[10])
		assert.is_true(world.noMinimap[10])
	end)

	it("hides the icon of a unit the game only keeps off the minimap, and the other way round", function()
		world.units[13] = 1
		world.noMinimap[10], world.noIcon[13] = true, true
		hide(true)
		assert.is_true(world.noIcon[10])
		assert.is_true(world.noMinimap[13])
		hide(false)
		assert.is_false(world.noIcon[10])
		assert.is_true(world.noMinimap[10])
		assert.is_true(world.noIcon[13])
		assert.is_false(world.noMinimap[13])
	end)

	it("does not draw a unit again that dies or crashes meanwhile", function()
		world.units[13] = 1
		hide(true)
		world.dead[10], world.crashing[13] = true, true
		hide(false)
		assert.is_true(world.noIcon[10])
		assert.is_true(world.noIcon[13])
	end)

	it("follows sight, new units and units changing hands, by the next frame", function()
		hide(true)
		world.sight = { [10] = true }
		world.units[13] = 1
		gadget:UnitEnteredLos(10)
		gadget:UnitLeftLos(11)
		gadget:UnitCreated(13)
		assert.is_true(world.noIcon[10])
		gadget:GameFrame()
		assert.is_false(world.noIcon[10])
		assert.is_true(world.noIcon[11])
		assert.is_true(world.noIcon[13])
		world.units[13] = 0
		gadget:UnitGiven(13)
		gadget:GameFrame()
		assert.is_false(world.noIcon[13])
	end)

	it("forgets a destroyed unit", function()
		hide(true)
		gadget:UnitDestroyed(10)
		world.noIcon[10] = "gone"
		hide(false)
		assert.are.equal("gone", world.noIcon[10])
	end)

	it("draws them again on game over", function()
		hide(true)
		gadget:GameOver()
		assert.is_false(world.noIcon[10])
	end)

	it("draws them again when the gadget shuts down", function()
		hide(true)
		gadget:Shutdown()
		assert.is_false(world.noMinimap[10])
	end)

	it("draws them again for a player who turns to seeing everything", function()
		hide(true)
		world.fullView = true
		gadget:PlayerChanged()
		assert.is_false(world.noMinimap[10])
	end)

	it("watches units and sight only while hiding", function()
		assert.are.same({}, world.callins)
		hide(true)
		assert.is_true(world.callins.UnitEnteredLos)
		hide(false)
		assert.are.same({}, world.callins)
	end)
end)

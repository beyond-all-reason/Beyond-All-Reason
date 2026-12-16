---@diagnostic disable: undefined-field

local GADGET_PATH = "luarules/gadgets/api_mission_hide_radar.lua"

local LOS_IN, LOS_RADAR, LOS_PREV, LOS_CONT = 1, 2, 4, 8
local BITS = { los = LOS_IN, radar = LOS_RADAR, prevLos = LOS_PREV, contRadar = LOS_CONT }

-- player 2 is a spectator
local PLAYERS = {
	[0] = { spectator = false, allyTeamID = 0 },
	[1] = { spectator = false, allyTeamID = 0 },
	[2] = { spectator = true, allyTeamID = 1 },
}

local function hasBit(value, bit)
	return math.floor(value / bit) % 2 == 1
end

local function withBits(value, bits)
	if type(bits) == "number" then
		return bits
	end
	for name, set in pairs(bits) do
		local bit = BITS[name]
		if set and not hasBit(value, bit) then
			value = value + bit
		elseif not set and hasBit(value, bit) then
			value = value - bit
		end
	end
	return value
end

-- world.units[unitID] = allyTeamID; world.los[unitID][allyTeamID] = { state, mask }.
local function loadGadget(world)
	local gadget = {}
	world.callins = {}
	local function los(unitID, allyTeamID)
		world.los[unitID] = world.los[unitID] or {}
		world.los[unitID][allyTeamID] = world.los[unitID][allyTeamID] or { state = 0, mask = 0 }
		return world.los[unitID][allyTeamID]
	end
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
		GG = {},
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
			ValidUnitID = function(unitID)
				return world.units[unitID] ~= nil
			end,
			GetUnitLosState = function(unitID, allyTeamID)
				local entry = los(unitID, allyTeamID)
				return entry.mask * 16 + entry.state
			end,
			SetUnitLosState = function(unitID, allyTeamID, bits)
				local entry = los(unitID, allyTeamID)
				entry.state = withBits(entry.state, bits)
			end,
			SetUnitLosMask = function(unitID, allyTeamID, bits)
				local entry = los(unitID, allyTeamID)
				entry.mask = withBits(entry.mask, bits)
			end,
		},
	}
	setmetatable(env, { __index = _G })
	local chunk = assert(loadfile(GADGET_PATH))
	setfenv(chunk, env)
	chunk()
	return gadget, env.GG, los
end

local ALL_BITS = { LOS_IN, LOS_RADAR, LOS_PREV, LOS_CONT }

local function combine(a, b, keep)
	local out = 0
	for _, bit in ipairs(ALL_BITS) do
		if keep(hasBit(a, bit), hasBit(b, bit)) then
			out = out + bit
		end
	end
	return out
end

-- CUnit::SetLosStatus: the new bits are added, the callin runs, then the state is ANDed with
-- the new one, so a bit the callin set that the new state lacks is cleared again.
local function changeSight(gadget, los, unitID, allyTeamID, inSight)
	local entry = los(unitID, allyTeamID)
	local new = entry.state
	for _, bit in ipairs(ALL_BITS) do
		if not hasBit(entry.mask, bit) and (bit ~= LOS_PREV or inSight) and hasBit(new, bit) ~= inSight then
			new = new + (inSight and bit or -bit)
		end
	end
	entry.state = combine(entry.state, new, function(a, b)
		return a or b
	end)
	if inSight then
		gadget:UnitEnteredLos(unitID, 1, allyTeamID)
	else
		entry.state = withBits(entry.state, { los = false })
		gadget:UnitLeftLos(unitID, 1, allyTeamID)
	end
	entry.state = combine(entry.state, new, function(a, b)
		return a and b
	end)
end

describe("api_mission_hide_radar", function()
	local world ---@type table
	local gadget ---@type table
	local gg ---@type table
	local los ---@type fun(unitID: integer, allyTeamID: integer): table

	before_each(function()
		-- 10 and 11 enemies (alliance 1), 12 the players' own
		world = { inMission = 1, units = { [10] = 1, [11] = 1, [12] = 0 }, los = {} }
		gadget, gg, los = loadGadget(world)
		gadget:Initialize()
		los(10, 0).state = LOS_RADAR -- a radar dot
		los(11, 0).state = LOS_IN + LOS_RADAR + LOS_PREV -- in sight
	end)

	it("removes itself outside a mission", function()
		world = { units = {}, los = {} }
		local outside, outsideGG = loadGadget(world)
		outside:Initialize()
		assert.is_true(world.removed)
		assert.is_nil(outsideGG.MissionRadar)
	end)

	it("hides the dot of an enemy out of sight", function()
		gg.MissionRadar.Hide()
		assert.are.same({ state = 0, mask = LOS_RADAR }, los(10, 0))
	end)

	it("keeps radar on an enemy in sight", function()
		gg.MissionRadar.Hide()
		assert.are.same({ state = LOS_IN + LOS_RADAR + LOS_PREV, mask = LOS_RADAR }, los(11, 0))
	end)

	it("leaves the players' own units and the spectators' alliance alone", function()
		gg.MissionRadar.Hide()
		assert.is_nil(world.los[12])
		assert.is_nil(world.los[10][1])
	end)

	it("keeps another owner's mask bits", function()
		los(10, 0).mask = LOS_PREV
		gg.MissionRadar.Hide()
		gg.MissionRadar.Show()
		assert.are.equal(LOS_PREV, los(10, 0).mask)
	end)

	it("leaves a radar bit another owner already masks", function()
		los(11, 0).mask = LOS_RADAR
		gg.MissionRadar.Hide()
		gg.MissionRadar.Show()
		assert.are.same({ state = LOS_IN + LOS_RADAR + LOS_PREV, mask = LOS_RADAR }, los(11, 0))
	end)

	it("hands radar back on Show", function()
		gg.MissionRadar.Hide()
		gg.MissionRadar.Show()
		assert.are.equal(0, los(10, 0).mask)
	end)

	it("hands radar back on game over", function()
		gg.MissionRadar.Hide()
		gadget:GameOver()
		assert.are.equal(0, los(10, 0).mask)
	end)

	it("watches units and sight only while hiding", function()
		assert.are.same({}, world.callins)
		gg.MissionRadar.Hide()
		assert.is_true(world.callins.UnitEnteredLos)
		gg.MissionRadar.Show()
		assert.are.same({}, world.callins)
	end)

	it("gives radar to an enemy that comes into sight, on the next frame", function()
		gg.MissionRadar.Hide()
		changeSight(gadget, los, 10, 0, true)
		gadget:GameFrame(1)
		assert.are.equal(LOS_IN + LOS_RADAR + LOS_PREV + LOS_CONT, los(10, 0).state)
	end)

	it("takes radar from an enemy that leaves sight", function()
		gg.MissionRadar.Hide()
		changeSight(gadget, los, 11, 0, false)
		assert.are.equal(LOS_PREV, los(11, 0).state)
	end)

	it("hides units made while hidden", function()
		gg.MissionRadar.Hide()
		world.units[13] = 1
		los(13, 0).state = LOS_RADAR
		gadget:UnitCreated(13)
		assert.are.same({ state = 0, mask = LOS_RADAR }, los(13, 0))
	end)

	it("lets go of a unit given to the players", function()
		gg.MissionRadar.Hide()
		world.units[10] = 0
		los(10, 0).state, los(10, 0).mask = LOS_IN + LOS_RADAR, 15
		gadget:UnitGiven(10)
		gg.MissionRadar.Show()
		assert.are.equal(15, los(10, 0).mask)
	end)
end)

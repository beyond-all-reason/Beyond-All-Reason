local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local GADGET_PATH = "luarules/gadgets/unit_factory_los.lua"
local FACTORY, BOT, BUILDER = 100, 101, 102
local FACTORY_DEF, BOT_DEF = 1, 2
local OWNER, SCOUT, OTHER = 0, 1, 2
local RELEASE_INTERVAL = 15
local VISIBLE = { los = true, radar = true, prevLos = true, contRadar = true }

describe("unit_factory_los", function()
	local gadget ---@type table
	local masks, states, pad, center, checks = {}, {}, {}, {}, {}
	local air = {}
	local midY, cloaked, building = 20, false, false

	before_each(function()
		masks, states, pad, center, checks = { [OWNER] = 255 }, {}, {}, {}, {}
		air = {}
		midY, cloaked, building = 20, false, false
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			UnitDefs = { { isFactory = true }, { isFactory = false } },
			Spring = {
				GetAllyTeamList = function()
					return { OWNER, SCOUT, OTHER }
				end,
				GetAllUnits = function()
					return { FACTORY, BOT }
				end,
				GetUnitDefID = function(id)
					return id == FACTORY and FACTORY_DEF or BOT_DEF
				end,
				GetUnitIsBeingBuilt = function(id)
					return id == BOT and building
				end,
				GetUnitIsBuilding = function(id)
					if id == FACTORY and building then
						return BOT
					end
				end,
				GetUnitPosition = function(id)
					if id == BOT then
						assert.is_true(building)
						return 1304, 8, 5636
					end
					return 1280, 0, 5632, 1280, midY, 5632
				end,
				GetUnitRadius = function()
					return 25
				end,
				GetWaterLevel = function()
					return 0
				end,
				GetUnitIsCloaked = function()
					return cloaked
				end,
				IsPosInLos = function(x, y, z, allyTeamID)
					assert.same({ 1304, 8, 5636 }, { x, y, z })
					checks[allyTeamID] = (checks[allyTeamID] or 0) + 1
					return pad[allyTeamID] or false
				end,
				IsUnitInLos = function(id, allyTeamID)
					if id == BOT then
						return air[allyTeamID] or pad[allyTeamID] or false
					end
					assert.equal(FACTORY, id)
					return center[allyTeamID] or false
				end,
				GetUnitLosState = function(id, allyTeamID, raw)
					if id == BOT then
						return { los = pad[allyTeamID] }
					end
					assert.equal(FACTORY, id)
					assert.is_true(raw)
					local mask = masks[allyTeamID]
					if type(mask) == "table" then
						return 255
					end
					return mask or (center[allyTeamID] and 15 or 0)
				end,
				SetUnitLosMask = function(id, allyTeamID, mask)
					assert.equal(FACTORY, id)
					masks[allyTeamID] = mask
				end,
				SetUnitLosState = function(id, allyTeamID, state)
					assert.equal(FACTORY, id)
					assert.same(VISIBLE, masks[allyTeamID])
					states[allyTeamID] = state
				end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
	end)

	local function startBuild()
		building = true
		gadget:UnitCreated(BOT, BOT_DEF, OWNER, FACTORY)
	end

	it("checks only observers of the build and keeps the mask between orders", function()
		pad[SCOUT], pad[OTHER] = true, true
		gadget:Initialize()
		gadget:GameFrame(1 * RELEASE_INTERVAL)
		assert.same({}, checks)
		startBuild()
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		assert.same({ [SCOUT] = VISIBLE }, states)
		states, checks = {}, {}
		building = false
		gadget:UnitFinished(BOT, BOT_DEF, OWNER)
		gadget:GameFrame(2 * RELEASE_INTERVAL)
		assert.same({ [SCOUT] = 1 }, checks)
		startBuild()
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		gadget:UnitDestroyed(BOT, BOT_DEF, OWNER)
		building = false
		gadget:GameFrame(3 * RELEASE_INTERVAL)
		assert.same({}, states)
		assert.same(VISIBLE, masks[SCOUT])
		pad[SCOUT], checks = false, {}
		gadget:GameFrame(4 * RELEASE_INTERVAL - 1)
		assert.same({}, checks)
		assert.same(VISIBLE, masks[SCOUT])
		gadget:GameFrame(4 * RELEASE_INTERVAL)
		assert.equal(0, masks[SCOUT])
		checks, pad[SCOUT] = {}, true
		gadget:GameFrame(5 * RELEASE_INTERVAL)
		assert.same({}, checks)
		assert.equal(0, masks[SCOUT])
	end)

	it("pauses while the factory is in natural LOS and resumes when only the pad is visible", function()
		startBuild()
		center[SCOUT], pad[SCOUT] = true, true
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		gadget:GameFrame(1 * RELEASE_INTERVAL)
		assert.same({}, checks)
		assert.is_nil(masks[SCOUT])
		center[SCOUT] = false
		gadget:UnitLeftLos(FACTORY, OWNER, SCOUT)
		assert.is_nil(masks[SCOUT])
		gadget:GameFramePost(1)
		assert.same(VISIBLE, masks[SCOUT])
		center[SCOUT] = true
		gadget:GameFrame(2 * RELEASE_INTERVAL)
		assert.equal(0, masks[SCOUT])
		checks = {}
		gadget:GameFrame(3 * RELEASE_INTERVAL)
		assert.same({}, checks)
	end)

	it("keeps the factory visible when only the aircraft under construction is in LOS", function()
		startBuild()
		air[SCOUT] = true
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		gadget:GameFrame(1 * RELEASE_INTERVAL)
		assert.same(VISIBLE, masks[SCOUT])
		air[SCOUT] = false
		gadget:GameFrame(2 * RELEASE_INTERVAL)
		assert.equal(0, masks[SCOUT])
	end)

	it("ignores other builders, existing masks and submerged factories", function()
		building, pad[SCOUT] = true, true
		gadget:UnitCreated(BOT, BOT_DEF, OWNER, BUILDER)
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		assert.is_nil(masks[SCOUT])
		startBuild()
		masks[SCOUT] = 16
		gadget:UnitEnteredLos(BOT, OWNER, SCOUT)
		midY, pad[OTHER] = -30, true
		gadget:UnitEnteredLos(BOT, OWNER, OTHER)
		gadget:Shutdown()
		assert.same({ [OWNER] = 255, [SCOUT] = 16 }, masks)
	end)

	it("restores ongoing builds on reload and drops pending checks on destruction", function()
		building, pad[SCOUT], pad[OTHER], center[OTHER] = true, true, true, true
		gadget:Initialize()
		assert.same({ [SCOUT] = VISIBLE }, states)
		center[OTHER] = false
		gadget:UnitLeftLos(FACTORY, OWNER, OTHER)
		gadget:UnitDestroyed(FACTORY, FACTORY_DEF, OWNER)
		checks = {}
		gadget:GameFramePost(1)
		gadget:GameFrame(2 * RELEASE_INTERVAL)
		assert.same({}, checks)
		assert.is_nil(masks[OTHER])
	end)

	it("drops the override while cloaked and checks the current build on decloak", function()
		building, pad[SCOUT] = true, true
		gadget:Initialize()
		cloaked = true
		gadget:UnitCloaked(FACTORY, FACTORY_DEF, OWNER)
		pad[SCOUT], pad[OTHER] = false, true
		gadget:UnitEnteredLos(BOT, OWNER, OTHER)
		assert.equal(0, masks[SCOUT])
		assert.is_nil(masks[OTHER])
		-- The engine flag can still be set during UnitDecloaked.
		gadget:UnitDecloaked(FACTORY, FACTORY_DEF, OWNER)
		assert.same(VISIBLE, masks[OTHER])
		gadget:Shutdown()
		assert.equal(0, masks[OTHER])
	end)

	it("preserves the new owner's mask and avoids a second reveal on build transfer", function()
		building, pad[SCOUT], pad[OTHER] = true, true, true
		gadget:Initialize()
		masks = { [SCOUT] = 255 }
		gadget:UnitGiven(FACTORY, FACTORY_DEF, SCOUT, OWNER)
		gadget:UnitEnteredLos(BOT, SCOUT, OTHER)
		assert.same({ [SCOUT] = 255, [OTHER] = VISIBLE }, masks)
		states = {}
		gadget:UnitGiven(BOT, BOT_DEF, SCOUT, OWNER)
		assert.same({}, states)
		gadget:Shutdown()
		assert.same({ [SCOUT] = 255, [OTHER] = 0 }, masks)
	end)
end)

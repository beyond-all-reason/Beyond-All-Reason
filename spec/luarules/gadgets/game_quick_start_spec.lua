local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local COMMANDER, WIND, MEX, CONVERTER, SOLAR, STORAGE = 1, 2, 3, 4, 5, 6
local COMMANDER_UNIT, TEAM = 100, 0
local BUDGET = 1200

-- Runs a quick start on flat land with five metal spots in reach and an empty build queue.
-- opts: blocked = { [def] = true }, limits = { [def] = count } (blocked once that many exist), queue = commands.
---@param opts table<string, any>?
local function runQuickStart(opts)
	opts = opts or {}
	local blocked, limits = opts.blocked or {}, opts.limits or {}
	local created, health, refunded = {}, {}, 0

	local function unitDef(name, metalCost, customParams)
		return {
			name = name,
			metalCost = metalCost,
			energyCost = 0,
			buildTime = 0,
			health = 100,
			customParams = customParams or {},
		}
	end
	local unitDefs = {
		[COMMANDER] = unitDef("armcom", 0, { iscommander = "1" }),
		[WIND] = unitDef("armwin", 40),
		[MEX] = unitDef("armmex", 50),
		[CONVERTER] = unitDef("armmakr", 30),
		[SOLAR] = unitDef("armsolar", 150),
		[STORAGE] = unitDef("armestor", 170),
	}
	local unitDefNames = {}
	for unitDefID, def in pairs(unitDefs) do
		def.id = unitDefID
		unitDefNames[def.name] = def
	end

	local function count(unitDefID)
		local total = 0
		for _, build in ipairs(created) do
			total = total + (build.def == unitDefID and 1 or 0)
		end
		return total
	end

	local spots = {}
	for i = 1, 5 do
		spots[i] = { x = 1700 + i * 100, y = 100, z = 2250 }
	end

	local gadget = {}
	local env = SpecEnv.new({
		gadget = gadget,
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
		},
		includes = {
			["common/wind_functions.lua"] = {
				isGoodWind = function()
					return true
				end,
			},
		},
		math = {
			clamp = function(value, low, high)
				return math.max(low, math.min(high, value))
			end,
			distance2d = function(x1, z1, x2, z2)
				return math.sqrt((x1 - x2) ^ 2 + (z1 - z2) ^ 2)
			end,
		},
		GG = {
			BuildBlocking = {
				IsUnitBlocked = function(unitDefID, teamID, builderUnitDefID)
					assert.are.equal(TEAM, teamID)
					assert.are.equal(COMMANDER, builderUnitDefID)
					return blocked[unitDefID] or (limits[unitDefID] ~= nil and count(unitDefID) >= limits[unitDefID])
				end,
			},
			resource_spot_finder = { isMetalMap = false, metalSpotsList = spots },
		},
		UnitDefs = unitDefs,
		UnitDefNames = unitDefNames,
		Game = { gameSpeed = 30, mapSizeX = 8192, mapSizeZ = 8192 },
		Spring = {
			GetModOptions = function()
				return { quick_start = "factory_discount", quick_start_amount = "normal" }
			end,
			GetTeamList = function()
				return { TEAM }
			end,
			GetGameFrame = function()
				return 0
			end,
			SetTeamRulesParam = function() end,
			GetTeamRulesParam = function() end,
			SetGameRulesParam = function() end,
			GetTeamResources = function()
				return 1000
			end,
			SetTeamResource = function() end,
			AddTeamResource = function(_, _, amount)
				refunded = refunded + amount
			end,
			GetTeamStartPosition = function()
				return 2000, 100, 2000
			end,
			GetUnitPosition = function()
				return 2000, 100, 2000
			end,
			GetUnitDefID = function()
				return COMMANDER
			end,
			GetUnitCommands = function()
				return opts.queue or {}
			end,
			ValidUnitID = function()
				return true
			end,
			GetUnitIsDead = function()
				return false
			end,
			GetUnitHealth = function()
				return 100, 100, 0, 0, 1
			end,
			SetUnitHealth = function(unitID, state)
				health[unitID] = state
			end,
			GiveOrderToUnit = function() end,
			GetGroundHeight = function()
				return 100
			end,
			GetGroundNormal = function()
				return 0, 1, 0, 0
			end,
			Pos2BuildPos = function(_, x, y, z)
				return x, y, z
			end,
			TestBuildOrder = function(_, x, _, z)
				for _, build in ipairs(created) do
					if build.x == x and build.z == z then
						return 0
					end
				end
				return 2
			end,
			CreateUnit = function(name, x, _, z)
				created[#created + 1] = { def = unitDefNames[name].id, x = x, z = z }
				return 1000 + #created
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/game_quick_start.lua")
	gadget:Initialize()
	gadget:UnitCreated(COMMANDER_UNIT, COMMANDER, TEAM)
	for frame = 1, 70 do
		gadget:GameFrame(frame)
	end

	local spent = 0
	for _, build in ipairs(created) do
		spent = spent + unitDefs[build.def].metalCost
	end
	return count, spent, refunded
end

describe("Quick Start", function()
	it("places converters when nothing is blocked", function()
		local count, spent, refunded = runQuickStart()
		assert.is_true(count(CONVERTER) > 0)
		assert.is_true(count(WIND) > 0)
		assert.are.equal(BUDGET, spent + refunded)
	end)

	it("places no blocked converters and spends the budget on the rest", function()
		local count, spent, refunded = runQuickStart({ blocked = { [CONVERTER] = true } })
		assert.are.equal(0, count(CONVERTER))
		assert.are.equal(5, count(MEX))
		assert.is_true(count(WIND) > 0)
		assert.are.equal(BUDGET, spent + refunded)
	end)

	it("places no blocked extractors", function()
		local count = runQuickStart({ blocked = { [MEX] = true } })
		assert.are.equal(0, count(MEX))
		assert.is_true(count(CONVERTER) > 0)
	end)

	it("stops at a unit limit reached while placing", function()
		local count, spent, refunded = runQuickStart({ limits = { [WIND] = 2 } })
		assert.are.equal(2, count(WIND))
		assert.are.equal(BUDGET, spent + refunded)
	end)

	it("does not place a blocked building from the commander's queue", function()
		local count = runQuickStart({
			blocked = { [CONVERTER] = true },
			queue = { { id = -CONVERTER, params = { 2150, 100, 2000, 0 }, tag = 1 } },
		})
		assert.are.equal(0, count(CONVERTER))
	end)

	it("refunds the whole budget at once when everything is blocked", function()
		local _, spent, refunded = runQuickStart({
			blocked = { [WIND] = true, [MEX] = true, [CONVERTER] = true, [SOLAR] = true, [STORAGE] = true },
		})
		assert.are.equal(0, spent)
		assert.are.equal(BUDGET, refunded)
	end)
end)

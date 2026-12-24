local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_supply_drops.lua"

local SCAV_TEAM, GAIA_TEAM = 3, 9

local unitDefs = {
	[1] = { name = "scavbeacon_t1_scav" },
	[2] = { name = "scavbeacon_t4_scav" },
	[3] = { name = "armstump" },
	[4] = { name = "lootboxbronze_scav" },
	[5] = { name = "lootdroppod_gold_scav" },
	[6] = { name = "lootboxsilver_scav" },
	[7] = { name = "lootboxgold_scav" },
	[8] = { name = "lootboxplatinum_scav" },
}

describe("pve_supply_drops", function()
	local gadget, created, roll, nameMatches, defoliated
	local captures ---@type table<integer, integer> lootbox -> capture difficulty

	---@param units table<integer, integer>? unitID -> unitDefID, on the map before the gadget loads
	local function load(lootboxes, noScavengers, units)
		created, roll, nameMatches, defoliated, captures = {}, 0.1, 0, 0, {}
		units = units or {}
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			GG = {
				ComSpawnDefoliate = function()
					defoliated = defoliated + 1
				end,
			},
			BAR = {
				Utilities = {
					Gametype = {
						IsScavengers = function()
							return not noScavengers
						end,
						IsFFA = function()
							return false
						end,
					},
					GetScavTeamID = function()
						return not noScavengers and SCAV_TEAM or nil
					end,
					GetScavAllyTeamID = function()
						return not noScavengers and 1 or nil
					end,
				},
			},
			includes = {
				["luarules/gadgets/include/nearby_capture.lua"] = {
					NearbyCapture = function(unitID, difficulty)
						captures[unitID] = difficulty or 1
					end,
				},
				["luarules/gadgets/include/position_checks.lua"] = {
					FlatAreaCheck = function()
						return true
					end,
					OccupancyCheck = function()
						return true
					end,
					VisibilityCheckEnemy = function()
						return true
					end,
				},
			},
			Game = { mapSizeX = 4096, mapSizeZ = 4096, waterDamage = 0 },
			UnitDefs = unitDefs,
			math = {
				random = function(low)
					return low or roll
				end,
			},
			string = {
				find = function(...)
					nameMatches = nameMatches + 1
					return string.find(...)
				end,
			},
			Spring = {
				GetTeamList = function()
					return { 0, 1, SCAV_TEAM, GAIA_TEAM }
				end,
				GetModOptions = function()
					return { lootboxes = lootboxes, lootboxes_density = "normal" }
				end,
				GetGaiaTeamID = function()
					return GAIA_TEAM
				end,
				GetAllUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitDefID = function(unitID)
					return units[unitID]
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, false, "", teamID, 1, {}
				end,
				GetAllyTeamList = function()
					return {}
				end,
				GetGroundHeight = function()
					return 100
				end,
				GetUnitPosition = function()
					return 1000, 100, 2000
				end,
				CreateUnit = function(name, x, y, z, _, teamID)
					created[#created + 1] = { name = name, x = x, y = y, z = z, teamID = teamID }
					return 100 + #created
				end,
				SetUnitNeutral = function() end,
				SetUnitAlwaysVisible = function() end,
				SpawnCEG = function() end,
				PlaySoundFile = function() end,
			},
		})
		SpecEnv.include(env, GADGET_PATH)
		gadget = env.gadget
		if gadget.Initialize then
			gadget:Initialize()
		end
		nameMatches = 0
	end

	it("drops a lootbox where a beacon of any tier dies", function()
		for _, lootboxes in ipairs({ "enabled", "scav_only" }) do
			load(lootboxes)
			roll = 0.33
			for unitDefID = 1, 2 do
				created = {}
				gadget:UnitDestroyed(10, unitDefID, SCAV_TEAM)

				assert.same({
					{ name = "lootboxbronze_scav", x = 1000, y = 100, z = 2000, teamID = SCAV_TEAM },
					{ name = "lootdroppod_gold_scav", x = 1000, y = 100, z = 2000, teamID = SCAV_TEAM },
				}, created)
			end
			assert.equal(2, defoliated)
		end
	end)

	it("drops nothing where a beacon dies with lootboxes disabled", function()
		load("disabled")
		for unitDefID = 1, 2 do
			gadget:UnitDestroyed(10, unitDefID, SCAV_TEAM)
		end

		assert.same({}, created)
		assert.equal(0, defoliated)
	end)

	it("drops a lootbox without scavengers only when lootboxes are on for every game", function()
		load("scav_only", true)
		gadget:UnitDestroyed(10, 1, GAIA_TEAM)
		assert.same({}, created)

		load("enabled", true)
		gadget:UnitDestroyed(10, 1, GAIA_TEAM)
		assert.same({
			{ name = "lootboxbronze", x = 1000, y = 100, z = 2000, teamID = GAIA_TEAM },
			{ name = "lootdroppod_gold", x = 1000, y = 100, z = 2000, teamID = GAIA_TEAM },
		}, created)
	end)

	it("drops nothing on a high roll", function()
		load("scav_only")
		roll = 0.34
		gadget:UnitDestroyed(10, 1, SCAV_TEAM)

		assert.same({}, created)
	end)

	it("drops nothing and matches no name for any other unit", function()
		load("scav_only")
		for unitDefID = 3, 5 do
			gadget:UnitDestroyed(10, unitDefID, SCAV_TEAM)
		end

		assert.same({}, created)
		assert.equal(0, nameMatches)
	end)

	it("keeps capturing the lootboxes that stand when it is reloaded", function()
		load("disabled", false, { [20] = 4, [21] = 6, [22] = 7, [23] = 8, [24] = 3 })
		gadget:UnitDestroyed(21, 6, SCAV_TEAM)
		gadget:GameFrame(30)

		assert.same({ [20] = 2, [22] = 8, [23] = 16 }, captures)
	end)

	it("counts the lootboxes that stand when it is reloaded for the next tier", function()
		load("scav_only", false, { [20] = 4 })
		gadget:UnitDestroyed(10, 1, SCAV_TEAM)

		assert.equal("lootboxsilver_scav", created[1].name)
	end)

	it("drops the next lootbox as soon after a reload as without lootboxes on the map", function()
		local function framesToDrop(units)
			load("scav_only", false, units)
			local frame = 0
			while #created == 0 and frame < 3000 do
				frame = frame + 30
				gadget:GameFrame(frame)
			end
			return frame
		end

		local empty = framesToDrop()
		assert.is_true(empty < 3000)
		assert.equal(empty, framesToDrop({ [20] = 4, [21] = 6 }))
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/pve_supply_drops.lua"

local SCAV_TEAM = 3

local unitDefs = {
	[1] = { name = "scavbeacon_t1_scav" },
	[2] = { name = "scavbeacon_t4_scav" },
	[3] = { name = "armstump" },
	[4] = { name = "lootboxbronze_scav" },
	[5] = { name = "lootdroppod_gold_scav" },
}

describe("pve_supply_drops", function()
	local gadget, created, roll, nameMatches, defoliated

	local function load(lootboxes)
		created, roll, nameMatches, defoliated = {}, 0.1, 0, 0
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
							return true
						end,
						IsFFA = function()
							return false
						end,
					},
					GetScavTeamID = function()
						return SCAV_TEAM
					end,
					GetScavAllyTeamID = function()
						return 1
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
					return { 0, 1, SCAV_TEAM, 9 }
				end,
				GetModOptions = function()
					return { lootboxes = lootboxes, lootboxes_density = "normal" }
				end,
				GetGaiaTeamID = function()
					return 9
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
end)

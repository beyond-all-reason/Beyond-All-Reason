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
	local shown ---@type table<integer, string> lootbox -> what it was set to when it was created

	---@param units table<integer, integer>? unitID -> unitDefID, on the map before the gadget loads
	---@param dying table<integer, boolean>? the ones in their death animation
	local function load(lootboxes, noScavengers, units, dying)
		created, roll, nameMatches, defoliated, captures, shown = {}, 0.1, 0, 0, {}, {}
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
				GetUnitIsDead = function(unitID)
					return dying ~= nil and dying[unitID] == true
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
				SetUnitNeutral = function(unitID, neutral)
					shown[unitID] = (shown[unitID] or "") .. (neutral and "neutral " or "")
				end,
				SetUnitAlwaysVisible = function(unitID, visible)
					shown[unitID] = (shown[unitID] or "") .. (visible and "visible " or "")
				end,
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

	it("does not capture a lootbox that is dying when it is reloaded", function()
		load("disabled", false, { [20] = 4, [21] = 6 }, { [21] = true })
		gadget:GameFrame(30)

		assert.same({ [20] = 2 }, captures)
	end)

	-- What a dying beacon drops.
	local function nextDrop()
		created = {}
		gadget:UnitDestroyed(10, 1, SCAV_TEAM)
		return created[1].name
	end

	it("captures a new lootbox by its tier until it is gone", function()
		load("disabled")
		for unitID, unitDefID in pairs({ [20] = 4, [21] = 6, [22] = 7, [23] = 8, [24] = 3 }) do
			gadget:UnitCreated(unitID, unitDefID, SCAV_TEAM)
		end
		gadget:GameFrame(30)
		assert.same({ [20] = 2, [21] = 4, [22] = 8, [23] = 16 }, captures)
		assert.same({
			[20] = "neutral visible ",
			[21] = "neutral visible ",
			[22] = "neutral visible ",
			[23] = "neutral visible ",
		}, shown)

		captures = {}
		gadget:UnitDestroyed(21, 6, SCAV_TEAM)
		gadget:GameFrame(60)
		assert.same({ [20] = 2, [22] = 8, [23] = 16 }, captures)
	end)

	it("drops a lootbox a tier above the ones that stand", function()
		-- one box of a tier among three teams: a chance of 0.4 / 3 for the next tier
		for unitDefID, drop in pairs({
			[4] = "lootboxsilver_scav",
			[6] = "lootboxgold_scav",
			[7] = "lootboxplatinum_scav",
			[8] = "lootboxbronze_scav",
		}) do
			load("scav_only")
			assert.equal("lootboxbronze_scav", nextDrop())
			gadget:UnitCreated(20, unitDefID, SCAV_TEAM)
			assert.equal(drop, nextDrop())
			roll = 0.14
			assert.equal("lootboxbronze_scav", nextDrop())
			roll = 0.1
			gadget:UnitDestroyed(20, unitDefID, SCAV_TEAM)
			assert.equal("lootboxbronze_scav", nextDrop())

			load("scav_only", false, { [20] = unitDefID }) -- and after a reload
			assert.equal(drop, nextDrop())
		end
	end)

	it("raises the chance of gold and platinum with each silver and gold lootbox", function()
		for unitDefID, drop in pairs({ [6] = "lootboxgold_scav", [7] = "lootboxplatinum_scav" }) do
			load("scav_only")
			for count = 1, 2 do
				gadget:UnitCreated(20 + count, unitDefID, SCAV_TEAM)
				roll = count * 0.4 / 3 - 0.01
				assert.equal(drop, nextDrop())
				roll = count * 0.4 / 3 + 0.01
				assert.equal("lootboxbronze_scav", nextDrop())
			end
		end
	end)

	it("counts a new lootbox against the next drop", function()
		local function framesToDrop(from)
			local frame = from
			while #created == 0 and frame < from + 3000 do
				frame = frame + 30
				gadget:GameFrame(frame)
			end
			return frame - from
		end

		load("scav_only")
		local empty = framesToDrop(0)
		assert.is_true(empty > 150 and empty < 3000)

		load("scav_only")
		for frame = 30, 150, 30 do
			gadget:GameFrame(frame)
		end
		gadget:UnitCreated(20, 4, SCAV_TEAM)
		assert.is_true(framesToDrop(150) >= empty)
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

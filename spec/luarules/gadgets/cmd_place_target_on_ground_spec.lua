local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("terrain-only weapons", function()
	local function issue(cmd, ground, expired)
		local orders = {}
		local function sighting(id, ally)
			assert.equals(44, id)
			assert.equals(7, ally)
			if not expired then
				return 50, 80, 90
			end
		end
		local env = SpecEnv.new({
			gadget = {},
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
			},
			CMD = { ATTACK = 20 },
			CMDTYPE = {},
			GameCMD = { GHOST_ATTACK = 101, GHOST_SET_TARGET = 102, UNIT_SET_TARGET = 103 },
			Game = {
				mapSizeX = 512,
				mapSizeZ = 512,
				Commands = {
					ReissueOrder = function(...)
						orders[#orders + 1] = { ... }
					end,
				},
			},
			BAR = { Lava = { isVoidWater = true } },
			UnitDefs = { { weapons = { { weaponDef = 1 } } } },
			WeaponDefs = { { customParams = { place_target_on_ground = true } } },
			CallAsTeam = function(team)
				assert.equals(3, team)
				return nil
			end,
			GG = {
				GetLostUnitGhost = function(id, ally)
					assert.equals(99, id)
					return 44, sighting(44, ally)
				end,
			},
			Spring = {
				GetGhostPosition = sighting,
				GetPlayerList = function()
					return { 0 }
				end,
				GetTeamAllyTeamID = function(team)
					assert.equals(3, team)
					return 7
				end,
				GetGroundHeight = function()
					return ground
				end,
				GetUnitPosition = function()
					error("read hidden unit position")
				end,
			},
		})
		env.VFS.Include("luarules/gadgets/cmd_place_target_on_ground.lua")
		local target = cmd == 20 and 99 or 44
		assert.is_false(
			env.gadget:AllowCommand(5, 1, 3, cmd, { target }, { coded = 32 }, 9, 0, false, false, { coded = 128 })
		)
		return orders
	end

	it("uses the last sighting when a unit disappears before an inserted attack arrives", function()
		assert.same({ { 5, 20, { 50, 12, 90 }, { coded = 32 }, 9, { coded = 128 } } }, issue(20, 12))
	end)

	it("keeps inserted ghost commands at their queue position and uses ground height", function()
		assert.same({ { 5, 20, { 50, 12, 90 }, { coded = 32 }, 9, { coded = 128 } } }, issue(101, 12))
		assert.same({ { 5, 103, { 50, 12, 90 }, { coded = 32 }, 9, { coded = 128 } } }, issue(102, 12))
	end)

	it("drops expired sightings and targets in the void", function()
		assert.same({}, issue(20, 12, true))
		assert.same({}, issue(101, 12, true))
		assert.same({}, issue(102, -1))
	end)
end)

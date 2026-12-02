local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("allied reclaim and resurrection", function()
	it(
		"releases a direct rez when the last manual reclaimer leaves, even with an automatic turret still working",
		function()
			local turret, builder, rezbot = 1, 2, 3
			local wreck, target = 42, 32042
			local manualActive, paused = true, false
			local frame = 10
			local env = SpecEnv.new({
				gadget = {},
				gadgetHandler = {
					IsSyncedCode = function()
						return true
					end,
				},
				Game = { maxUnits = 32000, gameSpeed = 30 },
				CMD = {
					RECLAIM = 90,
					RESURRECT = 125,
					WAIT = 5,
					INSERT = 1,
					REMOVE = 2,
					OPT_INTERNAL = 8,
					OPT_ALT = 128,
				},
				math = {
					bit_and = function(value, flag)
						return value == flag and flag or 0
					end,
				},
				Spring = {
					GetFeatureResurrect = function()
						return "armfus"
					end,
					GetGameFrame = function()
						return frame
					end,
					GetUnitAllyTeam = function()
						return 0
					end,
					GetUnitIsDead = function()
						return false
					end,
					GetUnitIsStunned = function()
						return false
					end,
					GetUnitWorkerTask = function(unitID)
						if unitID == turret or (unitID == builder and manualActive) then
							return 90, target
						end
					end,
					GetUnitCurrentCommand = function(unitID, index)
						if unitID == rezbot then
							if paused and index ~= 2 then
								return 5, 8, 11
							end
							return 125, 0, 10, target
						end
						return 90, unitID == turret and 8 or 0, 9, target
					end,
					GiveOrderToUnit = function(unitID, command)
						assert.equal(rezbot, unitID)
						paused = command == 1
					end,
				},
			})
			SpecEnv.include(env, "luarules/gadgets/feature_reclaim_resurrection_policy.lua")
			local gadget = env.gadget
			assert.is_true(gadget:AllowFeatureBuildStep(turret, 0, wreck, 1, -0.01))
			assert.is_true(gadget:AllowFeatureBuildStep(builder, 0, wreck, 1, -0.01))
			assert.is_false(gadget:AllowFeatureBuildStep(rezbot, 1, wreck, 1, 0.01))
			assert.is_true(paused)

			manualActive = false
			frame = 11
			gadget:GameFrame(frame)
			assert.is_false(paused)
			assert.is_false(gadget:AllowFeatureBuildStep(turret, 0, wreck, 1, -0.01))
			assert.is_true(gadget:AllowFeatureBuildStep(rezbot, 1, wreck, 1, 0.01))
			assert.is_false(paused)
		end
	)
end)

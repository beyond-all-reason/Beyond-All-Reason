local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("allied reclaim and resurrection", function()
	local reclaim, resurrect = 90, 125
	for _, case in ipairs({
		{ name = "direct rez against reclaim", first = reclaim, direct = resurrect, step = -0.01 },
		{ name = "direct reclaim against area rez", first = resurrect, direct = reclaim, step = 0.01 },
	}) do
		it(case.name .. " takes over when the last manual worker leaves", function()
			local automatic, manual, challenger = 1, 2, 3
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
					RECLAIM = reclaim,
					RESURRECT = resurrect,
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
						if unitID == automatic or (unitID == manual and manualActive) then
							return case.first, target
						end
					end,
					GetUnitCurrentCommand = function(unitID, index)
						if unitID == challenger then
							if paused and index ~= 2 then
								return 5, 8, 11
							end
							return case.direct, 0, 10, target
						end
						if unitID == automatic and not manualActive and case.first == resurrect then
							return case.first, 0, 9, 100, 10, 100, 200
						end
						return case.first, unitID == automatic and 8 or 0, 9, target
					end,
					GiveOrderToUnit = function(unitID, command)
						assert.equal(challenger, unitID)
						paused = command == 1
					end,
				},
			})
			SpecEnv.include(env, "luarules/gadgets/feature_reclaim_resurrection_policy.lua")
			local gadget = env.gadget
			assert.is_true(gadget:AllowFeatureBuildStep(automatic, 0, wreck, 1, case.step))
			assert.is_true(gadget:AllowFeatureBuildStep(manual, 0, wreck, 1, case.step))
			assert.is_false(gadget:AllowFeatureBuildStep(challenger, 1, wreck, 1, -case.step))
			assert.is_true(paused)

			manualActive = false
			frame = 11
			gadget:GameFrame(frame)
			assert.is_false(paused)
			assert.is_false(gadget:AllowFeatureBuildStep(automatic, 0, wreck, 1, case.step))
			assert.is_true(gadget:AllowFeatureBuildStep(challenger, 1, wreck, 1, -case.step))
			assert.is_false(paused)
		end)
	end
end)

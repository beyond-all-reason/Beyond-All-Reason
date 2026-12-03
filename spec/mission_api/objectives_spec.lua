local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- The real condition definitions, so event triggers carry the real Event type.
-- (Trigger files read GG['MissionAPI'].Modules at include time.)
MissionApiBuilder.new():Install()
MissionSpecEnv.registerModules(env)
local conditionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	.LoadConditionDefinitions()
local T = conditionDefinitions.Types

local Objectives = MissionSpecEnv.include(env, "luarules/mission_api/objectives.lua")
local Stages = MissionSpecEnv.include(env, "luarules/mission_api/stages.lua")

describe("mission_api.objectives", function()
	---@type table
	local missionApi

	-- A mission to build up with the mock's With* methods.
	local function mission()
		-- The real Stages and Objectives call into each other, so both replace the mock's stubs.
		return MissionApiBuilder.new()
			:WithConditionDefinitions(conditionDefinitions)
			:WithModule("Stages", Stages)
			:WithModule("Objectives", Objectives)
	end

	local function install(builder)
		missionApi = builder:Install()
	end

	before_each(function()
		install(mission())
	end)

	describe("ChangeStage", function()
		it("makes the stage current and activates the objectives it lists", function()
			install(
				mission()
					:WithStage("s1")
					:WithStage("s2", { objectives = { "listed" } })
					:WithObjective("listed", { active = false, completed = false })
					:WithObjective("unlisted", { active = false, completed = false })
					:WithCurrentStage("s1")
			)

			Stages.ChangeStage("s2")

			assert.are.equal("s2", missionApi.CurrentStageID)
			assert.is_true(missionApi.Objectives.listed.active)
			assert.is_false(missionApi.Objectives.unlisted.active)
		end)

		it("takes every objective the left stage lists out of play, triggers included, and no other", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "unfinished", "finished" } })
					:WithStage("s2")
					:WithObjective("unfinished", { active = true, completed = false })
					:WithObjective("finished", { active = true, completed = true })
					:WithObjective("free", { active = true, completed = false })
					:WithObjectiveTrigger("unfinished", { settings = { active = true }, conditions = { {} } })
					:WithCurrentStage("s1")
			)

			Stages.ChangeStage("s2")

			assert.is_false(missionApi.Objectives.unfinished.active)
			assert.is_false(missionApi.Triggers.__objective_unfinished.settings.active)
			assert.is_false(missionApi.Objectives.finished.active)
			assert.is_true(missionApi.Objectives.free.active)
		end)

		it("cancels the unfinished objectives the left stage lists, and not the finished ones", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "unfinished", "finished" } })
					:WithStage("s2")
					:WithObjective("unfinished", { active = true, completed = false, onCanceled = "gone" })
					:WithObjective("finished", { active = true, completed = true, onCanceled = "kept" })
					:WithTrigger("gone", { conditions = { { type = T.Event } } })
					:WithTrigger("kept", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			Stages.ChangeStage("s2")

			assert.is_true(missionApi.Objectives.unfinished.canceled)
			assert.is_nil(missionApi.Objectives.finished.canceled)
			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.gone.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("carries an objective listed by both stages over untouched", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "carried" } })
					:WithStage("s2", { objectives = { "carried" } })
					:WithObjective(
						"carried",
						{ active = true, completed = false, onActivated = "on", onCanceled = "off" }
					)
					:WithObjectiveTrigger("carried", { settings = { active = true }, conditions = { {} } })
					:WithTrigger("on", { conditions = { { type = T.Event } } })
					:WithTrigger("off", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			Stages.ChangeStage("s2")

			assert.is_true(missionApi.Objectives.carried.active)
			assert.is_true(missionApi.Triggers.__objective_carried.settings.active)
			assert.is_nil(missionApi.Objectives.carried.canceled)
			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("does nothing for a stage that does not exist", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithObjective("obj1", { active = true, completed = false })
					:WithCurrentStage("s1")
			)

			Stages.ChangeStage("nowhere")

			assert.are.equal("s1", missionApi.CurrentStageID)
			assert.is_true(missionApi.Objectives.obj1.active)
			assert.is_nil(missionApi.Objectives.obj1.canceled)
		end)
	end)

	describe("ActivateStage", function()
		it("makes the stage current and activates every objective it lists", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "a", "b" } })
					:WithObjective("a", { active = false, completed = false })
					:WithObjective("b", { active = false, completed = false })
					:WithObjective("c", { active = false, completed = false })
			)

			Stages.ActivateStage("s1")

			assert.are.equal("s1", missionApi.CurrentStageID)
			assert.is_true(missionApi.Objectives.a.active)
			assert.is_true(missionApi.Objectives.b.active)
			assert.is_false(missionApi.Objectives.c.active)
		end)

		it("activates the trigger each listed objective names in onActivated, once the stage is current", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "a", "b" } })
					:WithObjective("a", { active = false, completed = false, onActivated = "beganA" })
					:WithObjective("b", { active = false, completed = false, onActivated = "beganB" })
					:WithTrigger("beganA", { conditions = { { type = T.Event } } })
					:WithTrigger("beganB", { conditions = { { type = T.Event } } })
			)

			Stages.ActivateStage("s1")

			assert.are.equal(2, #missionApi.calls.activateTrigger)
			assert.are.equal("s1", missionApi.calls.activateTrigger[1].stageID)
			assert.are.equal("s1", missionApi.calls.activateTrigger[2].stageID)
		end)

		it("does nothing for a stage that does not exist", function()
			install(mission():WithObjective("a", { active = false, completed = false }))

			Stages.ActivateStage("nowhere")

			assert.is_nil(missionApi.CurrentStageID)
			assert.is_false(missionApi.Objectives.a.active)
		end)
	end)

	describe("ActivateObjective", function()
		it("flips the objective on and enables its synthesized trigger", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = false })
					:WithObjectiveTrigger("obj1", { settings = { active = false }, conditions = { {} } })
			)

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
			assert.is_true(missionApi.Triggers.__objective_obj1.settings.active)
		end)

		it("flips on an objective that has no synthesized trigger", function()
			install(mission():WithObjective("obj1", { active = false, completed = false }))

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
		end)

		it("activates the trigger the objective names in onActivated", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = false, onActivated = "began" })
					:WithTrigger("began", { conditions = { { type = T.Event } } })
			)

			Objectives.ActivateObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.began.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("clears the canceled mark", function()
			install(mission():WithObjective("obj1", { active = false, completed = false, canceled = true }))

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
			assert.is_false(missionApi.Objectives.obj1.canceled)
		end)

		it("is a no-op on an active objective", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false, onActivated = "began" })
					:WithTrigger("began", { conditions = { { type = T.Event } } })
			)

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("is a no-op on a completed objective", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = true, onActivated = "began" })
					:WithObjectiveTrigger("obj1", { settings = { active = false }, conditions = { {} } })
					:WithTrigger("began", { conditions = { { type = T.Event } } })
			)

			Objectives.ActivateObjective("obj1")

			assert.is_false(missionApi.Objectives.obj1.active)
			assert.is_false(missionApi.Triggers.__objective_obj1.settings.active)
			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("is denied for a listed objective while none of its stages is current", function()
			install(
				mission()
					:WithStage("s1")
					:WithStage("s2", { objectives = { "obj1" } })
					:WithObjective("obj1", { active = false, completed = false, onActivated = "began" })
					:WithObjectiveTrigger("obj1", { settings = { active = false }, conditions = { {} } })
					:WithTrigger("began", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			Objectives.ActivateObjective("obj1")

			assert.is_false(missionApi.Objectives.obj1.active)
			assert.is_false(missionApi.Triggers.__objective_obj1.settings.active)
			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("is allowed for a listed objective while one of its stages is current", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2", { objectives = { "obj1" } })
					:WithObjective("obj1", { active = false, completed = false })
					:WithCurrentStage("s2")
			)

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
		end)

		it("is allowed from any stage for an objective listed in no stage", function()
			install(
				mission()
					:WithStage("s1")
					:WithObjective("obj1", { active = false, completed = false })
					:WithCurrentStage("s1")
			)

			Objectives.ActivateObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.active)
		end)
	end)

	describe("CancelObjective", function()
		it("marks the objective canceled and takes it out of play, unfinished", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false })
					:WithObjectiveTrigger("obj1", { settings = { active = true }, conditions = { {} } })
			)

			Objectives.CancelObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.canceled)
			assert.is_false(missionApi.Objectives.obj1.active)
			assert.is_false(missionApi.Triggers.__objective_obj1.settings.active)
			assert.is_false(missionApi.Objectives.obj1.completed)
		end)

		it("activates the trigger the objective names in onCanceled", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false, onCanceled = "gone" })
					:WithTrigger("gone", { conditions = { { type = T.Event } } })
			)

			Objectives.CancelObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.gone.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("is a no-op on a completed objective", function()
			install(mission():WithObjective("obj1", { active = false, completed = true }))

			Objectives.CancelObjective("obj1")

			assert.is_nil(missionApi.Objectives.obj1.canceled)
		end)

		it("is a no-op on a canceled objective", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = false, canceled = true, onCanceled = "gone" })
					:WithTrigger("gone", { conditions = { { type = T.Event } } })
			)

			Objectives.CancelObjective("obj1")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("leaves the gate unsatisfied until the objective is activated and completed", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1", "obj2" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2" })
					:WithObjective("obj2", { active = true, completed = true, nextStage = "s2" })
					:WithCurrentStage("s1")
			)

			Objectives.CancelObjective("obj1")
			assert.are.equal("s1", missionApi.CurrentStageID)

			Objectives.ActivateObjective("obj1")
			assert.is_false(missionApi.Objectives.obj1.canceled)

			Objectives.CompleteObjective("obj1")
			assert.are.equal("s2", missionApi.CurrentStageID)
		end)
	end)

	describe("TryAdvanceStage", function()
		it("does nothing for an objective that is not completed", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2" })
					:WithCurrentStage("s1")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)

			assert.are.equal("s1", missionApi.CurrentStageID)
		end)

		it("does nothing for an objective without a nextStage", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithObjective("obj1", { active = true, completed = true })
					:WithCurrentStage("s1")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)

			assert.are.equal("s1", missionApi.CurrentStageID)
		end)

		it("does nothing when the current stage does not exist", function()
			install(
				mission()
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = true, nextStage = "s2" })
					:WithCurrentStage("nowhere")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)

			assert.are.equal("nowhere", missionApi.CurrentStageID)
		end)

		it("advances when the objective is the only one in the stage with its nextStage", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = true, nextStage = "s2" })
					:WithCurrentStage("s1")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)

			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("waits for every objective in the stage sharing the nextStage", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1", "obj2" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = true, nextStage = "s2" })
					:WithObjective("obj2", { active = true, completed = false, nextStage = "s2" })
					:WithCurrentStage("s1")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)
			assert.are.equal("s1", missionApi.CurrentStageID)

			missionApi.Objectives.obj2.completed = true
			Objectives.TryAdvanceStage(missionApi.Objectives.obj2)
			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("ignores objectives in the stage with a different nextStage", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1", "obj2" } })
					:WithStage("s2")
					:WithStage("s3")
					:WithObjective("obj1", { active = true, completed = true, nextStage = "s2" })
					:WithObjective("obj2", { active = true, completed = false, nextStage = "s3" })
					:WithCurrentStage("s1")
			)

			Objectives.TryAdvanceStage(missionApi.Objectives.obj1)

			assert.are.equal("s2", missionApi.CurrentStageID)
		end)
	end)

	describe("ReportProgress", function()
		it("records the progress and activates the trigger named by onProgress", function()
			install(
				mission()
					:WithObjective(
						"obj1",
						{ active = true, completed = false, progress = 0, target = 5, onProgress = "stepped" }
					)
					:WithTrigger("stepped", { conditions = { { type = T.Event } } })
			)

			Objectives.ReportProgress("obj1", 2)

			assert.are.equal(2, missionApi.Objectives.obj1.progress)
			assert.is_false(missionApi.Objectives.obj1.completed)
			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.stepped.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("ignores a value that has not changed", function()
			install(
				mission()
					:WithObjective(
						"obj1",
						{ active = true, completed = false, progress = 2, target = 5, onProgress = "stepped" }
					)
					:WithTrigger("stepped", { conditions = { { type = T.Event } } })
			)

			Objectives.ReportProgress("obj1", 2)

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("is a no-op on a completed objective", function()
			install(mission():WithObjective("obj1", { active = true, completed = true, progress = 5, target = 5 }))

			Objectives.ReportProgress("obj1", 2)

			assert.are.equal(5, missionApi.Objectives.obj1.progress)
		end)
	end)

	describe("FailObjective", function()
		it("completes the objective and marks it failed", function()
			install(mission():WithObjective("obj1", { active = true, completed = false }))

			Objectives.FailObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.completed)
			assert.is_true(missionApi.Objectives.obj1.failed)
		end)

		it("fails a canceled objective and clears the mark", function()
			install(mission():WithObjective("obj1", { active = false, completed = false, canceled = true }))

			Objectives.FailObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.failed)
			assert.is_false(missionApi.Objectives.obj1.canceled)
		end)

		it("is a no-op on a completed objective", function()
			install(mission():WithObjective("obj1", { active = true, completed = true }))

			Objectives.FailObjective("obj1")

			assert.is_nil(missionApi.Objectives.obj1.failed)
		end)

		it("does not mark a success as failed", function()
			install(mission():WithObjective("obj1", { active = true, completed = false }))
			Objectives.CompleteObjective("obj1")
			Objectives.FailObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.completed)
			assert.is_nil(missionApi.Objectives.obj1.failed)
		end)

		it("activates the trigger the objective names in onFailed", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false, onFailed = "failed" })
					:WithTrigger("failed", { conditions = { { type = T.Event } } })
			)

			Objectives.FailObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.failed.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("leaves the trigger named in onCompleted alone", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false, onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
			)

			Objectives.FailObjective("obj1")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("activates the trigger while the objective's stage is still current", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onFailed = "failed" })
					:WithTrigger("failed", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			missionApi.Modules.Batch.Run(Objectives.FailObjective, "obj1")

			assert.are.equal("s1", missionApi.calls.activateTrigger[1].stageID)
			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("advances the stage through the gate, so a failure cannot softlock it", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2" })
					:WithCurrentStage("s1")
			)

			Objectives.FailObjective("obj1")

			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("lets a stage change from the trigger stand instead of running the gate", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithStage("s9")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onFailed = "failed" })
					:WithTrigger("failed", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)
			-- The trigger's actions, as the gadget runs them when the batch ends:
			missionApi.ActivateTrigger = function()
				missionApi.Modules.Batch.Defer(Stages.ChangeStage, "s9")
			end
			local changesBefore = Stages.GetChangeCount()

			missionApi.Modules.Batch.Run(Objectives.FailObjective, "obj1")

			assert.are.equal("s9", missionApi.CurrentStageID)
			assert.are.equal(changesBefore + 1, Stages.GetChangeCount())
		end)
	end)

	describe("CompleteObjective", function()
		it("completes the objective", function()
			install(mission():WithObjective("obj1", { active = true, completed = false }))

			Objectives.CompleteObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.completed)
			assert.is_nil(missionApi.Objectives.obj1.failed)
		end)

		it("completes a canceled objective and clears the mark", function()
			install(mission():WithObjective("obj1", { active = false, completed = false, canceled = true }))

			Objectives.CompleteObjective("obj1")

			assert.is_true(missionApi.Objectives.obj1.completed)
			assert.is_false(missionApi.Objectives.obj1.canceled)
		end)

		it("is a no-op on a completed objective", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = true, onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
			)

			Objectives.CompleteObjective("obj1")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("activates the trigger the objective names in onCompleted", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false, onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithTrigger("other", { conditions = { { type = T.Event } } })
			)

			Objectives.CompleteObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.done.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("activates nothing when the objective names no trigger", function()
			install(
				mission()
					:WithObjective("obj1", { active = true, completed = false })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
			)

			Objectives.CompleteObjective("obj1")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("activates nothing when the event trigger is limited to other difficulties", function()
			install(mission():WithObjective("obj1", { active = true, completed = false, onCompleted = "removed" }))

			Objectives.CompleteObjective("obj1")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)

		it("activates the trigger while the objective's stage is still current", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			missionApi.Modules.Batch.Run(Objectives.CompleteObjective, "obj1")

			assert.are.equal("s1", missionApi.calls.activateTrigger[1].stageID)
			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("advances the stage through the gate when the trigger does not change it", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)

			Objectives.CompleteObjective("obj1")

			assert.are.equal("s2", missionApi.CurrentStageID)
		end)

		it("lets a stage change from the trigger stand instead of running the gate", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithStage("s9")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)
			-- The trigger's actions, as the gadget runs them when the batch ends:
			missionApi.ActivateTrigger = function()
				missionApi.Modules.Batch.Defer(Stages.ChangeStage, "s9")
			end
			local changesBefore = Stages.GetChangeCount()

			missionApi.Modules.Batch.Run(Objectives.CompleteObjective, "obj1")

			assert.are.equal("s9", missionApi.CurrentStageID)
			assert.are.equal(changesBefore + 1, Stages.GetChangeCount())
		end)

		it("counts a change back into the same stage as a change", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1" } })
					:WithStage("s2")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onCompleted = "done" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)
			missionApi.ActivateTrigger = function()
				missionApi.Modules.Batch.Defer(Stages.ChangeStage, "s1")
			end
			local changesBefore = Stages.GetChangeCount()

			missionApi.Modules.Batch.Run(Objectives.CompleteObjective, "obj1")

			assert.are.equal("s1", missionApi.CurrentStageID)
			assert.are.equal(changesBefore + 1, Stages.GetChangeCount())
		end)

		it("advances to its own next stage before an objective its trigger completes", function()
			install(
				mission()
					:WithStage("s1", { objectives = { "obj1", "obj2" } })
					:WithStage("s2")
					:WithStage("s3")
					:WithObjective("obj1", { active = true, completed = false, nextStage = "s2", onCompleted = "done" })
					:WithObjective("obj2", { active = true, completed = false, nextStage = "s3" })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
					:WithCurrentStage("s1")
			)
			-- obj1's trigger completes obj2, whose gate comes after obj1's:
			missionApi.ActivateTrigger = function()
				missionApi.Modules.Batch.Defer(Objectives.CompleteObjective, "obj2")
			end
			local changesBefore = Stages.GetChangeCount()

			missionApi.Modules.Batch.Run(Objectives.CompleteObjective, "obj1")

			assert.are.equal("s2", missionApi.CurrentStageID)
			assert.are.equal(changesBefore + 1, Stages.GetChangeCount())
		end)
	end)
	describe("UpdateObjective", function()
		it("adds one to the progress and activates the trigger named by onProgress", function()
			install(
				mission()
					:WithObjective(
						"obj1",
						{ active = true, completed = false, progress = 2, target = 5, onProgress = "stepped" }
					)
					:WithTrigger("stepped", { conditions = { { type = T.Event } } })
			)

			Objectives.UpdateObjective("obj1")

			assert.are.equal(3, missionApi.Objectives.obj1.progress)
			assert.is_false(missionApi.Objectives.obj1.completed)
			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.stepped.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("completes the objective when the progress reaches the target, without onProgress", function()
			local objective = { active = true, completed = false, progress = 4, target = 5 }
			objective.onProgress = "stepped"
			objective.onCompleted = "done"
			install(
				mission()
					:WithObjective("obj1", objective)
					:WithTrigger("stepped", { conditions = { { type = T.Event } } })
					:WithTrigger("done", { conditions = { { type = T.Event } } })
			)

			Objectives.UpdateObjective("obj1")

			assert.are.equal(5, missionApi.Objectives.obj1.progress)
			assert.is_true(missionApi.Objectives.obj1.completed)
			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.done.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("completes the objective on the first update when the target is one", function()
			install(mission():WithObjective("obj1", { active = true, completed = false, target = 1 }))

			Objectives.UpdateObjective("obj1")

			assert.are.equal(1, missionApi.Objectives.obj1.progress)
			assert.is_true(missionApi.Objectives.obj1.completed)
		end)

		it("is a no-op on a completed objective", function()
			install(mission():WithObjective("obj1", { active = true, completed = true, progress = 0 }))

			Objectives.UpdateObjective("obj1")

			assert.are.equal(0, missionApi.Objectives.obj1.progress)
		end)

		it("is a no-op on an inactive objective", function()
			install(mission():WithObjective("obj1", { active = false, completed = false, progress = 0, target = 2 }))

			Objectives.UpdateObjective("obj1")

			assert.are.equal(0, missionApi.Objectives.obj1.progress)
		end)
	end)

	describe("HideObjective and ShowObjective", function()
		it("flip hidden and nothing else", function()
			install(mission():WithObjective("obj1", { active = false, completed = false }))

			Objectives.HideObjective("obj1")
			assert.is_true(missionApi.Objectives.obj1.hidden)
			assert.is_false(missionApi.Objectives.obj1.active)

			Objectives.ShowObjective("obj1")
			assert.is_false(missionApi.Objectives.obj1.hidden)
			assert.is_false(missionApi.Objectives.obj1.active)
		end)

		it("activates onHidden when a shown objective is hidden", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = false, hidden = false, onHidden = "vanished" })
					:WithTrigger("vanished", { conditions = { { type = T.Event } } })
			)

			Objectives.HideObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.vanished.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("activates onShown when a hidden objective is shown", function()
			install(
				mission()
					:WithObjective("obj1", { active = false, completed = false, hidden = true, onShown = "revealed" })
					:WithTrigger("revealed", { conditions = { { type = T.Event } } })
			)

			Objectives.ShowObjective("obj1")

			assert.are.equal(1, #missionApi.calls.activateTrigger)
			assert.are.equal(missionApi.Triggers.revealed.conditions[1], missionApi.calls.activateTrigger[1].condition)
		end)

		it("fires nothing when hiding a hidden objective, showing a shown one", function()
			install(
				mission()
					:WithObjective("hiddenOne", { hidden = true, onHidden = "vanished" })
					:WithObjective("shownOne", { hidden = false, onShown = "revealed" })
					:WithTrigger("vanished", { conditions = { { type = T.Event } } })
					:WithTrigger("revealed", { conditions = { { type = T.Event } } })
			)

			Objectives.HideObjective("hiddenOne")
			Objectives.ShowObjective("shownOne")

			assert.are.equal(0, #missionApi.calls.activateTrigger)
		end)
	end)
end)

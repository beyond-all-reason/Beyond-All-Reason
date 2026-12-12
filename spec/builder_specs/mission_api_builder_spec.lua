local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")

describe("MissionApiBuilder", function()

	describe("Build", function()
		it("creates the canonical GG['MissionAPI'] shape", function()
			local api = MissionApiBuilder.new():Build()

			assert.are.equal(1, api.Difficulty)
			assert.are.same({}, api.trackedUnitIDs)
			assert.are.same({}, api.trackedUnitNames)
			assert.are.same({}, api.trackedFeatureIDs)
			assert.are.same({}, api.trackedFeatureNames)
			assert.are.same({}, api.markerNames)
			assert.are.same({}, api.soundFiles)
			assert.are.same({}, api.soundQueue)
			assert.are.same({}, api.Objectives)
			assert.are.same({}, api.Stages)
			assert.are.same({}, api.Triggers)
			assert.are.same({}, api.Actions)
			assert.is_nil(api.CurrentStageID)
			assert.is_table(api.Modules)
		end)

		it("loads the real ParameterTypes module by default", function()
			local api = MissionApiBuilder.new():Build()

			assert.is_table(api.Modules.ParameterTypes)
			assert.is_table(api.Modules.ParameterTypes.Types)
		end)

		it("omits ParameterTypes when disabled", function()
			local api = MissionApiBuilder.new():WithoutParameterTypes():Build()

			assert.is_nil(api.Modules.ParameterTypes)
		end)

		it("exposes all module stubs", function()
			local api = MissionApiBuilder.new():Build()

			assert.is_function(api.Modules.Tracking.TrackUnit)
			assert.is_function(api.Modules.Loadout.SpawnUnitLoadout)
			assert.is_function(api.Modules.Sounds.PlaySound)
			assert.is_function(api.Modules.Stages.ChangeStage)
			assert.is_function(api.Modules.Objectives.UpdateObjective)
		end)

		it("gives each built mock its own state", function()
			local apiA = MissionApiBuilder.new():Build()
			local apiB = MissionApiBuilder.new():Build()

			apiA.Modules.Tracking.TrackUnit("bots", 1)

			assert.is_false(apiA.Modules.Tracking.IsUnitNameUntracked("bots"))
			assert.is_true(apiB.Modules.Tracking.IsUnitNameUntracked("bots"))
		end)
	end)

	describe("mission data", function()
		it("seeds objectives, stages, triggers and actions", function()
			local api = MissionApiBuilder.new()
				:WithObjective("obj1", { textKey = "kill", amount = 3 })
				:WithStage("stage1", { objectives = { "obj1" } })
				:WithCurrentStage("stage1")
				:WithTrigger("trig1", { type = "MissionStarted" })
				:WithAction("act1", { type = "Victory" })
				:Build()

			assert.are.equal(3, api.Objectives.obj1.amount)
			assert.are.same({ "obj1" }, api.Stages.stage1.objectives)
			assert.are.equal("stage1", api.CurrentStageID)
			assert.are.equal("MissionStarted", api.Triggers.trig1.conditions[1].type)
			assert.are.equal("Victory", api.Actions.act1.type)
		end)

		it("seeds markers, sound files and loadouts", function()
			local position = { x = 1, y = 2, z = 3 }
			local api = MissionApiBuilder.new()
				:WithMarker("base", position)
				:WithSoundFile("intro.wav", 120)
				:WithUnitLoadout({ { unitDefName = "armcom" } })
				:WithFeatureLoadout({ { featureDefName = "tree" } })
				:WithDifficulty(2)
				:Build()

			assert.are.same(position, api.markerNames.base)
			assert.are.equal(120, api.soundFiles["intro.wav"])
			assert.are.equal("armcom", api.UnitLoadout[1].unitDefName)
			assert.are.equal("tree", api.FeatureLoadout[1].featureDefName)
			assert.are.equal(2, api.Difficulty)
		end)

		it("seeds action and condition definitions", function()
			local api = MissionApiBuilder.new()
				:WithActionDefinitions({ Victory = {} })
				:WithConditionDefinitions({ MissionStarted = {} })
				:Build()

			assert.is_table(api.ActionDefinitions.Victory)
			assert.is_table(api.ConditionDefinitions.MissionStarted)
		end)
	end)

	describe("Modules.Tracking", function()
		it("seeds tracked units bidirectionally", function()
			local api = MissionApiBuilder.new():WithTrackedUnit("bots", 101):WithTrackedUnit("bots", 102):Build()

			assert.is_true(api.trackedUnitIDs.bots[101])
			assert.is_true(api.trackedUnitIDs.bots[102])
			assert.is_true(api.trackedUnitNames[101].bots)
			assert.is_false(api.Modules.Tracking.IsUnitNameUntracked("bots"))
			assert.is_true(api.Modules.Tracking.DoesUnitHaveName(101, "bots"))
		end)

		it("seeds tracked features bidirectionally", function()
			local api = MissionApiBuilder.new():WithTrackedFeature("wreck", 7):Build()

			assert.is_true(api.trackedFeatureIDs.wreck[7])
			assert.is_true(api.trackedFeatureNames[7].wreck)
			assert.is_false(api.Modules.Tracking.IsFeatureNameUntracked("wreck"))
			assert.is_true(api.Modules.Tracking.DoesFeatureHaveName(7, "wreck"))
		end)

		it("reports untracked names and ids", function()
			local api = MissionApiBuilder.new():Build()

			assert.is_true(api.Modules.Tracking.IsUnitNameUntracked("ghost"))
			assert.is_true(api.Modules.Tracking.IsUnitIDUntracked(999))
			assert.is_true(api.Modules.Tracking.IsFeatureNameUntracked("ghost"))
			assert.is_true(api.Modules.Tracking.IsFeatureIDUntracked(999))
		end)

		it("tracks units at runtime", function()
			local api = MissionApiBuilder.new():Build()

			api.Modules.Tracking.TrackUnit("scout", 5)

			assert.is_true(api.trackedUnitIDs.scout[5])
			assert.is_true(api.trackedUnitNames[5].scout)
		end)

		it("untracks a unit id and cleans up empty name entries", function()
			local api = MissionApiBuilder.new():WithTrackedUnit("solo", 1):Build()

			api.Modules.Tracking.UntrackUnitID(1)

			assert.is_nil(api.trackedUnitIDs.solo)
			assert.is_nil(api.trackedUnitNames[1])
		end)

		it("untracks a unit name and cleans up empty id entries", function()
			local api = MissionApiBuilder.new():WithTrackedUnit("pair", 1):WithTrackedUnit("pair", 2):Build()

			api.Modules.Tracking.UntrackUnitName("pair")

			assert.is_nil(api.trackedUnitIDs.pair)
			assert.is_nil(api.trackedUnitNames[1])
			assert.is_nil(api.trackedUnitNames[2])
		end)

		it("keeps other names when untracking an id with multiple names", function()
			local api = MissionApiBuilder.new():WithTrackedUnit("alpha", 1):WithTrackedUnit("beta", 1):Build()

			api.Modules.Tracking.UntrackUnitName("alpha")

			assert.is_nil(api.trackedUnitIDs.alpha)
			assert.is_true(api.trackedUnitIDs.beta[1])
			assert.is_true(api.trackedUnitNames[1].beta)
		end)
	end)

	describe("module call tracking", function()
		it("records Loadout calls", function()
			local api = MissionApiBuilder.new():Build()

			api.Modules.Loadout.SpawnUnitLoadout({ "a" })
			api.Modules.Loadout.SpawnFeatureLoadout({ "b" })
			local unitIDs = api.Modules.Loadout.SpawnUnitGroup({ bot = 2 }, { x = 1, z = 2 }, 3, "west", "wave")

			assert.are.equal(1, #api.calls.spawnUnitLoadout)
			assert.are.same({ "a" }, api.calls.spawnUnitLoadout[1].loadout)
			assert.are.same({
				{
					unitDefCounts = { bot = 2 },
					position = { x = 1, z = 2 },
					teamID = 3,
					orientation = "west",
					unitName = "wave",
				},
			}, api.calls.spawnUnitGroup)
			assert.are.same({ 1, 2 }, unitIDs)
			assert.are.equal(1, #api.calls.spawnFeatureLoadout)
			assert.are.same({ "b" }, api.calls.spawnFeatureLoadout[1].loadout)
		end)

		it("records Sounds calls", function()
			local api = MissionApiBuilder.new():Build()
			local position = { x = 1, y = 2, z = 3 }

			api.Modules.Sounds.PlaySound("a.wav", 0.5, position)
			api.Modules.Sounds.EnqueueSound("b.wav", 1, nil)
			api.Modules.Sounds.ProcessSoundQueue(30)

			assert.are.equal(1, #api.calls.playSound)
			assert.are.equal("a.wav", api.calls.playSound[1].soundfile)
			assert.are.equal(0.5, api.calls.playSound[1].volume)
			assert.are.same(position, api.calls.playSound[1].position)
			assert.are.equal(1, #api.calls.enqueueSound)
			assert.are.equal("b.wav", api.calls.enqueueSound[1].soundfile)
			assert.are.equal(1, #api.calls.processSoundQueue)
			assert.are.equal(30, api.calls.processSoundQueue[1].frame)
		end)

		it("records Stages and Objectives calls", function()
			local api = MissionApiBuilder.new():Build()
			local objective = { textKey = "kill" }

			api.Modules.Stages.ChangeStage("stage2")
			api.Modules.Objectives.TryAdvanceStage(objective)
			api.Modules.Objectives.CompleteObjective("obj1")
			api.Modules.Objectives.UpdateObjective("obj1")
			api.Modules.Objectives.ReportProgress("obj1", 2)
			api.Modules.Objectives.EchoObjectiveUpdate("obj1", objective)

			assert.are.equal("stage2", api.calls.changeStage[1].stageID)
			assert.are.same(objective, api.calls.tryAdvanceStage[1].objective)

			assert.are.equal("obj1", api.calls.completeObjective[1].objectiveID)
			assert.are.equal("obj1", api.calls.updateObjective[1].objectiveID)

			local progress = api.calls.reportProgress[1]
			assert.are.equal("obj1", progress.objectiveID)
			assert.are.equal(2, progress.progress)

			assert.are.equal("obj1", api.calls.echoObjectiveUpdate[1].objectiveID)
		end)

		it("clears every tracked call list via clearCalls", function()
			local api = MissionApiBuilder.new():Build()

			api.Modules.Loadout.SpawnUnitLoadout({})
			api.Modules.Loadout.SpawnUnitGroup({ bot = 1 }, { x = 0, z = 0 }, 0)
			api.Modules.Loadout.SpawnFeatureLoadout({})
			api.Modules.Sounds.PlaySound("a.wav")
			api.Modules.Sounds.EnqueueSound("b.wav")
			api.Modules.Sounds.ProcessSoundQueue(1)
			api.Modules.Stages.ChangeStage("s")
			api.Modules.Objectives.TryAdvanceStage({})
			api.Modules.Objectives.CompleteObjective("o")
			api.Modules.Objectives.UpdateObjective("o")
			api.Modules.Objectives.ReportProgress("o", 1)
			api.Modules.Objectives.EchoObjectiveUpdate("o", {})

			api.clearCalls()

			assert.are.equal(0, #api.calls.spawnUnitLoadout)
			assert.are.equal(0, #api.calls.spawnUnitGroup)
			assert.are.equal(0, #api.calls.spawnFeatureLoadout)
			assert.are.equal(0, #api.calls.playSound)
			assert.are.equal(0, #api.calls.enqueueSound)
			assert.are.equal(0, #api.calls.processSoundQueue)
			assert.are.equal(0, #api.calls.changeStage)
			assert.are.equal(0, #api.calls.tryAdvanceStage)
			assert.are.equal(0, #api.calls.completeObjective)
			assert.are.equal(0, #api.calls.updateObjective)
			assert.are.equal(0, #api.calls.reportProgress)
			assert.are.equal(0, #api.calls.echoObjectiveUpdate)
		end)
	end)

	describe("WithModule", function()
		it("overrides individual module functions", function()
			local api = MissionApiBuilder.new()
				:WithModule("Loadout", {
					SpawnFeatureLoadout = function()
						return { "overridden" }
					end,
				})
				:Build()

			assert.are.same({ "overridden" }, api.Modules.Loadout.SpawnFeatureLoadout({}))
			-- untouched functions remain available
			assert.is_function(api.Modules.Loadout.SpawnUnitLoadout)
		end)

		it("adds entirely new modules", function()
			local api = MissionApiBuilder.new()
				:WithModule("Custom", {
					DoThing = function()
						return 42
					end,
				})
				:Build()

			assert.are.equal(42, api.Modules.Custom.DoThing())
		end)
	end)

	describe("Install", function()
		it("assigns the mock to GG['MissionAPI'] and returns it", function()
			local api = MissionApiBuilder.new():WithDifficulty(3):Install()

			assert.are.equal(api, GG["MissionAPI"])
			assert.are.equal(3, GG["MissionAPI"].Difficulty)
		end)

		it("keeps the GG['MissionAPI'] table identity stable across installs", function()
			local first = MissionApiBuilder.new():Install()
			local second = MissionApiBuilder.new():WithDifficulty(5):Install()

			assert.are.equal(first, second)
			assert.are.equal(first, GG["MissionAPI"])
			assert.are.equal(5, first.Difficulty)
		end)

		it("clears state left over from a previous install", function()
			MissionApiBuilder.new():WithTrackedUnit("bots", 1):WithCurrentStage("s1"):Install()
			local api = MissionApiBuilder.new():Install()

			assert.are.same({}, api.trackedUnitIDs)
			assert.is_nil(api.CurrentStageID)
			assert.is_true(api.Modules.Tracking.IsUnitNameUntracked("bots"))
		end)

		it("resets recorded calls on reinstall", function()
			local api = MissionApiBuilder.new():Install()
			api.Modules.Stages.ChangeStage("s1")
			assert.are.equal(1, #api.calls.changeStage)

			MissionApiBuilder.new():Install()

			assert.are.equal(0, #api.calls.changeStage)
		end)

		it("refills the tables a module captured instead of replacing them", function()
			-- The mission_api modules hold GG's tables as upvalues at load, so an install has to
			-- put the new mission inside the tables they already have.
			local first = MissionApiBuilder.new():WithTrackedUnit("bots", 1):Install()
			local trackedUnitIDs = first.trackedUnitIDs
			local tracking = first.Modules.Tracking

			local second = MissionApiBuilder.new():WithTrackedUnit("scouts", 2):Install()

			assert.are.equal(trackedUnitIDs, second.trackedUnitIDs)
			assert.are.equal(tracking, second.Modules.Tracking)
			assert.is_nil(trackedUnitIDs["bots"])
			assert.is_true(trackedUnitIDs["scouts"][2])
		end)

		it("leaves the module stubs writing where a captured table reads", function()
			local trackedUnitIDs = MissionApiBuilder.new():Install().trackedUnitIDs
			local api = MissionApiBuilder.new():Install()

			api.Modules.Tracking.TrackUnit("bots", 3)

			assert.is_true(trackedUnitIDs["bots"][3])
		end)

		it("includes the real modules once the mock stands, and keeps them", function()
			local first = MissionApiBuilder.new():Install()
			local unitQuery = first.Modules.UnitQuery
			local second = MissionApiBuilder.new():Install()

			assert.is_function(unitQuery.GetMatchingUnits)
			assert.are.equal(unitQuery, second.Modules.UnitQuery)
		end)

		it("bootstraps GG['MissionAPI'] when the module is included", function()
			-- The builder installs a default on first include, so action files
			-- can read Modules.ParameterTypes.Types at load time.
			assert.is_table(GG["MissionAPI"])
			assert.is_table(GG["MissionAPI"].Modules.ParameterTypes.Types)
		end)

		it("reclaims GG['MissionAPI'] if another spec replaced the table", function()
			local owned = MissionApiBuilder.new():Install()

			-- Simulate a spec that assigns its own table wholesale.
			GG["MissionAPI"] = { Modules = {} }

			local reinstalled = MissionApiBuilder.new():WithDifficulty(4):Install()

			assert.are.equal(owned, reinstalled)
			assert.are.equal(owned, GG["MissionAPI"])
			assert.are.equal(4, owned.Difficulty)
		end)
	end)

end)

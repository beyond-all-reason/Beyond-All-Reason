local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

local stages = MissionSpecEnv.include(env, "luarules/mission_api/stages.lua")
local stagesLoader = MissionSpecEnv.include(env, "luarules/mission_api/stages_loader.lua")

-- Changing stage hands the objectives it enters and leaves to the objectives
-- module; what happens to them there is covered by objectives_spec.
local function objectivesModuleStub()
	return {
		ActivateObjective = function() end,
		CancelObjective = function() end,
		SetObjectiveActive = function() end,
	}
end

describe("mission_api.stages", function()

	before_each(function()
		GG["MissionAPI"] = {
			Modules = { Objectives = objectivesModuleStub() },
			Objectives = { a = {}, b = {}, c = {} },
		}
		GG["MissionAPI"].Stages = {
			first = { objectives = { "a", "b" } },
			second = { objectives = { "c" } },
			third = { objectives = {} },
		}
		GG["MissionAPI"].CurrentStageID = "first"
	end)

	describe("ChangeStage", function()
		it("sets the current stage", function()
			stages.ChangeStage("second")
			assert.are.equal("second", GG["MissionAPI"].CurrentStageID)
		end)

		it("is reflected by GetCurrentStageID", function()
			stages.ChangeStage("third")
			assert.are.equal("third", stages.GetCurrentStageID())
		end)
	end)

	describe("StageChanged", function()
		local events ---@type string[]

		before_each(function()
			events = {}
			GG["MissionAPI"].Modules.Objectives.ActivateObjective = function(objectiveID)
				events[#events + 1] = "activated " .. objectiveID
			end
			stages.StageChanged(function()
				events[#events + 1] = "changed to " .. stages.GetCurrentStageID()
			end)
		end)

		after_each(function()
			stages.StageChanged(nil)
		end)

		it("calls back once per change, after the new stage's objectives are activated", function()
			stages.ChangeStage("second")
			stages.ChangeStage("third")
			assert.are.same({ "activated c", "changed to second", "changed to third" }, events)
		end)

		it("does not call back for an unknown stage", function()
			stages.ChangeStage("nope")
			assert.are.same({}, events)
		end)

		it("does not call back when the initial stage is set and activated", function()
			stages.SetInitialStage("second")
			stages.ActivateStage("second")
			assert.are.same({ "activated c" }, events)
		end)
	end)

	describe("SetInitialStage", function()
		it("sets the current stage without activating its objectives", function()
			local activated = {}
			GG["MissionAPI"].Modules.Objectives.ActivateObjective = function(objectiveID)
				activated[#activated + 1] = objectiveID
			end

			stages.SetInitialStage("second")

			assert.are.equal("second", stages.GetCurrentStageID())
			assert.are.same({}, activated)
		end)
	end)

	describe("GetStage", function()
		it("returns the stage data", function()
			assert.are.same({ objectives = { "a", "b" } }, stages.GetStage("first"))
		end)

		it("returns nil for an unknown stage", function()
			assert.is_nil(stages.GetStage("nope"))
		end)
	end)
end)

describe("mission_api.stages_loader", function()

	describe("ProcessRawStages", function()
		it("returns the stages unchanged", function()
			local raw = { first = { objectives = { "a" } } }
			assert.are.same(raw, stagesLoader.ProcessRawStages(raw))
		end)

		-- api_missions defaults a missing Stages section to {} before calling this.
		it("returns an empty table when there are no stages", function()
			assert.are.same({}, stagesLoader.ProcessRawStages({}))
		end)
	end)

	describe("IndexStagesByObjective", function()
		it("inverts the stage to objective mapping", function()
			local index = stagesLoader.IndexStagesByObjective({
				first = { objectives = { "a", "b" } },
				second = { objectives = { "b" } },
			})
			assert.are.same({ "first" }, index.a)
			table.sort(index.b)
			assert.are.same({ "first", "second" }, index.b)
		end)

		it("omits objectives that appear in no stage", function()
			local index = stagesLoader.IndexStagesByObjective({ first = { objectives = { "a" } } })
			assert.is_nil(index.unused)
		end)

		it("handles missing or malformed stages", function()
			assert.are.same({}, stagesLoader.IndexStagesByObjective(nil))
			assert.are.same({}, stagesLoader.IndexStagesByObjective({ bad = "notATable" }))
		end)
	end)
end)

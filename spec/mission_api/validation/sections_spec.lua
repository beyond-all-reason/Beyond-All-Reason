---
--- Validation of the mission's sections: stages, objectives, triggers, actions
--- and loadouts, and the schema driven parameter validation they share.
---

local V = require("mission_api.validation.validation_spec_helper")

--- Validates objective 'o', the one under test.
local function validateObjective(objective)
	return V.validate(V.mission():WithObjective("o", objective))
end

describe("mission_api.validation.sections", function()
	before_each(V.mockEngineGlobals)

	describe("stages", function()
		it("passes for well-formed stages", function()
			V.assertValid(
				V.validate(
					V.mission()
						:WithStage("stageA", { objectives = { "obj1" } })
						:WithStage("stageB", { objectives = { "obj1", "obj2" } })
						:WithObjective("obj1", { textKey = "ok" })
						:WithObjective("obj2", { textKey = "ok" })
						:WithInitialStage("stageA")
				)
			)
		end)

		it("reports a stage ID that is not a string", function()
			local result = V.validate(
				V.mission()
					:WithInitialStageDefinition(123, { objectives = { "obj1" } })
					:WithObjective("obj1", { textKey = "ok" })
			)

			V.assertMessage(result, "Unexpected parameter type, expected string, got number. Stage: 123, Field: ID")
		end)

		it("reports stage data that is not a table", function()
			local result = V.validate(V.mission():WithInitialStageDefinition("badStage", "notATable"))

			V.assertMessage(
				result,
				"Unexpected parameter type, expected table, got string. Stage: badStage, Field: data"
			)
		end)

		it("reports a stage missing the 'objectives' field", function()
			local result = V.validate(V.mission():WithInitialStageDefinition("noObjectives", {}))

			V.assertMessage(result, "Stage missing 'objectives' field. Stage: noObjectives")
		end)

		it("reports an 'objectives' field that is not a table", function()
			local result =
				V.validate(V.mission():WithInitialStageDefinition("badObjectives", { objectives = "notATable" }))

			V.assertMessage(
				result,
				"Unexpected parameter type, expected table, got string. Stage: badObjectives, Field: objectives"
			)
		end)

		it("reports an objective ID that is not a string", function()
			local result = V.validate(
				V.mission()
					:WithInitialStageDefinition("badEntry", { objectives = { "obj1", 123 } })
					:WithObjective("obj1", { textKey = "ok" })
			)

			V.assertMessage(
				result,
				"Unexpected parameter type, expected string, got number. Stage: badEntry, Field: objectives[2]"
			)
		end)

		it("reports an objective that does not exist", function()
			local result = V.validate(
				V.mission()
					:WithInitialStageDefinition("badStage", { objectives = { "obj1", "nonExistent" } })
					:WithObjective("obj1", { textKey = "ok" })
			)

			V.assertMessage(result, "Invalid objectiveID: nonExistent. Stage: badStage, Field: objectives[2]")
		end)

		it("accepts an empty 'objectives' table, which a decoy or terminal stage may have", function()
			V.assertValid(V.validate(V.mission():WithInitialStageDefinition("empty", { objectives = {} })))
		end)
	end)

	describe("initial stage", function()
		it("passes when stages are defined and initialStage matches", function()
			V.assertValid(
				V.validate(
					V.mission()
						:WithInitialStageDefinition("stageA", { objectives = { "obj" } })
						:WithObjective("obj", { textKey = "ok" })
				)
			)
		end)

		it("passes when no stages are defined and no initialStage is set", function()
			V.assertValid(V.validate(V.mission()))
		end)

		it("reports stages defined without an initialStage", function()
			local result = V.validate(
				V.mission():WithStage("stageA", { objectives = { "obj" } }):WithObjective("obj", { textKey = "ok" })
			)

			V.assertMessage(result, "Stages are defined, but initialStage is not provided")
		end)

		it("reports an initialStage that does not exist", function()
			local result = V.validate(
				V.mission()
					:WithStage("stageA", { objectives = { "obj" } })
					:WithObjective("obj", { textKey = "ok" })
					:WithInitialStage("stageB")
			)

			V.assertMessage(result, "Initial stage does not exist in stages. Stage: stageB")
		end)

		it("warns when initialStage is set but no stages are defined", function()
			local result = V.validate(V.mission():WithInitialStage("stageA"))

			V.assertMessage(result, "initialStage is set, but no stages are defined. Stage: stageA")
		end)
	end)

	describe("objective fields", function()
		it("passes for an objective without a condition type, which only actions complete", function()
			V.assertValid(validateObjective({ textKey = "Do the thing." }))
		end)

		it("reports an objective ID that is not a string", function()
			local result = V.validate(V.mission():WithObjective(123, { textKey = "ok" }))

			V.assertMessage(result, "Unexpected parameter type, expected string, got number. Objective: 123, Field: ID")
		end)

		it("reports objective data that is not a table", function()
			local result = V.validate(V.mission():WithObjective("o", "notATable"))

			V.assertMessage(result, "Unexpected parameter type, expected table, got string. Objective: o, Field: data")
		end)

		it("reports a missing textKey", function()
			V.assertMessage(validateObjective({}), "Objective missing textKey. Objective: o")
		end)

		it("reports an empty textKey", function()
			V.assertMessage(validateObjective({ textKey = "" }), "Objective has empty textKey. Objective: o")
		end)

		it("reports incorrect field types", function()
			local result = validateObjective({
				textKey = "ok",
				count = "notANumber",
				coop = "notABoolean",
			})

			V.assertMessage(
				result,
				"Unexpected parameter type, expected number, got string. Objective: o, Field: count"
			)
			V.assertMessage(
				result,
				"Unexpected parameter type, expected boolean, got string. Objective: o, Field: coop"
			)
		end)

		it("accepts an image that exists", function()
			local originalFileExists = V.env.VFS.FileExists
			V.env.VFS.FileExists = function(path)
				return path == "luaui/images/mission/base.png"
			end

			local result = validateObjective({ textKey = "ok", image = "luaui/images/mission/base.png" })

			V.env.VFS.FileExists = originalFileExists

			V.assertValid(result)
		end)

		it("checks each difficulty's image", function()
			local originalFileExists = V.env.VFS.FileExists
			V.env.VFS.FileExists = function(path)
				return path == "a.png"
			end

			local result = validateObjective({
				textKey = "ok",
				image = { difficulties = { Easy = "a.png", Hard = "missing.png" } },
			})

			V.env.VFS.FileExists = originalFileExists

			V.assertMessage(
				result,
				"Invalid imageFile: missing.png. File does not exist. Objective: o, Field: image.difficulties.Hard"
			)
			V.assertNoMessageContaining(result, "a.png")
		end)

		it("reports a nextStage that does not exist", function()
			local result = V.validate(
				V.mission()
					:WithObjective("badNext", { textKey = "ok", nextStage = "nonExistentStage" })
					:WithInitialStageDefinition("validStage", { objectives = { "badNext" } })
			)

			V.assertMessage(result, "Invalid stageID: nonExistentStage. Objective: badNext, Field: nextStage")
		end)

		it("reports a nextStage that is not a string", function()
			local result = V.validate(
				V.mission()
					:WithObjective("badNextType", { textKey = "ok", nextStage = 123 })
					:WithInitialStageDefinition("validStage", { objectives = { "badNextType" } })
			)

			V.assertMessage(
				result,
				"Unexpected parameter type, expected string, got number. Objective: badNextType, Field: nextStage"
			)
		end)

		it("accepts difficulty-wrapped thresholds and condition parameters", function()
			V.assertValid(validateObjective({
				textKey = "ok",
				type = V.conditionTypes.StockpileCount,
				parameters = {
					count = { difficulties = { Easy = 4, Hard = 2 } },
					includeUnit = { unitDefName = "armwar" },
				},
				count = { difficulties = { Easy = 2, Hard = 5 } },
			}))
		end)

		it("reports an invalid value in a wrapped field", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.MissionStarted,
				count = { difficulties = { Easy = "x" } },
			})

			V.assertMessage(
				result,
				"Unexpected parameter type, expected number, got string. Objective: o, Field: count.difficulties.Easy"
			)
		end)

		-- The objective's trigger is built before the difficulty is known.
		it("reports a difficulty-wrapped condition type", function()
			local result = validateObjective({
				textKey = "ok",
				type = { difficulties = { Easy = V.conditionTypes.MissionStarted } },
			})

			V.assertMessage(result, "Objective condition type does not support difficulties or variables. Objective: o")
		end)

		it("accepts a difficulty-wrapped nextStage naming existing stages", function()
			V.assertValid(
				V.validate(
					V.mission()
						:WithObjective(
							"o",
							{ textKey = "ok", nextStage = { difficulties = { Easy = "s1", Hard = "s2" } } }
						)
						:WithInitialStageDefinition("s1", { objectives = { "o" } })
						:WithStage("s2", { objectives = { "o" } })
				)
			)
		end)

		it("reports a wrapped nextStage naming a stage that does not exist", function()
			local result = V.validate(
				V.mission()
					:WithObjective("o", { textKey = "ok", nextStage = { difficulties = { Easy = "nowhere" } } })
					:WithInitialStageDefinition("validStage", { objectives = { "o" } })
			)

			V.assertMessage(result, "Invalid stageID: nowhere. Objective: o, Field: nextStage.difficulties.Easy")
		end)
	end)

	describe("objective condition", function()
		it("passes for a well-formed event objective", function()
			V.assertValid(validateObjective({
				textKey = "Survive.",
				type = V.conditionTypes.MissionStarted,
			}))
		end)

		it("passes for an event objective with a count", function()
			V.assertValid(validateObjective({
				textKey = "Build three.",
				type = V.conditionTypes.ConstructionFinished,
				parameters = { includeUnit = { unitDefName = "armwar", teamName = "player" } },
				count = 3,
			}))
		end)

		it("passes for a metric objective with a bound", function()
			V.assertValid(validateObjective({
				textKey = "Wipe them out.",
				type = V.conditionTypes.UnitsOwned,
				parameters = { teamName = "player", unitDefName = "armwar" },
				atMost = 0,
			}))
		end)

		it("reports an unknown field", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.UnitsOwned,
				parameters = { teamName = "player" },
				atMostt = 0,
			})

			V.assertMessage(result, "Unknown field. Objective: o, Field: atMostt")
		end)

		it("reports an invalid type", function()
			local result = validateObjective({ textKey = "ok", type = "notAType" })

			V.assertMessage(result, "Objective condition has invalid type. Objective: o")
		end)

		it("reports a missing required parameter", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.CountdownFinished,
				parameters = {},
			})

			V.assertMessage(
				result,
				"Objective condition missing required parameter. Objective: o, Parameter: countdownID"
			)
		end)

		it("reports parameters without a condition type", function()
			local result = validateObjective({ textKey = "ok", parameters = { seconds = 1 } })

			V.assertMessage(result, "Objective has parameters but no condition type. Objective: o")
		end)

		it("rejects count on a metric objective", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.UnitsOwned,
				parameters = { teamName = "player" },
				count = 3,
			})

			V.assertMessage(result, "Metric conditions are thresholded with atLeast/atMost, not count. Objective: o")
		end)

		it("rejects atLeast/atMost on an event objective", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.MissionStarted,
				atLeast = 3,
			})

			V.assertMessage(result, "Event conditions are thresholded with count, not atLeast/atMost. Objective: o")
		end)

		it("requires a bound on a metric objective", function()
			local result = validateObjective({
				textKey = "ok",
				type = V.conditionTypes.UnitsOwned,
				parameters = { teamName = "player" },
			})

			V.assertMessage(result, "Metric conditions require atLeast and/or atMost. Objective: o")
		end)

		it("reports atLeast/atMost without a condition type", function()
			local result = validateObjective({ textKey = "ok", atLeast = 3 })

			V.assertMessage(result, "Objective has atLeast/atMost but no condition type. Objective: o")
		end)

	end)

	--- Validates trigger 't' with the settings under test.
	local function validateSettings(settings)
		return V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				settings = settings,
				actions = { "ok" },
			})
			:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } }))
	end

	describe("trigger shape", function()
		it("passes for a well-formed trigger", function()
			V.assertValid(V.validateTrigger(V.trigger(V.conditionTypes.MissionStarted)))
		end)

		it("reports a missing type", function()
			local result = V.validateTrigger({ actions = { "ok" } })

			V.assertMessage(result, "Trigger missing type. Trigger: t")
		end)

		it("reports an invalid type", function()
			local result = V.validateTrigger({ type = "notAType", actions = { "ok" } })

			V.assertMessage(result, "Trigger has invalid type. Trigger: t")
		end)

		it("reports a trigger ID that is not a string", function()
			local result = V.validate(V.mission():WithTrigger(123, V.trigger(V.conditionTypes.MissionStarted)))

			V.assertMessage(result, "Unexpected parameter type, expected string, got number. Trigger: 123, Field: ID")
		end)

		it("reports trigger data that is not a table", function()
			local result = V.validate(V.mission():WithTrigger("t", "notATable"))

			V.assertMessage(result, "Unexpected parameter type, expected table, got string. Trigger: t, Field: data")
		end)
	end)

	describe("trigger conditions", function()
		local GAP_MESSAGE = "Trigger conditions must be a list numbered from 1, with no gaps. Trigger: t, Key: "

		local function condition()
			return { type = V.conditionTypes.MissionStarted }
		end

		local function validateConditions(conditions)
			return V.validateTrigger({ type = V.conditionTypes.Compound, conditions = conditions, actions = { "ok" } })
		end

		it("passes for a list of conditions", function()
			V.assertValid(validateConditions({ condition(), condition() }))
		end)

		it("reports conditions on a trigger that is not a Compound", function()
			local result = V.validateTrigger({
				type = V.conditionTypes.MissionStarted,
				conditions = { condition(), condition() },
				actions = { "ok" },
			})

			V.assertMessage(result, "Only a Compound trigger has conditions. Trigger: t, Field: conditions")
		end)

		it("reports a Compound without conditions", function()
			V.assertMessage(validateConditions(nil), "Trigger has no conditions. Trigger: t")
		end)

		it("reports a Compound among the conditions", function()
			V.assertMessage(
				validateConditions({ condition(), { type = V.conditionTypes.Compound } }),
				"A Compound is a trigger type, so it cannot be one of several conditions. Trigger: t, Condition: 2"
			)
		end)

		it("reports an Event among the conditions", function()
			V.assertMessage(
				validateConditions({ { type = V.conditionTypes.Event } }),
				"An Event is raised by naming its trigger, so it cannot be one of several conditions. Trigger: t, Condition: 1"
			)
		end)

		it("reports conditions that are not a table", function()
			V.assertMessage(
				validateConditions(5),
				"Unexpected parameter type, expected table, got number. Trigger: t, Field: conditions"
			)
		end)

		it("reports a condition field on the Compound trigger itself", function()
			local result = V.validateTrigger({
				type = V.conditionTypes.Compound,
				conditions = { condition() },
				count = 2,
				actions = { "ok" },
			})

			V.assertMessage(
				result,
				"Trigger has conditions, so this field goes on each condition. Trigger: t, Field: count"
			)
		end)

		it("reports an objective whose condition type is Compound", function()
			V.assertMessage(
				validateObjective({ textKey = "ok", type = V.conditionTypes.Compound }),
				"A Compound is a trigger type, so it cannot be an objective's condition. Objective: o"
			)
		end)

		it("reports a gap in the list", function()
			V.assertMessage(validateConditions({ condition(), nil, condition() }), GAP_MESSAGE .. "3")
		end)

		it("reports a list that does not start at 1", function()
			V.assertMessage(validateConditions({ [2] = condition() }), GAP_MESSAGE .. "2")
		end)

		it("reports a named entry", function()
			V.assertMessage(validateConditions({ condition(), other = condition() }), GAP_MESSAGE .. "other")
		end)
	end)

	describe("actions", function()
		it("reports a trigger without actions", function()
			local result = V.validate(V.mission():WithTrigger("t", { type = V.conditionTypes.MissionStarted }))

			V.assertMessage(result, "Trigger has no actions. Trigger: t")
		end)

		it("reports an 'actions' field that is not a table", function()
			local result = V.validateTrigger({
				type = V.conditionTypes.MissionStarted,
				actions = "notATable",
			})

			V.assertMessage(result, "Trigger 'actions' field must be a table, got string. Trigger: t")
		end)

		it("reports an action ID that does not exist", function()
			local result = V.validateTrigger({
				type = V.conditionTypes.MissionStarted,
				actions = { "doesNotExist" },
			})

			V.assertMessage(result, "Trigger has invalid action ID. Trigger: t, Action: doesNotExist")
		end)
	end)

	describe("cutscenes", function()
		--- Validates a mission whose cutscenes are all started, so only the cutscene checks report.
		local function validateCutscenes(cutscenes)
			local mission = V.mission():WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = {},
			})
			local actions = mission.fields.Triggers.t.actions
			for cutsceneID, cutscene in pairs(cutscenes) do
				mission:WithCutscene(cutsceneID, cutscene)
				mission:WithAction(
					"play_" .. cutsceneID,
					{ type = V.actionTypes.StartCutscene, parameters = { cutsceneID = cutsceneID } }
				)
				actions[#actions + 1] = "play_" .. cutsceneID
			end
			return V.validate(mission)
		end

		local originalFileExists

		before_each(function()
			originalFileExists = V.env.VFS.FileExists
			V.env.VFS.FileExists = function(path)
				return path:find("^videos/") ~= nil
			end
		end)

		after_each(function()
			V.env.VFS.FileExists = originalFileExists
		end)

		it("passes for a video cutscene and a scripted cutscene", function()
			V.assertValid(validateCutscenes({
				intro = { videoFile = "videos/intro.mp4" },
				landing = { script = "landingParty" },
			}))
		end)

		it("reports a cutscene with neither a videoFile nor a script", function()
			V.assertMessage(
				validateCutscenes({ intro = {} }),
				"Cutscene must have either a videoFile or a script, but not both. Cutscene: intro"
			)
		end)

		it("reports a cutscene with both a videoFile and a script", function()
			V.assertMessage(
				validateCutscenes({ intro = { videoFile = "videos/intro.mp4", script = "landingParty" } }),
				"Cutscene must have either a videoFile or a script, but not both. Cutscene: intro"
			)
		end)

		it("reports a script that is not a string", function()
			V.assertMessage(
				validateCutscenes({ landing = { script = 7 } }),
				"Unexpected parameter type, expected string, got number. Cutscene: landing, Field: script"
			)
		end)

		it("accepts video file types in any case", function()
			V.assertValid(validateCutscenes({ intro = { videoFile = "videos/intro.WebM" } }))
		end)

		it("reports a video file type that is not supported", function()
			V.assertMessage(
				validateCutscenes({ intro = { videoFile = "videos/intro.mov" } }),
				"Invalid videoFile: videos/intro.mov. Expected a file of type: mp4, webm. Cutscene: intro, Field: videoFile"
			)
		end)

		it("reports a video file without a type", function()
			V.assertMessage(
				validateCutscenes({ intro = { videoFile = "videos.mp4/intro" } }),
				"Invalid videoFile: videos.mp4/intro. Expected a file of type: mp4, webm. Cutscene: intro, Field: videoFile"
			)
		end)

		it("reports a video file that does not exist", function()
			V.assertMessage(
				validateCutscenes({ intro = { videoFile = "missing/intro.mp4" } }),
				"Invalid videoFile: missing/intro.mp4. File does not exist. Cutscene: intro, Field: videoFile"
			)
		end)

		it("validates the video file for every difficulty", function()
			local result = validateCutscenes({
				intro = { videoFile = { difficulties = { Easy = "videos/easy.mp4", Hard = "missing/hard.mp4" } } },
			})

			assert.are.same({
				"Invalid videoFile: missing/hard.mp4. File does not exist. Cutscene: intro, Field: videoFile.difficulties.Hard",
			}, result.messages)
		end)
	end)

	describe("ChangeTeam actions", function()
		local originalGetTeamInfo

		before_each(function()
			originalGetTeamInfo = V.env.Spring.GetTeamInfo
			V.missionAPI().Teams =
				{ rebels = 0, [0] = "rebels", loyalists = 1, [1] = "loyalists", gaia = 2, [2] = "gaia" }
			V.env.Spring.GetTeamInfo = function(teamID)
				return teamID, 0, false, teamID == 1
			end
		end)

		after_each(function()
			V.env.Spring.GetTeamInfo = originalGetTeamInfo
		end)

		it("warns that the AI of the old team stays", function()
			local result = V.validate(V.mission():WithAction("defect", {
				type = V.actionTypes.ChangeTeam,
				parameters = { oldTeamName = "loyalists", newTeamName = "rebels" },
			}))

			V.assertMessage(result, "ChangeTeam moves players only, the AI of team 'loyalists' stays. Action: defect")
			assert.are.same({}, result.errors)
		end)

		it("checks every difficulty's old team", function()
			V.assertMessage(
				V.validate(V.mission():WithAction("defect", {
					type = V.actionTypes.ChangeTeam,
					parameters = {
						oldTeamName = { difficulties = { Easy = "rebels", Hard = "loyalists" } },
						newTeamName = "rebels",
					},
				})),
				"ChangeTeam moves players only, the AI of team 'loyalists' stays. Action: defect"
			)
		end)

		it("does not warn for a team without an AI", function()
			V.assertNoMessageContaining(
				V.validate(V.mission():WithAction("defect", {
					type = V.actionTypes.ChangeTeam,
					parameters = { oldTeamName = "rebels", newTeamName = "loyalists" },
				})),
				"ChangeTeam"
			)
		end)

		it("rejects Gaia's team as either team", function()
			local result = V.validate(V.mission()
				:WithAction("toGaia", {
					type = V.actionTypes.ChangeTeam,
					parameters = { oldTeamName = "rebels", newTeamName = "gaia" },
				})
				:WithAction("fromGaia", {
					type = V.actionTypes.ChangeTeam,
					parameters = { oldTeamName = "gaia", newTeamName = "rebels" },
				}))

			assert.are.same({
				"ChangeTeam cannot move players to or from Gaia's team. Action: fromGaia, Parameter: oldTeamName",
				"ChangeTeam cannot move players to or from Gaia's team. Action: toGaia, Parameter: newTeamName",
			}, result.errors)
		end)

		it("rejects Gaia's team on any difficulty", function()
			V.assertMessage(
				V.validate(V.mission():WithAction("defect", {
					type = V.actionTypes.ChangeTeam,
					parameters = {
						oldTeamName = "rebels",
						newTeamName = { difficulties = { Easy = "loyalists", Hard = "gaia" } },
					},
				})),
				"ChangeTeam cannot move players to or from Gaia's team. Action: defect, Parameter: newTeamName"
			)
		end)
	end)

	describe("ceasefire actions", function()
		before_each(function()
			V.missionAPI().Alliances = { players = 0, [0] = "players", raptors = 1, [1] = "raptors" }
		end)

		it("passes two different alliances", function()
			V.assertNoMessageContaining(
				V.validate(V.mission():WithAction("truce", {
					type = V.actionTypes.StartCeasefire,
					parameters = { allianceName = "players", otherAllianceName = "raptors" },
				})),
				"both sides of the ceasefire"
			)
		end)

		it("rejects the same alliance on both sides", function()
			local result = V.validate(V.mission()
				:WithAction("truce", {
					type = V.actionTypes.StartCeasefire,
					parameters = { allianceName = "raptors", otherAllianceName = "raptors" },
				})
				:WithAction("betrayal", {
					type = V.actionTypes.EndCeasefire,
					parameters = { allianceName = "players", otherAllianceName = "players", mutual = false },
				}))

			assert.are.same({
				"Alliance 'players' is on both sides of the ceasefire. Action: betrayal, Parameter: otherAllianceName",
				"Alliance 'raptors' is on both sides of the ceasefire. Action: truce, Parameter: otherAllianceName",
			}, result.errors)
		end)

		it("rejects an alliance that can be on both sides at some difficulty", function()
			V.assertMessage(
				V.validate(V.mission():WithAction("truce", {
					type = V.actionTypes.StartCeasefire,
					parameters = {
						allianceName = "players",
						otherAllianceName = { difficulties = { Easy = "raptors", Hard = "players" } },
					},
				})),
				"Alliance 'players' is on both sides of the ceasefire. Action: truce, Parameter: otherAllianceName"
			)
		end)
	end)

	describe("build option actions with a team", function()
		local function validateBuildOption(actionType, parameters)
			parameters.builtDefName = "armsolar"
			return V.validateAction({ type = V.actionTypes[actionType], parameters = parameters })
		end

		it("passes a team without a builder", function()
			local result = validateBuildOption("RemoveBuildOption", { teamName = "player" })
			V.assertNoMessageContaining(result, "builderDefName")
		end)

		it("passes a builder and a team together", function()
			local result = validateBuildOption(
				"AddBuildOption",
				{ builderDefName = "armck", teamName = "player", buildMenuPosition = 2 }
			)
			V.assertNoMessageContaining(result, "needs builderDefName")
		end)

		it("reports a build menu position with a team and no builder", function()
			V.assertMessage(
				validateBuildOption("AddBuildOption", { teamName = "player", buildMenuPosition = 2 }),
				"Parameter 'buildMenuPosition' needs builderDefName. Action: a, Parameter: buildMenuPosition"
			)
		end)
	end)

	describe("IssueOrders actions", function()
		local function validateIssueOrders(parameters)
			parameters.unitName = "squad"
			parameters.orders = { { V.env.CMD.MOVE, { 0, 0, 0 } } }
			return V.validateAction({ type = V.actionTypes.IssueOrders, parameters = parameters })
		end

		it("passes a direction with marching", function()
			local result = validateIssueOrders({ marching = true, direction = { angle = 90 } })
			V.assertNoMessageContaining(result, "without marching")
		end)

		it("warns of a direction without marching, the mission still loads", function()
			local result = validateIssueOrders({ direction = { angle = 90 } })
			assert.is_true(result.ok)
			V.assertMessage(
				result,
				"Parameter 'direction' is ignored without marching. Action: a, Parameter: direction"
			)
		end)
	end)

	describe("FollowCamera endings", function()
		local function validateFollow(parameters)
			parameters.position = { x = 0, z = 0 }
			return V.validateAction({ type = V.actionTypes.FollowCamera, parameters = parameters })
		end

		it("warns that a follow without a duration never runs its ending", function()
			local result = validateFollow({ ending = "restore", restoreDuration = 2 })

			V.assertMessage(
				result,
				"FollowCamera without a duration runs until the next camera action, so its ending never runs: "
					.. "ending, restoreDuration. Action: a"
			)
			assert.is_true(result.ok)
		end)

		it("takes a duration of 0 as a follow that ends at once", function()
			V.assertNoMessageContaining(validateFollow({ duration = 0, releaseDuration = 1 }), "FollowCamera")
			V.assertNoMessageContaining(
				validateFollow({ duration = { difficulties = { Easy = 5, Hard = 0 } }, ending = "hold" }),
				"FollowCamera"
			)
		end)

		it("does not warn with a duration, or without ending parameters", function()
			V.assertNoMessageContaining(validateFollow({ duration = 5, ending = "restore" }), "FollowCamera")
			V.assertNoMessageContaining(validateFollow({}), "FollowCamera")
		end)
	end)

	describe("stockpile triggers", function()
		local originalWeaponDefs

		before_each(function()
			originalWeaponDefs = V.env.WeaponDefs
			V.env.WeaponDefs = { [1] = { stockpile = true }, [2] = { stockpile = false } }
			V.env.UnitDefNames = {
				armmercury = { id = 1, weapons = { { weaponDef = 2 }, { weaponDef = 1 } } },
				armwar = { id = 2, weapons = { { weaponDef = 2 } } },
			}
		end)

		after_each(function()
			V.env.WeaponDefs = originalWeaponDefs
		end)

		it("accepts any fractional progress value", function()
			for _, progress in ipairs({ 0, 0.5, 1 }) do
				V.assertValid(V.validateTrigger(V.trigger(V.conditionTypes.StockpileProgress, {
					progress = progress,
					includeUnit = { unitDefName = "armmercury" },
				})))
			end
		end)

		it("reports a unit def without a stockpiling weapon", function()
			V.assertMessage(
				V.validateTrigger(
					V.trigger(V.conditionTypes.StockpileCount, { count = 1, includeUnit = { unitDefName = "armwar" } })
				),
				"Unit 'armwar' has no stockpiling weapon. Trigger: t, Parameter: includeUnit.unitDefName"
			)
		end)

		it("checks every difficulty's unit def", function()
			V.assertMessage(
				V.validateTrigger(V.trigger(V.conditionTypes.StockpileProgress, {
					progress = 0.5,
					includeUnit = {
						difficulties = { Easy = { unitDefName = "armmercury" }, Hard = { unitDefName = "armwar" } },
					},
				})),
				"Unit 'armwar' has no stockpiling weapon. Trigger: t, Parameter: includeUnit.unitDefName"
			)
		end)

		it("checks an objective's condition", function()
			V.assertMessage(
				V.validate(V.mission():WithObjective("o", {
					textKey = "stockpile",
					type = V.conditionTypes.StockpileCount,
					parameters = { count = 1, includeUnit = { unitDefName = "armwar" } },
				})),
				"Unit 'armwar' has no stockpiling weapon. Objective: o, Parameter: includeUnit.unitDefName"
			)
		end)
	end)

	describe("settings", function()
		-- The loaders apply the setting defaults, and they run after validation.
		it("passes for a trigger without a settings table", function()
			V.assertValid(V.validateTrigger(V.trigger(V.conditionTypes.MissionStarted)))
		end)

		it("reports settings that are not a table", function()
			local result = validateSettings("notATable")

			V.assertMessage(
				result,
				"Unexpected parameter type, expected table, got string. Trigger: t, Setting: settings"
			)
		end)

		it("reports a setting of the wrong type", function()
			local result = validateSettings({ repeating = "notABoolean" })

			V.assertMessage(
				result,
				"Unexpected parameter type, expected boolean, got string. Trigger: t, Setting: repeating"
			)
		end)

		it("reports maxRepeats without repeating", function()
			local result = validateSettings({ maxRepeats = 3 })

			V.assertMessage(result, "Trigger has maxRepeats setting but is not set to repeating. Trigger: t")
		end)

		it("reports a negative maxRepeats", function()
			local result = validateSettings({ repeating = true, maxRepeats = -1 })

			V.assertMessage(result, "Quantity must be >= 0, got -1. Trigger: t, Setting: maxRepeats")
		end)

		describe("prerequisites", function()
			it("reports a prerequisite trigger that does not exist", function()
				local result = validateSettings({ prerequisites = { "noSuchTrigger" } })

				V.assertMessage(result, "Invalid triggerID: noSuchTrigger. Trigger: t, Setting: prerequisites[1]")
			end)

			it("reports a prerequisite of the wrong type", function()
				local result = validateSettings({ prerequisites = { {} } })

				V.assertMessage(
					result,
					"Unexpected parameter type, expected string, got table. Trigger: t, Setting: prerequisites[1]"
				)
			end)

			it("reports a table that is not an array", function()
				local result = validateSettings({ prerequisites = { gate = "t" } })

				V.assertMessage(
					result,
					"Expected a list of trigger IDs without gaps. Trigger: t, Setting: prerequisites"
				)
			end)
		end)

		describe("stages", function()
			it("reports a stage that does not exist", function()
				local result = validateSettings({ stages = { "noSuchStage" } })

				V.assertMessage(result, "Invalid stageID: noSuchStage. Trigger: t, Setting: stages[1]")
			end)

			it("reports a stage of the wrong type", function()
				local result = validateSettings({ stages = { 123 } })

				V.assertMessage(
					result,
					"Unexpected parameter type, expected string, got number. Trigger: t, Setting: stages[1]"
				)
			end)
		end)

		describe("difficulties", function()
			it("accepts an array of difficulty names", function()
				V.assertValid(validateSettings({ difficulties = { "Easy", "Hard" } }))
			end)

			it("accepts an empty array, which enables the trigger on every difficulty", function()
				V.assertValid(validateSettings({ difficulties = {} }))
			end)

			it("reports a difficulty that does not exist", function()
				local result = validateSettings({ difficulties = { "Bogus" } })

				V.assertMessage(result, "Invalid difficulty: Bogus. Trigger: t, Setting: difficulties[1]")
			end)

			it("reports a table that is not an array", function()
				local result = validateSettings({ difficulties = { Easy = true } })

				V.assertMessage(
					result,
					"Expected a list of difficulty names without gaps. Trigger: t, Setting: difficulties"
				)
			end)
		end)
	end)

	it("passes for a valid action referenced by a trigger", function()
		V.assertValid(V.validateAction({ type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } }))
	end)

	it("reports a missing type", function()
		V.assertMessage(V.validateAction({}), "Action missing type. Action: a")
	end)

	it("reports an invalid type", function()
		V.assertMessage(V.validateAction({ type = "notAType" }), "Action has invalid type. Action: a")
	end)

	it("reports an action ID that is not a string", function()
		local result = V.validate(
			V.mission()
				:WithTrigger("t", V.trigger(V.conditionTypes.MissionStarted))
				:WithAction(123, { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
		)

		V.assertMessage(result, "Unexpected parameter type, expected string, got number. Action: 123, Field: ID")
	end)

	it("reports action data that is not a table", function()
		local result = V.validate(
			V.mission():WithTrigger("t", V.trigger(V.conditionTypes.MissionStarted)):WithAction("ok", "notATable")
		)

		V.assertMessage(result, "Unexpected parameter type, expected table, got string. Action: ok, Field: data")
	end)

	it("passes for a mission without loadouts", function()
		V.assertValid(V.validate(V.mission()))
	end)

	it("validates loadout entries", function()
		local result = V.validate(
			V.mission()
				:WithUnitLoadout({ { unitDefName = "noSuch", position = { x = 0, z = 0 }, teamName = "player" } })
				:WithFeatureLoadout({ { featureDefName = "rockdef", position = { z = 0 } } })
		)

		V.assertMessage(result, "Invalid unitDefName: noSuch. Loadout: UnitLoadout[1].unitDefName")
		V.assertMessage(result, "Missing required parameter. Loadout: FeatureLoadout[1].position.x")
	end)

	it("reports loadouts that are not tables", function()
		local result = V.validate(V.mission():WithUnitLoadout("notATable"):WithFeatureLoadout(42))

		V.assertMessage(result, "UnitLoadout must be a table, got string")
		V.assertMessage(result, "FeatureLoadout must be a table, got number")
	end)

	it("reports a missing required action parameter", function()
		local result = V.validateAction({ type = V.actionTypes.EnableTrigger, parameters = {} })

		V.assertMessage(result, "Action missing required parameter. Action: a, Parameter: triggerID")
	end)

	it("reports a missing required trigger parameter", function()
		local result = V.validateTrigger(V.trigger(V.conditionTypes.CountdownFinished, {}))

		V.assertMessage(result, "Trigger missing required parameter. Trigger: t, Parameter: countdownID")
	end)

	it("reports parameters that are not a table", function()
		local result = V.validateAction({ type = V.actionTypes.SendMessage, parameters = "notATable" })

		V.assertMessage(
			result,
			"Unexpected parameter type, expected table, got string. Action: a, Parameter: parameters"
		)
	end)

	it("passes for an action whose parameters are all optional and omitted", function()
		V.assertValid(V.validateAction({ type = V.actionTypes.RemoveAllMapMarkers }))
	end)

	-- Each parameter is validated by the validator its schema names.
	it("validates a parameter using its declared type", function()
		local result = V.validateAction({ type = V.actionTypes.SendMessage, parameters = { messageKey = 123 } })

		V.assertMessage(
			result,
			"Unexpected parameter type, expected string, got number. Action: a, Parameter: messageKey"
		)
	end)

	describe("requiresOneOf", function()
		it("reports when none of the alternatives is present", function()
			local result = V.validateTrigger(V.trigger(V.conditionTypes.TransportLoaded, {}))

			V.assertMessage(
				result,
				[[Trigger is missing required parameter, at least one of {"transportName","transportDefName"} is required. Trigger: t]]
			)
		end)

		it("passes when one of the alternatives is present", function()
			local result =
				V.validateTrigger(V.trigger(V.conditionTypes.TransportLoaded, { transportDefName = "armwar" }))

			V.assertNoMessageContaining(result, "is missing required parameter")
		end)

		it("reports a SetMapLighting action without any lighting value", function()
			local result =
				V.validateAction({ type = V.actionTypes.SetMapLighting, parameters = { transitionDuration = 2 } })
			local names = V.definitions.ActionDefinitions.Parameters[V.actionTypes.SetMapLighting].requiresOneOf

			assert.are.equal(12, #names)
			V.assertMessage(
				result,
				'Action is missing required parameter, at least one of {"'
					.. table.concat(names, '","')
					.. '"} is required. Action: a'
			)
		end)

		it("requires a camera target", function()
			local result = V.validateAction({ type = V.actionTypes.FollowCamera, parameters = { distance = 100 } })

			V.assertMessage(
				result,
				[[Action is missing required parameter, at least one of {"unitName","position"} is required. Action: a]]
			)
		end)
	end)

	it("reports a DrawLines action without the lineName RemoveLine erases it by", function()
		local result = V.validateAction({
			type = V.actionTypes.DrawLines,
			parameters = { positions = { { x = 0, z = 0 }, { x = 1, z = 1 } } },
		})

		V.assertMessage(result, "Action missing required parameter. Action: a, Parameter: lineName")
	end)

	describe("difficulties parameters", function()
		local function validateDuration(duration)
			return V.validateTrigger(V.trigger(V.conditionTypes.UnitDwellLocation, {
				area = { x = 0, z = 0, radius = 10 },
				includeUnit = { teamName = "player" },
				duration = duration,
			}))
		end

		it("accepts a wrapped parameter with valid difficulties and values", function()
			V.assertValid(validateDuration({ difficulties = { Easy = 60, Hard = 30 } }))
		end)

		it("satisfies the required-parameter check", function()
			V.assertValid(validateDuration({ difficulties = { Medium = 45 } }))
		end)

		it("reports a difficulty that does not exist", function()
			local result = validateDuration({ difficulties = { Bogus = 60, Easy = 1 } })

			V.assertMessage(result, "Invalid difficulty: Bogus. Trigger: t, Parameter: duration.difficulties.Bogus")
		end)

		it("validates every value, including ones under a difficulty that does not exist", function()
			local result = validateDuration({ difficulties = { Easy = "bad", Bogus = "worse" } })

			V.assertMessage(
				result,
				"Unexpected parameter type, expected number, got string. Trigger: t, Parameter: duration.difficulties.Easy"
			)
			V.assertMessage(result, "Invalid difficulty: Bogus. Trigger: t, Parameter: duration.difficulties.Bogus")
			V.assertMessage(
				result,
				"Unexpected parameter type, expected number, got string. Trigger: t, Parameter: duration.difficulties.Bogus"
			)
		end)

		it("reports keys other than 'difficulties' in the wrapper", function()
			local result = validateDuration({ difficulties = { Easy = 1 }, extra = 2 })

			V.assertMessage(
				result,
				"Difficulties parameter must have no keys other than 'difficulties', got: extra. Trigger: t, Parameter: duration"
			)
		end)

		it("reports difficulties that are not a table", function()
			local result = validateDuration({ difficulties = 5 })

			V.assertMessage(
				result,
				"Unexpected parameter type, expected table, got number. Trigger: t, Parameter: duration.difficulties"
			)
		end)

		it("reports an empty difficulties table", function()
			local result = validateDuration({ difficulties = {} })

			V.assertMessage(result, "Difficulties table is empty. Trigger: t, Parameter: duration.difficulties")
		end)

		it("reports a nested difficulties table through the value's own validator", function()
			local result = validateDuration({ difficulties = { Easy = { difficulties = { Easy = 1 } } } })

			V.assertMessage(
				result,
				"Unexpected parameter type, expected number, got table. Trigger: t, Parameter: duration.difficulties.Easy"
			)
		end)

		it("accepts a wrapped action parameter", function()
			V.assertValid(V.validateAction({
				type = V.actionTypes.SendMessage,
				parameters = { messageKey = { difficulties = { Easy = "hi", Hard = "gl" } } },
			}))
		end)

		it("validates each difficulty's value of a table-typed parameter, with nested suffixes", function()
			local result = V.validateTrigger(V.trigger(V.conditionTypes.UnitEnteredLocation, {
				unitName = "x",
				area = {
					difficulties = {
						Easy = { x = 0, z = 0, radius = 10 },
						Hard = { x1 = 1, z1 = 0, x2 = 0, z2 = 1 },
					},
				},
			}))

			V.assertMessage(
				result,
				"Invalid area rectangle parameter, x1 must be less than x2. Trigger: t, Parameter: area.difficulties.Hard"
			)
		end)
	end)

	-- Whether an attribute suits the value, multiplier, weapon and unit def it is used with.
	describe("attribute actions", function()
		local armwar =
			{ id = 1, name = "armwar", isImmobile = false, isBuilder = false, weapons = { { weaponDef = 1 } } }

		local function validateAttributeAction(unitDefs, action)
			V.env.UnitDefNames = unitDefs
			return V.validateAction(action)
		end

		it("reports a value whose type disagrees with the attribute", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefAttribute,
				parameters = { unitDefName = "armwar", attribute = "stealth", value = 1 },
			})

			V.assertMessage(result, "Unit attribute 'stealth' takes a boolean, got number. Action: a, Parameter: value")
		end)

		it("reports a negative value", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefAttribute,
				parameters = { unitDefName = "armwar", attribute = "losRadius", value = -1 },
			})

			V.assertMessage(result, "Unit attribute 'losRadius' must be >= 0, got -1. Action: a, Parameter: value")
		end)

		it("checks the value of every difficulty", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefAttribute,
				parameters = {
					unitDefName = "armwar",
					attribute = "losRadius",
					value = { difficulties = { Easy = 600, Hard = -1 } },
				},
			})

			V.assertMessage(result, "Unit attribute 'losRadius' must be >= 0, got -1. Action: a, Parameter: value")
		end)

		it("reports a unit state attribute set on a unit def", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefAttribute,
				parameters = { unitDefName = "armwar", attribute = "experience", value = 1 },
			})

			V.assertMessage(
				result,
				"Unit attribute 'experience' cannot be set on unitdefs. Action: a, Parameter: attribute"
			)
		end)

		it("accepts a unit state attribute set on units", function()
			V.assertValid(validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitAttribute,
				parameters = { unitDefName = "armwar", attribute = "experience", value = 1 },
			}))
		end)

		it("accepts clearing a source", function()
			V.assertValid(validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.ClearUnitDefAttribute,
				parameters = { unitDefName = "armwar", attribute = "losRadius", source = "scouting" },
			}))
		end)

		it("warns, but does not error, when a movement attribute targets an immobile def", function()
			local result = validateAttributeAction(
				{ armllt = { id = 2, name = "armllt", isImmobile = true, isBuilder = false } },
				{
					type = V.actionTypes.SetUnitDefAttribute,
					parameters = { unitDefName = "armllt", attribute = "speed", value = 50 },
				}
			)

			V.assertMessage(result, "Unit attribute 'speed' has an inappropriate def (armllt). Action: a")
			assert.is_true(result.ok)
		end)

		it("warns, but does not error, when buildSpeed targets a def that cannot build", function()
			local result = validateAttributeAction(
				{ armpw = { id = 3, name = "armpw", isImmobile = false, isBuilder = false } },
				{
					type = V.actionTypes.SetUnitDefAttribute,
					parameters = { unitDefName = "armpw", attribute = "buildSpeed", value = 100 },
				}
			)

			V.assertMessage(result, "Unit attribute 'buildSpeed' has an inappropriate def (armpw). Action: a")
			assert.is_true(result.ok)
		end)

		it("accepts a matching attribute and value", function()
			V.assertValid(validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefAttribute,
				parameters = { unitDefName = "armwar", attribute = "losRadius", value = 600 },
			}))
		end)

		it("reports a negative multiplier", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefModifier,
				parameters = { unitDefName = "armwar", attribute = "losRadius", multiplier = -2 },
			})

			V.assertMessage(result, "Unit attribute 'losRadius' must be >= 0, got -2. Action: a, Parameter: multiplier")
		end)

		it("reports multiplying a unit state attribute", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitModifier,
				parameters = { unitDefName = "armwar", attribute = "health", multiplier = 2 },
			})

			V.assertMessage(result, "Unit attribute 'health' cannot be multiplied. Action: a, Parameter: attribute")
		end)

		it("reports multiplying a boolean attribute", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefModifier,
				parameters = { unitDefName = "armwar", attribute = "stealth", multiplier = 2 },
			})

			V.assertMessage(result, "Unit attribute 'stealth' cannot be multiplied. Action: a, Parameter: attribute")
		end)

		it("accepts clearing a modifier's source", function()
			V.assertValid(validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.ClearUnitModifier,
				parameters = { unitDefName = "armwar", attribute = "speed", source = "haste" },
			}))
		end)

		it("reports an explosion on an attribute not written per explosion", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefWeaponModifier,
				parameters = { unitDefName = "armwar", weapon = "explode", attribute = "reloadTime", multiplier = 2 },
			})

			V.assertMessage(
				result,
				"Weapon attribute 'reloadTime' is not written per explosion. Action: a, Parameter: weapon"
			)
		end)

		it("reports a weapon the unit def does not have", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefWeaponAttribute,
				parameters = { unitDefName = "armwar", weapon = 2, attribute = "maxWeaponRange", value = 800 },
			})

			V.assertMessage(
				result,
				"Weapon attribute 'maxWeaponRange' names a weapon the unitdef does not have. Action: a, Parameter: weapon"
			)
		end)

		-- The WeaponNumber validator reports it, so it must not be reported twice.
		it("leaves a malformed weapon to its parameter validator", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefWeaponAttribute,
				parameters = { unitDefName = "armwar", weapon = "death", attribute = "maxWeaponRange", value = 800 },
			})

			assert.are.same({
				"Expected a weapon number, 'explode' or 'selfDestruct', got death. Action: a, Parameter: weapon",
			}, result.messages)
		end)

		it("reports setting a multiplication-only weapon attribute", function()
			local result = validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefWeaponAttribute,
				parameters = { unitDefName = "armwar", attribute = "damage", value = 50 },
			})

			V.assertMessage(result, "Weapon attribute 'damage' is multiplication-only. Action: a, Parameter: attribute")
		end)

		it("accepts scaling the death explosion's damage", function()
			V.assertValid(validateAttributeAction({ armwar = armwar }, {
				type = V.actionTypes.SetUnitDefWeaponModifier,
				parameters = { unitDefName = "armwar", weapon = "explode", attribute = "damage", multiplier = 2 },
			}))
		end)

		it("finds the attribute actions through the schema, not by name", function()
			local actionParameters = V.definitions.ActionDefinitions.Parameters
			local parameterTypes = V.definitions.ParameterTypes.Types
			actionParameters.syntheticAttributeAction = {
				{ name = "attribute", required = true, type = parameterTypes.UnitAttribute },
				{ name = "value", required = true, type = parameterTypes.AttributeValue },
			}
			finally(function()
				actionParameters.syntheticAttributeAction = nil
			end)

			local result = validateAttributeAction({ armwar = armwar }, {
				type = "syntheticAttributeAction",
				parameters = { attribute = "stealth", value = 1 },
			})

			V.assertMessage(result, "Unit attribute 'stealth' takes a boolean, got number. Action: a, Parameter: value")
		end)
	end)
	describe("variable references", function()
		before_each(function()
			V.missionAPI().Variables = { waveSize = 3, wrongType = "three", stage = "s1" }
		end)

		local function waitFor(duration)
			return V.validateTrigger(V.trigger(V.conditionTypes.UnitDwellLocation, {
				area = { x = 0, z = 0, radius = 10 },
				includeUnit = { teamName = "player" },
				duration = duration,
			}))
		end

		it("checks a parameter against the variable's value at the start of the mission", function()
			V.assertValid(waitFor({ variable = "waveSize" }))
			V.assertMessage(
				waitFor({ variable = "wrongType" }),
				"Unexpected parameter type, expected number, got string. Trigger: t, Parameter: duration"
			)
		end)

		it("does not check a parameter whose variable is undeclared", function()
			V.assertNoMessageContaining(waitFor({ variable = "undeclared" }), "Parameter: duration")
		end)

		it("reports a variable key that is not a string", function()
			V.assertMessage(
				waitFor({ variable = 1 }),
				"Variable key must be a string, got number. Trigger: t, Parameter: duration"
			)
		end)

		it("checks variables in every difficulty's value", function()
			V.assertMessage(
				waitFor({ difficulties = { Easy = 1, Hard = { variable = "wrongType" } } }),
				"Unexpected parameter type, expected number, got string. Trigger: t, Parameter: duration.difficulties.Hard"
			)
		end)

		it("checks an objective field against the variable's value", function()
			V.assertValid(
				V.validate(
					V.mission()
						:WithStage("s1", { objectives = { "o" } })
						:WithInitialStage("s1")
						:WithObjective("o", { textKey = "ok", nextStage = { variable = "stage" } })
				)
			)
			V.assertMessage(
				V.validate(V.mission():WithObjective("o", { textKey = "ok", count = { variable = "wrongType" } })),
				"Unexpected parameter type, expected number, got string. Objective: o, Field: count"
			)
		end)

		it("reports an objective condition type that is a variable", function()
			V.assertMessage(
				V.validate(V.mission():WithObjective("o", { textKey = "ok", type = { variable = "waveSize" } })),
				"Objective condition type does not support difficulties or variables. Objective: o"
			)
		end)
	end)

	describe("RevealLocation actions", function()
		local seeBase = {
			type = V.actionTypes.RevealLocation,
			parameters = {
				revealName = "base",
				position = { x = 0, z = 0 },
				radius = 300,
				allianceName = "players",
			},
		}

		it("passes when the alliance has a dummy team", function()
			V.missionAPI().DummyTeams = { [0] = 3 }

			local result = V.validate(V.mission():WithAction("seeBase", seeBase))

			V.assertNoMessageContaining(result, "dummy team")
		end)

		it("rejects an alliance without a dummy team", function()
			local result = V.validate(V.mission():WithAction("seeBase", seeBase))

			V.assertMessage(
				result,
				"RevealLocation needs a dummy team in alliance players, the start script gives it none. "
					.. "Action: seeBase, Parameter: allianceName"
			)
		end)
	end)
end)

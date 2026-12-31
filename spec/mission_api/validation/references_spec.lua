---
--- References between mission entities: stages and objectives,
--- unit, feature and marker names, and countdown IDs.
---

local V = require("mission_api.validation.validation_spec_helper")

local function spawnUnits(unitName)
	return {
		type = V.actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = "armwar", position = { x = 0, z = 0 }, teamName = "player", unitName = unitName },
			},
		},
	}
end

local function createFeatures(featureName)
	return {
		type = V.actionTypes.CreateFeatures,
		parameters = {
			featureLoadout = { { featureDefName = "rockdef", position = { x = 0, z = 0 }, featureName = featureName } },
		},
	}
end

describe("mission_api.validation.references", function()
	before_each(V.mockEngineGlobals)

	describe("action references", function()
		it("warns about an action that no trigger references", function()
			local result = V.validate(
				V.mission()
					:WithTrigger("t", V.trigger(V.conditionTypes.MissionStarted))
					:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
					:WithAction("unused", { type = V.actionTypes.SendMessage, parameters = { messageKey = "unused" } })
			)

			assert.are.same({ "Actions not referenced by any trigger or cutscene step: unused" }, result.warnings)
			assert.is_true(result.ok)
		end)

		it("reports every unreferenced action, in sorted order", function()
			local result = V.validate(
				V.mission()
					:WithTrigger("t", V.trigger(V.conditionTypes.MissionStarted))
					:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
					:WithAction("zzz", { type = V.actionTypes.SendMessage, parameters = { messageKey = "zzz" } })
					:WithAction("aaa", { type = V.actionTypes.SendMessage, parameters = { messageKey = "aaa" } })
			)

			assert.are.same({ "Actions not referenced by any trigger or cutscene step: aaa, zzz" }, result.warnings)
		end)

		it("counts an action a cutscene step runs, under any difficulty", function()
			local result = V.validate(
				V.mission()
					:WithTrigger("t", { type = V.conditionTypes.MissionStarted, actions = { "play" } })
					:WithAction("play", { type = V.actionTypes.StartCutscene, parameters = { cutsceneID = "scene" } })
					:WithAction("say", { type = V.actionTypes.SendMessage, parameters = { messageKey = "say" } })
					:WithCutscene("scene", {
						script = {
							difficulties = {
								Easy = { duration = 5 },
								Hard = { duration = 5, steps = { { timeElapsed = 1, actions = { "say" } } } },
							},
						},
					})
			)

			assert.are.same({}, result.warnings)
		end)
	end)

	it("passes when every name is both created and referenced", function()
		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.TotalUnitsKilled,
				parameters = { teamName = "player", unitName = "bot" },
				count = 1,
				actions = { "spawn", "create", "delete", "add", "remove" },
			})
			:WithAction("spawn", spawnUnits("bot"))
			:WithAction("create", createFeatures("rock"))
			:WithAction("delete", { type = V.actionTypes.DestroyFeatures, parameters = { featureName = "rock" } })
			:WithAction(
				"add",
				{ type = V.actionTypes.AddMapMarker, parameters = { position = { x = 0, z = 0 }, markerName = "flag" } }
			)
			:WithAction("remove", { type = V.actionTypes.RemoveMapMarker, parameters = { markerName = "flag" } })))
	end)

	it("counts mission loadout entries as creating names", function()
		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "destroyUnit", "destroyFeature" },
			})
			:WithAction("destroyUnit", { type = V.actionTypes.DespawnUnits, parameters = { unitName = "loadoutBot" } })
			:WithAction(
				"destroyFeature",
				{ type = V.actionTypes.DestroyFeatures, parameters = { featureName = "loadoutRock" } }
			)
			:WithUnitLoadout({
				{
					unitDefName = "armwar",
					position = { x = 0, z = 0 },
					teamName = "player",
					unitName = "loadoutBot",
				},
			})
			:WithFeatureLoadout({
				{ featureDefName = "rockdef", position = { x = 0, z = 0 }, featureName = "loadoutRock" },
			})))
	end)

	it("counts a loadout entry's passengers as creating names", function()
		local function transport(passengerName)
			return {
				unitDefName = "atlas",
				position = { x = 0, z = 0 },
				teamName = "player",
				passengers = { { unitDefName = "armwar", unitName = passengerName } },
			}
		end
		V.env.UnitDefNames.atlas =
			{ id = 2, isTransport = true, transportCapacity = 1, transportSize = 3, transportMass = 750 }
		V.env.UnitDefNames.armwar.xsize, V.env.UnitDefNames.armwar.mass = 4, 100

		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "spawn", "destroyGuard", "destroyScout" },
			})
			:WithAction(
				"spawn",
				{ type = V.actionTypes.SpawnUnits, parameters = { unitLoadout = { transport("guard") } } }
			)
			:WithAction("destroyGuard", { type = V.actionTypes.DespawnUnits, parameters = { unitName = "guard" } })
			:WithAction("destroyScout", { type = V.actionTypes.DespawnUnits, parameters = { unitName = "scout" } })
			:WithUnitLoadout({ transport("scout") })))
	end)

	it("treats objective conditions as name references", function()
		V.assertValid(V.validate(V.mission()
			:WithObjective("watchBot", {
				textKey = "watch bot",
				type = V.conditionTypes.UnitsOwned,
				parameters = { teamName = "player", unitName = "bot" },
				atLeast = 1,
			})
			:WithObjective("watchRock", {
				textKey = "watch rock",
				type = V.conditionTypes.FeatureDestroyed,
				parameters = { featureName = "rock" },
			})
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "spawn", "create" },
			})
			:WithAction("spawn", spawnUnits("bot"))
			:WithAction("create", createFeatures("rock"))))
	end)

	it("treats the orders of an action as name references", function()
		V.env.CMD = { GUARD = 25, [25] = "GUARD" }

		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "spawn", "order" },
			})
			:WithAction("spawn", spawnUnits("bot"))
			:WithAction("order", {
				type = V.actionTypes.IssueOrders,
				parameters = { unitName = "bot", orders = { { V.env.CMD.GUARD, { unitName = "bot" } } } },
			})))

		V.env.CMD = {}
	end)

	it("treats the units of camera keyframes as name references", function()
		local result = V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "spawn", "shot", "chase", "circle" },
			})
			:WithAction("spawn", spawnUnits("hero"))
			:WithAction("shot", {
				type = V.actionTypes.PlayCameraSequence,
				parameters = {
					keyframes = {
						{ unitName = "hero", lookAtUnitName = "raiders" },
						{ position = { x = 0, z = 0 }, lookAtUnitName = "raiders" },
					},
				},
			})
			:WithAction("chase", { type = V.actionTypes.FollowCamera, parameters = { unitName = "ghosts" } })
			:WithAction("circle", { type = V.actionTypes.OrbitCamera, parameters = { unitName = "hero" } }))

		-- Named by two keyframes, listed once.
		V.assertMessage(
			result,
			"Unit name is referenced, but never created. Unit name: raiders, Referenced in: action shot (keyframes)"
		)
		V.assertMessage(
			result,
			"Unit name is referenced, but never created. Unit name: ghosts, Referenced in: action chase"
		)
		V.assertNoMessageContaining(result, "Unit name: hero")
	end)

	-- Referencing action types come from the action schema, so actions like
	-- DestroyUnits and ReclaimUnits count without being listed by hand.
	it("counts every action taking a unitName as referencing it", function()
		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.MissionStarted,
				actions = { "name", "destroy", "reclaim" },
			})
			:WithAction(
				"name",
				{ type = V.actionTypes.NameUnits, parameters = { unitName = "bot", teamName = "player" } }
			)
			:WithAction("destroy", { type = V.actionTypes.DestroyUnits, parameters = { unitName = "bot" } })
			:WithAction("reclaim", { type = V.actionTypes.ReclaimUnits, parameters = { unitName = "bot" } })))
	end)

	-- A trigger can name several units at once, e.g. a passenger and its transport,
	-- so every parameter of the name's type counts, not just the conventional one.
	it("counts every parameter taking a unitName as referencing it", function()
		V.assertValid(V.validate(V.mission()
			:WithTrigger("t", {
				type = V.conditionTypes.TransportLoaded,
				parameters = { transportName = "dropship", passengerName = "bot" },
				actions = { "ok" },
			})
			:WithTrigger("start", {
				type = V.conditionTypes.MissionStarted,
				actions = { "spawnDropship", "spawnBot" },
			})
			:WithAction("spawnDropship", spawnUnits("dropship"))
			:WithAction("spawnBot", spawnUnits("bot"))
			:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })))
	end)

	it("warns about names that are only created, or only referenced", function()
		local result = V.validate(
			V.mission()
				:WithAction("spawnUnused", spawnUnits("unusedUnit"))
				:WithAction(
					"useUnknown",
					{ type = V.actionTypes.DespawnUnits, parameters = { unitName = "unknownUnit" } }
				)
				:WithAction("createUnused", createFeatures("unusedRock"))
				:WithAction(
					"deleteUnknown",
					{ type = V.actionTypes.DestroyFeatures, parameters = { featureName = "unknownRock" } }
				)
		)

		V.assertMessage(
			result,
			"Unit name is created, but never referenced. Unit name: unusedUnit, Created in: action spawnUnused (unitLoadout[1])"
		)
		V.assertMessage(
			result,
			"Unit name is referenced, but never created. Unit name: unknownUnit, Referenced in: action useUnknown"
		)
		V.assertMessage(
			result,
			"Feature name is created, but never referenced. Feature name: unusedRock, Created in: action createUnused (featureLoadout[1])"
		)
		V.assertMessage(
			result,
			"Feature name is referenced, but never created. Feature name: unknownRock, Referenced in: action deleteUnknown"
		)
	end)

	-- Sources are comma separated, so a source must not contain a comma itself,
	-- and they are sorted so the message does not depend on table iteration order.
	it("names every source of a name separately, in a stable order", function()
		local result = V.validate(
			V.mission():WithAction("spawnUnused", spawnUnits("unusedUnit")):WithAction(
				"nameUnused",
				{ type = V.actionTypes.NameUnits, parameters = { unitName = "unusedUnit", teamName = "player" } }
			)
		)

		V.assertMessage(
			result,
			"Unit name is created, but never referenced. Unit name: unusedUnit, "
				.. "Created in: action nameUnused, action spawnUnused (unitLoadout[1])"
		)
	end)

	describe("map marker names", function()
		-- A marker left standing for the rest of the mission is ordinary, so only the
		-- removing side is checked.
		it("passes a marker that is added and never removed", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("t", {
					type = V.conditionTypes.MissionStarted,
					actions = { "addPermanent" },
				})
				:WithAction("addPermanent", {
					type = V.actionTypes.AddMapMarker,
					parameters = { markerName = "beacon", position = { x = 0, z = 0 } },
				})))
		end)

		it("warns about removing a marker that no action adds", function()
			local result = V.validate(
				V.mission()
					:WithAction("addPermanent", {
						type = V.actionTypes.AddMapMarker,
						parameters = { markerName = "beacon", position = { x = 0, z = 0 } },
					})
					:WithAction(
						"removeUnknown",
						{ type = V.actionTypes.RemoveMapMarker, parameters = { markerName = "noSuchBeacon" } }
					)
			)

			V.assertMessage(
				result,
				"Marker name is referenced, but never created. Marker name: noSuchBeacon, Referenced in: action removeUnknown"
			)
		end)
	end)

	describe("line names", function()
		-- Like markers, a line left drawn for the rest of the mission is ordinary.
		it("passes a line that is drawn and never removed", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("t", {
					type = V.conditionTypes.MissionStarted,
					actions = { "drawWall" },
				})
				:WithAction("drawWall", {
					type = V.actionTypes.DrawLines,
					parameters = { lineName = "wall", positions = { { x = 0, z = 0 }, { x = 1, z = 1 } } },
				})))
		end)

		it("warns about removing a line that no action draws", function()
			local result = V.validate(
				V.mission()
					:WithAction("drawWall", {
						type = V.actionTypes.DrawLines,
						parameters = { lineName = "wall", positions = { { x = 0, z = 0 }, { x = 1, z = 1 } } },
					})
					:WithAction(
						"removeUnknown",
						{ type = V.actionTypes.RemoveLine, parameters = { lineName = "noSuchLine" } }
					)
			)

			V.assertMessage(
				result,
				"Line name is referenced, but never created. Line name: noSuchLine, Referenced in: action removeUnknown"
			)
			V.assertNoMessageContaining(result, "Line name: wall")
		end)
	end)

	describe("cutscene IDs", function()
		--- A mission whose trigger 't' starts the given actions.
		local function startedBy(actions)
			local mission = V.mission()
			local actionIDs = {}
			for actionID, action in pairs(actions) do
				mission:WithAction(actionID, action)
				actionIDs[#actionIDs + 1] = actionID
			end
			return mission:WithTrigger("t", { type = V.conditionTypes.MissionStarted, actions = actionIDs })
		end

		local function startCutscene(cutsceneID)
			return { type = V.actionTypes.StartCutscene, parameters = { cutsceneID = cutsceneID } }
		end

		it("passes cutscenes that are defined and started", function()
			V.assertValid(V.validate(startedBy({
					playIntro = startCutscene("intro"),
					playOutro = startCutscene({ difficulties = { Easy = "outro", Hard = "intro" } }),
				})
				:WithCutscene("intro", { script = { duration = 10 } })
				:WithCutscene("outro", { script = { duration = 5 } })))
		end)

		it("reports a cutscene that is not defined", function()
			local result = V.validate(startedBy({ playGhost = startCutscene("ghost") }))

			V.assertMessage(
				result,
				"Cutscene is referenced, but not defined in Cutscenes. Cutscene: ghost, Referenced in: action playGhost"
			)
			assert.is_false(result.ok)
		end)

		it("checks every difficulty's cutscene", function()
			V.assertMessage(
				V.validate(startedBy({
					play = startCutscene({ difficulties = { Easy = "intro", Hard = "ghost" } }),
				}):WithCutscene("intro", { script = { duration = 10 } })),
				"Cutscene is referenced, but not defined in Cutscenes. Cutscene: ghost, Referenced in: action play"
			)
		end)

		it("warns about a cutscene that nothing starts", function()
			local result = V.validate(V.mission():WithCutscene("unused", { script = { duration = 10 } }))

			assert.are.same({ "Cutscene is defined, but never referenced. Cutscene: unused" }, result.warnings)
			assert.is_true(result.ok)
		end)

		it("warns about a time a cutscene never reaches", function()
			local function warningsFor(cutscene, timeElapsed)
				return V.validate(V.mission()
					:WithTrigger("t", {
						type = V.conditionTypes.CutsceneReached,
						parameters = { cutsceneID = "scene", timeElapsed = timeElapsed },
						actions = { "play" },
					})
					:WithAction("play", startCutscene("scene"))
					:WithCutscene("scene", cutscene)).warnings
			end
			local byDifficulty = { difficulties = { Easy = { duration = 5 }, Hard = { duration = 10 } } }

			assert.are.same({}, warningsFor({ script = byDifficulty }, 10))
			assert.are.same(
				{ "Cutscene 'scene' never reaches 11 s. Trigger: t" },
				warningsFor({ script = byDifficulty }, 11)
			)
			assert.are.same(
				{ "Cutscene 'scene' never reaches 0 s. Trigger: t" },
				warningsFor({ videoFile = "videos/scene.webm" }, 0)
			)
		end)
	end)

	describe("countdown IDs", function()
		it("passes countdowns that are added, including ones left to run out", function()
			V.assertValid(
				V.validate(
					V.mission()
						:WithObjective("surviveBomb", {
							textKey = "survive",
							type = V.conditionTypes.CountdownFinished,
							parameters = { countdownID = "bomb" },
						})
						:WithTrigger("start", {
							type = V.conditionTypes.MissionStarted,
							actions = { "addBomb", "addLone" },
						})
						:WithTrigger("bombDone", {
							type = V.conditionTypes.CountdownFinished,
							parameters = { countdownID = "bomb" },
							actions = { "pauseBomb" },
						})
						:WithAction(
							"addBomb",
							{ type = V.actionTypes.AddCountdown, parameters = { countdownID = "bomb", seconds = 60 } }
						)
						:WithAction(
							"pauseBomb",
							{ type = V.actionTypes.PauseCountdown, parameters = { countdownID = "bomb" } }
						)
						:WithAction(
							"addLone",
							{ type = V.actionTypes.AddCountdown, parameters = { countdownID = "lone", seconds = 10 } }
						)
				)
			)
		end)

		it("warns about a countdown an action refers to, but no action adds", function()
			local result = V.validate(
				V.mission():WithAction(
					"cancelGhost",
					{ type = V.actionTypes.CancelCountdown, parameters = { countdownID = "ghost" } }
				)
			)

			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: ghost, Referenced in: action cancelGhost"
			)
		end)

		-- Every action taking a countdownID counts, straight from the action schema.
		it("warns about time adjustments on countdowns that are never created", function()
			local result = V.validate(
				V.mission()
					:WithAction(
						"setGhost",
						{ type = V.actionTypes.SetTime, parameters = { countdownID = "setID", seconds = 5 } }
					)
					:WithAction(
						"addGhost",
						{ type = V.actionTypes.AddTime, parameters = { countdownID = "addID", seconds = 5 } }
					)
					:WithAction(
						"removeGhost",
						{ type = V.actionTypes.RemoveTime, parameters = { countdownID = "removeID", seconds = 5 } }
					)
			)

			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: setID, Referenced in: action setGhost"
			)
			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: addID, Referenced in: action addGhost"
			)
			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: removeID, Referenced in: action removeGhost"
			)
		end)

		it("warns about a countdown a trigger refers to, but no action adds", function()
			local result = V.validate(V.mission()
				:WithTrigger("watchGhost", {
					type = V.conditionTypes.CountdownReached,
					parameters = { countdownID = "ghost", timeRemaining = 10 },
					actions = { "ok" },
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } }))

			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: ghost, Referenced in: trigger watchGhost"
			)
		end)

		it("warns about a countdown an objective condition refers to, but no action adds", function()
			local result = V.validate(V.mission():WithObjective("surviveGhost", {
				textKey = "survive",
				type = V.conditionTypes.CountdownFinished,
				parameters = { countdownID = "ghost" },
			}))

			V.assertMessage(
				result,
				"Countdown is referenced, but never created. Countdown: ghost, "
					.. "Referenced in: objective surviveGhost (condition)"
			)
		end)
	end)

	describe("squad names", function()
		-- DefineSquad takes a team that an AI runs.
		before_each(function()
			V.env.Spring.GetAIInfo = function(teamID)
				return 0, "AI", 0
			end
		end)

		it("passes a squad that is defined, with a trigger waiting for it", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("start", {
					type = V.conditionTypes.MissionStarted,
					actions = { "defineRaiders" },
				})
				:WithTrigger("raidersReady", {
					type = V.conditionTypes.SquadAssembled,
					parameters = { squadName = "raiders" },
					actions = { "ok" },
				})
				:WithAction("defineRaiders", {
					type = V.actionTypes.DefineSquad,
					parameters = {
						squadName = "raiders",
						teamName = "player",
						position = { x = 100, z = 100 },
						gatherRange = 500,
						composition = { armwar = 2 },
					},
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })))
		end)

		it("passes a squad that AssembleSquad creates from named units", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("start", {
					type = V.conditionTypes.MissionStarted,
					actions = { "assembleGuards" },
				})
				:WithTrigger("guardsReady", {
					type = V.conditionTypes.SquadAssembled,
					parameters = { squadName = "guards" },
					actions = { "ok" },
				})
				:WithAction("assembleGuards", {
					type = V.actionTypes.AssembleSquad,
					parameters = { squadName = "guards", teamName = "player", unitName = "guardBots" },
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
				:WithUnitLoadout({
					{
						unitDefName = "armwar",
						position = { x = 0, z = 0 },
						teamName = "player",
						unitName = "guardBots",
					},
				})))
		end)

		it("passes a squad that SpawnSquad creates", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("start", {
					type = V.conditionTypes.MissionStarted,
					actions = { "spawnWave" },
				})
				:WithTrigger("waveGone", {
					type = V.conditionTypes.SquadDisbanded,
					parameters = { squadName = "wave" },
					actions = { "ok" },
				})
				:WithAction("spawnWave", {
					type = V.actionTypes.SpawnSquad,
					parameters = {
						squadName = "wave",
						teamName = "player",
						position = { x = 100, z = 100 },
						composition = { armwar = 2 },
					},
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })))
		end)

		it("passes a unit name that SpawnSquad gives its units", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("start", {
					type = V.conditionTypes.MissionStarted,
					actions = { "spawnWave", "despawnWave" },
				})
				:WithAction("spawnWave", {
					type = V.actionTypes.SpawnSquad,
					parameters = {
						squadName = "wave",
						teamName = "player",
						position = { x = 100, z = 100 },
						composition = { armwar = 2 },
						unitName = "bots",
					},
				})
				:WithAction("despawnWave", { type = V.actionTypes.DespawnUnits, parameters = { unitName = "bots" } })))
		end)

		it("warns about a squad a trigger refers to, but no action defines", function()
			local result = V.validate(V.mission()
				:WithTrigger("watchGhost", {
					type = V.conditionTypes.SquadDisbanded,
					parameters = { squadName = "ghost" },
					actions = { "ok" },
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } }))

			V.assertMessage(
				result,
				"Squad name is referenced, but never created. Squad name: ghost, Referenced in: trigger watchGhost"
			)
		end)

		it("warns about a squad an action refers to, but no action defines", function()
			local result = V.validate(V.mission():WithAction("runGhost", {
				type = V.actionTypes.SetSquadTask,
				parameters = { squadName = "ghost", task = "DEFEND", position = { x = 100, z = 100 } },
			}))

			V.assertMessage(
				result,
				"Squad name is referenced, but never created. Squad name: ghost, Referenced in: action runGhost"
			)
		end)
	end)

	describe("region names", function()
		it("warns about a region an action refers to, but no action defines", function()
			local result = V.validate(
				V.mission()
					:WithAction(
						"clearGhost",
						{ type = V.actionTypes.ClearAiRegion, parameters = { regionName = "ghost" } }
					)
			)

			V.assertMessage(
				result,
				"Region name is referenced, but never created. Region name: ghost, Referenced in: action clearGhost"
			)
		end)
	end)

	describe("base plan names", function()
		it("warns about a base plan an action cancels, but no action adds to", function()
			local result = V.validate(
				V.mission():WithAction(
					"cancelGhost",
					{ type = V.actionTypes.CancelBasePlan, parameters = { basePlanName = "ghost" } }
				)
			)

			V.assertMessage(
				result,
				"Base plan name is referenced, but never created. Base plan name: ghost, Referenced in: action cancelGhost"
			)
		end)
	end)

	-- The on* fields name an Event trigger, raised when the objective reaches that state.
	-- sections.lua checks the trigger exists; these checks cover the Event-specific rules.
	describe("objective events", function()
		for _, fieldName in ipairs({
			"onActivated",
			"onCanceled",
			"onProgress",
			"onCompleted",
			"onFailed",
			"onHidden",
			"onShown",
		}) do
			it("accepts " .. fieldName .. " naming an Event trigger", function()
				local result = V.validate(
					V.mission()
						:WithObjective("obj", { textKey = "ok", [fieldName] = "raised" })
						:WithTrigger("raised", { type = V.conditionTypes.Event, actions = { "act" } })
						:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
						:WithInitialStageDefinition("stage", { objectives = { "obj" } })
				)

				V.assertValid(result)
			end)

			it("reports " .. fieldName .. " naming a trigger that is not an Event", function()
				local result = V.validate(V.mission()
					:WithObjective("obj", { textKey = "ok", [fieldName] = "timer" })
					:WithTrigger("timer", {
						type = V.conditionTypes.MissionStarted,
						actions = { "act" },
					})
					:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
					:WithInitialStageDefinition("stage", { objectives = { "obj" } }))

				V.assertMessage(
					result,
					"Objective event must name an Event trigger. Objective: obj, Field: "
						.. fieldName
						.. ", Trigger: timer"
				)
			end)
		end

		-- An unowned Event trigger is inert: nothing declares a callin that can fire it.
		it("warns about an Event trigger no objective names", function()
			local result = V.validate(
				V.mission()
					:WithTrigger("orphan", { type = V.conditionTypes.Event, actions = { "act" } })
					:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
			)

			V.assertMessage(result, "Event trigger has no owners, so it can never fire. Trigger: orphan")
		end)

		it("does not warn about an Event trigger an objective names", function()
			local result = V.validate(
				V.mission()
					:WithObjective("obj", { textKey = "ok", onCompleted = "raised" })
					:WithTrigger("raised", { type = V.conditionTypes.Event, actions = { "act" } })
					:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
					:WithInitialStageDefinition("stage", { objectives = { "obj" } })
			)

			V.assertNoMessageContaining(result, "Event trigger has no owners")
		end)

		-- Any difficulty's trigger may be the one raised, so each is checked.
		it("reports a wrapped field naming a trigger that is not an Event for one difficulty", function()
			local result = V.validate(V.mission()
				:WithObjective("obj", {
					textKey = "ok",
					onCompleted = { difficulties = { Easy = "doneEasy", Hard = "timer" } },
				})
				:WithTrigger("doneEasy", { type = V.conditionTypes.Event, actions = { "act" } })
				:WithTrigger("timer", {
					type = V.conditionTypes.MissionStarted,
					actions = { "act" },
				})
				:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
				:WithInitialStageDefinition("stage", { objectives = { "obj" } }))

			V.assertMessage(
				result,
				"Objective event must name an Event trigger. Objective: obj, Field: onCompleted, Trigger: timer"
			)
		end)

		it("accepts a wrapped field naming an Event trigger for every difficulty", function()
			local result = V.validate(V.mission()
				:WithObjective("obj", {
					textKey = "ok",
					onCompleted = { difficulties = { Easy = "doneEasy", Hard = "doneHard" } },
				})
				:WithTrigger("doneEasy", { type = V.conditionTypes.Event, actions = { "act" } })
				:WithTrigger("doneHard", { type = V.conditionTypes.Event, actions = { "act" } })
				:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
				:WithInitialStageDefinition("stage", { objectives = { "obj" } }))

			V.assertValid(result)
		end)

		it("does not warn about an Event trigger named only through a wrapped field", function()
			local result = V.validate(
				V.mission()
					:WithObjective("obj", { textKey = "ok", onCompleted = { difficulties = { Easy = "raised" } } })
					:WithTrigger("raised", { type = V.conditionTypes.Event, actions = { "act" } })
					:WithAction("act", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
					:WithInitialStageDefinition("stage", { objectives = { "obj" } })
			)

			V.assertValid(result)
		end)

		-- The existence check belongs to sections.lua, so this must not double report.
		it("leaves a nonexistent trigger to the objective field validation", function()
			local result = V.validate(
				V.mission()
					:WithObjective("obj", { textKey = "ok", onCompleted = "nowhere" })
					:WithInitialStageDefinition("stage", { objectives = { "obj" } })
			)

			V.assertMessage(result, "Invalid triggerID: nowhere. Objective: obj, Field: onCompleted")
			V.assertNoMessageContaining(result, "must name an Event trigger")
		end)
	end)

	describe("trigger prerequisites", function()
		it("reports the difficulties where a trigger loads and none of its prerequisites does", function()
			local result = V.validate(V.mission()
				:WithTrigger("hardWarning", {
					type = V.conditionTypes.MissionStarted,
					settings = { difficulties = { "Hard" } },
					actions = { "ok" },
				})
				:WithTrigger("followUp", {
					type = V.conditionTypes.MissionStarted,
					settings = { prerequisites = { "hardWarning" } },
					actions = { "ok" },
				})
				:WithTrigger("followUpOnHard", {
					type = V.conditionTypes.MissionStarted,
					settings = { prerequisites = { "hardWarning" }, difficulties = { "Hard" } },
					actions = { "ok" },
				})
				:WithAction("ok", { type = V.actionTypes.SendMessage, parameters = { messageKey = "ok" } }))

			V.assertMessage(
				result,
				"Trigger has prerequisites, but none are loaded at these difficulties. Trigger: followUp, Difficulties: Story, Easy, Medium"
			)
			V.assertNoMessageContaining(result, "Trigger: followUpOnHard")
		end)
	end)

	describe("variables", function()
		it("reports a variable that is not declared", function()
			V.missionAPI().Variables = { waveSize = 3 }
			local result = V.validate(V.mission()
				:WithTrigger("t", {
					type = V.conditionTypes.CountdownReached,
					parameters = { countdownID = "bomb", timeRemaining = { variable = "delay" } },
					actions = { "a" },
				})
				:WithAction("a", {
					type = V.actionTypes.SendMessage,
					parameters = { messageKey = "ok" },
				})
				:WithObjective("o", { textKey = "ok", count = { variable = "delay" } }))

			assert.are.same({
				"Variable is not declared. Variable: delay, "
					.. "Referenced in: objective o (count), trigger t (timeRemaining)",
			}, result.errors)
		end)
	end)

	describe("reveal names", function()
		local function revealLocation(revealName)
			return {
				type = V.actionTypes.RevealLocation,
				parameters = {
					revealName = revealName,
					position = { x = 0, z = 0 },
					radius = 300,
					allianceName = "players",
				},
			}
		end

		before_each(function()
			V.missionAPI().DummyTeams = { [0] = 3 }
		end)

		-- Like markers, a reveal left for the rest of the mission is ordinary.
		it("passes a reveal that is never unrevealed", function()
			V.assertValid(V.validate(V.mission()
				:WithTrigger("t", {
					type = V.conditionTypes.MissionStarted,
					actions = { "seeBase" },
				})
				:WithAction("seeBase", revealLocation("base"))))
		end)

		it("warns about unrevealing a name that no action reveals", function()
			local result = V.validate(
				V.mission():WithAction("seeBase", revealLocation("base")):WithAction(
					"unrevealUnknown",
					{ type = V.actionTypes.UnrevealLocation, parameters = { revealName = "noSuchReveal" } }
				)
			)

			V.assertMessage(
				result,
				"Reveal name is referenced, but never created. Reveal name: noSuchReveal, Referenced in: action unrevealUnknown"
			)
			V.assertNoMessageContaining(result, "Reveal name: base")
		end)

		it("passes unrevealing a name that an action reveals", function()
			local loseBase = { type = V.actionTypes.UnrevealLocation, parameters = { revealName = "base" } }
			local result =
				V.validate(V.mission():WithAction("seeBase", revealLocation("base")):WithAction("loseBase", loseBase))

			V.assertNoMessageContaining(result, "Reveal name")
		end)
	end)
end)

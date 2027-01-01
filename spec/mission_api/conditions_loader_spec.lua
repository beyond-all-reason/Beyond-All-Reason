local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

local parameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
local conditionsLoader = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")

-- Load the real condition definitions once for the integration section below.
-- (Real trigger files read GG['MissionAPI'].Modules.ParameterTypes at include time.)
GG["MissionAPI"] = { Modules = { ParameterTypes = parameterTypes } }
MissionSpecEnv.registerModules(env)
local realDefinitions = conditionsLoader.LoadConditionDefinitions()
local realConditionFiles = VFS.DirList("luarules/mission_api/conditions/", "*.lua")

describe("mission_api.conditions_loader", function()
	before_each(function()
		-- Real condition definition files read the parameter types from GG at include time.
		GG["MissionAPI"] = { Modules = { ParameterTypes = parameterTypes } }
		MissionSpecEnv.registerModules(env)
	end)

	-- ── LoadConditionDefinitions (isolated, mocked trigger files) ───────────────

	describe("LoadConditionDefinitions", function()
		-- Runs the loader against a controlled, ordered list of fake trigger
		-- definitions by stubbing the VFS calls it makes, then restores them.
		local function loadWith(fakeFiles)
			local origDirList, origInclude = env.VFS.DirList, env.VFS.Include
			local paths, defsByPath = {}, {}
			for i, file in ipairs(fakeFiles) do
				paths[i] = file.path
				defsByPath[file.path] = file.def
			end

			env.VFS.DirList = function()
				return paths
			end
			env.VFS.Include = function(path, ...)
				if defsByPath[path] then
					return defsByPath[path]
				end
				return origInclude(path, ...)
			end

			local ok, result = pcall(conditionsLoader.LoadConditionDefinitions)

			env.VFS.DirList, env.VFS.Include = origDirList, origInclude
			assert(ok, result)
			return result
		end

		it("assigns sequential type IDs in directory-list order", function()
			local definitions = loadWith({
				{ path = "a.lua", def = { type = "Alpha", kind = "event" } },
				{ path = "b.lua", def = { type = "Beta", kind = "event" } },
				{ path = "c.lua", def = { type = "Gamma", kind = "event" } },
			})

			assert.are.same({ Alpha = 1, Beta = 2, Gamma = 3 }, definitions.Types)
		end)

		it("keeps a definition's parameters and defaults missing ones to an empty table", function()
			local alphaParameters = { { name = "a" } }
			local definitions = loadWith({
				{ path = "a.lua", def = { type = "Alpha", kind = "event", parameters = alphaParameters } },
				{ path = "b.lua", def = { type = "Beta", kind = "event" } }, -- no parameters field
			})

			-- Kept as-is (same reference, not copied):
			assert.are.equal(alphaParameters, definitions.Parameters[1])
			-- Defaulted via `parameters or {}`:
			assert.are.same({}, definitions.Parameters[2])
		end)

		it("indexes callin handlers by callin name then type ID", function()
			local alphaGameFrame = function() end
			local betaGameFrame = function() end
			local betaUnitDestroyed = function() end

			local definitions = loadWith({
				{ path = "a.lua", def = { type = "Alpha", kind = "event", callins = { GameFrame = alphaGameFrame } } },
				{
					path = "b.lua",
					def = {
						type = "Beta",
						kind = "event",
						callins = { GameFrame = betaGameFrame, UnitDestroyed = betaUnitDestroyed },
					},
				},
				{ path = "c.lua", def = { type = "Gamma", kind = "event" } }, -- statistics-like: no callins
			})

			-- One callin shared by two types, keyed by type ID:
			assert.are.equal(alphaGameFrame, definitions.Callins.GameFrame[1])
			assert.are.equal(betaGameFrame, definitions.Callins.GameFrame[2])
			-- A callin unique to a single type:
			assert.are.equal(betaUnitDestroyed, definitions.Callins.UnitDestroyed[2])
			assert.is_nil(definitions.Callins.UnitDestroyed[1])
			-- A definition without callins is absent from every callin map:
			for _, handlers in pairs(definitions.Callins) do
				assert.is_nil(handlers[3])
			end
		end)

		it("returns the shared settings schema", function()
			local definitions = loadWith({ { path = "a.lua", def = { type = "Alpha", kind = "event" } } })
			local ParameterTypes = parameterTypes.Types

			assert.are.same({
				prerequisites = ParameterTypes.TriggerIDs,
				repeating = ParameterTypes.Boolean,
				maxRepeats = ParameterTypes.Quantity,
				difficulties = ParameterTypes.Difficulties,
				coop = ParameterTypes.Boolean,
				active = ParameterTypes.Boolean,
				stages = ParameterTypes.StageIDs,
			}, definitions.Settings)
		end)

		it("returns only Types, Kinds, Settings, Parameters, and Callins", function()
			local definitions = loadWith({ { path = "a.lua", def = { type = "Alpha", kind = "event" } } })

			local keys = {}
			for key in pairs(definitions) do
				keys[key] = true
			end
			assert.are.same({
				Types = true,
				Kinds = true,
				Settings = true,
				Parameters = true,
				Callins = true,
			}, keys)
		end)

		it("records the kind per type ID", function()
			local definitions = loadWith({
				{ path = "a.lua", def = { type = "Alpha", kind = "event" } },
				{ path = "b.lua", def = { type = "Beta", kind = "metric" } },
			})

			assert.are.equal("event", definitions.Kinds[definitions.Types.Alpha])
			assert.are.equal("metric", definitions.Kinds[definitions.Types.Beta])
		end)

		it("handles an empty triggers directory", function()
			local definitions = loadWith({})

			assert.are.same({}, definitions.Types)
			assert.are.same({}, definitions.Parameters)
			assert.are.same({}, definitions.Callins)
		end)
	end)

	-- ── LoadConditionDefinitions (integration, real trigger files) ──────────────

	describe("LoadConditionDefinitions with the real trigger files", function()
		it("registers every trigger file as a unique type", function()
			local typeCount = 0
			for _ in pairs(realDefinitions.Types) do
				typeCount = typeCount + 1
			end

			assert.are.equal(#realConditionFiles, typeCount)
		end)

		it("maps callins to the correct condition types", function()
			local T = realDefinitions.Types
			local C = realDefinitions.Callins

			-- Countdowns drive the countdown triggers, and the mission's start drives MissionStarted:
			assert.is_function(C.GameStart[T.MissionStarted])
			assert.is_function(C.CountdownEnded[T.CountdownFinished])
			assert.is_function(C.CountdownTick[T.CountdownReached])
			assert.is_nil(C.GameFrame[T.CountdownFinished])

			-- Cutscenes drive the cutscene triggers:
			assert.is_function(C.CutsceneChanged[T.CutsceneStarted])
			assert.is_function(C.CutsceneChanged[T.CutsceneEnded])
			assert.is_function(C.CutsceneTick[T.CutsceneReached])

			-- Campaign AI triggers:
			assert.is_function(C.BasePlanFinished[T.BasePlanFinished])
			assert.is_function(C.SquadAssembled[T.SquadAssembled])
			assert.is_function(C.SquadDisbanded[T.SquadDisbanded])
			assert.is_function(C.SquadRetreated[T.SquadRetreated])
			assert.is_function(C.SquadEnteredRegion[T.SquadEnteredRegion])
			assert.is_function(C.SquadLeftRegion[T.SquadLeftRegion])

			-- A player's interface events drive the interface triggers:
			assert.is_function(C.ElementClicked[T.ElementClicked])
			assert.is_function(C.HotkeyUsed[T.HotkeyUsed])

			-- An area in a player's view is looked at every game frame:
			assert.is_function(C.GameFrame[T.CameraShowsArea])

			-- GameFrame drives resource triggers:
			assert.is_function(C.GameFrame[T.ResourceStored])
			assert.is_function(C.GameFrame[T.ResourceIncome])
			assert.is_function(C.GameFrame[T.ResourcePull])

			-- Area tracking for location triggers:
			assert.is_function(C.UnitsEnteredArea[T.UnitEnteredLocation])
			assert.is_function(C.UnitsLeftArea[T.UnitLeftLocation])
			assert.is_function(C.UnitsEnteredArea[T.UnitDwellLocation])
			assert.is_function(C.UnitsLeftArea[T.UnitDwellLocation])
			assert.is_function(C.GameFrame[T.UnitDwellLocation])
			assert.is_function(C.GameFrame[T.LocationRevealed])
			assert.is_function(C.UnitsEnteredArea[T.UnitsGatheredInLocation])
			assert.is_function(C.UnitsLeftArea[T.UnitsGatheredInLocation])
			assert.is_function(C.GameFrame[T.UnitsGatheredInLocation])
			assert.is_function(C.UnitFinished[T.UnitsGatheredInLocation])
			assert.is_function(C.UnitDestroyed[T.UnitsGatheredInLocation])
			assert.is_function(C.UnitGiven[T.UnitsGatheredInLocation])
			assert.is_function(C.UnitsEnteredArea[T.AreaCleared])
			assert.is_function(C.UnitsLeftArea[T.AreaCleared])
			assert.is_function(C.GameFrame[T.AreaCleared])
			assert.is_function(C.MetaUnitAdded[T.AreaCleared])
			assert.is_function(C.MetaUnitRemoved[T.AreaCleared])

			-- Event-driven triggers:
			assert.is_function(C.MetaUnitAdded[T.UnitExists])
			assert.is_function(C.MetaUnitRemoved[T.UnitNotExists])
			assert.is_function(C.UnitDamaged[T.UnitAttacked])
			assert.is_function(C.UnitDestroyed[T.UnitKilled])
			assert.is_function(C.UnitDestroyed[T.UnitReclaimed])
			assert.is_function(C.UnitTaken[T.UnitCaptured])
			assert.is_function(C.UnitGiven[T.UnitReceived])
			assert.is_function(C.UnitCreated[T.UnitResurrected])
			assert.is_function(C.UnitCreated[T.ConstructionStarted])
			assert.is_function(C.BuildAssisted[T.ConstructionStarted])
			assert.is_function(C.UnitFinished[T.ConstructionFinished])
			assert.is_function(C.DetectionUpdate[T.UnitDetected])
			assert.is_function(C.DetectionUpdate[T.UnitUndetected])
			assert.is_function(C.UnitBuildStepPost[T.ConstructionProgress])
			assert.is_function(C.MetaUnitRemoved[T.ConstructionProgress])
			assert.is_function(C.MetaUnitRemoved[T.ConstructionCanceled])
			assert.is_function(C.UnitCreated[T.ProductionStarted])
			assert.is_function(C.UnitDestroyed[T.ProductionCanceled])
			assert.is_function(C.UnitTaken[T.ProductionCanceled])
			assert.is_function(C.UnitIdlePost[T.UnitIdled])
			assert.is_function(C.UnitIdlePost[T.UnitUnidled])
			assert.is_function(C.UnitLoaded[T.UnitLoaded])
			assert.is_function(C.UnitUnloaded[T.UnitUnloaded])
			assert.is_function(C.TeamDied[T.TeamDestroyed])
			assert.is_function(C.FeatureCreated[T.FeatureCreated])
			assert.is_function(C.FeatureDestroyed[T.FeatureReclaimed])
			assert.is_function(C.FeatureDestroyed[T.FeatureDestroyed])
			assert.is_function(C.UnitLoaded[T.TransportLoaded])
			assert.is_function(C.UnitUnloaded[T.TransportUnloaded])
		end)

		it("registers no callins for statistics, mission-control, and event triggers", function()
			local T = realDefinitions.Types
			local C = realDefinitions.Callins

			assert.is_number(T.Event)
			for callinName, handlers in pairs(C) do
				assert.is_nil(handlers[T.TotalUnitsLost], callinName)
				assert.is_nil(handlers[T.TotalUnitsBuilt], callinName)
				assert.is_nil(handlers[T.TotalUnitsKilled], callinName)
				assert.is_nil(handlers[T.TotalUnitsCaptured], callinName)
				assert.is_nil(handlers[T.UnitsOwned], callinName)
				assert.is_nil(handlers[T.Victory], callinName)
				assert.is_nil(handlers[T.Defeat], callinName)
				assert.is_nil(handlers[T.Event], callinName)
			end
		end)
	end)

	-- ── ProcessRawTriggers ────────────────────────────────────────────────────

	describe("ProcessRawTriggers", function()
		it("applies default settings when a trigger has none", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				t = { type = "Alpha" },
			})

			local settings = triggers.t.settings
			assert.are.same({}, settings.prerequisites)
			assert.is_false(settings.repeating)
			assert.is_false(settings.coop)
			assert.is_true(settings.active)
			assert.are.same({}, settings.stages)
			assert.is_nil(settings.difficulties)
		end)

		it("preserves settings that are already specified", function()
			local difficulties = { "Hard" }
			local triggers = conditionsLoader.ProcessRawTriggers({
				t = {
					type = "Alpha",
					settings = {
						prerequisites = { "p1" },
						repeating = true,
						difficulties = difficulties,
						coop = true,
						stages = { "stage1" },
					},
				},
			})

			local settings = triggers.t.settings
			assert.are.same({ "p1" }, settings.prerequisites)
			assert.is_true(settings.repeating)
			assert.are.same({ "Hard" }, settings.difficulties)
			assert.is_true(settings.coop)
			assert.are.same({ "stage1" }, settings.stages)
		end)

		it("makes a set of a trigger's stages, and no set for a trigger without stages", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				twoStages = { type = "Alpha", settings = { stages = { "stage1", "stage2" } } },
				noStages = { type = "Alpha", settings = { stages = {} } },
			})

			local stageSet = triggers.twoStages.stageSet
			assert.is_truthy(stageSet.stage1)
			assert.is_truthy(stageSet.stage2)
			assert.is_nil(stageSet.stage3)
			assert.is_nil(triggers.noStages.stageSet)
		end)

		it("(re)initializes triggered=false and repeatCount=0", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				t = { type = "Alpha", triggered = true, repeatCount = 7 },
			})

			assert.is_false(triggers.t.triggered)
			assert.are.equal(0, triggers.t.repeatCount)
		end)

		it("processes every trigger in the input map", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				a = { type = "Alpha" },
				b = { type = "Beta" },
			})

			assert.is_table(triggers.a)
			assert.is_table(triggers.b)
		end)

		it("returns deep copies independent of the input tables", function()
			local raw = { t = { type = "Alpha", parameters = { quantity = 1 } } }
			local triggers = conditionsLoader.ProcessRawTriggers(raw)

			assert.are_not.equal(raw.t, triggers.t) -- top-level copy
			assert.are_not.equal(raw.t.parameters, triggers.t.condition.parameters) -- nested deep copy
			assert.are.same({ quantity = 1 }, triggers.t.condition.parameters) -- but equal by value
		end)

		it("leaves the raw trigger tables as the mission declares them", function()
			local raw = { t = { type = "Alpha" } }

			conditionsLoader.ProcessRawTriggers(raw)

			assert.are.same({ t = { type = "Alpha" } }, raw)
		end)

		it("preserves an explicit active = false", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				t = { type = "Alpha", settings = { active = false } },
			})

			assert.is_false(triggers.t.settings.active)
		end)

		it("defaults active to true when settings omit it", function()
			local triggers = conditionsLoader.ProcessRawTriggers({
				t = { type = "Alpha", settings = { repeating = true } },
			})

			assert.is_true(triggers.t.settings.active)
		end)
	end)
end)

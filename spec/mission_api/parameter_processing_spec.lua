local MissionSpecEnv = require("mission_api.spec_helper")

-- Definition files and parameter_processing itself read from GG when they are included.
local env = MissionSpecEnv.new()
local parameterTypes = MissionSpecEnv.registerModules(env).ParameterTypes
local actionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/actions_loader.lua").LoadActionDefinitions()
local conditionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	.LoadConditionDefinitions()
GG["MissionAPI"].ActionDefinitions = actionDefinitions
GG["MissionAPI"].ConditionDefinitions = conditionDefinitions
GG["MissionAPI"].Teams = { player = 0, [0] = "player" }
local parameterProcessing = MissionSpecEnv.include(env, "luarules/mission_api/parameter_processing.lua")
GG["MissionAPI"] = nil

local actionTypes = actionDefinitions.Types
local conditionTypes = conditionDefinitions.Types

local GROUND_HEIGHT = 42

--- Processing runs on validated data, so these mirror what validation guarantees.
describe("mission_api.parameter_processing", function()
	local originalReadWAV, originalUnitDefNames

	--- Processes action 'a', and returns its parameters afterwards.
	local function processAction(action)
		local actions = { a = action }
		parameterProcessing.ProcessActionParameters(actions)
		return actions.a.parameters
	end

	--- Processes the condition of trigger 't', and returns its parameters afterwards.
	local function processCondition(condition)
		local triggers = { t = { condition = condition } }
		parameterProcessing.ProcessTriggerParameters(triggers)
		return condition.parameters
	end

	before_each(function()
		GG["MissionAPI"] = { soundFiles = {} }
		env.Spring.GetGroundHeight = function()
			return GROUND_HEIGHT
		end

		originalUnitDefNames = env.UnitDefNames
		originalReadWAV = env.ReadWAV
		env.UnitDefNames = { armwar = { id = 7 } }
		env.ReadWAV = function()
			return { Length = 1.5 }
		end
	end)

	after_each(function()
		GG["MissionAPI"] = nil
		env.UnitDefNames = originalUnitDefNames
		env.ReadWAV = originalReadWAV
	end)

	describe("Position", function()
		it("fills in the ground height when a position has no y", function()
			local parameters = processAction({
				type = actionTypes.AddMapMarker,
				parameters = { markerName = "flag", position = { x = 1, z = 2 } },
			})

			assert.are.equal(GROUND_HEIGHT, parameters.position.y)
		end)

		it("keeps a y that the mission specified", function()
			local parameters = processAction({
				type = actionTypes.AddMapMarker,
				parameters = { markerName = "flag", position = { x = 1, y = 5, z = 2 } },
			})

			assert.are.equal(5, parameters.position.y)
		end)
	end)

	it("turns a list of enum values into a set", function()
		local parameters = processAction({
			type = actionTypes.HideUI,
			parameters = { components = { "minimap", "buildmenu" } },
		})

		assert.are.same({ components = { minimap = true, buildmenu = true } }, parameters)
	end)

	describe("Positions", function()
		it("fills in the ground height for every position", function()
			local parameters = processAction({
				type = actionTypes.DrawLines,
				parameters = { positions = { { x = 1, z = 2 }, { x = 3, y = 9, z = 4 } } },
			})

			assert.are.equal(GROUND_HEIGHT, parameters.positions[1].y)
			assert.are.equal(9, parameters.positions[2].y)
		end)
	end)

	describe("Orders", function()
		it("turns a build order unitDefName into its negative unit def ID", function()
			local parameters = processAction({
				type = actionTypes.IssueOrders,
				parameters = { unitName = "bot", orders = { { "armwar", { 0, 0, 0 } } } },
			})

			assert.are.same({ -7, { 0, 0, 0 } }, parameters.orders[1])
		end)

		it("leaves an order with a numeric command ID alone", function()
			local parameters = processAction({
				type = actionTypes.IssueOrders,
				parameters = { unitName = "bot", orders = { { 40, { 0, 0, 0 } } } },
			})

			assert.are.same({ 40, { 0, 0, 0 } }, parameters.orders[1])
		end)
	end)

	describe("SoundFile", function()
		it("records the length of the sound file", function()
			processAction({
				type = actionTypes.PlaySound,
				parameters = { soundFile = "sounds/beep.wav" },
			})

			assert.are.equal(1.5, (GG["MissionAPI"] --[[@as table<string, any>]]).soundFiles["sounds/beep.wav"])
		end)
	end)

	describe("Color", function()
		it("turns { r, g, b } fields into the engine's array", function()
			local parameters = processAction({
				type = actionTypes.SetMapLighting,
				parameters = {
					tint = { r = 1, g = 0.5, b = 0 },
					groundDiffuseColor = { r = 0.2, g = 0.3, b = 0.9 },
				},
			})

			assert.are.same({ 1, 0.5, 0 }, parameters.tint)
			assert.are.same({ 0.2, 0.3, 0.9 }, parameters.groundDiffuseColor)
		end)
	end)

	describe("CameraKeyframes", function()
		it("fills in the ground height for keyframe positions that have no y", function()
			local parameters = processAction({
				type = actionTypes.PlayCameraSequence,
				parameters = {
					keyframes = {
						{ position = { x = 10, z = 20 }, lookAtPosition = { x = 1, z = 2 } },
						{ position = { x = 10, y = 500, z = 20 } },
						{ unitName = "hero", lookAtUnitName = "boss" },
					},
				},
			})

			local keyframes = parameters.keyframes
			assert.are.same({ x = 10, y = GROUND_HEIGHT, z = 20 }, keyframes[1].position)
			assert.are.same({ x = 1, y = GROUND_HEIGHT, z = 2 }, keyframes[1].lookAtPosition)
			assert.are.equal(500, keyframes[2].position.y)
			assert.are.same({ unitName = "hero", lookAtUnitName = "boss" }, keyframes[3])
		end)
	end)

	describe("UnitFilter", function()
		it("turns the team name into its team ID and the unit def name into a set of its ID", function()
			local unitFilter = parameterProcessing.ProcessValue(
				parameterTypes.Types.UnitFilter,
				{ unitName = "commander", unitDefName = "armwar", teamName = "player" }
			)

			assert.are.same({ unitName = "commander", unitDefName = { [7] = true }, teamName = 0 }, unitFilter)
		end)
	end)

	describe("UnitFilters", function()
		it("turns the team name of every unit filter into its team ID", function()
			local unitFilters = parameterProcessing.ProcessValue(
				parameterTypes.Types.UnitFilters,
				{ { teamName = "player" }, { unitName = "pawn" } }
			)

			assert.are.same({ { teamName = 0 }, { unitName = "pawn" } }, unitFilters)
		end)
	end)

	describe("MessageType", function()
		it("turns the message type name into its value", function()
			local parameters = processAction({
				type = actionTypes.SendMessage,
				parameters = { messageKey = "mission.intro", messageType = "Notification" },
			})

			local messageTypes =
				MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua").Enums.MessageType
			assert.are.equal(messageTypes.Notification, parameters.messageType)
		end)
	end)

	describe("enum sets", function()
		it("turns the list of values into a set", function()
			local parameters = processCondition({
				type = conditionTypes.ResourceIncome,
				parameters = { teamID = 0, resource = "metal", quantity = 1, sources = { "extractor", "reclaim" } },
			})

			assert.are.same({ extractor = true, reclaim = true }, parameters.sources)
		end)
	end)

	it("leaves parameters the mission did not set alone", function()
		local parameters = processAction({
			type = actionTypes.PlaySound,
			parameters = { soundFile = "sounds/beep.wav" },
		})

		assert.is_nil(parameters.enqueue)
	end)

	it("processes an action without parameters", function()
		assert.has_no.error(function()
			processAction({ type = actionTypes.Victory })
		end)
	end)
end)

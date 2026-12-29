local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

-- mirror eager module loading in api_missions.lua; the trigger files read
-- GG['MissionAPI'].Modules.ParameterTypes at load time.
GG["MissionAPI"] = GG["MissionAPI"] or {}
GG["MissionAPI"].Modules = GG["MissionAPI"].Modules or {}
GG["MissionAPI"].Modules.ParameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
MissionSpecEnv.registerModules(env)

local conditionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
	.LoadConditionDefinitions()
local parameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
local schemaUtils = MissionSpecEnv.include(env, "luarules/mission_api/schema_utils.lua")

local conditionTypes = conditionDefinitions.Types

describe("mission_api.schema_utils", function()
	describe("GetTypesWithParameterType", function()
		-- UnitName is used for the reference tracking in validation.lua, which is
		-- what this helper exists for now that condition kinds are declared
		-- explicitly rather than inferred from a Quantity parameter.
		it("returns all condition types that have a UnitName parameter", function()
			local result =
				schemaUtils.GetTypesWithParameterType(conditionDefinitions.Parameters, parameterTypes.Types.UnitName)
			assert.is_true(result[conditionTypes.UnitsOwned])
			assert.is_true(result[conditionTypes.TotalUnitsKilled])
			assert.is_true(result[conditionTypes.TotalUnitsLost])
		end)

		it("does not include condition types that lack a UnitName parameter", function()
			local result =
				schemaUtils.GetTypesWithParameterType(conditionDefinitions.Parameters, parameterTypes.Types.UnitName)
			assert.is_nil(result[conditionTypes.CountdownFinished])
			assert.is_nil(result[conditionTypes.ResourceStored])
		end)

		it("returns an empty table when no types have the given parameter type", function()
			local result = schemaUtils.GetTypesWithParameterType(conditionDefinitions.Parameters, "NonExistentType")
			assert.are.same({}, result)
		end)

		it("finds the Resource parameter on exactly the resource metrics", function()
			local result =
				schemaUtils.GetTypesWithParameterType(conditionDefinitions.Parameters, parameterTypes.Types.Resource)
			assert.is_true(result[conditionTypes.ResourceStored])
			assert.is_true(result[conditionTypes.ResourceIncome])
			assert.is_true(result[conditionTypes.ResourcePull])
			assert.is_nil(result[conditionTypes.UnitsOwned])
		end)
	end)

	describe("GetParameterNamesWithType", function()
		it("returns every parameter of the given type, per condition type", function()
			local result =
				schemaUtils.GetParameterNamesWithType(conditionDefinitions.Parameters, parameterTypes.Types.UnitName)

			-- A trigger can name several units at once, e.g. a passenger and its transport.
			table.sort(result[conditionTypes.TransportLoaded])
			assert.are.same({ "passengerName", "transportName" }, result[conditionTypes.TransportLoaded])
			assert.are.same({ "unitName" }, result[conditionTypes.UnitsOwned])
		end)

		it("omits condition types without a parameter of that type", function()
			local result =
				schemaUtils.GetParameterNamesWithType(conditionDefinitions.Parameters, parameterTypes.Types.UnitName)

			assert.is_nil(result[conditionTypes.CountdownFinished])
		end)

		it("returns an empty table when no types have the given parameter type", function()
			local result = schemaUtils.GetParameterNamesWithType(conditionDefinitions.Parameters, "NonExistentType")
			assert.are.same({}, result)
		end)
	end)

	describe("CollateSchemas", function()
		it("includes the settings every trigger shares, with I18N keys for name and description", function()
			GG["MissionAPI"].ConditionDefinitions = conditionDefinitions
			GG["MissionAPI"].ActionDefinitions = { Types = {}, Parameters = {} }

			local schemas = schemaUtils.CollateSchemas()

			local expectedSettings = {}
			local settings = MissionSpecEnv.include(env, "luarules/mission_api/triggers_schema.lua").Settings
			for name, parameterType in pairs(settings) do
				expectedSettings[name] = {
					type = parameterType,
					i18nNameKey = "missionEditor.triggerSettings." .. name .. ".name",
					i18nDescriptionKey = "missionEditor.triggerSettings." .. name .. ".description",
				}
			end
			assert.are.same(expectedSettings, schemas.triggerSettings)
			assert.is_not_nil(schemas.conditions.UnitKilled)
		end)

		it("includes the fields of a unit filter, with I18N keys for name and description", function()
			GG["MissionAPI"].ConditionDefinitions = conditionDefinitions
			GG["MissionAPI"].ActionDefinitions = { Types = {}, Parameters = {} }

			local schemas = schemaUtils.CollateSchemas()

			local expectedFields = {}
			local fields = MissionSpecEnv.include(env, "luarules/mission_api/unit_filter_schema.lua").UnitFilterFields
			for index, field in ipairs(fields) do
				expectedFields[index] = {
					name = field.name,
					type = field.type,
					i18nNameKey = "missionEditor.unitFilterFields." .. field.name .. ".name",
					i18nDescriptionKey = "missionEditor.unitFilterFields." .. field.name .. ".description",
				}
			end
			assert.are.same(expectedFields, schemas.unitFilterFields)
		end)

		it("includes the fields of a cutscene script, with I18N keys", function()
			GG["MissionAPI"].ConditionDefinitions = conditionDefinitions
			GG["MissionAPI"].ActionDefinitions = { Types = {}, Parameters = {} }

			local schemas = schemaUtils.CollateSchemas()

			assert.are.same({
				type = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua").Types.PositiveQuantity,
				i18nNameKey = "missionEditor.cutsceneScriptSettings.duration.name",
				i18nDescriptionKey = "missionEditor.cutsceneScriptSettings.duration.description",
			}, schemas.cutsceneScriptSettings.duration)
		end)
	end)
end)

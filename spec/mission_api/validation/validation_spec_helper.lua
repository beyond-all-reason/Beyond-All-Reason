---
--- Shared setup for the validation specs: definitions, engine mocks, and helpers
--- for validating a mission and asserting on the messages it produced.
---

local MissionSpecEnv = require("mission_api.spec_helper")

-- busted only exposes luassert as a global inside spec files, not in required modules.
local assert = require("luassert")

local MissionBuilder = VFS.Include("spec/builders/mission_builder.lua")

-- The definition files read the Mission API modules from GG when they are included, in a
-- specific load order, mirroring the eager module loading in api_missions.lua. GG is put
-- back afterwards, so no other spec's mock is disturbed.
-- The engine globals are shared by every spec file, so validation runs in an env of its own,
-- where a spec can stub them.
local env = MissionSpecEnv.new()
local previousMissionAPI = GG["MissionAPI"]
local modules = MissionSpecEnv.registerModules(env)
local definitions = {
	ParameterTypes = modules.ParameterTypes --[[@as table<string, any>]],
	ActionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/actions_loader.lua").LoadActionDefinitions(),
	ConditionDefinitions = MissionSpecEnv.include(env, "luarules/mission_api/conditions_loader.lua")
		.LoadConditionDefinitions(),
}
definitions.ParameterTypes.Enums[definitions.ParameterTypes.Types.EffectType] =
	MissionSpecEnv.include(env, "luarules/mission_api/effects_loader.lua").LoadEffectDefinitions().Types
GG["MissionAPI"] = previousMissionAPI

-- Validation reads its definitions from GG, the way the rest of the API does, so a stand-in
-- for what api_missions.lua installs is held here and put in place only while it runs.
local missionAPI = {
	Modules = modules,
	ActionDefinitions = definitions.ActionDefinitions,
	ConditionDefinitions = definitions.ConditionDefinitions,
}

local validation = MissionSpecEnv.include(env, "luarules/mission_api/validation.lua")
local originalCMD, originalGameCMD = env.CMD, env.GameCMD

local helper = {
	env = env,
	validation = validation,
	definitions = definitions,
	conditionTypes = definitions.ConditionDefinitions.Types,
	actionTypes = definitions.ActionDefinitions.Types,
}

--- Engine globals the validators read. Set per test, since other specs reset them.
function helper.mockEngineGlobals()
	env.CMD, env.GameCMD = originalCMD, originalGameCMD
	-- The named team and alliance of a single player start script.
	missionAPI.Teams = { player = 0, [0] = "player" }
	missionAPI.Alliances = { players = 0, [0] = "players" }
	missionAPI.DummyTeams = {}
	missionAPI.Variables = {}
	missionAPI.GameSetupErrors = nil
	env.Spring.GetAllyTeamList = function()
		return { 0 }
	end
	-- No team is run by an AI.
	env.Spring.GetAIInfo = function() end
	env.Spring.GetTeamLuaAI = function() end
	env.Game = { footprintScale = 2 }
	env.UnitDefNames = { armwar = { id = 1 } }
	env.FeatureDefNames = { rockdef = { id = 1 } }
	env.WeaponDefNames = {}
end

function helper.mission()
	return MissionBuilder.new()
end

--- Runs `call` with `installed` as GG["MissionAPI"], putting back whatever was there.
--- Validation reads its definitions from GG, so every call to it goes through here.
function helper.withMissionAPI(installed, call)
	local previous = GG["MissionAPI"]
	GG["MissionAPI"] = installed
	local ok, result = call()
	GG["MissionAPI"] = previous

	return ok, result
end

--- The definitions api_missions.lua installs, as GG["MissionAPI"] holds them.
function helper.missionAPI()
	return missionAPI
end

--- Validates a mission, given as a builder or a raw table. The returned result has
--- its errors and warnings flattened into `messages`, since both are asserted on.
--- @return table result { ok, errors, warnings, messages }
function helper.validate(mission)
	local raw = type(mission) == "table" and mission.Build and mission:Build() or mission

	local succeeded, result = helper.withMissionAPI(missionAPI, function()
		return pcall(validation.ValidateMission, raw)
	end)

	assert(succeeded, result)

	local messages = {}
	for _, message in ipairs(result.errors) do
		messages[#messages + 1] = message
	end
	for _, message in ipairs(result.warnings) do
		messages[#messages + 1] = message
	end
	result.messages = messages

	return result
end

local function describeMessages(result)
	if #result.messages == 0 then
		return "no messages were reported"
	end
	return "reported messages:\n  " .. table.concat(result.messages, "\n  ")
end

--- @param result table as returned by helper.validate
function helper.assertMessage(result, message)
	assert.is_true(
		table.contains(result.messages, message),
		"expected message:\n  " .. message .. "\nbut " .. describeMessages(result)
	)
end

--- @param result table as returned by helper.validate
function helper.assertNoMessage(result, message)
	assert.is_false(
		table.contains(result.messages, message),
		"expected no message:\n  " .. message .. "\nbut it was reported"
	)
end

--- @param result table as returned by helper.validate
function helper.assertNoMessageContaining(result, text)
	assert.is_false(
		table.any(result.messages, function(message)
			return message:find(text, 1, true) ~= nil
		end),
		"expected no message containing:\n  " .. text .. "\nbut " .. describeMessages(result)
	)
end

--- @param result table as returned by helper.validate
function helper.assertValid(result)
	assert.are.same({}, result.messages)
	assert.is_true(result.ok)
end

--- Validates a mission whose action 'a' is the one under test, referenced by a trigger.
function helper.validateAction(action)
	return helper.validate(helper
		.mission()
		:WithTrigger("t", {
			type = helper.conditionTypes.MissionStarted,
			actions = { "a" },
		})
		:WithAction("a", action))
end

--- Validates a mission whose trigger 't' is the one under test, with a valid action.
function helper.validateTrigger(trigger)
	return helper.validate(
		helper
			.mission()
			:WithTrigger("t", trigger)
			:WithAction("ok", { type = helper.actionTypes.SendMessage, parameters = { messageKey = "ok" } })
	)
end

--- A valid trigger of the given type, referencing the 'ok' action from validateTrigger.
function helper.trigger(conditionType, parameters)
	return { type = conditionType, parameters = parameters, actions = { "ok" } }
end

return helper

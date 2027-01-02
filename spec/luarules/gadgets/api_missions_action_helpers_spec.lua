-- System under test: the minimum income that api_missions_action_helpers.lua pays, set through the
-- SetMinimumIncome action and run by the gadget's GameFrame.
--
-- Double at its boundary: one team's economy, standing in for the engine. Its contract, as in Recoil:
-- * Spring.AddTeamResource adds the amount times the team's income multiplier to the current window's income.
-- * The team's production is added every frame, already multiplied.
-- * On frames divisible by 30, after Lua's GameFrame, the current window becomes the reported income, the
--   fourth value of Spring.GetTeamResources (TeamHandler.cpp, Team.cpp ResetResourceState).
-- * Spring.GetTeamInfo reports isDead third and the income multiplier seventh.
-- * math.round is the engine's (LuaMathExtra.cpp), which the spec interpreter lacks.
local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TEAM_ID = 1

local function startMission(production, incomeMultiplier)
	local team = { production = production, incomeMultiplier = incomeMultiplier, windowIncome = 0, reportedIncome = 0 }
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
		},
		Spring = {
			GetGameRulesParam = function(name)
				return name == "inMission" and 1 or nil
			end,
			AddTeamResource = function(_, _, amount)
				team.windowIncome = team.windowIncome + amount * team.incomeMultiplier
			end,
			GetTeamResources = function()
				return 0, 0, 0, team.reportedIncome
			end,
			GetTeamInfo = function()
				return TEAM_ID, 0, false, true, "", 0, team.incomeMultiplier
			end,
		},
		math = {
			round = function(x)
				return math.floor(x + 0.5)
			end,
		},
	})
	SpecEnv.include(env, "luarules/gadgets/api_missions_action_helpers.lua")
	env.gadget:Initialize()

	local parameterTypes = SpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
	env.GG.MissionAPI = { Modules = { ParameterTypes = parameterTypes } }
	local setMinimumIncome = SpecEnv.include(env, "luarules/mission_api/actions/resources/set_minimum_income.lua")[1]

	local frame = 0
	local mission = {}

	function mission.setMinimumEnergyIncome(energy)
		setMinimumIncome.actionFunction(TEAM_ID, nil, energy)
	end

	function mission.addEnergyPerSecond(energy)
		env.GG.MissionAPIActionHelper.addEnergyPerSecond(TEAM_ID, energy)
	end

	---The reported income at the end of each second that ran.
	function mission.runSeconds(seconds)
		local reported = {}
		for _ = 1, seconds * 30 do
			frame = frame + 1
			env.gadget:GameFrame(frame)
			team.windowIncome = team.windowIncome + team.production * team.incomeMultiplier / 30
			if frame % 30 == 0 then
				team.reportedIncome, team.windowIncome = team.windowIncome, 0
				reported[#reported + 1] = team.reportedIncome
			end
		end
		return reported
	end

	return mission
end

local function repeated(value, count)
	local values = {}
	for i = 1, count do
		values[i] = value
	end
	return values
end

describe("api_missions_action_helpers minimum income", function()
	it("tops up a team that earns less than its minimum, and stays at the minimum", function()
		local mission = startMission(300, 1)
		mission.setMinimumEnergyIncome(800)
		mission.runSeconds(3)
		assert.are.same(repeated(800, 8), mission.runSeconds(8))
	end)

	it("pays nothing to a team that earns its minimum by itself", function()
		local mission = startMission(900, 1)
		mission.setMinimumEnergyIncome(800)
		assert.are.same(repeated(900, 8), mission.runSeconds(8))
	end)

	it("sets the minimum before the income multiplier", function()
		local mission = startMission(300, 1.5)
		mission.setMinimumEnergyIncome(800)
		mission.runSeconds(3)
		assert.are.same(repeated(1200, 5), mission.runSeconds(5))
	end)

	it("counts the mission's income per second toward the minimum", function()
		local mission = startMission(300, 1)
		mission.addEnergyPerSecond(200)
		mission.setMinimumEnergyIncome(800)
		mission.runSeconds(3)
		assert.are.same(repeated(800, 5), mission.runSeconds(5))
	end)

	it("stops topping up once the minimum is set to 0", function()
		local mission = startMission(300, 1)
		mission.setMinimumEnergyIncome(800)
		mission.runSeconds(5)
		mission.setMinimumEnergyIncome(0)
		mission.runSeconds(3)
		assert.are.same(repeated(300, 5), mission.runSeconds(5))
	end)
end)

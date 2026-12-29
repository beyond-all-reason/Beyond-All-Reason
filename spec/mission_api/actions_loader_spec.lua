local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()

describe("mission_api.actions_loader", function()
	it("lets an action with only optional parameters leave its parameters out", function()
		local calls = {}
		local loader = MissionSpecEnv.include(env, "luarules/mission_api/actions_loader.lua")
		GG["MissionAPI"] = {
			ActionDefinitions = {
				Parameters = { { { name = "components", required = false } } },
				Functions = {
					function(components)
						calls[#calls + 1] = components or "none"
					end,
				},
			},
			Actions = loader.ProcessRawActions({
				hideAll = { type = 1 },
				hideMinimap = { type = 1, parameters = { components = "minimap" } },
			}),
		}
		local dispatcher = MissionSpecEnv.include(env, "luarules/mission_api/actions_dispatcher.lua")

		dispatcher.Invoke("hideAll")
		dispatcher.Invoke("hideMinimap")

		assert.are.same({ "none", "minimap" }, calls)
	end)
end)

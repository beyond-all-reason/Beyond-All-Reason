local MissionSpecEnv = require("mission_api.spec_helper")

local env = MissionSpecEnv.new()
local cutscenesLoader = MissionSpecEnv.include(env, "luarules/mission_api/cutscenes_loader.lua")

describe("mission_api.cutscenes_loader", function()
	before_each(function()
		GG["MissionAPI"] = { ConditionDefinitions = { Types = { CutsceneReached = 7 } } }
	end)

	after_each(function()
		GG["MissionAPI"] = nil
	end)

	local function load(cutscenes)
		local rawTriggers = {}
		cutscenesLoader.AddStepTriggers(cutscenes, rawTriggers)
		return rawTriggers
	end

	it("adds a repeating trigger for each step", function()
		assert.are.same(
			{
				__cutscene_scene_0 = {
					type = 7,
					parameters = { cutsceneID = "scene", timeElapsed = 0 },
					settings = { repeating = true },
					actions = { "first", "second" },
				},
				__cutscene_scene_45 = {
					type = 7,
					parameters = { cutsceneID = "scene", timeElapsed = 1.5 },
					settings = { repeating = true },
					actions = { "late" },
				},
			},
			load({
				scene = {
					script = {
						duration = 2,
						steps = {
							{ timeElapsed = 1.5, actions = { "late" } },
							{ timeElapsed = 0, actions = { "first", "second" } },
						},
					},
				},
			})
		)
	end)

	it("runs steps on the same frame in list order, from one trigger", function()
		local steps = {
			{ timeElapsed = 1, actions = { "b" } },
			{ timeElapsed = 1, actions = { "a", "c" } },
		}
		local rawTriggers = load({ scene = { script = { duration = 2, steps = steps } } })

		assert.are.same({ "b", "a", "c" }, rawTriggers.__cutscene_scene_30.actions)
		assert.are.same({ "b" }, steps[1].actions)
	end)

	it("adds nothing for a video or a script without steps", function()
		assert.are.same(
			{},
			load({ intro = { videoFile = "videos/intro.webm" }, scene = { script = { duration = 2 } } })
		)
	end)
end)

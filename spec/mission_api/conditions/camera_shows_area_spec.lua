local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

local cameraShowsArea = VFS.Include("luarules/mission_api/conditions/camera_shows_area.lua")
local onGameFrame = cameraShowsArea.callins.GameFrame
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.camera_shows_area", function()
	local triggerID = "t"
	local area = { x = 1000, z = 1000, radius = 200 }
	local context ---@type table
	local view ---@type { players: table, since: integer? }

	local function trigger(parameters, settings)
		return TriggerBuilder.new():WithParameters(parameters):WithSettings(settings):Build()
	end

	local function runFrames(t, fromFrame, toFrame)
		for frameNumber = fromFrame, toFrame do
			onGameFrame(t, triggerID, context, frameNumber)
		end
	end

	before_each(function()
		context = ConditionContextBuilder.new():Build()
		view = { players = {} }
		context.CameraAreaViews[triggerID] = view
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "CameraShowsArea",
			area = "Area!",
			seconds = "Quantity",
		}, summarizeSchema(cameraShowsArea))
	end)

	it("fires on the frame after the area comes into view", function()
		local t = trigger({ area = area })
		runFrames(t, 1, 10)
		view.since = 10
		runFrames(t, 11, 11)
		assert.are.equal(1, context.timesFired())
	end)

	it("does not fire while the area is out of view", function()
		runFrames(trigger({ area = area }), 1, 100)
		assert.are.equal(0, context.timesFired())
	end)

	it("waits for the area to stay in view for its seconds", function()
		local t = trigger({ area = area, seconds = 2 })
		runFrames(t, 1, 10)
		view.since = 10
		runFrames(t, 11, 69)
		assert.are.equal(0, context.timesFired())
		runFrames(t, 70, 70)
		assert.are.equal(1, context.timesFired())
	end)

	it("starts the seconds again when the area goes out of view and back", function()
		local t = trigger({ area = area, seconds = 2 })
		runFrames(t, 1, 10)
		view.since = 10
		runFrames(t, 11, 55)
		view.since = nil
		runFrames(t, 56, 60)
		view.since = 60
		runFrames(t, 61, 119)
		assert.are.equal(0, context.timesFired())
		runFrames(t, 120, 120)
		assert.are.equal(1, context.timesFired())
	end)

	it("fires once for each time the area is in view", function()
		local t = trigger({ area = area }, { repeating = true })
		runFrames(t, 1, 10)
		view.since = 10
		runFrames(t, 11, 40)
		assert.are.equal(1, context.timesFired())
		view.since = nil
		runFrames(t, 41, 45)
		view.since = 45
		runFrames(t, 46, 46)
		assert.are.equal(2, context.timesFired())
	end)

	it("counts an area already in view from when the trigger becomes active", function()
		local t = trigger({ area = area, seconds = 1 })
		local isActive = false
		context.IsTriggerValid = function()
			return isActive
		end
		view.since = 5
		runFrames(t, 6, 100)
		isActive = true
		runFrames(t, 101, 130)
		assert.are.equal(0, context.timesFired())
		runFrames(t, 131, 131)
		assert.are.equal(1, context.timesFired())
	end)

	it("fires an area already in view at once when the trigger becomes active, with no seconds", function()
		local t = trigger({ area = area })
		local isActive = false
		context.IsTriggerValid = function()
			return isActive
		end
		view.since = 5
		runFrames(t, 6, 100)
		assert.are.equal(0, context.timesFired())
		isActive = true
		runFrames(t, 101, 101)
		assert.are.equal(1, context.timesFired())
	end)

	it("counts from when the area came into view when the trigger was active first", function()
		local t = trigger({ area = area, seconds = 1 })
		runFrames(t, 1, 50)
		view.since = 50
		runFrames(t, 51, 79)
		assert.are.equal(0, context.timesFired())
		runFrames(t, 80, 80)
		assert.are.equal(1, context.timesFired())
	end)
end)

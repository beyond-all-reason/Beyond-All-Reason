local MissionApiBuilder = VFS.Include("spec/builders/mission_api_builder.lua")
local TriggerBuilder = VFS.Include("spec/builders/trigger_builder.lua")
local ConditionContextBuilder = VFS.Include("spec/builders/condition_context_builder.lua")

-- The trigger file reads GG['MissionAPI'].Modules.ParameterTypes at load time.
MissionApiBuilder.new():Install()

-- The area's view as the camera areas module keeps it for the one condition here.
local view ---@type { since: integer? }
local firedFor ---@type integer?
GG["MissionAPI"].Modules.CameraAreas = {
	IsViewPending = function()
		return view.since ~= nil and firedFor ~= view.since
	end,
	SetViewFired = function()
		firedFor = view.since
	end,
}

local cameraShowsArea = VFS.Include("luarules/mission_api/conditions/camera_shows_area.lua")
local onGameFramePost = cameraShowsArea.callins.GameFramePost
local summarizeSchema = require("mission_api.schema_spec_helper")

describe("mission_api.conditions.camera_shows_area", function()
	local area = { x = 1000, z = 1000, radius = 200 }
	local context ---@type table

	local function areaCondition(settings)
		return TriggerBuilder.new():WithParameters({ area = area }):WithSettings(settings):BuildCondition()
	end

	local function runFrames(condition, fromFrame, toFrame)
		for frameNumber = fromFrame, toFrame do
			onGameFramePost(condition, context, frameNumber)
		end
	end

	before_each(function()
		context = ConditionContextBuilder.new():Build()
		view, firedFor = {}, nil
	end)

	it("declares its type and parameters", function()
		assert.are.same({
			type = "CameraShowsArea",
			area = "Area!",
		}, summarizeSchema(cameraShowsArea))
	end)

	it("fires on the frame after the area comes into view", function()
		local condition = areaCondition()
		runFrames(condition, 1, 10)
		view.since = 10
		runFrames(condition, 11, 11)
		assert.are.equal(1, context.timesFired())
	end)

	it("does not fire while the area is out of view", function()
		runFrames(areaCondition(), 1, 100)
		assert.are.equal(0, context.timesFired())
	end)

	it("fires once for each time the area is in view", function()
		local condition = areaCondition({ repeating = true })
		runFrames(condition, 1, 10)
		view.since = 10
		runFrames(condition, 11, 40)
		assert.are.equal(1, context.timesFired())
		view.since = nil
		runFrames(condition, 41, 45)
		view.since = 45
		runFrames(condition, 46, 46)
		assert.are.equal(2, context.timesFired())
	end)

	it("fires an area already in view once the trigger becomes valid", function()
		local condition = areaCondition()
		local isValid = false
		context.IsTriggerValid = function()
			return isValid
		end
		view.since = 5
		runFrames(condition, 6, 100)
		assert.are.equal(0, context.timesFired())
		isValid = true
		runFrames(condition, 101, 101)
		assert.are.equal(1, context.timesFired())
	end)
end)

local CUTSCENE_TRIGGER_PREFIX = "__cutscene_"

--- Triggers activate in no set order, so steps that share a frame share a trigger.
local function buildRawTriggers(cutsceneID, steps, rawTriggers)
	local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
	for _, step in ipairs(steps) do
		local framesElapsed = math.ceil(step.timeElapsed * Game.gameSpeed)
		local triggerID = CUTSCENE_TRIGGER_PREFIX .. cutsceneID .. "_" .. framesElapsed
		local trigger = rawTriggers[triggerID]
		if not trigger then
			trigger = {
				type = conditionTypes.CutsceneReached,
				parameters = { cutsceneID = cutsceneID, timeElapsed = step.timeElapsed },
				settings = { repeating = true },
				actions = {},
			}
			rawTriggers[triggerID] = trigger
		end
		table.append(trigger.actions, step.actions)
	end
end

--- Each step of a script becomes a raw trigger, so its actions run as any trigger's do.
--- The cutscenes' difficulties must be resolved first, as each may have its own steps.
local function addStepTriggers(cutscenes, rawTriggers)
	for cutsceneID, cutscene in pairs(cutscenes) do
		if cutscene.script and cutscene.script.steps then
			buildRawTriggers(cutsceneID, cutscene.script.steps, rawTriggers)
		end
	end
end

return {
	AddStepTriggers = addStepTriggers,
}

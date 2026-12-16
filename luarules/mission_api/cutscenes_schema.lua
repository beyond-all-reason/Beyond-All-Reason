local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local parameters = {
	videoFile = Types.VideoFile,
	script = Types.CutsceneScript,
}

local scriptSettings = {
	duration = Types.PositiveQuantity,
	lockInput = Types.Boolean,
	showRadar = Types.Boolean,
	steps = Types.CutsceneSteps,
}

local stepSettings = {
	at = Types.Quantity,
	actions = Types.ActionIDs,
}

return {
	Settings = parameters,
	ScriptSettings = scriptSettings,
	ScriptRequired = { "duration" },
	StepSettings = stepSettings,
	StepRequired = { "at", "actions" },
}

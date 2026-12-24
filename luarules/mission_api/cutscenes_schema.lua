local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local parameters = {
	videoFile = Types.VideoFile,
	script = Types.CutsceneScript,
}

local scriptSettings = {
	duration = Types.PositiveQuantity, -- seconds until the scene ends
	lockInput = Types.Boolean, -- false: the player keeps control and the radar dots
	showRadar = Types.Boolean, -- enemy radar dots stay on
	steps = Types.CutsceneSteps,
}

local stepSettings = {
	at = Types.Quantity, -- seconds into the scene
	actions = Types.ActionIDs, -- run in list order
}

return {
	Settings = parameters,
	ScriptSettings = scriptSettings,
	ScriptRequired = { "duration" },
	StepSettings = stepSettings,
	StepRequired = { "at", "actions" },
}

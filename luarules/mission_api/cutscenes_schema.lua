local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local parameters = {
	videoFile = Types.VideoFile,
	script = Types.CutsceneScript,
}

local scriptSettings = {
	duration = Types.PositiveQuantity,
	lockInput = Types.Boolean,
	showRadar = Types.Boolean,
}

return {
	Settings = parameters,
	ScriptSettings = scriptSettings,
	ScriptRequired = { "duration" },
}

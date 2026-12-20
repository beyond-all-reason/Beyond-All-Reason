local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local parameters = {
	videoFile = Types.VideoFile,
	script = Types.CutsceneScript,
}

local scriptSettings = {
	duration = Types.PositiveQuantity, -- seconds until the scene ends
	lockInput = Types.Boolean, -- false: the player keeps control and the radar dots
	showRadar = Types.Boolean, -- enemy radar dots stay on
}

return {
	Settings = parameters,
	ScriptSettings = scriptSettings,
	ScriptRequired = { "duration" },
}

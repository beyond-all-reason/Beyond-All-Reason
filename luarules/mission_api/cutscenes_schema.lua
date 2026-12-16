local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local parameters = {
	videoFile = Types.VideoFile,
	script = Types.CutsceneScript,
}

local scriptSettings = {
	length = Types.PositiveQuantity, -- seconds until the scene ends
	showRadar = Types.Boolean, -- enemy radar dots stay on
}

return {
	Settings = parameters,
	ScriptSettings = scriptSettings,
	ScriptRequired = { "length" },
}

---
--- Editor mode test mission, for startscript_mission_api_editor_mode_quicksilver.txt.
---
--- Only the commander is on the map, and no message shows, until /luarules editormode off. The constructor
--- then spawns with a message, a second message follows 5 s later, and another for the first unit built.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	missionStarted = {
		type = conditionTypes.MissionStarted,
		actions = { 'messageStarted', 'addCountdown' },
	},

	fiveSecondsIn = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'fiveSeconds' },
		actions = { 'messageFiveSeconds' },
	},

	firstBuilt = {
		type = conditionTypes.TotalUnitsBuilt,
		parameters = { teamName = 'player' },
		actions = { 'messageFirstBuilt' },
	},
}

local actions = {
	messageStarted = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Editor mode test: the mission has started, and the constructor has just spawned." },
	},

	addCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'fiveSeconds', seconds = 5, displayed = false },
	},

	messageFiveSeconds = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Editor mode test: five seconds since the mission started." },
	},

	messageFirstBuilt = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Editor mode test: the first unit you built. The constructor did not count." },
	},
}

local unitLoadout = {
	{ unitDefName = 'armck', position = { x = 1780, z = 1850 }, orientation = 'e', teamName = 'player' },
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

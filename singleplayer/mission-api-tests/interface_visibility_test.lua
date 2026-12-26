--- Test mission for HideUI, HideUIComponents, ShowUIComponents and ShowUI.
---
--- Hiding is visual only: the units stay selectable and take orders the whole time, clicks where a
--- hidden panel was reach the map, and hotkeys keep working. The menu buttons never hide.
--- HideUI leaves the mission's own panels (intel, objectives) on screen; a mission hides them by name.
--- ShowUI brings back everything, also what HideUIComponents hid before a HideUI.
---
--- What happens, each step announced by a message:
---    3 s   the minimap and the build menu hide (an element ID hides its whole panel)
---    9 s   the build menu returns, the minimap stays hidden
---   15 s   everything hides but the messages and the menu buttons
---   23 s   the minimap returns
---   29 s   the top bar and the order menu return
---   35 s   the messages hide
---   41 s   everything returns
---

local conditionTypes = GG["MissionAPI"].ConditionDefinitions.Types
local actionTypes = GG["MissionAPI"].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			"introCountdown",
			"hideSomeCountdown",
			"showBuildMenuCountdown",
			"hideAllCountdown",
			"showMinimapCountdown",
			"showMoreCountdown",
			"hideIntelCountdown",
			"showAllCountdown",
		},
	},
	intro = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "intro" },
		actions = { "messageIntro" },
	},
	hideSome = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "hideSome" },
		actions = { "hideSome", "messageHideSome" },
	},
	showBuildMenu = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showBuildMenu" },
		actions = { "showBuildMenu", "messageShowBuildMenu" },
	},
	hideAll = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "hideAll" },
		actions = { "hideAll", "messageHideAll" },
	},
	showMinimap = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showMinimap" },
		actions = { "showMinimap", "messageShowMinimap" },
	},
	showMore = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showMore" },
		actions = { "showMore", "messageShowMore" },
	},
	hideIntel = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "hideIntel" },
		actions = { "messageHideIntel", "hideIntel" },
	},
	showAll = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = "showAll" },
		actions = { "showAll", "messageShowAll" },
	},
}

local actions = {
	introCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "intro", seconds = 1, displayed = false },
	},
	hideSomeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "hideSome", seconds = 3, displayed = false },
	},
	showBuildMenuCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showBuildMenu", seconds = 9, displayed = false },
	},
	hideAllCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "hideAll", seconds = 15, displayed = false },
	},
	showMinimapCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showMinimap", seconds = 23, displayed = false },
	},
	showMoreCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showMore", seconds = 29, displayed = false },
	},
	hideIntelCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "hideIntel", seconds = 35, displayed = false },
	},
	showAllCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = "showAll", seconds = 41, displayed = false },
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Interface visibility test: panels hide and return until 41 s. Keep selecting and ordering the units throughout.",
		},
	},

	hideSome = {
		type = actionTypes.HideUIComponents,
		parameters = { elementIDs = { "minimap", "buildmenu.unit.armmex" } },
	},
	messageHideSome = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Hidden: the minimap and the build menu. Click where they were: the click reaches the map.",
		},
	},

	showBuildMenu = {
		type = actionTypes.ShowUIComponents,
		parameters = { elementIDs = { "buildmenu" } },
	},
	messageShowBuildMenu = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "The build menu is back, the minimap is still hidden." },
	},

	hideAll = {
		type = actionTypes.HideUI,
	},
	messageHideAll = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Everything is hidden but these messages and the menu buttons. Units still select and take orders.",
		},
	},

	showMinimap = {
		type = actionTypes.ShowUIComponents,
		parameters = { elementIDs = { "minimap" } },
	},
	messageShowMinimap = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "The minimap is back, alone." },
	},

	showMore = {
		type = actionTypes.ShowUIComponents,
		parameters = { elementIDs = { "topbar", "ordermenu" } },
	},
	messageShowMore = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "The top bar and the order menu are back as well." },
	},

	messageHideIntel = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "These messages hide now, until everything returns at 41 s." },
	},
	hideIntel = {
		type = actionTypes.HideUIComponents,
		parameters = { elementIDs = { "intel" } },
	},

	showAll = {
		type = actionTypes.ShowUI,
	},
	messageShowAll = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Everything is back as you had it." },
	},
}

return {
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = {
		{ unitDefName = "armcom", position = { x = 1800, z = 1800 }, orientation = "s", teamName = "player" },
		{ unitDefName = "armpw", position = { x = 1900, z = 1800 }, orientation = "s", teamName = "player" },
		{ unitDefName = "armpw", position = { x = 1950, z = 1800 }, orientation = "s", teamName = "player" },
		{ unitDefName = "armpw", position = { x = 2000, z = 1800 }, orientation = "s", teamName = "player" },
	},
}

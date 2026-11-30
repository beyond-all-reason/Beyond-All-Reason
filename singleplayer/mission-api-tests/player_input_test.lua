---
--- Test mission for the triggers a player's own interface input fires: a click on an
--- interface element (PlayerClickedElement) and the use of a hotkey (PlayerUsedHotkey).
---
--- A hotkey is named by the action it is bound to, never by its key, so the keys below
--- are whatever the tester's keybind preset has for that action. Every trigger repeats.
---
--- A click shows only with an interface that says its clicks, and a grid key at the lab only with
--- a build menu that says the build it queued (luaui/barwidgets.lua, "Interface events").
---
--- What the tester does, and the message it shows:
---    select the constructor, click the metal extractor in the build menu: "clicked"
---    select the constructor, pick the metal extractor with its key: "hotkey: build metal extractor"
---    select the bots, press the attack key: "hotkey: attack"
---    select the bots, press the stop key: "hotkey: stop"
---    select the lab, queue a Pawn with its key: "hotkey: build Pawn"
---    select the bots, make them control group 1 with its keys: "hotkey: group set 1"
---
--- What shows no message:
---    the attack key with nothing selected
---    picking the metal extractor with its key shows no "clicked", and clicking it no "hotkey"
---    typing the same keys into the chat line
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	spawnActors = {
		type = conditionTypes.TimeElapsed,
		parameters = {
			seconds = 1,
		},
		actions = { 'spawnActors', 'introMessage' },
	},

	mexClicked = {
		type = conditionTypes.PlayerClickedElement,
		settings = {
			repeating = true,
		},
		parameters = {
			elementID = 'buildmenu.unit.armmex',
		},
		actions = { 'mexClickedMessage' },
	},

	mexHotkey = {
		type = conditionTypes.PlayerUsedHotkey,
		settings = {
			repeating = true,
		},
		parameters = {
			hotkeyAction = 'buildunit_armmex',
		},
		actions = { 'mexHotkeyMessage' },
	},

	attackHotkey = {
		type = conditionTypes.PlayerUsedHotkey,
		settings = {
			repeating = true,
		},
		parameters = {
			hotkeyAction = 'attack',
		},
		actions = { 'attackHotkeyMessage' },
	},

	stopHotkey = {
		type = conditionTypes.PlayerUsedHotkey,
		settings = {
			repeating = true,
		},
		parameters = {
			hotkeyAction = 'stop',
		},
		actions = { 'stopHotkeyMessage' },
	},

	pawnHotkey = {
		type = conditionTypes.PlayerUsedHotkey,
		settings = {
			repeating = true,
		},
		parameters = {
			hotkeyAction = 'buildunit_armpw',
		},
		actions = { 'pawnHotkeyMessage' },
	},

	groupHotkey = {
		type = conditionTypes.PlayerUsedHotkey,
		settings = {
			repeating = true,
		},
		parameters = {
			hotkeyAction = 'group set 1',
		},
		actions = { 'groupHotkeyMessage' },
	},
}

local actions = {

	spawnActors = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, teamName = 'player', unitName = 'bots', quantity = 2 },
				{ unitDefName = 'armck', position = { x = 1700, z = 2000 }, teamName = 'player', unitName = 'cons' },
				{ unitDefName = 'armlab', position = { x = 2100, z = 2000 }, orientation = 's', teamName = 'player', unitName = 'lab' },
			},
		},
	},

	introMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Click the metal extractor in the build menu, and use the hotkeys for attack, stop, build and group 1.",
		},
	},

	mexClickedMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "clicked",
		},
	},

	mexHotkeyMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "hotkey: build metal extractor",
		},
	},

	attackHotkeyMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "hotkey: attack",
		},
	},

	stopHotkeyMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "hotkey: stop",
		},
	},

	pawnHotkeyMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "hotkey: build Pawn",
		},
	},

	groupHotkeyMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "hotkey: group set 1",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'addMarkersCountdown', 'drawLinesCountdown', 'removeMarkerCountdown', 'removeLineCountdown',
			'removeAllCountdown',
		},
	},

	addMarkers = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'addMarkers',
		},
		actions = { 'addMarkerToRemove', 'addMarkerToKeep', 'messageAddMarkers' },
	},

	drawLines = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'drawLines',
		},
		actions = { 'drawLines', 'drawTriangle', 'messageDrawLines' },
	},

	removeMarker = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeMarker',
		},
		actions = { 'removeMarker', 'messageRemoveMarker' },
	},

	removeLine = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeLine',
		},
		actions = { 'removeBox', 'messageRemoveLine' },
	},

	removeAll = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeAll',
		},
		actions = { 'removeAll', 'removeAllLines', 'messageRemoveAll' },
	},
}

local actions = {
	addMarkersCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'addMarkers', seconds = 3, displayed = false },
	},

	drawLinesCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'drawLines', seconds = 6, displayed = false },
	},

	removeMarkerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeMarker', seconds = 12, displayed = false },
	},

	removeLineCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeLine', seconds = 15, displayed = false },
	},

	removeAllCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeAll', seconds = 18, displayed = false },
	},

	addMarkerToRemove = {
		type = actionTypes.AddMapMarker,
		parameters = {
			markerName = 'markerToRemove',
			position = { x = 1900, z = 2200 },
			markerType = 'mapmark',
			label = 'This marker will be erased soon.',
		},
	},

	addMarkerToKeep = {
		type = actionTypes.AddMapMarker,
		parameters = {
			markerName = 'markerToKeep',
			position = { x = 1500, z = 2200 },
		},
	},

	messageAddMarkers = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'Two markers: a labelled one to remove by name, a bare one to leave until the end.',
		},
	},

	drawLines = {
		type = actionTypes.DrawLines,
		parameters = {
			lineName = 'box',
			positions = {
				{ x = 1600, z = 2100 },
				{ x = 1600, z = 2300 },
				{ x = 1800, z = 2300 },
				{ x = 1800, z = 2100 },
				{ x = 1600, z = 2100 },
			},
		},
	},

	drawTriangle = {
		type = actionTypes.DrawLines,
		parameters = {
			lineName = 'triangle',
			positions = {
				{ x = 2300, z = 2100 },
				{ x = 2500, z = 2100 },
				{ x = 2400, z = 2300 },
				{ x = 2300, z = 2100 },
			},
		},
	},

	messageDrawLines = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's draw a box and a triangle.",
		},
	},

	removeMarker = {
		type = actionTypes.RemoveMapMarker,
		parameters = {
			markerName = 'markerToRemove',
		},
	},

	messageRemoveMarker = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's remove one marker by name.",
		},
	},

	messageRemoveLine = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's remove the box by name, leaving the triangle.",
		},
	},

	removeBox = {
		type = actionTypes.RemoveLine,
		parameters = {
			lineName = 'box',
		},
	},

	removeAll = {
		type = actionTypes.RemoveAllMapMarkers,
	},

	removeAllLines = {
		type = actionTypes.RemoveAllLines,
	},

	messageRemoveAll = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Let's remove every marker and line, including the triangle.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

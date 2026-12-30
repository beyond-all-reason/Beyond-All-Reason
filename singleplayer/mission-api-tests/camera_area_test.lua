--- Test mission for CameraShowsArea. Every trigger repeats: look away and back for its message again.
--- The box trigger waits 5 s, so a box already on screen with the camera still shows its message then.
--- Pan onto it: the message shows once the camera stops moving.
--- The outer area is added at 15 s. A corner off screen, or a corner's ground above the top edge, shows nothing.

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local BOX = { x1 = 1500, z1 = 1500, x2 = 2700, z2 = 2500 }
local SQUARE = { x1 = 600, z1 = 600, x2 = 900, z2 = 900 }

local triggers = {

	intro = {
		type = conditionTypes.MissionStarted,
		actions = { 'drawBox', 'drawSquare', 'introMessage', 'addBoxCountdown', 'addOuterAreaCountdown' },
	},

	boxCountdownFinished = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'box',
		},
		actions = { 'boxCountdownFinishedMessage' },
	},

	boxInView = {
		type = conditionTypes.CameraShowsArea,
		settings = {
			repeating = true,
			prerequisites = { 'boxCountdownFinished' },
		},
		parameters = {
			area = BOX,
		},
		actions = { 'boxInViewMessage' },
	},

	squareInView = {
		type = conditionTypes.CameraShowsArea,
		settings = {
			repeating = true,
		},
		parameters = {
			area = SQUARE,
		},
		actions = { 'squareInViewMessage' },
	},

	addOuterArea = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'addOuterArea',
		},
		actions = { 'addOuterArea', 'addOuterAreaMessage' },
	},

	outerAreaInView = {
		type = conditionTypes.CameraShowsArea,
		settings = {
			repeating = true,
		},
		parameters = {
			area = 'outer',
		},
		actions = { 'outerAreaInViewMessage' },
	},
}

local actions = {

	addBoxCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'box',
			seconds = 5,
			displayed = false,
		},
	},

	addOuterAreaCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'addOuterArea',
			seconds = 15,
			displayed = false,
		},
	},

	drawBox = {
		type = actionTypes.DrawLines,
		parameters = {
			lineName = 'box',
			positions = {
				{ x = BOX.x1, z = BOX.z1 },
				{ x = BOX.x2, z = BOX.z1 },
				{ x = BOX.x2, z = BOX.z2 },
				{ x = BOX.x1, z = BOX.z2 },
				{ x = BOX.x1, z = BOX.z1 },
			},
		},
	},

	drawSquare = {
		type = actionTypes.DrawLines,
		parameters = {
			lineName = 'square',
			positions = {
				{ x = SQUARE.x1, z = SQUARE.z1 },
				{ x = SQUARE.x2, z = SQUARE.z1 },
				{ x = SQUARE.x2, z = SQUARE.z2 },
				{ x = SQUARE.x1, z = SQUARE.z2 },
				{ x = SQUARE.x1, z = SQUARE.z1 },
			},
		},
	},

	addOuterArea = {
		type = actionTypes.AddArea,
		parameters = {
			areaName = 'outer',
			area = { x1 = 1300, z1 = 1300, x2 = 2900, z2 = 2700 },
		},
	},

	introMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Show the whole box (from 5 s on), or the whole small square, and hold the camera still.",
		},
	},

	boxCountdownFinishedMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "5 s: the box trigger can activate now.",
		},
	},

	boxInViewMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "box: in view",
		},
	},

	squareInViewMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "square: in view",
		},
	},

	addOuterAreaMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "15 s: an area 200 wider than the box on each side is added; show all of it.",
		},
	},

	outerAreaInViewMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "outer area: in view",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

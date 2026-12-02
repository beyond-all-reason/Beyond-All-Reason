--- Test mission for CameraShowsArea. Every trigger repeats: look away and back for its message again.
--- The box opens at 5 s and wants 2 s in view, so a box already on screen then shows its message at 7 s.
--- The outer area is added at 15 s. A corner off screen, or a corner's ground above the top edge, shows nothing.

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local BOX = { x1 = 1500, z1 = 1500, x2 = 2700, z2 = 2500 }
local SQUARE = { x1 = 600, z1 = 600, x2 = 900, z2 = 900 }

local triggers = {

	intro = {
		type = conditionTypes.TimeElapsed,
		parameters = {
			seconds = 1,
		},
		actions = { 'drawBox', 'drawSquare', 'introMessage' },
	},

	boxOpens = {
		type = conditionTypes.TimeElapsed,
		parameters = {
			seconds = 5,
		},
		actions = { 'boxOpensMessage' },
	},

	boxInView = {
		type = conditionTypes.CameraShowsArea,
		settings = {
			repeating = true,
			prerequisites = { 'boxOpens' },
		},
		parameters = {
			area = BOX,
			seconds = 2,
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
		type = conditionTypes.TimeElapsed,
		parameters = {
			seconds = 15,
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
			messageKey = "Show the whole box for 2 s (from 5 s on), or the whole small square.",
		},
	},

	boxOpensMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "5 s: the box trigger is open now.",
		},
	},

	boxInViewMessage = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "box: in view for 2 s",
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

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'spawnTanksCountdown',
			'teleportTanksWithoutSetDirectionCountdown',
			'teleportTanksWithSetDirection1Countdown',
			'teleportTanksWithSetDirection2Countdown',
			'teleportTanksWithoutSetDirection2Countdown',
			'teleportTanksWithSetAngle1Countdown',
			'teleportTanksWithSetAngle2Countdown',
			'teleportTanksWithSetAngle3Countdown',
			'teleportTanksWithSetAngle4Countdown',
			'teleportTanksWithSetAngle5Countdown',
			'teleportTanksWithSetAngle6Countdown',
			'teleportTanksWithSetAngle7Countdown',
			'teleportTanksWithSetAngle8Countdown',
		},
	},

    spawnTanks = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnTanks',
		},
		actions = { 'spawnTanks' },
	},

    teleportTanksWithoutSetDirection = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithoutSetDirection',
		},
		actions = { 'teleportTanksWithoutSetDirection1' },
	},

    teleportTanksWithSetDirection1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetDirection1',
		},
		actions = { 'teleportTanksWithSetDirection1' },
	},

    teleportTanksWithSetDirection2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetDirection2',
		},
		actions = { 'teleportTanksWithSetDirection2' },
	},

    teleportTanksWithoutSetDirection2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithoutSetDirection2',
		},
		actions = { 'teleportTanksWithoutSetDirection1' },
	},

	teleportTanksWithSetAngle1 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle1',
		},
		actions = { 'teleportTanksWithSetAngle1' },
	},

	teleportTanksWithSetAngle2 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle2',
		},
		actions = { 'teleportTanksWithSetAngle2' },
	},

	teleportTanksWithSetAngle3 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle3',
		},
		actions = { 'teleportTanksWithSetAngle3' },
	},

	teleportTanksWithSetAngle4 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle4',
		},
		actions = { 'teleportTanksWithSetAngle4' },
	},

	teleportTanksWithSetAngle5 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle5',
		},
		actions = { 'teleportTanksWithSetAngle5' },
	},

	teleportTanksWithSetAngle6 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle6',
		},
		actions = { 'teleportTanksWithSetAngle6' },
	},

	teleportTanksWithSetAngle7 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle7',
		},
		actions = { 'teleportTanksWithSetAngle7' },
	},

	teleportTanksWithSetAngle8 = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'teleportTanksWithSetAngle8',
		},
		actions = { 'teleportTanksWithSetAngle8' },
	},
}

local actions = {

	spawnTanksCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnTanks', seconds = 3, displayed = false },
	},

	teleportTanksWithoutSetDirectionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithoutSetDirection', seconds = 5, displayed = false },
	},

	teleportTanksWithSetDirection1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetDirection1', seconds = 10, displayed = false },
	},

	teleportTanksWithSetDirection2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetDirection2', seconds = 15, displayed = false },
	},

	teleportTanksWithoutSetDirection2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithoutSetDirection2', seconds = 20, displayed = false },
	},

	teleportTanksWithSetAngle1Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle1', seconds = 25, displayed = false },
	},

	teleportTanksWithSetAngle2Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle2', seconds = 27, displayed = false },
	},

	teleportTanksWithSetAngle3Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle3', seconds = 29, displayed = false },
	},

	teleportTanksWithSetAngle4Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle4', seconds = 31, displayed = false },
	},

	teleportTanksWithSetAngle5Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle5', seconds = 33, displayed = false },
	},

	teleportTanksWithSetAngle6Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle6', seconds = 35, displayed = false },
	},

	teleportTanksWithSetAngle7Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle7', seconds = 37, displayed = false },
	},

	teleportTanksWithSetAngle8Countdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'teleportTanksWithSetAngle8', seconds = 39, displayed = false },
	},

    spawnTanks = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{
					unitDefName = 'armstump',
					position = { x = 2300, z = 1900 },
					teamName = 'player',
					unitName = 'tanks',
					quantity = 1
				},
			},
		},
	},

    teleportTanksWithoutSetDirection1 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
            position = {
				x = 2500,
				z = 2000,
			},
		},
    },

    teleportTanksWithSetDirection1 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 2500,
				z = 2000,
			},
			direction = {
				x = 3000,
				z = 3000,
			},
		},
    },

    teleportTanksWithSetDirection2 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 2500,
				z = 2000,
			},
			direction = {
				x = 1000,
				z = 1000,
			},
		},
    },

	teleportTanksWithSetAngle1 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 0,
			},
		},
    },

	teleportTanksWithSetAngle2 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 90,
			},
		},
    },

	teleportTanksWithSetAngle3 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 180,
			},
		},
    },

	teleportTanksWithSetAngle4 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 270,
			},
		},
    },

	teleportTanksWithSetAngle5 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 360,
			},
		},
    },

	teleportTanksWithSetAngle6 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = 450,
			},
		},
    },

	teleportTanksWithSetAngle7 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
			},
			direction = {
				angle = -90,
			},
		},
    },

	teleportTanksWithSetAngle8 = {
        type = actionTypes.MoveUnits,
		parameters = {
            unitName = "tanks",
			position = {
				x = 3000,
				z = 3000,
				y = 3000,
			},
			direction = {
				angle = -90,
			},
		},
    },
}

return {
	Triggers = triggers,
	Actions = actions,
}

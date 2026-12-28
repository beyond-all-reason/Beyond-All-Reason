-- Difficulty-dependent parameters: every difficulties table resolves to the value for
-- GG['MissionAPI'].Difficulty, else the nearest specified difficulty below it, else the lowest
-- specified one. While no difficulty source is wired up, the default is the lowest difficulty
-- (Story): Story entries win where authored, everything else resolves to its lowest specified
-- value, and the Medium/Hard-gated trigger never fires.

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local stages = {
	main = { objectives = { 'surviveWaves' } },
}

local objectives = {
	surviveWaves = {
		textKey = 'survive',
		-- No condition type: the surviveTick trigger steps it, and count sets how many steps complete it.
		count = {
			difficulties = { Easy = 2, Medium = 3, Hard = 4 },
		},
	},
}

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'surviveTickCountdown', 'announceDifficultyCountdown', 'spawnWaveCountdown', 'hardOnlyCountdown',
			'clearWaveCountdown',
		},
	},

	surviveTick = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'surviveTick',
		},
		actions = { 'surviveTick' },
	},

	announceDifficulty = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'announceDifficulty',
		},
		actions = { 'announceDifficulty' },
	},

	spawnWave = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnWave',
		},
		actions = { 'spawnWave', 'announceWave' },
	},

	hardOnly = {
		type = conditionTypes.CountdownFinished,
		settings = {
			difficulties = { 'Medium', 'Hard' },
		},
		parameters = {
			countdownID = 'hardOnly',
		},
		actions = { 'announceHardOnly' },
	},

	clearWave = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'clearWave',
		},
		actions = { 'clearWave' },
	},
}

local actions = {
	surviveTickCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'surviveTick',
			seconds = {
				difficulties = { Easy = 30, Hard = 20 },
			},
			displayed = false,
		},
	},

	announceDifficultyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'announceDifficulty', seconds = 1, displayed = false },
	},

	spawnWaveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'spawnWave',
			seconds = {
				difficulties = { Easy = 15, Hard = 8 },
			},
			displayed = false,
		},
	},

	hardOnlyCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'hardOnly', seconds = 5, displayed = false },
	},

	clearWaveCountdown = {
		type = actionTypes.AddCountdown,
		parameters = {
			countdownID = 'clearWave',
			seconds = {
				difficulties = { Easy = 25, Hard = 14 },
			},
			displayed = false,
		},
	},

	surviveTick = {
		type = actionTypes.UpdateObjective,
		parameters = {
			objectiveID = 'surviveWaves',
		},
	},

	announceDifficulty = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = {
				difficulties = {
					Story = 'Resolved the Story message.',
					Easy = 'Resolved the Easy message.',
					Medium = 'Resolved the Medium message.',
					Hard = 'Resolved the Hard message.',
				},
			},
		},
	},

	spawnWave = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				difficulties = {
					Easy = {
						{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, orientation = 's', teamName = 'player', unitName = 'wave', quantity = 2, spacing = 32 },
					},
					Hard = {
						{ unitDefName = 'armpw', position = { x = 1800, z = 1600 }, orientation = 's', teamName = 'player', unitName = 'wave', quantity = 8, spacing = 32 },
					},
				},
			},
		},
	},

	announceWave = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = {
				difficulties = {
					Easy = 'Wave spawned: 2 Pawns (Easy).',
					Hard = 'Wave spawned: 8 Pawns (Hard).',
				},
			},
		},
	},

	announceHardOnly = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'This trigger is gated to Medium and Hard.',
		},
	},

	clearWave = {
		type = actionTypes.DestroyUnits,
		parameters = {
			unitName = 'wave',
		},
	},
}

return {
	InitialStage = 'main',
	Stages = stages,
	Objectives = objectives,
	Triggers = triggers,
	Actions = actions,
}

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local unitLoadout = {
	{ unitDefName = 'armpw', unitName = 'scout', position = { x = 1700, z = 2200 }, teamName = 'player' },
	{ unitDefName = 'armwar', unitName = 'brawler', position = { x = 1800, z = 2200 }, teamName = 'player' },
}

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'markScoutCountdown',
			'markTwiceCountdown',
			'markTeamCountdown',
			'removeOneTypeCountdown',
			'removeAllCountdown',
			'killBrawlerCountdown',
		},
	},

	markScout = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'markScout',
		},
		actions = { 'markScout', 'messageMarkScout' },
	},

	markTwice = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'markTwice',
		},
		actions = { 'markScoutAgain', 'messageMarkTwice' },
	},

	markTeam = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'markTeam',
		},
		actions = { 'markTeam', 'messageMarkTeam' },
	},

	removeOneType = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeOneType',
		},
		actions = { 'removeObjectiveMarkers', 'messageRemoveOneType' },
	},

	removeAll = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'removeAll',
		},
		actions = { 'removeEveryMarker', 'messageRemoveAll' },
	},

	killBrawler = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'killBrawler',
		},
		actions = { 'markBrawler', 'killBrawler', 'messageKillBrawler' },
	},
}

local actions = {
	markScoutCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'markScout', seconds = 2, displayed = false },
	},

	markTwiceCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'markTwice', seconds = 5, displayed = false },
	},

	markTeamCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'markTeam', seconds = 8, displayed = false },
	},

	removeOneTypeCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeOneType', seconds = 11, displayed = false },
	},

	removeAllCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'removeAll', seconds = 14, displayed = false },
	},

	killBrawlerCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'killBrawler', seconds = 17, displayed = false },
	},

	markScout = {
		type = actionTypes.AddUnitMarker,
		parameters = {
			unitName = 'scout',
			markerType = 'objective',
		},
	},

	messageMarkScout = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'One line above the scout.',
		},
	},

	markScoutAgain = {
		type = actionTypes.AddUnitMarker,
		parameters = {
			unitName = 'scout',
			markerType = 'alert',
		},
	},

	messageMarkTwice = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The scout now carries two markers, drawn as two lines stacked above it.',
		},
	},

	markTeam = {
		type = actionTypes.AddUnitMarker,
		parameters = {
			teamName = 'player',
			unitDefName = 'armwar',
			markerType = 'objective',
		},
	},

	messageMarkTeam = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The brawler is marked by team and definition; the scout is not.',
		},
	},

	removeObjectiveMarkers = {
		type = actionTypes.RemoveUnitMarker,
		parameters = {
			unitName = 'scout',
			markerType = 'objective',
		},
	},

	messageRemoveOneType = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The scout's objective marker is gone and its alert marker stays.",
		},
	},

	removeEveryMarker = {
		type = actionTypes.RemoveUnitMarker,
		parameters = {
			unitName = 'scout',
		},
	},

	messageRemoveAll = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The scout carries nothing now.',
		},
	},

	markBrawler = {
		type = actionTypes.AddUnitMarker,
		parameters = {
			unitName = 'brawler',
			markerType = 'alert',
		},
	},

	killBrawler = {
		type = actionTypes.DestroyUnits,
		parameters = {
			unitName = 'brawler',
		},
	},

	messageKillBrawler = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = 'The brawler dies, which takes its markers with it.',
		},
	},
}

return {
	UnitLoadout = unitLoadout,
	Triggers = triggers,
	Actions = actions,
}

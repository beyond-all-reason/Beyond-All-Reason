local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = {
			'soundPositionCountdown',
			'soundsQueuedCountdown',
			'stopFirstQueuedVoiceCountdown',
			'soundNotificationCountdown',
			'playMusicCountdown',
		},
	},

	spawnEye = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnEye' },
	},

	soundPosition = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'soundPosition',
		},
		actions = { 'playSoundPosition', 'messageSoundPosition' },
	},

	soundsQueued = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'soundsQueued',
		},
		actions = { 'playVoiceQueued1', 'playVoiceQueued2', 'messageSoundsQueued' },
	},

	stopFirstQueuedVoice = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'stopFirstQueuedVoice',
		},
		actions = { 'stopVoiceQueued1' },
	},

	soundNotification = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'soundNotification',
		},
		actions = { 'playSoundNotification', 'messageSoundNotification' },
	},

	playMusic = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'playMusic',
		},
		actions = { 'playMusic', 'messageMusicNotification' },
	},
}

local actions = {

	soundPositionCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'soundPosition', seconds = 1, displayed = false },
	},

	soundsQueuedCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'soundsQueued', seconds = 3, displayed = false },
	},

	stopFirstQueuedVoiceCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'stopFirstQueuedVoice', seconds = 3.5, displayed = false },
	},

	soundNotificationCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'soundNotification', seconds = 3, displayed = false },
	},

	playMusicCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'playMusic', seconds = 5, displayed = false },
	},

	spawnEye = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armeyes', position = { x = 1800, z = 1600 }, teamName = 'player' },
			},
		},
	},

	playSoundPosition = {
		type = actionTypes.PlaySound,
		parameters = {
			soundFile = 'sounds/weapons-mult/mgun12.wav',
			volume = 3.5,
			position = { x = 1800, z = 1600 },
		},
	},

	messageSoundPosition = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Play sound at (1800, 1600)",
		},
	},

	playVoiceQueued1 = {
		type = actionTypes.PlaySound,
		parameters = {
			soundFile = 'sounds/voice/en/cephis/UnitReady/BehemothIsReady2.wav',
			enqueue = true,
		},
	},

	playVoiceQueued2 = {
		type = actionTypes.PlaySound,
		parameters = {
			soundFile = 'sounds/voice/en/winter/EnemyCommanderDied.wav',
			enqueue = true,
		},
	},

	stopVoiceQueued1 = {
		type = actionTypes.StopPlayback,
		parameters = {
			soundFile = 'sounds/voice/en/cephis/UnitReady/BehemothIsReady2.wav',
		},
	},

	playMusic = {
		type = actionTypes.PlayMusic,
		parameters = {
			soundfile = 'music/original/events/aprilfools/menu/Ryan Krause - Friend or Foe ( Bassfahrer Metal Cover).ogg',
		},
	},


	messageSoundsQueued = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Two voice sounds in succession, the first cut short",
		},
	},

	playSoundNotification = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armsilo', position = { x = 1900, z = 1800 }, teamName = 'enemy' },
			},
		},
	},

	messageSoundNotification = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Nuke spotted, after the other two voices.",
		},
	},

	messageMusicNotification = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "Playing Trigger Music Track.",
		},
	},
}

return {
	Triggers = triggers,
	Actions = actions,
}

--- An Atlas hovers at x 1800, z 1600 with a Pawn aboard from the start. At 3 s a second one appears at x 1200 with
--- a Pawn aboard, flies east and sets it down at x 1800, z 1900, and the Pawn walks on to z 2400.

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

local BOARDS = 'test.passengerIsAboard'
local LANDS = 'test.passengerIsSetDown'
local DROP = { x = 1800, z = 1900 }

local variables = {
	[BOARDS] = "",
	[LANDS] = "",
}

local triggers = {

	start = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnCountdown', 'timeoutCountdown' },
	},

	spawnDropship = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'spawn' },
		actions = { 'spawnDropship' },
	},

	aboard = {
		type = conditionTypes.TransportLoaded,
		parameters = { transportName = 'dropship', passengerName = 'guard' },
		actions = { 'passBoards', 'messageAboard' },
	},

	setDown = {
		type = conditionTypes.TransportUnloaded,
		parameters = { transportName = 'dropship', passengerName = 'guard' },
		actions = { 'walkCountdown', 'messageSetDown' },
	},

	walkOn = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'walk' },
		actions = { 'walkOn' },
	},

	-- Walking on from the drop shows that the passenger is whole and takes orders.
	walked = {
		type = conditionTypes.UnitEnteredLocation,
		parameters = {
			includeUnit = { unitName = 'guard' },
			area = { x = DROP.x, z = DROP.z + 500, radius = 120 },
		},
		actions = { 'stopTimeout', 'passLands' },
	},

	timeout = {
		type = conditionTypes.CountdownFinished,
		parameters = { countdownID = 'timeout' },
		actions = { 'failLands' },
	},
}

local actions = {

	spawnCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawn', seconds = 3, displayed = false },
	},

	timeoutCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'timeout', seconds = 60, displayed = false },
	},

	spawnDropship = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{
					unitDefName = 'armatlas',
					unitName = 'dropship',
					position = { x = 1200, z = 1600 },
					teamName = 'player',
					passengers = { { unitDefName = 'armpw', unitName = 'guard' } },
					orders = {
						{ CMD.UNLOAD_UNITS, { DROP.x, 0, DROP.z, 100 } },
						-- Out of the way: an idle transport lands on what it set down.
						{ CMD.MOVE, { 1200, 0, 1600 }, { 'shift' } },
					},
				},
			},
		},
	},

	passBoards = {
		type = actionTypes.WriteVariable,
		parameters = { key = BOARDS, value = "pass" },
	},

	messageAboard = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Passengers test: the dropship has its passenger aboard." },
	},

	messageSetDown = {
		type = actionTypes.SendMessage,
		parameters = { messageKey = "Passengers test: the passenger is on the ground." },
	},

	-- Orders right after an unload do not take.
	walkCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'walk', seconds = 4, displayed = false },
	},

	walkOn = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'guard',
			orders = { { CMD.MOVE, { DROP.x, 0, DROP.z + 500 } } },
		},
	},

	stopTimeout = {
		type = actionTypes.DisableTrigger,
		parameters = { triggerID = 'timeout' },
	},

	passLands = {
		type = actionTypes.WriteVariable,
		parameters = { key = LANDS, value = "pass" },
	},

	failLands = {
		type = actionTypes.WriteVariable,
		parameters = { key = LANDS, value = "fail: the passenger did not walk on from the drop in 60 s" },
	},
}

local unitLoadout = {
	{
		unitDefName = 'armatlas',
		unitName = 'waiting',
		position = { x = 1800, z = 1600 },
		teamName = 'player',
		passengers = { { unitDefName = 'armpw' } },
	},
}

return {
	Variables = variables,
	Triggers = triggers,
	Actions = actions,
	UnitLoadout = unitLoadout,
}

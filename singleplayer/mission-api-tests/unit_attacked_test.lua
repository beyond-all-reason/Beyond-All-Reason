local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes = GG['MissionAPI'].ActionDefinitions.Types

-- An enemy attacks a named tank, which fires the trigger on the first hit and again on each hit
-- while repeating. An allied pawn self-destructs beside the tank first: the blast is a real weapon
-- with no attacker and no projectile, so nobody to blame, and must not fire the trigger. The enemy
-- spawns out of engagement range so that it cannot open fire before the self-destruct.

local triggers = {

	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'spawnSceneCountdown', 'allySelfDestructsCountdown', 'enemyAttacksCountdown' },
	},

	spawnScene = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'spawnScene',
		},
		actions = { 'spawnTarget', 'spawnAlly', 'spawnEnemy' },
	},

	-- Split off the spawn, since an order does not take on the frame its target unit is spawned.
	allySelfDestructs = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'allySelfDestructs',
		},
		actions = { 'selfDestructAlly' },
	},

	enemyAttacks = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'enemyAttacks',
		},
		actions = { 'orderEnemyAttack' },
	},

	-- Never fires before the enemy attacks: the self-destruct is allied, environmental damage.
	targetAttacked = {
		type = conditionTypes.UnitAttacked,
		parameters = {
			includeUnit = { unitName = 'target' },
		},
		actions = { 'messageTargetAttacked' },
	},

	tankAttackedRepeatedly = {
		type = conditionTypes.UnitAttacked,
		parameters = {
			includeUnit = { unitDefName = 'armstump', teamName = 'player' },
		},
		settings = {
			repeating = true,
			maxRepeats = 3,
		},
		actions = { 'messageTankHit' },
	},

	-- Never fires: the tank belongs to team 0.
	wrongTeamAttacked = {
		type = conditionTypes.UnitAttacked,
		parameters = {
			includeUnit = { unitDefName = 'armstump', teamName = 'enemy' },
		},
		actions = { 'messageWrongTeam' },
	},

}

local actions = {

	spawnSceneCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'spawnScene', seconds = 1, displayed = false },
	},

	allySelfDestructsCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'allySelfDestructs', seconds = 3, displayed = false },
	},

	enemyAttacksCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'enemyAttacks', seconds = 6, displayed = false },
	},

	spawnTarget = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armstump', position = { x = 2400, z = 2400 }, teamName = 'player', unitName = 'target' },
			},
		},
	},

	spawnAlly = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'armpw', position = { x = 2440, z = 2400 }, teamName = 'player', unitName = 'ally' },
			},
		},
	},

	spawnEnemy = {
		type = actionTypes.SpawnUnits,
		parameters = {
			unitLoadout = {
				{ unitDefName = 'corak', position = { x = 3300, z = 2400 }, teamName = 'enemy', unitName = 'enemy' },
			},
		},
	},

	selfDestructAlly = {
		type = actionTypes.SelfDestructUnits,
		parameters = {
			unitName = 'ally',
		},
	},

	orderEnemyAttack = {
		type = actionTypes.IssueOrders,
		parameters = {
			unitName = 'enemy',
			orders = {
				{ CMD.ATTACK, { unitName = 'target' } },
			},
		},
	},

	messageTargetAttacked = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "The target was attacked!",
		},
	},

	messageTankHit = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "A tank on team 0 took a hit!",
		},
	},

	messageWrongTeam = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = "BUG: an attack on team 0 counted for team 1!",
		},
	},

}

return {
	Triggers = triggers,
	Actions = actions,
}

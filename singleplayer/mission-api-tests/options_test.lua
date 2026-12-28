---
--- Test mission demonstrating Options, which a mission reads while it loads.
---

local conditionTypes = GG['MissionAPI'].ConditionDefinitions.Types
local actionTypes  = GG['MissionAPI'].ActionDefinitions.Types
local options      = GG['MissionAPI'].Options

local triggers = {
	startCountdowns = {
		type = conditionTypes.MissionStarted,
		actions = { 'victoryCountdown' },
	},

	intro = {
		type = conditionTypes.MissionStarted,
		actions = { 'messageIntro' },
	},

	victory = {
		type = conditionTypes.CountdownFinished,
		parameters = {
			countdownID = 'victory',
		},
		actions = { 'victory' },
	},
}

local actions = {
	victoryCountdown = {
		type = actionTypes.AddCountdown,
		parameters = { countdownID = 'victory', seconds = 20, displayed = false },
	},

	messageIntro = {
		type = actionTypes.SendMessage,
		parameters = {
			messageKey = options.reinforcements
				and 'Options test: the reinforcements option is set, so three Pawns joined you.'
				or 'Options test: the reinforcements option is not set, so you are on your own.',
		},
	},
	victory = {
		type = actionTypes.Victory,
		parameters = {
			allianceNames = { 'players' },
		},
	},
}

local unitLoadout = {
	{ unitDefName = 'armck', position = { x = 1780, z = 1850 }, orientation = 'e', teamName = 'player' },
}

if options.reinforcements then
	table.insert(unitLoadout, { unitDefName = 'armpw', position = { x = 1850, z = 1800 }, orientation = 'e', teamName = 'player' })
	table.insert(unitLoadout, { unitDefName = 'armpw', position = { x = 1850, z = 1850 }, orientation = 'e', teamName = 'player' })
	table.insert(unitLoadout, { unitDefName = 'armpw', position = { x = 1850, z = 1900 }, orientation = 'e', teamName = 'player' })
end

return {
	Triggers    = triggers,
	Actions     = actions,
	UnitLoadout = unitLoadout,
}

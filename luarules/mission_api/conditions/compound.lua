local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- The type of the only trigger with several conditions, listed in its `conditions`.
-- Declares no callins and no parameters; its conditions are dispatched instead.
return {
	type = 'Compound',
	kind = ConditionKinds.Event,
	parameters = {},
}

local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- A player pressed the keys they have bound to an action, and the action was carried out.

-- The action is written as the keybind presets write it: `attack`, `buildunit_armmex`,
-- `group set 1`. Never name a key: players have different layouts and their own keybinds.

-- A build or an order counts when the key picks or gives it, whichever key the player's
-- preset uses for it, and not when the press does nothing, as with no unit selected.
-- Picking the order that is picked already counts too.

-- Of the actions bound to the same keys, only the one carried out counts.

-- An action that lasts while its key is held, such as `unit_stats`, counts when the key goes down.

-- A click that does the same as the hotkey does not count; see ElementClicked.
return {
	type = 'HotkeyUsed',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'action', required = true, type = ParameterTypes.String },
	},
	callins = {
		HotkeyUsed = function(trigger, triggerID, context, action)
			if trigger.parameters.action ~= action then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

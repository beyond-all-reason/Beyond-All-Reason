local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

-- A player clicked an element of the interface, with any mouse button.

-- Elements go by the names the interface gives them, such as `buildmenu.unit.armmex`
-- or `ordermenu.attack`, which stay the same in every language and layout.

-- A hotkey that does the same as the click does not count; see PlayerUsedHotkey.
return {
	type = 'PlayerClickedElement',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'elementID', required = true, type = ParameterTypes.String },
	},
	callins = {
		ElementClicked = function(trigger, triggerID, context, elementID)
			if trigger.parameters.elementID ~= elementID then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}

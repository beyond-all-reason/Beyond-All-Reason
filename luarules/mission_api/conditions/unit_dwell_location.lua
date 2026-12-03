local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

local function onTryActivate(condition, context, unitID, activated)
	if not activated then
		return
	end
	local dwellingUnits = context.DwellingUnitsInAreas[condition]
	-- Prevents a second activation for the same unit, unless it left the area before this one went through.
	if dwellingUnits and dwellingUnits[unitID] ~= nil then
		dwellingUnits[unitID] = -1
	end
end

return {
	type = 'UnitDwellLocation',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'area',        required = true,  type = ParameterTypes.Area },
		{ name = 'duration',    required = true,  type = ParameterTypes.Number },
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		-- Dwell time starts the frame after entering, so a duration of 0 fires on the first frame.
		GameFrame = function(condition, context, frameNumber)
			local trigger = condition.trigger
			if trigger.triggered and not trigger.settings.repeating then
				context.DwellingUnitsInAreas[condition] = nil
				return
			end
			local dwellingUnits = context.DwellingUnitsInAreas[condition]
			if not dwellingUnits then
				return
			end

			local parameters = condition.parameters
			for unitID, enteredFrame in pairs(dwellingUnits) do
				if enteredFrame >= 0 and frameNumber > enteredFrame and frameNumber - enteredFrame >= parameters.duration
					and context.IsUnitIncluded(unitID, parameters) then
					context.ActivateTrigger(condition, onTryActivate, unitID)
				end
			end
		end,
		UnitsEnteredArea = function(condition, context, unitIDs)
			local trigger = condition.trigger
			if trigger.triggered and not trigger.settings.repeating then
				return
			end
			local parameters = condition.parameters
			local dwellingUnits = table.ensureTable(context.DwellingUnitsInAreas, condition)
			local frameNumber = Spring.GetGameFrame()
			for i = 1, #unitIDs do
				local unitID = unitIDs[i]
				if context.IsUnitIncluded(unitID, parameters) then
					dwellingUnits[unitID] = frameNumber
				end
			end
		end,
		UnitsLeftArea = function(condition, context, unitIDs)
			local dwellingUnits = context.DwellingUnitsInAreas[condition]
			if not dwellingUnits then return end

			for i = 1, #unitIDs do
				dwellingUnits[unitIDs[i]] = nil
			end
		end,
	},
}

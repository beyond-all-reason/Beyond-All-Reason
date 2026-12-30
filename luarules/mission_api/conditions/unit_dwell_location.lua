local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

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
		GameFramePost = function(condition, context, frameNumber)
			if context.IsTriggerExhausted(condition) then
				context.DwellingUnitsInAreas[condition] = nil
				return
			end
			local dwellingUnits = context.DwellingUnitsInAreas[condition]
			if not dwellingUnits then
				return
			end

			local parameters = condition.parameters
			local areaKey = GG['MissionAPI'].Modules.AreaTracking.GetCurrentAreaKey(parameters.area)
			local eventKeySuffix = areaKey .. ' ' .. parameters.duration
			for unitID, stay in pairs(dwellingUnits) do
				local enteredFrame = stay.enteredFrame
				if frameNumber > enteredFrame and frameNumber - enteredFrame >= parameters.duration
					and context.IsUnitIncluded(unitID, parameters) and Spring.GetUnitIsDead(unitID) == false then
					context.ActivateTriggerForUnit(condition, unitID, eventKeySuffix, stay)
				end
			end
		end,
		UnitsEnteredArea = function(condition, context, unitIDs)
			if context.IsTriggerExhausted(condition) then
				return
			end
			local parameters = condition.parameters
			local dwellingUnits = table.ensureTable(context.DwellingUnitsInAreas, condition)
			local frameNumber = Spring.GetGameFrame()
			for i = 1, #unitIDs do
				local unitID = unitIDs[i]
				if context.IsUnitIncluded(unitID, parameters) then
					dwellingUnits[unitID] = { enteredFrame = frameNumber }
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

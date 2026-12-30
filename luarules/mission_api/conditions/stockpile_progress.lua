local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds
local ensureTable = table.ensureTable

local POLL_FRAMES = 0.5 * Game.gameSpeed

local hasStockpile = {}
for unitDefID, unitDef in pairs(UnitDefs) do
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef] ---@as table
		if weaponDef.stockpile then
			hasStockpile[unitDefID] = true
		end
	end
end

local function getConditionState(context, condition)
	local stockpileState = context.StockpileState
	return ensureTable(stockpileState, condition)
end

---@return integer
local function countCrossings(threshold, lastProgress, progress, completed)
	if not completed then
		return (lastProgress < threshold and threshold <= progress) and 1 or 0
	end
	return (lastProgress < threshold and 1 or 0) + (threshold <= progress and 1 or 0)
end

local function updateUnitProgress(condition, context, unitID, state, unitDefID, unitTeam)
	local parameters = condition.parameters
	local _, _, progress = Spring.GetUnitStockpile(unitID)
	progress = progress or 0
	local crossingCount = countCrossings(parameters.progress, state.progress, progress, state.completed)
	state.progress = progress
	state.completed = false

	if crossingCount > 0 and context.IsUnitIncluded(unitID, parameters, unitDefID, unitTeam) then
		for i = 1, crossingCount do
			context.ActivateTriggerForUnit(condition, unitID, parameters.progress .. " " .. i)
		end
	end
end

return {
	type = 'StockpileProgress',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'progress',    required = true,  type = ParameterTypes.Fraction },
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		GameFramePost = function(condition, context, frameNumber)
			if frameNumber % POLL_FRAMES ~= 0 then
				return
			end
			local unitStates = context.StockpileState[condition]
			if not unitStates then
				return
			end

			for unitID, state in pairs(unitStates) do
				updateUnitProgress(condition, context, unitID, state)
			end
		end,

		StockpileChanged = function(condition, context, unitID, unitDefID, unitTeam, weaponNum, oldCount, newCount)
			if newCount <= oldCount then
				return
			end
			local unitStates = context.StockpileState[condition]
			if not unitStates then
				return
			end
			local state = unitStates[unitID]
			if state then
				state.completed = true
			end
		end,

		MetaUnitAdded = function(condition, context, unitID, unitDefID)
			if not hasStockpile[unitDefID] then
				return
			end

			local includeUnit = condition.parameters.includeUnit
			if includeUnit.unitDefName and not includeUnit.unitDefName[unitDefID] then
				return
			end

			local _, _, progress = Spring.GetUnitStockpile(unitID) -- TODO: evolution applies stockpile progress late
			getConditionState(context, condition)[unitID] = { progress = progress or 0, completed = false }
		end,

		MetaUnitRemoved = function(condition, context, unitID, unitDefID, unitTeam)
			local unitStates = context.StockpileState[condition]
			local state = unitStates and unitStates[unitID]
			if state then
				updateUnitProgress(condition, context, unitID, state, unitDefID, unitTeam)
				unitStates[unitID] = nil
				if next(unitStates) == nil then
					context.StockpileState[condition] = nil
				end
			end
		end,
	},
}

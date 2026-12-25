---
--- Statistics engine for the Mission API.
---
--- Owns the shared per-condition counting for the statistics condition types
--- (TotalUnitsLost/Built/Killed/Captured, UnitsOwned), which declare no call-ins
--- of their own.
---
--- The TotalUnits* types are events: cumulative tallies that only ever rise, so
--- each matching occurrence defers a call to ActivateTrigger, which applies `count`.
--- UnitsOwned is a metric: a level that moves in both directions, so its running
--- value defers a call to EvaluateMetric, which applies `atLeast`/`atMost`.
---
--- Trigger activation and iteration belong to the triggers gadget, so they are
--- injected via Init() rather than imported.
---

local ConditionKinds = VFS.Include("luarules/mission_api/condition_kinds.lua")

local statisticsConditionCounts = {}
local processConditionsOfType, activateTrigger, evaluateLastValue, conditionKinds
local scheduler ---@type table

local function init(dependencies)
	processConditionsOfType = dependencies.processConditionsOfType
	activateTrigger = dependencies.activateTrigger
	evaluateLastValue = dependencies.evaluateLastValue
	conditionKinds = dependencies.conditionKinds
	scheduler = dependencies.scheduler
end

local function updateUnitStatistics(conditionType, teamID, unitDefName, unitNames, direction)
	unitNames = unitNames or {}

	local isMetric = conditionKinds[conditionType] == ConditionKinds.Metric

	processConditionsOfType(conditionType, function(condition)
		local parameters = condition.parameters
		if teamID ~= parameters.teamName then
			return
		end
		if parameters.unitDefName and unitDefName ~= parameters.unitDefName then
			return
		end
		if parameters.unitName and not unitNames[parameters.unitName] then
			return
		end

		local count = (statisticsConditionCounts[condition] or 0) + direction
		statisticsConditionCounts[condition] = count

		if isMetric then
			condition.lastValue = count
			scheduler.DeferOncePerRound(evaluateLastValue, condition)
		elseif direction > 0 then
			scheduler.Defer(activateTrigger, condition)
		end
	end)
end

local function increment(conditionType, teamID, unitDefName, unitNames)
	updateUnitStatistics(conditionType, teamID, unitDefName, unitNames, 1)
end

local function decrement(conditionType, teamID, unitDefName, unitNames)
	updateUnitStatistics(conditionType, teamID, unitDefName, unitNames, -1)
end

return {
	Init = init,
	Increment = increment,
	Decrement = decrement,
}

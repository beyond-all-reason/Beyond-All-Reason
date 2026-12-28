-- Condition Context Builder
-- Mocks the shared condition context that api_missions_triggers.lua assembles in
-- gadget:Initialize() and passes to every condition call-in handler.
--
-- Defaults model the ordinary case: names match, the build frame belongs to the
-- asking condition, the frame is not in a factory, and activation succeeds. A spec
-- that cares about one of those replaces the function on the built context, which
-- is also how a test varies an answer part-way through.

---@class ConditionContextMock
---@field ActivateTrigger fun(condition: table, onTryActivate: function?)
---@field ActivateTriggerForUnit fun(condition: table, unitID: number, eventKeySuffix: string?, occurrence: table?)
---@field ActivateTriggerOncePerBuildee fun(condition: table, buildeeID: number)
---@field EvaluateMetric fun(condition: table, value: number)
---@field IsTriggerExhausted fun(condition: table): boolean
---@field IsTriggerValid fun(condition: table): boolean
---@field DoesUnitHaveName fun(unitID: number, name: string): boolean
---@field IsUnitIncluded fun(unitID: number, parameters: table, unitDefID: number?, teamID: number?): boolean
---@field DoesFeatureHaveName fun(featureID: number, name: string): boolean
---@field IsBuildFrameOwner fun(unbuiltID: number, builderName: string?, builderDefName: string?): boolean
---@field InFactory fun(buildeeID: number): boolean
---@field WasUnderConstruction table<number, boolean>
---@field IsFeatureInArea fun(featureID: number, area: table): boolean
---@field ConstructionState table
---@field StockpileState table
---@field DwellingUnitsInAreas table
---@field GatheredUnitsInAreas table
---@field OccupiedAreas table
---@field GetReclaimIncomeSnapshot fun(teamID: number): table?
---@field calls ConditionContextMockCalls
---@field timesFired fun(): number
---@field sampledValues fun(): number[]

--- Recorded calls, keyed by the context function that produced them.
---@class ConditionContextMockCalls
---@field activateTrigger table
---@field evaluateMetric table

---@class ConditionContextBuilder
local TCB = {}
TCB.__index = TCB

local scheduler = VFS.Include("luarules/mission_api/scheduler.lua")

---Constant values are wrapped, so `:WithInFactory(true)` and
---`:WithInFactory(function(id) ... end)` both work.
local function asFunction(value)
	if type(value) == "function" then
		return value
	end
	return function()
		return value
	end
end

---@return ConditionContextBuilder
function TCB.new()
	return setmetatable({
		inFactory = false,
		activationResult = true,
	}, TCB)
end

---Whether the build frame is a factory's, which separates production from construction.
---@param self ConditionContextBuilder
---@param value boolean|fun(buildeeID: number): boolean
---@return ConditionContextBuilder
function TCB:WithInFactory(value)
	self.inFactory = value
	return self
end

---Whether a trigger's activation goes through.
---@param self ConditionContextBuilder
---@param value boolean|fun(condition: table): boolean
---@return ConditionContextBuilder
function TCB:WithActivationResult(value)
	self.activationResult = value
	return self
end

---Where IsUnitIncluded looks up a unit's def and team: the spec's UnitDefs and Spring.
---@param self ConditionContextBuilder
---@param env table
---@return ConditionContextBuilder
function TCB:WithEnv(env)
	self.env = env
	return self
end

---@param self ConditionContextBuilder
---@return ConditionContextMock
function TCB:Build()
	local instance = self

	local getActivationResult = asFunction(instance.activationResult)
	local activateCalls = {}
	local evaluateCalls = {}
	local constructionStarts = {}

	local context ---@type ConditionContextMock

	local function activateTrigger(condition, onTryActivate)
		local activated = getActivationResult(condition)
		if activated then
			activateCalls[#activateCalls + 1] = { condition = condition }
		end
		if onTryActivate then
			onTryActivate(condition, context, activated)
		end
		return activated
	end

	-- Simpler than tryActivateForOccurrence in api_missions_triggers.lua, which the gadget keeps local: an
	-- activation uses up only the occurrence that it was for.
	local function tryActivateForOccurrence(condition, occurrence)
		if occurrence[condition] then
			return false
		end
		occurrence[condition] = activateTrigger(condition)
		return occurrence[condition]
	end

	context = {
		-- Activates in the first round, as the triggers gadget's ActivateTrigger does.
		ActivateTrigger = function(condition, onTryActivate)
			scheduler.DeferActivation(activateTrigger, function() end, condition, onTryActivate)
		end,
		ActivateTriggerForUnit = function(condition, _, _, occurrence)
			if occurrence then
				scheduler.DeferActivationForOccurrence(tryActivateForOccurrence, function() end, condition, occurrence)
			else
				scheduler.DeferActivation(activateTrigger, function() end, condition)
			end
		end,
		ActivateTriggerOncePerBuildee = function(condition, buildeeID)
			local start = table.ensureTable(constructionStarts, buildeeID)
			scheduler.DeferActivationForOccurrence(tryActivateForOccurrence, function() end, condition, start)
		end,
		-- Metric conditions only report what they sampled; the gadget compares it
		-- with the condition's bounds, so the mock records the value and nothing more.
		EvaluateMetric = function(condition, value)
			evaluateCalls[#evaluateCalls + 1] = { condition = condition, value = value }
		end,
		-- A copy of isTriggerExhausted in api_missions_triggers.lua, which the gadget keeps local; keep both in step.
		IsTriggerExhausted = function(condition)
			local trigger = condition.trigger
			local settings = trigger.settings
			if not settings.repeating then
				return trigger.repeatCount > 0
			end
			return settings.maxRepeats ~= nil and trigger.repeatCount > settings.maxRepeats
		end,
		IsTriggerValid = asFunction(true),
		DoesUnitHaveName = asFunction(true),
		DoesFeatureHaveName = asFunction(true),
		IsBuildFrameOwner = asFunction(true),
		InFactory = asFunction(instance.inFactory),
		-- The gadget marks every unit it saw as a nanoframe; an index of nil is a unit
		-- that was spawned whole, which a spec models by replacing this with {}.
		WasUnderConstruction = setmetatable({}, {
			__index = function()
				return true
			end,
		}),
		IsFeatureInArea = asFunction(true),
		ConstructionState = {},
		StockpileState = {},
		DwellingUnitsInAreas = {},
		GatheredUnitsInAreas = {},
		OccupiedAreas = {},
		GetReclaimIncomeSnapshot = asFunction(nil),

		--- Recorded context calls, keyed by the function they came from.
		calls = {
			activateTrigger = activateCalls,
			evaluateMetric = evaluateCalls,
		},
	}

	-- A copy of getUnitFilterMatch and isUnitIncluded in unit_query.lua, over this context's
	-- DoesUnitHaveName and the spec's Spring; keep them in step.
	local function getUnitFilterMatch(unitID, unitFilter, unitDefID, teamID, allyTeamID)
		local Spring = instance.env.Spring
		if unitFilter.teamName ~= nil then
			teamID = teamID or Spring.GetUnitTeam(unitID)
			if teamID ~= unitFilter.teamName then
				return false, unitDefID, teamID, allyTeamID
			end
		end
		if unitFilter.allianceName ~= nil then
			if allyTeamID == nil then
				if teamID ~= nil then
					allyTeamID = Spring.GetTeamAllyTeamID(teamID)
				else
					allyTeamID = Spring.GetUnitAllyTeam(unitID)
				end
			end
			if allyTeamID ~= unitFilter.allianceName then
				return false, unitDefID, teamID, allyTeamID
			end
		end
		if unitFilter.unitDefName ~= nil then
			unitDefID = unitDefID or Spring.GetUnitDefID(unitID)
			if not unitFilter.unitDefName[unitDefID] then
				return false, unitDefID, teamID, allyTeamID
			end
		end
		return unitFilter.unitName == nil or context.DoesUnitHaveName(unitID, unitFilter.unitName),
			unitDefID,
			teamID,
			allyTeamID
	end

	context.IsUnitIncluded = function(unitID, parameters, unitDefID, teamID)
		local sight = instance.env.GG and instance.env.GG.Sight
		if sight and unitDefID == sight.UnitDefID then
			return false
		end
		local matches, allyTeamID
		if parameters.includeUnit ~= nil then
			matches, unitDefID, teamID, allyTeamID =
				getUnitFilterMatch(unitID, parameters.includeUnit, unitDefID, teamID, nil)
			if not matches then
				return false
			end
		end
		for _, unitFilter in ipairs(parameters.excludeUnit or {}) do
			matches, unitDefID, teamID, allyTeamID =
				getUnitFilterMatch(unitID, unitFilter, unitDefID, teamID, allyTeamID)
			if matches then
				return false
			end
		end
		return true
	end

	---How many times this context activated a trigger.
	context.timesFired = function()
		return #activateCalls
	end

	---The values a metric handler sampled, in the order it reported them.
	context.sampledValues = function()
		local values = {}
		for index, call in ipairs(evaluateCalls) do
			values[index] = call.value
		end
		return values
	end

	return context
end

---The condition's call-in handlers, each run as the triggers gadget dispatches a call-in: as one event of the scheduler.
---@param callins table<string, function>
---@return table<string, function>
function TCB.DispatchedCallins(callins)
	local dispatched = {}
	for callinName, handler in pairs(callins) do
		dispatched[callinName] = function(...)
			scheduler.HandleEvent(handler, ...)
		end
	end
	return dispatched
end

return TCB

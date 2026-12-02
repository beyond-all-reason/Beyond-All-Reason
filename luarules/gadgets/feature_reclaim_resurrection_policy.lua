local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Allied reclaim and resurrection policy",
		desc = "Gives priority to the first allied reclaim or resurrection work at a wreck",
		author = "Eunice3x",
		license = "GNU GPL, v2 or later",
		layer = -100, -- Before reclaim-fix and resource-sharing tax side effects.
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then
	return
end

-- A claim requires actual work attempts, not a queued order or leftover progress.
-- Units update every frame; retain the previous frame to avoid unit-update-order gaps.
local claims = {}
local waiting = {}
local directTargets = { [CMD.RECLAIM] = {}, [CMD.RESURRECT] = {} }
local builders = {}
local stepsThisFrame = {}
local stepsFrame = -1

local function markDirectOrder(featureID, allyTeam, command, options, target, p2)
	if
		directTargets[command]
		and p2 == nil
		and target == featureID + Game.maxUnits
		and options
		and math.bit_and(options, CMD.OPT_INTERNAL) == 0
	then
		local byAlly = directTargets[command]
		local targets = byAlly[allyTeam] or {}
		byAlly[allyTeam] = targets
		targets[featureID] = true
	end
end

local function yieldsToDirectOrder(unitID, featureID, allyTeam, direction)
	local opposing = direction == 1 and CMD.RECLAIM or CMD.RESURRECT
	local targets = directTargets[opposing][allyTeam]
	if not targets or not targets[featureID] then
		return false
	end
	local command, options, _, target, p2 = Spring.GetUnitCurrentCommand(unitID)
	-- Older engines can keep working after the internal command has returned to its parent.
	if direction == 1 then
		return command ~= CMD.RESURRECT
			or target ~= featureID + Game.maxUnits
			or p2 ~= nil
			or (options and math.bit_and(options, CMD.OPT_INTERNAL) ~= 0)
	end
	return command == nil
		or command == CMD.FIGHT
		or command == CMD.PATROL
		or command == CMD.GUARD
		or (command == CMD.RECLAIM and options and math.bit_and(options, CMD.OPT_INTERNAL) ~= 0)
end

local function activeWorker(unitID, featureID, direction)
	local command, target = Spring.GetUnitWorkerTask(unitID)
	return command == (direction == 1 and CMD.RESURRECT or CMD.RECLAIM)
		and target == featureID + Game.maxUnits
		and Spring.GetUnitIsDead(unitID) == false
		and not Spring.GetUnitIsStunned(unitID)
end

local function workerStillActive(unitID, lastFrame, featureID, allyTeam, direction, frame)
	return frame - lastFrame <= 1
		and Spring.GetUnitAllyTeam(unitID) == allyTeam
		and activeWorker(unitID, featureID, direction)
		and not yieldsToDirectOrder(unitID, featureID, allyTeam, direction)
end

local function retainActiveOpposingClaim(byAlly, featureID, allyTeam, direction, frame)
	local claim = byAlly and byAlly[allyTeam]
	if not claim or claim.direction == direction then
		return false
	end
	for unitID, lastFrame in pairs(claim.workers) do
		if workerStillActive(unitID, lastFrame, featureID, allyTeam, claim.direction, frame) then
			return true
		end
		claim.workers[unitID] = nil
	end
	byAlly[allyTeam] = nil
	return false
end

local function pauseWorker(unitID, featureID, allyTeam, direction)
	local _, options = Spring.GetUnitCurrentCommand(unitID)
	-- Fight and patrol choose another target when their internal work order conflicts.
	if waiting[unitID] or (options and math.bit_and(options, CMD.OPT_INTERNAL) ~= 0) then
		return
	end
	-- Hide the conflicting target from the engine's automatic target caches too.
	-- Preserve the original command and its queue so work can resume when released.
	Spring.GiveOrderToUnit(unitID, CMD.INSERT, { 0, CMD.WAIT, CMD.OPT_INTERNAL }, CMD.OPT_ALT)
	local command, _, tag = Spring.GetUnitCurrentCommand(unitID)
	if command == CMD.WAIT then
		waiting[unitID] = { feature = featureID, allyTeam = allyTeam, direction = direction, tag = tag }
	end
end

function gadget:AllowFeatureBuildStep(builderID, builderTeam, featureID, featureDefID, part)
	if part == 0 then
		return true
	end
	local resurrectAs = Spring.GetFeatureResurrect(featureID)
	if not resurrectAs or resurrectAs == "" then
		return true
	end
	local allyTeam = Spring.GetUnitAllyTeam(builderID)
	local frame = Spring.GetGameFrame()
	if stepsFrame ~= frame then
		stepsThisFrame = {}
		stepsFrame = frame
	end
	local direction = part > 0 and 1 or -1
	if yieldsToDirectOrder(builderID, featureID, allyTeam, direction) then
		return false
	end
	local byAlly = claims[featureID]
	if retainActiveOpposingClaim(byAlly, featureID, allyTeam, direction, frame) then
		pauseWorker(builderID, featureID, allyTeam, direction)
		return false
	end
	local claim = byAlly and byAlly[allyTeam]
	if not claim then
		claims[featureID] = claims[featureID] or {}
		claim = { direction = direction, workers = {} }
		claims[featureID][allyTeam] = claim
	end
	claim.workers[builderID] = frame
	-- A worker can finish or stop after an allowed step earlier in this frame.
	-- Its claim then expires, but the opposite activity must still wait one frame.
	local steps = stepsThisFrame[featureID]
	if not steps then
		steps = {}
		stepsThisFrame[featureID] = steps
	end
	if steps[allyTeam] and steps[allyTeam] ~= direction then
		return false
	end
	steps[allyTeam] = direction
	return true
end

function gadget:GameFrame(frame)
	-- Keep direct orders visible to the engine while opposing automatic workers yield.
	local checkOrders = next(claims) ~= nil
	for _, byAlly in pairs(directTargets) do
		for _, targets in pairs(byAlly) do
			for featureID in pairs(targets) do
				targets[featureID] = nil
				checkOrders = true
			end
		end
	end
	if checkOrders then
		for unitID in pairs(builders) do
			local command, options, _, target, p2, _, _, p5 = Spring.GetUnitCurrentCommand(unitID)
			local direction = command == CMD.RESURRECT and 1 or (command == CMD.RECLAIM and -1 or nil)
			if direction and target and target >= Game.maxUnits and (p2 == nil or p5 ~= nil) then
				local featureID = target - Game.maxUnits
				local allyTeam = Spring.GetUnitAllyTeam(unitID)
				markDirectOrder(featureID, allyTeam, command, options, target, p2)
				if retainActiveOpposingClaim(claims[featureID], featureID, allyTeam, direction, frame) then
					pauseWorker(unitID, featureID, allyTeam, direction)
				end
			end
		end
	end
	for unitID, entry in pairs(waiting) do
		local command, _, tag = Spring.GetUnitCurrentCommand(unitID)
		if command ~= CMD.WAIT or tag ~= entry.tag then
			waiting[unitID] = nil -- The player replaced or removed our wait.
		else
			local queued, options, _, target, p2 = Spring.GetUnitCurrentCommand(unitID, 2)
			markDirectOrder(entry.feature, entry.allyTeam, queued, options, target, p2)
			if
				not retainActiveOpposingClaim(
					claims[entry.feature],
					entry.feature,
					entry.allyTeam,
					entry.direction,
					frame
				)
			then
				waiting[unitID] = nil
				Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { entry.tag }, 0)
			end
		end
	end
	if frame % Game.gameSpeed == 0 then
		for featureID, byAlly in pairs(claims) do
			for allyTeam, claim in pairs(byAlly) do
				for unitID, lastFrame in pairs(claim.workers) do
					if not workerStillActive(unitID, lastFrame, featureID, allyTeam, claim.direction, frame) then
						claim.workers[unitID] = nil
					end
				end
				if not next(claim.workers) then
					byAlly[allyTeam] = nil
				end
			end
			if not next(byAlly) then
				claims[featureID] = nil
			end
		end
	end
end

function gadget:FeatureDestroyed(featureID)
	claims[featureID] = nil
	for _, byAlly in pairs(directTargets) do
		for _, targets in pairs(byAlly) do
			targets[featureID] = nil
		end
	end
	stepsThisFrame[featureID] = nil
end

function gadget:UnitDestroyed(unitID)
	waiting[unitID] = nil
	builders[unitID] = nil
end

local function trackBuilder(unitID, unitDefID)
	local def = UnitDefs[unitDefID]
	if def and def.isBuilder then
		builders[unitID] = true
	end
end

function gadget:UnitCreated(unitID, unitDefID)
	trackBuilder(unitID, unitDefID)
end

function gadget:UnitGiven(unitID)
	local entry = waiting[unitID]
	if entry then
		waiting[unitID] = nil
		Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { entry.tag }, 0)
	end
end

local function protectedResurrecter(unitID)
	local command, target = Spring.GetUnitWorkerTask(unitID)
	if command ~= CMD.RESURRECT or not target then
		return false
	end
	local featureID = target - Game.maxUnits
	local byAlly = claims[featureID]
	local claim = byAlly and byAlly[Spring.GetUnitAllyTeam(unitID)]
	if not claim or claim.direction ~= 1 then
		return false
	end
	local lastFrame = claim.workers[unitID]
	return lastFrame ~= nil
		and Spring.GetGameFrame() - lastFrame <= 1
		and Spring.GetUnitIsDead(unitID) == false
		and not Spring.GetUnitIsStunned(unitID)
end

function gadget:Initialize()
	GG.IsProtectedResurrecter = protectedResurrecter
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		trackBuilder(unitID, Spring.GetUnitDefID(unitID))
	end
end

function gadget:Shutdown()
	GG.IsProtectedResurrecter = nil
	for unitID, entry in pairs(waiting) do
		Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { entry.tag }, 0)
	end
end

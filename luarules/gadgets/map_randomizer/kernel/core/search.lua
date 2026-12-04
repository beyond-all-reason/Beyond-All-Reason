-- core/search.lua (module Search): builds the symmetry chain one transform at a time and scores every candidate
-- against the image the earlier steps produced. Pure Lua, no engine calls, deterministic: only the seed's PRNG, the map
-- data and the policy decide. See docs/CONTRACT.md, "Chain search".
--
-- The chain is built in FORWARD order: forward[1] is applied to the source map first and the closing symmetry is the
-- LAST forward step (slot n). The gather order of a chain (what Transform.new wants, the last forward step is applied
-- to an output position first) is the reverse of the forward list, so the closing step ends up first in the result.
--
-- Live branches start as { root }. For every slot s = 1 .. n the live branches are sorted best first (cumulative mean
-- of the step means) and resolved one after the other (the slot is finished for all branches before the next slot
-- starts), so the best branch is served first when the reroll budget is shared. Resolving one parent branch:
--   1. a first draw of a random type (a random kind; for the closing slot a closing variant) is FREE;
--   2. every evaluation (Scoring.run, cheap scorers first, stop at the first score below policy.veto) ends in a verdict:
--      VETO (a score below veto), VALID (mean >= accept) or MEDIOCRE (no veto, mean < accept);
--   3. VALID ends the step (the pending mediocre candidates of this parent and slot are dropped and the valid one is
--      the only child); MEDIOCRE is remembered as pending; with rerolls left a VETO or MEDIOCRE draw is rerolled,
--      without any the step stops;
--   4. a reroll costs 1 of the ONE budget policy.maxRerolls of the whole search; it draws the SAME type with new
--      random parameters, except that after policy.rerollsPerType consecutive same-type rerolls the next one draws
--      another type (and the counter starts again);
--   5. a step that stopped without a valid candidate has all pending mediocre candidates as children; when every draw
--      was vetoed the LAST draw is the only child, flagged FORCED.
-- The children of all parents are ranked by cumulative mean (ties keep their order), the best policy.maxBranches become
-- the live branches of the next slot, and only those get their state image computed (State.apply; the closing slot
-- needs none). The children of the last slot are complete chains.
-- FINAL CHOICE: every complete chain is scored against the ORIGINAL map (no veto, all scorers); the best mean wins.

local Transform = include("core/chain.lua")
local Generate = include("core/compose.lua")
local State = include("services/state.lua")
local Scoring = include("scorers/runner.lua")

local Search = {}

-- policy defaults (the contract's values)
local DEFAULT_POLICY = {
	veto = 10, accept = 70, maxRerolls = 10, rerollsPerType = 3, maxBranches = 6,
	usageTargetStep = 1.0, usageTargetClosing = 0.5,
}

-- short scorer names of the trace lines
local SHORT_NAMES = {
	sourceUsage = "usage", warpAmount = "warp", seamStep = "seam", protectedPlacement = "placement",
	spotCount = "spots", metalTotal = "metal", startboxSpots = "boxspots", geoCount = "geos",
}

-- one letter per step verdict in the trace
local VERDICT_LETTERS = { valid = "V", mediocre = "M", forced = "F" }


-- The list in reverse order (new list).
local function reversed(list)
	local result = {}
	for position = #list, 1, -1 do
		result[#result + 1] = list[position]
	end
	return result
end


-- Copy of a list with one more element at the end (new list).
local function appended(list, element)
	local result = {}
	for position = 1, #list do
		result[position] = list[position]
	end
	result[#result + 1] = element
	return result
end


-- Text of a descriptor list; a description failure never stops the search.
local function describeSafe(descriptors)
	local ok, text = pcall(Transform.describe, descriptors)
	return ok and text or "?"
end


-- The rules list for one slot: a copy in which the sourceUsage target is the slot's target, and every goal multiplier
-- (limits.goalMult, see Scoring.withGoalMults) is spread over the steps: a step is scored on the image the earlier
-- steps made, so a goal of "mult times the vanilla quantity" for the whole chain is mult ^ (1 / steps) for each step
-- (the final comparison against the source map uses the full multiplier).
--   rules: the problem's rules; usageTarget: limits.target for sourceUsage; stepCount: steps in the chain
local function rulesForSlot(rules, usageTarget, stepCount)
	local copy = {}
	for position, rule in ipairs(rules) do
		local newRule = { scorer = rule.scorer, weight = rule.weight, limits = rule.limits }
		local limits = rule.limits or {}
		local goalMult = limits.goalMult
		if rule.scorer == "sourceUsage" or (goalMult and goalMult > 0 and goalMult ~= 1) then
			local newLimits = {}
			for key, value in pairs(limits) do
				newLimits[key] = value
			end
			if rule.scorer == "sourceUsage" then
				newLimits.target = usageTarget
			end
			if goalMult and goalMult > 0 and goalMult ~= 1 then
				newLimits.goalMult = goalMult ^ (1 / math.max(1, stepCount))
			end
			newRule.limits = newLimits
		end
		copy[position] = newRule
	end
	return copy
end


-- Scores one candidate step on a branch state.
--   problem: the search problem; branch: { forward, state }; desc: the candidate; rules: from rulesForSlot
-- Returns an evaluation { mean, scores = { name = score }, order = { names run }, vetoed = { name, score } or nil,
-- text = the "usage 83 warp 99 ..." part of the trace line } (mean nil only for a failed evaluation).
local function evaluateCandidate(problem, branch, desc, rules)
	local policy = problem.policy
	local state = branch.state
	local ok, report = pcall(function()
		local width, height = problem.mapWidth, problem.mapHeight
		local ctx = {
			transform = Transform.new({ desc }, width, height),
			usageTransform = Transform.new(reversed(appended(branch.forward, desc)), width, height),
			mapWidth = width, mapHeight = height, bandWidth = problem.bandWidth,
			heights = state.heights, metal = state.metal, protected = state.protected, spotCount = state.spotCount,
			-- start boxes are defined on the original map; priorTransform takes this state's positions back to it
			startRegions = problem.source and problem.source.startRegions,
			priorTransform = #branch.forward > 0 and Transform.new(reversed(branch.forward), width, height) or nil,
			cache = {},
		}
		return Scoring.run(ctx, rules, { cheapFirst = true, stopBelow = policy.veto })
	end)
	if not ok then
		return {
			scores = {}, order = {}, vetoed = { name = "error", score = 0 },
			text = "error: " .. tostring(report), failed = true,
		}
	end

	local scores, order, parts = {}, {}, {}
	for _, entry in ipairs(report.entries) do
		if not entry.result.skipped and type(entry.result.score) == "number" then
			scores[entry.name] = entry.result.score
			order[#order + 1] = entry.name
			parts[#parts + 1] = (SHORT_NAMES[entry.name] or entry.name) .. string.format(" %.0f", entry.result.score)
		end
	end
	-- a candidate whose scorers were all skipped (no data) counts as perfect
	local mean = report.total or 100
	return { mean = mean, scores = scores, order = order, vetoed = report.vetoed, text = table.concat(parts, " ") }
end


-- Mean score of a complete chain against the ORIGINAL map: all scorers, no veto, no cheapFirst, no usageTransform /
-- priorTransform, a fresh cache. A failing chain counts as 0, a chain whose scorers were all skipped as 100.
--   sourceContext: the problem's source fields (plus the map size); rules: the problem's rules as given;
--   descriptors: gather order
local function scoreAgainstSource(sourceContext, rules, descriptors)
	local ok, total = pcall(function()
		local ctx = {}
		for key, value in pairs(sourceContext) do
			ctx[key] = value
		end
		ctx.transform = Transform.new(descriptors, sourceContext.mapWidth, sourceContext.mapHeight)
		ctx.usageTransform, ctx.priorTransform = nil, nil
		ctx.cache = {}
		return Scoring.run(ctx, rules).total or 100
	end)
	if ok and type(total) == "number" then
		return total
	end
	return 0
end


-- Runs the chain search.
--   problem: { seed, mapWidth, mapHeight, bandWidth, source = scorer context without transform (heights, metal,
--   protected, spotCount, startRegions), rules = the scorer rules, policy = { veto, accept, maxRerolls, rerollsPerType,
--   maxBranches, layers, usageTargetStep, usageTargetClosing } (missing fields take the defaults) }
-- Returns { descriptors (gather order, closing first), forward, verdict ("validated" | "mixed" | "forced"),
-- meanScore (the winner's mean against the source map), evaluations, rerolls (used),
-- stepScores = { { kind, mean, scores = { name = score }, verdict } ... forward order of the winner },
-- trace = { log lines without tag },
-- draws = { { slot, parent (branch index), kind, name (type: the kind, or the closing variant), rerollIndex (0 for the
-- first draw, per step), mode = "first" | "same" | "other", verdict } ... every evaluation in order },
-- chains = { { forward, descriptors, finalMean, stepVerdicts = { "valid" | "mediocre" | "forced" ... } } ... } }.
function Search.run(problem)
	local policy = {}
	for key, value in pairs(DEFAULT_POLICY) do
		policy[key] = value
	end
	for key, value in pairs(problem.policy or {}) do
		policy[key] = value
	end
	local width, height, bandWidth = problem.mapWidth, problem.mapHeight, problem.bandWidth
	problem = {
		seed = problem.seed, mapWidth = width, mapHeight = height, bandWidth = bandWidth, source = problem.source,
		rules = problem.rules or {}, policy = policy,
	}

	local rng = Generate.newRng(problem.seed)
	local layers = (policy.layers and policy.layers > 0) and policy.layers or Generate.layerCount(rng)
	local sourceContext = {}
	for key, value in pairs(problem.source or {}) do
		sourceContext[key] = value
	end
	sourceContext.mapWidth = sourceContext.mapWidth or width
	sourceContext.mapHeight = sourceContext.mapHeight or height
	sourceContext.bandWidth = sourceContext.bandWidth or bandWidth
	local rootState = State.fromSource(sourceContext)

	local evaluations, rerollsLeft = 0, policy.maxRerolls
	local trace, draws = {}, {}
	local function log(text)
		trace[#trace + 1] = text
	end

	-- Resolves one parent branch for a slot; returns its children { desc, mean, scores, verdict }.
	local function resolveParent(parent, parentIndex, slot, isClosing, rules)
		local parentLabel = slot == 1 and "root" or ("branch " .. parentIndex)
		local function typeOf(desc)
			return isClosing and Generate.closingVariantOf(desc) or Generate.kindOf(desc)
		end

		local desc
		if isClosing then
			desc = Generate.drawClosing(rng, width, height, bandWidth)
		else
			desc = Generate.drawStep(rng, width, height, bandWidth, parent.forward)
		end
		local typeName = typeOf(desc)
		local mode, tries, sameCount = "first", 0, 0
		local pending, lastDraw, validChild = {}, nil, nil

		while true do
			tries = tries + 1
			evaluations = evaluations + 1
			local evaluation = evaluateCandidate(problem, parent, desc, rules)
			local rerollsUsed = policy.maxRerolls - rerollsLeft
			local modeText = "first draw"
			if mode ~= "first" then
				modeText = string.format("reroll %d/%d %s type", rerollsUsed, policy.maxRerolls, mode == "same" and "same" or "new")
			end
			local head = string.format(
				"slot %d/%d %s try %d [%s]: %s | %s", slot, layers, parentLabel, tries, modeText, describeSafe({ desc }),
				evaluation.text
			)
			local draw = {
				slot = slot, parent = parentIndex, kind = desc.kind, name = typeName, rerollIndex = tries - 1, mode = mode,
			}
			draws[#draws + 1] = draw
			local mean = evaluation.mean or 0
			local stop = false
			if evaluation.vetoed then
				draw.verdict = "veto"
				lastDraw = { desc = desc, mean = mean, scores = evaluation.scores }
				local line = head .. string.format(" -> VETO (%s %.1f < %g)", evaluation.vetoed.name, evaluation.vetoed.score, policy.veto)
				if rerollsLeft <= 0 then
					stop = true
					if #pending == 0 then
						line = line .. " FORCED (all draws vetoed)"
					end
				end
				log(line)
			elseif mean >= policy.accept then
				draw.verdict = "valid"
				validChild = { desc = desc, mean = mean, scores = evaluation.scores, verdict = "valid" }
				log(head .. string.format(" -> mean %.1f VALID", mean))
				stop = true
			else
				draw.verdict = "mediocre"
				pending[#pending + 1] = { desc = desc, mean = mean, scores = evaluation.scores, verdict = "mediocre" }
				log(head .. string.format(" -> mean %.1f MEDIOCRE (kept as branch)", mean))
				stop = rerollsLeft <= 0
			end
			if stop then
				break
			end

			rerollsLeft = rerollsLeft - 1
			if sameCount >= policy.rerollsPerType then
				mode, sameCount = "other", 0
				if isClosing then
					desc = Generate.drawClosingOtherVariant(rng, width, height, bandWidth, typeName)
				else
					desc = Generate.drawStepOtherKind(rng, width, height, bandWidth, parent.forward, typeName)
				end
			else
				mode, sameCount = "same", sameCount + 1
				if isClosing then
					desc = Generate.drawClosingVariant(rng, width, height, bandWidth, typeName)
				else
					desc = Generate.drawStepOfKind(rng, width, height, bandWidth, parent.forward, typeName)
				end
			end
			typeName = typeOf(desc)
		end

		if validChild then
			return { validChild }
		elseif #pending > 0 then
			return pending
		end
		return { { desc = lastDraw.desc, mean = lastDraw.mean, scores = lastDraw.scores, verdict = "forced" } }
	end

	local branches = { { forward = {}, state = rootState, steps = {}, sumMeans = 0, cumulativeMean = 0 } }
	for slot = 1, layers do
		local isClosing = slot == layers
		local rules = rulesForSlot(problem.rules, isClosing and policy.usageTargetClosing or policy.usageTargetStep, layers)

		-- best branch first (stable)
		local ranked = {}
		for position, branch in ipairs(branches) do
			ranked[position] = { branch = branch, position = position }
		end
		table.sort(ranked, function(first, second)
			if first.branch.cumulativeMean ~= second.branch.cumulativeMean then
				return first.branch.cumulativeMean > second.branch.cumulativeMean
			end
			return first.position < second.position
		end)

		local candidates = {}
		for parentIndex, entry in ipairs(ranked) do
			local parent = entry.branch
			for _, child in ipairs(resolveParent(parent, parentIndex, slot, isClosing, rules)) do
				candidates[#candidates + 1] = {
					parent = parent, child = child, order = #candidates + 1,
					cumulativeMean = (parent.sumMeans + child.mean) / slot,
				}
			end
		end

		table.sort(candidates, function(first, second)
			if first.cumulativeMean ~= second.cumulativeMean then
				return first.cumulativeMean > second.cumulativeMean
			end
			return first.order < second.order
		end)

		local nextBranches = {}
		for position = 1, math.min(math.max(1, policy.maxBranches), #candidates) do
			local candidate = candidates[position]
			local parent, child = candidate.parent, candidate.child
			local state = parent.state
			if not isClosing then
				local applied, newState = pcall(State.apply, parent.state, child.desc)
				if applied then
					state = newState
				else
					log("state update failed: " .. tostring(newState))
				end
			end
			nextBranches[position] = {
				forward = appended(parent.forward, child.desc),
				state = state,
				steps = appended(parent.steps, {
					kind = child.desc.kind, mean = child.mean, scores = child.scores, verdict = child.verdict,
				}),
				sumMeans = parent.sumMeans + child.mean,
				cumulativeMean = candidate.cumulativeMean,
			}
		end
		branches = nextBranches
		log(string.format("slot %d: %d branches continue (best mean %.1f), rerolls left %d", slot, #branches,
			branches[1] and branches[1].cumulativeMean or 0, rerollsLeft))
	end

	-- final choice: every complete chain against the original map
	local chains, best = {}, nil
	for index, branch in ipairs(branches) do
		local descriptors = reversed(branch.forward)
		local finalMean = scoreAgainstSource(sourceContext, problem.rules, descriptors)
		local verdicts, letters = {}, {}
		for position, step in ipairs(branch.steps) do
			verdicts[position] = step.verdict
			letters[position] = VERDICT_LETTERS[step.verdict]
		end
		chains[index] = { forward = branch.forward, descriptors = descriptors, finalMean = finalMean, stepVerdicts = verdicts }
		log(string.format("final chain %d: %s -> mean %.1f [step verdicts %s]", index, describeSafe(descriptors),
			finalMean, table.concat(letters, ",")))
		if not best or finalMean > chains[best].finalMean then
			best = index
		end
	end

	local winner, winnerBranch = chains[best], branches[best]
	local verdict = "validated"
	for _, stepVerdict in ipairs(winner.stepVerdicts) do
		if stepVerdict == "forced" then
			verdict = "forced"
			break
		elseif stepVerdict == "mediocre" then
			verdict = "mixed"
		end
	end
	local rerolls = policy.maxRerolls - rerollsLeft
	log(string.format("chain picked (verdict %s, mean %.1f, evaluations %d, rerolls %d/%d): %s", verdict,
		winner.finalMean, evaluations, rerolls, policy.maxRerolls, describeSafe(winner.descriptors)))
	return {
		descriptors = winner.descriptors,
		forward = winner.forward,
		verdict = verdict,
		meanScore = winner.finalMean,
		stepScores = winnerBranch.steps,
		evaluations = evaluations,
		rerolls = rerolls,
		trace = trace,
		draws = draws,
		chains = chains,
	}
end

return Search

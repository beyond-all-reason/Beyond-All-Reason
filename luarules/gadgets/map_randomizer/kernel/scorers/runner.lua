-- scorers/runner.lua (module Scoring): runs the host's list of scorer rules over one scoring context and formats the
-- results as log lines. Pure Lua, no engine calls. See docs/CONTRACT.md, section "Scorers".
--
-- rules  = { { scorer = "seamStep", weight = 1, limits = { ... } }, ... }   (weight defaults to 1)
-- result = { score, measure, note } or { skipped = true, note }
-- report = { entries = { { name, weight, result }, ... in rule order }, total = weighted mean of the non-skipped
--            scores, or nil when every scorer was skipped }
--
-- A scorer never breaks the game load: an unknown name, a missing file or a runtime error becomes a skipped entry.
--
-- Scoring.runChain scores the final composite chain and, for every step, the chain without that step (leave-one-out);
-- the difference is the step's effect on each score. Scoring.formatChainReport turns that into log lines.

local Transform = include("core/chain.lua")

local Scoring = {}

-- scorer name -> file under scorers/ (a fixed list: rules can never make the runner load an arbitrary file)
local SCORER_FILES = {
	spotCount = "spot_count.lua",
	metalTotal = "metal_total.lua",
	startboxSpots = "startbox_spots.lua",
	geoCount = "geo_count.lua",
	protectedPlacement = "protected_placement.lua",
	seamStep = "seam_step.lua",
	sourceUsage = "source_usage.lua",
	warpAmount = "warp_amount.lua",
}


-- Evaluates one rule.
--   ctx: the scoring context; rule: { scorer, weight, limits }
-- Returns the scorer's result table.
local function evaluateRule(ctx, rule)
	local fileName = SCORER_FILES[rule.scorer]
	if not fileName then
		return { skipped = true, note = "unknown scorer" }
	end
	local loaded, scorer = pcall(include, "scorers/" .. fileName)
	if not loaded then
		return { skipped = true, note = "error: " .. tostring(scorer) }
	end
	local ok, result = pcall(scorer.evaluate, ctx, rule.limits or {})
	if not ok then
		return { skipped = true, note = "error: " .. tostring(result) }
	end
	if type(result) ~= "table" then
		return { skipped = true, note = "error: scorer returned no result" }
	end
	return result
end


-- Evaluation order cheap to expensive (used by opts.cheapFirst): the cheap scorers run first so that a veto stops the
-- expensive ones from running at all. Scorers with the same rank keep the order of the rules; unknown ones go last.
Scoring.costRank = {
	sourceUsage = 1, warpAmount = 2, seamStep = 3, protectedPlacement = 4, spotCount = 5, metalTotal = 5,
	startboxSpots = 5, geoCount = 4,
}
local UNKNOWN_RANK = 99

-- Which goal multiplier (see Scoring.withGoalMults) each scorer follows.
local GOAL_GROUP = { spotCount = "metal", metalTotal = "metal", startboxSpots = "metal", geoCount = "geo" }

-- Copy of a rules list in which the scorers that measure a quantity against the vanilla map aim at `mult` times that
-- quantity instead: limits.goalMult is set (the scorer's own limits are copied, never modified).
--   rules: the rules list; mults: { metal = number, geo = number } (missing / 1 / invalid = no change);
--   power: optional exponent, each multiplier is used as mult ^ power (the chain search uses 1 / steps per step)
-- The metal group is spotCount, metalTotal and startboxSpots; the geo group is geoCount.
function Scoring.withGoalMults(rules, mults, power)
	local copy = {}
	for position, rule in ipairs(rules) do
		local group = GOAL_GROUP[rule.scorer]
		local mult = group and mults and tonumber(mults[group])
		local newRule = { scorer = rule.scorer, weight = rule.weight, limits = rule.limits }
		if mult and mult > 0 and mult ~= 1 then
			local limits = {}
			for key, value in pairs(rule.limits or {}) do
				limits[key] = value
			end
			limits.goalMult = (limits.goalMult or 1) * mult ^ (power or 1)
			newRule.limits = limits
		end
		copy[position] = newRule
	end
	return copy
end


-- Copy of a rules list ordered by Scoring.costRank (stable on the original order).
local function cheapFirstOrder(rules)
	local decorated = {}
	for position, rule in ipairs(rules) do
		decorated[position] = { rule = rule, rank = Scoring.costRank[rule.scorer] or UNKNOWN_RANK, position = position }
	end
	table.sort(decorated, function(first, second)
		if first.rank ~= second.rank then
			return first.rank < second.rank
		end
		return first.position < second.position
	end)
	local ordered = {}
	for position, item in ipairs(decorated) do
		ordered[position] = item.rule
	end
	return ordered
end


-- Runs every rule in order and collects the results.
--   ctx: the scoring context (ctx.cache is created when missing); rules: list of { scorer, weight, limits }
--   opts (optional): cheapFirst = run (a copy of) the rules in Scoring.costRank order, the entries follow that order;
--                    stopBelow = number: stop running further scorers as soon as a score is below it; the report then
--                    has vetoed = { name, score } and the entries not run are absent.
-- Returns the report { entries, total, vetoed }; total is the weighted mean over the entries that ran.
function Scoring.run(ctx, rules, opts)
	ctx.cache = ctx.cache or {}
	opts = opts or {}
	local entries = {}
	local weightedSum, weightSum = 0, 0
	local vetoed
	local ruleList = rules or {}
	if opts.cheapFirst then
		ruleList = cheapFirstOrder(ruleList)
	end
	for _, rule in ipairs(ruleList) do
		local weight = tonumber(rule.weight) or 1
		local result = evaluateRule(ctx, rule)
		entries[#entries + 1] = { name = tostring(rule.scorer), weight = weight, result = result }
		if not result.skipped and type(result.score) == "number" then
			weightedSum = weightedSum + weight * result.score
			weightSum = weightSum + weight
			if opts.stopBelow and result.score < opts.stopBelow then
				vetoed = { name = tostring(rule.scorer), score = result.score }
				break
			end
		end
	end
	local total
	if weightSum > 0 then
		total = weightedSum / weightSum
	end
	return { entries = entries, total = total, vetoed = vetoed }
end


-- Runs the rules for one transform with its own fresh cache; a failure becomes a report with one skipped entry.
--   ctxBase: scoring context without transform and cache; descriptors: the steps of this transform; rules: as in run
-- Returns the report.
local function runTransform(ctxBase, descriptors, rules)
	local ok, report = pcall(function()
		local ctx = {}
		for key, value in pairs(ctxBase) do
			ctx[key] = value
		end
		ctx.transform = Transform.new(descriptors, ctxBase.mapWidth, ctxBase.mapHeight)
		ctx.cache = {}
		return Scoring.run(ctx, rules)
	end)
	if ok then
		return report
	end
	return {
		entries = { { name = "chain", weight = 1, result = { skipped = true, note = "error: " .. tostring(report) } } },
	}
end


-- Text of a descriptor list; a description failure never stops the scoring.
local function describeSafe(descriptors)
	local ok, text = pcall(Transform.describe, descriptors)
	return ok and text or "?"
end


-- Scores the final chain and, for every step, the chain WITHOUT that step (leave-one-out). The effect of a step on a
-- scorer is score with the step - score without it: negative = the step makes that score worse, positive = better.
-- That shows the incompatibilities between steps, not only how a step looks alone. A select is one step; removing the
-- only step leaves the empty chain (the identity). Every transform gets its own Transform object and a fresh
-- ctx.cache: caches are per transform and are never shared.
--   ctxBase: mapWidth, mapHeight, bandWidth, heights, metal, protected, spotCount (no transform, no cache)
--   descriptors: the chain's descriptors; rules: as in Scoring.run
-- Returns { final = { text, report },
--           steps = { { index, kind, closing (= first step), text, without = { text, report },
--                       effects = { { name, withScore, withoutScore, effect, note } ... in rule order },
--                       totalEffect } ... } }
-- An effect entry has effect = nil (and a note) when the scorer was skipped on either side.
function Scoring.runChain(ctxBase, descriptors, rules)
	local final = { text = describeSafe(descriptors), report = runTransform(ctxBase, descriptors, rules) }
	local steps = {}
	for index = 1, #descriptors do
		local rest = {}
		for other = 1, #descriptors do
			if other ~= index then
				rest[#rest + 1] = descriptors[other]
			end
		end
		local without = { text = describeSafe(rest), report = runTransform(ctxBase, rest, rules) }

		local effects = {}
		for position, entry in ipairs(final.report.entries) do
			local other = without.report.entries[position]
			local withScore = (not entry.result.skipped) and entry.result.score or nil
			local withoutScore
			if other and other.name == entry.name and not other.result.skipped then
				withoutScore = other.result.score
			end
			local item = { name = entry.name, withScore = withScore, withoutScore = withoutScore }
			if type(withScore) == "number" and type(withoutScore) == "number" then
				item.effect = withScore - withoutScore
			else
				item.note = "skipped: " .. tostring(withScore == nil and entry.result.note
					or (other and other.result.note or "no result"))
			end
			effects[#effects + 1] = item
		end

		local totalEffect
		if final.report.total and without.report.total then
			totalEffect = final.report.total - without.report.total
		end
		steps[index] = {
			index = index, kind = descriptors[index].kind, closing = index == 1,
			text = describeSafe({ descriptors[index] }), without = without, effects = effects,
			totalEffect = totalEffect,
		}
	end
	return { final = final, steps = steps }
end


-- One log line (without any tag) for a report entry: "<name padded to 19> score  72.6 | note" or
-- "<name padded to 19> skipped: note". 19 = the longest scorer name (18) plus a separating space; a longer name
-- still keeps one space.
--   entry: { name, weight, result }
function Scoring.formatLine(entry)
	local result = entry.result
	local name = string.format("%-19s", entry.name)
	if #name == #entry.name then
		name = name .. " "
	end
	if result.skipped or type(result.score) ~= "number" then
		return name .. "skipped: " .. tostring(result.note)
	end
	return name .. string.format("score %5.1f", result.score) .. " | " .. tostring(result.note or "")
end


-- The closing log line of a report: "total 71.3 over 4 scorers" (the count is that of the non-skipped scorers).
--   report: from Scoring.run
function Scoring.formatTotal(report)
	local counted = 0
	for _, entry in ipairs(report.entries) do
		if not entry.result.skipped and type(entry.result.score) == "number" then
			counted = counted + 1
		end
	end
	if not report.total then
		return string.format("total n/a over %d scorers", counted)
	end
	return string.format("total %.1f over %d scorers", report.total, counted)
end


-- Ordered log lines (without any tag) of a Scoring.runChain result: the FINAL block ("FINAL chain (n steps): <text>",
-- one indented line per scorer, an indented total), then one block per step showing its effect on the chain (chain
-- without it -> with it), and one summary line with the worst effect of each step (the closing step excluded).
--   chainReport: from Scoring.runChain
function Scoring.formatChainReport(chainReport)
	local lines = {}
	local stepCount = #chainReport.steps
	lines[#lines + 1] = string.format("FINAL chain (%d steps): %s", stepCount, chainReport.final.text)
	for _, entry in ipairs(chainReport.final.report.entries) do
		lines[#lines + 1] = "  " .. Scoring.formatLine(entry)
	end
	lines[#lines + 1] = "  " .. Scoring.formatTotal(chainReport.final.report)

	local hurts = {}
	for _, step in ipairs(chainReport.steps) do
		lines[#lines + 1] = string.format(
			"step %d/%d %s: effect on the chain (chain without it -> with it; negative = it makes the score worse)%s",
			step.index, stepCount, step.text,
			step.closing and " [closing symmetry: required, shown for reference]" or ""
		)
		local worst
		for _, item in ipairs(step.effects) do
			local name = string.format("%-19s", item.name)
			if #name == #item.name then
				name = name .. " "
			end
			if item.effect then
				lines[#lines + 1] = "  " .. name .. string.format("%5.1f -> %5.1f  effect %+.1f", item.withoutScore, item.withScore, item.effect)
				if item.effect < -5 and (not worst or item.effect < worst.effect) then
					worst = item
				end
			else
				lines[#lines + 1] = "  " .. name .. tostring(item.note)
			end
		end
		local withTotal, withoutTotal = chainReport.final.report.total, step.without.report.total
		if step.totalEffect then
			lines[#lines + 1] = string.format("  total %5.1f -> %5.1f  effect %+.1f", withoutTotal, withTotal, step.totalEffect)
		else
			lines[#lines + 1] = "  total n/a"
		end
		if worst and not step.closing then
			hurts[#hurts + 1] = string.format("step %d %s hurts %s by %.1f", step.index, tostring(step.kind), worst.name, -worst.effect)
		end
	end
	if #hurts > 0 then
		lines[#lines + 1] = "worst effects: " .. table.concat(hurts, ", ")
	else
		lines[#lines + 1] = "no step hurts any score by more than 5 points"
	end
	return lines
end


-- Text form of a result's measure for verbose logs: "key=value, ..." with sorted keys and %.4g numbers.
--   measure: { name = number, ... } (may be nil)
function Scoring.measureText(measure)
	local keys = {}
	for key in pairs(measure or {}) do
		keys[#keys + 1] = key
	end
	table.sort(keys, function(first, second)
		return tostring(first) < tostring(second)
	end)
	local parts = {}
	for _, key in ipairs(keys) do
		local value = measure[key]
		if type(value) == "number" then
			parts[#parts + 1] = tostring(key) .. "=" .. string.format("%.4g", value)
		else
			parts[#parts + 1] = tostring(key) .. "=" .. tostring(value)
		end
	end
	return table.concat(parts, ", ")
end

return Scoring

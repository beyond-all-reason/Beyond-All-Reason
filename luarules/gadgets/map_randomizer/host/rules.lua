-- Map Randomizer scoring rules (human-owned: edit freely, plain Lua).
--
-- After the gadget has chosen the symmetry chain for a game it measures the final combined chain with six scores and
-- prints them to the infolog (every line starts with "[Map Randomizer] score"). To show what each transform step does to
-- the chain it also scores the chain WITHOUT that step and prints the difference: the effect of the step on every
-- score (negative = the step makes that score worse, positive = better). The scores:
--
--   spotCount           how many metal spots the new map shows, compared with the vanilla map
--   startboxSpots       how many metal spots the new start boxes hold, compared with the vanilla start boxes
--   geoCount            how many geothermal vents the new map shows, compared with the vanilla map
--
-- The metal and geo scores aim at the vanilla quantity times a multiplier (lobby options mr_metal_mult and
-- mr_geo_mult, default 1): the multiplier only moves the goal of those scores (spotCount, metalTotal, startboxSpots:
-- metal; geoCount: geo), so the search favours chains that lean towards it. Nothing is added or removed by it.
--   protectedPlacement  are all shown copies of metal spots / geo vents inside the map border, and how much
--                       terraforming each one needs to blend into its surroundings
--   seamStep            how much of the length of the hard seams has (nearly) the same height on both sides
--   sourceUsage         how much of the original map's area the new map actually shows
--   warpAmount          how warped (stretched, sheared) and torn apart the new map is compared with the original
--
-- Every score runs from 0 to 100. 100 = like the vanilla map / perfect, 0 = as bad as it gets.
-- The total is the weighted average of the scores that could be computed.
--
-- The scores of the final chain are printed for information. The SAME scorers are also what the chain search below
-- uses to build the chain (see "search"); to switch a scorer off for both, delete its line (or put "--" in front of
-- it). The order of the lines is the order of the printed lines. Set verbose = true to also print the raw measured
-- numbers behind each score (of the final chain and of every chain without one step).
--
-- HOW THE CHAIN IS BUILT (the "search" table below)
--
-- A map is changed by a chain of transforms (mirror, rotation, tiling...) of 1 to 4 steps; the LAST one is a closing
-- symmetry that makes the map symmetric. The chain is built one step at a time, in the order the steps are applied
-- to the original map, and the closing symmetry is drawn last. Every step draws a random transform of some TYPE
-- (reflect, rotate, tile...; for the closing symmetry: central, vertical, horizontal, diagonal) and scores it, with
-- all the scorers below, against the map that the earlier steps made:
--
--   * VETO: if any single score of the candidate is below `veto`, it is thrown away and the step is REROLLED with
--     the same type (new random parameters). Cheap scorers run first, so a veto is also the cheapest outcome.
--   * MEDIOCRE: no veto, but the mean score (weighted mean of the scores, weights from the rules above) is below
--     `accept`. The candidate is kept as a possible branch AND the step is rerolled with the same type.
--   * VALID: mean >= `accept`. The step stops rerolling: the valid candidate continues, and the mediocre candidates
--     kept so far for this step are dropped.
--   * After `rerollsPerType` rerolls of the same type on one step, the next reroll also draws a NEW type (and the
--     count starts over for it).
--   * All rerolls of the whole search together are capped by `maxRerolls`; the first draw of a step is free. When
--     the rerolls are spent, every remaining step gets exactly one draw per branch (no rerolls).
--   * A step that ends without a valid candidate continues with all its mediocre candidates as branches (at most
--     `maxBranches` branches are carried to the next step, the best ones). If every draw of the step was vetoed
--     it takes its last draw anyway, even if bad ("forced"), so the game always gets a map.
--   * Several branches share the rerolls step by step: all branches finish step 1 before step 2 starts, the best
--     branch being served first.
--   * In the end every complete chain is scored as a WHOLE against the original map, with all the scorers above and
--     no veto. The chain with the highest mean wins.
-- The same seed always gives the same chain (the search uses only the seed, the map data and these numbers).

return {
	rules = {
		-- No limits: the score is 100 when the spot count equals the vanilla count and falls with the difference.
		-- weight: how much this score counts in the total (2 = twice as much as a weight of 1; 0 = print only).
		{ scorer = "spotCount", weight = 1, limits = {} },

		-- No limits. Counts the metal spots inside the start boxes: 100 when the new start boxes show as many as the
		-- vanilla ones. The score is ((count - difference) / count) squared, times 100, so it falls faster the
		-- more the count is off (10% off = 81, 30% off = 49, 50% off = 25). Skipped on maps without start boxes.
		{ scorer = "startboxSpots", weight = 1, limits = {} },

		-- No limits: 100 when the vents shown equal the goal (vanilla count x mr_geo_mult) and falls with the
		-- difference. Skipped on maps without geo vents.
		{ scorer = "geoCount", weight = 1, limits = {} },

		{
			scorer = "protectedPlacement",
			weight = 1,
			limits = {
				-- Height lift (in elmos) a redrawn spot or vent may need before its score starts to drop.
				-- Raising it forgives more terraforming; lowering it makes the score stricter.
				okLift = 15,
				-- Height lift (in elmos) at which a spot or vent counts as fully bad (0 points).
				-- Raising it makes the score more tolerant of big cliffs around copies; lowering it is stricter.
				badLift = 120,
			},
		},

		{
			scorer = "seamStep",
			weight = 1,
			limits = {
				-- Two neighbouring points of the new map count as cut apart by a seam when the places they show are
				-- more than this many times the grid spacing apart in the original map.
				-- Raising it only counts wider cuts as seams.
				jumpFactor = 3,
				-- Largest height difference (in elmos) between the two sides of a seam that still counts as
				-- "matching". The score is the share of the seam's length that matches (100 = the whole seam).
				-- Raising it forgives bigger steps; lowering it is stricter. No seam at all = 100.
				maxDelta = 30,
			},
		},

		{
			scorer = "sourceUsage",
			weight = 1,
			limits = {
				-- Share (0..1) of the original map's area the new map should show. 0.5 = half of it.
				-- The score is 100 at this share and drops the further the real share is from it.
				-- Used for the final-chain printout; the chain search takes its targets from
				-- usageTargetStep / usageTargetClosing in "search" below instead.
				target = 0.5,
				-- Distance in elmos between the sample points used to measure it.
				-- Smaller = more exact but slower to compute; larger = faster but rougher.
				sampleStep = 64,
				-- Edge length in elmos of the squares the original map is divided into for counting what was shown.
				-- Smaller = finer grained result; larger = smoother, less sensitive to small gaps.
				binSize = 256,
			},
		},

		{
			scorer = "warpAmount",
			weight = 1,
			limits = {
				-- Distance in elmos between the points of the grid the new map is sampled on.
				-- Smaller = more exact but slower to compute; larger = faster but rougher.
				sampleStep = 64,
				-- Two neighbouring sample points count as "torn apart" when the places they show are more than this
				-- many times the sample step apart in the original map. Raising it only counts wider tears.
				jumpFactor = 3,
				-- Total length of all tears, measured in average map sizes (width + height) / 2, up to which
				-- the tearing costs nothing. A straight cut across a map is about 1 to 1.4.
				okTear = 1.5,
				-- Total tear length, in map sizes, at which tearing costs the full penalty.
				-- Raising it is more tolerant of many cuts; lowering it is stricter.
				badTear = 6,
				-- Stretch (longest over shortest direction of the local distortion; 1 = none, a pure mirror, turn
				-- or uniform zoom) up to which a spot of the map counts as undistorted.
				okRatio = 1.15,
				-- Stretch at which a spot of the map counts as fully distorted.
				-- Raising it forgives stronger distortion; lowering it is stricter.
				badRatio = 2.5,
				-- Share (0..1) of the score that depends on stretching; the rest depends on tearing.
				-- 0.5 = both count the same, 1 = only stretching, 0 = only tearing.
				stretchWeight = 0.5,
			},
		},
	},

	-- The numbers of the chain search (explained at the top). Load-time cost: every evaluation is one scoring run of
	-- the scorers above on one candidate, roughly 0.2 to 0.5 seconds on a big map (a vetoed candidate is cheaper,
	-- it stops at the first low score).
	search = {
		-- A candidate with any single score below this (0..100) is discarded at once and the step is rerolled.
		-- Raising it rejects more candidates (safer maps, more rerolls spent); lowering it lets weak
		-- candidates through. 0 = never veto.
		veto = 10,
		-- A candidate whose mean score is at least this (0..100) is good enough: the step is valid and stops
		-- rerolling. Raising it demands better steps (the rerolls are spent more often, more mediocre branches);
		-- lowering it ends steps sooner with more ordinary chains.
		accept = 70,
		-- Total number of rerolls the whole search may spend (the first draw of each step is free). It bounds the
		-- load time: every evaluation is a scoring run of roughly 0.2-0.5 s on a big map, so 10 rerolls add up to
		-- about 2 to 5 seconds on top of the first draws. Raising it explores more; lowering it loads faster but
		-- takes weaker chains more often.
		maxRerolls = 10,
		-- How many rerolls of the SAME transform type one step may use before the next reroll draws a new type as
		-- well. Raising it keeps trying new parameters of a type that was nearly good; lowering it changes type sooner.
		rerollsPerType = 3,
		-- Safety cap on the alternative partial chains (branches) carried from step to step: the best ones by
		-- their step scores are kept. Every branch ends as a complete chain that is scored once more at the end,
		-- so this also bounds the final scoring time.
		maxBranches = 6,
		-- Share (0..1) of the ORIGINAL map's area the chain should show after an ordinary step (not the last).
		-- 1.0 = intermediate steps should not lose any of the original map. Lowering it tolerates steps that
		-- cut parts of the map away early.
		usageTargetStep = 1.0,
		-- The same for the closing symmetry, the last step. A closing symmetry (a mirror or rotation) can
		-- only show about half of the original map, so 0.5. Change it only if you change the closing steps.
		usageTargetClosing = 0.5,
		-- Out-of-bounds "repeat" (a step wrapping around the map edge instead of mirroring at it). Off for now: a wrap
		-- makes a hard seam that hurt the maps. true = each axis of each step flips a coin between mirror and repeat
		-- (the seam scorers then judge it).
		edgeRepeat = false,
	},

	-- true = also print the raw measured numbers behind every score ("[Map Randomizer] score detail ...").
	verbose = false,

	-- Terrain finishing (not part of the chain search).
	terrain = {
		-- Mirroring a hillside leaves a V-shaped fold: the heights match but the slope flips, a razor-sharp valley or
		-- ridge line (the closing symmetry axis, a mirror at the map edge, a tile edge...). Within this many elmos of
		-- such a fold the heights are smoothed (a symmetric smoothing, so the map stays exactly symmetric; metal
		-- spots and geo vents keep their shape) and the map's detail normal texture fades out so the smoothed terrain
		-- is lit smoothly too. Narrow = the fold is rounded but the terrain around it is left alone; wider = a
		-- softer ridge or valley and more lost detail next to the fold. 0 = off (sharp folds as before).
		creaseWidth = 96,
	},
}

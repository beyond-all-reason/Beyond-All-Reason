-- front.lua -------------------------------------------------------------------
-- How far from home the builders of a team go for wrecks: on their own up to a line, beyond it only behind the army. Metal
-- spots have no such line.

---@param ai SimpleAIContext
return function(ai)
	-- Strength of the own waves near a field, for each strength known there, that opens it in spite of known enemies.
	-- math.huge = no field beside known enemies.
	local COVER_FOR_ENEMIES = 2

	local min, max, distance2d, math_huge = math.min, math.max, math.distance2d, math.huge
	local allyTeamOf, levelOf = ai.allyTeamOf, ai.levelOf
	local IsSafe, IsMarked, ThreatAt, CoverAt = ai.IsSafe, ai.IsMarked, ai.ThreatAt, ai.CoverAt
	local BaseOf, EnemyStarts = ai.BaseOf, ai.EnemyStarts

	-- 0 at the nearest base of the side, 1 at the nearest place where the enemy should have started.
	local function PositionOf(teamID, x, z)
		local home, enemy = math_huge, math_huge ---@type number, number
		ai.queriesLeft = ai.queriesLeft - 1
		for _, allyID in ipairs(Spring.GetTeamList(allyTeamOf[teamID]) or {}) do
			local base = BaseOf(allyID)
			home = min(home, distance2d(x, z, base.x, base.z))
		end
		for _, start in ipairs(EnemyStarts(teamID)) do
			enemy = min(enemy, distance2d(x, z, start.x, start.z))
		end
		return home / max(home + enemy, 1)
	end

	-- With the dial `cover` also where allied units hold the place.
	function ai.IsFieldOpen(teamID, x, z)
		local level, isSafe = levelOf[teamID], IsSafe(x, z, teamID)
		local isOpen = isSafe and (level.front >= 1 or PositionOf(teamID, x, z) <= level.front)
		if isOpen or (level.cover > 0 and ai.IsCovered(x, z, teamID)) then
			return true
		elseif isSafe then
			return CoverAt(teamID, x, z) > 0
		end
		local cover = IsMarked(x, z, teamID) and 0 or CoverAt(teamID, x, z)
		return cover > 0 and cover >= COVER_FOR_ENEMIES * ThreatAt(teamID, x, z)
	end
end

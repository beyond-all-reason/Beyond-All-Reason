-- front.lua -------------------------------------------------------------------
-- How far from home the builders of a team go for wrecks.

---@param ai SimpleAIContext
return function(ai)
	local IsSafe = ai.IsSafe

	function ai.IsFieldOpen(teamID, x, z)
		return IsSafe(x, z, teamID)
	end
end

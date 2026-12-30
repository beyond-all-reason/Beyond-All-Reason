-- repair.lua ------------------------------------------------------------------
-- Damaged army units that go home until they are healed. None does yet.

---@param ai SimpleAIContext
return function(ai)
	local BaseOf = ai.BaseOf

	function ai.RepairPlace(teamID)
		local base = BaseOf(teamID)
		return base.x, base.z
	end

	-- At each visit to an army unit. Returns true while the unit is away for its repair, so that it gets no other order.
	function ai.SendToRepair()
		return false
	end
end

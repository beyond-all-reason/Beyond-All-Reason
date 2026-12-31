-- cooperation.lua -------------------------------------------------------------
-- How the teams of a side get to tech level 2 together: one of them builds the factory, the others pay a share, and it gives
-- each of them a constructor. The dials `fund` and `gift` tell who takes part.

---@param ai SimpleAIContext
return function(ai)
	---@class SimpleAIAdvancedPlan of a side, in ai.advancedPlans
	---@field makers integer[] teamIDs of those that build a factory, one for so many teams of the side
	---@field since integer frame in which they were chosen
	---@field given table<integer, true?> teamIDs that got their constructor

	-- Round 5, open: what follows answers as if no team took part, and nobody calls it yet.
	function ai.Cooperate() end

	function ai.LeaveCooperation() end

	function ai.AdvancedTeamOf()
		return nil
	end

	function ai.MayOrderArmy()
		return true
	end

	function ai.IsFunding()
		return false
	end

	function ai.ReceivedIncome()
		return 0
	end

	-- "Yes" means that nobody gives it a constructor.
	function ai.HasAdvanced()
		return true
	end

	function ai.NextReceiver()
		return nil
	end

	function ai.HandOver()
		return false
	end
end

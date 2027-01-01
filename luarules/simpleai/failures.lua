-- failures.lua ----------------------------------------------------------------
-- Where builders can get to, and what the teams of a side remember about the places where one failed.

---@param ai SimpleAIContext
return function(ai)
	-- Round 6, open: every place will do.
	function ai.CanStandNear()
		return true
	end

	-- Round 6, open: nothing is remembered.
	function ai.LogFailure() end

	-- Round 6, open: no place is closed.
	function ai.IsClosed()
		return false
	end
end

-- blocks.lua ------------------------------------------------------------------
-- Buildings of one type side by side: the blocks of a team, team.blocks, and their free places. No type has one yet.

---@param ai SimpleAIContext
return function(ai)
	-- Where in a block of the team the builder can place the building, nil when none has room for it.
	function ai.BlockPlace()
		return nil
	end

	-- Remembers a rectangle, given by its centre, for more buildings of the type.
	function ai.StartBlock() end
end

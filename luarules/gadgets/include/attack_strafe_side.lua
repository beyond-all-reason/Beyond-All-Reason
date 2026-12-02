-- This file is part of Beyond All Reason (GPL v2 or later).
-- Assign both sides without advancing the shared simulation RNG.
return function(unitID)
	return unitID % 2 == 1
end

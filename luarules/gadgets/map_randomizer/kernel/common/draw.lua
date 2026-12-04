-- Unit draws: how a transform's maker turns plain numbers in [0, 1) into parameters.
--
-- A maker is a pure function of its draws: make(take, mapWidth, mapHeight, bandWidth) -> descriptor. The core (never the
-- maker) fills a list of `draws` numbers from the PRNG and wraps it in a reader; the maker calls take() once per draw,
-- always in the same order and ALWAYS all of them (a draw that a branch does not use is still taken), so the number of
-- draws is fixed per transform and changing one maker cannot shift the random stream of any other.
-- The mapping helpers use the same formulas as Prng:range / :int / :chance / :pick / :weighted.

local floor = math.floor

local Draw = {}

-- u in [0, 1) -> float in [a, b)
function Draw.range(u, a, b)
	return a + (b - a) * u
end

-- u in [0, 1) -> integer in [a, b]
function Draw.int(u, a, b)
	return a + floor(u * (b - a + 1))
end

-- u in [0, 1) -> true with probability p
function Draw.chance(u, p)
	return u < p
end

-- u in [0, 1) -> one uniformly chosen element of a non-empty list
function Draw.pick(u, list)
	return list[Draw.int(u, 1, #list)]
end

-- u in [0, 1) -> the value of one { value, weight } pair, chosen proportionally to its weight
function Draw.weighted(u, entries)
	local totalWeight = 0
	for i = 1, #entries do
		totalWeight = totalWeight + entries[i][2]
	end
	local remaining = u * totalWeight
	for i = 1, #entries do
		remaining = remaining - entries[i][2]
		if remaining < 0 then
			return entries[i][1]
		end
	end
	return entries[#entries][1]
end

-- A reader over a list of draws: take() returns the next one. Reading past the end is an error (a maker that needs more
-- draws than it declares), and reader.count / reader.size let a test check that it took exactly all of them.
local Reader = {}
Reader.__index = Reader
Reader.__call = function(self)
	local index = self.count + 1
	local value = self.list[index]
	if value == nil then
		error("maker took more draws than the " .. self.size .. " it declares", 2)
	end
	self.count = index
	return value
end

function Draw.reader(list)
	return setmetatable({ list = list, count = 0, size = #list }, Reader)
end

return Draw

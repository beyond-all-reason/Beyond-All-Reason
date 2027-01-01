-- failures.lua ----------------------------------------------------------------
-- Where builders can get to, and what the teams of a side remember about the places where one failed.

---@param ai SimpleAIContext
return function(ai)
	-- A builder that works on a place stands on it, or in one of eight directions at SHARE of its reach, which the engine
	-- measures with the height and up to the RADIUS of the building. SPOTS = false: every place will do. After so many
	-- places KEPT the answers are worked out again.
	local REACH = { SPOTS = true, SHARE = 0.8, RADIUS = 24, KEPT = 4000 }
	local STANDS = {
		{ 0, 0 },
		{ 1, 0 },
		{ -1, 0 },
		{ 0, 1 },
		{ 0, -1 },
		{ 0.7, 0.7 },
		{ 0.7, -0.7 },
		{ -0.7, 0.7 },
		{ -0.7, -0.7 },
	}

	-- A failure closes the CELL around its place for so many FRAMES, each later one for twice as long as the last, up to MOST.
	-- After as long without one the count begins again. FRAMES = 0: nothing is remembered. Within OWN_BASE of its base a team
	-- does not mind that an ally did not get there, as a cliff can part the bases.
	local FAIL = { FRAMES = 1800, MOST = 28800, CELL = 256, OWN_BASE = 1500 } ---@type table<string, integer>

	local WADE_DEPTH = 12 -- LAND_MAX_DEPTH of targets.lua, while builders on land stand in up to 20

	local floor, max = math.floor, math.max

	local spGetGroundHeight = Spring.GetGroundHeight
	local spTestMoveOrder = Spring.TestMoveOrder

	local moveKindOf, allyTeamOf = ai.moveKindOf, ai.allyTeamOf
	local GroundOf, IsReachable = ai.GroundOf, ai.IsReachable

	---@class SimpleAIStands whether a type can stand at each of STANDS around a place, by their index, nil = not asked yet
	---@field height number of the ground when it was asked, as map_waterlevel.lua moves that
	---@field [integer] boolean?

	local standsOf, keptPlaces = {}, 0 ---@type table<integer, table<integer, SimpleAIStands?>?>, integer by unitDefID and place

	---@return SimpleAIStands
	local function StandsAt(unitDefID, x, z)
		local key, height = floor(x / 16) * 4096 + floor(z / 16), spGetGroundHeight(x, z)
		local places = standsOf[unitDefID] or {}
		local stands = places[key]
		if not stands or stands.height ~= height then
			if keptPlaces >= REACH.KEPT then
				standsOf, keptPlaces, places = {}, 0, {}
			end
			stands = { height = height }
			standsOf[unitDefID], places[key], keptPlaces = places, stands, keptPlaces + 1
		end
		return stands
	end

	-- Whether no deep water parts two places where the type can stand. IsReachable takes no goal at WADE_DEPTH, good for an army.
	local function IsSameSide(ground, x, z, toX, toZ)
		return ground ~= "land"
			or IsReachable(ground, x, z, toX, toZ)
			or IsReachable(ground, toX, toZ, x, z)
			or max(spGetGroundHeight(x, z), spGetGroundHeight(toX, toZ)) <= -WADE_DEPTH
	end

	-- Tests the ground only, also where the team does not see it, so call it outside of Look: inside the engine refuses all
	-- that is out of sight. It knows steep ground, but no way to the place.
	function ai.CanStandNear(unitDefID, x, z, reach, fromX, fromZ)
		local kind = moveKindOf[unitDefID]
		if not REACH.SPOTS or not kind or kind == "air" then
			return true
		end
		local stands, ground = StandsAt(unitDefID, x, z), GroundOf(unitDefID)
		local floats, most = kind == "hover" or kind == "ship", (reach + REACH.RADIUS) ^ 2
		for i, stand in ipairs(STANDS) do
			local dx, dz = stand[1] * REACH.SHARE * reach, stand[2] * REACH.SHARE * reach
			if stands[i] == nil then
				ai.queriesLeft = ai.queriesLeft - (i == 2 and 1 or 0) -- to look all around takes as long as a query
				local y = spGetGroundHeight(x + dx, z + dz)
				local dy = floats and 0 or y - stands.height
				stands[i] = dx * dx + dy * dy + dz * dz <= most
					and spTestMoveOrder(unitDefID, x + dx, y, z + dz, 0, 0, 0, true, false)
			end
			if stands[i] and not (fromX and fromZ and not IsSameSide(ground, fromX, fromZ, x + dx, z + dz)) then
				return true
			end
		end
		return false
	end

	---@alias SimpleAIFailureNote { ends: integer, frames: integer, byTeam: table<integer, true?> }

	-- allyTeamID -> kind of movement or unitDefID of a building -> cell -> what failed there
	local failures = {} ---@type table<integer, table<string|integer, table<integer, SimpleAIFailureNote?>?>?>

	local function CellOf(x, z)
		return floor(x / FAIL.CELL) * 1024 + floor(z / FAIL.CELL)
	end

	local function KeyOf(unitDefID, cause)
		return cause == "room" and unitDefID or moveKindOf[unitDefID]
	end

	function ai.LogFailure(teamID, unitDefID, x, z, cause)
		local key, now = KeyOf(unitDefID, cause), ai.slotFrame
		if FAIL.FRAMES <= 0 or not key or key == "air" then -- aircraft get everywhere
			return
		end
		local allyTeamID, cell = allyTeamOf[teamID], CellOf(x, z)
		failures[allyTeamID] = failures[allyTeamID] or {}
		local cells = failures[allyTeamID][key] or {}
		failures[allyTeamID][key] = cells
		local last, frames = cells[cell], FAIL.FRAMES ---@type SimpleAIFailureNote?, integer
		if last and now < last.ends then
			last.byTeam[teamID] = true -- another one that was on its way already
			return
		elseif last and now - last.ends < FAIL.MOST then
			frames = math.min(2 * last.frames, FAIL.MOST)
		end
		cells[cell] = { ends = now + frames, frames = frames, byTeam = { [teamID] = true } }
	end

	local function IsOwnBase(teamID, x, z)
		local base = ai.BaseOf(teamID)
		return math.distance2d(x, z, base.x, base.z) <= FAIL.OWN_BASE
	end

	function ai.IsClosed(teamID, unitDefID, x, z, cause)
		local side = failures[allyTeamOf[teamID]]
		local cells = side and side[KeyOf(unitDefID, cause)]
		local last = cells and cells[CellOf(x, z)]
		if not last or ai.slotFrame >= last.ends then
			return false
		end
		return cause == "room" or last.byTeam[teamID] or not IsOwnBase(teamID, x, z)
	end
end

---
--- The player input lock, held by source as GG.GamePause holds a pause: input stays locked until
--- every source has let go.
---

-- The Player Input Lock widget follows this game rules param on every client.
local INPUT_LOCK_PARAM = "playerInputLock"

local sources = {} ---@type table<string, true?>

Spring.SetGameRulesParam(INPUT_LOCK_PARAM, 0)

---@param source string
local function lock(source)
	if next(sources) == nil then
		Spring.SetGameRulesParam(INPUT_LOCK_PARAM, 1)
	end
	sources[source] = true
end

---@param source string
local function unlock(source)
	if sources[source] == nil then
		return
	end
	sources[source] = nil
	if next(sources) == nil then
		Spring.SetGameRulesParam(INPUT_LOCK_PARAM, 0)
	end
end

return {
	Lock = lock,
	Unlock = unlock,
}

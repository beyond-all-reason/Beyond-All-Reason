function widget:GetInfo()
	return {
		name = "Map Randomizer water",
		desc = "Reloads the water renderer once the Map Randomizer has changed the heightmap",
		author = "Doo",
		date = "2026",
		layer = 1000000,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Map Randomizer water widget
--
-- The water renderers (bump-mapped water above all) build their coast data from the heightmap when they are created.
-- After the gadget has remapped the heights the water must be created again: "water 0" drops the current renderer,
-- "water <type>" builds the user's one again from the new heights.
--
-- The type is the user's own: the engine keeps the active renderer in the config key "Water" (0 basic, 1 reflective,
-- 2 reflective + refractive, 3 dynamic, 4 bump-mapped) and rewrites it at every switch, so it is read once, before the
-- first command. Basic water (0) keeps nothing from the heightmap: nothing to reload.
--------------------------------------------------------------------------------

-- Off unless the lobby option mr_mode is on: then this widget is not loaded at all.
do
	local root = "luarules/gadgets/map_randomizer/host/"
	local ok, enabled = pcall(function()
		return VFS.Include(root .. "options.lua")({ root = root })().enabled
	end)
	if not (ok and enabled) then
		return false
	end
end

local PARAM_HEIGHTS = "maprand_heights" -- set to 1 by the gadget when the heightmap is final
local SETTLE_UPDATES = 2 -- updates to wait after that, so the ground has taken the new heights
local GIVE_UP_FRAME = 120 -- the gadget never publishes when it did not run (e.g. a map shipping its own copy)

local settled = 0

function widget:Update()
	if Spring.GetGameRulesParam(PARAM_HEIGHTS) ~= 1 then
		if Spring.GetGameFrame() > GIVE_UP_FRAME then
			widgetHandler:RemoveWidget()
		end
		return
	end
	settled = settled + 1
	if settled < SETTLE_UPDATES then
		return
	end

	local waterType = Spring.GetConfigInt("Water", 1)
	if waterType > 0 then
		Spring.SendCommands("water 0")
		Spring.SendCommands("water " .. waterType)
		Spring.Echo("[Map Randomizer] water widget: water " .. waterType .. " reloaded for the new heights")
	end
	widgetHandler:RemoveWidget()
end

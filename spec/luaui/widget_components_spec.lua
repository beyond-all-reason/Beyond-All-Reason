-- Tripwire: a game widget that draws on the screen names its interface component in GetInfo, or a hide of
-- the interface (widgetHandler:HideAllComponents) leaves it on screen. Windows register with
-- RegisterModalWindow and never hide. A new widget that is no panel goes in the list it fits.
-- RmlUi widgets are not covered: hiding does not reach their documents.
-- Missions can name exactly the components that widgets declare (UIComponents in parameter_types.lua).

local MissionSpecEnv = require("mission_api.spec_helper")
local lfs = require("lfs")

local WIDGETS_DIRECTORY = "luaui/Widgets"
local MODULES_DIRECTORY = "modules"

local NO_PANEL = {
	-- the player needs them whatever is hidden
	["gui_pausescreen.lua"] = true,
	["gui_vote_interface.lua"] = true,
	-- gone once the game starts, or there only after it, when nothing is hidden
	["gui_awards.lua"] = true,
	["gui_game_type_info.lua"] = true,
	["gui_pregameui.lua"] = true,
	["gui_pregameui_draft.lua"] = true,
	["map_start_position_suggestions.lua"] = true,
	["map_startbox.lua"] = true,
	-- marks and labels at units, at map positions or at the cursor
	["cmd_share_unit.lua"] = true,
	["cmd_tractor_load.lua"] = true,
	["gui_point_tracker.lua"] = true,
	["gui_prospector.lua"] = true,
	["gui_reclaiminfo.lua"] = true,
	["gui_selectionbox.lua"] = true,
	["gui_show_orders.lua"] = true,
	["unit_share_tracker.lua"] = true,
	-- DrawScreen used for rendering work, or to draw for other widgets
	["gfx_airjets_gl4.lua"] = true,
	["gfx_deferred_rendering_GL4.lua"] = true,
	["gfx_distortion_gl4.lua"] = true,
	["gfx_guishader.lua"] = true,
	["gfx_unit_stencil_gl4.lua"] = true,
	["gfx_volumetric_clouds.lua"] = true,
	["gui_attackrange_gl4.lua"] = true,
	["gui_cache_icons.lua"] = true,
	["gui_defenserange_gl4.lua"] = true,
	["gui_infolos.lua"] = true,
	["gui_los_view_gl4.lua"] = true,
	["gui_metalspots.lua"] = true,
	["gui_sensor_ranges_los.lua"] = true,
	["gui_tooltip.lua"] = true,
	-- developer and map editing tools
	["cmd_decal_capture.lua"] = true,
	["cmd_feature_placer.lua"] = true,
	["cmd_grass_brush.lua"] = true,
	["cmd_metal_brush.lua"] = true,
	["cmd_terraform_brush.lua"] = true,
	["cmd_terraform_brush_capture.lua"] = true,
	["cmd_unit_placer.lua"] = true,
	["dbg_frame_grapher.lua"] = true,
	["dbg_gpu_profiler.lua"] = true,
	["dbg_jitter_timer.lua"] = true,
	["dbg_profiler_histograms.lua"] = true,
	["dbg_quadtree_atlas_tester.lua"] = true,
	["dbg_widget_profiler.lua"] = true,
}

local NEVER_HIDDEN = "replaybuttons"

---@return string[] names of the widgets that draw on the screen, without a component and not as a window
---@return string[] components the declared ones
local function scanWidgets()
	local found, components = {}, {}

	local function scan(directory, depth)
		for name in lfs.dir(directory) do
			local path = directory .. "/" .. name
			if name:match("%.lua$") then
				local source = VFS.LoadFile(path) ---@as string
				for component in source:gmatch('\n%s*component = "([^"]+)"') do
					components[component] = true
				end
				if
					source:find("widget[.:]DrawScreen%f[%W]")
					and not source:find("\n%s*component = ")
					and not source:find("RegisterModalWindow(", 1, true)
				then
					found[#found + 1] = name
				end
			elseif depth == 0 and not name:find("^%.") and lfs.attributes(path, "mode") == "directory" then
				scan(path, depth + 1)
			end
		end
	end

	scan(WIDGETS_DIRECTORY, 0)
	for module in lfs.dir(MODULES_DIRECTORY) do
		local directory = MODULES_DIRECTORY .. "/" .. module .. "/widgets"
		if lfs.attributes(directory, "mode") == "directory" then
			scan(directory, 0)
		end
	end
	table.sort(found)
	return found, table.sortedKeys(components)
end

describe("widgets that draw on the screen", function()
	local withoutComponent, components = scanWidgets()

	it("name their component, or are listed as no panel", function()
		assert.are.same(table.sortedKeys(NO_PANEL), withoutComponent)
	end)

	it("declare the components a mission can name", function()
		local env = MissionSpecEnv.new()
		local parameterTypes = MissionSpecEnv.include(env, "luarules/mission_api/parameter_types.lua")
		local expected = table.toSet(parameterTypes.EnumSets.UIComponents)
		expected[NEVER_HIDDEN] = true

		assert.are.same(table.sortedKeys(expected), components)
	end)
end)

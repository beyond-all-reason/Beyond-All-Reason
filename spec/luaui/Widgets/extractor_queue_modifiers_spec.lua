local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Extractor build queue modifiers", function()
	---@type table<string, any>
	local env
	local sent
	local selected
	local builders = { 11, 12 }
	local moveQueue = { 90, 10 }
	local insertID = 1

	local function loadWidget(name)
		env.widget = {}
		SpecEnv.include(env, "luaui/Widgets/" .. name .. ".lua")
		env.widget:Initialize()
	end

	before_each(function()
		sent, selected = {}, { 11 }
		env = SpecEnv.new({
			UnitDefs = {
				[1] = { extractsMetal = 0, buildOptions = { 2 } },
				[2] = { extractsMetal = 0.001, buildOptions = {} },
			},
			CMD = {
				STOP = 0,
				INSERT = 1,
				MOVE = 10,
				PATROL = 15,
				FIGHT = 16,
				ATTACK = 20,
				GUARD = 25,
				REPAIR = 40,
				LOAD_UNITS = 75,
				UNLOAD_UNITS = 80,
				UNLOAD_UNIT = 81,
				RECLAIM = 90,
				MANUALFIRE = 105,
				RESTORE = 110,
				RESURRECT = 125,
				CAPTURE = 130,
				OPT_RIGHT = 16,
				OPT_SHIFT = 32,
				OPT_CTRL = 64,
				OPT_ALT = 128,
			},
			WG = {},
			widgetHandler = {
				AddAction = function(_, _, handler, _, types)
					if types == "p" then
						handler(nil, nil, { "prepend_between" })
					end
				end,
			},
			Spring = {
				IsReplay = function()
					return false
				end,
				GetGameFrame = function()
					return 0
				end,
				GetSpectatingState = function()
					return false
				end,
				GetLocalTeamID = function()
					return 0
				end,
				GetTeamUnits = function()
					return builders
				end,
				GetSelectedUnits = function()
					return selected
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitPosition = function()
					return 120, 0, 100
				end,
				GetUnitCommandCount = function()
					return #moveQueue
				end,
				GetUnitCurrentCommand = function(_, i)
					return 10, 0, i, moveQueue[i], 0, 100
				end,
				GetModKeyState = function()
					return false, false, true, true
				end,
				GiveOrderToUnit = function(id, cmd, params, options)
					sent[#sent + 1] = { id, cmd, params, options }
				end,
				GiveOrderToUnitArray = function(ids, cmd, params, options)
					for _, id in ipairs(ids) do
						sent[#sent + 1] = { id, cmd, params, options }
					end
				end,
			},
		})
		loadWidget("cmd_commandinsert")
	end)

	it("inserts an explicit builder order at the shortest detour", function()
		assert.is_true(
			env.WG.CommandInsert.GiveOrders(
				-2,
				{ 50, 0, 100, 0 },
				{ shift = true },
				{ { units = { 12 }, orders = { { 50, 0, 100, 0 } } } }
			)
		)
		assert.same({ { 12, insertID, { 1, -2, 32, 50, 0, 100, 0 }, { "alt" } } }, sent)
	end)

	it("appends a move past the end of the queue", function()
		env.widget:CommandNotify(10, { 5, 0, 100 }, { shift = true })
		assert.same({ { 11, 10, { 5, 0, 100 }, { "shift" } } }, sent)
	end)

	it("inserts a single extractor between movement orders", function()
		loadWidget("api_resource_spot_builder")
		local api = env.WG.resource_spot_builder ---@type table<string, function>
		api.ApplyPreviewCmds({ { 2, 50, 0, 100, 0 } }, api.GetMexConstructors(), true, true)
		assert.same({ { 11, insertID, { 1, -2, 32, 50, 0, 100, 0 }, { "alt" } } }, sent)
	end)

	it("keeps an ordered area block together when inserting between movement orders", function()
		loadWidget("api_resource_spot_builder")
		local api = env.WG.resource_spot_builder ---@type table<string, function>
		api.ApplyPreviewCmds({ { 2, 60, 0, 100, 0 }, { 2, 40, 0, 100, 0 } }, api.GetMexConstructors(), true, true)
		assert.same({
			{ 11, insertID, { 1, -2, 32, 60, 0, 100, 0 }, { "alt" } },
			{ 11, insertID, { 2, -2, 32, 40, 0, 100, 0 }, { "alt" } },
		}, sent)
	end)

	it("appends a block when returning from the last extractor would be a longer detour", function()
		loadWidget("api_resource_spot_builder")
		local api = env.WG.resource_spot_builder ---@type table<string, function>
		api.ApplyPreviewCmds({ { 2, 15, 0, 100, 0 }, { 2, 100, 0, 100, 0 } }, api.GetMexConstructors(), true, true)
		assert.same({
			{ 11, -2, { 15, 0, 100, 0 }, { "shift" } },
			{ 11, -2, { 100, 0, 100, 0 }, { "shift" } },
		}, sent)
	end)

	it("inserts the individual order for each builder without invoking Build Split", function()
		selected = builders
		env.WG.build_split = {
			isActive = function()
				return true
			end,
			trySplitExtractorOrders = function()
				error("Quick Build must not call Build Split")
			end,
		}
		loadWidget("api_resource_spot_builder")
		local api = env.WG.resource_spot_builder ---@type table<string, function>
		api.ApplyPreviewCmds({ { 2, 50, 0, 100, 0 } }, api.GetMexConstructors(), true, true)
		assert.same({
			{ 11, insertID, { 1, -2, 32, 50, 0, 100, 0 }, { "alt" } },
			{ 12, insertID, { 1, -2, 32, 50, 0, 100, 0 }, { "alt" } },
		}, sent)
	end)

	it("only splits Area Mex orders across multiple selected constructors", function()
		local spots = { { x = 100, y = 0, z = 100, worth = 1 }, { x = 150, y = 0, z = 100, worth = 1 } }
		local constructors = { [11] = { building = { -2 } }, [12] = { building = { -2 } } }
		local splitOrders, orders = {}, {}
		env.GameCMD.AREA_MEX = 30100
		env.Game.squareSize, env.Game.extractorRadius = 8, 80
		env.UnitDefs[1].buildDistance = 0
		env.UnitDefs[2].buildeeBuildRadius = 0
		env.UnitDefs[2].xsize, env.UnitDefs[2].zsize = 2, 2
		env.Spring.GetBuildFacing = function()
			return 0
		end
		env.WG.resource_spot_finder = { metalSpotsList = spots }
		env.WG.resource_spot_builder = {
			GetMexConstructors = function()
				return constructors
			end,
			GetMexBuildings = function()
				return { [2] = 1 }
			end,
			GetBestExtractorFromBuilders = function()
				return 2
			end,
			SpotHasExtractorQueued = function()
				return false
			end,
			PreviewExtractorCommand = function(pos)
				return { 2, pos[1], 0, pos[3], 0, 1 }
			end,
			GetExtractorBuildOptions = function(spot)
				return { spot }, 1
			end,
			ApplyPreviewCmds = function(cmds, _, shift, insertInRoute)
				orders = { #cmds, shift, insertInRoute }
			end,
		}
		env.WG.build_split = {
			isActive = function()
				return true
			end,
			trySplitExtractorOrders = function(ids, buildings)
				splitOrders = { ids, buildings[1].position[1], buildings[2].position[1] }
				return true
			end,
		}
		loadWidget("cmd_area_mex")
		local params = { 100, 0, 100, 80 }
		env.widget:SelectionChanged({ 11 })
		env.widget:CommandNotify(30100, params, { shift = true })
		assert.same({}, splitOrders)
		assert.same({ 2, true, true }, orders)
		orders = {}
		env.widget:SelectionChanged(builders)
		env.widget:CommandNotify(30100, params, { shift = true })
		assert.same({ builders, 100, 150 }, splitOrders)
		assert.same({}, orders)
	end)
end)

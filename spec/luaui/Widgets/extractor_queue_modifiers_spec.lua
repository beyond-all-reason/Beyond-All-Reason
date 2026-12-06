local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Extractor build queue modifiers", function()
	---@type table<string, any>
	local env
	local sent, splitOrders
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
		sent, splitOrders, selected = {}, {}, { 11 }
		local function empty() end
		env = SpecEnv.new({
			UnitDefs = {
				[1] = { extractsMetal = 0, buildOptions = { 2 } },
				[2] = { extractsMetal = 0.001, buildOptions = {} },
			},
			CMD = { INSERT = insertID, MOVE = 10, OPT_SHIFT = 32 },
			WG = {
				api_build_orders = {
					getBuilderInfo = function(id)
						return { unitID = id, unitDefID = 1, side = "arm" }
					end,
					canBuild = function()
						return true
					end,
					splitBuildOrders = function(builderInfos, buildings, options)
						local builderIDs = {}
						for i, builder in ipairs(builderInfos) do
							builderIDs[i] = builder.unitID
						end
						splitOrders = { builderIDs, buildings, options }
					end,
				},
			},
			widgetHandler = {
				AddAction = function(_, action, handler, data, types)
					if types == "p" then
						if action == "commandinsert" then
							handler(nil, nil, { "prepend_between" })
						else
							handler(nil, nil, nil, data)
						end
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
				SetActiveCommand = empty,
			},
		})
		loadWidget("cmd_commandinsert")
		loadWidget("cmd_buildsplit")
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

	it("passes an area to Build Split for multiple capable builders", function()
		selected = builders
		loadWidget("api_resource_spot_builder")
		local api = env.WG.resource_spot_builder ---@type table<string, function>
		api.ApplyPreviewCmds({ { 2, 60, 0, 100, 0 }, { 2, 40, 0, 100, 0 } }, api.GetMexConstructors(), true, true)
		assert.same({
			{ 11, 12 },
			{
				{ unitDefID = 2, position = { 60, 0, 100 }, facing = 0 },
				{ unitDefID = 2, position = { 40, 0, 100 }, facing = 0 },
			},
			{ "shift" },
		}, splitOrders)
		assert.same({}, sent)
	end)
end)

local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local RealUnitDefs = require("spec/support/real_unit_defs")

describe("Quick Build right-click matrix", function()
	local defs = {} ---@type table<integer, table<string, any>>
	local ids = {} ---@type table<string, integer?>

	setup(function()
		local raw = RealUnitDefs.byName({ experimentallegionfaction = true })
		-- The game loader returns names. LuaUI sees numeric build options and camelCase fields.
		for name, def in pairs(raw) do
			defs[#defs + 1] = {
				name = name,
				buildOptions = {},
				customParams = def.customParams,
				extractsMetal = def.extractsmetal or 0,
				energyMake = def.energymake or 0,
			}
			ids[name] = #defs
		end
		for _, def in ipairs(defs) do
			for i, name in ipairs(raw[def.name].buildOptions or {}) do
				def.buildOptions[i] = ids[name]
			end
		end
	end)

	---@param builders string[]
	---@param target string?
	---@param expected table?
	---@param blocked table<string, boolean>?
	local function checkClick(builders, target, expected, blocked)
		local selected = {} ---@type integer[]
		local units = {} ---@type table<integer, integer>
		local orders = {} ---@type table<integer, integer[]>
		for i, name in ipairs(builders) do
			selected[i] = i
			units[i] = assert(ids[name], name)
		end
		local targetID = #selected + 1
		if target then
			units[targetID] = assert(ids[target], target)
		end
		local spot =
			{ x = 100, y = 0, z = 100, isMex = not target or not defs[units[targetID]].customParams.geothermal }
		---@param id integer
		local function fits(id)
			return not blocked or not blocked[defs[id].name]
		end
		local function team()
			return 1
		end
		local function zero()
			return 0
		end
		local function yes()
			return true
		end
		local function no()
			return false
		end
		local function selection()
			return selected
		end
		local function position()
			return spot.x, spot.y, spot.z
		end
		local api = {} ---@type table<string, any>
		local quick = {} ---@type table<string, any>
		local env = SpecEnv.new({
			widget = api,
			widgetHandler = { ModalAllows = yes, IsMouseOwner = yes },
			UnitDefs = defs,
			Game = { extractorRadius = 80 },
			WG = {
				DrawUnitShapeGL4 = yes,
				StopDrawUnitShapeGL4 = function() end,
				resource_spot_finder = {
					allMetalSpots = {},
					GetClosestMexSpot = function()
						return spot
					end,
					GetClosestGeoSpot = function()
						if not spot.isMex then
							return spot
						end
					end,
					GetBuildingPositions = function(_, id)
						return fits(id) and { spot } or {}
					end,
				},
			},
			Spring = {
				GetSelectedUnits = selection,
				GetTeamUnits = selection,
				GetUnitDefID = function(id)
					return units[id]
				end,
				GetGameFrame = function()
					return 100
				end,
				GetLocalTeamID = team,
				GetUnitTeam = team,
				AreTeamsAllied = yes,
				GetUnitIsBeingBuilt = no,
				GetUnitsInCylinder = function()
					return target and { targetID } or {}
				end,
				GetUnitCommandCount = zero,
				GetBuildFacing = zero,
				GetConfigInt = function(_, default)
					return default
				end,
				GetGroundHeight = zero,
				GetUnitPosition = position,
				Pos2BuildPos = position,
				GetMouseState = function()
					return 100, 100
				end,
				GetModKeyState = function()
					return false, false, false, false
				end,
				GetActiveCommand = function() end,
				IsAboveMiniMap = no,
				SetMouseCursor = function() end,
				TraceScreenRay = function(_, _, ground)
					if target and not ground then
						return "unit", targetID
					end
					return "ground", { position() }
				end,
				TestBuildOrder = function(id)
					return fits(id) and 2 or 0
				end,
				GiveOrderToUnit = function(id, cmd, params)
					orders[id] = { cmd, params[1] }
				end,
				GiveOrderToUnitArray = function(group, cmd)
					for _, id in ipairs(group) do
						orders[id] = { cmd }
					end
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/api_resource_spot_builder.lua")
		api:Initialize()
		env.widget = quick
		SpecEnv.include(env, "luaui/Widgets/cmd_quick_build_extractor.lua")
		quick:Initialize()
		quick:SelectionChanged(selected)
		quick:Update(1)
		local preview = env.WG.QuickBuildExtractor.GetPreviewCommand()
		assert.equal(expected and expected[1], preview and defs[preview[1]].name)
		assert.equal(expected ~= nil, quick:MousePress(100, 100, 3))
		assert.same({}, orders)
		assert.equal(expected ~= nil, quick:MouseRelease(100, 100, 3))
		local wanted = {} ---@type table<integer, number[]>
		if expected then
			local main = expected[2] or 1
			local buildID = assert(ids[expected[1]], expected[1])
			for i, builder in ipairs(builders) do
				if builder == builders[main] then
					wanted[i] = { -buildID }
				elseif not expected.skipGuard then
					wanted[i] = { CMD.GUARD, main }
				end
			end
		end
		assert.same(wanted, orders)
	end

	-- Target, T1 bot action, T2 bot action. Missing actions leave Guard/Repair to the engine.
	local matrix = {
		{ "armmex", nil, "armmoho" },
		{ "armamex", nil, "armmoho" },
		{ "armmoho" },
		{ "cormex", nil, "cormoho" },
		{ "corexp", nil, "cormoho" },
		{ "cormoho" },
		{ "cormexp" },
		{ "legmex", nil, "legmoho" },
		{ "legmoho" },
		{ "legmohoconct" }, -- The visible turret of the completed Advanced Metal Fortifier.
		{ "armgeo", nil, "armageo" },
		{ "armgmm" },
		{ "armageo" },
		{ "corgeo", nil, "corageo" },
		{ "corbhmth" },
		{ "corageo" },
		{ "leggeo", nil, "legageo" },
		{ "legrampart" },
		{ "legageo" },
	}
	for _, row in ipairs(matrix) do
		for tier, suffix in ipairs({ "ck", "ack" }) do
			local target = row[1]
			local builder = target:sub(1, 3) .. suffix
			local action = row[tier + 1]
			it(builder .. " on " .. target, function()
				checkClick({ builder }, target, action and { action })
			end)
		end
	end

	-- Selected units in order, target (nil for an empty spot), {build, builder index}, blocked placement.
	local combinations = {
		{ { "armck", "armack" }, "armmex", { "armmoho", 2 } },
		{ { "armack", "armck" }, "armmex", { "armmoho", 1 } },
		{ { "corck", "corack" }, "cormex", { "cormoho", 2 } },
		{ { "corack", "corck" }, "cormex", { "cormoho", 1 } },
		{ { "armack", "armck" }, "armmex", nil, { armmoho = true } },
		{ { "corck", "corack" }, "cormoho" },
		{ { "armck", "corck" }, "legmex" },
		{ { "corack", "legack" }, "armmoho" },
		{ { "corack", "armack" }, "armgmm" },
		{ { "armack", "legack" }, "corbhmth" },
		{ { "legack", "corack" }, "legrampart" },
		{ { "corack", "corck" }, "cormex", nil, { cormoho = true, cormexp = true } },
		{ { "corck", "corack" }, "cormex", { "cormexp", 2 }, { cormoho = true } },
		{ { "legack", "legck" }, "legmex", { "legmohocon", 1 }, { legmoho = true } },
		{ { "legck", "legack" }, "leggeo", { "legageo", 2 } },
	}
	for _, row in ipairs(combinations) do
		it(table.concat(row[1], " + ") .. " on " .. row[2] .. (row[4] and " with blocked upgrade" or ""), function()
			checkClick(row[1], row[2], row[3], row[4])
		end)
	end

	-- Naval engineer, advanced construction sub, basic mex, underwater T2 mex, T1 and T2 geos.
	local navy = {
		{ "armmls", "armacsub", "armmex", "armuwmme", "armuwgeo", "armuwageo" },
		{ "cormls", "coracsub", "cormex", "coruwmme", "coruwgeo", "coruwageo" },
		{ "leganavyengineer", "leganavyconsub", "legmex", "leganavalmex", "leguwgeo", "leganavaladvgeo" },
	}
	for _, faction in ipairs(navy) do
		local engineer, sub, mex, advancedMex, geo, advancedGeo = unpack(faction)
		local onLand = { [advancedMex] = true }
		local cases = {
			{ "engineer on empty land", { engineer }, nil, { mex }, onLand },
			{ "sub on empty land", { sub }, nil, nil, onLand },
			{ "engineers first on empty land", { engineer, engineer, sub }, nil, { mex, 1 }, onLand },
			{ "sub first on empty land", { sub, engineer, engineer }, nil, { mex, 2 }, onLand },
			{ "mixed on occupied land", { engineer, sub }, mex, nil, onLand },
			{ "sub first on occupied land", { sub, engineer, engineer }, mex, nil, onLand },
			{ "mixed on empty water", { engineer, engineer, sub }, nil, { advancedMex, 3 } },
			{ "sub on empty water", { sub }, nil, { advancedMex } },
			{ "engineer on underwater mex", { engineer }, mex },
			{ "sub on underwater mex", { sub }, mex, { advancedMex } },
			{ "engineers first on underwater mex", { engineer, engineer, sub }, mex, { advancedMex, 3 } },
			{ "sub first on underwater mex", { sub, engineer, engineer }, mex, { advancedMex, 1 } },
			{ "mixed on underwater T2 mex", { engineer, sub }, advancedMex },
			{ "mixed on underwater T1 geo", { engineer, sub }, geo, { advancedGeo, 2, skipGuard = true } },
			{ "mixed on underwater T2 geo", { sub, engineer }, advancedGeo },
		}
		for _, row in ipairs(cases) do
			it(sub .. " / " .. engineer .. " " .. row[1], function()
				checkClick(row[2], row[3], row[4], row[5])
			end)
		end
	end
end)

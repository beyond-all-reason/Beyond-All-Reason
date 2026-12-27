local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local function noop() end
local function returns(...)
	local values = { ... }
	return function()
		return unpack(values)
	end
end

describe("Pregame command queues", function()
	---@type any, any, any, any, any, any
	local env, rules, units, orders, players, selection
	local function setupQueue(coop)
		rules, units, orders, selection = { startUnit = 1 }, {}, {}, {}
		players = { [0] = { team = 0 }, [1] = { team = 0 } }
		local nextID = 100
		local function create(def, x, _, z, _, team, _, _, id)
			nextID = nextID + 1
			id = id or nextID
			assert.is_nil(units[id])
			units[id] = { def = def, x = x, z = z, team = team, queue = {} }
			return id
		end
		env = SpecEnv.new({
			gadget = {},
			widget = {},
			WG = {},
			GG = { playerStartingUnits = { [0] = 1, [1] = 1 } },
			UnitDefNames = { armcom = { id = 1 }, corcom = { id = 2 }, legcom = { id = 5 }, dummycom = { id = 9 } },
			UnitDefs = {
				{ name = "armcom", buildOptions = { 3 } },
				{ name = "corcom", buildOptions = { 4 } },
				{ name = "armmex" },
				{ name = "cormex" },
			},
			Game = { mapSizeX = 4096, mapSizeZ = 4096 },
			CMDTYPE = { ICON_MODE = 5 },
			CMD = { ANY = -1, INSERT = 1, REMOVE = 2, PATROL = 15, OPT_SHIFT = 32, OPT_INTERNAL = 8, OPT_ALT = 128 },
			gadgetHandler = {
				IsSyncedCode = returns(true),
				RegisterAllowCommand = noop,
				RemoveGadget = noop,
				CreatePregameUnit = function(_, def, team, id)
					return create(def, 0, 0, 0, 0, team, false, false, id)
				end,
			},
			widgetHandler = { RemoveWidget = noop },
			SendToUnsynced = noop,
			includes = {
				["luaui/Include/blueprint_substitution/logic.lua"] = {
					getSideFromUnitName = function(name)
						return name:sub(1, 3)
					end,
					getEquivalentUnitDefID = function(_, side)
						return side == "cor" and 4 or 3
					end,
				},
				["luarules/gadgets/include/startbox_utilities.lua"] = {},
				["common/lib_startpoint_guesser.lua"] = {},
			},
			Spring = {
				GetGameFrame = returns(0),
				GetGroundHeight = returns(10),
				GetModOptions = returns({ coop = coop }),
				GetPlayerList = returns({ 0, 1 }),
				GetMyPlayerID = returns(0),
				GetMyTeamID = returns(0),
				GetPlayerInfo = function(id)
					local p = players[id]
					return "player", not p.loading, p.spec, p.team, 0
				end,
				GetTeamRulesParam = function(_, key)
					return rules[key]
				end,
				SetTeamRulesParam = function(team, key, value)
					if team == 0 then
						rules[key] = value
					end
				end,
				GetUnitRulesParam = function(id, key)
					return units[id][key]
				end,
				SetUnitRulesParam = function(id, key, value)
					units[id][key] = value
				end,
				GetUnitDefID = function(id)
					return units[id].def
				end,
				SetUnitPosition = function(id, x, _, z)
					units[id].x, units[id].z = x, z
				end,
				GetUnitPosition = function(id)
					return units[id].x, 0, units[id].z
				end,
				SetUnitDrawCommandQueueOrigin = function(id, show)
					units[id].origin = show
				end,
				SetUnitStorage = function(_, storage)
					assert.same({ metal = 0, energy = 0 }, storage)
				end,
				SetUnitBlocking = noop,
				SetUnitNoDraw = noop,
				SetUnitNoMinimap = noop,
				CreateUnit = create,
				DestroyUnit = function(id, _, _, _, immediate)
					assert.is_true(immediate)
					if env.widget.UnitDestroyed then
						env.widget:UnitDestroyed(id)
					end
					units[id] = nil
				end,
				GetUnitCommands = function(id)
					return units[id].queue
				end,
				GiveOrderToUnit = function(id, cmd, params, options)
					orders[#orders + 1] = { id, cmd, params, options }
				end,
				GiveOrderArrayToUnit = function(id, commands)
					for _, c in ipairs(commands) do
						orders[#orders + 1] = { id, unpack(c) }
					end
				end,
				ValidUnitID = function(id)
					return units[id] ~= nil
				end,
				SelectUnitArray = function(ids)
					selection = ids
				end,
				GetSelectedUnitsCount = function()
					return #selection
				end,
				GetSpectatingState = returns(false),
				GetActiveCommand = noop,
				SendLuaRulesMsg = function(msg)
					env.gadget:RecvLuaMsg(msg, 0)
				end,
			},
		})
		env.Game.Commands = SpecEnv.include(env, "modules/commands.lua")
		if coop then
			SpecEnv.include(env, "luarules/gadgets/game_coop_II.lua")
			env.coop, env.gadget = env.gadget, {}
			env.GG.coopStartPoints[1] = { 1200, 0, 1300 }
		end
		SpecEnv.include(env, "luarules/gadgets/game_pregame_queue.lua")
		env.gadget:Initialize()
		assert.is_nil(next(units))
		env.gadget:GamePreload()
		return rules.pregameQueue_0, rules.pregameQueue_1
	end

	local function order(id, x)
		return { id = id, params = { x, 10, 900 }, options = { coded = 32 } }
	end

	it("keeps both coop queues until their respective spawners run", function()
		local first, second = setupQueue(true)
		assert.are_not.equal(first, second)
		assert.is_false(units[first].origin)
		assert.is_true(units[second].origin)
		assert.is_false(env.gadget:AllowCommand(second, 1, 0, 10, {}, {}, 0, 0, true, false))
		units[first].queue = { order(10, 800) }
		units[second].queue = { order(-3, 500), order(10, 900) }
		env.GG.playerStartingUnits[1] = 2
		env.GG.CreatePregameStartUnit(0, 1, 500, 10, 600, 0, 0)
		env.gadget:GameStart()
		assert.is_true(env.coop:GetInfo().layer < env.gadget:GetInfo().layer)
		env.coop:GameFrame(0)
		env.gadget:GameFrame(0)
		assert.same({ first, second }, { rules.pregameQueueTarget_0, rules.pregameQueueTarget_1 })
		assert.same({ first, 1, { -1, 10, 32, 800, 10, 900 }, 128 }, orders[1])
		assert.same({ second, 1, { -1, -4, 32, 500, 10, 900 }, 128 }, orders[2])
		assert.same({ second, 1, { -1, 10, 32, 900, 10, 900 }, 128 }, orders[3])
		assert.same({ -2, -2 }, { rules.pregameUnitsProduced, rules.pregameUnitsDied })
	end)

	it("retains a shared queue across a team change and removes the last spectator's proxy", function()
		local a, b = setupQueue(false)
		assert.equal(a, b)
		players[0].team = 2
		env.gadget:PlayerChanged(0)
		assert.equal(-1, rules.pregameQueue_0)
		assert.is_table(units[b])
		players[1].spec = true
		env.gadget:PlayerChanged(1)
		assert.is_nil(units[b])
		players[1].spec = false
		env.gadget:RecvLuaMsg("pregameQueueRefresh", 1)
		assert.is_table(units[rules.pregameQueue_1])
	end)

	it("inserts A B A by index and translates late builds without accepting stale tags", function()
		local id = setupQueue(false)
		local generation = units[id].pregame_generation
		units[id].queue = { order(10, 800), order(10, 1300), order(10, 800) }
		rules.startUnit = 2
		env.GG.RefreshPregameQueue(0)
		for i, x in ipairs({ 800, 1300, 800 }) do
			assert.same({ id, 1, { -1, 10, 32, x, 10, 900 }, 128 }, orders[i])
		end
		local function canRemove(player)
			return env.gadget:AllowCommand(id, 2, 0, 2, { 8 }, {}, 0, player, true, false)
		end
		local ack = "pregameQueueAck:" .. id .. ":"
		env.gadget:RecvLuaMsg(ack .. generation, 0)
		assert.is_false(canRemove(0))
		assert.is_false(
			env.gadget:AllowCommand(
				id,
				2,
				0,
				-3,
				{ 800, 10, 900 },
				{ coded = 32 },
				5,
				0,
				true,
				false,
				{ alt = true, coded = 128 }
			)
		)
		assert.same({ id, 1, { 5, -4, 32, 800, 10, 900 }, 128 }, orders[4])
		env.gadget:RecvLuaMsg(ack .. units[id].pregame_generation, 0)
		assert.is_true(canRemove(0))
		assert.is_false(canRemove(1))
	end)

	it("replaces only the off-map patrol origin at first placement", function()
		local id = setupQueue(true)
		units[id].queue =
			{ { id = 15, tag = 7, params = { -32768, 0, -32768 }, options = { coded = 0 } }, order(15, 900) }
		env.GG.RefreshPregameQueue(0, 500, 600)
		env.GG.RefreshPregameQueue(0, 700, 800)
		assert.is_true(units[id].origin)
		assert.same({ { id, 2, { 7 }, 0 }, { id, 1, { 0, 15, 0, 500, 10, 600 }, 128 } }, orders)
	end)

	it("restores selection and edits only generated builds alongside WAIT and target orders", function()
		local id = setupQueue(true)
		SpecEnv.include(env, "luaui/Widgets/gui_pregame_queue.lua")
		env.widget:Initialize()
		env.widget:Update(0)
		selection = {}
		env.widget:Update(0)
		assert.same({ id }, selection)
		env.GG.RefreshPregameQueue(0, 500, 600)
		local api = env.WG.pregameQueue
		assert.same({ 500, 600, 1 }, { api.getStart() })
		local build = order(-3, 800)
		build.tag, build.options.internal = 9, true
		units[id].queue = { { id = 5, params = {} }, { id = 25, params = { 123 } }, build, order(-3, 400) }
		local builds = api.getBuildQueue()
		assert.equal(2, #builds)
		assert.is_true(builds[1].quickStartGenerated)
		env.gadget:RecvLuaMsg("pregameClearSuggestions", 1)
		assert.equal(0, #orders)
		api.setSuggestions(builds)
		assert.same({ id, 2, { 9 }, 0 }, orders[1])
		assert.same({ id, 1, { -1, -3, 40, 800, 10, 900, 0 }, 128 }, orders[2])
		assert.equal(2, #orders)
		env.Spring.GetSpectatingState = returns(true)
		env.widget:Update(0)
		assert.same({}, selection)
	end)
end)

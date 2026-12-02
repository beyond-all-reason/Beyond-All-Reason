local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local GADGET_PATH = "luarules/gadgets/api_mission_interface_events.lua"

-- The gadget in unsynced code, or what its file returns in synced code.
local function load(world, synced)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return synced == true
			end,
			RemoveGadget = function()
				world.removed = true
			end,
		},
		Spring = {
			GetGameRulesParam = function(name)
				return world.rulesParams[name]
			end,
			GetSpectatingState = function()
				return world.spectating
			end,
			SendLuaRulesMsg = function(message)
				world.luaRulesMessages[#world.luaRulesMessages + 1] = message
			end,
		},
	})
	local returned = SpecEnv.include(env, GADGET_PATH)
	if synced then
		return returned
	end
	env.gadget:Initialize()
	return env.gadget
end

describe("api_mission_interface_events", function()
	local world ---@type table

	before_each(function()
		world = { rulesParams = {}, spectating = false, removed = false, luaRulesMessages = {} }
	end)

	it("does not load in synced code", function()
		assert.is_false(load(world, true))
	end)

	it("removes itself when the mission waits for no interface event", function()
		load(world)
		assert.is_true(world.removed)
	end)

	it("sends an event of a kind the mission waits for", function()
		world.rulesParams.missionInterfaceEvents = "click,hotkey"
		local gadget = load(world)
		gadget:InterfaceEvent("click", "buildmenu.unit.armmex", 1)
		gadget:InterfaceEvent("hotkey", "group set 1")
		assert.is_false(world.removed)
		assert.are.same({
			"MissionInterfaceEvent:click:buildmenu.unit.armmex",
			"MissionInterfaceEvent:hotkey:group set 1",
		}, world.luaRulesMessages)
	end)

	it("sends no event of a kind the mission does not wait for", function()
		world.rulesParams.missionInterfaceEvents = "hotkey"
		local gadget = load(world)
		gadget:InterfaceEvent("click", "buildmenu.unit.armmex", 1)
		gadget:InterfaceEvent("hover", "buildmenu.unit.armmex")
		assert.are.same({}, world.luaRulesMessages)
	end)

	it("sends nothing for a spectator", function()
		world.rulesParams.missionInterfaceEvents = "click"
		world.spectating = true
		local gadget = load(world)
		gadget:InterfaceEvent("click", "buildmenu.unit.armmex", 1)
		assert.are.same({}, world.luaRulesMessages)
	end)
end)

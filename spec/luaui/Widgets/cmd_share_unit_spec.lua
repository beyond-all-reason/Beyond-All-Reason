local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SHARE_UNIT = 30102
local INSERT = 1
local MOVE = 10

describe("Share Unit Command", function()
	local widget ---@type table<string, any>
	local queues ---@type table<integer, table[]>
	local callIns ---@type table<string, boolean>
	local sent ---@type table[]
	local sounds ---@type string[]
	---@type any, any, any, any
	local myTeam, teams, spectating, queueReads

	local function start()
		widget = {}
		local env = SpecEnv.new({
			widget = widget,
			WG = {
				fonts = {
					getFont = function() end,
				},
			},
			gl = setmetatable({}, {
				__index = function()
					return function() end
				end,
			}),
			GL = {},
			BAR = {
				I18N = function(key)
					return key
				end,
			},
			CMD = { INSERT = INSERT },
			GameCMD = { SHARE_UNIT = SHARE_UNIT },
			Game = { maxUnits = 32000 },
			widgetHandler = {
				RegisterUnitCommand = function() end,
				UpdateWidgetCallIn = function(_, name)
					callIns[name] = true
				end,
				RemoveWidgetCallIn = function(_, name)
					callIns[name] = nil
				end,
			},
			Spring = {
				Echo = function() end,
				GetLocalTeamID = function()
					return myTeam
				end,
				GetTeamAllyTeamID = function(teamID)
					return teamID == 2 and 1 or 0
				end,
				GetGaiaTeamID = function()
					return 9
				end,
				GetTeamList = function()
					return teams
				end,
				GetSpectatingState = function()
					return spectating
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetConfigFloat = function()
					return 1
				end,
				GetSelectedUnits = function()
					return { 1, 2 }
				end,
				GetUnitTeam = function(unitID)
					return unitID >= 20 and 2 or unitID >= 10 and 1 or 0
				end,
				GetUnitsInCylinder = function(x)
					return x == 100 and { 1, 10, 11 } or {}
				end,
				TraceScreenRay = function() end, -- off screen
				WorldToScreenCoords = function()
					return -500, -500
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local cmd = (queues[unitID] or {})[index]
					if cmd then
						return cmd.id, 0, index, unpack(cmd.params)
					end
				end,
				GetUnitCommands = function(unitID)
					queueReads = queueReads + 1
					return queues[unitID]
				end,
				GiveOrderToUnitArray = function(...)
					sent[#sent + 1] = { ... }
				end,
				PlaySoundFile = function(name)
					sounds[#sounds + 1] = name
				end,
			},
		})
		callIns = {
			SelectionChanged = true,
			UnitCommand = true,
			CommandNotify = true,
			DrawWorld = true,
			DrawScreen = true,
			DrawScreenPost = true,
			Update = true,
		}
		SpecEnv.include(env, "luaui/Widgets/cmd_share_unit.lua")
		widget:Initialize()
	end

	before_each(function()
		queues, sent, sounds = {}, {}, {}
		myTeam, teams, spectating, queueReads = 0, { 0, 1, 9 }, false, 0
	end)

	it("reads no queue and has no Update while no selected unit has a share order", function()
		queues[1] = { { id = MOVE, params = { 1, 2, 3 } } }
		start()
		assert.is_nil(callIns.Update)
		widget:SelectionChanged({ 1, 2 })
		widget:UnitCommand(1, 1, 0, INSERT, { 0, MOVE, 0, 1, 2, 3 })
		assert.is_nil(callIns.Update)
		assert.equal(0, queueReads)
	end)

	it("follows a unit from the order until its queue no longer holds it", function()
		start()
		for _, order in ipairs({ { SHARE_UNIT, { 1 } }, { INSERT, { 0, SHARE_UNIT, 0, 1 } } }) do
			widget:UnitCommand(1, 1, 0, order[1], order[2])
			queues[1] = { { id = SHARE_UNIT, params = { 1 } } }
			assert.is_true(callIns.Update)
			widget:Update(0)
			assert.is_true(callIns.Update)
			queues[1] = {}
			widget:Update(1)
			assert.is_nil(callIns.Update)
		end
	end)

	it("finds an order the unit had before it was selected, and drops it with the selection", function()
		queues[5] = { { id = MOVE, params = { 1, 2, 3 } }, { id = SHARE_UNIT, params = { 1, 1 } } }
		start()
		widget:SelectionChanged({ 5 })
		assert.is_true(callIns.Update)
		widget:SelectionChanged({ 1 })
		widget:Update(1)
		assert.is_nil(callIns.Update)
	end)

	it("runs nothing for a player without allies, until spectating", function()
		teams = { 0, 9 }
		start()
		assert.same({}, callIns)
		spectating = true
		widget:PlayerChanged()
		assert.is_true(callIns.SelectionChanged and callIns.DrawWorld and callIns.UnitCommand)
	end)

	it("looks for allies of the team the player is moved to", function()
		start()
		myTeam, teams = 2, { 2 }
		widget:PlayerChanged()
		assert.same({}, callIns)
	end)

	it("shares at a spot outside the view, and says so when nobody is there", function()
		start()
		assert.is_true(widget:CommandNotify(SHARE_UNIT, { 100, 0, 100 }, {}))
		assert.same({ { { 1, 2 }, SHARE_UNIT, { 1 }, {} } }, sent)
		assert.is_true(widget:CommandNotify(SHARE_UNIT, { 900, 0, 900 }, {}))
		assert.is_true(widget:CommandNotify(SHARE_UNIT, { 20 }, {}))
		assert.equal(1, #sent)
		assert.same({ "beep4", "FailedCommand", "FailedCommand" }, sounds)
	end)
end)

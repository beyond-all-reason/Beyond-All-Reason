local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Vote interface", function()
	---@type any, any, any, any, any, any, any
	local widget, players, hidden, quitShowing, commands, buttons, now

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	local function load(playerList, guishader)
		widget, players, hidden, quitShowing, commands, buttons, now = {}, playerList, false, false, {}, 0, 100
		local font = setmetatable({ GetTextWidth = nilOr(1) }, { __index = nilOr(noop) })
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { RemoveCallIn = noop },
			LOG = { DEPRECATED = "deprecated" },
			WG = {
				guishader = guishader,
				fonts = { getFont = nilOr(font) },
				topbar = {
					GetPosition = nilOr({ 0, 1040, 1920, 1080 }),
					showingQuit = function()
						return quitShowing
					end,
				},
				FlowUI = {
					elementMargin = 4,
					elementPadding = 4,
					elementCorner = 4,
					Draw = {
						RectRound = noop,
						Element = noop,
						Button = function()
							buttons = buttons + 1
						end,
					},
				},
			},
			BAR = {
				I18N = function(key)
					return key
				end,
				Utilities = { Color = { ToString = nilOr("") } },
			},
			os = {
				clock = function()
					return now
				end,
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
			},
			gl = {
				CreateList = function(draw)
					buttons = 0
					draw()
					return 1
				end,
				DeleteList = noop,
				CallList = noop,
				Color = noop,
			},
			Spring = {
				GetMouseState = function()
					return 0, 0
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetConfigFloat = nilOr(1),
				GetLocalPlayerID = nilOr(0),
				GetPlayerList = function()
					local ids = {}
					for i = 1, #players do
						ids[i] = i - 1
					end
					return ids
				end,
				GetPlayerInfo = function(playerID)
					local player = players[playerID + 1]
					return player.name, true, false, playerID, player.allyTeam
				end,
				GetTeamColor = function()
					return 1, 1, 1
				end,
				IsReplay = nilOr(false),
				IsGUIHidden = function()
					return hidden
				end,
				SendCommands = function(command)
					commands[#commands + 1] = command
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_vote_interface.lua")
		widget:Initialize()
	end

	local function callVote(name)
		widget:AddConsoleLine(
			"> [teh]cluster1[00] * " .. name .. ' called a vote for command "set map x" [!vote y, !vote n, !vote b]'
		)
	end

	it("shows the buttons of a vote called while the last one's window is still open", function()
		load({ { name = "me", allyTeam = 0 }, { name = "mate", allyTeam = 0 } })
		callVote("mate")
		assert.are.equal(2, buttons)
		widget:AddConsoleLine('> [teh]cluster1[00] * Vote for command "set map x" failed.')
		assert.are.equal(0, buttons)
		callVote("mate")
		assert.are.equal(2, buttons)
		now = now + 10
		widget:Update(1)
		callVote("me")
		assert.are.equal(1, buttons)
	end)

	it("does not take a player whose name ends the caller's name for the owner", function()
		load({ { name = "mum", allyTeam = 1 }, { name = "[ur]mum", allyTeam = 0 }, { name = "x", allyTeam = 0 } })
		callVote("[ur]mum")
		assert.are.equal(0, buttons) -- I am mum: an enemy's vote, and not mine to end
		callVote("mum")
		assert.are.equal(1, buttons)
	end)

	it("takes votes from the host only, not from a later line of a player's message", function()
		load({ { name = "me", allyTeam = 0 }, { name = "mate", allyTeam = 0 } })
		widget:AddConsoleLine('<mate> hi\n> x * mate called a vote for command "stop" [')
		assert.are.equal(0, buttons)
		callVote("mate")
		widget:AddConsoleLine('<mate> hi\n> x * Vote for command "stop" passed.')
		assert.are.equal(2, buttons)
	end)

	it("forces the blur to redraw only when the window changed, its new list keeps the old id", function()
		local forced
		load({ { name = "me", allyTeam = 0 }, { name = "mate", allyTeam = 0 } }, {
			InsertDlist = function(_, _, force)
				forced = force
			end,
			DeleteDlist = nilOr(true),
		})
		callVote("mate")
		widget:ViewResize()
		assert.is_false(forced)
		widget:AddConsoleLine('> [teh]cluster1[00] * Vote for command "set map x" failed.')
		assert.is_true(forced)
	end)

	it("ignores clicks while the interface is hidden", function()
		load({ { name = "me", allyTeam = 0 }, { name = "mate", allyTeam = 0 } })
		callVote("mate")
		local pressed
		for x = 0, 1920, 20 do
			for y = 900, 1080, 10 do
				hidden = true
				assert.is_false(widget:MousePress(x, y, 1))
				hidden = false
				pressed = pressed or widget:MousePress(x, y, 1)
			end
		end
		assert.is_true(pressed)
	end)

	it("ignores clicks while the quit or save dialog shows", function()
		load({ { name = "me", allyTeam = 0 }, { name = "mate", allyTeam = 0 } })
		callVote("mate")
		local function anyPressTaken()
			for x = 0, 1920, 20 do
				for y = 900, 1080, 10 do
					if widget:MousePress(x, y, 1) then
						return true
					end
				end
			end
			return false
		end
		quitShowing = true
		assert.is_false(anyPressTaken())
		assert.are.same({}, commands)
		quitShowing = false
		assert.is_true(anyPressTaken())
	end)
end)

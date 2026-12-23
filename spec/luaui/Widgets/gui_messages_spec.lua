local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Messages", function()
	---@type any, any, any, any, any
	local widget, WG, now, lists, liveLists, baseY

	local noop = function() end

	before_each(function()
		widget, now, lists, liveLists, baseY = {}, 100, 0, {}, nil
		WG = {
			fonts = {
				getFont = function()
					return setmetatable({
						GetTextWidth = function()
							return 0.01
						end,
					}, {
						__index = function()
							return noop
						end,
					})
				end,
			},
		}
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			widgetHandler = { AddAction = noop, RemoveAction = noop },
			os = {
				clock = function()
					return now
				end,
			},
			string = {
				lines = function(text)
					return { text }
				end,
			},
			table = {
				copy = function(t)
					local copy = {}
					for k, v in pairs(t) do
						copy[k] = v
					end
					return copy
				end,
			},
			gl = {
				GetViewSizes = function()
					return 1920, 1080
				end,
				CreateList = function()
					lists = lists + 1
					liveLists[lists] = true
					return lists
				end,
				DeleteList = function(list)
					if list then
						liveLists[list] = nil
					end
				end,
				PopMatrix = noop,
				PushMatrix = noop,
				CallList = function(list)
					assert.is_true(liveLists[list])
				end,
				Translate = function(x, y)
					if x > 0 then -- (the lines step up from there with x = 0)
						baseY = y
					end
				end,
			},
			Spring = {
				GetConfigFloat = function()
					return 1
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_messages.lua")
		widget:Initialize()
	end)

	local function count(t)
		local n = 0
		for _ in pairs(t) do
			n = n + 1
		end
		return n
	end

	local function show(text)
		WG.messages.addMessage(text)
		for _ = 1, 3 do
			now = now + 10
			widget:Update(10)
			widget:DrawScreen()
		end
	end

	it("drops old lines with their display lists", function()
		for i = 1, 60 do
			show("message " .. i)
		end
		local saved = widget:GetConfigData().messageLines
		assert.are.equal(20, #saved)
		assert.are.equal("message 60", saved[20].text)
		assert.is_true(count(liveLists) <= 20)
	end)

	it("keeps lines that are not typed yet", function()
		for i = 1, 30 do
			WG.messages.addMessage("message " .. i)
		end
		local saved = widget:GetConfigData().messageLines
		assert.are.equal("message 1", saved[1].text)
		assert.are.equal(30, #saved)
	end)

	it("moves down when a build menu at the bottom is switched off, and back up with it", function()
		local buildmenu = {
			getBottomPosition = function()
				return true
			end,
		}
		show("hello")
		local low = baseY
		WG.buildmenu = buildmenu
		show("hello")
		local high = baseY
		assert.is_true(high > low)
		WG.buildmenu = nil
		show("hello")
		assert.are.equal(low, baseY)
		WG.buildmenu = buildmenu
		show("hello")
		assert.are.equal(high, baseY)
	end)

	it("saves without touching the lines on screen", function()
		WG.messages.addMessage("hello")
		widget:Update(1)
		widget:DrawScreen()
		assert.is_nil(widget:GetConfigData().messageLines[1].displaylist)
		widget:Shutdown()
		assert.are.equal(0, count(liveLists))
	end)
end)

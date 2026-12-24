local SpecEnv = require("spec/support/spec_env")

describe("analyticsEvents", function()
	local events, sent, logged

	before_each(function()
		sent, logged = {}, {}
		local env = SpecEnv.new({
			BAR = {
				Utilities = {
					Gametype = {
						IsSinglePlayer = function()
							return false
						end,
					},
				},
			},
			Json = {
				encode = function(event)
					if event.eventtype == "broken" then
						error("cannot encode")
					end
					return event.eventtype
				end,
			},
			string = {
				base64Encode = function(text)
					return "<" .. text .. ">"
				end,
			},
			Spring = {
				GetGameFrame = function()
					return 0
				end,
				GetGameRulesParam = function() end,
				Log = function(section, level, message, err)
					logged[#logged + 1] = { level = level, message = message, err = err }
				end,
				SendLuaUIMsg = function(message)
					sent[#sent + 1] = message
				end,
			},
		})
		events = SpecEnv.include(env, "common/analyticsEvents.lua")
	end)

	local function step(count)
		for _ = 1, count do
			events.stepPendingEvents()
		end
	end

	it("sends queued events once, in order, on the third step", function()
		events.sendEvent("first")
		events.sendEvent("second")
		step(2)
		assert.same({}, sent)
		step(2)
		assert.same({ "complex-match-event:<first>", "complex-match-event:<second>" }, sent)
		assert.same({}, logged)
	end)

	it("logs an event that fails and still sends the next one", function()
		events.sendEvent("broken")
		events.sendEvent("good")
		step(4)
		assert.same({ "complex-match-event:<good>" }, sent)
		assert.equal(1, #logged)
		assert.equal("WARNING", logged[1].level)
		assert.truthy(logged[1].err:find("cannot encode", 1, true))
	end)
end)

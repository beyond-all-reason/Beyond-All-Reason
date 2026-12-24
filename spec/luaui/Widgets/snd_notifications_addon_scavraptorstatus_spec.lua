local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/snd_notifications_addon_scavraptorstatus.lua"

local MODES = {
	{ mode = VFS.Include("common/pve_modes.lua")[1], prefix = "PvE/Raptor_Queen" },
	{ mode = VFS.Include("common/pve_modes.lua")[2], prefix = "PvE/Scav_Boss" },
}

local function load(gametypes, modOptions, params, heard)
	local gametypeFunctions = {}
	for _, row in ipairs(MODES) do
		gametypeFunctions[row.mode.gametype] = function()
			return gametypes[row.mode.gametype] == true
		end
	end
	local widget = {}
	local env = SpecEnv.new({
		widget = widget,
		WG = {
			notifications = {
				queueNotification = function(id)
					heard[#heard + 1] = id
				end,
			},
		},
		BAR = { Utilities = { Gametype = gametypeFunctions } },
		Spring = {
			GetModOptions = function()
				return modOptions
			end,
			GetGameRulesParam = function(name)
				return params[name]
			end,
		},
	})
	return widget, SpecEnv.include(env, WIDGET_PATH), env
end

describe("snd_notifications_addon_scavraptorstatus", function()
	it("does not load without a horde", function()
		local _, result = load({}, {}, {}, {})
		assert.is_false(result)
	end)

	it("speaks of the raptors in a game with both hordes", function()
		local params, heard = {}, {}
		for _, row in ipairs(MODES) do
			params[row.mode.rulesParams.bossAnger], params[row.mode.rulesParams.bossHealth] = 50, 0
		end
		local widget = load({ IsRaptors = true, IsScavengers = true }, {}, params, heard)
		widget:Update(1)
		assert.are.same({ "PvE/Raptor_Queen50Ready" }, heard)
	end)

	for _, row in ipairs(MODES) do
		describe(row.mode.name, function()
			local names, options = row.mode.rulesParams, row.mode.modOptions
			local params, heard, widget, env

			local function start(modOptions)
				params, heard = {}, {}
				widget, _, env = load({ [row.mode.gametype] = true }, modOptions or {}, params, heard)
			end

			-- what plays in the second after these params change together
			local function second(changes)
				for neutral, value in pairs(changes or {}) do
					params[names[neutral]] = value
				end
				for i = #heard, 1, -1 do
					heard[i] = nil
				end
				widget:Update(0.5)
				widget:Update(0.5)
				local short = {}
				for i, id in ipairs(heard) do
					short[i] = id:gsub(row.prefix, "", 1)
				end
				return short
			end

			local REMINDER = "PvE/AntiNukeReminder"

			it("plays each step of a fight once", function()
				start()
				assert.are.same({}, second()) -- nothing published yet
				assert.are.same({}, second({ bossAnger = 0, techAnger = 0, bossHealth = 0 }))
				assert.are.same({ "50Ready" }, second({ bossAnger = 50 }))
				assert.are.same({}, second())
				assert.are.same({ REMINDER }, second({ techAnger = 50 }))
				assert.are.same(
					{ REMINDER, REMINDER, "75Ready", "90Ready" },
					second({ techAnger = 70, bossAnger = 90 })
				)
				assert.are.same({ "95Ready", "98Ready" }, second({ bossAnger = 99 }))
				assert.are.same({}, second({ bossAnger = 100 })) -- no boss yet
				assert.are.same({ "IsReady" }, second({ bossHealth = 100, bossStaggerActive = false }))
				assert.are.same(
					{ "50HealthLeft", "GotStaggered" },
					second({ bossHealth = 40, bossStaggerActive = true })
				)
				assert.are.same({}, second())
				assert.are.same({ "NoLongerStaggered" }, second({ bossStaggerActive = false }))
				assert.are.same({ "GotStaggered" }, second({ bossStaggerActive = true }))
				assert.are.same({ "25HealthLeft", "10HealthLeft", "5HealthLeft" }, second({ bossHealth = 1 }))
				assert.are.same({}, second({ bossHealth = 60 }))
				assert.are.same({ "IsDestroyed" }, second({ bossHealth = 0, bossAnger = 0, techAnger = 0 }))
				assert.are.same({}, second({ techAnger = 65, bossAnger = 98 })) -- only an endless game starts over
			end)

			it("plays every message at its threshold and not one percent earlier", function()
				start()
				for _, step in ipairs({
					{ "techAnger", 50, REMINDER },
					{ "techAnger", 60, REMINDER },
					{ "techAnger", 65, REMINDER },
					{ "bossAnger", 50, "50Ready" },
					{ "bossAnger", 75, "75Ready" },
					{ "bossAnger", 90, "90Ready" },
					{ "bossAnger", 95, "95Ready" },
					{ "bossAnger", 98, "98Ready" },
					{ "bossHealth", 50, "50HealthLeft" },
					{ "bossHealth", 25, "25HealthLeft" },
					{ "bossHealth", 10, "10HealthLeft" },
					{ "bossHealth", 5, "5HealthLeft" },
				}) do
					local param, threshold, message = step[1], step[2], step[3]
					local before = threshold - 1
					if param == "bossHealth" then
						before = threshold + 1
						second({ bossAnger = 100, bossHealth = 100 })
					elseif param == "bossAnger" then -- (the reminders come without a word about the boss)
						second({ bossHealth = 0 })
					end
					assert.are.same({}, second({ [param] = before }), message .. " too early")
					assert.are.same({ message }, second({ [param] = threshold }), message)
				end
			end)

			it("says that the boss is ready only once the anger is full", function()
				start()
				second({ bossAnger = 99, bossHealth = 0 })
				assert.are.same({}, second({ bossHealth = 100 }))
				assert.are.same({ "IsReady" }, second({ bossAnger = 100 }))
			end)

			it("takes an unset stagger for no news", function()
				start()
				assert.are.same(
					{ "IsReady", "GotStaggered" },
					second({ bossAnger = 100, bossHealth = 100, bossStaggerActive = true })
				)
				params[names.bossStaggerActive] = nil
				assert.are.same({}, second())
				assert.are.same({ "NoLongerStaggered" }, second({ bossStaggerActive = false }))
			end)

			it("looks once a second", function()
				start()
				params[names.bossAnger], params[names.bossHealth] = 50, 0
				widget:Update(0.5)
				assert.are.equal(0, #heard)
				widget:Update(1.25)
				assert.are.equal(1, #heard)
				params[names.bossAnger] = 75
				widget:Update(0.5) -- the rest of the second before counts
				assert.are.equal(2, #heard)
			end)

			it("starts over after each round of an endless game", function()
				start({ [options.endless] = true })
				for _ = 1, 2 do
					assert.are.same({ REMINDER, "50Ready" }, second({ techAnger = 50, bossAnger = 50, bossHealth = 0 }))
					second({ bossAnger = 100 })
					assert.are.same(
						{ "IsReady", "GotStaggered" },
						second({ bossHealth = 100, bossStaggerActive = true })
					)
					assert.are.same({ "IsDestroyed" }, second({ bossHealth = 0, bossAnger = 0, techAnger = 0 }))
				end
			end)

			it("counts a message as played while the notifications are off", function()
				start()
				local notifications = env.WG.notifications
				env.WG.notifications = nil
				assert.are.same({}, second({ bossAnger = 50, bossHealth = 0 }))
				env.WG.notifications = notifications
				assert.are.same({}, second())
			end)
		end)
	end
end)

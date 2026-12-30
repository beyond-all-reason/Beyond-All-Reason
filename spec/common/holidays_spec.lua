local SpecEnv = require("spec/support/spec_env")

local function envAt(year, month, day, enabled)
	return SpecEnv.new({
		Script = {},
		Spring = {
			GetModOptions = function()
				return { holiday_events = enabled ~= false, date_year = year, date_month = month, date_day = day }
			end,
			GetGaiaTeamID = function()
				return 0
			end,
			GetTeamInfo = function()
				return 0, 0, false, false, "", 0
			end,
			GetAllyTeamList = function()
				return {}
			end,
		},
	})
end

describe("holidays", function()
	it("follows the Easter date", function()
		-- year, then month and day of the first day, the last day and Easter Sunday
		local years = {
			{ 2024, { 3, 25 }, { 4, 1 }, { 3, 31 } },
			{ 2025, { 4, 14 }, { 4, 21 }, { 4, 20 } },
			{ 2026, { 3, 30 }, { 4, 6 }, { 4, 5 } },
			{ 2027, { 3, 22 }, { 3, 29 }, { 3, 28 } },
			{ 2028, { 4, 10 }, { 4, 17 }, { 4, 16 } },
			{ 2029, { 3, 26 }, { 4, 2 }, { 4, 1 } },
			{ 2030, { 4, 15 }, { 4, 22 }, { 4, 21 } },
		}
		for _, row in ipairs(years) do
			local holidays = SpecEnv.include(envAt(row[1], 1, 1), "common/holidays.lua")
			local function date(name, edge)
				return { holidays[name][edge].month, holidays[name][edge].day }
			end
			assert.same(row[2], date("easter", "firstDay"))
			assert.same(row[3], date("easter", "lastDay"))
			assert.same(row[4], date("easter_specialDay", "firstDay"))
			assert.same(row[4], date("easter_specialDay", "lastDay"))
		end
	end)

	it("is empty when the events are off", function()
		assert.is_nil(SpecEnv.include(envAt(2026, 12, 25, false), "common/holidays.lua"))
	end)

	it("reports the events running on a date", function()
		local dates = {
			{ 2024, 3, 24, "" },
			{ 2024, 3, 25, "easter" },
			{ 2024, 3, 31, "easter easter_specialDay" },
			{ 2024, 4, 1, "aprilfools aprilfools_specialDay easter" },
			{ 2024, 4, 2, "aprilfools" },
			{ 2026, 4, 7, "aprilfools" },
			{ 2026, 4, 8, "" },
			{ 2026, 10, 16, "" },
			{ 2026, 10, 17, "halloween" },
			{ 2026, 10, 31, "halloween halloween_specialDay" },
			{ 2026, 11, 1, "" },
			{ 2026, 12, 11, "" },
			{ 2026, 12, 31, "newyearbefore xmas" },
			{ 2027, 1, 1, "newyearafter" },
			{ 2027, 1, 2, "" },
			{ 0, 0, 0, "" },
		}
		for _, row in ipairs(dates) do
			local env = envAt(row[1], row[2], row[3])
			local teamFunctions = SpecEnv.include(env, "common/springUtilities/teamFunctions.lua")
			local running = {}
			for name, isRunning in pairs(teamFunctions.Gametype.GetCurrentHolidays()) do
				if isRunning then
					running[#running + 1] = name
				end
			end
			table.sort(running)
			assert.equal(row[4], table.concat(running, " "), table.concat(row, "-", 1, 3))
		end
	end)
end)

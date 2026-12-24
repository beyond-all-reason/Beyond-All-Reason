-- A plural table answers a string for every count, whichever locale's rule the count goes through.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local I18N_PATH = "modules/i18n/i18nlib/i18n/"

local function newI18n(locale, data)
	local env = SpecEnv.new({
		I18N_PATH = I18N_PATH,
		Spring = {
			Log = function() end,
			GetConfigInt = function(_, default)
				return default
			end,
		},
	})

	local i18n = SpecEnv.include(env, I18N_PATH .. "init.lua")
	i18n.load(data)
	i18n.setLocale(locale)

	return i18n
end

local ENGLISH = { one = "%{count} line", other = "%{count} lines" }

local function assertForms(i18n, expected, locale)
	for count, text in pairs(expected) do
		assert.are.equal(text, i18n("lines", { count = count, locale = locale }))
	end
end

describe("i18n plural forms", function()
	it("reads an English table by the English rule when the key is not translated", function()
		local expected = { [0] = "0 lines", [1] = "1 line", [2] = "2 lines", [5] = "5 lines", [21] = "21 lines" }
		for _, locale in ipairs({ "ru", "fr", "zh" }) do
			assertForms(newI18n(locale, { en = { lines = ENGLISH } }), expected)
		end
	end)

	it("picks the right form of a complete Russian table", function()
		local russian = { one = "%{count} one", few = "%{count} few", many = "%{count} many", other = "%{count} other" }
		local expected = { [0] = "0 many", [1] = "1 one", [2] = "2 few", [5] = "5 many", [21] = "21 one" }
		expected[1.5] = "1.5 other"
		assertForms(newI18n("ru", { en = { lines = ENGLISH }, ru = { lines = russian } }), expected)
		assertForms(newI18n("ru-RU", { en = { lines = ENGLISH }, ru = { lines = russian } }), expected)
	end)

	it("answers the other form when a Russian table lacks the one asked for", function()
		local i18n = newI18n("ru", { ru = { lines = { one = "%{count} one", other = "%{count} other" } } })
		assertForms(i18n, { [0] = "0 other", [1] = "1 one", [2] = "2 other", [5] = "5 other", [21] = "21 one" })
	end)

	it("follows the locale a call names, not the current one", function()
		local i18n = newI18n("ru", { en = { lines = ENGLISH }, ru = { lines = { other = "%{count} other" } } })
		assertForms(i18n, { [1] = "1 line", [2] = "2 lines", [21] = "21 lines" }, "en")
	end)

	it("answers the other form when a custom rule names an absent one", function()
		local i18n = newI18n("en", { en = { lines = ENGLISH } })
		i18n.setLocale("en", function()
			return "dozens"
		end)
		assertForms(i18n, { [1] = "1 lines", [12] = "12 lines" })
	end)
end)

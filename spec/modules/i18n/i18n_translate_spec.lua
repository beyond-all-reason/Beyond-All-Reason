-- Keys and values can come from chat, so looking them up must never raise an error.

local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local I18N_PATH = "modules/i18n/i18nlib/i18n/"

local function newI18n(data)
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

	return i18n
end

describe("i18n translate", function()
	local i18n

	before_each(function()
		i18n = newI18n({
			en = {
				foo = "Foo",
				menu = { open = "Open", need = "I need %{amount} metal!", typed = "%<amount>.d metal" },
				apples = { one = "one apple", other = "%{count} apples" },
			},
		})
	end)

	it("translates a leaf", function()
		assert.are.equal("Foo", i18n("foo"))
		assert.are.equal("Open", i18n("menu.open"))
		assert.are.equal("I need 100 metal!", i18n("menu.need", { amount = 100 }))
	end)

	it("translates a plural", function()
		assert.are.equal("one apple", i18n("apples", { count = 1 }))
		assert.are.equal("3 apples", i18n("apples", { count = 3 }))
	end)

	it("finds nothing for a key that continues past a string", function()
		assert.are.equal("foo.len", i18n("foo.len"))
		assert.are.equal("foo.len.x", i18n("foo.len.x"))
		assert.are.equal("menu.open.len.x", i18n("menu.open.len.x"))
		assert.are.equal("fallback", i18n("foo.len.x", { default = "fallback" }))
	end)

	it("walks a dotted locale, but not past a string", function()
		assert.are.equal("Open", i18n("open", { locale = "en.menu" }))
		assert.are.equal("Foo", i18n("foo", { locale = "en.foo.len" }))
		assert.are.equal("open", i18n("open", { locale = "en.foo.len" }))
	end)

	it("leaves a format placeholder raw when its value does not fit", function()
		assert.are.equal("5 metal", i18n("menu.typed", { amount = 5 }))
		assert.are.equal("%<amount>.d metal", i18n("menu.typed", { amount = "many" }))
		assert.are.equal("I need %<x>.d metal!", i18n("menu.need", { amount = "%<x>.d" }))
	end)

	it("leaves the text raw when a value holds more placeholders than unpack can return", function()
		local amount = ("%s"):rep(9000)
		assert.are.equal("I need " .. amount .. " metal!", i18n("menu.need", { amount = amount }))
	end)
end)

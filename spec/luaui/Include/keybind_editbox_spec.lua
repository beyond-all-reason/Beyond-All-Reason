local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ignore = {
	__index = function()
		return function() end
	end,
}
local clips = {}
local ctrl = false
local clipboard = ""

-- see Spring.GetKeyCode
local keyCodes = {
	a = 97,
	c = 99,
	x = 120,
	v = 118,
	esc = 27,
	["return"] = 13,
	backspace = 8,
	delete = 127,
	left = 276,
	right = 275,
	home = 278,
	["end"] = 279,
}

-- gl and FlowUI are unavailable to specs.
local env = SpecEnv.new({
	Spring = {
		GetKeyCode = function(name)
			return keyCodes[name]
		end,
		GetTimer = function() end,
		DiffTimers = function()
			return 0
		end,
		GetMouseState = function()
			return -1, -1, false
		end,
		GetModKeyState = function()
			return false, ctrl, false, false
		end,
		GetClipboard = function()
			return clipboard
		end,
		SetClipboard = function(s)
			clipboard = s
		end,
	},
	gl = setmetatable({
		Scissor = function(...)
			clips[#clips + 1] = { ... }
		end,
	}, ignore),
	WG = {
		fonts = {
			getFont = function()
				-- Every character half the font size wide, so widths are easy to reason about.
				return setmetatable({
					GetTextWidth = function(_, s)
						return #s * 0.5
					end,
					GetTextHeight = function()
						return 0.5
					end,
				}, ignore)
			end,
		},
		FlowUI = { elementCorner = 4, Draw = setmetatable({}, ignore) },
	},
})

local Editbox = SpecEnv.include(env, "luaui/Include/keybind_editbox.lua")

describe("a text field narrower than its text", function()
	local long = string.rep("select_", 30)
	local charW = 7
	local room = 400 - 6 * 2

	local function field()
		local box = Editbox.new({ maxChars = 255 })
		box:setRect(0, 0, 400, 26, 14, 6)
		box:setText(long)
		box:focus()

		return box
	end

	it("scrolls to keep the caret in view", function()
		local box = field()
		box:setCaret(#long)
		box:draw()

		assert.are.equal(#long * charW - room, box.scrollPx)
	end)

	it("draws its text inside the field only", function()
		clips = {}
		field():draw()

		assert.are.same({ 6, 0, room, 26 }, clips[1])
	end)

	it("puts a click where the scrolled text is drawn", function()
		local box = field()
		box:setCaret(#long)
		box:draw()

		assert.are.equal(#long, box:indexFromX(400 - 6))
	end)

	it("shows where the text starts once it is not being typed in", function()
		local box = field()
		box:setCaret(#long)
		box:draw()
		box:blur()
		box:draw()

		assert.are.equal(0, box.scrollPx)
	end)
end)

describe("a text field and the clipboard", function()
	local function field(text)
		local box = Editbox.new({ maxChars = 255 })
		box:setText(text)
		box:focus()

		return box
	end

	local function chord(box, key)
		ctrl = true
		box:keyPress(key)
		ctrl = false
	end

	it("copies or cuts only what is selected", function()
		clipboard = ""
		local box = field("armcom,corcom")
		box:setCaret(0)
		box:setCaret(6, true)

		chord(box, keyCodes.c)
		assert.are.equal("armcom", clipboard)
		assert.are.equal("armcom,corcom", box:getText())

		chord(box, keyCodes.x)
		assert.are.equal("armcom", clipboard)
		assert.are.equal(",corcom", box:getText())
	end)

	it("pastes at the caret over any selection", function()
		clipboard = "legcom"
		local box = field("armcom,corcom")
		box:setCaret(7)
		box:setCaret(13, true)
		chord(box, keyCodes.v)

		assert.are.equal("armcom,legcom", box:getText())
		assert.are.equal(13, box.caret)
	end)

	it("pastes a list copied a line at a time onto one line", function()
		clipboard = "armcom\r\ncorcom\n"
		local box = field("")
		chord(box, keyCodes.v)

		assert.are.equal("armcom corcom ", box:getText())
	end)

	it("leaves the selection alone when there is nothing to paste", function()
		clipboard = ""
		local box = field("armcom")
		box:setCaret(0)
		box:setCaret(6, true)
		chord(box, keyCodes.v)

		assert.are.equal("armcom", box:getText())
		assert.is_true(box:hasSelection())
	end)
end)

describe("a text field and an input method", function()
	local heard

	local function field(text, maxChars)
		heard = nil
		local box = Editbox.new({
			maxChars = maxChars,
			onChange = function(t)
				heard = t
			end,
		})
		box:setText(text)
		box:focus()

		return box
	end

	it("puts the caret behind a word that arrives at once", function()
		local box = field("ab")
		box:setCaret(1)
		box:textInput("你好吗")
		assert.are.equal(4, box.caret)

		box:textInput("X")
		assert.are.equal("a你好吗Xb", box:getText())
		assert.are.equal("a你好吗Xb", heard)
		assert.are.equal(5, box.caret)
	end)

	it("takes as much of a word as the field holds", function()
		local box = field("ab", 4)
		box:setCaret(1)
		box:textInput("你好吗")
		assert.are.equal("a你好b", box:getText())
		assert.are.equal(3, box.caret)

		box:textInput("X")
		assert.are.equal("a你好b", box:getText())
		assert.are.equal(3, box.caret)
	end)

	it("replaces the selection with the word", function()
		local box = field("abcd", 4)
		box:setCaret(1)
		box:setCaret(3, true)
		box:textInput("你好吗")

		assert.are.equal("a你好d", box:getText())
		assert.are.equal(3, box.caret)
		assert.is_false(box:hasSelection())
	end)
end)

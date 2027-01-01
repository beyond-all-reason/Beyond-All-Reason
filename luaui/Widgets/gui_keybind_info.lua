local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Keybind/Mouse Info",
		desc = "Provides information on the controls",
		author = "Bluestone",
		date = "April 2015",
		license = "GNU GPL, v2 or later, Mouthwash",
		layer = -99990,
		enabled = true,
	}
end

-- Localized functions for performance
local mathFloor = math.floor

-- Localized Spring API for performance
local spGetViewGeometry = Spring.GetViewGeometry

local keybindEditor = require("luaui/Include/keybind_editor_view")
local editorModel = keybindEditor.model

local doUpdate

local vsx, vsy = spGetViewGeometry()

-- The panel's size at 1080p: the list fits this panel, and the keyboard overview asks for
-- whatever gets its keys read, worked out per screen below.
local listWidthOrg = 1100
local listHeightOrg = 610
-- The page the panel is showing, which decides its size.
local currentPage = "list"
local screenHeightOrg = listHeightOrg
local screenWidthOrg = listWidthOrg
local screenHeight = screenHeightOrg
local screenWidth = screenWidthOrg
-- The settings window it is a page of (WG.keybinds.dock), else false: its rect is that one's beside its
-- column, with no backdrop of its own, a little narrower than its own window.
local docked = false
local dockedShare = 0.95
-- leaving that page: the unsaved edits' question is up, and what follows its answer
local leaving = { asking = false, done = nil }
local api -- WG.keybinds, while it is this widget's

local glCreateList = gl.CreateList
local glCallList = gl.CallList
local glDeleteList = gl.DeleteList

---@type function
local RectRound
---@type function
local UiElement
local elementCorner = WG.FlowUI.elementCorner

local showOnceMore = false

local widgetScale = (vsy / 1080)
local centerPosX = 0.5
local centerPosY = 0.5
local screenX = mathFloor((vsx * centerPosX) - (screenWidth / 2))
local screenY = mathFloor((vsy * centerPosY) + (screenHeight / 2))
local math_isInRect = math.isInRect

local keybinds, backgroundGuishader, show, wasShown

-- Panel backdrop, baked into a display list rather than redrawn per frame.
local function drawWindow()
	UiElement(
		screenX,
		screenY - screenHeight,
		screenX + screenWidth,
		screenY,
		1,
		1,
		1,
		1,
		1,
		1,
		1,
		1,
		WG.FlowUI.clampedOpacity
	)
end

-- a keymap reload that arrived while the panel was closed
local stale = false

local function refreshText()
	stale = false
	keybindEditor.refresh()
end

-- The panel's size at 1080p for the page showing. The keyboard page keeps the list's panel
-- wherever that already gives it keys of ninety pixels or more on screen, which a 1440p
-- screen does, so the panel does not change between the pages there. Where it does not - a
-- 1080p screen gives 68 - the page grows to keys of about a hundred pixels: fifteen of them
-- plus the panel's margins across, and the keyboard's proportions with the bands around it
-- down. The 96 is those bands at 1080p: the panel's padding, the header and the footer.
-- share: that much of the width (as a page of the settings window), a grown keyboard page's height along.
local function pageSize(page, share)
	share = share or 1
	local listWidth = mathFloor(listWidthOrg * share + 0.5)
	if page ~= "keyboard" then
		return listWidth, listHeightOrg
	end
	local listKeys = (listHeightOrg - 96) / 7.5 * widgetScale
	if listKeys >= 90 then
		return listWidth, listHeightOrg
	end
	local keysOrg = 100 * 15 / widgetScale
	local width = mathFloor(math.max(listWidthOrg, math.min(1560, keysOrg + 40)) * share + 0.5)
	local height = mathFloor(math.max(listHeightOrg, (width - 40) * 0.5 + 96))

	return width, height
end

-- Rebuilds every rect and display list against the new screen size.
function widget:ViewResize()
	vsx, vsy = spGetViewGeometry()
	widgetScale = (vsy / 1080)
	screenWidthOrg, screenHeightOrg = pageSize(currentPage)

	-- the window a modal dims: its own, or the one it is a page of
	local wx1, wy1, wx2, wy2
	if docked then
		local x1, y1, x2, y2 = docked.rect()
		screenX, screenY, screenWidth, screenHeight = x1, y2, x2 - x1, y2 - y1
		wx1, wy1, wx2, wy2 = docked.frame()
	else
		screenHeight = mathFloor(screenHeightOrg * widgetScale)
		screenWidth = mathFloor(screenWidthOrg * widgetScale)
		screenX = mathFloor((vsx * centerPosX) - (screenWidth / 2))
		screenY = mathFloor((vsy * centerPosY) + (screenHeight / 2))
		wx1, wy1, wx2, wy2 = screenX, screenY - screenHeight, screenX + screenWidth, screenY
	end

	elementCorner = WG.FlowUI.elementCorner

	RectRound = WG.FlowUI.Draw.RectRound
	UiElement = WG.FlowUI.Draw.Element

	keybindEditor.init()
	-- So guishader drops the popups' blur rects along with this widget.
	keybindEditor.setOwner("Keybind/Mouse Info")
	keybindEditor.setDocked(docked ~= false)
	local pad = mathFloor(8 * widgetScale)
	-- The inset area the panel lays out in, and after it the window it sits in: a modal
	-- dims the whole window, border and all, not just the area inside it.
	keybindEditor.setArea(
		screenX + pad,
		screenY - screenHeight + pad,
		screenX + screenWidth - pad,
		screenY - pad,
		widgetScale,
		wx1,
		wy1,
		wx2,
		wy2
	)

	if keybinds then
		gl.DeleteList(keybinds)
	end
	keybinds = gl.CreateList(drawWindow)

	if backgroundGuishader ~= nil then
		if WG.guishader then
			WG.guishader.DeleteDlist("keybindinfo")
		else
			glDeleteList(backgroundGuishader)
		end
		backgroundGuishader = nil
	end
end

-- Draws the panel and keeps the guishader rect in step with it. As a page of the settings window that
-- one draws it, over its own backdrop and blur.
local function drawPanel()
	-- draw the help
	if doUpdate then
		if keybinds then
			gl.DeleteList(keybinds)
		end
		keybinds = gl.CreateList(drawWindow)

		doUpdate = false
	end

	if not keybinds then
		keybinds = glCreateList(drawWindow)
	end

	doUpdate = false

	if show or showOnceMore then
		gl.Texture(false) -- some other widget left it on
		if not docked then
			glCallList(keybinds)
		end
		keybindEditor.draw()
		if not docked and WG.guishader and backgroundGuishader == nil then
			backgroundGuishader = glCreateList(function()
				RectRound(screenX, screenY - screenHeight, screenX + screenWidth, screenY, elementCorner, 0, 1, 1, 1)
			end)
			WG.guishader.InsertDlist(backgroundGuishader, "keybindinfo", nil, "Keybind/Mouse Info")
		end
		showOnceMore = false

		local x, y, _ = Spring.GetMouseState()
		if math_isInRect(x, y, screenX, screenY - screenHeight, screenX + screenWidth, screenY) then
			Spring.SetMouseCursor("cursornormal")
		end
	else
		if backgroundGuishader ~= nil then
			if WG.guishader then
				WG.guishader.DeleteDlist("keybindinfo")
			else
				glDeleteList(backgroundGuishader)
			end
			backgroundGuishader = nil
		end
	end
end

function widget:DrawScreen()
	if not docked then
		drawPanel()
	end
end

-- Whether something of the editor's floats over it: a dialog, the key capture, the selection form, an open picker.
local function covered()
	local m = editorModel
	if m.dialog or m.capturing or m.selectionBuilder:isOpen() then
		return true
	end
	local preset, compare = m.presetDropdown, m.compareDropdown
	return (preset and preset:isOpen() or compare and compare:isOpen()) and true or false
end

-- The editor may want to ask about unsaved keybind changes first, in which case it
-- closes the panel itself once the player answers. As a page, its window closes (and asks).
local function closePanel()
	if docked then
		docked.close()
		return
	end
	keybindEditor.confirmClose(function()
		show = false
		keybindEditor.blur()
	end)
end

-- An open editor takes every key, so it never fires the binds being edited.
function widget:KeyPress(key, mods, isRepeat, label, unicode, scanCode)
	if not show then
		return false
	end

	-- The editor gets first refusal: a modal wants everything, and otherwise Escape may
	-- close a dropdown or cancel a capture before it reaches the panel itself.
	if not keybindEditor.keyPress(key, scanCode) and key == 27 then
		closePanel()
	end

	-- Nothing escapes an open editor: it must never fire the keybinds it is editing.
	return true
end

-- Swallowed like the presses, but for a key that was already down when the panel opened.
function widget:KeyRelease(key, mods, label, unicode, scanCode, actions)
	if not show then
		return false
	end

	keybindEditor.keyRelease(key, scanCode)

	return not editorModel.releaseGoesThrough(key)
end

function widget:TextInput(utf8char)
	if show then
		return keybindEditor.textInput(utf8char)
	end

	return false
end

local function overPanel(x, y)
	return math_isInRect(x, y, screenX, screenY - screenHeight, screenX + screenWidth, screenY)
end

-- Clicks inside the panel go to the editor; a click outside closes it.
local function mouseEvent(x, y, button, release)
	if Spring.IsGUIHidden() then
		return false
	end

	if show then
		-- A press on a top bar button is the top bar's to handle: it closes the open windows
		-- and opens the one that was clicked. Closing (and consuming) here would swallow it.
		if WG.topbar and WG.topbar.buttonAt and WG.topbar.buttonAt(x, y) then
			return false
		end

		if overPanel(x, y) then
			if not release then
				keybindEditor.mousePress(x, y, button)
			end

			return true
		elseif not release then
			-- As a page the rest of its window is the settings': theirs, but while something of the
			-- editor's floats, which takes it (its cancel).
			if docked then
				if covered() then
					keybindEditor.mousePress(x, y, button)
					return true
				end
				return false
			end
			-- Only a press outside closes. A release out here belongs to a drag that started
			-- inside, which the handler routes to us wherever it ends up.
			showOnceMore = show -- show once more because the guishader lags behind
			closePanel()

			-- Consumed either way. With unsaved edits closePanel only raises the guard, so
			-- letting the click through would order units under an open modal.
			return true
		end
	end
end

function widget:MousePress(x, y, button)
	return mouseEvent(x, y, button, false)
end

function widget:MouseRelease(x, y, button)
	return mouseEvent(x, y, button, true)
end

-- The engine asks this before it picks the cursor and the default command from what is under the panel.
function widget:IsAbove(x, y)
	return show == true and not Spring.IsGUIHidden() and overPanel(x, y)
end

-- Swallowed across the whole panel, not just the list: a wheel that gets through zooms
-- the camera behind an open editor.
function widget:MouseWheel(up, value)
	if not show then
		return false
	end

	local x, y = Spring.GetMouseState()
	if not math_isInRect(x, y, screenX, screenY - screenHeight, screenX + screenWidth, screenY) then
		return false
	end

	keybindEditor.mouseWheel(up, value)

	return true
end

local function ownText()
	return widgetHandler:OwnText()
end

local function disownText()
	widgetHandler:DisownText()
end

-- Closed as a page: at once, and its hold on the keys and the text with it (its window takes the text
-- next; a release at the next Update would stop that one's text input).
local function closeDocked()
	show = false
	keybindEditor.blur()
	editorModel.holdInput(false, ownText, disownText)
end

-- Leaving the page, for another one or as its window closes: unsaved edits ask first. done() once it is
-- closed; asked again while the question is up, the later done takes over.
local function leave(done)
	local asking = leaving.asking and editorModel.dialog
	leaving.asking, leaving.done = true, done
	if asking then
		return
	end
	keybindEditor.confirmClose(function()
		local after = leaving.done
		leaving.asking, leaving.done = false, nil
		closeDocked()
		if after then
			after()
		end
	end, function()
		leaving.asking, leaving.done = false, nil
	end)
end

-- WG.keybinds.toggle: a page of the settings window when that one takes pages, else its own window.
local function toggle(state)
	local wanted = state
	if wanted == nil then
		wanted = not show
	end

	if not wanted then
		closePanel()
	elseif not show then
		local options = WG.options
		if not (options and options.openPage and options.openPage("keybinds")) then
			show = true
		end
	end
end

-- Holds input ownership for as long as the panel is open.
function widget:Update()
	-- Re-snapshot the live keymap each time the panel opens so bindings made since
	-- (e.g. a runtime /bind) show without waiting for a preset switch or keyreload.
	if show and not wasShown then
		refreshText()
	end
	wasShown = show

	-- It has to go through OwnText: widgetHandler here is a per-widget proxy, so assigning textOwner on it
	-- just writes a dead field.
	editorModel.holdInput(show, ownText, disownText)
end

-- Registers the panel's action and its WG surface.
function widget:Initialize()
	refreshText()

	-- "keybindeditor keyboard" opens straight onto the keyboard overview, "keybindeditor list"
	-- onto the list; bare, it leaves the page as it was last left.
	widgetHandler:AddAction("keybindeditor", function(_, _, words)
		if words and words[1] then
			keybindEditor.setPage(words[1])
		end
		toggle(true)
		doUpdate = true
		return true
	end, nil, "t")

	-- "keybindprofile <name>" makes that profile live. One action per profile rather than a
	-- cycle, so a key means the same profile whatever is active. The whole argument line is
	-- the name: profile names hold spaces, and the engine hands back the args it was bound
	-- with, so this matches the action ids the editor lists.
	widgetHandler:AddAction("keybindprofile", function(_, line)
		if stale then
			refreshText()
		end
		return keybindEditor.applyProfile(line)
	end, nil, "tp")

	-- The panel takes the size its page wants; a page switch lays everything out again.
	keybindEditor.setPageHook(function(page)
		currentPage = page
		local width, height = pageSize(page)
		if width ~= screenWidthOrg or height ~= screenHeightOrg then
			local resize = widget.ViewResize
			if docked then
				docked.resized() -- (its window is sized by the page, and lays this out)
			elseif resize then
				resize(widget, vsx, vsy)
			end
		end
	end)

	-- lets the handler hide the rest of the interface while the panel is open
	widgetHandler:RegisterModalWindow(function()
		return show == true
	end)

	WG.keybinds = {}
	WG.keybinds.toggle = toggle
	-- What the settings window shows it as a page with: its size at 1080p, attach(host) with
	-- host = { rect(), frame(), close(), resized() }, and the way out (leave asks about unsaved edits).
	WG.keybinds.dock = {
		size = function()
			return pageSize(currentPage, dockedShare)
		end,
		attach = function(host)
			docked = host
			show = true
			widget:ViewResize()
			editorModel.holdInput(true, ownText, disownText) -- (now: the keys are the game's until it is held)
		end,
		detach = function()
			if show then
				closeDocked()
			end
			docked = false
			widget:ViewResize()
		end,
		attached = function()
			return docked ~= false
		end,
		-- its window's rect changed
		relayout = function()
			widget:ViewResize()
		end,
		draw = drawPanel,
		covered = function()
			return show == true and covered()
		end,
		inside = function(x, y)
			return show == true and docked ~= false and overPanel(x, y)
		end,
		leave = leave,
	}
	api = WG.keybinds
	WG.keybinds.isvisible = function()
		return show
	end
	WG.keybinds.reloadBindings = function()
		-- closed, it reads the keymap again when it opens, or before a profile is applied
		if show then
			refreshText()
		else
			stale = true
		end
		doUpdate = true
	end
	WG.keybinds.hasStagedEdits = function()
		return keybindEditor.hasStagedEdits()
	end
	widget:ViewResize()
end

-- Hands back input ownership and frees the display lists.
function widget:Shutdown()
	keybindEditor.blur()
	widgetHandler:DisownText()
	editorModel.releaseInput()
	if WG.keybinds == api then
		WG.keybinds = nil
	end
	if keybinds then
		glDeleteList(keybinds)
		keybinds = nil
	end
	if backgroundGuishader ~= nil then
		if WG.guishader then
			WG.guishader.DeleteDlist("keybindinfo")
		else
			glDeleteList(backgroundGuishader)
		end
		backgroundGuishader = nil
	end
end

-- Re-resolves every label against the new language.
function widget:LanguageChanged()
	refreshText()
	doUpdate = true
	widget:ViewResize()
end

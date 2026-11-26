-- tf_grid.lua: the GRID window. One grid to place features on: cell, lines, rotation,
-- origin, snap targets and height. The grid itself lives in the feature placer.
local M = {}

-- RmlUi listener closures can run outside the widget env: keep what they use as upvalues
local math, tonumber, tostring, ipairs, pairs = math, tonumber, tostring, ipairs, pairs
local Spring = Spring

-- slider id suffix -> grid field, nudge step, slider value <-> field value
M.SLIDERS = {
	{ id = "cell", field = "cellX", step = 4, scale = 1 },
	{ id = "cellz", field = "cellZ", step = 4, scale = 1 },
	{ id = "overlap", field = "overlap", step = 1, scale = 1 },
	{ id = "opacity", field = "opacity", step = 5, scale = 0.01 },
	{ id = "rot", field = "rot", step = 1, scale = 1, wrap = 360 },
	{ id = "elev", field = "elevation", step = 4, scale = 1 },
	{ id = "level", field = "levelStep", step = 4, scale = 1 },
}

M.CELL_PRESETS = { 16, 32, 64, 128, 256, 512 }
M.SUBS = { 1, 2, 3, 4, 8 }
M.MAJORS = { 1, 2, 4, 5, 8, 10 }
M.YAW_STEPS = { 90, 45, 30, 15 }
M.TARGETS = { "center", "corner", "edge", "all" }
M.STEPS = { "block", "cell", "sub" }
M.TURNS = { m90 = -90, m15 = -15, p15 = 15, p90 = 90 }
M.PICKS = { origin = "origin", axis = "axis", feature = "feature", height = "height" }

M.PICK_TEXT = {
	origin = "Click the map: the origin goes there",
	axis = "Drag on the map: origin, then direction",
	feature = "Click a feature: the grid takes its spot, turn and size",
	height = "Click the map or a feature: the plane takes its height",
}

--- The dial's turn for a pointer offset from its centre (y down), in whole `snap` degrees.
function M.dialAngle(dx, dy, snap)
	local a = math.deg(math.atan2(-dy, dx)) % 360
	snap = snap or 1
	return (math.floor(a / snap + 0.5) * snap) % 360
end

--- "128 x 64 · 30°": the header readout.
function M.readout(g)
	local size = tostring(math.floor(g.cellX + 0.5))
	if not g.linked and math.abs(g.cellX - g.cellZ) > 0.5 then
		size = size .. " x " .. tostring(math.floor(g.cellZ + 0.5))
	end
	if g.rot ~= 0 then
		size = size .. "  /  " .. tostring(math.floor(g.rot * 10 + 0.5) / 10) .. " deg"
	end
	return size
end

function M.attach(doc, ctx)
	local widgetState = ctx.widgetState
	local uiState = ctx.uiState
	local playSound = ctx.playSound
	local trackSliderDrag = ctx.trackSliderDrag
	local WG = ctx.WG

	local root = doc:GetElementById("tf-grid-root")
	widgetState.gridRootEl = root
	local S = {}
	widgetState.grid = S
	-- last value written per element, so a frame with no change writes nothing
	local shown = {}

	local function placer()
		return WG.FeaturePlacer
	end

	local function gridApi()
		local fp = placer()
		return fp and fp.grid
	end

	local function state()
		local fp = placer()
		return fp and fp.getState()
	end

	local function set(fields)
		local api = gridApi()
		if api then
			api.set(fields)
		end
	end

	local function setClass(id, class, on)
		local key = id .. "." .. class
		on = on and true or false
		if shown[key] ~= on then
			local el = doc:GetElementById(id)
			if el then
				el:SetClass(class, on)
				shown[key] = on
			end
		end
	end

	local function setValue(id, value)
		if shown[id] ~= value then
			local el = doc:GetElementById(id)
			if el then
				el:SetAttribute("value", value)
				shown[id] = value
			end
		end
	end

	function S.sync()
		local st = state()
		local g = st and st.grid
		if not g then
			return
		end
		setClass("btn-grid-show", "active", st.gridOverlay)
		setClass("btn-grid-snap", "active", st.gridSnap)
		for i = 1, 4 do
			setClass("btn-grid-slot-" .. i, "active", st.gridSlot == i)
		end
		for _, n in ipairs(M.CELL_PRESETS) do
			setClass("btn-grid-cell-" .. n, "active", g.cellX == n)
		end
		for _, n in ipairs(M.SUBS) do
			setClass("btn-grid-sub-" .. n, "active", g.sub == n)
		end
		for _, n in ipairs(M.MAJORS) do
			setClass("btn-grid-major-" .. n, "active", g.major == n)
		end
		for _, n in ipairs(M.YAW_STEPS) do
			setClass("btn-grid-yaw-" .. n, "active", g.alignYaw and g.yawStep == n)
			setClass("btn-grid-yaw-" .. n, "unavailable", not g.alignYaw)
		end
		for _, name in ipairs(M.TARGETS) do
			setClass("btn-grid-target-" .. name, "active", g.target == name)
		end
		for _, name in ipairs(M.STEPS) do
			setClass("btn-grid-step-" .. name, "active", g.step == name)
		end
		setClass("btn-grid-step-block", "unavailable", g.major <= 1)
		setClass("btn-grid-step-sub", "unavailable", g.sub <= 1)
		setClass("btn-grid-plane-off", "active", not g.plane)
		setClass("btn-grid-plane-on", "active", g.plane)
		setClass("grid-plane-controls", "hidden", not g.plane)
		setClass("grid-cellz-row", "hidden", g.linked)
		setClass("btn-grid-linked", "active", g.linked)
		setClass("btn-grid-align", "active", g.alignYaw)
		setClass("btn-grid-turns", "active", g.randomTurns)
		setClass("btn-grid-turns", "unavailable", not g.alignYaw)
		setClass("btn-grid-one", "active", g.oneEach)
		setClass("btn-grid-edit", "active", st.gridEdit)
		for name, pick in pairs(M.PICKS) do
			setClass("btn-grid-pick-" .. name, "active", st.gridPick == pick)
		end

		local pickText = st.gridPick and M.PICK_TEXT[st.gridPick] or (st.gridEdit and "Drag the handles at the origin")
		setClass("grid-pick-status", "hidden", not pickText)
		if pickText and shown.pickText ~= pickText then
			local el = doc:GetElementById("grid-pick-status")
			if el then
				el.inner_rml = pickText
				shown.pickText = pickText
			end
		end

		local readout = M.readout(g)
		if shown.readout ~= readout then
			local el = doc:GetElementById("grid-readout")
			if el then
				el.inner_rml = readout
				shown.readout = readout
			end
		end

		-- The dial face turns the way the grid does seen from above.
		local turn = "rotate(" .. tostring(-g.rot) .. "deg)"
		if shown.turn ~= turn then
			local face = doc:GetElementById("grid-dial-face")
			if face then
				face.style.transform = turn
				shown.turn = turn
			end
		end

		uiState.updatingFromCode = true
		for _, s in ipairs(M.SLIDERS) do
			local id = "slider-grid-" .. s.id
			local v = tostring(math.floor((g[s.field] or 0) / s.scale + 0.5))
			if uiState.draggingSlider ~= id then
				setValue(id, v)
			end
			setValue(id .. "-numbox", v)
		end
		uiState.updatingFromCode = false
	end

	-- A press on the dial turns the grid toward the pointer until the button comes up.
	local function dialFollow()
		local dial = S.dialHeld
		if not dial then
			return
		end
		if widgetState.stillHeld(dial) == false then
			S.dialHeld = nil
			return
		end
		local mx, my = Spring.GetMouseState()
		local _, vsy = Spring.GetViewGeometry()
		local cx = dial.absolute_left + dial.offset_width * 0.5
		local cy = dial.absolute_top + dial.offset_height * 0.5
		local dx, dy = mx - cx, (vsy - my) - cy
		if dx * dx + dy * dy < 16 then
			return
		end
		local _, _, _, shift = Spring.GetModKeyState()
		set({ rot = M.dialAngle(dx, dy, shift and 15 or 1) })
	end

	-- Once a frame from the panel: follows the dial and mirrors the grid while the window is up.
	function S.tick()
		if not widgetState.gridOpen then
			return
		end
		dialFollow()
		S.sync()
	end

	local function setOpen(open)
		widgetState.gridOpen = open and true or false
		if root then
			root:SetClass("hidden", not open)
		end
		if widgetState.dmHandle then
			widgetState.dmHandle.gridWindowVisible = widgetState.gridOpen
		end
		local api = gridApi()
		if api then
			api.setWindowOpen(widgetState.gridOpen)
			if not open then
				api.setPick(nil)
				api.setEdit(false)
			end
		end
		S.dialHeld = nil
		if open then
			shown = {}
			S.sync()
		end
	end
	S.setOpen = setOpen
	widgetState.windowToggles = widgetState.windowToggles or {}
	widgetState.windowToggles["tf-grid-root"] = function()
		setOpen(not widgetState.gridOpen)
	end

	local function onDown(id, fn)
		local el = doc:GetElementById(id)
		if el then
			el:AddEventListener("mousedown", function(event)
				fn(el)
				event:StopPropagation()
			end, false)
		end
	end

	for _, id in ipairs({ "btn-fp-grid-open", "btn-fp-grid-open-display" }) do
		onDown(id, function()
			setOpen(not widgetState.gridOpen)
			playSound(widgetState.gridOpen and "panelOpen" or "click")
		end)
	end
	onDown("btn-grid-close", function()
		playSound("click")
		setOpen(false)
	end)

	onDown("btn-grid-show", function()
		local fp, st = placer(), state()
		if fp and st then
			fp.setGridOverlay(not st.gridOverlay)
			playSound(st.gridOverlay and "toggleOff" or "toggleOn")
		end
	end)
	onDown("btn-grid-snap", function()
		local fp, st = placer(), state()
		if fp and st then
			fp.setGridSnap(not st.gridSnap)
			playSound(st.gridSnap and "toggleOff" or "toggleOn")
		end
	end)
	for i = 1, 4 do
		onDown("btn-grid-slot-" .. i, function()
			local api = gridApi()
			if api then
				api.setSlot(i)
				playSound("click")
			end
		end)
	end

	local function chip(id, fields)
		onDown(id, function()
			set(fields)
			playSound("click")
		end)
	end
	for _, n in ipairs(M.CELL_PRESETS) do
		chip("btn-grid-cell-" .. n, { cellX = n, cellZ = n })
	end
	for _, n in ipairs(M.SUBS) do
		chip("btn-grid-sub-" .. n, { sub = n })
	end
	for _, n in ipairs(M.MAJORS) do
		chip("btn-grid-major-" .. n, { major = n })
	end
	for _, n in ipairs(M.YAW_STEPS) do
		chip("btn-grid-yaw-" .. n, { yawStep = n, alignYaw = true })
	end
	for _, name in ipairs(M.TARGETS) do
		chip("btn-grid-target-" .. name, { target = name })
	end
	for _, name in ipairs(M.STEPS) do
		chip("btn-grid-step-" .. name, { step = name })
	end
	chip("btn-grid-plane-off", { plane = false })
	chip("btn-grid-plane-on", { plane = true })
	chip("btn-grid-turn-0", { rot = 0 })

	local function live(fn)
		return function()
			local st = state()
			if st and st.grid then
				fn(st.grid)
				playSound("click")
			end
		end
	end
	onDown(
		"btn-grid-cell-half",
		live(function(g)
			set({ cellX = g.cellX / 2, cellZ = g.cellZ / 2 })
		end)
	)
	onDown(
		"btn-grid-cell-double",
		live(function(g)
			set({ cellX = g.cellX * 2, cellZ = g.cellZ * 2 })
		end)
	)
	for name, delta in pairs(M.TURNS) do
		onDown(
			"btn-grid-turn-" .. name,
			live(function(g)
				set({ rot = g.rot + delta })
			end)
		)
	end
	for id, field in pairs({
		["btn-grid-linked"] = "linked",
		["btn-grid-align"] = "alignYaw",
		["btn-grid-turns"] = "randomTurns",
		["btn-grid-one"] = "oneEach",
	}) do
		onDown(
			id,
			live(function(g)
				set({ [field] = not g[field] })
			end)
		)
	end

	for name, pick in pairs(M.PICKS) do
		onDown("btn-grid-pick-" .. name, function()
			local api, st = gridApi(), state()
			if api and st then
				api.setEdit(false)
				api.setPick(st.gridPick ~= pick and pick or nil)
				playSound("click")
			end
		end)
	end
	onDown("btn-grid-edit", function()
		local api, st = gridApi(), state()
		if api and st then
			api.setPick(nil)
			api.setEdit(not st.gridEdit)
			playSound("click")
		end
	end)
	for id, call in pairs({
		["btn-grid-fit"] = "fit",
		["btn-grid-recentre"] = "recentre",
		["btn-grid-reset"] = "reset",
	}) do
		onDown(id, function()
			local api = gridApi()
			if api then
				playSound(api[call]() == false and "reset" or "click")
			end
		end)
	end

	onDown("grid-dial", function(el)
		S.dialHeld = el
		widgetState.markHeld(el)
	end)

	local function setField(s, sliderValue)
		set({ [s.field] = sliderValue * s.scale })
	end
	for _, s in ipairs(M.SLIDERS) do
		local id = "slider-grid-" .. s.id
		local sl = doc:GetElementById(id)
		if sl then
			trackSliderDrag(sl, id)
			sl:AddEventListener("change", function(event)
				if uiState.updatingFromCode then
					return
				end
				setField(s, tonumber(sl:GetAttribute("value")) or 0)
				event:StopPropagation()
			end, false)
			for dir, suffix in ipairs({ "down", "up" }) do
				onDown("btn-grid-" .. s.id .. "-" .. suffix, function()
					local v = (tonumber(sl:GetAttribute("value")) or 0) + (dir == 1 and -1 or 1) * s.step
					local lo, hi = tonumber(sl:GetAttribute("min")) or 0, tonumber(sl:GetAttribute("max")) or 100
					if s.wrap then
						v = v % s.wrap
					else
						v = math.max(lo, math.min(hi, v))
					end
					setField(s, v)
					playSound("click")
				end)
			end
			local box = doc:GetElementById(id .. "-numbox")
			if box then
				box:AddEventListener("change", function(event)
					if uiState.updatingFromCode then
						return
					end
					local v = tonumber(box:GetAttribute("value"))
					if v then
						setField(s, v)
					end
					event:StopPropagation()
				end, false)
			end
		end
	end

	if root then
		root:SetClass("hidden", not widgetState.gridOpen)
	end
end

return M

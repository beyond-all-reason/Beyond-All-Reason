-- tf_lights.lua: light placer and light library wiring for the gui_terraform_brush panel
local M = {}

-- RmlUi listener closures can run outside the widget env, where bare globals
-- are nil: capture what they use as upvalues.
local WG = WG
local Spring = Spring

-- Color palette, shared by the swatch click handlers and the guide hints.
local PALETTE = {
	-- Row 1: neutrals + warm-to-cool spectrum (18)
	{ 1.0, 1.0, 1.0, "#FFFFFF", "White" },
	{ 0.88, 0.88, 0.88, "#E0E0E0", "Light Gray" },
	{ 0.53, 0.53, 0.53, "#888888", "Gray" },
	{ 0.33, 0.33, 0.33, "#555555", "Dark Gray" },
	{ 0.2, 0.2, 0.2, "#333333", "Charcoal" },
	{ 0.11, 0.11, 0.11, "#1D1D1D", "Near Black" },
	{ 0.03, 0.02, 0.02, "#080606", "Black" },
	{ 1.0, 0.0, 0.0, "#FF0000", "Red" },
	{ 1.0, 0.27, 0.0, "#FF4400", "Red-Orange" },
	{ 1.0, 0.53, 0.0, "#FF8800", "Orange" },
	{ 1.0, 0.8, 0.0, "#FFCC00", "Gold" },
	{ 1.0, 0.93, 0.33, "#FFEE54", "Yellow" },
	{ 0.53, 1.0, 0.0, "#88FF00", "Lime" },
	{ 0.0, 1.0, 0.0, "#00FF00", "Green" },
	{ 0.0, 1.0, 0.8, "#00FFCC", "Aquamarine" },
	{ 0.0, 0.8, 1.0, "#00CCFF", "Sky Blue" },
	{ 0.0, 0.53, 1.0, "#0088FF", "Dodger Blue" },
	{ 0.0, 0.0, 1.0, "#0000FF", "Blue" },
	-- Row 2: warm tones, pinks/purples, pastels (18)
	{ 1.0, 1.0, 0.8, "#FFFFCC", "Cream" },
	{ 1.0, 0.88, 0.69, "#FFE0B0", "Peach" },
	{ 1.0, 0.78, 0.49, "#FFC87C", "Light Apricot" },
	{ 1.0, 0.67, 0.27, "#FFAA44", "Sandy Orange" },
	{ 0.8, 0.4, 0.0, "#CC6600", "Brown Orange" },
	{ 0.53, 0.27, 0.0, "#884400", "Saddle Brown" },
	{ 0.27, 0.13, 0.0, "#442200", "Dark Brown" },
	{ 1.0, 0.0, 0.53, "#FF0088", "Hot Pink" },
	{ 1.0, 0.0, 1.0, "#FF00FF", "Magenta" },
	{ 0.53, 0.0, 1.0, "#8800FF", "Purple" },
	{ 0.64, 0.11, 0.89, "#A41DE2", "Violet" },
	{ 0.4, 0.27, 0.8, "#6644CC", "Indigo" },
	{ 0.0, 1.0, 1.0, "#00FFFF", "Cyan" },
	{ 0.67, 1.0, 0.8, "#AAFFCC", "Mint" },
	{ 0.8, 0.87, 1.0, "#CCDDFF", "Lavender" },
	{ 1.0, 0.8, 0.87, "#FFCCDD", "Pink" },
	{ 0.87, 0.8, 1.0, "#DDCCFF", "Lilac" },
	{ 0.8, 1.0, 0.87, "#CCFFDD", "Honeydew" },
	-- Row 3: BAR theme + warm/cool light presets (18)
	{ 0.17, 0.65, 0.92, "#2BA5EA", "Armada Blue" },
	{ 0.99, 0.75, 0.30, "#FDC04C", "BAR Yellow" },
	{ 0.27, 0.92, 0.17, "#46EA2B", "BAR HP Green" },
	{ 0.42, 0.35, 0.0, "#6B5A00", "Buildtime Dark" },
	{ 0.16, 0.16, 0.16, "#282828", "BAR Border" },
	{ 1.0, 0.93, 0.87, "#FFEEDD", "Warm White" },
	{ 1.0, 0.83, 0.63, "#FFD4A0", "Candle" },
	{ 1.0, 0.73, 0.47, "#FFBB77", "Tungsten" },
	{ 1.0, 0.6, 0.27, "#FF9944", "Sunset" },
	{ 1.0, 0.47, 0.13, "#FF7722", "Amber" },
	{ 0.87, 0.33, 0.0, "#DD5500", "Deep Orange" },
	{ 0.93, 0.93, 1.0, "#EEEEFF", "Cool White" },
	{ 0.8, 0.8, 1.0, "#CCCCFF", "Pale Blue" },
	{ 0.67, 0.73, 1.0, "#AABBFF", "Soft Blue" },
	{ 0.53, 0.6, 0.87, "#8899DD", "Steel Blue" },
	{ 0.4, 0.47, 0.73, "#6677BB", "Slate" },
	{ 0.27, 0.33, 0.6, "#445599", "Night Blue" },
	{ 0.13, 0.2, 0.47, "#223377", "Midnight" },
}

function M.attach(doc, ctx)
	local widgetState = ctx.widgetState
	local WG = ctx.WG
	local playSound = ctx.playSound
	local trackSliderDrag = ctx.trackSliderDrag
	local guideHints = ctx.guideHints
	local GetMouseState = Spring.GetMouseState
	local TraceScreenRay = Spring.TraceScreenRay
	-- Light Placer controls

	widgetState.lightControlsEl = doc:GetElementById("tf-light-controls")

	-- Drag tracking only; slider change events are wired in the RML (data-event-change).
	for _, sid in ipairs({
		"lp-color-r",
		"lp-color-g",
		"lp-color-b",
		"lp-brightness",
		"lp-light-radius",
		"lp-elevation",
		"lp-theta",
		"lp-beam-length",
		"lp-count",
		"lp-cadence",
		"lp-brush-radius",
		"lp-history",
		"lp-anim-motion-1",
		"lp-anim-motion-2",
		"lp-anim-glow-1",
		"lp-anim-glow-2",
		"lp-haze",
		"lp-shine",
		"lp-models",
	}) do
		local sl = doc:GetElementById("slider-" .. sid)
		if sl then
			trackSliderDrag(sl, sid)
		end
	end
	for _, entry in ipairs({
		{ "lp-slider-symmetry-radial-count", "lp-symmetry-radial-count" },
		{ "lp-slider-symmetry-mirror-angle", "lp-symmetry-mirror-angle" },
	}) do
		local sl = doc:GetElementById(entry[1])
		if sl then
			trackSliderDrag(sl, entry[2])
		end
	end

	-- Per-swatch guide hints (the click handlers are wired in the RML).
	for idx, c in ipairs(PALETTE) do
		guideHints["lp-swatch-" .. idx] = c[5] .. " " .. c[4]
	end

	guideHints["btn-lp-soft"] =
		"Soft light with no bright dot: no haze, no shine, and the light lifted to a third of its radius. Keep brightness at 0.5 or less."
	guideHints["slider-lp-haze"] = "Glow in the air around the light. 0 leaves only the light on surfaces."
	guideHints["slider-lp-shine"] = "Shiny streak on the ground towards the camera."
	guideHints["slider-lp-models"] = "How strongly models and scenery take the light. Lower it when rocks burn white."
	guideHints["btn-lp-anim-still"] = "New lights stand still."
	guideHints["btn-lp-anim-lighthouse"] = "New cones and beams turn all the way round, like a lighthouse."
	guideHints["btn-lp-anim-scanner"] = "New cones and beams swing left and right around their aim."
	guideHints["btn-lp-anim-drift"] = "New lights slide out along their yaw and back."
	guideHints["btn-lp-anim-float"] =
		"New lights wander around their spot. Costs nothing on point lights, so it suits big clouds."
	guideHints["btn-lp-anim-steady"] = "New lights keep their brightness."
	guideHints["btn-lp-anim-pulse"] = "New lights fade down and up in a smooth cycle."
	guideHints["btn-lp-anim-flicker"] = "New lights waver at random, like fire."
	guideHints["btn-lp-anim-random"] =
		"Each new light starts at its own point of the cycle, so a group does not move as one."
	guideHints["btn-lp-anim-play"] = "Lights keep moving while the game is paused."
	guideHints["slider-lp-anim-motion-1"] =
		"Lighthouse: degrees per second, negative turns the other way. Scanner, drift and float: seconds for one cycle."
	guideHints["slider-lp-anim-motion-2"] = "Scanner: how far it swings to each side. Drift and float: how far it goes."
	guideHints["slider-lp-anim-glow-1"] = "Pulse: seconds for one cycle. Flicker: changes per second."
	guideHints["slider-lp-anim-glow-2"] = "How much of the brightness the light loses at its dimmest."

	-- Light Library floating window. The preset lists are built here, not with data-for.
	widgetState.lightLibraryRootEl = doc:GetElementById("tf-light-library-root")
	local llBuiltinList = doc:GetElementById("ll-builtin-list")
	local llUserList = doc:GetElementById("ll-user-list")
	local llSearchInput = doc:GetElementById("ll-search-input")

	local function getLLSearchFilter()
		if llSearchInput then
			local val = llSearchInput:GetAttribute("value") or ""
			return val:lower()
		end
		return ""
	end

	-- Fill the builtin presets list
	local function populateBuiltinPresets(filter)
		if not llBuiltinList or not WG.LightPlacer then
			return
		end
		filter = filter or getLLSearchFilter()
		llBuiltinList.inner_rml = ""
		local presets = WG.LightPlacer.getBuiltinPresets()
		if not presets then
			return
		end
		local shown = {}
		for i, preset in ipairs(presets) do
			local name = preset.name or "Unnamed"
			if
				filter == ""
				or name:lower():find(filter, 1, true)
				or (preset.desc or ""):lower():find(filter, 1, true)
			then
				shown[#shown + 1] = { idx = i, preset = preset }
			end
		end
		for _, entry in ipairs(shown) do
			local i = entry.idx
			local preset = entry.preset
			local itemId = "ll-builtin-" .. i
			local html = '<div id="'
				.. itemId
				.. '" class="ll-preset-item">'
				.. '<div class="ll-preset-name">'
				.. (preset.name or "Unnamed")
				.. "</div>"
				.. '<div class="ll-preset-desc">'
				.. (preset.desc or "")
				.. " ("
				.. #preset.lights
				.. " lights)</div>"
				.. "</div>"
			llBuiltinList.inner_rml = llBuiltinList.inner_rml .. html
		end
		-- One click closure per row, bound after the list is filled
		for _, entry in ipairs(shown) do
			local i = entry.idx
			local preset = entry.preset
			local item = doc:GetElementById("ll-builtin-" .. i)
			if item then
				item:AddEventListener("click", function(event)
					playSound("click")
					widgetState.lightLibrarySelectedPreset = preset
					if WG.LightPlacer and WG.LightPlacer.setPendingPreset then
						WG.LightPlacer.setPendingPreset(preset)
					end
					for _, e2 in ipairs(shown) do
						local el = doc:GetElementById("ll-builtin-" .. e2.idx)
						if el then
							el:SetClass("selected", e2.idx == i)
						end
					end
					event:StopPropagation()
				end, false)
				item:AddEventListener("dblclick", function(event)
					playSound("apply")
					if WG.LightPlacer then
						local mx, my = GetMouseState()
						local _, coords = TraceScreenRay(mx, my, true)
						if coords then
							WG.LightPlacer.placePreset(preset, coords[1], coords[3])
						end
					end
					event:StopPropagation()
				end, false)
			end
		end
	end

	-- Fill the user presets list
	local function populateUserPresets(filter)
		if not llUserList or not WG.LightPlacer then
			return
		end
		filter = filter or getLLSearchFilter()
		llUserList.inner_rml = ""
		local presets = WG.LightPlacer.listUserPresets()
		if not presets or #presets == 0 then
			llUserList.inner_rml =
				'<div class="text-xs text-keybind" style="padding: 4dp;">No saved user presets yet.</div>'
			return
		end
		local shown = {}
		for i, p in ipairs(presets) do
			local name = p.name or "?"
			if filter == "" or name:lower():find(filter, 1, true) then
				shown[#shown + 1] = { idx = i, p = p }
			end
		end
		for _, entry in ipairs(shown) do
			local i = entry.idx
			local p = entry.p
			local itemId = "ll-user-" .. i
			local html = '<div id="'
				.. itemId
				.. '" class="ll-preset-item">'
				.. '<div class="ll-preset-name">'
				.. (p.name or "?")
				.. "</div>"
				.. "</div>"
			llUserList.inner_rml = llUserList.inner_rml .. html
		end
		for _, entry in ipairs(shown) do
			local i = entry.idx
			local p = entry.p
			local item = doc:GetElementById("ll-user-" .. i)
			if item then
				item:AddEventListener("click", function(event)
					playSound("click")
					local data = WG.LightPlacer.loadPresetFile(p.path)
					if data then
						widgetState.lightLibrarySelectedPreset = data
						if WG.LightPlacer.setPendingPreset then
							WG.LightPlacer.setPendingPreset(data)
						end
					end
					for _, e2 in ipairs(shown) do
						local el = doc:GetElementById("ll-user-" .. e2.idx)
						if el then
							el:SetClass("selected", e2.idx == i)
						end
					end
					event:StopPropagation()
				end, false)
				item:AddEventListener("dblclick", function(event)
					playSound("apply")
					local data = WG.LightPlacer.loadPresetFile(p.path)
					if data and WG.LightPlacer then
						local mx, my = GetMouseState()
						local _, coords = TraceScreenRay(mx, my, true)
						if coords then
							WG.LightPlacer.placePreset(data, coords[1], coords[3])
						end
					end
					event:StopPropagation()
				end, false)
			end
		end
	end

	-- Hemisphere orientation globe: drag to set pitch/yaw, plus SDL focus/blur on the numboxes.
	local globeEl = doc:GetElementById("lp-orient-globe")
	local globeDragging = false
	local orientPitchInput = doc:GetElementById("lp-orient-pitch-input")
	local orientYawInput = doc:GetElementById("lp-orient-yaw-input")
	-- Same keyboard capture the panel's other text fields get, or the game eats
	-- every keystroke and these cannot be typed into (see widgetState.wireTextInput).
	ctx.widgetState.wireTextInput(orientPitchInput)
	ctx.widgetState.wireTextInput(orientYawInput)

	local function applyGlobeDirection()
		if not globeEl then
			return
		end
		local mx, my = GetMouseState()
		local vsy = select(2, Spring.GetViewGeometry())
		local rml_my = vsy - my
		local gl = globeEl.absolute_left
		local gt = globeEl.absolute_top
		local gw = globeEl.offset_width
		local gh = globeEl.offset_height
		if not gw or gw <= 0 or not gh or gh <= 0 then
			return
		end
		local nx = ((mx - gl) / gw) * 2 - 1
		local ny = ((rml_my - gt) / gh) * 2 - 1
		local len = math.sqrt(nx * nx + ny * ny)
		if len > 1 then
			nx = nx / len
			ny = ny / len
			len = 1
		end
		local pitch_deg
		if len < 0.001 then
			pitch_deg = -90
		else
			pitch_deg = -(math.acos(math.max(0, math.min(1, len))) * 180 / math.pi)
		end
		local yaw_deg
		if len >= 0.001 then
			yaw_deg = math.atan2(nx, -ny) * 180 / math.pi
			if yaw_deg < 0 then
				yaw_deg = yaw_deg + 360
			end
		else
			local s = WG.LightPlacer and WG.LightPlacer.getState()
			yaw_deg = s and s.yaw or 0
		end
		if WG.LightPlacer then
			WG.LightPlacer.setPitch(pitch_deg)
			WG.LightPlacer.setYaw(yaw_deg)
		end
	end

	if globeEl then
		globeEl:AddEventListener("mousedown", function(event)
			local p = event.parameters
			if p and p.button == 0 then
				globeDragging = true
				widgetState.markHeld(globeEl)
				applyGlobeDirection()
			end
			event:StopPropagation()
		end, false)
	end
	doc:AddEventListener("mousemove", function()
		if globeDragging then
			-- The mouseup below only hears a release over this document; one over the world
			-- clears the globe's `:active` instead.
			if widgetState.stillHeld(globeEl) == false then
				globeDragging = false
				return
			end
			applyGlobeDirection()
		end
	end, false)
	doc:AddEventListener("mouseup", function(event)
		local p = event.parameters
		if p and p.button == 0 then
			globeDragging = false
		end
	end, false)

	-- Pitch/Yaw direct-entry numboxes
	local function wireOrientNumbox(inputEl, setter, clampLo, clampHi)
		if not inputEl then
			return
		end
		local function applyVal()
			local raw = inputEl:GetAttribute("value")
			local val = tonumber(raw)
			if not val then
				return
			end
			val = math.max(clampLo, math.min(clampHi, val))
			if WG.LightPlacer then
				WG.LightPlacer[setter](val)
			end
		end
		inputEl:AddEventListener("focus", function()
			Spring.SDLStartTextInput()
			widgetState.focusedRmlInput = inputEl
		end, false)
		inputEl:AddEventListener("blur", function()
			applyVal()
			Spring.SDLStopTextInput()
			widgetState.focusedRmlInput = nil
		end, false)
		-- Through widgetState, not RmlUi directly: this listener is dispatched by
		-- RmlUi and has no globals, so a bare `RmlUi.key_identifier` here reads
		-- nil and Enter dies silently. The host resolves the id once.
		inputEl:AddEventListener("keydown", function(event)
			if widgetState.isReturnEvent and widgetState.isReturnEvent(event) then
				applyVal()
				inputEl:Blur()
			end
		end, false)
	end
	wireOrientNumbox(orientPitchInput, "setPitch", -90, 90)
	wireOrientNumbox(orientYawInput, "setYaw", 0, 360)

	-- Palette and list fillers go through widgetState for the onLp*/onLl* handlers in
	-- initialModel: Recoil forbids adding function keys after OpenDataModel.
	widgetState.lpPalette = PALETTE
	widgetState.lpPopulateBuiltinPresets = populateBuiltinPresets
	widgetState.lpPopulateUserPresets = populateUserPresets
end

function M.sync(doc, ctx, lpState, setSummary)
	if ctx.syncTBMirrorControls then
		ctx.syncTBMirrorControls(doc, "lp")
	end
	local widgetState = ctx.widgetState
	local uiState = ctx.uiState
	local WG = ctx.WG
	local syncAndFlash = ctx.syncAndFlash
	-- btn-lights and the type/mode/distribution buttons get their active state from
	-- data-class-active in the RML. Sync the shape button to LightPlacer's shape.
	local getCachedEl = ctx.getCachedEl
	local dm = widgetState.dmHandle
	if dm then
		local shp = lpState.shape or "circle"
		if dm.activeShape ~= shp then
			dm.activeShape = shp
		end
	end
	-- Show/hide direction/theta/beam/scatter sections via dm flags (data-if in RML)
	if dm then
		local lt = lpState.lightType or "point"
		if dm.lpLightType ~= lt then
			dm.lpLightType = lt
		end
		local md = lpState.mode or "place"
		if dm.lpMode ~= md then
			dm.lpMode = md
		end
		local dist = lpState.distribution or "random"
		if dm.lpDistMode ~= dist then
			dm.lpDistMode = dist
		end
		local tbs = WG.TerraformBrush and WG.TerraformBrush.getState and WG.TerraformBrush.getState() or {}
		local sr = tbs.symmetryRadial and true or false
		if dm.lpSymmetryRadial ~= sr then
			dm.lpSymmetryRadial = sr
		end
	end
	-- Gray out scatter + distribution for cone/beam (they only support single placement)
	local directedLight = lpState.lightType == "cone" or lpState.lightType == "beam"
	if directedLight and lpState.mode == "scatter" then
		if WG.LightPlacer then
			WG.LightPlacer.setMode("point")
		end
	end
	-- data-class-lp-unavailable="lpDirectedLight" drives the greyout in the RML.
	if dm and dm.lpDirectedLight ~= directedLight then
		dm.lpDirectedLight = directedLight
	end
	-- Distribution buttons use data-class-active; labels are {{lp...Str}} bindings in the RML.
	if widgetState.dmHandle then
		local dm = widgetState.dmHandle
		local v = string.format("%.1f", lpState.brightness)
		if dm.lpBrightnessStr ~= v then
			dm.lpBrightnessStr = v
		end
		v = tostring(math.floor(lpState.lightRadius))
		if dm.lpLightRadiusStr ~= v then
			dm.lpLightRadiusStr = v
		end
		v = tostring(math.floor(lpState.elevation))
		if dm.lpElevationStr ~= v then
			dm.lpElevationStr = v
		end
		v = tostring(lpState.lightCount)
		if dm.lpCountStr ~= v then
			dm.lpCountStr = v
		end
		v = tostring(lpState.cadence or 1)
		if dm.lpCadenceStr ~= v then
			dm.lpCadenceStr = v
		end
		v = tostring(math.floor(lpState.radius))
		if dm.lpBrushRadiusStr ~= v then
			dm.lpBrushRadiusStr = v
		end
	end
	if dm then
		local soft = lpState.soft and true or false
		if dm.lpSoft ~= soft then
			dm.lpSoft = soft
		end
		local v = string.format("%.2f", lpState.scattering or 1)
		if dm.lpHazeStr ~= v then
			dm.lpHazeStr = v
		end
		v = string.format("%.2f", lpState.specular or 1)
		if dm.lpShineStr ~= v then
			dm.lpShineStr = v
		end
		v = string.format("%.2f", lpState.modelfactor or 1)
		if dm.lpModelsStr ~= v then
			dm.lpModelsStr = v
		end
	end
	-- Animation looks: chips, slider labels and which sliders show.
	local look = lpState.look
	if dm and look then
		local function set(field, v)
			if dm[field] ~= v then
				dm[field] = v
			end
		end
		set("lpAnimMotion", look.motion.name)
		set("lpAnimGlow", look.glow.name)
		for _, g in ipairs({ { "Motion", look.motion }, { "Glow", look.glow } }) do
			for i = 1, 2 do
				local s = g[2][i]
				local field = "lpAnim" .. g[1] .. i
				set(field, s ~= nil)
				if s then
					set(field .. "Label", s.label)
					set(field .. "Str", s.text)
				end
			end
		end
		set("lpAnimRandomPhase", lpState.randomPhase and true or false)
		---@type table?
		local animator = WG.LightAnimator
		set("lpAnimPlayPaused", animator ~= nil and animator.getPlayPaused())
	end
	-- Re-sync values that change outside the UI (Ctrl/Shift/Space/Alt/R/G/B+Scroll).
	-- syncAndFlash skips the slider being dragged.
	if syncAndFlash then
		uiState.updatingFromCode = true
		syncAndFlash(
			getCachedEl(doc, "slider-lp-brush-radius"),
			"lp-brush-radius",
			tostring(math.floor(lpState.radius))
		)
		syncAndFlash(
			getCachedEl(doc, "slider-lp-brightness"),
			"lp-brightness",
			tostring(math.floor(lpState.brightness * 100 + 0.5))
		)
		syncAndFlash(
			getCachedEl(doc, "slider-lp-light-radius"),
			"lp-light-radius",
			tostring(math.floor(lpState.lightRadius))
		)
		syncAndFlash(getCachedEl(doc, "slider-lp-elevation"), "lp-elevation", tostring(math.floor(lpState.elevation)))
		syncAndFlash(getCachedEl(doc, "slider-lp-count"), "lp-count", tostring(lpState.lightCount))
		local cadencePos = tostring(ctx.cadenceToSlider(lpState.cadence or 1))
		syncAndFlash(getCachedEl(doc, "slider-lp-cadence"), "lp-cadence", cadencePos)
		syncAndFlash(
			getCachedEl(doc, "slider-lp-color-r"),
			"lp-color-r",
			tostring(math.floor((lpState.color[1] or 0) * 1000 + 0.5))
		)
		syncAndFlash(
			getCachedEl(doc, "slider-lp-color-g"),
			"lp-color-g",
			tostring(math.floor((lpState.color[2] or 0) * 1000 + 0.5))
		)
		syncAndFlash(
			getCachedEl(doc, "slider-lp-color-b"),
			"lp-color-b",
			tostring(math.floor((lpState.color[3] or 0) * 1000 + 0.5))
		)
		do
			local tbs = WG.TerraformBrush and WG.TerraformBrush.getState and WG.TerraformBrush.getState() or {}
			syncAndFlash(
				getCachedEl(doc, "lp-slider-symmetry-radial-count"),
				"lp-symmetry-radial-count",
				tostring(tbs.symmetryRadialCount or 2)
			)
			syncAndFlash(
				getCachedEl(doc, "lp-slider-symmetry-mirror-angle"),
				"lp-symmetry-mirror-angle",
				tostring(math.floor(tbs.symmetryMirrorAngle or 0))
			)
		end
		local function pct(v)
			return tostring(math.floor((v or 1) * 100 + 0.5))
		end
		syncAndFlash(getCachedEl(doc, "slider-lp-haze"), "lp-haze", pct(lpState.scattering))
		syncAndFlash(getCachedEl(doc, "slider-lp-shine"), "lp-shine", pct(lpState.specular))
		syncAndFlash(getCachedEl(doc, "slider-lp-models"), "lp-models", pct(lpState.modelfactor))
		if look then
			for _, g in ipairs({ "motion", "glow" }) do
				for i = 1, 2 do
					local s = look[g][i]
					if s then
						local key = "lp-anim-" .. g .. "-" .. i
						syncAndFlash(getCachedEl(doc, "slider-" .. key), key, tostring(s.pos))
					end
				end
			end
		end
		local setNum = function(id, v)
			local el = getCachedEl(doc, id)
			if el then
				ctx.setAttr(el, "value", v)
			end
		end
		setNum("slider-lp-brush-radius-numbox", tostring(math.floor(lpState.radius)))
		setNum("slider-lp-brightness-numbox", tostring(lpState.brightness))
		setNum("slider-lp-light-radius-numbox", tostring(math.floor(lpState.lightRadius)))
		setNum("slider-lp-elevation-numbox", tostring(math.floor(lpState.elevation)))
		setNum("slider-lp-count-numbox", tostring(lpState.lightCount))
		setNum("slider-lp-cadence-numbox", cadencePos)
		setNum("slider-lp-color-r-numbox", tostring(lpState.color[1]))
		setNum("slider-lp-color-g-numbox", tostring(lpState.color[2]))
		setNum("slider-lp-color-b-numbox", tostring(lpState.color[3]))
		uiState.updatingFromCode = false
	end
	-- Color preview: background-color set directly
	local colorPreview = doc and getCachedEl(doc, "lp-color-preview")
	if colorPreview then
		local cr = math.floor(lpState.color[1] * 255)
		local cg = math.floor(lpState.color[2] * 255)
		local cb = math.floor(lpState.color[3] * 255)
		ctx.setAttr(colorPreview, "style", string.format("background-color: #%02x%02x%02x;", cr, cg, cb))
	end
	-- Placed count is the {{lpPlacedCountStr}} binding in the RML.
	if widgetState.dmHandle and WG.LightPlacer then
		local v = tostring(WG.LightPlacer.getPlacedCount())
		if widgetState.dmHandle.lpPlacedCountStr ~= v then
			widgetState.dmHandle.lpPlacedCountStr = v
		end
	end
	-- Light history slider sync
	local sliderLpHist = doc and getCachedEl(doc, "slider-lp-history")
	if sliderLpHist and uiState.draggingSlider ~= "lp-history" then
		uiState.updatingFromCode = true
		local totalSteps = (lpState.undoCount or 0) + (lpState.redoCount or 0)
		local maxVal = math.min(totalSteps, 400)
		if maxVal < 1 then
			maxVal = 1
		end
		ctx.setAttr(sliderLpHist, "max", tostring(maxVal))
		ctx.setAttr(sliderLpHist, "value", tostring(lpState.undoCount or 0))
		uiState.updatingFromCode = false
	end

	-- Globe orientation indicator sync
	local globeInd = doc and getCachedEl(doc, "lp-orient-indicator")
	if globeInd then
		local p = math.rad(lpState.pitch)
		local y = math.rad(lpState.yaw)
		local nx = math.cos(p) * math.sin(y)
		local ny = -(math.cos(p) * math.cos(y))
		local len = math.sqrt(nx * nx + ny * ny)
		if len > 1 then
			nx = nx / len
			ny = ny / len
		end
		-- 100dp globe, 14dp indicator: radius 50 - 7 - 2 margin = 41, left edge at 50 - 7 = 43
		local left = 43 + nx * 41
		local top = 43 + ny * 41
		ctx.setAttr(globeInd, "style", string.format("left: %.1fdp; top: %.1fdp;", left, top))
	end
	-- Pitch / Yaw numbox sync (skip while user is typing)
	local pitchInp = doc and getCachedEl(doc, "lp-orient-pitch-input")
	if pitchInp and widgetState.focusedRmlInput ~= pitchInp then
		ctx.setAttr(pitchInp, "value", tostring(math.floor(lpState.pitch)))
	end
	local yawInp = doc and getCachedEl(doc, "lp-orient-yaw-input")
	if yawInp and widgetState.focusedRmlInput ~= yawInp then
		ctx.setAttr(yawInp, "value", tostring(math.floor(lpState.yaw)))
	end

	setSummary(
		"LIGHTS",
		"#fdc04c",
		"",
		(lpState.lightType or "point"):upper(),
		"Bright ",
		string.format("%.1f", lpState.brightness or 1),
		"Rad ",
		tostring(lpState.lightRadius or 200),
		"Elev ",
		tostring(lpState.elevation or 100)
	)

	-- Grey out controls that do nothing in the current mode
	if doc and ctx.setDisabledIds then
		local mode = lpState.mode or "point"
		local remove = (mode == "remove")
		local scatter = (mode == "scatter")
		-- Color/brightness/elevation: disabled in remove
		ctx.setDisabledIds(doc, {
			"slider-lp-brightness",
			"slider-lp-brightness-numbox",
			"slider-lp-elevation",
			"slider-lp-elevation-numbox",
			"slider-lp-color-r",
			"slider-lp-color-r-numbox",
			"slider-lp-color-g",
			"slider-lp-color-g-numbox",
			"slider-lp-color-b",
			"slider-lp-color-b-numbox",
		}, remove)
		-- Count: scatter only
		ctx.setDisabledIds(doc, {
			"slider-lp-count",
			"slider-lp-count-numbox",
		}, not scatter)
		-- Rate: paces the held SCATTER and REMOVE drags
		ctx.setDisabledIds(doc, {
			"slider-lp-cadence",
			"slider-lp-cadence-numbox",
			"btn-lp-cadence-down",
			"btn-lp-cadence-up",
		}, not (scatter or remove))
		-- Brush radius (pick/scatter radius): irrelevant in point mode
		ctx.setDisabledIds(doc, {
			"slider-lp-brush-radius",
			"slider-lp-brush-radius-numbox",
		}, mode == "point")
	end
end

return M

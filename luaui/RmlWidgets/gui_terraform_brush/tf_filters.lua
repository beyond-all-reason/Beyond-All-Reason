-- tf_filters.lua: SCENE > EROSION, the floating window that drives WG.TerraformFilters
-- (cmd_terraform_filters.lua): pick a filter, tune it against the live preview, APPLY.
-- The slider rows are built here from the widget's specs, so the two cannot drift apart.
local M = {}

-- RmlUi listener closures can run outside the widget env: keep what they use as upvalues
local tonumber, tostring, ipairs, pairs, string, table = tonumber, tostring, ipairs, pairs, string, table

local DESCRIPTIONS = {
	erosion = "Rain runs downhill, cuts gullies and drops its sediment in the valleys. Rock layers make hard bands resist, so walls step like a canyon. TINT previews the colours of the baked masks, SHAPE the changed heightmap.",
	terraces = "Steps the slopes into flat treads and steep risers, like layered rock in a desert.",
}
local FILTER_KEYS = { "erosion", "terraces" }

local function decimalsFor(step)
	if step >= 1 then
		return 0
	elseif step >= 0.1 then
		return 1
	elseif step >= 0.01 then
		return 2
	end
	return 3
end

local function formatValue(spec, value)
	return string.format("%." .. decimalsFor(spec[5]) .. "f", value)
end

function M.attach(doc, ctx)
	local widgetState = ctx.widgetState
	local uiState = ctx.uiState
	local playSound = ctx.playSound
	local trackSliderDrag = ctx.trackSliderDrag
	local WG = ctx.WG

	local root = doc:GetElementById("tf-filters-root")
	widgetState.filtersRootEl = root
	local F = { built = false, lastStatus = nil }
	widgetState.filters = F

	local function api()
		return WG.TerraformFilters
	end

	local function sliderId(key)
		return "slider-filter-" .. key
	end

	-- slider + numbox <- the widget's live values; skips a slider being dragged
	local function syncValues()
		local A = api()
		if not A then
			return
		end
		local params = A.getParams()
		uiState.updatingFromCode = true
		for _, spec in ipairs(A.getSpecs()) do
			local key = spec[1]
			local value = params[key]
			local sl = doc:GetElementById(sliderId(key))
			if sl and uiState.draggingSlider ~= sliderId(key) then
				sl:SetAttribute("value", tostring(value))
			end
			local box = doc:GetElementById(sliderId(key) .. "-numbox")
			if box then
				box:SetAttribute("value", formatValue(spec, value))
			end
		end
		uiState.updatingFromCode = false
	end

	local function syncFilter()
		local A = api()
		local current = A and A.getFilter() or "erosion"
		for _, key in ipairs(FILTER_KEYS) do
			local btn = doc:GetElementById("btn-filter-" .. key)
			if btn then
				btn:SetClass("active", key == current)
			end
			local rows = doc:GetElementById("filters-rows-" .. key)
			if rows then
				rows:SetClass("hidden", key ~= current)
			end
		end
		local title = doc:GetElementById("lbl-filters-group")
		if title then
			title.inner_rml = string.upper(current)
		end
		local desc = doc:GetElementById("filters-desc")
		if desc then
			desc.inner_rml = DESCRIPTIONS[current] or ""
		end
		for _, id in ipairs({ "filters-bake-row", "filters-mode-row" }) do
			local el = doc:GetElementById(id)
			if el then
				el:SetClass("hidden", current ~= "erosion")
			end
		end
		local mode = A and A.getPreviewMode() or "tint"
		for _, m in ipairs({ "tint", "shape" }) do
			local btn = doc:GetElementById("btn-filters-mode-" .. m)
			if btn then
				btn:SetClass("active", m == mode)
			end
		end
		local preview = doc:GetElementById("btn-filters-preview")
		if preview then
			local on = A and A.getPreview()
			preview:SetAttribute("src", "/luaui/images/terraform_brush/" .. (on and "check_on.png" or "check_off.png"))
		end
	end

	local function wireRow(spec)
		local key = spec[1]
		local id = sliderId(key)
		local sl = doc:GetElementById(id)
		local box = doc:GetElementById(id .. "-numbox")
		-- typing (SDL text input, Enter or blur commits through the slider) as every panel numbox;
		-- first, so the formatted value written below lands after its raw one
		if sl and box and widgetState.wireSliderNumbox then
			widgetState.wireSliderNumbox(sl, box)
		end
		if sl then
			trackSliderDrag(sl, id)
			sl:AddEventListener("change", function(event)
				if uiState.updatingFromCode then
					return
				end
				local A = api()
				local value = tonumber(sl:GetAttribute("value"))
				if A and value then
					A.setParam(key, value)
					if box then
						box:SetAttribute("value", formatValue(spec, A.getParams()[key]))
					end
				end
				event:StopPropagation()
			end, false)
		end
	end

	-- rows come from the widget, which may load after this panel: built on first open
	local function buildRows()
		local A = api()
		if F.built or not A then
			return
		end
		local markup = { common = {}, erosion = {}, terraces = {}, mask = {} }
		for _, spec in ipairs(A.getSpecs()) do
			local group = markup[spec[6] or "common"]
			if group then
				local id = sliderId(spec[1])
				group[#group + 1] = string.format(
					'<div class="flex flex-row gap-1 items-center mb-1">'
						.. '<div class="tf-slider-label text-light">%s</div>'
						.. '<input type="range" id="%s" class="tf-slider" min="%s" max="%s" step="%s" value="%s" />'
						.. '<input type="text" id="%s-numbox" class="tf-slider-numbox" value="%s" />'
						.. "</div>",
					spec[7],
					id,
					tostring(spec[3]),
					tostring(spec[4]),
					tostring(spec[5]),
					tostring(spec[2]),
					id,
					formatValue(spec, spec[2])
				)
			end
		end
		for group, rows in pairs(markup) do
			local container = doc:GetElementById("filters-rows-" .. group)
			if container then
				container.inner_rml = table.concat(rows)
			end
		end
		for _, spec in ipairs(A.getSpecs()) do
			wireRow(spec)
		end
		F.built = true
		-- the height rows join HEIGHT_BAND_SLIDERS: have the panel stamp the map's band on them
		widgetState.heightBandLo = nil
	end

	local function setStatus(text)
		if text ~= F.lastStatus then
			F.lastStatus = text
			local el = doc:GetElementById("filters-status")
			if el then
				el.inner_rml = text
			end
		end
	end

	local function setOpen(open)
		local A = api()
		widgetState.filtersOpen = open
		if root then
			root:SetClass("hidden", not open)
		end
		if widgetState.dmHandle then
			widgetState.dmHandle.filtersVisible = open
		end
		local btn = doc:GetElementById("btn-env-erosion")
		if btn then
			btn:SetClass("env-open", open)
		end
		if A then
			A.setOpen(open)
		end
		if open then
			buildRows()
			syncFilter()
			syncValues()
			if not A then
				-- the terraform suite enables it with the panel; a hand-made widget list may not
				setStatus("Enable the Terraform Filters widget to use erosion")
			end
		end
	end
	F.setOpen = setOpen

	local function onClick(id, handler)
		local el = doc:GetElementById(id)
		if el then
			el:AddEventListener("mousedown", function(event)
				handler()
				event:StopPropagation()
			end, false)
		end
	end

	onClick("btn-env-erosion", function()
		setOpen(not widgetState.filtersOpen)
		playSound(widgetState.filtersOpen and "panelOpen" or "click")
	end)
	onClick("btn-filters-close", function()
		playSound("click")
		setOpen(false)
	end)
	for _, key in ipairs(FILTER_KEYS) do
		onClick("btn-filter-" .. key, function()
			local A = api()
			if A then
				A.setFilter(key)
			end
			syncFilter()
			playSound("click")
		end)
	end
	onClick("btn-filters-preview", function()
		local A = api()
		if A then
			local on = not A.getPreview()
			A.setPreview(on)
			playSound(on and "toggleOn" or "toggleOff")
		end
		syncFilter()
	end)
	onClick("btn-filters-reset", function()
		local A = api()
		if A then
			A.resetParams(A.getFilter())
			syncValues()
		end
		playSound("click")
	end)
	for _, m in ipairs({ "tint", "shape" }) do
		onClick("btn-filters-mode-" .. m, function()
			local A = api()
			if A then
				A.setPreviewMode(m)
			end
			syncFilter()
			playSound("click")
		end)
	end
	onClick("btn-filters-bake", function()
		local A = api()
		if A and A.bakeMasks() then
			playSound("click")
		end
	end)
	onClick("btn-filters-clear-masks", function()
		local A = api()
		if A and A.hasMasks() then
			A.clearMasks()
			playSound("click")
		end
	end)
	onClick("btn-filters-apply", function()
		local A = api()
		if A and A.apply() then
			playSound("click")
		end
	end)

	-- per-frame from the panel's update loop while the window is up: status line, the preview
	-- tick (the widget clears it once an apply lands) and CLEAR greyed with no mask to clear
	F.tick = function()
		local A = api()
		if not A then
			return
		end
		local status = A.getStatus()
		setStatus(status ~= "" and status or "Ready")
		local clearBtn = doc:GetElementById("btn-filters-clear-masks")
		if clearBtn then
			clearBtn:SetClass("disabled", not A.hasMasks())
		end
		local preview = doc:GetElementById("btn-filters-preview")
		local on = A.getPreview()
		if preview and F.previewShown ~= on then
			F.previewShown = on
			preview:SetAttribute("src", "/luaui/images/terraform_brush/" .. (on and "check_on.png" or "check_off.png"))
		end
	end

	if root then
		root:SetClass("hidden", not widgetState.filtersOpen)
	end
end

return M

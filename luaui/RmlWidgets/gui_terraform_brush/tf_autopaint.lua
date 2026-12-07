-- tf_autopaint.lua: SURFACE > AUTO PAINT, driven through WG.SurfacePainter.autoPaint
-- (dev_surface_painter.lua): the selected slot over the whole map by height, slope, curvature and
-- noise, previewed on the terrain and written on AUTO PAINT. Rows come from the painter's specs.
local M = {}

-- RmlUi listener closures can run outside the widget env: keep what they use as upvalues
local tonumber, tostring, ipairs, string, table = tonumber, tostring, ipairs, string, table

local CHECK_ON = "/luaui/images/terraform_brush/check_on.png"
local CHECK_OFF = "/luaui/images/terraform_brush/check_off.png"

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

	local A = { built = false, shown = {} }
	widgetState.autoPaint = A

	local function api()
		local painter = WG.SurfacePainter
		return painter and painter.autoPaint
	end

	local function sliderId(key)
		return "slider-surf-auto-" .. key
	end

	local function setText(id, text)
		if A.shown[id] ~= text then
			A.shown[id] = text
			local el = doc:GetElementById(id)
			if el then
				el.inner_rml = text
			end
		end
	end

	local function syncValues()
		local auto = api()
		if not auto then
			return
		end
		local params = auto.getParams()
		uiState.updatingFromCode = true
		for _, spec in ipairs(auto.getSpecs()) do
			local id = sliderId(spec[1])
			local value = params[spec[1]]
			local sl = doc:GetElementById(id)
			if sl and uiState.draggingSlider ~= id then
				sl:SetAttribute("value", tostring(value))
			end
			local box = doc:GetElementById(id .. "-numbox")
			if box then
				box:SetAttribute("value", formatValue(spec, value))
			end
		end
		uiState.updatingFromCode = false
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
				local auto = api()
				local value = tonumber(sl:GetAttribute("value"))
				if auto and value then
					auto.setParam(key, value)
					if box then
						box:SetAttribute("value", formatValue(spec, auto.getParams()[key]))
					end
				end
				event:StopPropagation()
			end, false)
		end
	end

	-- the painter widget may load after this panel: rows are built on the first tick it answers
	local function buildRows()
		local auto = api()
		local container = doc:GetElementById("surf-auto-rows")
		if A.built or not (auto and container) then
			return
		end
		local rows = {}
		for _, spec in ipairs(auto.getSpecs()) do
			local id = sliderId(spec[1])
			rows[#rows + 1] = string.format(
				'<div class="flex flex-row gap-1 items-center mb-1">'
					.. '<div class="tf-slider-label text-light">%s</div>'
					.. '<input type="range" id="%s" class="tf-slider" min="%s" max="%s" step="%s" value="%s" />'
					.. '<input type="text" id="%s-numbox" class="tf-slider-numbox" value="%s" />'
					.. "</div>",
				spec[6],
				id,
				tostring(spec[3]),
				tostring(spec[4]),
				tostring(spec[5]),
				tostring(spec[2]),
				id,
				formatValue(spec, spec[2])
			)
		end
		container.inner_rml = table.concat(rows)
		for _, spec in ipairs(auto.getSpecs()) do
			wireRow(spec)
		end
		A.built = true
		-- the height rows join HEIGHT_BAND_SLIDERS: have the panel stamp the map's band on them
		widgetState.heightBandLo = nil
		syncValues()
	end

	local function onPress(id, eventName, handler)
		local el = doc:GetElementById(id)
		if el then
			el:AddEventListener(eventName, function(event)
				handler()
				event:StopPropagation()
			end, false)
		end
	end

	onPress("btn-surf-auto-add", "mousedown", function()
		local auto = api()
		if auto then
			auto.setReplace(false)
			playSound("click")
		end
	end)
	onPress("btn-surf-auto-replace", "mousedown", function()
		local auto = api()
		if auto then
			auto.setReplace(true)
			playSound("click")
		end
	end)
	onPress("btn-surf-auto-preview", "mousedown", function()
		local auto = api()
		if auto then
			local on = not auto.getPreview()
			auto.setPreview(on)
			playSound(on and "toggleOn" or "toggleOff")
		end
	end)
	onPress("btn-surf-auto-paint", "mousedown", function()
		local auto = api()
		if auto and auto.paint() then
			playSound("click")
		end
	end)
	-- click, not mousedown: the title row toggles the section on click
	onPress("btn-surf-auto-reset", "click", function()
		local auto = api()
		if auto then
			auto.resetParams()
			syncValues()
			playSound("click")
		end
	end)

	-- per-frame from the panel's update loop: cheap reads, DOM writes only on change
	A.tick = function()
		local auto = api()
		if not auto then
			-- an older painter (a copy in LuaUI/Widgets/ wins over the game's) has no auto paint
			if WG.SurfacePainter then
				setText(
					"surf-auto-status",
					"This Surface Painter has no AUTO PAINT: an older copy in LuaUI/Widgets/ is loaded in place of the game's."
				)
			end
			return
		end
		if not A.built then
			buildRows()
		end
		local status, target = auto.getStatus()
		setText("surf-auto-target", target ~= "" and ("Paints: " .. target) or "Paints: pick a slot in the palette")
		setText("surf-auto-status", status)
		local replace = auto.getReplace()
		if A.replaceShown ~= replace then
			A.replaceShown = replace
			local add = doc:GetElementById("btn-surf-auto-add")
			local rep = doc:GetElementById("btn-surf-auto-replace")
			if add then
				add:SetClass("active", not replace)
			end
			if rep then
				rep:SetClass("active", replace)
			end
		end
		local preview = auto.getPreview()
		if A.previewShown ~= preview then
			A.previewShown = preview
			local img = doc:GetElementById("btn-surf-auto-preview")
			if img then
				img:SetAttribute("src", preview and CHECK_ON or CHECK_OFF)
			end
		end
	end
end

return M

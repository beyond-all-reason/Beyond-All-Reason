-- tf_hardness.lua: HARDNESS tool controls of the terraform brush panel (attach + per-frame sync).
local M = {}

local SLIDERS = { "strength", "size", "edge", "rotation", "history" }

function M.attach(doc, ctx)
	for _, name in ipairs(SLIDERS) do
		local slider = doc:GetElementById("slider-hb-" .. name)
		if slider then
			ctx.trackSliderDrag(slider, "hb-" .. name)
		end
	end
end

local function percent(share)
	return math.floor(share * 100 + 0.5)
end

function M.sync(doc, ctx, state, setSummary)
	local setDm, uiState = ctx.setDm, ctx.uiState
	local brush = ctx.WG.TerraformBrush and ctx.WG.TerraformBrush.getState and ctx.WG.TerraformBrush.getState()
	local rotation = brush and brush.rotationDeg or 0

	setDm("hbSubMode", state.subMode)
	setDm("hbStrengthStr", percent(state.strength) .. "%")
	setDm("hbSizeStr", tostring(state.radius))
	setDm("hbEdgeStr", percent(state.softEdge) .. "%")
	setDm("hbRotStr", rotation .. "\194\176")
	if not doc then
		return
	end

	uiState.updatingFromCode = true
	local history = ctx.getCachedEl(doc, "slider-hb-history")
	local historyMax = tostring(state.historyMax)
	if history and history:GetAttribute("max") ~= historyMax then
		history:SetAttribute("max", historyMax)
	end
	for name, value in pairs({
		strength = percent(state.strength),
		size = state.radius,
		edge = percent(state.softEdge),
		rotation = rotation,
		history = state.historyIndex,
	}) do
		ctx.syncAndFlash(ctx.getCachedEl(doc, "slider-hb-" .. name), "hb-" .. name, tostring(value))
	end
	uiState.updatingFromCode = false

	local clay = ctx.getCachedEl(doc, "btn-clay-mode")
	if clay then
		clay:SetClass("unavailable", true)
	end
	local shape = brush and brush.shape or "circle"
	-- SMOOTH works by the brush's shape alone.
	local smooth = state.subMode == "smooth"
	ctx.setDisabledIds(doc, { "slider-hb-strength", "btn-hb-strength-down", "btn-hb-strength-up" }, smooth)
	setSummary(
		"HARDNESS",
		"#fdc04c",
		"",
		state.subMode:upper(),
		"",
		ctx.shapeNames[shape] or "Circle",
		"R ",
		tostring(state.radius),
		"Edge ",
		percent(state.softEdge) .. "%"
	)
end

return M
